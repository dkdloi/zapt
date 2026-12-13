"""Avisos de versão nova do yt-dlp e do próprio Zapt.

Mesmo comportamento do app Linux: consulta a rede no máximo a cada 12 horas
(1 hora quando a consulta falha) e guarda o resultado ao lado das
preferências. Se a rede não responder, nada é interrompido.

- yt-dlp: usa só o redirecionamento de `/releases/latest`, sem a API do GitHub
  (a API anônima aceita apenas 60 consultas por hora por IP).
- Zapt: usa o feed Atom dos releases, que inclui as pré-versões `windows-*`
  e também não gasta cota da API.
"""

from __future__ import annotations

import re
import time

from . import paths, tools
from .version import VERSION

YTDLP_REPO = "https://github.com/yt-dlp/yt-dlp"
YTDLP_NIGHTLY_REPO = "https://github.com/yt-dlp/yt-dlp-nightly-builds"
APP_FEED = "https://github.com/dkdloi/zapt/releases.atom"
APP_RELEASES = "https://github.com/dkdloi/zapt/releases"
APP_TAG_PREFIX = "windows-"
CACHE_OK = 12 * 60 * 60
CACHE_FAIL = 60 * 60
VERSION_RE = re.compile(r"^\d{4}\.\d{2}\.\d{2}(?:\.\d+)*$")


def version_tuple(value: str) -> tuple[int, ...]:
    """Números da versão, para comparar (2026.12.9 é mais nova que 2026.12.6)."""
    return tuple(int(part) for part in re.findall(r"\d+", value or ""))


def is_newer(candidate: str, current: str) -> bool:
    new, old = version_tuple(candidate), version_tuple(current)
    return bool(new) and bool(old) and new > old


def ytdlp_channel(version: str) -> str:
    """Nightly quando a versão tem 4 partes (2026.10.21.232810)."""
    return "nightly" if len(version_tuple(version)) >= 4 else "stable"


def _cache_path(kind: str):
    return paths.base_dir() / kind


def _cache_read(kind: str) -> tuple[int, str, str] | None:
    try:
        parts = _cache_path(kind).read_text(encoding="utf-8").split()
    except OSError:
        return None
    # O cache do app tem só "<epoch> <versão>" (como no Linux); aceita os dois.
    if len(parts) == 2:
        parts.insert(1, "")
    if len(parts) != 3:
        return None
    try:
        return int(parts[0]), parts[1], parts[2]
    except ValueError:
        return None


def _cache_write(kind: str, channel: str, version: str, now: float) -> None:
    try:
        base = paths.base_dir()
        base.mkdir(parents=True, exist_ok=True)
        target = _cache_path(kind)
        tmp = target.with_suffix(".tmp")
        tmp.write_text(f"{int(now)} {channel} {version or '-'}\n", encoding="utf-8")
        tmp.replace(target)
    except OSError:
        pass


def _cached(kind: str, channel: str, fetch, now: float | None = None, force: bool = False) -> str:
    now = time.time() if now is None else now
    if not force:
        entry = _cache_read(kind)
        if entry:
            stamp, saved_channel, value = entry
            ttl = CACHE_FAIL if value == "-" else CACHE_OK
            if saved_channel == channel and 0 <= now - stamp < ttl:
                return "" if value == "-" else value
    try:
        value = fetch()
    except Exception:
        value = ""
    _cache_write(kind, channel, value, now)
    return value


def latest_ytdlp(channel: str, now: float | None = None, force: bool = False) -> str:
    """Versão mais recente publicada no canal ("" quando não deu para saber)."""

    def fetch() -> str:
        repo = YTDLP_NIGHTLY_REPO if channel == "nightly" else YTDLP_REPO
        try:
            tag = tools._release_tag(f"{repo}/releases/latest", timeout=10)
        except Exception:
            return ""
        return tag if VERSION_RE.match(tag or "") else ""

    return _cached("ytdlp_update_check", channel, fetch, now=now, force=force)


def ytdlp_update(installed: str, now: float | None = None, force: bool = False) -> str:
    """Versão nova do yt-dlp, ou "" quando está em dia (ou não deu para saber)."""
    installed = (installed or "").strip()
    if not VERSION_RE.match(installed):
        return ""
    latest = latest_ytdlp(ytdlp_channel(installed), now=now, force=force)
    return latest if is_newer(latest, installed) else ""


def latest_app(now: float | None = None, force: bool = False) -> str:
    """Versão mais recente publicada como release `windows-*` ("" se não há)."""
    return app_check(now=now, force=force)[1]


def app_check(now: float | None = None, force: bool = False) -> tuple[bool, str]:
    """Consulta o feed: (deu_certo, versão mais nova).

    Sem release `windows-*` publicado a consulta também dá certo, com versão
    vazia; assim o chamador não confunde "não há versão nova" com "sem rede".
    """
    nenhuma = "0.0"  # valor válido e sempre mais antigo que qualquer versão real

    def fetch() -> str:
        try:
            feed = tools._request_text(APP_FEED, timeout=10)
        except Exception:
            return ""
        tags = re.findall(r"/releases/tag/(windows-[0-9][0-9.]*)", feed or "")
        versions = [tag[len(APP_TAG_PREFIX) :] for tag in tags]
        versions = [v for v in versions if VERSION_RE.match(v)]
        return max(versions, key=version_tuple) if versions else nenhuma

    raw = _cached("app_update_check", "windows", fetch, now=now, force=force)
    if not raw:
        return False, ""
    return True, "" if raw == nenhuma else raw


def app_update(current: str = VERSION, now: float | None = None, force: bool = False) -> str:
    latest = latest_app(now=now, force=force)
    return latest if is_newer(latest, current) else ""


def app_release_url(version: str) -> str:
    return f"{APP_RELEASES}/tag/{APP_TAG_PREFIX}{version}"


def app_installer_url(version: str) -> str:
    """Link direto do instalador daquela versão (baixa ao abrir no navegador)."""
    tag = f"{APP_TAG_PREFIX}{version}"
    return f"{APP_RELEASES}/download/{tag}/Zapt-{version}-setup.exe"
