"""Fila de downloads retomável, guardada em JSON."""

from __future__ import annotations

import json
import os
import uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from . import paths

STATUS = ("pendente", "baixando", "concluido", "erro")


def _now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def load(path: Path | None = None) -> dict[str, Any]:
    target = path or paths.queue_path()
    try:
        with target.open("r", encoding="utf-8") as fh:
            data = json.load(fh)
        if isinstance(data, dict) and isinstance(data.get("items"), list):
            return data
    except (OSError, ValueError):
        pass
    return {"items": []}


def save(data: dict[str, Any], path: Path | None = None) -> None:
    target = path or paths.queue_path()
    target.parent.mkdir(parents=True, exist_ok=True)
    tmp = target.with_suffix(".json.tmp")
    with tmp.open("w", encoding="utf-8", newline="\n") as fh:
        json.dump(data, fh, ensure_ascii=False, indent=2)
        fh.write("\n")
        fh.flush()
        os.fsync(fh.fileno())
    os.replace(tmp, target)


def add(url: str, kind: str, quality: str = "melhor", path: Path | None = None) -> dict[str, Any]:
    data = load(path)
    item = {
        "id": uuid.uuid4().hex[:12],
        "url": url,
        "kind": kind,
        "quality": quality,
        "status": "pendente",
        "added": _now(),
        "file": "",
        "error": "",
    }
    data["items"].append(item)
    save(data, path)
    return item


def items(path: Path | None = None) -> list[dict[str, Any]]:
    return list(load(path)["items"])


def next_pending(path: Path | None = None) -> dict[str, Any] | None:
    for item in load(path)["items"]:
        if item.get("status") == "pendente":
            return item
    return None


def requeue_errors(path: Path | None = None) -> int:
    """Coloca os itens com erro de volta em 'pendente' (uma nova tentativa)."""
    data = load(path)
    changed = 0
    for item in data["items"]:
        if item.get("status") == "erro":
            item["status"] = "pendente"
            changed += 1
    if changed:
        save(data, path)
    return changed


def mark(
    item_id: str,
    status: str,
    file: str = "",
    error: str = "",
    path: Path | None = None,
) -> None:
    if status not in STATUS:
        raise ValueError(f"Status inválido: {status}")
    data = load(path)
    for item in data["items"]:
        if item.get("id") == item_id:
            item["status"] = status
            item["file"] = file or item.get("file", "")
            item["error"] = error
            item["updated"] = _now()
            break
    save(data, path)


def reset_running(path: Path | None = None) -> int:
    """Ao abrir o app, itens que ficaram 'baixando' voltam para 'pendente'."""
    data = load(path)
    changed = 0
    for item in data["items"]:
        if item.get("status") == "baixando":
            item["status"] = "pendente"
            changed += 1
    if changed:
        save(data, path)
    return changed


def remove(item_id: str, path: Path | None = None) -> None:
    data = load(path)
    data["items"] = [i for i in data["items"] if i.get("id") != item_id]
    save(data, path)


def clear_done(path: Path | None = None) -> int:
    data = load(path)
    before = len(data["items"])
    data["items"] = [i for i in data["items"] if i.get("status") != "concluido"]
    if len(data["items"]) != before:
        save(data, path)
    return before - len(data["items"])


def summary(path: Path | None = None) -> dict[str, int]:
    counts = {status: 0 for status in STATUS}
    for item in load(path)["items"]:
        counts[item.get("status", "pendente")] = counts.get(item.get("status", "pendente"), 0) + 1
    return counts
