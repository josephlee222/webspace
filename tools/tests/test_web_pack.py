"""Packing the browser app for wsd (buildkit/web.py)."""

import json
import os
import tempfile
import types
import unittest
from pathlib import Path
from unittest import mock

from buildkit import web

PAGE = '<script>\nconst GODOT_CONFIG = {"args":[],"executable":"index"};\nconst GODOT_THREADS_ENABLED = true;\n</script>'


class WebPackTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.export, self.into = Path(tmp.name) / "export", Path(tmp.name) / "app"
        self.export.mkdir()
        self.into.mkdir()
        # Stands in for the brotli module: the packing, not the format, is checked here.
        self.runs = []
        fake = types.SimpleNamespace(compress=lambda body, **_: self.runs.append(1) or body[:len(body) // 4])
        for p in (mock.patch.dict("sys.modules", brotli=fake), mock.patch.dict(os.environ, XDG_CACHE_HOME=tmp.name)):
            p.start()
            self.addCleanup(p.stop)
        for name, body in {"index.html": PAGE, "index.png": "splash", "index.wasm": "engine" * 100}.items():
            (self.export / name).write_text(body, encoding="utf-8")
        (self.into / ".gitignore").write_text("*", encoding="utf-8")
        (self.into / "old.js.br").write_text("last build's", encoding="utf-8")

    def test_wsd_gets_the_files_and_their_list(self):
        total = web.pack(self.export, self.into, "1.2.3")
        self.assertEqual(sorted(f.name for f in self.into.iterdir()), [".gitignore", "index.wasm.br", "pack.json"])
        self.assertEqual(total, 150)
        pack = json.loads((self.into / "pack.json").read_text(encoding="utf-8"))
        self.assertEqual((pack["version"], pack["config"]["executable"]), ("1.2.3", "index"))
        self.assertEqual({k: v for k, v in pack["files"]["index.wasm"].items() if k != "sha256"},
                         {"type": "application/wasm", "size": 600, "brotli": True})

    def test_an_unchanged_file_is_not_compressed_again(self):
        web.pack(self.export, self.into, "1.2.3")
        web.pack(self.export, self.into, "1.2.4")
        self.assertEqual(len(self.runs), 1)

    def test_a_page_without_the_engine_settings_stops_the_build(self):
        (self.export / "index.html").write_text("<html>", encoding="utf-8")
        with self.assertRaises(SystemExit):
            web.pack(self.export, self.into, "1.2.3")


if __name__ == "__main__":
    unittest.main()
