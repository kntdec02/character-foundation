#!/usr/bin/env python3
"""Static preservation and Android-baseline checks for branch original-android-baseline."""

from __future__ import annotations

import argparse
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BASE_COMMIT = "83fefee26b015d7622ea19607213b50685731a9d"
VULKAN_PACKAGE = "com.kntdec02.rosaliebaseline.vulkan"
COMPAT_PACKAGE = "com.kntdec02.rosaliebaseline.compat"
MODIFIED_ANDROID_PACKAGE = "com.kntdec02.characterfoundation"
DIAGNOSTIC_PACKAGE = "com.kntdec02.rosaliebaseline.diagnostic"

ALLOWED_MODIFIED = {"project.godot", "export_presets.cfg"}
ALLOWED_NEW = {
    ".github/workflows/ci.yml",
    "scenes/android_baseline.tscn",
    "scripts/android_touch_controls.gd",
    "scripts/android_touch_controls.gd.uid",
    "tests/android_baseline_smoke.gd",
    "tools/ci/check_log.py",
    "tools/ci/set_android_renderer.py",
    "tools/ci/verify_apk.py",
    "tools/ci/verify_baseline.py",
}
DIAGNOSTIC_ALLOWED_NEW = {
    "scripts/android_render_diagnostic.gd",
    "scripts/android_render_diagnostic.gd.uid",
    "tests/render_diagnostic_smoke.gd",
}
ALLOWED_PROJECT_KEYS = {
    ("application", "run/main_scene"),
    ("input_devices", "pointing/emulate_mouse_from_touch"),
    ("input_devices", "pointing/emulate_touch_from_mouse"),
    ("rendering", "renderer/rendering_method.mobile"),
    ("rendering", "textures/vram_compression/import_etc2_astc"),
}

checks = 0
failures: list[str] = []


def check(condition: bool, label: str) -> None:
    global checks
    checks += 1
    print(f"  [{'PASS' if condition else 'FAIL'}] {label}")
    if not condition:
        failures.append(label)


def read_godot_cfg(text: str) -> dict[tuple[str, str], str]:
    values: dict[tuple[str, str], str] = {}
    section = ""
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line or line.startswith(";") or line.startswith("#"):
            continue
        if line.startswith("[") and line.endswith("]"):
            section = line[1:-1]
            continue
        if "=" not in line or not section:
            continue
        key, value = line.split("=", 1)
        key = key.strip()
        if not key or " " in key or key.endswith("\\"):
            continue
        values[(section, key)] = value.strip()
    return values


def unquote(value: str) -> str:
    if len(value) >= 2 and value[0] == value[-1] == '"':
        return value[1:-1]
    return value


def git(*args: str, text: bool = True) -> subprocess.CompletedProcess:
    return subprocess.run(
        ["git", *args],
        cwd=ROOT,
        check=False,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=text,
    )


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--diagnostic", action="store_true", help="allow the runtime-only depth diagnostic branch additions")
    args = parser.parse_args()
    diagnostic_mode = args.diagnostic
    allowed_new = set(ALLOWED_NEW)
    if diagnostic_mode:
        allowed_new.update(DIAGNOSTIC_ALLOWED_NEW)
    print("Android diagnostic branch preservation and configuration checks" if diagnostic_mode else "Android baseline preservation and configuration checks")
    base_exists = git("cat-file", "-e", f"{BASE_COMMIT}^{{commit}}").returncode == 0
    check(base_exists, f"upstream v1.0.1 base commit {BASE_COMMIT[:7]} is available in history")
    if not base_exists:
        return finish()

    # 1. Every original upstream file is preserved byte-for-byte except the two
    #    essential Android configuration files.
    diff = git("diff", "--name-status", "-z", BASE_COMMIT, "--")
    entries = diff.stdout.split("\0")
    changed_original: list[str] = []
    allowed_changes: list[str] = []
    unexpected_changes: list[str] = []
    index = 0
    while index + 1 < len(entries):
        status = entries[index]
        path = entries[index + 1]
        index += 2
        if not status:
            continue
        if status.startswith("A") and path in allowed_new:
            allowed_changes.append(f"A {path}")
        elif status.startswith("M") and path in ALLOWED_MODIFIED:
            allowed_changes.append(f"M {path}")
        else:
            unexpected_changes.append(f"{status} {path}")
            if status.startswith(("M", "D")):
                changed_original.append(path)
    check(not unexpected_changes, f"no unexpected tracked changes against upstream v1.0.1 ({unexpected_changes[:5]})")

    base_tree = git("ls-tree", "-r", "-z", "--name-only", BASE_COMMIT).stdout.split("\0")
    base_paths = {path for path in base_tree if path}
    fs_paths: set[str] = set()
    for path in ROOT.rglob("*"):
        if not path.is_file():
            continue
        rel = path.relative_to(ROOT).as_posix()
        top = rel.split("/", 1)[0]
        if top in {".git", ".godot", "build", "__pycache__"} or "__pycache__" in rel.split("/"):
            continue
        fs_paths.add(rel)
    extra_fs = sorted(fs_paths - base_paths - allowed_new)
    missing_original = sorted((base_paths - ALLOWED_MODIFIED) - fs_paths)
    check(not extra_fs, f"no unexpected added source files ({extra_fs[:5]})")
    check(not missing_original, f"all original upstream files remain present ({len(base_paths)} files)")
    for path in sorted(allowed_new):
        check((ROOT / path).is_file(), f"expected additive file exists: {path}")

    # Original authored assets, scripts, scenes, addons and licenses must be
    # byte-identical to upstream v1.0.1 (not merely present).
    preserved_roots = ("assets/", "addons/", "scripts/", "scenes/")
    preserved_untouched = all(
        path not in changed_original
        for path in base_paths
        if path.startswith(preserved_roots)
        or path in {"README.md", "LICENSE", ".gitignore", ".editorconfig", ".gitattributes", "icon.png", "icon.png.import"}
    )
    check(preserved_untouched, "original models, materials, shaders, animations, scenes, scripts, addons and legal files unchanged")

    # 2. project.godot changes are limited to the additive Android essentials;
    #    all upstream input actions and desktop/render settings are preserved.
    base_project_text = git("show", f"{BASE_COMMIT}:project.godot").stdout
    base_project = read_godot_cfg(base_project_text)
    current_project_text = (ROOT / "project.godot").read_text(encoding="utf-8")
    current_project = read_godot_cfg(current_project_text)
    changed_base_keys = []
    for key, value in base_project.items():
        if key in ALLOWED_PROJECT_KEYS:
            continue
        if current_project.get(key) != value:
            changed_base_keys.append(key)
    check(not changed_base_keys, f"upstream project settings and input actions preserved ({changed_base_keys[:5]})")
    extra_project_keys = sorted(k for k in current_project if k not in base_project and k not in ALLOWED_PROJECT_KEYS)
    check(not extra_project_keys, f"project.godot adds only essential Android settings ({extra_project_keys[:5]})")

    def project(key: tuple[str, str]) -> str:
        return unquote(current_project.get(key, ""))

    check(project(("application", "config/name")) == "RosalieBlackwoodPlugin", "original project name preserved")
    check(project(("application", "run/main_scene")) == "res://scenes/android_baseline.tscn", "main scene is the additive Android wrapper")
    check(project(("rendering", "renderer/rendering_method.mobile")) == "mobile", "default Android renderer override is Mobile/Vulkan")
    check(("rendering", "renderer/rendering_method") not in current_project, "desktop Forward Plus default remains unset/authored")
    check(project(("rendering", "textures/vram_compression/import_etc2_astc")).lower() == "true", "ETC2/ASTC texture import enabled for Android")
    check(project(("input_devices", "pointing/emulate_mouse_from_touch")) == "false", "emulated mouse from touch disabled")
    check(project(("input_devices", "pointing/emulate_touch_from_mouse")) == "false", "emulated touch from mouse disabled")
    for action in ("forward", "backward", "left", "right", "look_up", "look_down", "look_left", "look_right", "gamepad_zoom", "gamepad_zoom_in", "gamepad_zoom_out"):
        check(("input", action) in current_project, f"original input action preserved: {action}")

    # 3. Export presets: Windows preset preserved + two Android presets with
    #    distinct package ids, ARM64-only, prebuilt template debug export.
    base_presets = read_godot_cfg(git("show", f"{BASE_COMMIT}:export_presets.cfg").stdout)
    current_presets = read_godot_cfg((ROOT / "export_presets.cfg").read_text(encoding="utf-8"))
    for section in ("preset.0", "preset.0.options"):
        base_part = {k: v for k, v in base_presets.items() if k[0] == section}
        current_part = {k: v for k, v in current_presets.items() if k[0] == section}
        check(base_part == current_part, f"original Windows preset section preserved unchanged: {section}")
    for key in (("runnable_presets", "Windows Desktop"), ("runnable_presets", "Linux")):
        check(current_presets.get(key) == base_presets.get(key), f"original runnable preset entry preserved: {key[1]}")

    preset_sections = sorted(
        {
            section
            for section, key in current_presets
            if key == "platform" and section.startswith("preset.") and not section.endswith(".options")
        },
        key=lambda s: int(s.split(".", 1)[1]),
    )
    expected_sections = ["preset.0", "preset.1", "preset.2"]
    if diagnostic_mode:
        expected_sections.append("preset.3")
    check(preset_sections == expected_sections, f"preset indices are contiguous ({preset_sections})")
    android_presets = [s for s in preset_sections if unquote(current_presets.get((s, "platform"), "")) == "Android"]
    expected_android_count = 3 if diagnostic_mode else 2
    check(len(android_presets) == expected_android_count, f"exactly {expected_android_count} Android export presets exist")

    def preset_value(section: str, key: str) -> str:
        return unquote(current_presets.get((section, key), ""))

    def preset_option(section: str, key: str) -> str:
        return unquote(current_presets.get((f"{section}.options", key), ""))

    expected_variants = {
        "Android Mobile (Vulkan)": {
            "path": "build/android/rosalie-original-vulkan-arm64-debug.apk",
            "version": "1.0.1-baseline-vulkan",
            "package": VULKAN_PACKAGE,
            "label": "Rosalie Original Vulkan",
        },
        "Android Compatibility": {
            "path": "build/android/rosalie-original-compat-arm64-debug.apk",
            "version": "1.0.1-baseline-compat",
            "package": COMPAT_PACKAGE,
            "label": "Rosalie Original Compatibility",
        },
    }
    if diagnostic_mode:
        expected_variants["Android Diagnostic"] = {
            "path": "build/android/rosalie-baseline-diagnostic-arm64-debug.apk",
            "version": "1.0.1-baseline-diagnostic",
            "package": DIAGNOSTIC_PACKAGE,
            "label": "Rosalie Baseline Diagnostic",
        }
    actual_android: dict[str, str] = {}
    for section in android_presets:
        actual_android[preset_value(section, "name")] = section
        name = preset_value(section, "name")
        expected = expected_variants.get(name)
        check(expected is not None, f"Android preset has expected variant name: {name!r}")
        if expected is None:
            continue
        check(preset_value(section, "runnable").lower() == "true", f"{name}: runnable")
        check(preset_option(section, "gradle_build/use_gradle_build").lower() == "false", f"{name}: prebuilt template export path")
        check(preset_option(section, "architectures/arm64-v8a").lower() == "true", f"{name}: arm64-v8a enabled")
        for abi in ("armeabi-v7a", "x86", "x86_64"):
            check(preset_option(section, f"architectures/{abi}").lower() == "false", f"{name}: {abi} disabled")
        check(preset_option(section, "package/signed").lower() == "true", f"{name}: APK signing enabled")
        check(preset_option(section, "package/unique_name") == expected["package"], f"{name}: package id {expected['package']}")
        check(preset_option(section, "package/unique_name") != MODIFIED_ANDROID_PACKAGE, f"{name}: package id differs from modified APK")
        check(preset_option(section, "package/name") == expected["label"], f"{name}: app label {expected['label']!r}")
        check(preset_option(section, "version/name") == expected["version"], f"{name}: version name {expected['version']}")
        check(preset_value(section, "export_path") == expected["path"], f"{name}: export path {expected['path']}")
        exclude = preset_value(section, "exclude_filter")
        for pattern in ("tests/*", "tools/*", "docs/*", "screenshots/*", ".github/*"):
            check(pattern in exclude, f"{name}: payload excludes {pattern}")
        check(preset_option(section, "gradle_build/min_sdk") == "", f"{name}: prebuilt template default min SDK")
        check(preset_option(section, "gradle_build/target_sdk") == "", f"{name}: prebuilt template target SDK")
        check(preset_option(section, "screen/immersive_mode").lower() == "true", f"{name}: immersive mobile screen")
    check(set(actual_android) == set(expected_variants), f"expected renderer/diagnostic variants present ({sorted(actual_android)})")
    check(
        preset_value(actual_android.get("Android Mobile (Vulkan)", ""), "name") != preset_value(actual_android.get("Android Compatibility", ""), "name"),
        "Vulkan and Compatibility presets are distinct",
    )
    package_ids = {VULKAN_PACKAGE, COMPAT_PACKAGE, MODIFIED_ANDROID_PACKAGE}
    if diagnostic_mode:
        package_ids.add(DIAGNOSTIC_PACKAGE)
    expected_package_count = 4 if diagnostic_mode else 3
    check(len(package_ids) == expected_package_count, "all Android package ids are distinct and can coexist")

    # 4. Additive wrapper and touch overlay do not alter or override authored
    #    rendering resources; they only inject original input events/actions.
    wrapper = (ROOT / "scenes/android_baseline.tscn").read_text(encoding="utf-8")
    touch_script = (ROOT / "scripts/android_touch_controls.gd").read_text(encoding="utf-8")
    check("res://scenes/demo.tscn" in wrapper, "wrapper instances the original demo scene")
    check("res://scripts/android_touch_controls.gd" in wrapper, "wrapper attaches the additive touch overlay script")
    check("InputEventScreenTouch" in touch_script and "InputEventScreenDrag" in touch_script, "touch overlay handles raw screen touch/drag")
    for marker in ("Input.action_press", "InputEventMouseMotion", "MOUSE_BUTTON_WHEEL_UP", "MOUSE_BUTTON_WHEEL_DOWN", "push_input"):
        check(marker in touch_script, f"touch overlay uses original input bridge: {marker}")
    forbidden_touch_tokens = (
        "Cloth_Material",
        "ShaderMaterial",
        "material_override",
        "surface_set_material",
        "set_shader_parameter",
        "cull_disabled",
        "double_sided",
        "double-sided",
        "visibility_range",
        "LOD",
    )
    found_forbidden = [token for token in forbidden_touch_tokens if token in touch_script]
    check(not found_forbidden, f"touch overlay contains no rendering/material/LOD modifications ({found_forbidden})")
    check(not (ROOT / "scripts/character").exists(), "modified-foundation character scripts are absent from baseline branch")
    check(not (ROOT / "scenes/character_playground.tscn").exists(), "modified-foundation playground scene is absent from baseline branch")
    check(not (ROOT / "scripts/character/shaders/character_double_sided_cell.gdshader").exists(), "Phase 2 derived double-sided cloth shader is absent from baseline branch")
    if diagnostic_mode:
        diagnostic_script = (ROOT / "scripts/android_render_diagnostic.gd").read_text(encoding="utf-8")
        for marker in (
            "STD OPAQUE",
            "standard_opaque",
            "STD + OUTLINE",
            "CELL NO OUTLINE",
            "CELL DEPTH_ALWAYS",
            "CELL NO ALPHA WRITE",
            "CELL NO ALPHA + OUTLINE",
            "ORIGINAL FULL",
            "set_surface_override_material",
            "TRANSPARENCY_DISABLED",
            "depth_draw_always",
            "ALPHA output removed",
        ):
            check(marker in diagnostic_script, f"diagnostic script contains ordered mode/feature: {marker}")
        for forbidden_geometry in ("visibility_range_begin =", "visibility_range_end =", ".mesh = ", ".transform = ", "queue_free()"):
            check(forbidden_geometry not in diagnostic_script, f"diagnostic script does not mutate geometry/LOD: {forbidden_geometry}")
        diag_smoke = (ROOT / "tests/render_diagnostic_smoke.gd").read_text(encoding="utf-8")
        for marker in (
            "mode 0 overrides every surface",
            "mode 0 StandardMaterial3D is fully opaque",
            "mode 0 disables every outline next_pass",
            "mode 6 clears all per-surface material overrides",
            "no original custom shader writes a custom DEPTH output",
            "all seven diagnostic modes leave geometry, transforms, visibility ranges and LODs untouched",
            "DIAG SMOKE: PASS render_diagnostic",
        ):
            check(marker in diag_smoke, f"diagnostic smoke covers: {marker}")
        check("DiagnosticLayer" in wrapper and "android_render_diagnostic.gd" in wrapper, "diagnostic layer is attached to baseline wrapper")
        check("blocked_touch_rects" in touch_script, "touch overlay ignores diagnostic UI touch regions")
    smoke = (ROOT / "tests/android_baseline_smoke.gd").read_text(encoding="utf-8")
    for marker in ("cloth_surfaces == 26", "cell_shader", "cull_back", "outline_shader", "cull_front", "Cloth_Material.tres", "overrides == 0"):
        check(marker in smoke, f"baseline smoke verifies original cloth state: {marker}")

    # 5. CI reuses the working Godot/Android compilation pipeline and exports
    #    one Mobile/Vulkan APK plus one Compatibility APK via renderer switch.
    workflow = (ROOT / ".github/workflows/ci.yml").read_text(encoding="utf-8")
    for marker in (
        "original-android-baseline",
        "workflow_dispatch:",
        "GODOT_RELEASE: \"4.7.2-stable\"",
        "GODOT_TEMPLATE_VERSION: \"4.7.2.stable\"",
        "Godot_v${GODOT_RELEASE}_linux.x86_64.zip",
        "Godot_v${GODOT_RELEASE}_export_templates.tpz",
        "distribution: temurin",
        "java-version: \"17\"",
        "build-tools;${ANDROID_BUILD_TOOLS}",
        "tools/ci/verify_baseline.py",
        "tests/android_baseline_smoke.gd",
        "Android Mobile (Vulkan)",
        "Android Compatibility",
        "python3 tools/ci/set_android_renderer.py mobile",
        "python3 tools/ci/set_android_renderer.py gl_compatibility",
        "--export-debug",
        "verify_apk.py",
        "actions/upload-artifact@v4",
        VULKAN_PACKAGE,
        COMPAT_PACKAGE,
        "build/android/rosalie-original-vulkan-arm64-debug.apk",
        "build/android/rosalie-original-compat-arm64-debug.apk",
    ):
        check(marker in workflow, f"workflow contains {marker}")
    if diagnostic_mode:
        for marker in (
            "diagnose-render-depth",
            "Android Diagnostic",
            "tests/render_diagnostic_smoke.gd",
            "verify_baseline.py --diagnostic",
            DIAGNOSTIC_PACKAGE,
            "build/android/rosalie-baseline-diagnostic-arm64-debug.apk",
        ):
            check(marker in workflow, f"workflow contains diagnostic marker: {marker}")

    label = "CI DIAGNOSTIC CHECKS" if diagnostic_mode else "CI BASELINE CHECKS"
    print(f"{label}: {checks - len(failures)}/{checks} passed")
    return finish()


def finish() -> int:
    if failures:
        for failure in failures:
            print(f"FAIL: {failure}")
        print(f"CI BASELINE CHECKS: FAIL ({len(failures)} failures)")
        return 1
    print("CI BASELINE CHECKS: PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
