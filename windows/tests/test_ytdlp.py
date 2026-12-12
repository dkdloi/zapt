from __future__ import annotations

import tempfile
import unittest
from pathlib import Path
from unittest import mock

from zapt import ytdlp


class ArgsTest(unittest.TestCase):
    def test_music_args(self) -> None:
        opts = ytdlp.DownloadOptions(
            kind="musica",
            quality="320",
            audio_quality="320K",
            cookies="firefox",
            output_dir=Path("C:/Saida"),
            name_tpl="canal",
        )
        args = ytdlp.build_download_args("https://exemplo/video", opts)
        self.assertIn("-x", args)
        self.assertIn("--audio-format", args)
        self.assertIn("mp3", args)
        self.assertIn("320K", args)
        self.assertIn("--no-playlist", args)
        self.assertIn("--cookies-from-browser", args)
        self.assertIn("%(uploader).60B", " ".join(args))
        self.assertNotIn("--write-subs", args)
        self.assertEqual(args[-1], "https://exemplo/video")

    def test_video_args_and_quality(self) -> None:
        opts = ytdlp.DownloadOptions(
            kind="video",
            quality="720p",
            subtitles=True,
            playlist=True,
            output_dir=Path("C:/Saida"),
        )
        args = ytdlp.build_download_args("https://exemplo/video", opts)
        self.assertIn("--yes-playlist", args)
        self.assertNotIn("--no-playlist", args)
        joined = " ".join(args)
        self.assertIn("height<=720", joined)
        self.assertIn("--merge-output-format", args)
        self.assertIn("--write-subs", args)
        self.assertIn("--no-write-auto-subs", args)
        self.assertIn("pt-BR,pt,en", args)

    def test_url_cannot_inject_shell(self) -> None:
        url = "https://exemplo/video; rm -rf C:\\"
        args = ytdlp.build_download_args(url, ytdlp.DownloadOptions(kind="video"))
        self.assertEqual(args[-1], url)
        self.assertNotIn(";", " ".join(args[:-1]))

    def test_video_format_fallbacks(self) -> None:
        self.assertIn("height<=1080", ytdlp.video_format("1080"))
        self.assertIn("height<=480", ytdlp.video_format("480p"))
        self.assertIn("bv*[ext=mp4]", ytdlp.video_format("melhor"))

    def test_name_templates(self) -> None:
        self.assertTrue(ytdlp.name_template_for("data").startswith("%(uploaddate)s"))
        self.assertTrue(ytdlp.name_template_for("artista").startswith("%(artist,uploader).60B"))
        self.assertTrue(ytdlp.name_template_for("desconhecido").startswith("%(title)"))


class ProgressTest(unittest.TestCase):
    def test_parse_progress(self) -> None:
        self.assertEqual(ytdlp.parse_progress("[download]  42,5% of 10MiB"), 42.5)
        self.assertIsNone(ytdlp.parse_progress("[download] Destination: video.mp4"))

    def test_format_size(self) -> None:
        self.assertEqual(ytdlp.format_size(None), "tamanho desconhecido")
        self.assertEqual(ytdlp.format_size(512), "512 B")
        self.assertIn("MB", ytdlp.format_size(5 * 1024 * 1024))

    def test_estimate_size(self) -> None:
        self.assertEqual(ytdlp.estimate_size({"filesize": 1234}), 1234)
        self.assertEqual(ytdlp.estimate_size({"filesize_approx": 99}), 99)
        self.assertEqual(ytdlp.estimate_size({"tbr": 800}, duration=10), 1000000)
        self.assertIsNone(ytdlp.estimate_size({}))

    def test_quality_choices_video(self) -> None:
        info = {
            "duration": 10,
            "formats": [
                {"height": 1080, "vcodec": "avc1", "filesize": 1000},
                {"height": 720, "vcodec": "avc1", "filesize": 500},
                {"height": None, "vcodec": "none", "filesize": 10},
            ],
        }
        choices = ytdlp.quality_choices(info, "video")
        values = [c["value"] for c in choices]
        self.assertIn("melhor", values)
        self.assertIn("1080p", values)
        self.assertIn("720p", values)

    def test_find_downloaded_from_log(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            target = Path(tmp) / "Video.mp4"
            target.write_bytes(b"x")
            log = f"[download] Destination: {target}\n[download] 100% of 1MiB"
            self.assertEqual(ytdlp.find_downloaded(Path(tmp), "https://x", log), target)

    def test_entries_playlist(self) -> None:
        info = {"_type": "playlist", "entries": [{"id": "a"}, None, {"id": "b"}]}
        self.assertEqual(len(ytdlp.entries(info)), 2)
        self.assertEqual(ytdlp.entries({"id": "x"}), [{"id": "x"}])


class DownloadErrorTest(unittest.TestCase):
    def test_download_explains_wine_failure(self) -> None:
        detail = (
            "[PYI-1000:ERROR] Security validation failure: "
            "unexpected name of application's home directory!"
        )
        with tempfile.TemporaryDirectory() as tmp:
            opts = ytdlp.DownloadOptions(
                kind="musica", output_dir=Path(tmp), retries=1
            )
            with mock.patch.object(
                ytdlp, "_stream", return_value=(1, [detail])
            ), mock.patch.object(ytdlp.tools, "is_wine", return_value=True):
                with self.assertRaises(ytdlp.ToolError) as ctx:
                    ytdlp.download("https://exemplo/video", opts)
        message = str(ctx.exception)
        self.assertIn("Wine", message)
        self.assertIn("ZAPT_NO_DOWNLOAD=1", message)
        self.assertIn(detail, message)


if __name__ == "__main__":
    unittest.main()
