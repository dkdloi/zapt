from __future__ import annotations

import io
import os
import stat
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

from zapt import cli, convert, paths, prefs, queue, tools, ytdlp


def _fake(path: Path, body: str) -> None:
    path.write_text(body, encoding="utf-8")
    path.chmod(path.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)


@unittest.skipIf(os.name == "nt", "os falsos usam shebang; rodam apenas no Linux")
class IntegrationTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self._old = os.environ.get("ZAPT_DATA_DIR")
        os.environ["ZAPT_DATA_DIR"] = self.tmp.name
        self.tools = paths.tools_dir()
        self.tools.mkdir(parents=True)
        self.output = Path(self.tmp.name) / "saida"
        self.output.mkdir()
        _fake(
            self.tools / "yt-dlp.exe",
            """#!/bin/sh
out=""
prev=""
for arg in "$@"; do
  if [ "$prev" = "-P" ]; then out="$arg"; fi
  prev="$arg"
done
if [ -n "$FAKE_429_ONCE" ]; then
  count_file="$FAKE_COUNT"
  n=$(cat "$count_file" 2>/dev/null || echo 0)
  n=$((n + 1))
  echo "$n" > "$count_file"
  if [ "$n" -eq 1 ]; then
    echo "ERROR: HTTP Error 429: Too Many Requests" >&2
    exit 1
  fi
fi
echo "[download]  50,0% of 1MiB"
echo "[download] 100% of 1MiB"
echo "[download] Destination: $out/baixado.mp3"
: > "$out/baixado.mp3"
""",
        )
        _fake(self.tools / "ffprobe.exe", "#!/bin/sh\necho 10.0\n")
        _fake(
            self.tools / "ffmpeg.exe",
            """#!/bin/sh
last=""
for arg in "$@"; do last="$arg"; done
echo "time=00:00:05.00"
: > "$last"
""",
        )

    def tearDown(self) -> None:
        if self._old is None:
            os.environ.pop("ZAPT_DATA_DIR", None)
        else:
            os.environ["ZAPT_DATA_DIR"] = self._old
        os.environ.pop("FAKE_429_ONCE", None)
        os.environ.pop("FAKE_COUNT", None)
        self.tmp.cleanup()

    def test_download_streams_progress_and_finds_file(self) -> None:
        seen: list[float] = []
        saved = ytdlp.download(
            "https://exemplo/video",
            ytdlp.DownloadOptions(kind="musica", output_dir=self.output),
            progress=seen.append,
        )
        self.assertEqual(saved, self.output / "baixado.mp3")
        self.assertIn(50.0, seen)
        self.assertIn(100.0, seen)

    def test_download_retries_429(self) -> None:
        count = Path(self.tmp.name) / "count"
        os.environ["FAKE_429_ONCE"] = "1"
        os.environ["FAKE_COUNT"] = str(count)
        saved = ytdlp.download(
            "https://exemplo/video",
            ytdlp.DownloadOptions(kind="musica", output_dir=self.output, retry_pause=0),
        )
        self.assertEqual(saved, self.output / "baixado.mp3")
        self.assertEqual(count.read_text(encoding="utf-8").strip(), "2")

    def test_convert_runs_fake_ffmpeg(self) -> None:
        source = self.output / "entrada.mp4"
        source.write_bytes(b"x")
        seen: list[float] = []
        target = convert.convert_file(
            source,
            convert.ConvertOptions(preset="mp3_192"),
            progress=seen.append,
        )
        self.assertTrue(target.is_file())
        self.assertEqual(target.suffix, ".mp3")
        self.assertIn(50.0, seen)

    def test_queue_resume_stops_on_permanent_error(self) -> None:
        _fake(
            self.tools / "yt-dlp.exe",
            "#!/bin/sh\necho 'ERROR: falha definitiva' >&2\nexit 1\n",
        )
        os.environ["ZAPT_NO_DOWNLOAD"] = "1"
        fila = paths.queue_path()
        queue.add("https://exemplo/x", "musica", path=fila)
        with mock.patch.object(prefs, "output_dir", return_value=self.output), \
                redirect_stdout(io.StringIO()):
            code = cli.resume_queue(mock.Mock())
        self.assertEqual(code, 0)
        self.assertEqual(queue.items(fila)[0]["status"], "erro")
        os.environ.pop("ZAPT_NO_DOWNLOAD", None)


if __name__ == "__main__":
    unittest.main()
