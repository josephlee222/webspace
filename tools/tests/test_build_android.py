"""Tests for the Android Java helpers step in tools/buildkit (run by `python tools/build.py test py`)."""

import os
import shutil
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest import mock

from buildkit import export


VAULT = "io/github/josephlee222/webspace/platform/IdentityVault"


def _package(path: Path, dex_name: str, body: bytes) -> Path:
    with zipfile.ZipFile(path, "w") as z:
        z.writestr(dex_name, b"dex\n035\0" + body)
        z.writestr("AndroidManifest.xml", b"")
    return path


class CheckAndroidClasses(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def test_apk_with_the_helpers_passes(self):
        export.check_android_classes(_package(self.tmp / "a.apk", "classes2.dex", f"..L{VAULT};..".encode()))

    def test_bundle_dex_folder_is_read(self):
        export.check_android_classes(_package(self.tmp / "a.aab", "base/dex/classes.dex", f"L{VAULT};".encode()))

    def test_missing_helpers_fail(self):
        with self.assertRaises(SystemExit):
            export.check_android_classes(_package(self.tmp / "b.apk", "classes.dex", b"Lcom/godot/game/GodotApp;"))


class AndroidJar(unittest.TestCase):
    def test_newest_platform_wins(self):
        sdk = Path(tempfile.mkdtemp())
        try:
            for n in ("android-9", "android-36", "android-35"):
                (sdk / "platforms" / n).mkdir(parents=True)
                (sdk / "platforms" / n / "android.jar").write_bytes(b"")
            with mock.patch.dict(os.environ, {"ANDROID_HOME": str(sdk), "WEBSPACE_ANDROID_JAR": ""}):
                self.assertEqual(export.android_jar().parent.name, "android-36")
        finally:
            shutil.rmtree(sdk)


@unittest.skipUnless(shutil.which("javac") and os.environ.get("WEBSPACE_ANDROID_JAR"), "needs javac and android.jar")
class BuildAar(unittest.TestCase):
    def test_aar_holds_the_classes_and_keep_rules(self):
        aar = export.android_platform_aar()
        with zipfile.ZipFile(aar) as z:
            self.assertIn("proguard.txt", z.namelist())
            with zipfile.ZipFile(__import__("io").BytesIO(z.read("classes.jar"))) as jar:
                self.assertIn(VAULT + ".class", jar.namelist())


class ExportRetryTest(unittest.TestCase):
    """A failed Gradle download is tried again; any other failure is not."""

    def runs(self, *logs):
        """Export runs that fail with each of `logs`, the last of them kept."""
        with tempfile.TemporaryDirectory() as tmp:
            script = Path(tmp) / "godot.py"
            script.write_text(
                "import sys, pathlib\n"
                "n = pathlib.Path(sys.argv[1]); i = int(n.read_text()) if n.exists() else 0\n"
                "n.write_text(str(i + 1)); logs = sys.argv[2:]; print(logs[min(i, len(logs) - 1)])\n"
                "sys.exit(0 if 'SUCCESSFUL' in logs[min(i, len(logs) - 1)] else 1)\n", encoding="utf-8")
            count = Path(tmp) / "count"
            code, log = export.run_export([sys.executable, str(script), str(count), *logs], waits=(0, 0))
            return int(count.read_text()), code, log

    def test_a_failed_download_is_tried_again(self):
        busy = "Could not GET 'https://repo.maven.apache.org/x'. Received status code 429 from server"
        n, code, log = self.runs(busy, "BUILD SUCCESSFUL")
        self.assertEqual((n, code), (2, 0))
        self.assertIn("SUCCESSFUL", log)
        self.assertEqual(self.runs(busy)[:2], (3, 1), "three tries, then it fails")

    def test_other_failures_stop_at_once(self):
        self.assertEqual(self.runs("FAILURE: Build failed: cannot find symbol")[:2], (1, 1))


if __name__ == "__main__":
    unittest.main()
