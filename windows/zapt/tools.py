"""Download e execução das ferramentas externas (yt-dlp, ffmpeg, ffprobe).

As ferramentas são baixadas do GitHub na primeira execução e conferidas pelo
SHA-256 publicado no próprio release. Se a rede falhar e já existir uma cópia
boa no cache, o app continua funcionando com ela.
"""

from __future__ import annotations

import hashlib
import json
import os
import shutil
import ssl
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
import zipfile
from dataclasses import dataclass
from pathlib import Path
from typing import Callable

try:
    import certifi
except ImportError:  # pragma: no cover - o .exe sempre leva o certifi
    certifi = None  # type: ignore[assignment]

from . import paths
from .version import VERSION

YTDLP_API = "https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest"
FFMPEG_API = "https://api.github.com/repos/yt-dlp/FFmpeg-Builds/releases/latest"
# Plano B quando a API responde 403/429 (limite de consultas por IP): a página
# de releases e os arquivos de checksum não entram nesse limite.
YTDLP_PAGE = "https://github.com/yt-dlp/yt-dlp/releases/latest"
FFMPEG_PAGE = "https://github.com/yt-dlp/FFmpeg-Builds/releases/latest"
YTDLP_SUMS = "SHA2-256SUMS"
FFMPEG_SUMS = "checksums.sha256"
YTDLP_ASSET = "yt-dlp.exe"
FFMPEG_ASSET = "ffmpeg-master-latest-win64-gpl.zip"
TOOLS = ("yt-dlp.exe", "ffmpeg.exe", "ffprobe.exe")
STAMP_NAME = "ferramentas.json"
STAMP_MAX_AGE = 24 * 60 * 60  # 1 dia

Progress = Callable[[int, int | None], None]

WINE_YTDLP_HINT = (
    "O yt-dlp não iniciou no Wine: falha de validação do PyInstaller, "
    "que não acontece no Windows de verdade. Para testar no Wine, use o "
    "yt-dlp 2026.10.26 e abra o Zapt com ZAPT_NO_DOWNLOAD=1 "
    '(seção "Testando no Wine" no windows/README.md).'
)


def is_wine() -> bool:
    """True quando o processo está rodando sob o Wine, não no Windows real."""
    if os.name != "nt":
        return False
    try:
        import ctypes

        fn = ctypes.WinDLL("ntdll").wine_get_version
        fn.restype = ctypes.c_char_p
        return bool(fn())
    except (AttributeError, OSError, ImportError):
        return False


def explain_failure(name: str, detail: str) -> str:
    """Mensagem final de erro de uma ferramenta (com dica no Wine)."""
    if is_wine() and "Security validation failure" in detail:
        return f"{name}: {WINE_YTDLP_HINT}\n\nErro original: {detail[:500]}"
    return detail[-800:]


class ToolError(RuntimeError):
    """Falha ao baixar ou executar uma ferramenta externa."""


@dataclass(frozen=True)
class Asset:
    name: str
    url: str
    sha256: str
    tag: str


def _ssl_context() -> ssl.SSLContext | None:
    """Contexto TLS com as raízes públicas do certifi.

    O Windows de uma instalação/VM sem atualização de raízes pode não conhecer
    a AC que assina o GitHub hoje (Sectigo E46) e o erro é "unable to get local
    issuer certificate". O certifi vai junto com o .exe; as raízes que já
    estiverem no Windows continuam valendo, então as duas listas somam.
    """
    if certifi is None:
        return None
    ctx = ssl.create_default_context()
    ctx.load_verify_locations(cafile=certifi.where())
    return ctx


def _request_json(url: str, timeout: int = 30) -> dict:
    req = urllib.request.Request(
        url,
        headers={
            "User-Agent": f"Zapt/{VERSION}",
            "Accept": "application/vnd.github+json",
        },
    )
    with urllib.request.urlopen(req, timeout=timeout, context=_ssl_context()) as resp:
        return json.load(resp)


def find_asset(api_url: str, asset_name: str, timeout: int = 30) -> Asset:
    data = _request_json(api_url, timeout=timeout)
    tag = str(data.get("tag_name") or "")
    for item in data.get("assets") or []:
        if item.get("name") != asset_name:
            continue
        digest = str(item.get("digest") or "")
        if digest.startswith("sha256:"):
            digest = digest[len("sha256:") :]
        if len(digest) != 64:
            raise ToolError(
                f"O release {tag} não publicou SHA-256 para {asset_name}; "
                "download recusado por segurança."
            )
        return Asset(
            name=asset_name,
            url=str(item.get("browser_download_url") or ""),
            sha256=digest.lower(),
            tag=tag,
        )
    raise ToolError(f"Arquivo {asset_name} não encontrado no release {tag or api_url}.")


def _request_text(url: str, timeout: int = 30) -> str:
    req = urllib.request.Request(url, headers={"User-Agent": f"Zapt/{VERSION}"})
    with urllib.request.urlopen(req, timeout=timeout, context=_ssl_context()) as resp:
        return resp.read().decode("utf-8", "replace")


def _release_tag(page_url: str, timeout: int = 30) -> str:
    """Tag do release mais recente, seguindo o redirecionamento da página.

    A API custa cota (60 consultas por hora por IP, compartilhada por toda a
    rede); a página de releases não. Se o redirecionamento não levar para
    /releases/tag/..., o formato mudou e é melhor falhar do que adivinhar.
    """
    req = urllib.request.Request(page_url, headers={"User-Agent": f"Zapt/{VERSION}"})
    with urllib.request.urlopen(req, timeout=timeout, context=_ssl_context()) as resp:
        final = resp.geturl()
    marker = "/releases/tag/"
    if marker not in final:
        raise ToolError(f"Não consegui descobrir a versão do release em {page_url}.")
    return final.split(marker, 1)[1].strip("/")


def _parse_sums(text: str) -> dict[str, str]:
    """Lê um arquivo de checksums no formato do `sha256sum`."""
    sums: dict[str, str] = {}
    for line in text.splitlines():
        parts = line.split()
        if len(parts) < 2:
            continue
        digest, name = parts[0].lower(), parts[-1].lstrip("*")
        if len(digest) != 64 or any(c not in "0123456789abcdef" for c in digest):
            continue
        sums[name] = digest
    return sums


def find_asset_na_pagina(
    page_url: str,
    sums_name: str,
    asset_name: str,
    timeout: int = 30,
) -> Asset:
    """Descobre o arquivo pela página do release, sem usar a API do GitHub."""
    tag = _release_tag(page_url, timeout=timeout)
    prefix = page_url.rsplit("/releases/", 1)[0]
    base = f"{prefix}/releases/download/{tag}"
    digest = _parse_sums(_request_text(f"{base}/{sums_name}", timeout=timeout)).get(asset_name)
    if not digest:
        raise ToolError(
            f"O release {tag} não publicou SHA-256 para {asset_name}; "
            "download recusado por segurança."
        )
    return Asset(name=asset_name, url=f"{base}/{asset_name}", sha256=digest, tag=tag)


def resolve_asset(
    api_url: str,
    page_url: str,
    sums_name: str,
    asset_name: str,
    timeout: int = 30,
) -> Asset:
    """Procura o arquivo na API e, se ela recusar, na página do release."""
    try:
        return find_asset(api_url, asset_name, timeout=timeout)
    except Exception as api_error:
        try:
            return find_asset_na_pagina(page_url, sums_name, asset_name, timeout=timeout)
        except Exception as page_error:
            raise ToolError(
                f"{api_error}\n(alternativa pela página de releases: {page_error})"
            ) from page_error


def sha256_file(path: Path, progress: Progress | None = None) -> str:
    digest = hashlib.sha256()
    total = 0
    with path.open("rb") as fh:
        while True:
            chunk = fh.read(1024 * 1024)
            if not chunk:
                break
            digest.update(chunk)
            total += len(chunk)
            if progress:
                progress(total, None)
    return digest.hexdigest()


def download_file(
    url: str,
    target: Path,
    expected_sha256: str,
    progress: Progress | None = None,
    timeout: int = 60,
) -> Path:
    """Baixa para .part, confere o SHA-256 e só então troca o arquivo final."""
    target.parent.mkdir(parents=True, exist_ok=True)
    part = target.with_name(target.name + ".part")
    req = urllib.request.Request(url, headers={"User-Agent": f"Zapt/{VERSION}"})
    try:
        with urllib.request.urlopen(
            req, timeout=timeout, context=_ssl_context()
        ) as resp, part.open("wb") as fh:
            total_header = resp.headers.get("Content-Length")
            total = int(total_header) if total_header and total_header.isdigit() else None
            done = 0
            while True:
                chunk = resp.read(1024 * 1024)
                if not chunk:
                    break
                fh.write(chunk)
                done += len(chunk)
                if progress:
                    progress(done, total)
        got = sha256_file(part)
        if got.lower() != expected_sha256.lower():
            raise ToolError(
                f"SHA-256 não confere para {target.name}.\n"
                f"esperado: {expected_sha256}\nrecebido: {got}"
            )
        os.replace(part, target)
        return target
    except Exception:
        try:
            part.unlink()
        except OSError:
            pass
        raise


def _stamp_path() -> Path:
    return paths.tools_dir() / STAMP_NAME


def _read_stamp() -> dict:
    try:
        with _stamp_path().open("r", encoding="utf-8") as fh:
            data = json.load(fh)
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def _write_stamp(data: dict) -> None:
    target = _stamp_path()
    target.parent.mkdir(parents=True, exist_ok=True)
    tmp = target.with_suffix(".json.tmp")
    with tmp.open("w", encoding="utf-8", newline="\n") as fh:
        json.dump(data, fh, ensure_ascii=False, indent=2)
        fh.write("\n")
    os.replace(tmp, target)


def tool_paths() -> dict[str, Path]:
    base = paths.tools_dir()
    return {name: base / name for name in TOOLS}


def have_tools() -> bool:
    return all(p.is_file() and p.stat().st_size > 0 for p in tool_paths().values())


def _extract_ffmpeg(zip_path: Path, destination: Path) -> None:
    with zipfile.ZipFile(zip_path) as zf:
        names = zf.namelist()
        wanted = {
            "ffmpeg.exe": next((n for n in names if n.lower().endswith("/ffmpeg.exe")), None),
            "ffprobe.exe": next((n for n in names if n.lower().endswith("/ffprobe.exe")), None),
        }
        missing = [name for name, member in wanted.items() if not member]
        if missing:
            raise ToolError("O pacote do ffmpeg não trouxe: " + ", ".join(missing))
        destination.mkdir(parents=True, exist_ok=True)
        for name, member in wanted.items():
            assert member is not None
            with zf.open(member) as src, (destination / name).open("wb") as dst:
                shutil.copyfileobj(src, dst, length=1024 * 1024)


def ensure_tools(
    force: bool = False,
    progress: Progress | None = None,
    offline_ok: bool = True,
) -> dict[str, Path]:
    """Garante yt-dlp/ffmpeg/ffprobe e devolve os caminhos.

    force=True baixa de novo. offline_ok=True mantém uma cópia existente quando
    a API do GitHub não responde.
    """
    if os.environ.get("ZAPT_NO_DOWNLOAD") == "1":
        if not have_tools():
            raise ToolError("ZAPT_NO_DOWNLOAD=1 e as ferramentas não estão no cache.")
        return tool_paths()

    base = paths.tools_dir()
    base.mkdir(parents=True, exist_ok=True)
    stamp = _read_stamp()
    fresh = bool(stamp.get("checked_at")) and (
        time.time() - float(stamp.get("checked_at", 0)) < STAMP_MAX_AGE
    )
    if have_tools() and fresh and not force:
        return tool_paths()

    try:
        yt = resolve_asset(YTDLP_API, YTDLP_PAGE, YTDLP_SUMS, YTDLP_ASSET)
        ff = resolve_asset(FFMPEG_API, FFMPEG_PAGE, FFMPEG_SUMS, FFMPEG_ASSET)
    except Exception as exc:
        if have_tools() and offline_ok:
            return tool_paths()
        raise ToolError(f"Não foi possível consultar os releases: {exc}") from exc

    need = (
        force
        or not have_tools()
        or stamp.get("yt-dlp") != yt.tag
        or stamp.get("ffmpeg") != ff.tag
    )
    if not need:
        _write_stamp({"yt-dlp": yt.tag, "ffmpeg": ff.tag, "checked_at": time.time()})
        return tool_paths()

    with tempfile.TemporaryDirectory(prefix="zapt-tools-") as tmp:
        tmpdir = Path(tmp)
        yt_file = download_file(yt.url, tmpdir / YTDLP_ASSET, yt.sha256, progress)
        ff_zip = download_file(ff.url, tmpdir / FFMPEG_ASSET, ff.sha256, progress)
        _extract_ffmpeg(ff_zip, tmpdir / "ffmpeg")
        base.mkdir(parents=True, exist_ok=True)
        os.replace(yt_file, base / YTDLP_ASSET)
        for name in ("ffmpeg.exe", "ffprobe.exe"):
            os.replace(tmpdir / "ffmpeg" / name, base / name)

    _write_stamp({"yt-dlp": yt.tag, "ffmpeg": ff.tag, "checked_at": time.time()})
    return tool_paths()


def update_ytdlp(progress: Progress | None = None) -> Path:
    """Baixa só o yt-dlp mais novo, mantendo o ffmpeg que já está no cache."""
    asset = resolve_asset(YTDLP_API, YTDLP_PAGE, YTDLP_SUMS, YTDLP_ASSET)
    base = paths.tools_dir()
    base.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="zapt-ytdlp-") as tmp:
        saved = download_file(asset.url, Path(tmp) / YTDLP_ASSET, asset.sha256, progress)
        os.replace(saved, base / YTDLP_ASSET)
    stamp = _read_stamp()
    stamp["yt-dlp"] = asset.tag
    stamp["checked_at"] = time.time()
    _write_stamp(stamp)
    return base / YTDLP_ASSET


def run_tool(
    name: str,
    args: list[str],
    *,
    timeout: int | None = None,
    check: bool = False,
) -> subprocess.CompletedProcess[str]:
    paths_ = tool_paths()
    if name not in paths_:
        raise ToolError(f"Ferramenta desconhecida: {name}")
    exe = paths_[name]
    if not exe.is_file():
        raise ToolError(f"{name} não foi baixado ainda.")
    flags = 0
    if os.name == "nt":
        flags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
    try:
        result = subprocess.run(
            [str(exe), *args],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=timeout,
            creationflags=flags,
        )
    except subprocess.TimeoutExpired as exc:
        raise ToolError(f"{name} passou do tempo limite.") from exc
    if check and result.returncode != 0:
        detail = (result.stderr or result.stdout or "").strip()
        raise ToolError(
            explain_failure(name, detail)
            or f"{name} terminou com código {result.returncode}."
        )
    return result


def tool_version(name: str) -> str:
    try:
        result = run_tool(name, ["--version"], timeout=20)
        line = (result.stdout or result.stderr or "").strip().splitlines()
        return line[0].strip() if line else "desconhecida"
    except Exception:
        return "não instalado"
