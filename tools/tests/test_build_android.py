"""Tests for the Android Java helpers step in tools/build.py (run by `python tools/build.py test py`)."""

import importlib.util
import os
import shutil
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest import mock

_spec = importlib.util.spec_from_file_location("build", Path(__file__).resolve().parents[1] / "build.py")
build = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(build)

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
        build.check_android_classes(_package(self.tmp / "a.apk", "classes2.dex", f"..L{VAULT};..".encode()))

    def test_bundle_dex_folder_is_read(self):
        build.check_android_classes(_package(self.tmp / "a.aab", "base/dex/classes.dex", f"L{VAULT};".encode()))

    def test_missing_helpers_fail(self):
        with self.assertRaises(SystemExit):
            build.check_android_classes(_package(self.tmp / "b.apk", "classes.dex", b"Lcom/godot/game/GodotApp;"))


class AndroidJar(unittest.TestCase):
    def test_newest_platform_wins(self):
        sdk = Path(tempfile.mkdtemp())
        try:
            for n in ("android-9", "android-36", "android-35"):
                (sdk / "platforms" / n).mkdir(parents=True)
                (sdk / "platforms" / n / "android.jar").write_bytes(b"")
            with mock.patch.dict(os.environ, {"ANDROID_HOME": str(sdk), "WEBSPACE_ANDROID_JAR": ""}):
                self.assertEqual(build.android_jar().parent.name, "android-36")
        finally:
            shutil.rmtree(sdk)


@unittest.skipUnless(shutil.which("javac") and os.environ.get("WEBSPACE_ANDROID_JAR"), "needs javac and android.jar")
class BuildAar(unittest.TestCase):
    def test_aar_holds_the_classes_and_keep_rules(self):
        aar = build.android_platform_aar()
        with zipfile.ZipFile(aar) as z:
            self.assertIn("proguard.txt", z.namelist())
            with zipfile.ZipFile(__import__("io").BytesIO(z.read("classes.jar"))) as jar:
                self.assertIn(VAULT + ".class", jar.namelist())


if __name__ == "__main__":
    unittest.main()
