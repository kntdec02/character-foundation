# Rosalie Blackwood — Anime-Style Third-Person Character Base

A stylized anime 3D character for Godot 4.7, set up as a **base for third-person
games**. Includes two custom shaders, LOD support, procedural hair physics,
a locomotion animation set with footstep audio, facial expressions with
procedural blinking, eye jitter, and a configurable third-person camera
and controller.

> **Note:** This is a **foundation**, not a full gameplay character.
> The original v1.0.1 demo (`scenes/demo.tscn` / `scenes/character_body.tscn`)
> remains intact and is walking-only. The new default entry point,
> `scenes/character_playground.tscn`, adds the validated character foundation
> described below: run/jump/dash movement with documented animation fallbacks,
> independent camera, touch controls, rig guardrails/IK, modular appearance,
> performance tiers and automated tests. Combat and authored run/jump/dash/
> landing clips are still not included.

---

## Character Foundation

This work builds on the upstream repository
[Bonbon-izo/rosalie-blackwood-character](https://github.com/Bonbon-izo/rosalie-blackwood-character)
at `83fefee` (`v1.0.1`). The original commit history, authored Rosalie assets,
`scenes/demo.tscn`, legacy scenes/scripts and the root MIT `LICENSE` are
preserved. WiggleBone remains under its own MIT license in
`addons/wigglebone/LICENSE`. The only legacy script modified is an additive
manual morph layer in `scripts/FaceAnimator.gd`.

### What is implemented

- **Reusable player scene** — `scenes/player_character.tscn` with
  `CharacterController`, independent `OrbitCameraRig`, `CharacterRig`,
  `PoseGuardModifier`s on both LOD skeletons, `AppearanceManager`,
  `PerformanceManager`, `LocomotionAnimator`, desktop/gamepad
  `CharacterInputDriver` and multitouch `CharacterTouchControls`.
- **Playground (default scene)** — `scenes/character_playground.tscn` includes
  a procedural test arena, obstacle wall, ramp/platform, restricted zone,
  look target, touch-first UI tabs (Movement, Camera, Pose, Appearance,
  Performance, Debug) and a toggleable debug overlay.
- **Movement and camera** — camera-relative walk/run/stop, jump, dash, facing,
  bounded straight-line `MoveTo` and optional `Follow`; typed
  `accepted`/`clamped`/`blocked`/`unsupported` results with stable reasons;
  independent 360-degree orbit, clamped smooth zoom and camera collision.
  Validation rejects non-finite input and respects walls, slopes, restricted
  zones and capability flags. `Climb` is explicitly unsupported.
- **Touch controls** — left virtual stick, drag-to-orbit camera, two-finger
  pinch zoom and Jump/Dash/Run buttons with isolated touch indices. Visible
  UI blocks new gestures while tracked gestures continue. Touch runs
  independently of keyboard/mouse/gamepad input.
- **Rig and appearance** — preserved look-at, eyes, blinking, expressions and
  hair physics across both LODs; final-pose joint guardrails, hinged reach/foot
  IK, reset/set-pose APIs; seven appearance slots, validated body parameters,
  material tints, actual facial morphs, versioned JSON presets/save-load.
  Accessory swapping is real (`none`, `test_ribbon_crimson`,
  `test_ribbon_azure`); the fused authored body/face/hair/outfits are required
  non-replaceable defaults because no alternate authored art exists.
- **Performance tiers** — runtime-only LOW/MEDIUM/HIGH render scale, LOD
  ranges, shadows, far clip, accessory visibility and secondary/foot IK
  toggles, with telemetry.
- **Documentation and tests** — see `docs/character-audit.md` and
  `docs/character-plan.md`; the automated suite is
  `tests/test_character_foundation.gd` (1,166 checks) plus player/playground
  smoke tests. Assets and provenance are documented there; Configura was
  assessed remotely and not vendored. The primitive test ribbons are original
  MIT-licensed project assets.
- **CI/CD** — `.github/workflows/ci.yml` runs on GitHub-hosted Ubuntu with
  official Godot 4.7.2, matching export templates, Temurin JDK 17 and Android
  SDK platform 36/build-tools 36.1.0. It performs headless editor import, runs
  `tests/test_character_foundation.gd`, `tests/smoke_player.gd`,
  `tests/smoke_playground.gd` and the legacy `scenes/demo.tscn` smoke run,
  checks logs for runtime errors and completion sentinels, builds a signed
  debug APK, validates its signature/manifest/ARM64 payload, and uploads the
  `test-reports` and `rosalie-character-foundation-android-debug` artifacts.
  Manual runs are available through `workflow_dispatch`.

### Android build

- **Entry point:** `scenes/character_playground.tscn`; legacy `scenes/demo.tscn`
  is preserved and remains runnable.
- **Preset:** `Android` in `export_presets.cfg`, debug APK, `arm64-v8a` only,
  package `com.kntdec02.characterfoundation`, debug-signed with the standard
  debug keystore. Prebuilt-template export does not allow min/target SDK
  overrides (Godot rejects non-empty overrides unless Gradle build is enabled),
  so those options are empty. The built APK manifest reports min SDK 24 (the
  Godot 4.7.2 prebuilt template value) and target SDK 36, checked from the APK
  in CI; the physical playtest checklist targets Android 10+/API 29+ devices
  suitable for the Mobile Vulkan renderer.
- **Renderer:** desktop keeps the authored Forward Plus setting; the Android
  platform override selects Godot's **Mobile** (Vulkan) renderer because the
  project uses standard 3D spatial shaders, skinned meshes and
  `SkeletonModifier3D` features that Mobile supports, while avoiding the
  Forward Plus exporter warning. Mobile shader behavior on a physical GPU has
  not been visually verified on this host; use the physical-device checklist
  in `docs/character-audit.md`.
- **Export path:** `build/android/rosalie-character-foundation-arm64-debug.apk`
  (ignored by Git; use the workflow artifact).
- **CI artifact (first green run, commit `cee9e57`):** [workflow run
  51780797760](https://github.com/kntdec02/character-foundation/actions/runs/51780797760)
  uploaded `rosalie-character-foundation-android-debug`
  ([artifact](https://github.com/kntdec02/character-foundation/actions/runs/51780797760/artifacts/17846399677),
  zip 48,668,451 bytes, expires 2027-01-24) containing
  `rosalie-character-foundation-arm64-debug.apk` (**49,518,733 bytes /
  47.22 MiB**, SHA-256
  `04fef02e4fbac13a829cd0c15aab05587ba478df7c1b7dd508003c20862d2b92`)
  plus the `test-reports` artifact. GitHub artifact downloads require a
  signed-in account and expire; re-run the workflow (`workflow_dispatch`) to
  regenerate. See `docs/character-audit.md` §6.6 for verified CI checks,
  signature details and the physical-device checklist.

### Known limitations

- No run/jump/dash/landing animation clips exist upstream; `Walk` with faster
  bounded playback and `Idle` are explicit fallbacks. No assets were invented.
- No physical Android device or rendered GPU window has tested the build yet
  (CI builds and statically verifies the APK headlessly). Visual quality, live
  IK appearance, touch feel, launcher/themed-icon behavior, real FPS/draw
  calls/memory/thermal behavior and Mobile/Vulkan shader behavior require
  device confirmation; CI `aapt2` also reports the prebuilt template's missing
  `themed_icon` resource as a non-fatal warning.
- Authored body, face, hair and outfit pieces are fused; only accessories
  truly swap. Body parameters are bounded shared-skeleton scaling, not body
  morphs. Facial morphs exist on the high-poly LOD only.
- MoveTo is bounded straight-line movement, not navmesh pathfinding.

### Desktop and touch controls

The desktop driver uses `WASD`/arrow-independent actions, `Shift` for run,
`Space` for jump, `Q` for dash, `R` for camera reset, `C` for camera preset
cycle, `F3` for debug overlay, right-mouse drag for orbit and mouse wheel for
zoom; gamepad sticks/buttons mirror these actions. On touchscreens, use the
left stick to move, drag elsewhere to orbit, pinch to zoom, and the right-side
Jump, Dash and Run buttons. The playground tabs expose the scripted APIs as
well.

---

## Features

- Stylized anime 3D character with **two custom shaders** and hand-authored materials.
- **Walking locomotion set**: Idle, Walk_Start, Walk, Walk_Stop_Left, Walk_Stop_Right.
- **Footstep audio** synced to walk animations.
- **Two LOD levels** with automatic switching at 5 m.
- **Procedural hair physics** via the bundled [WiggleBone](https://github.com/AdamKormos/WiggleBone) addon.
- **Head and eye look-at** targeting, configurable by angle and range.
- **Procedural facial expressions** and **blinking** driven by blend shapes.
- **Subtle eye jitter** layered on top of look-at.
- **Third-person controller** with mouse + gamepad camera, smoothed zoom,
  and an animation state machine with cross-fade and deferred transitions.

**Not included:** running, sprinting, jumping, combat, interaction, inventory.

---

## Requirements

- **Godot 4.7 or newer** (uses `SkeletonModifier3D`, `LookAtModifier3D`, `ModifierBoneTarget3D`).
- No external dependencies beyond the bundled WiggleBone addon.

---

## Installation

1. Install via **AssetLib**, or extract the archive into your project root.
2. Open **Project → Project Settings → Plugins** and enable **WiggleBone**.

> If you already use WiggleBone, do not overwrite your copy.
> The bundled version is MIT-licensed — see `addons/wigglebone/LICENSE`.

---

## Quick Start

1. Create a new 3D scene with a floor
   (e.g. a `CSGBox3D` or a `StaticBody3D` with a collision shape).
2. Instance `res://scenes/character_body.tscn` into the scene.
3. Add a few `Node3D`s to the scene and put them in the `look_target` group —
   the character will turn its head and eyes toward them.
4. Run the scene (F5).

---

## Controls

Mouse look and mouse-wheel zoom work out of the box.
All other inputs are read through named actions — create them in
**Project → Project Settings → Input Map** before running.

| Action              | Default binding                | Purpose                        |
| ------------------- | ------------------------------ | ------------------------------ |
| `forward`           | `W` / Left stick up            | Move forward                   |
| `backward`          | `S` / Left stick down          | Move backward                  |
| `left`              | `A` / Left stick left          | Move left                      |
| `right`             | `D` / Left stick right         | Move right                     |
| `look_up`           | Right stick up                 | Camera pitch up                |
| `look_down`         | Right stick down               | Camera pitch down              |
| `look_left`         | Right stick left               | Camera yaw left                |
| `look_right`        | Right stick right              | Camera yaw right               |
| `gamepad_zoom`      | Gamepad button 8 (R3)          | Toggle gamepad zoom mode       |
| `gamepad_zoom_in`   | Left trigger (axis 4)          | Zoom in (in zoom mode)         |
| `gamepad_zoom_out`  | Right trigger (axis 5)         | Zoom out (in zoom mode)        |

**Mouse:** move to look, wheel to zoom.
**Deadzone:** `0.2` for all actions.

## Settings Reference

### `player_controller.gd`

Attached to the `CharacterBody3D` root.

**Look-at targeting**

| Export              | Default          | Description                                       |
| ------------------- | ---------------- | ------------------------------------------------- |
| `body_bone`         | `""`             | Bone used as the body pivot for head targeting    |
| `head_bone`         | `""`             | Bone used as the head pivot for eye targeting     |
| `look_target_group` | `&"look_target"` | Group scanned for look-at targets                 |
| `view_length`       | `10.0`           | Max distance for head targeting                   |
| `view_length_min`   | `1.2`            | Min distance for head targeting                   |
| `view_angle`        | `60.0`           | Head targeting FOV (degrees)                      |
| `eye_view_angle`    | `60.0`           | Eye targeting FOV (degrees)                       |

**Camera and input**

| Export                    | Default | Description                    |
| ------------------------- | ------- | ------------------------------ |
| `sens_horisontal`         | `0.5`   | Mouse horizontal sensitivity   |
| `sens_vertical`           | `0.5`   | Mouse vertical sensitivity     |
| `zoom_min` / `zoom_max`   | `0.5` / `6.0` | Camera zoom range         |
| `zoom_step`               | `0.5`   | Mouse-wheel zoom step          |
| `zoom_speed`              | `4.0`   | Gamepad zoom speed             |
| `zoom_smooth`             | `12.0`  | Zoom smoothing factor          |
| `gamepad_sens_horizontal` | `2.0`   | Right-stick horizontal speed   |
| `gamepad_sens_vertical`   | `1.5`   | Right-stick vertical speed     |
| `gamepad_deadzone`        | `0.15`  | Gamepad deadzone               |
| `rotation_speed`          | `10.0`  | Character turn speed           |

### `AnimationStateMachine.gd`

A small state machine on top of `AnimationPlayer`.

- Transitions live in the `transitions` dictionary with keys of the form
  `"<from>_to_<to>"` (e.g. `"Idle_to_Walk_Start"`).
- Each transition is a `Transition` resource (`xfade_time`, `priority`, `at_end`).
- `travel(to_state)` triggers a transition manually.
- If a transition has `at_end = true` and the current animation is still playing,
  the request is deferred until the animation finishes.
- On animation end, the highest-priority `at_end` transition matching the
  current state is chosen automatically.

### `Transition.gd`

| Property     | Type    | Description                                  |
| ------------ | ------- | -------------------------------------------- |
| `xfade_time` | `float` | Cross-fade duration in seconds               |
| `priority`   | `float` | Higher values win among automatic candidates |
| `at_end`     | `bool`  | Whether the transition fires automatically   |

### `FaceAnimator.gd`

Procedural expressions and blinking via blend shapes.

- Patterns are a `Dictionary` of
  `{ pattern_name: { "shapes": { shape: weight }, "duration_scale": float } }`.
- The blink layer runs independently; the final value per shape is
  `max(expression, blink)`.
- Supports single and double blinks.

| Export                                     | Description                       |
| ------------------------------------------ | --------------------------------- |
| `fade_speed`                               | Blend shape fade speed            |
| `idle_time_min` / `idle_time_max`          | Time between expressions          |
| `hold_time_min` / `hold_time_max`          | How long an expression is held    |
| `blink_interval_min` / `blink_interval_max`| Time between blinks               |
| `blink_close_duration` / `blink_open_duration` | Blink phase durations         |
| `double_blink_chance` / `double_blink_gap` | Double-blink behaviour            |
| `blink_shape_both`                         | Blend shape name used for blinking|
| `patterns`                                 | Dictionary of expression patterns |

## Face Blend Shapes

The character's face exposes the following blend shapes.
Use these names as keys in the `patterns` dictionary of `FaceAnimator.gd`.

### Blinking

| Shape          | Description                          |
| -------------- | ------------------------------------ |
| `Blink`        | Combined blink (both eyes)           |
| `Blink_Left`   | Left eye blink                       |
| `Blink_Right`  | Right eye blink                      |
| `Eyeshimmer`   | Combined eye shimmer                 |
| `Eyeshimmer_Left`| Left eye shimmer                   |
| `Eyeshimmer_Right`| Right eye shimmer                 |

### Eye detail

| Shape                | Description                          |
| -------------------- | ------------------------------------ |
| `Bulging_Eyes`       | Combined bulging eyes                |
| `Bulging_Eyes_Left`  | Left eye bulging                     |
| `Bulging_Eyes_Right` | Right eye bulging                    |
| `Iris_Big`           | Enlarged iris                        |
| `Iris_Small`         | Shrunken iris                        |
| `Iris_Up`            | Iris looking up                      |
| `Iris_Down`          | Iris looking down                    |

### Emotions (eyes)

| Shape               | Description                          |
| ------------------- | ------------------------------------ |
| `Anger_Eyes`        | Combined angry eyes                  |
| `Anger_Eyes_Left`   | Left angry eye                       |
| `Anger_Eyes_Right`  | Right angry eye                      |
| `Happy_Eyes`        | Combined happy eyes                  |
| `Happy_Eyes_Left`   | Left happy eye                       |
| `Happy_Eyes_Right`  | Right happy eye                      |
| `Sad_Eyes`          | Combined sad eyes                    |
| `Sad_Eyes_Left`     | Left sad eye                         |
| `Sad_Eyes_Right`    | Right sad eye                        |

### Eyebrows

| Shape                    | Description                       |
| ------------------------ | --------------------------------- |
| `Annoyance_Eyebrows`     | Annoyed eyebrows                  |
| `Anger_Eyebrows`         | Angry eyebrows                    |
| `Wide_Eyebrows`          | Raised / wide eyebrows            |

### Mouth

| Shape                  | Description                          |
| ---------------------- | ------------------------------------ |
| `Mouth_Smile`          | Smiling mouth                        |
| `Mouth_Default`        | Default / neutral mouth              |
| `Mouth_Sad`            | Sad mouth                            |
| `Mouth_Indignant`      | Indignant mouth                      |
| `Mouth_Open`           | Open mouth                           |
| `Mouth_Open_Smile`     | Open smiling mouth                   |
| `Mouth_Open_O`         | Open "O" mouth                       |
| `Mouth_Irritation`     | Irritated mouth                      |
| `Mouth_Teeth_Smile`    | Smiling mouth showing teeth          |

### Note

`Basis` is the neutral base shape and must stay at `0.0` — it is not meant to
be driven by `FaceAnimator`.

`Blink` (combined) is the default target of the blink layer
(`blink_shape_both` in `FaceAnimator.gd`). If you prefer per-eye blinking,
set `blink_shape_both` to an empty value and drive `Blink_Left` / `Blink_Right`
yourself.

### `EyeJitterModifier.gd`

A `SkeletonModifier3D` adding subtle jitter and roll to eye bones.
Runs after the look-at modifiers, so it layers on top of them.

| Export            | Default                | Description                     |
| ----------------- | ---------------------- | ------------------------------- |
| `eye_bones`       | `[&"eye_L", &"eye_R"]` | Bones to apply jitter to        |
| `jitter_strength` | `0.03`                 | Yaw/pitch amplitude (radians)   |
| `roll_strength`   | `0.01`                 | Roll amplitude (radians)        |
| `change_interval` | `1.5`                  | Time between new random targets |
| `smoothing_speed` | `6.0`                  | Jitter smoothing speed          |

---

## Customization

- **Look-at:** tune `view_angle`, `eye_view_angle`, `view_length` on the
  controller, or change `look_target_group`.
- **Expressions:** edit the `patterns` dictionary on the `FaceAnimator` node.
  Shape names must match the mesh's blend shapes.
- **Hair physics:** configure the WiggleBone nodes inside `rosalie_blackwood.tscn`.
- **LOD:** adjust the threshold in the import settings of `Rosalie Blackwood.glb`.

---

## Third-Party Licenses

- **WiggleBone** — MIT License, Copyright (c) Adam Kormos.
  Full text: `addons/wigglebone/LICENSE`.
- **Rosalie Blackwood upstream** — MIT License, Copyright (c) 2026 BonBon,
  from `https://github.com/Bonbon-izo/rosalie-blackwood-character` at
  `83fefee` (`v1.0.1`). Full text: root `LICENSE`.
- **Character foundation additions** — the native runtime scripts, tests,
  shaders, documentation, presets and primitive test ribbon geometry in this
  derivative are distributed under the same root MIT `LICENSE`; no Configura
  code/assets were vendored.

All original assets (model, textures, shaders, animations, scripts) are
distributed under the license in the root `LICENSE` file.

---

## Changelog

### 1.0.0
- Initial release.
