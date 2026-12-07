from __future__ import annotations

import tempfile
import unittest
from pathlib import Path
from unittest import mock

from zapt import convert


class ConvertTest(unittest.TestCase):
    def test_presets_have_labels_and_args(self) -> None:
        labels = dict(convert.preset_labels())
        self.assertIn("discord_video", labels)
        self.assertIn("mp3_192", labels)
        for key, preset in convert.PRESETS.items():
            self.assertTrue(preset["args"], key)
            self.assertTrue(preset["ext"].startswith("."), key)

    def test_unique_path(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            first = Path(tmp) / "a-discord-video.mp4"
            first.write_bytes(b"1")
            second = convert.unique_path(first)
            self.assertEqual(second.name, "a-discord-video (2).mp4")
            second.write_bytes(b"2")
            self.assertEqual(convert.unique_path(first).name, "a-discord-video (3).mp4")

    def test_output_path_suffix(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp) / "Video.mp4"
            src.write_bytes(b"x")
            opts = convert.ConvertOptions(preset="mp3_192")
            target = convert.output_path(src, opts)
            self.assertEqual(target.name, "Video-mp3-192.mp3")
            self.assertEqual(target.parent, src.parent)

    def test_build_args_are_a_list_and_combine_filters(self) -> None:
        src = Path("C:/entrada.mp4")
        target = Path("C:/saida.mp4")
        opts = convert.ConvertOptions(
            preset="discord_video",
            clip_start=10,
            clip_end=20,
            normalize=True,
            cut_silence=True,
        )
        args = convert.build_convert_args(src, target, opts)
        self.assertIn("-i", args)
        self.assertEqual(args[args.index("-i") + 1], str(src))
        self.assertIn("-ss", args)
        self.assertIn("-to", args)
        joined = " ".join(args)
        self.assertIn("loudnorm", joined)
        self.assertIn("silenceremove", joined)
        self.assertIn("libx264", joined)
        self.assertEqual(args[-1], str(target))
        self.assertNotIn(";", joined)

    def test_convert_folder_selects_media(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            (folder / "a.mp4").write_bytes(b"a")
            (folder / "b.MP3").write_bytes(b"b")
            (folder / "c.txt").write_bytes(b"c")
            sub = folder / "sub"
            sub.mkdir()
            (sub / "d.mkv").write_bytes(b"d")
            opts = convert.ConvertOptions(preset="mp3_128", recursive=False)
            with mock.patch.object(convert, "convert_file", side_effect=lambda p, o, **k: Path(p)) as fn:
                done, errors = convert.convert_folder(folder, opts)
            self.assertEqual(len(done), 2)
            self.assertFalse(errors)
            self.assertEqual(fn.call_count, 2)

    def test_convert_folder_continues_after_error(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            (folder / "a.mp4").write_bytes(b"a")
            (folder / "b.mp4").write_bytes(b"b")
            opts = convert.ConvertOptions(preset="mp3_128")
            calls = []

            def fake(path, opts_, **kwargs):
                calls.append(path)
                if path.name == "a.mp4":
                    raise RuntimeError("boom")
                return path

            with mock.patch.object(convert, "convert_file", side_effect=fake):
                done, errors = convert.convert_folder(folder, opts)
            self.assertEqual(len(done), 1)
            self.assertEqual(len(errors), 1)
            self.assertEqual(errors[0][1], "boom")


if __name__ == "__main__":
    unittest.main()
