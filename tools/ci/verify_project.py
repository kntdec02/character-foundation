#!/usr/bin/env python3
"""Static checks for the Android entry point, renderer, preset and licenses."""

from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
checks = 0
failures: list[str] = []


def check(condition: bool, label: str) -> None:
    global checks
    checks += 1
    print(f"  [{'PASS' if condition else 'FAIL'}] {label}")
    if not condition:
        failures.append(label)


def read_godot_cfg(path: Path) -> dict[tuple[str, str], str]:
    """Parse the simple [section] / key=value lines used by Godot configs."""
    values: dict[tuple[str, str], str] = {}
    section = ""
    for raw_line in path.read_text(encoding="utf-8").splitlines():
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


def main() -> int:
    print("CI project configuration checks")
    project_text = (ROOT / "project.godot").read_text(encoding="utf-8")
    project = read_godot_cfg(ROOT / "project.godot")
    presets = read_godot_cfg(ROOT / "export_presets.cfg")
    workflow = (ROOT / ".github/workflows/ci.yml").read_text(encoding="utf-8")
    player_scene = (ROOT / "scenes/player_character.tscn").read_text(encoding="utf-8")
    touch_script = (ROOT / "scripts/character/character_touch_controls.gd").read_text(encoding="utf-8")

    check(
        unquote(project.get(("application", "run/main_scene"), ""))
        == "res://scenes/character_playground.tscn",
        "main scene is the character playground",
    )
    check((ROOT / "scenes/character_playground.tscn").is_file(), "playground scene exists")
    check((ROOT / "scenes/demo.tscn").is_file(), "legacy demo scene preserved")
    check(
        unquote(project.get(("rendering", "renderer/rendering_method.mobile"), ""))
        == "mobile",
        "Android renderer override is Mobile",
    )
    check(
        ("rendering", "renderer/rendering_method") not in project,
        "desktop default renderer remains the authored Forward Plus default",
    )
    check(
        unquote(project.get(("rendering", "textures/vram_compression/import_etc2_astc"), "")).lower()
        == "true",
        "ETC2/ASTC texture import is enabled for Android export validation",
    )

    preset_names = []
    for section, key in presets:
        if key == "platform" and section.startswith("preset.") and not section.endswith(".options"):
            if unquote(presets[(section, key)]) == "Android":
                preset_names.append(section)
    check(len(preset_names) == 1, "exactly one Android export preset exists")
    numeric_presets = sorted(
        {
            int(section.split(".", 1)[1])
            for section, key in presets
            if key == "platform" and section.startswith("preset.") and not section.endswith(".options")
        }
    )
    check(
        numeric_presets == list(range(len(numeric_presets))) and len(numeric_presets) >= 2,
        f"export preset indices are contiguous and include the original desktop preset ({numeric_presets})",
    )
    preset = preset_names[0] if preset_names else "preset.missing"
    options = f"{preset}.options"

    def option(name: str, section: str = options) -> str:
        return unquote(presets.get((section, name), ""))

    check(option("name", preset) == "Android", "Android preset is named Android")
    check(option("runnable", preset).lower() == "true", "Android preset is runnable")
    check(
        option("gradle_build/use_gradle_build").lower() == "false",
        "Android preset uses the official prebuilt template export path",
    )
    check(option("architectures/arm64-v8a").lower() == "true", "arm64-v8a enabled")
    for abi in ("armeabi-v7a", "x86", "x86_64"):
        check(option(f"architectures/{abi}").lower() == "false", f"{abi} disabled")
    check(option("package/signed").lower() == "true", "APK signing enabled")
    check(
        option("package/unique_name") == "com.kntdec02.characterfoundation",
        "Android package id configured",
    )
    check(
        option("gradle_build/min_sdk") == "",
        "min SDK override left empty (prebuilt template default is 24)",
    )
    check(
        option("gradle_build/target_sdk") == "",
        "target SDK override left empty (prebuilt 4.7.2 template default is 36)",
    )
    check(option("export_path", preset).endswith(".apk"), "Android export path ends in .apk")
    check("tests/*" in option("exclude_filter", preset), "tests excluded from APK payload")

    check("character_touch_controls.gd" in player_scene, "player scene embeds touch controls")
    check(
        "InputEventScreenTouch" in touch_script and "InputEventScreenDrag" in touch_script,
        "touch overlay handles raw screen touch/drag",
    )
    check("character_input_driver.gd" in player_scene, "desktop/gamepad input adapter remains separate")

    for action_script in (
        "character_action_definition.gd",
        "character_action_library.gd",
        "character_action_request.gd",
        "character_action_instance.gd",
        "character_action_runtime.gd",
    ):
        check(
            (ROOT / "scripts/character" / action_script).is_file(),
            f"Action SDK script exists: {action_script}",
        )
    action_library_path = ROOT / "data/actions/universal_actions.tres"
    check(
        action_library_path.is_file()
        and 'script_class="CharacterActionLibrary"' in action_library_path.read_text(encoding="utf-8")
        and 'action_id = &"wave"' in action_library_path.read_text(encoding="utf-8"),
        "universal Action SDK library resource is authored",
    )
    for definition_name in ("rosalie_blackwood.tres", "scout_mannequin.tres"):
        definition_text = (ROOT / "data/characters" / definition_name).read_text(encoding="utf-8")
        check(
            "res://data/actions/universal_actions.tres" in definition_text
            and "supported_actions" in definition_text,
            f"{definition_name} declares its Action SDK library and supported actions",
        )
    ui_script = (ROOT / "scripts/character/playground_ui.gd").read_text(encoding="utf-8")
    check(
        "ButtonAction_" in ui_script and "ActionStatus" in ui_script and "&\"actions\"" in ui_script,
        "playground UI exposes the Actions tab and per-action controls",
    )
    generator_script = (ROOT / "tools/generate_character_definitions.gd").read_text(encoding="utf-8")
    check(
        "_build_universal_action_library" in generator_script
        and "ACTION_LIBRARY_PATH" in generator_script,
        "definition generator authors the universal action library",
    )

    for marker in (
        "workflow_dispatch:",
        "Godot_v${GODOT_RELEASE}_linux.x86_64.zip",
        "Godot_v${GODOT_RELEASE}_export_templates.tpz",
        "tests/test_character_foundation.gd",
        "tests/smoke_player.gd",
        "tests/smoke_playground.gd",
        "res://scenes/demo.tscn",
        "--export-debug",
        "actions/upload-artifact@v4",
    ):
        check(marker in workflow, f"workflow contains {marker}")

    check((ROOT / "LICENSE").is_file(), "root MIT license preserved")
    check((ROOT / "addons/wigglebone/LICENSE").is_file(), "WiggleBone license preserved")
    readme = (ROOT / "README.md").read_text(encoding="utf-8")
    check("Bonbon-izo/rosalie-blackwood-character" in readme, "upstream attribution present in README")
    check((ROOT / ".gitignore").is_file(), "gitignore present")
    check("build/" in (ROOT / ".gitignore").read_text(encoding="utf-8"), "build outputs ignored")
    check("*.apk" in (ROOT / ".gitignore").read_text(encoding="utf-8"), "APK files ignored")
    check("*.keystore" in (ROOT / ".gitignore").read_text(encoding="utf-8"), "keystores ignored")

    print(f"CI PROJECT CHECKS: {checks - len(failures)}/{checks} passed")
    if failures:
        for failure in failures:
            print(f"FAIL: {failure}")
        return 1
    print("CI PROJECT CHECKS: PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
