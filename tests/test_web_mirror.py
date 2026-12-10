"""Windows integration tests: python -m unittest discover -s tests -p test_web_mirror.py."""
import functools
import http.server
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading
import unittest
import zipfile

ROOT = Path(__file__).resolve().parents[1]
PAGES = {
    "index.html": '<link rel="stylesheet" href="/assets/style.css"><a href="/nested/">Next</a><a href="/blocked.html">Blocked</a>',
    "nested/index.html": '<a href="/">Home</a><img src="/assets/pixel.svg">',
    "assets/style.css": "body { background-image: url(/assets/pixel.svg); }",
    "assets/pixel.svg": '<svg xmlns="http://www.w3.org/2000/svg"/>',
    "robots.txt": "User-agent: *\nDisallow: /blocked.html\n",
    "blocked.html": "blocked",
}


class QuietHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *_):
        pass


@unittest.skipUnless(os.name == "nt", "Requires Windows")
class WebsiteMirrorTests(unittest.TestCase):
    def setUp(self):
        self.assertTrue(shutil.which("wget.exe") or (Path(os.environ["LOCALAPPDATA"]) / "Microsoft" / "WinGet" / "Links" / "wget.exe").is_file(), "Install GNU Wget for integration tests")
        self.temp = tempfile.TemporaryDirectory(prefix="moss mirror ")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        site = self.root / "source"
        for name, data in PAGES.items():
            f = site / name
            f.parent.mkdir(parents=True, exist_ok=True)
            f.write_text(data, encoding="utf-8")
        handler = functools.partial(QuietHandler, directory=str(site))
        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
        self.addCleanup(self.server.server_close)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.addCleanup(self.server.shutdown)
        self.url = f"http://127.0.0.1:{self.server.server_port}/"

    def run_moss(self, commands):
        result = subprocess.run(
            ["cmd.exe", "/d", "/c", "call MossZero.cmd"],
            cwd=ROOT, input="\n".join(commands + ["exit", ""]),
            text=True, errors="replace", capture_output=True, timeout=90,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return result.stdout + result.stderr

    def test_command_registration_and_doctor(self):
        output = self.run_moss(["help", "web help", "web doctor"])
        self.assertIn("Website archiving tools", output)
        self.assertIn("web mirror", output)
        self.assertIn("GNU Wget ready:", output)

    def test_zip_and_offline_links(self):
        dest = self.root / "test archive.zip"
        output = self.run_moss([f'web mirror {self.url} "{dest}"', "y"])
        self.assertTrue(dest.is_file(), output)
        with zipfile.ZipFile(dest) as z:
            names = z.namelist()
            self.assertTrue(any(n.endswith("/nested/index.html") for n in names))
            self.assertTrue(any(n.endswith("/assets/style.css") for n in names))
            self.assertTrue(any(n.endswith("/assets/pixel.svg") for n in names))
            self.assertFalse(any(n.endswith("/blocked.html") for n in names))
            home = next(n for n in names if n.count("/") == 1 and n.endswith("/index.html"))
            self.assertIn(b'nested/index.html', z.read(home))
            self.assertIn(b'assets/style.css', z.read(home))

    def test_folder_and_no_overwrite(self):
        dest = self.root / "offline folder"
        output = self.run_moss([f'web mirror {self.url} "{dest}"', "y"])
        self.assertTrue(list(dest.glob("*/nested/index.html")), output)
        existing = self.root / "existing.zip"
        existing.write_bytes(b"keep")
        output = self.run_moss([f'web mirror {self.url} "{existing}"'])
        self.assertIn("already exists", output)
        self.assertEqual(existing.read_bytes(), b"keep")

    def test_confirmation_declined(self):
        dest = self.root / "declined.zip"
        self.run_moss([f'web mirror {self.url} "{dest}"', "n"])
        self.assertFalse(dest.exists())

    def test_missing_page_retains_partial_without_zip(self):
        dest = self.root / "missing.zip"
        output = self.run_moss([f'web mirror {self.url}missing.html "{dest}"', "y"])
        self.assertFalse(dest.exists())
        self.assertIn("Partial download retained", output)
        self.assertTrue(list(self.root.glob(".moss-web-*")))


if __name__ == "__main__":
    unittest.main()
