"""Integração com o yt-dlp: escolha de formato, estimativa e download.

Tudo é passado como lista de argumentos (sem shell), então títulos e URLs não
viram comandos. O download usa --newline para o progresso chegar linha a linha.
"""

from __future__ import annotations

import json
import os
import re
import subprocess
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable, Iterable

from . import tools
from .tools import ToolError

Progress = Callable[[float], None]
Log = Callable[[str], None]

_PCT = re.compile(r"\[download\]\s+(\d+(?:[.,]\d+)?)%")


@dataclass
class DownloadOptions:
    kind: str = "musica"  # musica | video
    quality: str = "melhor"
    audio_format: str = "mp3"
    audio_quality: str = "0"
    playlist: bool = False
    subtitles: bool = False
    subtitle_langs: tuple[str, ...] = ("pt-BR", "pt", "en")
    cookies: str = ""
    output_dir: Path = field(default_factory=lambda: Path.cwd())
    name_tpl: str = "titulo"
    meta_clean: bool = True
    retries: int = 3
    retry_pause: float = 5.0


def name_template_for(style: str) -> str:
    styles = {
        "titulo": "%(title).120B.%(ext)s",
        "canal": "%(uploader).60B - %(title).120B.%(ext)s",
        "data": "%(uploaddate)s - %(title).120B.%(ext)s",
        "artista": "%(artist,uploader).60B - %(title).120B.%(ext)s",
    }
    return styles.get(style, styles["titulo"])


def video_format(quality: str) -> str:
    if quality in ("melhor", "best", ""):
        return "bv*[ext=mp4]+ba[ext=m4a]/b[ext=mp4]/bv*+ba/b"
    match = re.fullmatch(r"(\d{3,4})p?", quality)
    if not match:
        return "bv*[ext=mp4]+ba[ext=m4a]/b[ext=mp4]/bv*+ba/b"
    h = int(match.group(1))
    return (
        f"bv*[height<={h}][ext=mp4]+ba[ext=m4a]/"
        f"b[height<={h}][ext=mp4]/"
        f"bv*[height<={h}]+ba/b[height<={h}]"
    )


def build_download_args(url: str, opts: DownloadOptions) -> list[str]:
    args: list[str] = [
        "--no-warnings",
        "--newline",
        "--progress",
        "--retries",
        "3",
        "--fragment-retries",
        "3",
        "-P",
        str(opts.output_dir),
        "-o",
        name_template_for(opts.name_tpl),
    ]
    args.append("--yes-playlist" if opts.playlist else "--no-playlist")

    if opts.cookies:
        args += ["--cookies-from-browser", opts.cookies]

    if opts.kind == "musica":
        args += [
            "-x",
            "--audio-format",
            opts.audio_format or "mp3",
            "--audio-quality",
            opts.audio_quality or "0",
        ]
        if opts.meta_clean:
            args += [
                "--embed-metadata",
                "--embed-thumbnail",
                "--convert-thumbnails",
                "jpg",
            ]
    else:
        args += ["-f", video_format(opts.quality), "--merge-output-format", "mp4"]
        if opts.subtitles:
            args += [
                "--write-subs",
                "--no-write-auto-subs",
                "--sub-langs",
                ",".join(opts.subtitle_langs),
                "--convert-subs",
                "srt",
            ]
    args.append(url)
    return args


def parse_progress(line: str) -> float | None:
    match = _PCT.search(line)
    if not match:
        return None
    try:
        return float(match.group(1).replace(",", "."))
    except ValueError:
        return None


def _creationflags() -> int:
    if os.name == "nt":
        return getattr(subprocess, "CREATE_NO_WINDOW", 0)
    return 0


def _stream(args: list[str], progress: Progress | None = None, log: Log | None = None):
    exe = tools.tool_paths()["yt-dlp.exe"]
    if not exe.is_file():
        raise ToolError("O yt-dlp não foi baixado ainda.")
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
            pct = parse_progress(line)
            if pct is not None and progress:
                progress(pct)
    return process.wait(), lines


def download(
    url: str,
    opts: DownloadOptions,
    progress: Progress | None = None,
    log: Log | None = None,
) -> Path | None:
    """Baixa uma URL e devolve o arquivo criado (quando dá para descobrir)."""
    args = build_download_args(url, opts)
    attempts = max(1, int(opts.retries))
    last_text = ""
    output_dir = Path(opts.output_dir)
    before = set(output_dir.iterdir()) if output_dir.is_dir() else set()
    for attempt in range(1, attempts + 1):
        rc, lines = _stream(args, progress=progress, log=log)
        last_text = "\n".join(lines)
        if rc == 0:
            new_files = [
                item
                for item in output_dir.iterdir()
                if item.is_file()
                and item not in before
                and item.suffix.lower() not in (".part", ".ytdl")
            ]
            if new_files:
                return max(new_files, key=lambda item: item.stat().st_mtime)
            return find_downloaded(opts.output_dir, url, log_text=last_text)
        retry = "429" in last_text or "Too Many Requests" in last_text
        if retry and attempt < attempts:
            if log:
                log(f"Tentativa {attempt} bloqueada pelo site (429); tentando de novo...")
            time.sleep(opts.retry_pause)
            continue
        raise ToolError(
            tools.explain_failure(
                "yt-dlp.exe",
                _clean_error(last_text) or f"yt-dlp terminou com código {rc}.",
            )
        )
    raise ToolError(
        tools.explain_failure(
            "yt-dlp.exe", _clean_error(last_text) or "Falha no download."
        )
    )


def _clean_error(text: str) -> str:
    lines = [ln for ln in text.splitlines() if ln.strip()]
    return "\n".join(lines[-8:])[-1200:]


def find_downloaded(output_dir: Path, url: str, log_text: str = "") -> Path | None:
    """Descobre o arquivo final pelo log, sem adivinhar pelo título."""
    candidates: list[Path] = []
    for line in log_text.splitlines():
        match = re.search(r"Destination:\s*(.+)$", line)
        if match:
            candidates.append(Path(match.group(1).strip()))
        match = re.search(r"Merging formats into \"(.+)\"", line)
        if match:
            candidates.append(Path(match.group(1)))
        match = re.search(r"Extracting audio from (.+)$", line)
        if match:
            candidates.append(Path(match.group(1)))
    for path in reversed(candidates):
        if path.is_file():
            return path
    if output_dir.is_dir():
        recent = sorted(
            (p for p in output_dir.iterdir() if p.is_file()),
            key=lambda p: p.stat().st_mtime,
            reverse=True,
        )
        if recent:
            return recent[0]
    return None


def probe(url: str, cookies: str = "", timeout: int = 120) -> dict:
    args = ["-J", "--no-warnings", "--skip-download"]
    if cookies:
        args += ["--cookies-from-browser", cookies]
    args.append(url)
    result = tools.run_tool("yt-dlp.exe", args, timeout=timeout, check=True)
    try:
        return json.loads(result.stdout)
    except ValueError as exc:
        raise ToolError("O yt-dlp devolveu uma resposta que não é JSON.") from exc


def entries(info: dict) -> list[dict]:
    if info.get("_type") == "playlist":
        return [item for item in info.get("entries") or [] if item]
    return [info]


def format_size(size: float | int | None) -> str:
    if not size:
        return "tamanho desconhecido"
    value = float(size)
    for unit in ("B", "KB", "MB", "GB"):
        if value < 1024 or unit == "GB":
            if unit == "B":
                return f"{int(value)} B"
            return f"{value:.1f} {unit}".replace(".", ",")
        value /= 1024
    return f"{value:.1f} GB"


def estimate_size(fmt: dict, duration: float | None = None) -> int | None:
    for key in ("filesize", "filesize_approx"):
        value = fmt.get(key)
        if isinstance(value, (int, float)) and value > 0:
            return int(value)
    tbr = fmt.get("tbr")
    if tbr and duration:
        return int(float(tbr) * 1000 / 8 * float(duration))
    return None


def quality_choices(info: dict, kind: str) -> list[dict]:
    """Lista de qualidades para a interface, com tamanho estimado."""
    item = entries(info)[0] if entries(info) else {}
    duration = item.get("duration")
    choices: list[dict] = []
    if kind == "musica":
        for label, br in (("Melhor", None), ("320 kbps", 320), ("192 kbps", 192), ("128 kbps", 128)):
            size = None
            if br:
                size = int(br * 1000 / 8 * float(duration)) if duration else None
            choices.append({"value": label.lower().split()[0], "label": label, "size": size})
        return choices

    heights = sorted(
        {
            int(f["height"])
            for f in item.get("formats") or []
            if f.get("height") and f.get("vcodec") not in (None, "none")
        },
        reverse=True,
    )
    choices.append({"value": "melhor", "label": "Melhor", "size": estimate_size(item, duration)})
    for h in heights[:4]:
        same = [
            f
            for f in item.get("formats") or []
            if f.get("height") == h and f.get("vcodec") not in (None, "none")
        ]
        best = max(same, key=lambda f: estimate_size(f, duration) or 0) if same else None
        choices.append(
            {
                "value": f"{h}p",
                "label": f"{h}p",
                "size": estimate_size(best, duration) if best else None,
            }
        )
    return choices
