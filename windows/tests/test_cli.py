from __future__ import annotations

import io
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

from zapt import cli, convert, history, prefs, tools, updates, ytdlp
from zapt.version import VERSION


class VersionTest(unittest.TestCase):
    def test_version_file_matches_module(self) -> None:
        windows = Path(__file__).resolve().parents[1]
        self.assertEqual((windows / "VERSION").read_text(encoding="utf-8").strip(), VERSION)

    def test_version_output(self) -> None:
        out = io.StringIO()
        with redirect_stdout(out):
            self.assertEqual(cli.main(["--version"]), 0)
        self.assertIn(VERSION, out.getvalue())
        self.assertIn("Windows", out.getvalue())

    def test_no_args_returns_none_for_gui(self) -> None:
        self.assertIsNone(cli.main([]))

    def test_audio_quality(self) -> None:
        self.assertEqual(cli._audio_quality("320"), "320K")
        self.assertEqual(cli._audio_quality("192"), "192K")
        self.assertEqual(cli._audio_quality("melhor"), "0")

    def test_check_updates_mostra_as_duas_versoes(self) -> None:
        nova = "2099.01.01"  # sempre mais nova que VERSION
        out = io.StringIO()
        with mock.patch.object(tools, "tool_version", return_value="2026.12.06"), \
             mock.patch.object(updates, "latest_ytdlp", return_value="2026.12.07") as yt, \
             mock.patch.object(updates, "app_check", return_value=(True, nova)), \
             redirect_stdout(out):
            self.assertEqual(cli.check_updates(), 0)
        texto = out.getvalue()
        self.assertEqual(yt.call_args.args, ("stable",))
        self.assertIn("nova 2026.12.07", texto)
        self.assertIn(f"nova {nova}", texto)
        self.assertIn(f"Zapt-{nova}-setup.exe", texto)

    def test_check_updates_quando_esta_em_dia(self) -> None:
        out = io.StringIO()
        with mock.patch.object(tools, "tool_version", return_value="2026.12.06"), \
             mock.patch.object(updates, "latest_ytdlp", return_value="2026.12.06"), \
             mock.patch.object(updates, "app_check", return_value=(True, VERSION)), \
             redirect_stdout(out):
            self.assertEqual(cli.main(["--verificar-atualizacoes"]), 0)
        self.assertIn("sem versão nova", out.getvalue())

    def test_check_updates_avisa_quando_consulta_falha(self) -> None:
        out = io.StringIO()
        with mock.patch.object(tools, "tool_version", return_value="2026.12.06"), \
             mock.patch.object(updates, "latest_ytdlp", return_value=""), \
             mock.patch.object(updates, "app_check", return_value=(False, "")), \
             redirect_stdout(out):
            cli.check_updates()
        texto = out.getvalue()
        self.assertIn("não consegui consultar", texto)
        self.assertNotIn("sem versão nova", texto)

    def test_check_updates_usa_o_canal_nightly(self) -> None:
        with mock.patch.object(tools, "tool_version", return_value="2026.12.10.232943"), \
             mock.patch.object(updates, "latest_ytdlp", return_value="2026.12.10.232943") as yt, \
             mock.patch.object(updates, "app_check", return_value=(True, VERSION)), \
             redirect_stdout(io.StringIO()):
            cli.check_updates()
        self.assertEqual(yt.call_args.args, ("nightly",))

    def test_loose_path_converts(self) -> None:
        with mock.patch.object(tools, "ensure_tools", return_value={}), \
             mock.patch.object(convert, "convert_file", return_value=Path("saida.mp3")) as conv, \
             redirect_stdout(io.StringIO()):
            code = cli.main(["C:/entrada.mp4", "--preset", "mp3_192"])
        self.assertEqual(code, 0)
        self.assertEqual(conv.call_args.args[0], Path("C:/entrada.mp4"))
        self.assertEqual(conv.call_args.args[1].preset, "mp3_192")


class DownloadTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.file = Path(self.tmp.name) / "a.mp3"
        self.file.write_bytes(b"123")

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def test_download_records_history(self) -> None:
        args = mock.Mock(pasta=None, qualidade="320", playlist=False, legendas=False)
        with mock.patch.object(tools, "ensure_tools", return_value={}), \
             mock.patch.object(prefs, "output_dir", return_value=Path(self.tmp.name)), \
             mock.patch.object(ytdlp, "download", return_value=self.file) as dl, \
             mock.patch.object(history, "add") as add, \
             redirect_stdout(io.StringIO()):
            self.assertEqual(cli.download_urls(["https://a"], "musica", args), 0)
        self.assertEqual(dl.call_args.args[1].audio_quality, "320K")
        self.assertEqual(dl.call_args.args[1].kind, "musica")
        add.assert_called_once()

    def test_download_failure_returns_one(self) -> None:
        args = mock.Mock(pasta=None, qualidade="melhor", playlist=False, legendas=False)
        with mock.patch.object(tools, "ensure_tools", return_value={}), \
             mock.patch.object(prefs, "output_dir", return_value=Path(self.tmp.name)), \
             mock.patch.object(ytdlp, "download", side_effect=tools.ToolError("falhou")), \
             redirect_stdout(io.StringIO()):
            self.assertEqual(cli.download_urls(["https://a"], "video", args), 1)


if __name__ == "__main__":
    unittest.main()
