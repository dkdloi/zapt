"""Linha de comando do Zapt Windows (também usada pelos atalhos)."""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

from . import convert, history, prefs, queue, tools, updates, ytdlp
from .version import VERSION


def _print_progress(done: int, total: int | None) -> None:
    if total:
        pct = int(done * 100 / total)
        print(f"\r  baixando ferramentas: {pct}%", end="", flush=True)
    else:
        print(f"\r  baixando ferramentas: {done // (1024 * 1024)} MB", end="", flush=True)


def _ensure_tools() -> bool:
    try:
        tools.ensure_tools(progress=_print_progress)
        print()
        return True
    except tools.ToolError as exc:
        print(f"\nErro ao preparar as ferramentas: {exc}", file=sys.stderr)
        return False


def _audio_quality(value: str) -> str:
    value = (value or "melhor").strip().lower()
    return {"320": "320K", "192": "192K", "128": "128K"}.get(value, "0")


def download_urls(urls: list[str], kind: str, args: argparse.Namespace) -> int:
    if not _ensure_tools():
        return 1
    output = Path(args.pasta).expanduser() if getattr(args, "pasta", None) else prefs.output_dir(kind)
    output.mkdir(parents=True, exist_ok=True)
    quality = getattr(args, "qualidade", "melhor") or "melhor"
    opts = ytdlp.DownloadOptions(
        kind=kind,
        quality=quality,
        audio_format="mp3" if kind == "musica" else "m4a",
        audio_quality=_audio_quality(quality),
        playlist=bool(getattr(args, "playlist", False)),
        subtitles=bool(getattr(args, "legendas", False)),
        cookies=str(prefs.get("cookies", "") or ""),
        output_dir=output,
        name_tpl=str(prefs.get("name_tpl", "titulo") or "titulo"),
        meta_clean=bool(prefs.get("meta_clean", True)),
    )
    failures = 0
    for url in urls:
        print(f"Baixando: {url}")
        try:
            saved = ytdlp.download(url, opts, log=lambda line: print("  " + line))
            if saved:
                size = saved.stat().st_size
                history.add(url, kind, str(saved), size)
                print(f"Pronto: {saved} ({ytdlp.format_size(size)})")
            else:
                print("Pronto.")
        except Exception as exc:
            failures += 1
            print(f"Falhou: {exc}", file=sys.stderr)
    return 1 if failures else 0


def convert_one(source: Path, args: argparse.Namespace) -> int:
    if not _ensure_tools():
        return 1
    opts = convert.ConvertOptions(
        preset=args.preset,
        clip_start=args.inicio,
        clip_end=args.fim,
        normalize=args.normalizar,
        cut_silence=args.cortar_silencio,
    )
    try:
        target = convert.convert_file(source, opts, log=lambda line: print("  " + line))
        print(f"Pronto: {target}")
        return 0
    except Exception as exc:
        print(f"Falhou: {exc}", file=sys.stderr)
        return 1


def convert_dir(folder: Path, args: argparse.Namespace) -> int:
    if not _ensure_tools():
        return 1
    opts = convert.ConvertOptions(
        preset=args.preset,
        normalize=args.normalizar,
        cut_silence=args.cortar_silencio,
        recursive=args.recursivo,
    )
    try:
        done, errors = convert.convert_folder(
            folder, opts, log=lambda line: print("  " + line)
        )
        print(f"Convertidos: {len(done)} arquivo(s).")
        for source, message in errors:
            print(f"  falhou: {source.name}: {message}", file=sys.stderr)
        return 1 if errors else 0
    except Exception as exc:
        print(f"Falhou: {exc}", file=sys.stderr)
        return 1


def check_updates(force: bool = True) -> int:
    """Mostra se há versão nova do yt-dlp e do Zapt.

    "Sem versão nova" só aparece quando a consulta deu certo; se a rede falhar,
    o comando avisa em vez de fingir que está tudo em dia.
    """
    installed = tools.tool_version("yt-dlp.exe")
    channel = (
        updates.ytdlp_channel(installed) if updates.VERSION_RE.match(installed) else "stable"
    )
    newer = updates.latest_ytdlp(channel, force=force)
    if not newer:
        print("yt-dlp: não consegui consultar a versão mais recente.")
    elif updates.is_newer(newer, installed):
        print(f"yt-dlp: você usa {installed}; nova {newer}")
        print("  atualize com: zapt-cli --atualizar-ferramentas")
    else:
        print(f"yt-dlp: {installed} (sem versão nova)")
    ok, latest = updates.app_check(force=force)
    if not ok:
        print("Zapt: não consegui consultar os releases.")
    elif latest and updates.is_newer(latest, VERSION):
        print(f"Zapt: você usa {VERSION}; nova {latest}")
        print(f"  instalador: {updates.app_installer_url(latest)}")
    else:
        print(f"Zapt: {VERSION} (sem versão nova)")
    return 0


def show_queue() -> int:
    items = queue.items()
    if not items:
        print("A fila está vazia.")
        return 0
    for item in items:
        detail = item.get("file") or item.get("error") or ""
        print(f"{item['id']}  {item['status']:<10} {item['kind']:<7} {item['url']}")
        if detail:
            print(f"    {detail}")
    return 0


def resume_queue(args: argparse.Namespace) -> int:
    if not _ensure_tools():
        return 1
    queue.reset_running()
    queue.requeue_errors()
    processed = 0
    while True:
        item = queue.next_pending()
        if not item:
            break
        processed += 1
        print(f"[{processed}] {item['url']}")
        queue.mark(item["id"], "baixando")
        try:
            output = prefs.output_dir(item["kind"])
            output.mkdir(parents=True, exist_ok=True)
            opts = ytdlp.DownloadOptions(
                kind=item["kind"],
                quality=item.get("quality", "melhor"),
                audio_quality=_audio_quality(item.get("quality", "melhor")),
                cookies=str(prefs.get("cookies", "") or ""),
                output_dir=output,
                name_tpl=str(prefs.get("name_tpl", "titulo") or "titulo"),
            )
            saved = ytdlp.download(item["url"], opts, log=lambda line: print("  " + line))
            queue.mark(item["id"], "concluido", file=str(saved or ""))
            if saved:
                history.add(item["url"], item["kind"], str(saved), saved.stat().st_size)
        except Exception as exc:
            queue.mark(item["id"], "erro", error=str(exc))
            print(f"  falhou: {exc}", file=sys.stderr)
    if processed == 0:
        print("Não há itens pendentes na fila.")
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="Zapt",
        description="Baixa música/vídeo e converte arquivos (Windows).",
    )
    parser.add_argument("--version", "--versao", action="store_true", help="mostra a versão")
    parser.add_argument("--sobre", action="store_true", help="mostra versão e ferramentas")
    parser.add_argument(
        "--atualizar-ferramentas",
        action="store_true",
        help="baixa/atualiza yt-dlp e ffmpeg",
    )
    parser.add_argument(
        "--verificar-atualizacoes",
        action="store_true",
        help="consulta versões novas do Zapt e do yt-dlp",
    )
    parser.add_argument("--fila", action="store_true", help="lista a fila")
    parser.add_argument("--retomar", action="store_true", help="retoma a fila pendente")
    parser.add_argument("--musica", nargs="+", metavar="URL", help="baixa música em MP3")
    parser.add_argument("--video", nargs="+", metavar="URL", help="baixa vídeo em MP4")
    parser.add_argument("--converter", metavar="ARQUIVO", help="converte um arquivo")
    parser.add_argument("--converter-pasta", metavar="PASTA", help="converte uma pasta")
    parser.add_argument("--preset", default="discord_video", help="preset de conversão")
    parser.add_argument("--pasta", metavar="PASTA", help="pasta de destino")
    parser.add_argument("--qualidade", default="melhor", help="melhor, 1080p, 720p, 320...")
    parser.add_argument("--playlist", action="store_true", help="baixa a playlist inteira")
    parser.add_argument("--legendas", action="store_true", help="baixa legendas do autor")
    parser.add_argument("--recursivo", action="store_true", help="converte subpastas")
    parser.add_argument("--normalizar", action="store_true", help="normaliza o volume")
    parser.add_argument("--cortar-silencio", action="store_true", help="corta silêncio")
    parser.add_argument("--inicio", type=float, help="recorte: segundo inicial")
    parser.add_argument("--fim", type=float, help="recorte: segundo final")
    parser.add_argument(
        "caminho",
        nargs="?",
        help="arquivo ou pasta para converter (equivale a --converter/--converter-pasta)",
    )
    return parser


def main(argv: list[str] | None = None) -> int | None:
    parser = build_parser()
    args = parser.parse_args(argv)
    if args.version:
        print(f"Zapt {VERSION} (Windows)")
        return 0
    if args.sobre:
        print(f"Zapt {VERSION} (Windows)")
        print(f"yt-dlp: {tools.tool_version('yt-dlp.exe')}")
        print(f"ffmpeg: {tools.tool_version('ffmpeg.exe')}")
        return 0
    if args.atualizar_ferramentas:
        return 0 if _ensure_tools() else 1
    if args.verificar_atualizacoes:
        return check_updates()
    if args.fila:
        return show_queue()
    if args.retomar:
        return resume_queue(args)
    if args.musica:
        return download_urls(args.musica, "musica", args)
    if args.video:
        return download_urls(args.video, "video", args)
    if args.converter:
        return convert_one(Path(args.converter), args)
    if args.converter_pasta:
        return convert_dir(Path(args.converter_pasta), args)
    if args.caminho:
        source = Path(args.caminho)
        if source.is_dir():
            return convert_dir(source, args)
        return convert_one(source, args)
    return None
