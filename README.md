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
> performance tiers and automated tests. The integrated Mode 5 build adds
> opaque depth-correct materials, content-drag scrolling and Model & Clothing
> visibility controls. The pre-Phase 2 refinement adds coordinated procedural
> jump/landing animation, a visible Rosalie/Scout selector with live switching
> and a compact small-landscape mobile layout. The first Phase 2 slice adds a
> data-authored Action SDK and an Actions tab for Rosalie and Scout. The diagnostic Mode 5 was
> confirmed on Android; the integrated build still requires physical
> visual/touch verification. Combat and authored run/jump/dash/landing clips
> are still not included.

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
  a procedural test arena with labelled movement, slopes, obstacles, camera,
  posing and appearance stations, obstacle wall, ramp/platform, restricted
  zone, look target, improved background/lighting contrast, a visible
  Rosalie/Scout character selector bar, a touch-first collapsible control
  drawer with eight categories (Movement, Actions, Camera, Body & Pose, Customize,
  Model, Graphics, Diagnostics), a clean Inspection mode with independent
  zoom/orbit and exit controls, and a toggleable debug overlay kept out of
  normal gameplay tabs.
- **Movement and camera** — camera-relative walk/run/stop, jump, dash, facing,
  bounded straight-line `MoveTo` and optional `Follow`; typed
  `accepted`/`clamped`/`blocked`/`unsupported` results with stable reasons;
  independent 360-degree orbit, clamped smooth zoom and camera collision.
  Joystick input is screen-relative: up/down move along the camera's
  ground-projected forward/back direction, left/right follow screen right/left,
  and diagonals combine them (regression-tested at camera yaw 0/90/180/270°).
  Rightward mouse/gamepad/touch look input turns the view right; camera orbit
  never rotates an idle character. Pitch is clamped to `[-20°, 65°]`, near
  clip is `0.08 m`, the spring-arm collision sphere is `0.26 m` with `0.16 m`
  margin, and the visual rig hides if collision pulls the camera below
  `0.8 m` to avoid showing clipped interior geometry. Validation rejects
  non-finite input and respects walls, slopes, restricted zones and capability
  flags. `Climb` is explicitly unsupported.
- **Procedural jump and landing animation** — `CharacterJumpAnimator` adds a
  deterministic anticipation, takeoff, ascent, apex, descent, landing-flexion
  and recovery lifecycle for stationary, walk, run and sprint jumps, with
  impact-scaled landing absorption and fall-entry preparation. `CharacterRig`
  maps semantic roles to rest-local deltas (including Rosalie's detached IK
  foot controls) and pre-resolves targets inside `JointProfile`; final
  `PoseGuardModifier` guardrails stay authoritative. Rosalie keeps its `Idle`
  fallback plus the procedural overlay; Scout keeps its authored air/landing
  clips with a scaled `0.65` overlay and `0.12 s` landing fade.
- **Character selector and compact mobile layout** — the playground owns a
  built-in `CharacterSwitcher` (Rosalie active, Scout hidden/disabled) and a
  visible `CharacterSelectorBar` with generated silhouette portrait badges,
  readable names, unmistakable active highlighting and `48–56 dp` targets.
  Switching preserves position/facing, transfers camera/touch/input ownership
  and rebuilds the drawer in place while keeping the active tab and UI state;
  Rosalie's customization values persist and Scout shows an explicit
  `CustomizeUnavailable` note. Imported characters appear on registration.
  Portrait puts the selector below the top bar; landscape puts it beside the
  drawer. Small landscape (`height <= 400 px`) uses `52/54 px` bars, caps the
  drawer near `44%` width, and replaces the tab grid/banner with a `Category`
  dropdown plus `Close` while keeping the character visible and controls
  non-overlapping and safe-area aware.
- **Touch controls** — safe-area-aware left virtual stick, drag-to-orbit
  camera, two-finger pinch zoom and 48dp+ Jump/Dash/Run buttons with isolated
  touch indices. The stick uses radial deadzone `0.16`, release hysteresis
  `0.10`, response exponent `1.25`, and smoothed acceleration/deceleration
  (`16`/`22`) with immediate stop on release/cancel. Visible top bar, panel
  and inspection bar consume touches so UI gestures never start movement or
  camera orbit; tab/panel/hide/inspection changes, focus loss/backgrounding,
  orientation or viewport resize cancel active touch ownership atomically
  instead of leaving stuck movement or action state. Touch runs independently
  of keyboard/mouse/gamepad input and supports simultaneous stick + camera +
  action fingers.
- **Rig and appearance** — preserved look-at, eyes, blinking, expressions and
  hair physics across both LODs; final-pose joint guardrails, hinged reach/foot
  IK, reset/set-pose APIs; seven appearance slots, validated body parameters,
  material tints, actual facial morphs, versioned JSON presets/save-load.
  Runtime material variants apply the confirmed Mode 5 fix: **37 opaque
  surfaces write no `ALPHA`**, four eye-shadow/glare surfaces keep transparency,
  and **31 outline passes** remain. The 26 open cloth surfaces retain
  double-sided shading. Authored GLB, materials and shaders remain unchanged.
  Accessory swapping is real (`none`, `test_ribbon_crimson`,
  `test_ribbon_azure`); the fused authored body/face/hair/outfits are required
  non-replaceable defaults because no alternate authored art exists.
- **Model & Clothing** — 21 individual parts, including 13 paired clothing
  items, under nine groups with mixed-state checkboxes, Show All, Hide All and
  Restore Defaults. Mesh and shared-surface hiding is reversible and separate
  from equipment. Save JSON on Customize persists visibility and appearance;
  the saved look loads automatically on restart. Missing or invalid saves use
  defaults. Hiding clothing cannot create missing underlying body geometry.
- **Panel scrolling** — swipe content, labels, buttons or checkboxes; movement
  beyond the drag threshold scrolls with inertia instead of activating a tap.
  Sliders and popup controls retain native handling. Focus loss, resize,
  canceled touches, tab switches and panel closing cancel scroll gestures.
- **Performance tiers** — runtime-only LOW/MEDIUM/HIGH render scale, shadows,
  far clip, accessory visibility and secondary/foot IK toggles, with telemetry.
  LOD handoffs use equal ranges with zero margins and no overlap: LOW high/low
  `2.2/2.2 m`, MEDIUM `4.5/4.5 m`, HIGH `7.0/7.0 m`, eliminating the previous
  `4.5–5.0 m` co-located high/low overlap.
- **Action SDK** — data-authored action definitions/libraries, typed parameters,
  capability/precondition validation, priority and cancellation policies,
  explicit lifecycle/stage outcomes and a separate guarded pose layer.
  Rosalie exposes seven actions and Scout six through the Actions tab;
  teleport/reset and character switching interrupt active timelines.
  See [the Action SDK contract and limitations](docs/phase2-action-sdk.md).
- **Documentation and tests** — see `docs/character-audit.md` and
  `docs/character-plan.md`; the automated suite is
   `tests/test_character_foundation.gd` (2,289 checks, 16 sentinel sections)
  plus player/playground smoke tests. Assets and provenance are documented
  there; Configura was assessed remotely and not vendored. The primitive test
  ribbons are original MIT-licensed project assets.
- **CI/CD** — `.github/workflows/ci.yml` runs on GitHub-hosted Ubuntu with
  official Godot 4.7.2, matching export templates, Temurin JDK 17 and Android
  SDK platform 36/build-tools 36.1.0. It performs headless editor import, runs
  `tests/test_character_foundation.gd`, `tests/smoke_player.gd`,
  `tests/smoke_playground.gd` and the legacy `scenes/demo.tscn` smoke run,
  checks logs for runtime errors and completion sentinels (including the exact
   2,289-check count and 16/16 sections), verifies restart persistence in three
   separate processes, builds a signed debug
  APK, validates its signature/manifest/ARM64 payload, and uploads the
  `test-reports` and `rosalie-character-foundation-android-debug` artifacts.
  Manual runs are available through `workflow_dispatch`. Persistent debug
  signing across CI runs is supported through encrypted repository secrets
  (`ANDROID_DEBUG_KEYSTORE_BASE64`, `ANDROID_DEBUG_KEYSTORE_PASSWORD`,
  optional `ANDROID_DEBUG_KEY_ALIAS`); when unset, CI generates an ephemeral
  debug keystore. No keystore or password is committed.

### Phase 1 universal character foundation

Data-authored `CharacterDefinition` resources drive Rosalie Blackwood and a second, generated 25-bone Scout mannequin with different proportions, names and clips. The same controller, rig, guardrails, landing/balance, jump and locomotion code serves both; `CharacterSwitcher` activates one complete character stack at a time. See [Phase 1 universal foundation delivery](docs/phase1-universal-foundation.md) and [Pre-Phase 2 refinement](docs/pre-phase2-mobile-refinement.md) for their historical verification records.

### Phase 2 — first Action SDK slice

Build `4067ff0` adds `RequestAction`, `CancelAction`, action lifecycle signals,
bounded history and data-authored controller/pose/wait timelines. Physical
execution uses the existing controller; semantic pose requests pass through
the final anatomical guardrails. Jump completion reports launch acceptance;
dash completion reports elapsed duration; gestures report timeline completion.
The Actions tab exposes default requests and outcomes on both characters.
The full suite now passes **2,289 checks / 16 sections**.
API details, remaining roadmap and physical-device checklist:
[Phase 2 Action SDK delivery](docs/phase2-action-sdk.md).

### Android build

Latest integrated delivery: [Phase 2 Action SDK, hosted CI record and device checklist](docs/phase2-action-sdk.md).
Older delivery records below retain their historical version numbers; the
older anatomical-guardrails “Phase 2” is a different milestone.

- **Current Android identity:** `1.5.0-phase2` / version code `5` for the
  Action SDK build on branch `feature/character-foundation`.
- **Action SDK CI green run (commit `4067ff0`):**
  [52057558071](https://github.com/kntdec02/character-foundation/actions/runs/52057558071)
  passed project checks **50/50**, foundation checks **2,289 / 0 failures**
  with **16/16 sentinels**, import, persistence, smoke/legacy tests, signed
  export and APK checks **16/16**.
  [Download ARM64 debug APK artifact](https://github.com/kntdec02/character-foundation/actions/runs/52057558071/artifacts/17954024970)
  (GitHub sign-in required; expires 2027-01-26). APK: **49,777,086 bytes**,
  SHA-256 `69c65c3fa117c130040350fb368e3adf9eba922048290100e6d4c0fd1a4a242f`.
  Downloaded bytes and artifact digest verified locally; hosted signature
  verification passed v2/v3. Physical-device acceptance remains outstanding.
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
- **Pre-Phase 2 CI green run (commit `6b04ee7`):** [workflow run
  52047661221](https://github.com/kntdec02/character-foundation/actions/runs/52047661221)
  succeeded on `ubuntu-24.04` with Godot `4.7.2.stable.official.ed1daf0bf`
  (all job steps green). It verified project configuration **40/40**, headless
  editor import, foundation suite **1,978 checks / 0 failures** with **15/15
  sentinels**, isolated startup `write`/`read`/`invalid`, player/playground
  smoke tests (`SMOKE: PASS`), legacy `scenes/demo.tscn`, signed ARM64 export
  and APK checks **16/16**.
  - APK artifact: `rosalie-character-foundation-android-debug`
    ([artifact 17951570115](https://github.com/kntdec02/character-foundation/actions/runs/52047661221/artifacts/17951570115),
    zip 48,862,891 bytes, SHA-256
    `7192dcf5e9f6bfd24d60a0f41d66b42bff0e642a1b80b7bc5efa3d2f058a2cab`,
    expires 2027-01-26): APK
    `rosalie-character-foundation-arm64-debug.apk`, **49,718,485 bytes
    (47.41 MiB)**, SHA-256
    `09e6854ca65de1982eb66eb449707dd9aca38b68cbcb5078bb188d5231ee0755`.
    Verified package `com.kntdec02.characterfoundation`, version
    `1.4.0-prephase2` (code 4), min SDK 24, target SDK 36, only
    `arm64-v8a`, valid APK Signature Scheme v2/v3 with the ephemeral CI debug
    certificate (`CN=Godot`, certificate SHA-256
    `0344c5c93c1c61654ecbb46bede1c6a8e544a59e8c6ec542d2e95c703d6534d3`).
  - Test reports:
    ([artifact 17950039752](https://github.com/kntdec02/character-foundation/actions/runs/52047661221/artifacts/17950039752),
    zip 14,039 bytes, expires 2027-01-10). Full record and focused device
    checklist: [pre-phase2-mobile-refinement.md](docs/pre-phase2-mobile-refinement.md).
- **Phase 2 CI green run (commit `65e58e6`):** [workflow run
  51797558320](https://github.com/kntdec02/character-foundation/actions/runs/51797558320)
  succeeded on `ubuntu-24.04` with Godot `4.7.2.stable.official.ed1daf0bf`.
  Headless editor import succeeded; foundation suite passed **1,405 checks, 0
  failures** with **9/9 sentinels**; player and playground smoke tests passed
  (`SMOKE: PASS player`, `SMOKE: PASS playground`); legacy `scenes/demo.tscn`
  loaded and ran 120 frames; project configuration passed **40/40**; APK
  verification passed **16/16**. Artifacts:
  - `rosalie-character-foundation-android-debug`
    ([artifact 17852934677](https://github.com/kntdec02/character-foundation/actions/runs/51797558320/artifacts/17852934677),
    zip 48,697,321 bytes, expires 2027-01-24): APK
    `rosalie-character-foundation-arm64-debug.apk`, **49,547,701 bytes
    (47.25 MiB)**, SHA-256
    `d7b1a2855d3a7e2263d2f2a744fa3257c98b837d6884a1a2b17e2d6c23c6a894`.
    Verified package `com.kntdec02.characterfoundation`, version
    `1.1.0-foundation`, min SDK 24, target SDK 36, only `arm64-v8a` native
    ABI, APK Signature Scheme v2+v3, signer DN
    `CN=Godot, OU=Godot Engine, O=Stichting Godot, C=NL`, certificate SHA-256
    `562a2786ac9b70d530ac2bfe5dd2781f33f78b92dab4fa1479171a0d39af946c`.
  - `test-reports`
    ([artifact 17853521962](https://github.com/kntdec02/character-foundation/actions/runs/51797558320/artifacts/17853521962),
    zip 12,535 bytes, expires 2027-01-08).
  GitHub artifact downloads require a signed-in account and expire; re-run
  the workflow (`workflow_dispatch`) to regenerate. Because signing is
  currently ephemeral (below), later runs produce a different APK SHA-256 and
  debug certificate; a docs-only follow-up commit triggers its own CI run.
- **Persistent debug signing (optional secrets):** an authorized repository
  administrator can store an encrypted debug keystore identity in the three
  Actions secrets above. Generate the debug keystore outside the repository
  with a strong store password and the standard debug DN
  `cn=Godot, ou=Godot Engine, o=Stichting Godot, c=NL` (so `CN=Godot` passes
  APK verification), base64-encode it to the secret, and keep a secure offline
  backup. Secret values are never printed by CI or committed. In the Phase 2
  run 51797558320 these secrets were **not configured** (CI logged
  `Persistent signing secrets are not configured; using an ephemeral CI debug
  keystore.`), and the session's OAuth grant covered `repo`/`workflow`, not
  repository secret administration; therefore each CI run generates an
  ephemeral debug keystore and APK SHA-256/certificate identity is not yet
  persistent between runs. The workflow support is ready for an authorized
  repository admin to add the three secrets. Debug signing is for side-load
  testing only, not Play Store release signing.

### Known limitations

- No run/jump/dash/landing animation clips exist upstream; `Walk` with faster
  bounded playback and `Idle` are explicit fallbacks. Rosalie's jumps now layer
  deterministic procedural pose changes over that fallback, but they are not
  authored animation clips. No assets were invented.
- A first physical Android playtest confirmed the APK launches and renders
  the playground, and exposed movement/camera direction mapping, cloth
  backface rendering, touch reliability/state cancellation and mobile UI
  density defects. Subsequent physical diagnostic testing confirmed Mode 5
  (opaque no-ALPHA plus outlines). Jump readability, selector ergonomics and
  compact-landscape layout for the pre-Phase 2 build are covered by automated
  headless checks, but **physical acceptance remains pending**. Visual cloth rendering
  under Mobile/Vulkan, touch feel/deadzone tuning, live IK appearance,
  launcher/themed-icon behavior, real FPS/draw calls/memory/thermal behavior
  and multi-resolution device layout still require the
  [integrated device checklist](docs/mode5-mobile-delivery.md#physical-android-acceptance);
  CI `aapt2` also reports the prebuilt template's missing
  `themed_icon` resource as a non-fatal warning.
- Authored slots have no alternative replacement art; only accessories
  truly swap. Body/face components share meshes; clothing and hair can be
  hidden independently. Body parameters are bounded shared-skeleton scaling, not body
  morphs. Facial morphs exist on the high-poly LOD only.
- MoveTo is bounded straight-line movement, not navmesh pathfinding.

### Desktop and touch controls

The desktop driver uses `WASD`/arrow-independent actions, `Shift` for run,
`Space` for jump, `Q` for dash, `R` for camera reset, `C` for camera preset
cycle, `F3` for debug overlay, right-mouse drag for orbit and mouse wheel for
zoom; gamepad sticks/buttons mirror these actions. On touchscreens, use the
left stick to move relative to the camera (up walks away from the camera,
right walks screen-right), drag empty space to orbit, pinch to zoom, and use
the right-side Jump, Dash and Run buttons. `Close` collapses the whole control
drawer; `Open Controls` reopens it from the top bar. `Inspect` enters the clean
studio stage with its own zoom/exit bar, and `Reset Character` restores the
default gameplay state without confirmation prompts. The seven playground
categories expose the scripted APIs with friendly labels; raw diagnostics stay
under Diagnostics.

---

## Features

- Stylized anime 3D character with **two custom shaders** and hand-authored materials.
- **Walking locomotion set**: Idle, Walk_Start, Walk, Walk_Stop_Left, Walk_Stop_Right.
- **Footstep audio** synced to walk animations.
- **Two LOD levels** with automatic switching (upstream default 5 m; the
  runtime performance tiers override this with non-overlapping handoffs at
  4.5 m MEDIUM, 2.2 m LOW and 7.0 m HIGH).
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
- **LOD:** adjust the threshold in the import settings of `Rosalie Blackwood.glb`,
  or use the runtime performance tiers; Phase 2 overrides handoffs at runtime
  (`4.5/4.5 m` MEDIUM, `2.2/2.2 m` LOW, `7.0/7.0 m` HIGH) with zero margins so
  high/low meshes never overlap.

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


---

## Phase 2 Physical Android Retest Checklist

Automated headless checks cannot validate GPU output or finger feel. For the
current pre-Phase 2 build, start with the focused jump, selector and compact
layout checklist in
[pre-phase2-mobile-refinement.md](docs/pre-phase2-mobile-refinement.md#pre-phase-2-device-acceptance-checklist).
After installing any CI artifact on an ARM64 Android 10+ device, also verify:

1. **Install/launch:** APK installs and launches into the playground; check
   logcat for Godot/Vulkan/shader errors before judging visuals.
2. **Joystick mapping:** at the starting camera yaw, stick up moves the
   character away from the camera, down toward it, left/right screen-left/right;
   orbit the camera ~90°/180°/270° and repeat all four directions plus
   diagonals. Camera orbit must not turn an idle character.
3. **Stick feel/state:** small touches inside the deadzone do nothing; tiny
   drift after engagement releases cleanly; releasing, backgrounding,
   rotating the device, changing tabs or hiding UI never leaves the character
   walking or stuck.
4. **Touch/UI isolation:** taps/drags on the top bar, open panel controls,
   Open Controls and the Inspection bar never move the character or orbit the
   camera; joystick + camera + Jump/Dash/Run work simultaneously with
   multi-touch; slider/dropdown/toggle/scroll interactions feel natural and
   targets are comfortable (~48dp).
5. **Rendering fix:** orbit around and view the open cloth coat/cape/skirt
   shells from front, side, back, below and inside angles; dark or missing
   cloth interiors should be gone while outlines, textures and colors match
   the authored look; walk through the 4.5 m LOD transition and check no
   doubled/flickering geometry; test LOW/MEDIUM/HIGH Graphics detail.
6. **Mobile layout:** test landscape on at least two aspect ratios/resolutions
   (including a notched/cutout device): character stays visible/central, no
   panel/control overlap, safe areas respected, every category usable,
   `Close` fully clears the gameplay view, `Open Controls` returns.
7. **Inspect mode:** `Inspect` hides stations, shows clean stage, resets view
   and offers zoom/exit; exit restores arena/controls without stuck touches.
8. **Playground readability:** identify all six labelled stations and confirm
   background/lighting contrast is readable; check every category label,
   friendly wording, visible slider values/reset buttons and Diagnostics-only
   raw output.
9. **Camera:** low/high pitch stops at limits, no wall clipping/awkward
   inside-geometry view, zoom feels smooth, wheel/pinch work, reset buttons
   restore defaults.
10. **Performance/diagnostics:** sample real FPS/draw calls/memory/thermal
    behavior per tier; record device model, Android version, GPU/resolution,
    pass/fail per item and screenshots/logcat for any remaining defect.
