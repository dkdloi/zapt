"""Conversão com ffmpeg: presets de redes sociais, áudio, recorte e pasta.

Os argumentos são montados como lista; nada é passado por shell.
"""

from __future__ import annotations

import os
import re
import subprocess
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Iterable

from . import tools
from .tools import ToolError

Progress = Callable[[float], None]
Log = Callable[[str], None]

MEDIA_EXTENSIONS = {
    ".mp4",
    ".mkv",
    ".webm",
    ".mov",
    ".avi",
    ".m4v",
    ".wmv",
    ".mp3",
    ".m4a",
    ".aac",
    ".wav",
    ".flac",
    ".ogg",
    ".opus",
}

PRESETS: dict[str, dict] = {
    "discord_video": {
        "label": "Discord (vídeo, até 720p)",
        "ext": ".mp4",
        "kind": "video",
        "args": [
            "-vf",
            "scale='min(1280,iw)':-2",
            "-c:v",
            "libx264",
            "-preset",
            "veryfast",
            "-crf",
            "28",
            "-c:a",
            "aac",
            "-b:a",
            "128k",
            "-movflags",
            "+faststart",
        ],
    },
    "whatsapp_video": {
        "label": "WhatsApp (vídeo, até 720p)",
        "ext": ".mp4",
        "kind": "video",
        "args": [
            "-vf",
            "scale='min(1280,iw)':-2",
            "-c:v",
            "libx264",
            "-preset",
            "veryfast",
            "-crf",
            "30",
            "-c:a",
            "aac",
            "-b:a",
            "96k",
            "-movflags",
            "+faststart",
        ],
    },
    "twitter_video": {
        "label": "X/Twitter (vídeo, até 720p)",
        "ext": ".mp4",
        "kind": "video",
        "args": [
            "-vf",
            "scale='min(1280,iw)':-2",
            "-c:v",
            "libx264",
            "-preset",
            "veryfast",
            "-crf",
            "26",
            "-c:a",
            "aac",
            "-b:a",
            "128k",
            "-movflags",
            "+faststart",
        ],
    },
    "instagram_video": {
        "label": "Instagram (vídeo quadrado)",
        "ext": ".mp4",
        "kind": "video",
        "args": [
            "-vf",
            "scale=1080:1080:force_original_aspect_ratio=decrease,pad=1080:1080:(ow-iw)/2:(oh-ih)/2",
            "-c:v",
            "libx264",
            "-preset",
            "veryfast",
            "-crf",
            "27",
            "-c:a",
            "aac",
            "-b:a",
            "128k",
            "-movflags",
            "+faststart",
        ],
    },
    "mp3_320": {
        "label": "MP3 320 kbps",
        "ext": ".mp3",
        "kind": "audio",
        "args": ["-vn", "-c:a", "libmp3lame", "-b:a", "320k"],
    },
    "mp3_192": {
        "label": "MP3 192 kbps",
        "ext": ".mp3",
        "kind": "audio",
        "args": ["-vn", "-c:a", "libmp3lame", "-b:a", "192k"],
    },
    "mp3_128": {
        "label": "MP3 128 kbps",
        "ext": ".mp3",
        "kind": "audio",
        "args": ["-vn", "-c:a", "libmp3lame", "-b:a", "128k"],
    },
    "m4a": {
        "label": "M4A (AAC 192 kbps)",
        "ext": ".m4a",
        "kind": "audio",
        "args": ["-vn", "-c:a", "aac", "-b:a", "192k"],
    },
}


@dataclass
class ConvertOptions:
    preset: str = "discord_video"
    output_dir: Path | None = None
    clip_start: float | None = None
    clip_end: float | None = None
    normalize: bool = False
    cut_silence: bool = False
    overwrite: bool = False
    recursive: bool = False


def preset_labels() -> list[tuple[str, str]]:
    return [(key, value["label"]) for key, value in PRESETS.items()]


def unique_path(path: Path) -> Path:
    if not path.exists():
        return path
    stem, suffix = path.stem, path.suffix
    for number in range(2, 1000):
        candidate = path.with_name(f"{stem} ({number}){suffix}")
        if not candidate.exists():
            return candidate
    raise ToolError(f"Não foi possível escolher um nome livre para {path.name}.")


def output_path(source: Path, opts: ConvertOptions) -> Path:
    preset = PRESETS[opts.preset]
    folder = opts.output_dir or source.parent
    suffix = "-" + opts.preset.replace("_", "-")
    target = folder / f"{source.stem}{suffix}{preset['ext']}"
    return target if opts.overwrite else unique_path(target)


def build_convert_args(source: Path, target: Path, opts: ConvertOptions) -> list[str]:
    preset = PRESETS[opts.preset]
    args = ["-hide_banner", "-nostdin", "-y", "-i", str(source)]
    if opts.clip_start is not None:
        args += ["-ss", str(opts.clip_start)]
    if opts.clip_end is not None:
        args += ["-to", str(opts.clip_end)]
    filters: list[str] = []
    if opts.normalize:
        filters.append("loudnorm=I=-16:TP=-1.5:LRA=11")
    if opts.cut_silence:
        filters.append(
            "silenceremove=start_periods=1:start_duration=0.5:"
            "start_threshold=-50dB:stop_periods=-1:stop_duration=0.5:"
            "stop_threshold=-50dB"
        )
    if filters:
        args += ["-af", ",".join(filters)]
    args += list(preset["args"])
    args.append(str(target))
    return args


def _creationflags() -> int:
    if os.name == "nt":
        return getattr(subprocess, "CREATE_NO_WINDOW", 0)
    return 0


def probe_duration(source: Path) -> float | None:
    result = tools.run_tool(
        "ffprobe.exe",
        [
            "-v",
            "error",
            "-show_entries",
            "format=duration",
            "-of",
            "default=nw=1:nk=1",
            str(source),
        ],
        timeout=60,
    )
    try:
        return float((result.stdout or "").strip())
    except ValueError:
        return None


_TIME = re.compile(r"time=(\d+):(\d+):(\d+(?:\.\d+)?)")


def _run_ffmpeg(args: list[str], duration: float | None, progress: Progress | None, log: Log | None):
    exe = tools.tool_paths()["ffmpeg.exe"]
    if not exe.is_file():
        raise ToolError("O ffmpeg não foi baixado ainda.")
    process = subprocess.Popen(
        [str(exe), *args],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        encoding="utf-8",
        errors="replace",
        bufsize=1,
        creationflags=_creationflags(),
    )
    lines: list[str] = []
    assert process.stdout is not None
    with process.stdout:
        for raw in process.stdout:
            line = raw.rstrip("\r\n")
            if line:
                lines.append(line)
                if log:
                    log(line)
            match = _TIME.search(line)
            if match and duration and progress:
                seconds = int(match.group(1)) * 3600 + int(match.group(2)) * 60 + float(match.group(3))
                progress(min(100.0, seconds / duration * 100))
    rc = process.wait()
    if rc != 0:
        raise ToolError("\n".join(lines[-8:])[-1200:] or f"ffmpeg terminou com código {rc}.")


def convert_file(
    source: Path,
    opts: ConvertOptions,
    progress: Progress | None = None,
    log: Log | None = None,
) -> Path:
    source = Path(source)
    if not source.is_file():
        raise ToolError(f"Arquivo não encontrado: {source}")
    if opts.preset not in PRESETS:
        raise ToolError(f"Preset desconhecido: {opts.preset}")
    target = output_path(source, opts)
    target.parent.mkdir(parents=True, exist_ok=True)
    duration = probe_duration(source)
    _run_ffmpeg(build_convert_args(source, target, opts), duration, progress, log)
    return target


def convert_folder(
    folder: Path,
    opts: ConvertOptions,
    progress: Progress | None = None,
    log: Log | None = None,
) -> tuple[list[Path], list[tuple[Path, str]]]:
    folder = Path(folder)
    if not folder.is_dir():
        raise ToolError(f"Pasta não encontrada: {folder}")
    iterator: Iterable[Path] = folder.rglob("*") if opts.recursive else folder.glob("*")
    files = sorted(p for p in iterator if p.is_file() and p.suffix.lower() in MEDIA_EXTENSIONS)
    done: list[Path] = []
    errors: list[tuple[Path, str]] = []
    for index, source in enumerate(files, start=1):
        if log:
            log(f"[{index}/{len(files)}] {source.name}")
        try:
            done.append(convert_file(source, opts, progress=progress, log=log))
        except Exception as exc:  # continua a pasta mesmo com um arquivo ruim
            errors.append((source, str(exc)))
    return done, errors
