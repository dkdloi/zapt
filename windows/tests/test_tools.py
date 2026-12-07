from __future__ import annotations

import hashlib
import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from zapt import paths, tools


class ToolsTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self._old = os.environ.get("ZAPT_DATA_DIR")
        os.environ["ZAPT_DATA_DIR"] = self.tmp.name
        os.environ.pop("ZAPT_NO_DOWNLOAD", None)

    def tearDown(self) -> None:
        if self._old is None:
            os.environ.pop("ZAPT_DATA_DIR", None)
        else:
            os.environ["ZAPT_DATA_DIR"] = self._old
        os.environ.pop("ZAPT_NO_DOWNLOAD", None)
        self.tmp.cleanup()

    def test_find_asset_requires_sha256(self) -> None:
        fake = {
            "tag_name": "2026.12.06",
            "assets": [
                {
                    "name": "yt-dlp.exe",
                    "browser_download_url": "https://exemplo/yt-dlp.exe",
                    "digest": "sha256:" + "a" * 64,
                }
            ],
        }
        with mock.patch.object(tools, "_request_json", return_value=fake):
            asset = tools.find_asset(tools.YTDLP_API, "yt-dlp.exe")
        self.assertEqual(asset.tag, "2026.12.06")
        self.assertEqual(asset.sha256, "a" * 64)

    def test_find_asset_rejects_missing_digest(self) -> None:
        fake = {
            "tag_name": "x",
            "assets": [
                {"name": "yt-dlp.exe", "browser_download_url": "https://exemplo", "digest": ""}
            ],
        }
        with mock.patch.object(tools, "_request_json", return_value=fake):
            with self.assertRaises(tools.ToolError):
                tools.find_asset(tools.YTDLP_API, "yt-dlp.exe")

    def test_find_asset_missing_file(self) -> None:
        with mock.patch.object(tools, "_request_json", return_value={"tag_name": "x", "assets": []}):
            with self.assertRaises(tools.ToolError):
                tools.find_asset(tools.YTDLP_API, "yt-dlp.exe")

    def test_download_file_checks_hash(self) -> None:
        source = Path(self.tmp.name) / "origem.bin"
        source.write_bytes(b"conteudo de teste")
        expected = hashlib.sha256(source.read_bytes()).hexdigest()
        target = Path(self.tmp.name) / "destino.bin"
        tools.download_file(source.as_uri(), target, expected)
        self.assertEqual(target.read_bytes(), source.read_bytes())
        self.assertFalse(Path(str(target) + ".part").exists())

    def test_download_file_bad_hash_leaves_nothing(self) -> None:
        source = Path(self.tmp.name) / "origem.bin"
        source.write_bytes(b"conteudo")
        target = Path(self.tmp.name) / "destino.bin"
        with self.assertRaises(tools.ToolError):
            tools.download_file(source.as_uri(), target, "0" * 64)
        self.assertFalse(target.exists())
        self.assertFalse(Path(str(target) + ".part").exists())

    def test_ensure_tools_offline(self) -> None:
        base = paths.tools_dir()
        base.mkdir(parents=True)
        for name in tools.TOOLS:
            (base / name).write_bytes(b"x")
        os.environ["ZAPT_NO_DOWNLOAD"] = "1"
        found = tools.ensure_tools()
        self.assertEqual(set(found), set(tools.TOOLS))
        self.assertTrue(tools.have_tools())

    def test_ensure_tools_missing_offline(self) -> None:
        os.environ["ZAPT_NO_DOWNLOAD"] = "1"
        with self.assertRaises(tools.ToolError):
            tools.ensure_tools()

    def test_sha256_file(self) -> None:
        path = Path(self.tmp.name) / "a.bin"
        path.write_bytes(b"abc")
        self.assertEqual(
            tools.sha256_file(path),
            hashlib.sha256(b"abc").hexdigest(),
        )


if __name__ == "__main__":
    unittest.main()
