#!/usr/bin/env python3
"""Validate a captured Godot run: exit code, completion markers, runtime errors.

Used by GitHub Actions so a headless run fails the job not only on a non-zero
process status, but also when completion sentinels are missing or the engine
reported script/parse/runtime errors.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

DEFAULT_FORBIDDEN = [
    "SCRIPT ERROR:",
    "USER SCRIPT ERROR:",
    "Parse Error:",
    "Failed to load script",
    "ERROR: ",
    "FATAL:",
    "Unhandled exception",
]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--log", required=True, type=Path)
    parser.add_argument("--exit-code", type=int, default=0)
    parser.add_argument(
        "--require",
        action="append",
        default=[],
        help="Literal completion marker that must appear in the log.",
    )
    parser.add_argument(
        "--require-regex",
        action="append",
        default=[],
        help="Regular expression that must match somewhere in the log.",
    )
    parser.add_argument(
        "--forbid-regex",
        action="append",
        default=[],
        help="Additional forbidden regex (the default Godot error patterns always apply).",
    )
    parser.add_argument(
        "--allow-regex",
        action="append",
        default=[],
        help="Lines matching this regex are ignored as known host-only noise (not used in CI).",
    )
    args = parser.parse_args()

    if not args.log.is_file():
        print(f"FAIL: log file missing: {args.log}")
        return 1

    text = args.log.read_text(encoding="utf-8", errors="replace")
    lines = text.splitlines()
    errors: list[str] = []

    if args.exit_code != 0:
        errors.append(f"process exited with status {args.exit_code}")

    for marker in args.require:
        if marker not in text:
            errors.append(f"missing required completion marker: {marker!r}")
    for pattern in args.require_regex:
        if re.search(pattern, text, flags=re.MULTILINE) is None:
            errors.append(f"missing required completion pattern: {pattern!r}")

    forbidden_lines: list[str] = []
    for line in lines:
        if any(re.search(pattern, line) for pattern in args.allow_regex):
            continue
        if any(pattern in line for pattern in DEFAULT_FORBIDDEN):
            forbidden_lines.append(line)
            continue
        if any(re.search(pattern, line) for pattern in args.forbid_regex):
            forbidden_lines.append(line)

    if forbidden_lines:
        unique = list(dict.fromkeys(forbidden_lines))
        errors.append(
            "unexpected runtime/script error lines "
            f"({len(forbidden_lines)} occurrences, {len(unique)} unique):"
        )
        errors.extend(f"  {line}" for line in unique[:20])

    print(f"LOG CHECK: {args.log} ({len(lines)} lines, exit={args.exit_code})")
    for marker in args.require:
        if marker in text:
            print(f"  required marker present: {marker!r}")
    for pattern in args.require_regex:
        if re.search(pattern, text, flags=re.MULTILINE) is not None:
            print(f"  required pattern matched: {pattern!r}")
    if errors:
        for error in errors:
            print(f"FAIL: {error}")
        return 1
    print("LOG CHECK: PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
