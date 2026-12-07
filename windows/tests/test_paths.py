from __future__ import annotations

import os
import tempfile
import unittest
from pathlib import Path

from zapt import paths


class PathsTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self._env = {
            "ZAPT_DATA_DIR": os.environ.pop("ZAPT_DATA_DIR", None),
            "ZAPT_PORTABLE": os.environ.pop("ZAPT_PORTABLE", None),
            "LOCALAPPDATA": os.environ.pop("LOCALAPPDATA", None),
        }

    def tearDown(self) -> None:
        for key, value in self._env.items():
            if value is None:
                os.environ.pop(key, None)
            else:
                os.environ[key] = value
        self.tmp.cleanup()

    def test_data_dir_override(self) -> None:
        os.environ["ZAPT_DATA_DIR"] = self.tmp.name
        self.assertEqual(paths.base_dir(), Path(self.tmp.name))
        self.assertEqual(paths.tools_dir(), Path(self.tmp.name) / "tools")
        self.assertEqual(paths.queue_path(), Path(self.tmp.name) / "fila.json")

    def test_localappdata_used_when_installed(self) -> None:
        os.environ["LOCALAPPDATA"] = self.tmp.name
        self.assertEqual(paths.base_dir(), Path(self.tmp.name) / "Zapt")

    def test_portable_mode(self) -> None:
        os.environ["ZAPT_PORTABLE"] = "1"
        self.assertTrue(paths.portable_mode())
        self.assertEqual(paths.base_dir(), paths.app_dir() / "ZaptData")

    def test_default_output_dirs(self) -> None:
        self.assertEqual(paths.default_output_dir("musica").name, "Zapt")
        self.assertEqual(paths.default_output_dir("video").name, "Zapt")


if __name__ == "__main__":
    unittest.main()
