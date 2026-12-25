#!/usr/bin/env python3
"""Verify an exported baseline debug APK: metadata, signing, ARM64-only libs."""

from __future__ import annotations

import argparse
import hashlib
import sys
import zipfile
from pathlib import Path


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--apk", required=True, type=Path)
    parser.add_argument("--badging", required=True, type=Path)
    parser.add_argument("--signature", required=True, type=Path)
    parser.add_argument("--expected-package", required=True)
    parser.add_argument("--expected-label", default="")
    parser.add_argument("--expected-min-sdk", default="24")
    parser.add_argument("--expected-target-sdk", default="36")
    args = parser.parse_args()

    checks = 0
    failures: list[str] = []

    def check(condition: bool, label: str) -> None:
        nonlocal checks
        checks += 1
        print(f"  [{'PASS' if condition else 'FAIL'}] {label}")
        if not condition:
            failures.append(label)

    apk = args.apk
    print(f"APK verification: {apk}")
    check(apk.is_file(), "APK file exists")
    if not apk.is_file():
        return 1
    size = apk.stat().st_size
    digest = hashlib.sha256(apk.read_bytes()).hexdigest()
    print(f"  size_bytes={size} sha256={digest}")
    check(size > 5_000_000, "APK size is plausible for the Godot template plus authored assets")

    badging = args.badging.read_text(encoding="utf-8", errors="replace") if args.badging.is_file() else ""
    signature = args.signature.read_text(encoding="utf-8", errors="replace") if args.signature.is_file() else ""
    check(f"package: name='{args.expected_package}'" in badging, "manifest package id matches")
    check(
        f"sdkVersion:'{args.expected_min_sdk}'" in badging
        or f"minSdkVersion:'{args.expected_min_sdk}'" in badging,
        f"min SDK {args.expected_min_sdk}",
    )
    check(f"targetSdkVersion:'{args.expected_target_sdk}'" in badging, f"target SDK {args.expected_target_sdk}")
    check("application-label:" in badging, "application label is present")
    if args.expected_label:
        check(f"application-label:'{args.expected_label}'" in badging, f"application label matches {args.expected_label!r}")
    check("Verifies" in signature or "Verified using" in signature, "apksigner verification succeeded")
    check("Signer #1 certificate DN:" in signature, "certificate information present")
    check("CN=Godot" in signature, "APK is signed with the generated CI debug certificate")

    check(zipfile.is_zipfile(apk), "APK is a valid ZIP archive")
    if zipfile.is_zipfile(apk):
        with zipfile.ZipFile(apk) as archive:
            names = archive.namelist()
            lib_entries = [name for name in names if name.startswith("lib/")]
            abis = sorted({name.split("/")[1] for name in lib_entries if len(name.split("/")) > 2})
            so_entries = [name for name in lib_entries if name.endswith(".so")]
            print(f"  native ABIs: {abis}")
            print(f"  native libraries: {so_entries}")
            check(abis == ["arm64-v8a"], "APK contains only the arm64-v8a native ABI")
            check(any(name.endswith("libgodot_android.so") for name in so_entries), "libgodot_android.so is bundled")
            check("AndroidManifest.xml" in names, "AndroidManifest.xml is bundled")
            check("resources.arsc" in names, "resources.arsc is bundled")
            check(any("assets/" in name and (name.endswith(".pck") or "sparsepck" in name) for name in names), "project PCK payload is bundled")
            check(not any(name.startswith("tests/") or name.startswith("docs/") or name.startswith("tools/") for name in names), "test/docs/tools payload excluded")

    print(f"APK CHECKS: {checks - len(failures)}/{checks} passed")
    if failures:
        for failure in failures:
            print(f"FAIL: {failure}")
        return 1
    print("APK CHECKS: PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
