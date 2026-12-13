"""Preferências do Zapt em JSON.

O arquivo é gravado de forma atômica (temporário + os.replace), para não deixar
um prefs.json pela metade se o app for fechado no meio da gravação.
"""

from __future__ import annotations

import json
import os
from pathlib import Path
from typing import Any

from . import paths

DEFAULTS: dict[str, Any] = {
    "update_check": True,
    "app_update_check": True,
    "cookies": "",
    "dir_musica": "",
    "dir_video": "",
    "dest_ask": False,
    "name_tpl": "titulo",
    "meta_clean": True,
    "last_subs": False,
    "subs_mode": "autor",
    "last_aadj": "melhor",
    "normalize": False,
    "cut_silence": False,
    "convert_preset": "discord_video",
    "queue_resume": True,
    "theme": "sistema",
}

_cache: dict[str, Any] | None = None


def path() -> Path:
    return paths.prefs_path()


def _read(path_: Path) -> dict[str, Any]:
    try:
        with path_.open("r", encoding="utf-8") as fh:
            data = json.load(fh)
        if isinstance(data, dict):
            return data
    except FileNotFoundError:
        pass
    except (OSError, ValueError):
        # Guarda o arquivo estragado para não perder o que havia nele.
        try:
            path_.replace(path_.with_suffix(".json.quebrado"))
        except OSError:
            pass
    return {}


def load(force: bool = False) -> dict[str, Any]:
    global _cache
    if _cache is not None and not force:
        return _cache
    data = dict(DEFAULTS)
    data.update(_read(path()))
    _cache = data
    return _cache


def get(key: str, default: Any = None) -> Any:
    return load().get(key, DEFAULTS.get(key, default))


def save(data: dict[str, Any] | None = None) -> None:
    global _cache
    if data is not None:
        _cache = dict(data)
    if _cache is None:
        _cache = dict(DEFAULTS)
    target = path()
    target.parent.mkdir(parents=True, exist_ok=True)
    tmp = target.with_suffix(".json.tmp")
    with tmp.open("w", encoding="utf-8", newline="\n") as fh:
        json.dump(_cache, fh, ensure_ascii=False, indent=2)
        fh.write("\n")
        fh.flush()
        os.fsync(fh.fileno())
    os.replace(tmp, target)


def set_many(values: dict[str, Any]) -> None:
    data = load()
    data.update(values)
    save(data)


def set_value(key: str, value: Any) -> None:
    set_many({key: value})


def reset() -> None:
    global _cache
    _cache = dict(DEFAULTS)
    save()


def output_dir(kind: str) -> Path:
    """Pasta de destino escolhida pelo usuário, ou a padrão."""
    key = "dir_musica" if kind == "musica" else "dir_video"
    custom = str(get(key, "") or "").strip()
    if custom:
        return Path(custom).expanduser()
    return paths.default_output_dir(kind)
