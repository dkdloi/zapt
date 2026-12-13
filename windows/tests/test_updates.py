from __future__ import annotations

import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from zapt import paths, updates, tools


class VersionTest(unittest.TestCase):
    def test_version_tuple(self) -> None:
        self.assertEqual(updates.version_tuple("2026.12.06"), (2026, 12, 6))
        self.assertEqual(updates.version_tuple("windows-2026.12.12.1"), (2026, 12, 12, 1))
        self.assertEqual(updates.version_tuple(""), ())

    def test_is_newer_compara_numeros(self) -> None:
        self.assertTrue(updates.is_newer("2026.12.12.1", "2026.12.12"))
        self.assertTrue(updates.is_newer("2026.12.9", "2026.12.6"))
        self.assertFalse(updates.is_newer("2026.12.6", "2026.12.6"))
        self.assertFalse(updates.is_newer("2026.12.5", "2026.12.6"))
        self.assertFalse(updates.is_newer("", "2026.12.6"))

    def test_ytdlp_channel(self) -> None:
        self.assertEqual(updates.ytdlp_channel("2026.12.06"), "stable")
        self.assertEqual(updates.ytdlp_channel("2026.10.21.232810"), "nightly")


class UpdatesTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self._old = os.environ.get("ZAPT_DATA_DIR")
        os.environ["ZAPT_DATA_DIR"] = self.tmp.name

    def tearDown(self) -> None:
        if self._old is None:
            os.environ.pop("ZAPT_DATA_DIR", None)
        else:
            os.environ["ZAPT_DATA_DIR"] = self._old
        self.tmp.cleanup()

    def test_latest_ytdlp_stable_usa_pagina_do_release(self) -> None:
        with mock.patch.object(tools, "_release_tag", return_value="2026.12.06") as tag:
            self.assertEqual(updates.latest_ytdlp("stable"), "2026.12.06")
        self.assertEqual(tag.call_args.args[0], updates.YTDLP_REPO + "/releases/latest")

    def test_latest_ytdlp_nightly_usa_repo_nightly(self) -> None:
        with mock.patch.object(tools, "_release_tag", return_value="2026.12.06.123456") as tag:
            self.assertEqual(updates.latest_ytdlp("nightly"), "2026.12.06.123456")
        self.assertIn("nightly-builds", tag.call_args.args[0])

    def test_latest_ytdlp_ignora_tag_estranha(self) -> None:
        with mock.patch.object(tools, "_release_tag", return_value="<html>"):
            self.assertEqual(updates.latest_ytdlp("stable"), "")

    def test_usa_cache_dentro_do_prazo(self) -> None:
        agora = 1_800_000_000.0
        with mock.patch.object(tools, "_release_tag", return_value="2026.12.06"):
            self.assertEqual(updates.latest_ytdlp("stable", now=agora), "2026.12.06")
        with mock.patch.object(tools, "_release_tag", return_value="2026.12.07") as tag:
            self.assertEqual(updates.latest_ytdlp("stable", now=agora + 3600), "2026.12.06")
        tag.assert_not_called()

    def test_consulta_de_novo_depois_do_prazo(self) -> None:
        agora = 1_800_000_000.0
        with mock.patch.object(tools, "_release_tag", return_value="2026.12.06"):
            updates.latest_ytdlp("stable", now=agora)
        with mock.patch.object(tools, "_release_tag", return_value="2026.12.07"):
            self.assertEqual(
                updates.latest_ytdlp("stable", now=agora + updates.CACHE_OK + 1), "2026.12.07"
            )

    def test_force_ignora_cache(self) -> None:
        agora = 1_800_000_000.0
        with mock.patch.object(tools, "_release_tag", return_value="2026.12.06"):
            updates.latest_ytdlp("stable", now=agora)
        with mock.patch.object(tools, "_release_tag", return_value="2026.12.07"):
            self.assertEqual(
                updates.latest_ytdlp("stable", now=agora + 60, force=True), "2026.12.07"
            )

    def test_falha_fica_no_cache_por_uma_hora(self) -> None:
        agora = 1_800_000_000.0
        with mock.patch.object(tools, "_release_tag", side_effect=OSError("sem rede")):
            self.assertEqual(updates.latest_ytdlp("stable", now=agora), "")
        with mock.patch.object(tools, "_release_tag", return_value="2026.12.06") as tag:
            self.assertEqual(updates.latest_ytdlp("stable", now=agora + 600), "")
            tag.assert_not_called()
        with mock.patch.object(tools, "_release_tag", return_value="2026.12.06"):
            self.assertEqual(
                updates.latest_ytdlp("stable", now=agora + updates.CACHE_FAIL + 1), "2026.12.06"
            )

    def test_ytdlp_update_so_quando_mais_nova(self) -> None:
        with mock.patch.object(tools, "_release_tag", return_value="2026.12.06"):
            self.assertEqual(updates.ytdlp_update("2026.12.05"), "2026.12.06")
            self.assertEqual(updates.ytdlp_update("2026.12.06"), "")
            self.assertEqual(updates.ytdlp_update("não instalado"), "")

    def test_latest_app_le_feed_e_ignora_releases_do_linux(self) -> None:
        feed = """
        <entry><link href="https://github.com/dkdloi/zapt/releases/tag/v2026.12.06.1"/></entry>
        <entry><link href="https://github.com/dkdloi/zapt/releases/tag/windows-2026.12.12"/></entry>
        <entry><link href="https://github.com/dkdloi/zapt/releases/tag/windows-2026.12.12.1"/></entry>
        """
        with mock.patch.object(tools, "_request_text", return_value=feed) as req:
            self.assertEqual(updates.latest_app(), "2026.12.12.1")
        self.assertEqual(req.call_args.args[0], updates.APP_FEED)

    def test_latest_app_sem_release_windows(self) -> None:
        feed = '<entry><link href="https://github.com/dkdloi/zapt/releases/tag/v2026.12.06.1"/></entry>'
        with mock.patch.object(tools, "_request_text", return_value=feed):
            self.assertEqual(updates.latest_app(), "")
            self.assertEqual(updates.app_check(), (True, ""))

    def test_app_check_avisa_quando_o_feed_falha(self) -> None:
        with mock.patch.object(tools, "_request_text", side_effect=OSError("sem rede")):
            self.assertEqual(updates.app_check(), (False, ""))
            self.assertEqual(updates.latest_app(), "")

    def test_app_update(self) -> None:
        with mock.patch.object(updates, "latest_app", return_value="2026.12.12.1"):
            self.assertEqual(updates.app_update("2026.12.12"), "2026.12.12.1")
            self.assertEqual(updates.app_update("2026.12.12.1"), "")
            self.assertEqual(updates.app_update("2026.12.13"), "")

    def test_app_release_url(self) -> None:
        self.assertEqual(
            updates.app_release_url("2026.12.12.1"),
            "https://github.com/dkdloi/zapt/releases/tag/windows-2026.12.12.1",
        )
        self.assertEqual(
            updates.app_installer_url("2026.12.12.1"),
            "https://github.com/dkdloi/zapt/releases/download/"
            "windows-2026.12.12.1/Zapt-2026.12.12.1-setup.exe",
        )


if __name__ == "__main__":
    unittest.main()
