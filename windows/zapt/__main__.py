"""Permite `python -m zapt` a partir da pasta windows/."""

from __future__ import annotations

from .cli import main as cli_main


def main() -> int:
    code = cli_main()
    if code is not None:
        return code
    from .gui import main as gui_main

    return gui_main()


if __name__ == "__main__":
    raise SystemExit(main())
