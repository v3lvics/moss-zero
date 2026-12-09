"""Loopback PJLink integration tests. Run with python tests/test_pjlink.py [pwsh]."""

import hashlib
import os
from pathlib import Path
import socket
import subprocess
import sys
import threading
import unittest

ROOT = Path(__file__).resolve().parents[1]
POWERSHELL = sys.argv.pop(1) if len(sys.argv) > 1 else "pwsh"
PASSWORD = b"fixture-password"

HARNESS = r"""
$ErrorActionPreference = 'Stop'
$commands = [ordered]@{}
$moduleFolder = Join-Path (Get-Location) modules
$script:mossProtocolMonitor = $true
function Write-Result($message) {
    if ($message -eq '[PJLink] Sending %1POWR') { $script:fixtureClock = [Diagnostics.Stopwatch]::StartNew() }
    Write-Host $message
}
function Test-ScanCancelled {
    return ($env:MOSS_FIXTURE_CANCEL -eq 'yes' -and $script:fixtureClock.ElapsedMilliseconds -gt 150)
}
. ./modules/Transport.ps1
. ./modules/Epson.ps1
$session = @{ IP = [IPAddress]::Loopback }
if ($env:MOSS_FIXTURE_PASSWORD) {
    $session.Password = ConvertTo-SecureString $env:MOSS_FIXTURE_PASSWORD -AsPlainText -Force
}
try {
    $reply = Invoke-PjLink $session '%1POWR ?' -Optional
    if ($reply -isnot [hashtable]) { throw 'Expected a result table.' }
    "Power=$($reply['%1POWR']); authenticated=$($session.Authenticated)"
}
catch {
    "Error: $($_.Exception.Message)"
}
finally {
    if ($session.Password) { $session.Password.Dispose() }
}
"""


def receive_frame(connection):
    data = bytearray()
    while len(data) < 1024:
        byte = connection.recv(1)
        if byte == b"\r":
            return bytes(data)
        if not byte:
            raise ConnectionError("Moss Zero closed the connection before sending a frame")
        data.extend(byte)
    raise ValueError("Unexpected frame length")


class PJLinkTest(unittest.TestCase):
    def exchange(self, reply=b"%1POWR=1\r", mode=0, cancel=False, password=PASSWORD):
        challenge = b"deadbeef" if mode == 1 else b"00112233445566778899aabbccddeeff"
        errors = []
        with socket.socket() as listener:
            listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            listener.bind(("127.0.0.1", 4352))
            listener.listen()
            listener.settimeout(8)

            def serve():
                try:
                    with listener.accept()[0] as connection:
                        connection.settimeout(5)
                        greeting = b"PJLINK 0" if mode == 0 else b"PJLINK %d %s" % (mode, challenge)
                        connection.sendall(greeting + b"\r")
                        request = receive_frame(connection)
                        prefix = b""
                        if mode == 1:
                            prefix = hashlib.md5(challenge + password).hexdigest().encode()
                        elif mode == 2:
                            nonce = request[:32]
                            mixed = bytes(a ^ b for a, b in zip(bytes.fromhex(challenge.decode()),
                                                               bytes.fromhex(nonce.decode())))
                            prefix = nonce + hashlib.sha256(mixed.hex().encode() + password).hexdigest().encode()
                        self.assertEqual(request, prefix + b"%1POWR ?")
                        if reply is not None:
                            connection.sendall(reply)
                        else:
                            # Keep the connection open until the client cancels or times out.
                            self.assertEqual(connection.recv(1), b"")
                except Exception as error:
                    errors.append(error)

            worker = threading.Thread(target=serve)
            worker.start()
            env = dict(os.environ, MOSS_BOOTSTRAP=str(ROOT / "MossZero.cmd"),
                       MOSS_FIXTURE_CANCEL="yes" if cancel else "",
                       MOSS_FIXTURE_PASSWORD=password.decode() if mode else "")
            try:
                result = subprocess.run(
                    [POWERSHELL, "-NoProfile", "-NonInteractive", "-Command", HARNESS],
                    cwd=ROOT, env=env, text=True, capture_output=True, timeout=8, check=True,
                )
            finally:
                worker.join(timeout=9)
            self.assertFalse(worker.is_alive(), "Loopback server did not finish")
            if errors:
                raise AssertionError(result.stdout + result.stderr) from errors[0]
        self.assertNotIn(PASSWORD.decode(), result.stdout)
        self.assertNotIn(challenge.decode(), result.stdout)
        self.assertNotIn("%1POWR=", result.stdout)
        return result.stdout

    def test_console_diagnose_connect_and_decline_power_off(self):
        requests = []
        replies = {
            b"%1INF1 ?": b"EPSON", b"%1INF2 ?": b"Loopback", b"%1NAME ?": b"Fixture",
            b"%1CLSS ?": b"2", b"%1POWR ?": b"1", b"%1AVMT ?": b"30",
            b"%1INST ?": b"31", b"%2INST ?": b"31 3A",
        }
        errors = []
        with socket.socket() as listener:
            listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            listener.bind(("127.0.0.1", 4352))
            listener.listen()
            listener.settimeout(4)

            def serve():
                try:
                    for batch_size in (0, 3, 4, 3, 1):
                        with listener.accept()[0] as connection:
                            connection.settimeout(4)
                            connection.sendall(b"PJLINK 0\r")
                            for _ in range(batch_size):
                                request = receive_frame(connection)
                                requests.append(request)
                                connection.sendall(request.split()[0] + b"=" + replies[request] + b"\r")
                    listener.settimeout(0.75)
                    try:
                        with listener.accept()[0]:
                            self.fail("Unexpected connection after declining power-off")
                    except socket.timeout:
                        pass
                except Exception as error:
                    errors.append(error)

            worker = threading.Thread(target=serve)
            worker.start()
            program = str(ROOT / "MossZero.cmd")
            env = dict(os.environ, MOSS_BOOTSTRAP=program, MOSS_PROGRAM=program)
            bootstrap = r"""
            $source = [IO.File]::ReadAllText($env:MOSS_PROGRAM)
            . ([ScriptBlock]::Create($source.Substring($source.LastIndexOf('# MOSS POWERSHELL SOURCE'))))
            """
            try:
                result = subprocess.run(
                    [POWERSHELL, "-NoProfile", "-NonInteractive", "-Command", bootstrap],
                    cwd=ROOT, env=env, input="epson diagnose 127.0.0.1\nconnect epson 127.0.0.1\nepson off\nn\ndisconnect\nexit\n",
                    text=True, capture_output=True, timeout=8, check=True,
                )
            finally:
                worker.join(timeout=9)
            self.assertFalse(worker.is_alive(), "Loopback server did not finish")
            if errors:
                raise AssertionError(result.stdout + result.stderr) from errors[0]
        self.assertIn("TCP 4352 is reachable.", result.stdout)
        self.assertIn("PJLink did not request a password.", result.stdout)
        self.assertIn("Manufacturer: EPSON", result.stdout)
        self.assertIn("Epson Loopback", result.stdout)
        self.assertIn("PJLink class: 2", result.stdout)
        self.assertIn("Available controls: on, off, mute, unmute, input", result.stdout)
        self.assertIn("Power off cancelled.", result.stdout)
        self.assertIn("Projector selection cleared.", result.stdout)
        self.assertEqual(len(requests), len(replies) + 3)

    def test_open_projector(self):
        output = self.exchange()
        self.assertIn("Power=1; authenticated=False", output)
        self.assertIn("Received response for %1POWR", output)

    def test_digest_modes(self):
        for mode in (1, 2):
            with self.subTest(mode=mode):
                output = self.exchange(mode=mode)
                self.assertIn("Power=1; authenticated=True", output)

    def test_rejection(self):
        output = self.exchange(reply=b"PJLINK ERRA\r", mode=1)
        self.assertIn("PJLink rejected the password.", output)

    def test_unsupported(self):
        output = self.exchange(reply=b"%1POWR=ERR1\r")
        self.assertIn("Power=; authenticated=", output)

    def test_malformed_reply(self):
        output = self.exchange(reply=b"untrusted response text\r")
        self.assertIn("Unexpected PJLink response.", output)
        self.assertNotIn("untrusted response text", output)

    def test_timeout_and_reconnect(self):
        output = self.exchange(reply=None)
        self.assertIn("PJLink response timed out.", output)
        output = self.exchange()
        self.assertIn("Power=1;", output)

    def test_cancellation(self):
        output = self.exchange(reply=None, cancel=True)
        self.assertIn("PJLink cancelled.", output)


if __name__ == "__main__":
    unittest.main()
