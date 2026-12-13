from __future__ import annotations

import hashlib
import io
import os
import subprocess
import tempfile
import unittest
import urllib.error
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

    def test_parse_sums_le_formato_sha256sum(self) -> None:
        text = (
            "a" * 64 + "  yt-dlp.exe\n"
            + "b" * 64 + " *ffmpeg-master-latest-win64-gpl.zip\n"
            + "linha sem hash\n"
            + "c" * 63 + "  curto.exe\n"
        )
        sums = tools._parse_sums(text)
        self.assertEqual(sums["yt-dlp.exe"], "a" * 64)
        self.assertEqual(sums["ffmpeg-master-latest-win64-gpl.zip"], "b" * 64)
        self.assertNotIn("curto.exe", sums)

    def test_find_asset_na_pagina_monta_url_do_release(self) -> None:
        with mock.patch.object(tools, "_release_tag", return_value="2026.12.06"), mock.patch.object(
            tools, "_request_text", return_value="d" * 64 + "  yt-dlp.exe\n"
        ):
            asset = tools.find_asset_na_pagina(tools.YTDLP_PAGE, tools.YTDLP_SUMS, "yt-dlp.exe")
        self.assertEqual(asset.tag, "2026.12.06")
        self.assertEqual(asset.sha256, "d" * 64)
        self.assertEqual(
            asset.url,
            "https://github.com/yt-dlp/yt-dlp/releases/download/2026.12.06/yt-dlp.exe",
        )

    def test_find_asset_na_pagina_exige_checksum(self) -> None:
        with mock.patch.object(tools, "_release_tag", return_value="x"), mock.patch.object(
            tools, "_request_text", return_value=""
        ):
            with self.assertRaises(tools.ToolError):
                tools.find_asset_na_pagina(tools.YTDLP_PAGE, tools.YTDLP_SUMS, "yt-dlp.exe")

    def test_update_ytdlp_baixa_so_o_ytdlp(self) -> None:
        asset = tools.Asset(
            "yt-dlp.exe", "https://exemplo/yt-dlp.exe", "a" * 64, "2026.12.06"
        )

        def fake_download(url: str, target: Path, sha: str, progress=None) -> Path:
            Path(target).write_bytes(b"versao nova")
            return Path(target)

        with mock.patch.object(tools, "resolve_asset", return_value=asset), mock.patch.object(
            tools, "download_file", side_effect=fake_download
        ) as download:
            path = tools.update_ytdlp()
        self.assertEqual(path.read_bytes(), b"versao nova")
        self.assertEqual(tools._read_stamp()["yt-dlp"], "2026.12.06")
        self.assertEqual(download.call_args.args[0], "https://exemplo/yt-dlp.exe")

    def test_resolve_asset_usa_pagina_quando_api_falha(self) -> None:
        erro = urllib.error.HTTPError("https://api", 403, "rate limit", None, None)
        esperado = tools.Asset("yt-dlp.exe", "https://exemplo/yt-dlp.exe", "e" * 64, "x")
        with mock.patch.object(tools, "find_asset", side_effect=erro), mock.patch.object(
            tools, "find_asset_na_pagina", return_value=esperado
        ):
            asset = tools.resolve_asset(
                tools.YTDLP_API, tools.YTDLP_PAGE, tools.YTDLP_SUMS, "yt-dlp.exe"
            )
        self.assertIs(asset, esperado)

    def test_resolve_asset_mostra_os_dois_erros(self) -> None:
        erro = urllib.error.HTTPError("https://api", 403, "rate limit", None, None)
        with mock.patch.object(tools, "find_asset", side_effect=erro), mock.patch.object(
            tools, "find_asset_na_pagina", side_effect=tools.ToolError("pagina fora")
        ):
            with self.assertRaises(tools.ToolError) as ctx:
                tools.resolve_asset(
                    tools.YTDLP_API, tools.YTDLP_PAGE, tools.YTDLP_SUMS, "yt-dlp.exe"
                )
        self.assertIn("rate limit", str(ctx.exception))
        self.assertIn("pagina fora", str(ctx.exception))

    def test_release_tag_le_redirecionamento(self) -> None:
        class Resposta:
            def __enter__(self) -> "Resposta":
                return self

            def __exit__(self, *exc: object) -> bool:
                return False

            def geturl(self) -> str:
                return "https://github.com/yt-dlp/yt-dlp/releases/tag/2026.12.06"

        with mock.patch.object(tools.urllib.request, "urlopen", return_value=Resposta()):
            self.assertEqual(tools._release_tag(tools.YTDLP_PAGE), "2026.12.06")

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

    def test_ssl_context_usa_certifi(self) -> None:
        fake_certifi = mock.MagicMock()
        fake_certifi.where.return_value = "C:/zapt/cacert.pem"
        fake_ctx = mock.MagicMock()
        with mock.patch.object(tools, "certifi", fake_certifi), mock.patch.object(
            tools.ssl, "create_default_context", return_value=fake_ctx
        ):
            ctx = tools._ssl_context()
        self.assertIs(ctx, fake_ctx)
        fake_ctx.load_verify_locations.assert_called_once_with(cafile="C:/zapt/cacert.pem")

    def test_ssl_context_sem_certifi(self) -> None:
        with mock.patch.object(tools, "certifi", None):
            self.assertIsNone(tools._ssl_context())

    def test_request_json_passa_contexto_ssl(self) -> None:
        class Resposta:
            def __enter__(self) -> io.BytesIO:
                return io.BytesIO(b'{"tag_name": "x"}')

            def __exit__(self, *exc: object) -> bool:
                return False

        sentinel = object()
        with mock.patch.object(tools, "_ssl_context", return_value=sentinel), mock.patch.object(
            tools.urllib.request, "urlopen", return_value=Resposta()
        ) as urlopen:
            data = tools._request_json("https://exemplo/releases/latest")
        self.assertEqual(data, {"tag_name": "x"})
        self.assertIs(urlopen.call_args.kwargs["context"], sentinel)

    def test_download_file_passa_contexto_ssl(self) -> None:
        class Resposta:
            headers = {"Content-Length": "3"}

            def __init__(self) -> None:
                self._buf = io.BytesIO(b"abc")

            def read(self, size: int = -1) -> bytes:
                return self._buf.read(size)

            def __enter__(self) -> "Resposta":
                return self

            def __exit__(self, *exc: object) -> bool:
                return False

        target = Path(self.tmp.name) / "destino.bin"
        sentinel = object()
        with mock.patch.object(tools, "_ssl_context", return_value=sentinel), mock.patch.object(
            tools.urllib.request, "urlopen", return_value=Resposta()
        ) as urlopen:
            tools.download_file(
                "https://exemplo/yt-dlp.exe",
                target,
                hashlib.sha256(b"abc").hexdigest(),
            )
        self.assertEqual(target.read_bytes(), b"abc")
        self.assertIs(urlopen.call_args.kwargs["context"], sentinel)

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

    def test_is_wine_false_fora_do_windows(self) -> None:
        if os.name == "nt":
            self.skipTest("roda no Windows de verdade")
        self.assertFalse(tools.is_wine())

    def test_explain_failure_wine(self) -> None:
        detail = (
            "[PYI-608:ERROR] Security validation failure: "
            "unexpected name of application's home directory!"
        )
        with mock.patch.object(tools, "is_wine", return_value=True):
            message = tools.explain_failure("yt-dlp.exe", detail)
        self.assertIn("Wine", message)
        self.assertIn("2026.10.26", message)
        self.assertIn("ZAPT_NO_DOWNLOAD=1", message)
        self.assertIn(detail, message)

    def test_explain_failure_sem_wine(self) -> None:
        detail = "ERROR: algo deu errado"
        with mock.patch.object(tools, "is_wine", return_value=True):
            self.assertEqual(tools.explain_failure("ffmpeg.exe", detail), detail)

    def test_run_tool_explains_wine_failure(self) -> None:
        base = paths.tools_dir()
        base.mkdir(parents=True, exist_ok=True)
        exe = base / "yt-dlp.exe"
        exe.write_bytes(b"x")
        detail = "[PYI-1:ERROR] Security validation failure: nome inesperado"
        fake = subprocess.CompletedProcess([str(exe)], 1, "", detail)
        with mock.patch.object(tools, "is_wine", return_value=True), mock.patch.object(
            tools.subprocess, "run", return_value=fake
        ):
            with self.assertRaises(tools.ToolError) as ctx:
                tools.run_tool("yt-dlp.exe", ["--version"], check=True)
        self.assertIn("Security validation failure", str(ctx.exception))
        self.assertIn("ZAPT_NO_DOWNLOAD=1", str(ctx.exception))


if __name__ == "__main__":
    unittest.main()
