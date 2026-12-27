# Character Foundation Implementation Plan

Baseline facts are in `docs/character-audit.md`. This plan keeps Rosalie's
authored assets and legacy scripts intact, adds a reusable runtime layer, and
records honest fallbacks where the source art has no data.

**Current increment (2026-12-27):** [Phase 2 Action SDK](phase2-action-sdk.md),
build `4067ff0`, continues the universal foundation from `5dd2fcc`. The original
five phase headings below are historical; the current Phase 2 boundary is the
Action SDK and its later consumers.

The SDK adds a layer above `CharacterController`: request -> validation ->
controller execution / guarded pose presentation -> terminal outcome. Data
libraries and each character's supported-action declaration select behavior.
One active timeline uses priority/interruption policy; locomotion, collision,
balance and the final `PoseGuardModifier` remain authoritative. The evaluated
pose order now includes jump/landing rotations, then independent action
rotations, before final guardrails.

Delivery evidence: hosted [run 52057558071](https://github.com/kntdec02/character-foundation/actions/runs/52057558071)
passed **2,289 checks / 16 sentinels**, project checks **50/50**, persistence,
smoke/legacy tests and APK checks **16/16**. Downloaded artifact
[17954024970](https://github.com/kntdec02/character-foundation/actions/runs/52057558071/artifacts/17954024970)
contains the **49,777,086-byte** `1.5.0-phase2` / code 5 ARM64 APK, SHA-256
`69c65c3fa117c130040350fb368e3adf9eba922048290100e6d4c0fd1a4a242f`.

Development findings: Scout tests must await Scout's active guards rather than
disabled Rosalie modifiers; clean pose-isolation checks must wait out the
existing post-teleport landing overlay. Both test issues were corrected before
the passing runs. Request/validation/controller/animation/outcome contracts,
source locations and remaining lifecycle limitations are documented in the
delivery record. Jump completion means launch acceptance, and gesture
completion means the pose timeline ended, rather than exact pose achievement.

Next dependencies: Action SDK consumers such as AI choreography, then validated
customization packages, modular clothing, downloadable packs and world
generation. These remain future work. Physical-device visual/touch/FPS/thermal
acceptance also remains open; use the Action SDK device checklist.

## Architecture

```
input adapter            CharacterInputDriver  (keyboard/mouse/gamepad + TouchControls signals)
      |
intent / validation      CharacterController  (typed public API, CommandResult, physics only)
      |-- MovementConfig resource (capsule via CharacterBody3D + move_and_slide)
      |-- LocomotionAnimator  (existing clips; explicit fallbacks)
      |-- CharacterRig        (visuals, skeleton modifiers, look-at, IK, pose guardrails)
      |-- AppearanceManager   (slots, equipment, colors, body parameters, presets, save/load)
      |-- PerformanceManager  (quality tiers, metrics)
      `-- OrbitCameraRig      (independent yaw/pitch/zoom/collision)
```

- One authoritative physical transform: `CharacterController` (`CharacterBody3D`)
  at ground origin. `ModelPivot` only carries visual facing; the camera rig is
  independently oriented. No normal gameplay API writes physics coordinates.
- Typed resources/classes: `CharacterMovementConfig`, `JointProfile`,
  `SkeletonContract`, `AppearanceAsset`, `CharacterCommandResult`.
- Unsupported actions return `CharacterCommandResult` with
  `UNSUPPORTED`/`BLOCKED`/`CLAMPED` and a stable reason code, never silent
  success.
- Stable asset IDs, preset IDs, and JSON appearance saves contain data only
  (no scripts or object serialization).
- Both LOD armatures receive identical procedural/scaling data.

## Phased work and acceptance tests

### Phase 1 — Movement and camera

- `CharacterController`: `Move`, `MoveTo`, `Stop`, `Face`, `Jump`, `Dash`,
  optional `Climb`/`Follow`. Finite input checks, speed clamp, capability flags,
  cooldown, grounded/jump checks, restricted-zone point checks, limited local
  straight-line `MoveTo` (max range, horizontal obstruction queries, height
  difference limit, arrival/timeout result). Configurable gravity, jump height,
  acceleration/deceleration, air control, turn speed, floor snap, slope limit,
  dash speed/duration/cooldown.
- `OrbitCameraRig`: full 360-degree yaw, configurable pitch limits, smooth
  zoom with clamps, `SpringArm3D` sphere cast collision with exclusion of the
  character, front/right/back presets, planar camera basis for movement.
  Camera orbit never rotates the character while idle.
- `CharacterTouchControls`: virtual joystick, full-screen drag area for
  camera orbit, two-finger pinch zoom, independent touch-index tracking for
  Jump/Dash/Run buttons, `MOUSE_FILTER_STOP` isolation and layering below
  playground panels. Desktop keeps keyboard/mouse/gamepad through
  `CharacterInputDriver`.
- `LocomotionAnimator`: reuses Idle/Walk_Start/Walk/Walk_Stop_Left/Right.
  Run = faster `Walk` playback (documented fallback). Airborne = `Idle`
  fallback because no jump/fall clip exists. Cross-fades and stop-phase choice
  are kept from the original behavior; legacy `AnimationStateMachine` is
  removed from the new visual instance to prevent competing writers.

Acceptance: walk/run/stop/jump/dash tests; invalid inputs reject/clamp; wall,
thin-wall dash, walkable ramp and steep slope tests; restricted zone; camera
360 orbit, clamps, zoom smoothing, collision and basis tests; multitouch
isolation test.

### Phase 2 — Anatomical guardrails and procedural posing

- `JointProfile` (Resource): mode (`swing_twist` or `hinge`), swing limit,
  twist limit, hinge axis, min/max angle, optional angular speed. Defaults are
  conservative game-rig heuristics grounded in the existing clips' measured
  ranges (see audit), not medical limits.
- `PoseGuardModifier` (`SkeletonModifier3D`, appended after existing
  look-at/eye modifiers on both skeletons). Godot 4.7 calls
  `_process_modification_with_delta(delta)`; that is implemented, with
  `_process_modification()` kept only as a direct-call compatibility wrapper.
  Evaluation inside the guard is:
  1. Body scale application from the appearance layer.
  2. Analytic two-bone IK for arm reach and foot placement (unreachable
     targets clamp to the reachable shell; non-finite targets are rejected).
     Arm/leg solves are hinge-aware: the upper bone is aligned so the lower
     hinge axis lies in the bend plane, then the lower bone rotates about its
     authored hinge axis. Because `Foot.L/R` are not children of `Shin.L/R`,
     foot IK solves thigh/shin against a virtual shin tip and translates the
     root-level `Ankle_Pivot.L/R` control branch to reach the clamped Foot
     target.
  3. Manual joint pose requests applied in bone rest-local space as additive
     quaternion deltas.
  4. Final normalization + swing-twist/hinge clamping of every profiled bone.
  Existing skeleton modifiers (secondary WiggleBone/SpringBone/EyeJitter and
  look-at/eye modifiers) are earlier children and run before the guard, so
  their output is also bounded where profiles exist; hair/skirt secondary
  modifiers remain optional and can be toggled. The evaluated order is:
  animation/earlier modifiers -> body scales -> IK chains -> manual deltas ->
  final guardrails. Tests sample poses at `modification_processed` because
  Skeleton3D rollback can hide modifier results outside the update.
- `CharacterRig` API: `LookAt`, `AimHead`, `Reach`, `SetJointPose`,
  `ResetPose`, `SetFootTarget`/`SetFootPlacementEnabled`,
  `SetSecondaryEnabled`, `SetJointLimit`, `GetJointState`. World-space targets
  and local-rest-space joint rotations are documented in code. Existing
  high/low `LookAtModifier3D`, `EyeJitterModifier`, `FaceAnimator`, and
  `SpringBoneFringe` are preserved; auto look-target scanning is ported from
  the legacy controller.

Acceptance: extreme head/elbow/knee/spine requests return `CLAMPED` and remain
inside configured limits after evaluation; ordinary clips still play and the
rig stays finite; unreachable reach/foot targets clamp without NaNs; reset
restores; secondary effects disable cleanly; auto/manual look-at targets work.

### Phase 3 — Modular appearance and body adjustment

- `SkeletonContract`: required bone list, rest-origin fingerprint, required
  skin/mesh node checks, version. `AppearanceAsset`: stable ID, slot, display
  name, license, provenance, compatibility requirements, kind. Slots: `body`,
  `face`, `hair`, `upper_clothing`, `lower_clothing`, `footwear`, `accessory`.
  Authored Rosalie assets are registered with `replaceable=false` except
  accessories; attempting to replace or unequip required fused assets is
  rejected without touching the current appearance.
- Original test accessories: `test_ribbon_crimson` and `test_ribbon_azure`
  (clearly labeled original test assets, MIT, generated as five primitive
  pieces on each LOD during equip; 10 mesh instances total attached to the
  `Head` bone via `BoneAttachment3D` on both skeletons). Accessory slot has
  `none` default. No external art is vendored.
- `AppearanceManager`: `SetAppearance`, `Equip`, `Unequip`, `SetColor`,
  `SetBodyParameter`, `ResetAppearance`, `LoadPreset`, `ValidateAsset`, `Save`,
  `Load`, plus registry/slot/queries. Bounded parameters: height,
  body width, limb length in `[0.85, 1.15]`, head size in `[0.80, 1.25]` and
  `morph:<actual shape name>` in `[0, 1]`. Bone scaling is committed through
  both guard modifiers; height/width on Root, head on Head, arm/leg length on
  limb roots. Leg-length compensation (`ModelPivot` offset, clamped) and
  capsule resizing are applied as absolute targets, not accumulated. IK derives
  segment lengths from currently posed bones. Reset clears morphs, tints,
  overrides and accessories and restores body/capsule defaults.
- Colors: hair, eyes, skin tint via a copied tint-capable cell shader
  (`scripts/character/shaders/character_tint_cell.gdshader`, derived from the
  original cell shader; original assets unchanged) and per-surface override
  materials. Setting the default white removes overrides and restores authored
  materials.
- Face morphs use a manual layer added to `FaceAnimator`; blink/expression
  automation keeps working. `Basis` and unknown shapes are rejected.
- Presets: versioned JSON under `data/appearance/` (`preset_default.json`,
  `preset_test_styled.json`) with schema version 1, defaults, validation,
  missing/v0→v1 migration returning `CLAMPED` and safe fallback. Save/load uses
  data-only JSON at `user://rosalie_appearance.json`; invalid asset
  IDs/colors/parameters/schema/JSON are rejected transactionally with no
  partial state loss.

Acceptance: adjustments change both LOD rigs and collision, are finite and
reversible; morph clamp and animator layering; colors apply/clear; accessory
swap rebuilds/attaches on both LOD heads and reset removes generated nodes;
invalid asset/contract is rejected; save/load round-trip; missing/corrupt
preset falls back safely. The automated suite covers these claims; live
walking visual follow and final ribbon placement still need a rendered review.

### Phase 4 — Playground

- `scenes/character_playground.tscn` + procedural `CharacterPlayground` builds
  a 25-child arena: floor and perimeter walls (±9 m), obstacle wall panel at
  `(2.75, 0.9, 4.0)` (`3.5 x 1.8 x 0.36`), an authored 8.3-degree walkable ramp
  at `x=-4.5` rising to a platform top near y=0.643, a restricted `Area3D` at
  `(4.2, 0.8, -2.0)` on physics layer 2 (`2 x 1.6 x 2`), look-target orb at
  `(1.4, 1.45, 2.4)` and corner/floor decor. The movement tests add and remove a
  temporary 55-degree slope to verify the 45-degree slope limit; there are no
  built-in stairs or separate 30/55-degree ramps.
- `CharacterPlaygroundUI` (CanvasLayer 10): touch-sized tabs for Movement,
  Camera, Pose, Appearance, Performance and Debug with sliders, selectors,
  buttons, checkboxes, reset and apply actions; top bar has Safe reset and
  Hide/Show UI. `DebugOverlay` (CanvasLayer 8) is a toggleable Control showing
  projected skeleton points/lines, capsule wireframe, active IK targets and HUD
  text plus a rejected-command log in the Debug tab. Runtime character code
  never depends on the overlay, and it is not restricted to debug builds.

Acceptance: scene loads headless, geometry and UI exist, movement/jump/reset
work, debug toggles don't error, UI and touch layers isolate input.

### Phase 5 — Android performance and delivery

- `PerformanceManager` implements runtime-only LOW/MEDIUM/HIGH tiers:
  - LOW: 0.75x 3D render scale, LOD high end/low begin 2.2/2.2 m (equal, zero
    margins, no overlap), sun shadows off, camera far 80 m, secondary motion
    and foot IK off. Secondary toggling deactivates SpringBone, EyeJitter and
    WiggleBone modifiers on both rigs.
  - MEDIUM: 1.0x, LOD high end/low begin 4.5/4.5 m (equal, zero margins, no
    overlap), 25 m sun shadows, far 150 m, secondary on, foot IK off.
  - HIGH: 1.0x, LOD high end/low begin 7.0/7.0 m (equal, zero margins, no
    overlap), 45 m sun shadows, far 200 m, secondary and foot IK on.
  Tier changes also re-apply LOD ranges/visibility to generated accessory
  meshes. Phase 2 changed these from the initial overlapping values after the
  first physical playtest identified the overlap defect (see audit §6.7). Accessories can be hidden independently while remaining equipped.
  Telemetry uses `Performance` monitors + viewport/adapter/motion/accessory
  state and drives UI/tests; headless host readings are explicitly not device
  measurements.
- Texture/import optimization and Mobile/Compatibility shader verification are
  deferred until a GPU/device exists. Original GLB import settings and 2K+ PNGs
  were not mutated; ETC2/ASTC import is enabled so Android export validation
  passes while the desktop default renderer stays Forward Plus.
- **Android delivery is built and statically verified in GitHub-hosted CI.**
  `export_presets.cfg` contains an ARM64-only `Android` debug preset (package
  `com.kntdec02.characterfoundation`, debug signing, prebuilt export template;
  min/target SDK overrides left empty for prebuilt export; the built manifest
  reports min SDK 24 (4.7.2 prebuilt template default) and target SDK 36).
  `.github/workflows/ci.yml` provisions Godot 4.7.2 + templates, JDK 17 and
  Android SDK on Ubuntu, runs all headless checks and exports/uploads the APK
  and test reports, with `workflow_dispatch`. The first green run
  ([51780797760](https://github.com/kntdec02/character-foundation/actions/runs/51780797760),
  commit `cee9e57`) passed all checks and uploaded a signed ARM64 debug APK
  (49,518,733 bytes, artifact 17846399677, expires 2027-01-24). The local host
  and CI runner still have no physical Android device or GPU/display, so
  device tests and Android visual/performance claims remain unverified; see
  `docs/character-audit.md` §6.6 for artifacts, limitations and the
  physical-device checklist.

## Risks

- Analytic IK and hinge axes are derived from measured rest/clip data; small
  visual deviations on live art need GPU review.
- Low-poly LOD and high-poly LOD have different mesh order and low-poly lacks
  facial shapes and hidden legs; all systems address nodes explicitly.
- Run/jump/dash lack authored clips; motion is implemented but presentation is
  a documented fallback.
- Rigid ribbon accessory is stylized and intentionally simple; it is labeled a
  test asset, not production equipment.
- Android device thermal/FPS behavior is completely unverified on this host.


## Implementation status and measured verification (2026-12-25)

Implemented on branch `feature/character-foundation` against Godot
`4.7.2.stable.official.ed1daf0bf` (headless, via the `/home/tools/godot` glibc
wrapper):

- Typed core resources and runtime classes under `scripts/character/`; legacy
  scripts/scenes and original assets kept. `scripts/FaceAnimator.gd` only gains
  an additive manual morph layer. New scenes:
  `scenes/player_character.tscn`, `scenes/character_playground.tscn`.
- Runtime data/presets under `data/appearance/`; tint shader under
  `scripts/character/shaders/`.
- Tests under `tests/`:
  - `test_character_foundation.gd`: **PASS, 1405 checks, 0 failures** (exit 0)
    after Phase 2 mobile-playtest regression coverage was added (Phase 1 had
    1,166 checks).
    The suite includes nine section-completion sentinels so a runtime script
    error that aborts a section cannot produce a false PASS. It verifies
    successful user-save path backup/restore and removes temporary save files.
  - `smoke_player.gd` and `smoke_playground.gd`: both exit 0.
- Legacy `res://scenes/demo.tscn` ran headless for 120 frames with exit 0;
  `--headless --editor --path . --quit` exited 0 (only harmless host fontconfig
  warnings).

Honest limitations remain as listed in `docs/character-audit.md` §6.5: no
physical Android/GPU/display verification, no alternate art for required fused
slots, no authored run/jump/dash/landing clips, and body parameters are bounded
skeleton scaling rather than new body morphs. The Android preset, workflow and
first green GitHub Actions run are documented in `docs/character-audit.md`
§6.6; a physical-device playtest and real GPU/Mobile performance measurements
remain separate evidence not yet available. Configura was assessed at pinned
commit `0a7b08b74a5a7e684d3242cf3f1140cffed023cb` and deliberately not vendored;
the native layer provides the validated APIs and keeps the repository small and
exportable without its editor/example tree.


## Phase 2 mobile-playtest correction status (2026-12-25)

After the first physical Android playtest of the Phase 1 APK, Phase 2 applied
targeted corrections without changing the foundation architecture or authored
assets: screen-relative movement/camera basis and input signs; camera pitch/
near-clip/collision/occlusion-hide tuning; runtime-derived double-sided cloth
shader for the 26 authored cloth surfaces with preserved outline next-pass and
untouched authored GLB/materials/shaders; equal zero-overlap LOD handoffs
(LOW 2.2/2.2 m, MEDIUM 4.5/4.5 m, HIGH 7.0/7.0 m); multitouch deadzone/
hysteresis/response/smoothing and atomic cancellation on tab/hide/focus/resize;
a fully closable safe-area-aware six-category mobile UI with 48 px targets,
friendly labels, visible values/reset buttons and Diagnostics-only raw output;
six labelled stations with improved contrast; and a clean zoomable Inspect
mode.

`tests/test_character_foundation.gd` passes **1,405 checks, 0 failures** with
9/9 sentinels locally; both smoke tests and `tools/ci/verify_project.py` pass.
CI requires the exact new 1,405-check count plus 9/9 sentinels and clean-error logs.
See `docs/character-audit.md` §6.7 for evidence and the verification boundary.
**No second physical device playtest has been performed yet**, so visual
Mobile/Vulkan rendering, touch feel, real performance and multi-resolution
device layout remain unconfirmed; use the Phase 2 physical Android retest
checklist in `README.md`.

**Post-CI status (run 51797558320):** commit `65e58e6` on `main` passed the
full GitHub Actions workflow: foundation suite **1,405 checks / 0 failures**
(9/9 sentinels), both smoke tests, legacy demo, project config 40/40 and APK
verification 16/16. Artifact `rosalie-character-foundation-android-debug`
(artifact 17852934677) contains the 49,547,701-byte ARM64 APK with SHA-256
`d7b1a2855d3a7e2263d2f2a744fa3257c98b837d6884a1a2b17e2d6c23c6a894`;
`test-reports` is artifact 17853521962. Signing remained ephemeral because the
persistent debug-keystore Actions secrets were not configured (workflow support
is in place); see `docs/character-audit.md` §6.7. A second physical device
playtest is still required before claiming visual/touch/layout defects resolved.

## Development diary — integrated Mode 5 delivery (2026-12-26)

- Resumed the existing foundation at `7cc50dc` on `feature/character-foundation`;
  fetched the remote and confirmed no newer branch commits before editing.
- Integrated the user's confirmed Mode 5 diagnosis using a dedicated material
  manager. Preserved all 31 outline references and transparent eye surfaces;
  opaque materials no longer write ALPHA. Cached tint overrides remain stable.
- Added reversible model/clothing visibility with 21 leaves, nine groups,
  paired LOD clothing, mixed checkboxes and optional schema-1 persistence.
- Corrected asset assumptions from runtime inspection: low body has six surfaces,
  high body seven. Corrected accessory equip ordering so saved visibility applies
  immediately to newly built ribbons.
- Implemented thresholded content-drag scrolling and inertia; retained native
  slider/popup handling and independent gameplay touch ownership. Regression
  tests exposed horizontal-swipe tap replay and missing focus/resize cancellation;
  both were corrected before delivery.
- Fixed Customize drawer overflow from long OptionButton items, compact tab
  labels and clipped Reset/Show All controls. Added Model as the seventh tab.
- Extended the foundation suite to **1,633 checks / 12 sections**, all passing.
  Added isolated fresh-process save/write/read/invalid-startup verification.
- Kept movement, camera, animation, constraints and IK implementations; their
  existing behavioral regressions pass with the integrated material/UI work.
- Android identity remains `com.kntdec02.characterfoundation`; version code 2 /
  `1.2.0-mode5` identifies this integrated build. CI uses the existing Android
  workflow, now requiring the updated suite and startup checks.

- Pushed build commit `5177a1d3243e3f0ffa198b9e5987a15dfb768c5f` and dispatched
  CI run [51873511048](https://github.com/kntdec02/character-foundation/actions/runs/51873511048),
  which passed in 1m15s. The run verified project configuration 40/40, clean
  import, the 1,633-check suite, fresh-process persistence, smoke tests and APK
  manifest/signature/ARM64 payload. Artifact
  `rosalie-character-foundation-android-debug` (artifact 17882313262) contains
  the APK (SHA-256 `1407f4fd0d4b06f7516f97e2a7027ac5096027e17d365fd628ca54dc8890ec0b`).
  The build used an ephemeral debug signing certificate.

Delivery record and device acceptance checklist: [Mode 5 mobile delivery](mode5-mobile-delivery.md).
Physical GPU, finger ergonomics and sustained Android performance remain to be
verified with this APK, separately from the confirmed diagnostic Mode 5 test.

## Development diary — Phase 1 universal foundation (2026-12-26)

- Fixed the landing stumble at its state/animation source: ground contact now
  records impact/normal/slope, moving landings resume the locomotion cycle at
  momentum-appropriate cadence instead of replaying slow `Walk_Start`, and
  hard/unstable landings alone use bounded balance recovery. Added gait-aware
  walk/run/sprint movement, acceleration/deceleration, coyote time and
  grounded step-up with regression coverage for walls, ramps, steep slopes,
  steps, ledges, repeated jumps, hard landings and rapid interruptions.
- Added `CharacterDefinition` as the data-authored character contract, with
  generated Rosalie and Scout (25-bone procedural mannequin) definitions,
  semantic bone-role mapping, skeleton/clip mapping, movement parameters and
  joint profiles. `CharacterSwitcher` activates one complete character stack at
  a time; diagnostics are opt-in and preserve existing performance/UI controls.
- Corrected `JointProfile` swing-twist decomposition to clamp the original
  twist before computing swing; added auto axis resolution from rest bones and
  violation/non-finite diagnostics. Measured authored Rosalie look-at and Walk
  reaches against the corrected limits and adjusted data margins so preserved
  Mode 5 poses do not clamp; Scout start/air/handoff clips were made
  pose-continuous, verified by repeated runs with zero unexpected violations.
- Automated suite is now **1,841 checks / 13 sentinel sections**, all passing
  (three consecutive clean local runs). Smoke tests and isolated fresh-process
  startup persistence (`write`/`read`/`invalid`) pass. Reproducible host landing
  evidence and timing measurements are in
  [phase1-universal-foundation.md](phase1-universal-foundation.md).
- Phase 2 seams were kept deliberately narrow: definition/clip/role lookup,
  active-stack switcher and opt-in diagnostics only. Action SDK, AI
  choreography, importable customization, modular clothing/accessories,
  universal packs, gameplay environment interactions and procedural worlds are
  documented boundaries, not implemented.
- Android identity bumps to `1.3.0-phase1` / version code 3 for hosted export
  verification. Hosted CI run
  [`51915389559`](https://github.com/kntdec02/character-foundation/actions/runs/51915389559)
  passed on build commit `35660b2` (project checks 40/40, APK checks 16/16).
  Verified artifact
  [`17899491738`](https://github.com/kntdec02/character-foundation/actions/runs/51915389559/artifacts/17899491738)
  contains `rosalie-character-foundation-arm64-debug.apk` (49,664,837 bytes,
  SHA-256
  `ad6dbccde0b71bdc309e8d458c1998097e2babb30d1b97a500c9f94d0f95aae9`,
  `1.3.0-phase1`/code 3, `arm64-v8a`, valid v2/v3 signatures). A prior failed
  dispatch found a headless dummy-renderer teardown warning from retaining a
  PackedScene on a runtime definition; `visual_scene_path` now loads the scene
  on demand and the final run is warning-clean. Physical-device
  GPU/touch/FPS/thermal validation remains outstanding and is not claimed from
  headless host evidence.

## Development diary — Pre-Phase 2 jump, selector and mobile UX refinement (2026-12-27)

- Continued from the Phase 1 delivery on `feature/character-foundation`.
  Preserved the Phase 1 boundary: `CharacterDefinition` remains the single
  data-authored source, Mode 5 rendering and Rosalie's authored visuals are
  unchanged, and no Phase 2 action SDK, AI choreography, importable
  customization packages, modular clothing runtime, downloadable packs or
  procedural worlds were started.
- Added `CharacterJumpAnimator`, a deterministic lifecycle layer
  (`anticipation -> takeoff -> ascent -> apex -> descent -> landing ->
  recovery`) with distinct stationary/walk/run/sprint profiles, lead-leg
  asymmetry, fall-only descent preparation, impact-scaled landing absorption
  and recovery. `CharacterController.Jump()` starts anticipation on the launch
  tick so responsiveness is not delayed.
- Integrated the jump layer through `CharacterRig` and `PoseGuardModifier`:
  semantic roles map to rest-local deltas and profile hinge axes, Rosalie's
  detached `Foot.L`/`Foot.R` IK controls follow the legs, procedural targets
  are pre-resolved inside the same `JointProfile` as final guardrails, and
  forced idle/teleport clears the overlay and guard speed history. Rosalie uses
  `Idle` + procedural pose; Scout keeps authored air/landing clips with a
  `0.65` air overlay and `0.12 s` landing fade. Stationary/running Rosalie jumps
  and Scout's authored jump pass with zero violations/clamps.
- Replaced the hidden roster extension point with a built-in playground
  `CharacterSwitcher` plus reusable visible `CharacterSelectorBar`: generated
  silhouette badges, readable names/tooltips, active `●`/pressed highlight,
  `48–56 dp` targets and automatic registration/unregistration updates.
  Switching preserves position/facing, transfers camera/touch/input/debug
  ownership and rebuilds the drawer in place while preserving active tab, UI
  visibility and collapsed/expanded state. Rosalie customization values survive
  switching; Scout displays a `CustomizeUnavailable` note and stale Rosalie
  controls disappear.
- Added selector-aware responsive layout and compact small-landscape mode
  (`height <= 400 px`): slim top/inspection bars, capped drawer width near
  `44%`, selector beside rather than over the drawer, `Category` dropdown and
  `Close` at `48 dp` replacing the tab grid/result banner, tighter padding,
  safe-area containment, non-overlap with touch controls and selector touch
  blocking so swipes cannot switch characters, orbit or move the player.
  Existing swipe-anywhere scroll/tap arbitration, slider isolation and
  interruption cancellation remain intact.
- Extended `tests/test_character_foundation.gd` with `_test_jump_animation` and
  `_test_selector_and_mobile_ux`. Final local result:
  **1,978 checks, 0 failures, 15/15 completion sentinels** (consecutive clean
  runs); player/playground smoke tests, isolated startup
  `write`/`read`/`invalid`, project verification `40/40`, headless editor
  import and legacy 120-frame demo all pass. The final guardrail clamp test now
  stops the landing overlay and synchronously clears procedural rotations so it
  tests the final guardrail pass instead of the procedural pre-clamp.
- Android identity bumps to `1.4.0-prephase2` / version code `4`. Pushed build
  commit `6b04ee75b5cdebbcddda34461aebfd7980718ec1` and dispatched hosted CI run
  [`52047661221`](https://github.com/kntdec02/character-foundation/actions/runs/52047661221),
  which **passed** in about 1m54s: project checks 40/40, clean headless import,
  1,978-check suite / 15 sentinels, startup `write`/`read`/`invalid`, smoke and
  legacy demo logs, signed ARM64 export and APK verification 16/16. Verified
  artifact [`17951570115`](https://github.com/kntdec02/character-foundation/actions/runs/52047661221/artifacts/17951570115)
  contains `rosalie-character-foundation-arm64-debug.apk` (49,718,485 bytes,
  SHA-256 `09e6854ca65de1982eb66eb449707dd9aca38b68cbcb5078bb188d5231ee0755`)
  with version `1.4.0-prephase2`/code 4, min SDK 24/target 36, `arm64-v8a`
  only and valid v2/v3 signatures using an ephemeral CI debug certificate; the
  artifact zip is 48,862,891 bytes with SHA-256
  `7192dcf5e9f6bfd24d60a0f41d66b42bff0e642a1b80b7bc5efa3d2f058a2cab`.
- Physical-device verification is still outstanding: procedural jump visual
  quality, selector/touch ergonomics, compact landscape layout, sustained FPS
  and thermal behavior cannot be verified on this headless host. No on-device
  improvement is claimed from headless evidence. Delivery record and focused
  device checklist: [pre-phase2-mobile-refinement.md](pre-phase2-mobile-refinement.md).
