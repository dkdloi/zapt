from __future__ import annotations

import json
import os
import tempfile
import unittest
from pathlib import Path

from zapt import paths, prefs


class PrefsTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        os.environ["ZAPT_DATA_DIR"] = self.tmp.name
        prefs._cache = None

    def tearDown(self) -> None:
        os.environ.pop("ZAPT_DATA_DIR", None)
        prefs._cache = None
        self.tmp.cleanup()

    def test_defaults_and_roundtrip(self) -> None:
        self.assertTrue(prefs.get("update_check"))
        prefs.set_value("cookies", "firefox")
        prefs.set_many({"dir_musica": "D:/Musicas", "last_subs": True})
        prefs._cache = None
        self.assertEqual(prefs.get("cookies"), "firefox")
        self.assertEqual(prefs.get("dir_musica"), "D:/Musicas")
        self.assertTrue(prefs.get("last_subs"))
        self.assertFalse((paths.prefs_path().with_suffix(".json.tmp")).exists())

    def test_corrupt_file_is_preserved_and_defaults_used(self) -> None:
        paths.prefs_path().parent.mkdir(parents=True, exist_ok=True)
        paths.prefs_path().write_text("{nao e json", encoding="utf-8")
        self.assertTrue(prefs.get("update_check"))
        self.assertTrue(list(paths.base_dir().glob("*.quebrado")))

    def test_output_dir_custom_and_default(self) -> None:
        prefs.set_value("dir_musica", str(Path(self.tmp.name) / "musica"))
        self.assertEqual(prefs.output_dir("musica"), Path(self.tmp.name) / "musica")
        self.assertEqual(prefs.output_dir("video"), paths.default_output_dir("video"))

    def test_saved_file_is_utf8_json(self) -> None:
        prefs.set_value("dir_video", "C:/Vídeos/Zapt")
        data = json.loads(paths.prefs_path().read_text(encoding="utf-8"))
        self.assertEqual(data["dir_video"], "C:/Vídeos/Zapt")


if __name__ == "__main__":
    unittest.main()
