"""Pastas e arquivos usados pelo Zapt no Windows.

Regras:
- instalado: %LOCALAPPDATA%\\Zapt
- portátil: uma pasta ZaptData ao lado do .exe (crie um arquivo portable.txt
  ao lado do executável, ou defina ZAPT_PORTABLE=1)
- testes: ZAPT_DATA_DIR aponta para uma pasta temporária
"""

from __future__ import annotations

import os
import sys
from pathlib import Path

APP_NAME = "Zapt"


def app_dir() -> Path:
    """Pasta do .exe (ou a raiz de windows/ quando rodando dos fontes)."""
    if getattr(sys, "frozen", False):
        return Path(sys.executable).resolve().parent
    return Path(__file__).resolve().parents[1]


def portable_mode() -> bool:
    if os.environ.get("ZAPT_PORTABLE") == "1":
        return True
    return (app_dir() / "portable.txt").exists()


def base_dir() -> Path:
    override = os.environ.get("ZAPT_DATA_DIR")
    if override:
        return Path(override).expanduser()
    if portable_mode():
        return app_dir() / "ZaptData"
    local = os.environ.get("LOCALAPPDATA")
    if local:
        return Path(local) / APP_NAME
    return Path.home() / APP_NAME


def tools_dir() -> Path:
    return base_dir() / "tools"


def prefs_path() -> Path:
    return base_dir() / "prefs.json"


def queue_path() -> Path:
    return base_dir() / "fila.json"


def history_path() -> Path:
    return base_dir() / "historico.json"


def log_path() -> Path:
    return base_dir() / "zapt.log"


def default_output_dir(kind: str) -> Path:
    """Pasta padrão de destino, no estilo do Linux (Música/Vídeos)."""
    home = Path.home()
    if kind == "musica":
        return home / "Music" / APP_NAME
    return home / "Videos" / APP_NAME


def ensure_base_dir() -> Path:
    base = base_dir()
    base.mkdir(parents=True, exist_ok=True)
    return base
