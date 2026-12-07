"""Histórico simples de downloads e conversões (para comparar tamanhos)."""

from __future__ import annotations

import json
import os
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from . import paths


def _now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def load(path: Path | None = None) -> list[dict[str, Any]]:
    target = path or paths.history_path()
    try:
        with target.open("r", encoding="utf-8") as fh:
            data = json.load(fh)
        if isinstance(data, list):
            return [item for item in data if isinstance(item, dict)]
    except (OSError, ValueError):
        pass
    return []


def save(data: list[dict[str, Any]], path: Path | None = None) -> None:
    target = path or paths.history_path()
    target.parent.mkdir(parents=True, exist_ok=True)
    tmp = target.with_suffix(".json.tmp")
    with tmp.open("w", encoding="utf-8", newline="\n") as fh:
        json.dump(data, fh, ensure_ascii=False, indent=2)
        fh.write("\n")
        fh.flush()
        os.fsync(fh.fileno())
    os.replace(tmp, target)


def add(
    url: str,
    kind: str,
    file: str,
    size: int,
    extra: dict[str, Any] | None = None,
    path: Path | None = None,
) -> dict[str, Any]:
    data = load(path)
    item = {
        "date": _now(),
        "url": url,
        "kind": kind,
        "file": file,
        "size": int(size),
    }
    if extra:
        item.update(extra)
    data.append(item)
    save(data, path)
    return item


def for_url(url: str, path: Path | None = None) -> list[dict[str, Any]]:
    return [item for item in load(path) if item.get("url") == url]
