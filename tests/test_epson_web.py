"""Exercise the Epson Web API through the actual Moss Zero command loop."""

from contextlib import contextmanager
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import subprocess
import sys
import threading
import unittest
from urllib.parse import parse_qs, urlsplit
from urllib.request import parse_http_list, parse_keqv_list

ROOT = Path(__file__).resolve().parents[1]
POWERSHELL = sys.argv.pop(1) if len(sys.argv) > 1 else "pwsh"
BOOTSTRAP = r"""
$source = [IO.File]::ReadAllText($env:MOSS_PROGRAM)
. ([ScriptBlock]::Create($source.Substring($source.LastIndexOf('# MOSS POWERSHELL SOURCE'))))
"""


@contextmanager
def projector(responses, status=200, password=None):
    requests = []

    class Epson(BaseHTTPRequestHandler):
        def do_GET(self):
            uri = urlsplit(self.path)
            command = parse_qs(uri.query).get("cmd", [""])[0]
            requests.append((uri.path, command))
            code = status
            if password is not None:
                code = 401
                authorization = self.headers.get("Authorization", "")
                if authorization.startswith("Digest "):
                    fields = parse_keqv_list(parse_http_list(authorization[7:]))

                    def digest(value):
                        return hashlib.md5(value.encode()).hexdigest()

                    ha1 = digest(f"EPSONWEB:fixture:{password}")
                    ha2 = digest(f"GET:{self.path}")
                    expected = digest(f"{ha1}:local:{fields['nc']}:{fields['cnonce']}:auth:{ha2}")
                    if fields.get("username") == "EPSONWEB" and fields.get("response") == expected:
                        code = 200
            self.send_response(code)
            if code == 401:
                self.send_header("WWW-Authenticate", 'Digest realm="fixture", nonce="local", algorithm=MD5, qop="auth"')
            self.end_headers()
            self.wfile.write(responses.get(command, b"ERR\r:"))

        def log_message(self, fmt, *args):
            pass

    with ThreadingHTTPServer(("127.0.0.1", 0), Epson) as server:
        worker = threading.Thread(target=server.serve_forever)
        worker.start()
        try:
            yield server.server_port, requests
        finally:
            server.shutdown()
            worker.join()


def run_console(port, commands):
    program = str(ROOT / "MossZero.cmd")
    process = subprocess.run(
        [POWERSHELL, "-NoProfile", "-NonInteractive", "-Command", BOOTSTRAP],
        cwd=ROOT, env=dict(os.environ, MOSS_PROGRAM=program, MOSS_BOOTSTRAP=program),
        input=f"epson connect 127.0.0.1 web http:{port}\n{commands}\nexit\n",
        capture_output=True, check=True, text=True, timeout=15,
    )
    return process.stdout


class EpsonWebTest(unittest.TestCase):
    def test_remote_and_unsupported_control(self):
        replies = {
            "PWR?": b"PWR=01\r:", "MUTE?": b"MUTE=OFF\r:", "FREEZE?": b"FREEZE=ON\r:",
            "VOL?": b"ERR1\r:", "PWR ON": b":", "MUTE ON": b":",
        }
        with projector(replies) as (port, requests):
            output = run_console(port, "remote\n0\nepson status\nepson on\nepson mute\nepson off\nn\nepson volume up\nepson disconnect")
        self.assertIn("Control interface: Epson Web API (ESC/VP21)", output)
        self.assertIn("Epson remote", output)
        self.assertIn("Power: On", output)
        self.assertIn("AV mute: OFF", output)
        self.assertIn("Power off cancelled.", output)
        self.assertIn("did not confirm support for volume", output)
        self.assertEqual(output.count("Projector acknowledged the command."), 2)
        self.assertTrue(all(path == "/api/v01/control/escvp21" for path, _ in requests))
        commands = [command for _, command in requests]
        self.assertIn("PWR ON", commands)
        self.assertIn("MUTE ON", commands)
        self.assertNotIn("PWR OFF", commands)
        self.assertNotIn("VOL INC", commands)

    def test_unrelated_http_server_is_rejected(self):
        with projector({"PWR?": b"<html>Unrelated HTTP server</html>"}) as (port, requests):
            output = run_console(port, "epson on")
        self.assertIn("invalid PWR response", output)
        self.assertEqual([command for _, command in requests], ["PWR?"])

    def test_digest_credentials(self):
        harness = r"""
        $ErrorActionPreference = 'Stop'
        $commands = [ordered]@{}
        . ./modules/Transport.ps1
        . ./modules/Epson.ps1
        $secret = ConvertTo-SecureString $env:MOSS_WEB_FIXTURE_PASSWORD -AsPlainText -Force
        try {
            Read-EpsonWebState @{ WebUri = $env:MOSS_WEB_FIXTURE_URI; WebPassword = $secret } 'PWR' '0[0-5]'
        }
        catch {
            Write-Output $_.Exception.Message
        }
        finally { $secret.Dispose() }
        """
        for password, expected in (("authorized-fixture", "01"), ("rejected-fixture", "HTTP 401")):
            with self.subTest(password=password):
                with projector({"PWR?": b"PWR=01\r:"}, password="authorized-fixture") as (port, requests):
                    env = dict(os.environ, MOSS_WEB_FIXTURE_PASSWORD=password,
                               MOSS_WEB_FIXTURE_URI=f"http://127.0.0.1:{port}/api/v01/control/escvp21")
                    result = subprocess.run(
                        [POWERSHELL, "-NoProfile", "-NonInteractive", "-Command", harness],
                        cwd=ROOT, env=env, capture_output=True, check=True, text=True, timeout=15,
                    )
                self.assertIn(expected, result.stdout)
                self.assertGreaterEqual(len(requests), 2)
                self.assertNotIn(password, result.stdout)

    def test_authentication_required_cannot_enable_remote(self):
        with projector({}, status=401) as (port, requests):
            output = run_console(port, "epson on")
        self.assertIn("Enter the Epson Web Control password from an interactive CMD window.", output)
        self.assertEqual([command for _, command in requests], ["PWR?"])


if __name__ == "__main__":
    unittest.main()
