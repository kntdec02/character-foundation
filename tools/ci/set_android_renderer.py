#!/usr/bin/env python3
"""Switch only rendering/renderer/rendering_method.mobile for CI variant export."""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ALLOWED = ("mobile", "gl_compatibility")
SETTING = "renderer/rendering_method.mobile"


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("renderer", choices=ALLOWED)
    parser.add_argument("--project", type=Path, default=ROOT / "project.godot")
    args = parser.parse_args()

    text = args.project.read_text(encoding="utf-8")
    pattern = re.compile(rf"(?m)^{re.escape(SETTING)}=.*$")
    replacement = f'{SETTING}="{args.renderer}"'
    new_text, count = pattern.subn(replacement, text)
    if count != 1:
        print(f"FAIL: expected exactly one {SETTING} line, found {count}", file=sys.stderr)
        return 1
    args.project.write_text(new_text, encoding="utf-8")
    print(f"Android renderer override set to {args.renderer!r} in {args.project}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
