# Rosalie Blackwood — Character Foundation Audit

Audit date: 2026-12-25. Upstream baseline: `83fefee` (`v1.0.1`, `main`).
Working branch: `feature/character-foundation`. The clone was clean before work
started; no user changes were present. Phase 2 device-playtest corrections are
recorded in §6.7; §6.6's Phase 1 CI numbers remain historical evidence.

## 1. Engine and repository baseline

| Item | Evidence |
| --- | --- |
| Project file | `project.godot` |
| Declared engine | Godot **4.7 or newer** (`config/features=PackedStringArray("4.7", "Forward Plus")`, README) |
| Renderer | Desktop default remains Forward Plus (with Windows D3D12 driver override); the Android platform override selects **Mobile (Vulkan)** via `rendering/renderer/rendering_method.mobile="mobile"`. Mobile shader rendering on a physical GPU is unverified. |
| Physics | Jolt Physics (`physics/3d/physics_engine="Jolt Physics"`) |
| Main scene | `res://scenes/character_playground.tscn` (new default). Legacy `res://scenes/demo.tscn` is preserved and runnable. |
| Headless verification engine | Official Godot **4.7.2.stable.official.ed1daf0bf** Linux arm64 build, run through the glibc loader in `/home/build/ubuntu-rootfs` because no Godot binary was installed on the Android/Termux host |
| Existing scenes | `scenes/character_playground.tscn`, `scenes/player_character.tscn`, original `scenes/demo.tscn`, `scenes/character_body.tscn`, `scenes/rosalie_blackwood.tscn` |
| Existing scripts | Original `scripts/player_controller.gd`, `AnimationStateMachine.gd`, `FaceAnimator.gd`, `EyeJitterModifier.gd`, `Transition.gd`, `moving_target.gd`; `addons/wigglebone/*`; new typed runtime scripts under `scripts/character/` |
| Android export preset | **Built and statically verified in GitHub Actions** ([run 51780797760](https://github.com/kntdec02/character-foundation/actions/runs/51780797760)) as `Android` (`[preset.1]`) in `export_presets.cfg`: debug APK, `arm64-v8a` only, `com.kntdec02.characterfoundation`, signed with a generated CI debug key, prebuilt Godot template export. Min/target SDK overrides are empty (required for prebuilt export); the built APK manifest reports min SDK 24 (Godot 4.7.2 prebuilt template default) and target SDK 36, asserted from the APK via `aapt2` in CI. No APK is committed to Git. |
| Toolchain on this host | `git`, Python 3.14, curl/unzip/tar. **No** Java/JDK, Gradle, adb, Android SDK, export templates or Godot binary on `PATH`; only Godot 4.7.2 was downloaded (77 MB) to `/home/tools/godot` for verification. CI provisions the Android toolchain on a GitHub-hosted Ubuntu runner. |

Baseline import (`godot --headless --path . --editor --quit`) completed with
exit code 0. Warnings during GLB import report that the walk clips contain a
`FootstepPlayer` track that cannot be resolved during the GLB import step; at
runtime all six imported clips report zero unresolved tracks. A 10 s headless
run of `res://scenes/demo.tscn` produced no script errors (exit 124 from the
timeout wrapper).

### Verification limits on this host

- No GUI/GPU/display is available to the agent, so no new screenshot or visual
  quality claim is made. Existing repository screenshots (`screenshots/`) show
  the shipped high-poly character in Forward Plus.
- Frame timing, draw calls, GPU memory and APK size could not be measured on a
  real Android device or with GPU rendering. Headless engine runs validate
  logic/physics only.
- The GitHub-hosted CI/APK run is tracked in §6.6; no rendered device or
  physical Android playtest evidence exists on this host.

## 2. Asset inventory (parsed GLB + imported Godot scene)

Source: `assets/Rosalie_Blackwood/Rosalie Blackwood.glb` (26,620,680 bytes,
glTF 2.0, Blender I/O 5.2.40). Measured by `tools/inspect_character.gd` and
`tools/inspect_motion.gd` (the temporary probe scripts used while auditing were removed).

### Meshes and geometry

- **30 MeshInstance3D nodes**, 41 surfaces, 85,852 vertices (sum over both LODs),
  117,069 triangles (sum over both LODs). All are skinned.
- **High-poly LOD** (`Armature/Skeleton3D`, 15 meshes; hidden at >= 5 m by
  `visibility_range_end`):
  - `Body_Highpoly` (mesh `Cube.012`): 7 surfaces, 11,304 verts, 18,708 tris,
    **34 blend shapes**, AABB height 1.705 m (y 0.0005..1.706). Surfaces use
    `Body_Skin_Material`, `Dot_Material`, `Face_Skin_Material`,
    `Eye_Shadow_Material`, `Iris_Color_Material`, `Iris_Highlights_Material`.
  - `Hair_Highpoly`: 1 surface, 19,304 verts, 19,807 tris.
  - 13 separate skinned cloth meshes (`Cloth_Highpoly` .. `Cloth_Highpoly_012`,
    source meshes `Belt.003`..`Belt.022`): 19,319 verts / 32,060 tris.
- **Low-poly LOD** (`Armature_001/Skeleton3D`, 15 meshes; visible at >= 4.5 m
  with its own armature):
  - `Body_Lowpoly`: 6 surfaces, 2,464 verts, 3,355 tris, **0 blend shapes**,
    AABB only y 0.807..1.706 (legs/feet are not present in this body mesh; they
    are covered by the low-poly boot mesh while hidden).
  - `Hair_Lowpoly`: 9,826 verts, 9,902 tris.
  - 13 cloth meshes (`Cloth_Lowpoly`..`Cloth_Lowpoly_012`), 16,627 verts /
    24,134 tris. High/low index order is **not** identical (e.g.
    high `Cloth_Highpoly_005` is the cape, low `Cloth_Lowpoly_005` is the
    thigh-high boots); assets must be listed by node name, not index.
- Total cloth set is a **fused, multi-mesh outfit**: 13 pieces in both LODs.
  There are no authored alternative outfits, no modular rig, no garment
  variants, and no editable source files (`.blend`, textures source, etc.) in
  the repository.
- Body/clothes separation: `Body_Highpoly` is a complete head-to-toe skinned
  body surface and cloth meshes are separate skinned attachments sharing the
  same skeleton. The low-poly LOD is not a complete body underneath the boots.
- No LODs are generated at import (`meshes/generate_lods=false`); the two
  authored LODs are switched by visibility ranges only.
- No mesh optimization, texture compression, or mobile-specific texture
  settings are configured. Textures are large PNGs (largest three ~8.4 MB
  each; cloth 6.6 MB; hair 3.4 MB; skin 2.4 MB).

### Skeleton and skinning

- **Two Skeleton3D nodes**, each with **141 bones**: `Armature/Skeleton3D` and
  `Armature_001/Skeleton3D`. Two glTF skins, 141 joints each.
- Bone names include `Root`, `Torso`, `Pelvis`, `Waist`, `Ribcage`, `Neck`,
  `Head`, `Mch_Eye.L/R`, shoulders, upper/lower arms, hands and fingers, thighs
  (spelled `Tigh.L` / `Tigh.R` in the asset), shins, feet/toes, 26 hair/skirt
  twist bones, holsters, breast bones, IK/Mch helper bones.
- Rest pose is Z-up in skeleton-local space under the root bone, rotated into
  Godot Y-up. Character forward is **+Z**; left-side bones have +X rest
  offsets. Height is ~1.72 m. Units are metres, scale ~1.
- All character meshes bind to their LOD's skeleton; hair and cloth share the
  same skeleton per LOD. This makes shared-skeleton clothing fit and rigid bone
  attachments technically viable.
- High-poly and low-poly armatures are separate but both driven by the same
  imported animations (226–227 tracks per clip, covering both skeletons).

### Blend shapes

Actual imported names (note the asset's spelling `Mounth_...` and
`..._Rght`): `Blink`, `Blink_Left`, `Blink_Right`, `Eyeshimmer`,
`Eyeshimmer_Left`, `Eyeshimmer_Right`, `Bulging_Eyes`, `Bulging_Eyes_Left`,
`Bulging_Eyes_Rght`, `Anger_Eyes`, `Anger_Eyes_Left`, `Anger_Eyes_Right`,
`Happy_Eyes`, `Happy_Eyes_Left`, `Happy_Eyes_Right`, `Sad_Eyes`,
`Sad_Eyes_Left`, `Sad_Eyes_Right`, `Annoyance_Eyebrows`, `Anger_Eyebrows`,
`Wide_Eyebrows`, `Mounth_Smile`, `Mounth_Default`, `Mounth_Sad`,
`Mounth_Indignant`, `Mounth_Open`, `Mounth_Open_Smile`, `Mounth_Open_O`,
`Mounth_Irritation`, `Mounth_Teeth_Smile`, `Iris_Big`, `Iris_Small`, `Iris_Up`,
`Iris_Down`. No body/height/weight morphs exist. The README uses the
misspelled display names `Mouth_*` in places; `rosalie_blackwood.tscn`'s
`FaceAnimator` patterns actually use the imported `Mounth_*` names.

### Animations

Six imported clips live in the GLB; five are also saved as binary `.anim`
files and referenced through the scene's `AnimationPlayer`:

| Clip | Length | Loop | Authored use |
| --- | --- | --- | --- |
| `RESET` | 0.001 s | no | rest pose |
| `Idle` | 3.000 s | yes | idle |
| `Walk` | 1.333 s | yes | walk cycle |
| `Walk_Start` | 0.467 s | no | walk start |
| `Walk_Stop_Left` | 0.967 s | no | stop, left foot phase |
| `Walk_Stop_Right` | 0.767 s | no | stop, right foot phase |

**Missing clips:** run, sprint, jump start/apex/land, fall, dash, turn-in-place,
climb, stairs, crouch, combat. No compatible clip files with a clear license
were found in the repository. The foundation must not pretend these exist; run
will reuse the walk clip with a faster playback rate (clearly documented as a
derived fallback) and airborne motion has no authored clip.

### Materials and shaders

- 9 materials (`ShaderMaterial`, external `.tres`), 7 textures, 5 images:
  body/face skin, hair, cloth, iris color, iris highlights, eye shadow, dot,
  facial features; several are unused by the final 30 meshes.
- Custom `cell_shader.gdshader` (toon/cel light response, optional SDF face
  shadows, rim emission, specular) and `outline_shader.gdshader` (inverted-hull
  next pass). Both are spatial Forward Plus-compatible shaders using standard
  spatial built-ins; Mobile/Compatibility behavior is **unverified**.
- `cell_shader` ignores `albedo_color` when `use_texture=true`, so color
  customization requires an override material/shader variant rather than
  editing the shared original material.

### Existing modifiers, camera, input and secondary motion

- 43 `SkeletonModifier3D` nodes on the high-poly skeleton: 37 WiggleBone
  rotation modifiers, 2 WiggleBone position modifiers, `SpringBoneFringe`
  (2 fringe chains with plane/capsule colliders), `LookAtHead` (high-poly:
  primary 2π, secondary 0.698 rad), `LookAtLeftEye`, `LookAtRightEye`,
  `ModifierBoneTarget3D` (`PointView`), `EyeJitterModifier`.
- Low-poly skeleton has 61 modifiers: 59 WiggleBone modifiers, 2 fringe
  modifiers, and its own `LookAtHead`.
- `FaceAnimator` runs procedural expressions + blinking on the high-poly body
  only (the low-poly body has no blend shapes).
- Existing `player_controller.gd`: walking only (`SPEED = 1.0`), no jump, no
  run, no dash, no slope/collision limits beyond default `move_and_slide`, no
  finite-input validation, no camera pitch collision shape, camera mount is a
  child of the character body (rotates with it), mouse look only when the OS
  delivers captured mouse motion, gamepad look/zoom through input actions.
  `character_body.tscn` references the controller script by `uid` with a path
  under `assets/Rosalie_Blackwood/scripts/` that does not exist on disk (the
  UID resolves to `scripts/player_controller.gd`; it loaded cleanly in 4.7.2).
- Existing controller look-at scanning targets nodes in group `look_target`
  within angle/length limits and switches eye targets; it sets target node
  paths on the high-poly modifiers and low-poly head modifier.
- No touch controls, no state save/load, no appearance system, no debug
  overlay, no tests. `AudioStreamPlayer3D` `FootstepPlayer` exists; footstep
  method tracks are present in the walk clips.

## 3. Configura remote assessment (not cloned)

Repository: `https://github.com/Team-Figoose/Configura`. GitHub API reported
size **117,941 KiB** (115.2 MiB) and no detected root license. Remote metadata,
README, full recursive tree and selected raw files were inspected at pinned
commit **`0a7b08b74a5a7e684d3242cf3f1140cffed023cb`** (2026-08-10).

| Fact | Evidence |
| --- | --- |
| License | README says MIT; the actual text is at `addons/Configura/LICENSE.txt` (MIT, Copyright (c) 2026 Configura Team). No root `LICENSE` file. Example merge assets inside `!example` have separate/unclear provenance and must not be reused. |
| Size breakdown | `addons/Configura/!example` is ~71.47 MB of the ~71.8 MB addon tree (`.blend1`, demo meshes, themes, fonts, temp scenes). Non-example addon code/UI/resources are ~280 KB. README media is another ~14 MB. |
| Structure | Editor plugin dock/inspectors/generators under `editor/`; option resources under `data/`; runtime UI/creator under `runtime/`; top-level `configura_plugin.gd`, `character_state_applier.gd`. No project.godot in the repo. |
| How it works | An editor dock imports artist-made modular character scenes with naming conventions, builds a `CharacterConfig` of option resources (`BlendshapeOption`, `DeformOption`, `MeshSwapOption`, `ColorOption`, `TextureAtlasOption`, `AnimationOption`), generates a creator scene/UI, and produces serialized `CharacterState` resources. `CreatorManager` applies options to mesh nodes, `Skeleton3D`, `AnimationPlayer`/`AnimationTree`, and a custom `DeformModifier3D` (`SkeletonModifier3D`) for bone transforms. `CharacterStateApplier.apply` instantiates `active_meshes` (PackedScenes containing mesh prefabs) and applies option values. |
| Godot version | No pinned engine version in the repository and no project.godot. Code uses typed `Dictionary[String, Variant]` and `DeformModifier3D`, so it targets a modern Godot 4.x line; 4.7.2 compatibility is **unverified**. |
| Asset model | Expects separately authored mesh prefab scenes, a base `Skeleton3D`, pre-authored bone-deform data, blend-shape and mesh-swap choices. Rosalie has one fused GLB, two duplicate armatures, no mesh prefabs, no deform options, only facial morphs and one outfit. Its naming/serialization contract does not match. |
| Runtime/editor separation | The addon is `@tool` heavy; many options are Resources with editor UI methods (`create_editor_rows`). Runtime code still depends on generated `CharacterConfig`/`CharacterState` resources and picker-assembled mesh scenes; there is no small drop-in runtime API matching `Equip`, `SetBodyParameter`, validation, save/load, or Android export trimming. |

**Decision: do not vendor Configura.** Reusing it would require re-authoring
Rosalie as Configura mesh prefabs and adopting its editor workflow, while its
runtime code still would not provide validated equipment, body parameters,
skeletons contracts, or the required API. A narrow native implementation is
smaller, auditable, Android-exportable without the editor tree, and keeps the
original assets untouched. Configura's useful ideas (option definitions,
serialized state, bone deformation via `SkeletonModifier3D`) are reimplemented
in a focused form; Configura's MIT license/attribution is recorded here even
though no Configura code or assets are copied.

## 4. Existing behaviour matrix

| Capability | Original state | Evidence |
| --- | --- | --- |
| Walk | Implemented | `player_controller.gd`, `Walk`/start/stop clips; `SPEED=1.0` |
| Run / sprint | Missing | README, no clips, controller has no run input |
| Jump / gravity | Missing (gravity applied, jump absent) | controller only adds `get_gravity()`; no jump code/clip |
| Stop/deceleration | Partial | stop clips chosen by phase, velocity ramps down with walk-end duration |
| Camera orbit | Partial | mouse/gamepad yaw/pitch, pitch clamped ±60°, mount rotates with body |
| Camera collision | Partial | `SpringArm3D` with default shape off; no explicit margin/collision shape/exclusion |
| Camera zoom | Implemented (mouse wheel + gamepad toggle mode) | smoothed spring length clamp 0.5–6.0 |
| Touch controls | Missing | no touch code |
| Look-at/eyes | Implemented | `LookAtModifier3D`s + group scan |
| Blink/expressions | Implemented | `FaceAnimator` + 34 shapes |
| Hair/secondary physics | Implemented | WiggleBone nodes, `SpringBoneFringe`, `EyeJitterModifier` |
| LOD | Implemented via visibility range; runtime tiers override ranges | authored handoff 5.0/4.5 m; Phase 2 runtime handoffs equal, non-overlapping, zero margins: MEDIUM 4.5/4.5 m, LOW 2.2/2.2 m, HIGH 7.0/7.0 m |
| Joint guardrails / IK | Missing | no limits, no procedural IK beyond built-in look-at |
| Appearance/equipment | Missing | meshes/materials fixed in imported scene |
| Save/load | Missing | none |
| Tests | Missing | none in repo |

## 5. Known asset limitations to carry into the plan

1. No run/jump/dash/climb clips exist; run is a speed-scaled Walk fallback and
   airborne pose reuses Idle. These are documented fallbacks, not authored
   clips.
2. Outfit is fused into 13 pieces; only accessories can be genuinely swapped at
   runtime without new art. Body/face/hair/outfit slots are declared with
   compatibility rules but authored alternatives are absent.
3. No body morphs exist. Height, width, limb length, head size and facial
   morphs are supported through bounded shared-skeleton bone scaling and the
   existing 34 facial shapes only. Scaling is validated on the shared rig, not a
   medical/realistic anatomy system.
4. Low-poly LOD has no blend shapes and its body excludes hidden legs; facial
   expression customization is high-poly only.
5. Both armatures must receive the same procedural pose/IK/guardrail/body-scale
   data or LOD transitions will disagree.
6. Mobile shader compatibility, compressed textures, and real device
   performance are unverified until a device/toolchain is available.


## 6. Implemented foundation and verification evidence (2026-12-25)

This section records what was actually built and measured after the audit. The
audit above remains the original baseline inventory; authored assets and legacy
scenes/scripts were not replaced. `scripts/FaceAnimator.gd` received an
additive manual morph layer, while the new runtime lives under
`scripts/character/`, `data/appearance/`, `scenes/player_character.tscn`,
`scenes/character_playground.tscn` and `tests/`.

### 6.1 Godot 4.7.2 implementation findings

| Finding | Handling in this implementation |
| --- | --- |
| Godot 4.7 invokes `SkeletonModifier3D._process_modification_with_delta(delta)`, not `_process_modification()`. | `PoseGuardModifier` implements the delta form. `_process_modification()` remains only as a direct-call compatibility wrapper for tests/tools. |
| Skeleton poses read outside the skeleton update can roll back to the base animation pose rather than show the guard result. | Tests sample after each guard's `modification_processed` signal (`_guard_frames`); the debug overlay and public `GetJointState` use guard-recorded evaluated values where needed. This is engine/update-order behaviour, not a visual claim. |
| A two-bone solve must respect the authored elbow/knee hinge axis, otherwise final guardrail clamping pulls the end effector off target. | `PoseGuardModifier` aligns the upper bone so the lower hinge axis lies in the bend plane, then rotates the lower bone about its authored hinge axis. Reach tests measured arm end error near zero and restore cleanly. |
| `Foot.L`/`Foot.R` are **not** descendants of `Shin.L`/`Shin.R`; the foot branch is `Root -> Ankle_Pivot.L/R -> Heel_Pivot -> Toe_Pivot -> Ball_Pivot -> Mch_IK_Leg`. | Foot IK solves thigh/shin against a virtual shin tip using the authored rest offset, then translates the root-level `Ankle_Pivot.L/R` control branch so the actual Foot bone reaches the solved/clamped target. Probe measurements showed zero foot-target residual before integration; the suite verifies both targets and release. |
| Body parameters cannot use mesh blendshapes or re-authored bodies. | Bounded shared-skeleton scales are applied by both PoseGuard modifiers: height/width on `Root`, limb length on upper-arm/thigh roots, head size on `Head`; `ModelPivot` receives the leg-length offset and the physical capsule is resized/centred by the controller. |
| Only 34 facial blend shapes exist, all on `Body_Highpoly`; low-poly has none and `Basis` is a reserved shape. | `AppearanceManager` exposes only actual high-poly shapes via `morph:<name>`, rejects `Basis`/unknown shapes, and stores manual weights on a `FaceAnimator` layer max-blended with existing blink/expression automation. |

### 6.2 Implemented runtime APIs and assets

- Native classes: `CharacterController`, `OrbitCameraRig`, `CharacterRig`,
  `PoseGuardModifier`, `AppearanceManager`, `PerformanceManager`,
  `LocomotionAnimator`, `CharacterInputDriver`, `CharacterTouchControls`,
  character playground/world/UI/debug overlay, and typed data/result resources
  (`CharacterCommandResult`, `CharacterMovementConfig`, `JointProfile`,
  `SkeletonContract`, `AppearanceAsset`). Four statuses are exposed:
  `ACCEPTED`, `CLAMPED`, `BLOCKED`, `UNSUPPORTED`, with stable reason codes.
- Movement uses camera-relative `Move`, `Stop`, `Face`, `Jump`, `Dash`, bounded
  straight-line `MoveTo` (not navmesh pathfinding) and optional `Follow`, with
  capability flags, cooldowns, finite-input validation, wall/slope collision,
  continuous restricted-zone guarding and dash look-ahead. `Climb` reports
  `UNSUPPORTED`/`climb_not_implemented` even if its data flag is set.
- Animation fallbacks are explicit: no run/jump/dash/landing clips exist, so run
  uses `Walk`/`Walk_Start` at a faster bounded playback rate and airborne uses
  `Idle`. No clips or assets were invented.
- The camera is an independent `OrbitCameraRig` with full 360-degree yaw,
  configurable pitch limits, smooth clamped zoom, `SpringArm3D` collision with
  character exclusion and no character rotation while idle.
- Touch uses a `Control` overlay on CanvasLayer 5 with isolated indices for
  joystick, camera drag/pinch and Jump/Dash/Run buttons. Playground UI is
  CanvasLayer 10 with a blocker callback; visible UI regions reject new touches
  while already-tracked gestures continue.
- Appearance has seven slots (`body`, `face`, `hair`, `upper_clothing`,
  `lower_clothing`, `footwear`, `accessory`). Authored body/face/hair/outfits
  are validated, required and non-replaceable. The accessory slot genuinely
  swaps between `none`, `test_ribbon_crimson` and `test_ribbon_azure`: each is
  five original primitive meshes generated on both LOD skeletons via a
  `BoneAttachment3D` on `Head` (10 mesh instances total per equipped ribbon),
  with stated MIT/provenance metadata. No external art is vendored.
- Tints (`hair`, `eyes`, `skin`) clone matching source materials to
  `scripts/character/shaders/character_tint_cell.gdshader`; white removes
  overrides. Root/override assets remain original.
- Body parameter limits: height/limb_length/body_width `[0.85, 1.15]`,
  head_size `[0.80, 1.25]`; default values are 1.0. Morph weights clamp to
  `[0, 1]`. JSON state includes schema version 1, id, parameters, morphs,
  colors and equipment; missing/v0 schema migrates with `CLAMPED`, invalid
  schema/state is rejected transactionally and leaves current state untouched.
  Built-in data-only presets are `data/appearance/preset_default.json` and
  `preset_test_styled.json`; default save path is
  `user://rosalie_appearance.json`.
- Performance tiers are runtime-only:
  - LOW: 0.75x 3D scale, LOD high end/low begin 2.2/2.2 m (zero overlap, zero
    margins), sun shadows off, camera far 80 m, secondary motion and foot IK
    off.
  - MEDIUM: 1.0x, LOD high end/low begin 4.5/4.5 m (zero overlap, zero
    margins), 25 m sun shadows, far 150 m, secondary motion on, foot IK off.
  - HIGH: 1.0x, LOD high end/low begin 7.0/7.0 m (zero overlap, zero margins),
    45 m sun shadows, far 200 m, secondary motion and foot IK on.
  Tier changes also re-apply LOD ranges and visibility to generated
  accessories; `get_lod_scheme()` exposes `high_end`, `low_begin` and `overlap`
  for regression checks. Secondary toggling covers SpringBone, EyeJitter and WiggleBone
  modifiers on both skeletons.

### 6.3 Playground and tooling (actual)

- `scenes/character_playground.tscn` composes a procedural 34-child arena:
  floor and perimeter walls (±9 m), an obstacle wall panel at
  `(2.75, 0.9, 4.0)` size `3.5 x 1.8 x 0.36`, an 8.3-degree ramp at
  `x=-4.5` rising to a platform top near y=0.643, a restricted `Area3D` at
  `(4.2, 0.8, -2.0)` on physics layer 2 with size `2 x 1.6 x 2`, the look
  target orb at `(1.4, 1.45, 2.4)`, corner/floor decor, six labelled stations
  (`Station_Movement`, `Station_Slopes`, `Station_Obstacles`,
  `Station_Camera`, `Station_Posing`, `Station_Appearance` with pads, rings
  and signed labels), improved fill/ambient lighting and background contrast,
  plus a hidden-by-default clean `InspectionStage`/`InspectionStageRing`.
  There are no built-in 30/55-degree ramps or stairs; the movement suite adds
  and removes a temporary 55-degree test slope on free floor space to verify
  the slope limit.
- Phase 2 mobile-first UI: six categories — Movement, Camera, Body & Pose,
  Customize, Graphics, Diagnostics — with grouped expandable sections,
  friendly labels (`Automatic Foot Placement`, `Hair & Body Physics`,
  `Raise Left Foot`, `Reset Feet`, `Reset Character`, `Reset Look`,
  `Reset View`, etc.), visible values and reset buttons, unavailable fixed
  outfit slots shown disabled with explanation, and raw technical output/
  rejected histories/notes confined to Diagnostics. The right-hand drawer
  fully collapses via `Close` (leaving the top bar and an `Open Controls`
  button); `Inspect` enters the clean stage and shows `InspectionBar` with
  zoom/exit controls; every button/check/slider/selector has a >=48 px touch
  target. Shared safe-area layout uses `MobileLayout` and pure testable
  `CharacterTouchControls.compute_layout` / `CharacterPlaygroundUI.compute_layout`.
- Debug overlay is a toggleable Control on CanvasLayer 8 (not a separate
  editor-only build); it projects skeleton points/lines, capsule wireframe,
  active IK/HUD data and is toggled from Diagnostics. Gameplay code never
  depends on it. Sliders/panels/dropdowns consume GUI touches; the HUD blocker
  regions include top bar, open panel, inspection bar and show-UI button.
- Temporary diagnostic probe scripts created during investigation were removed.
  Remaining audit tools are `tools/inspect_character.gd`,
  `tools/inspect_motion.gd` and `tools/api_probe.gd`.

### 6.4 Automated verification results on this host

Run with Godot `4.7.2.stable.official.ed1daf0bf` using the glibc loader wrapper
(`/home/tools/godot/godot.sh`) under `--headless`:

| Command | Result |
| --- | --- |
| `godot --headless --path . --script res://tests/test_character_foundation.gd` | Phase 2: Exit 0; **PASS: 1405 checks, 0 failures**. Extends the Phase 1 suite (then 1,166 checks) with screen-relative joystick cardinal/diagonal movement at camera yaw 0/90/180/270°, orbit idle-stability, deadzone/release hysteresis/response curve, touch ownership + simultaneous gestures + tab/hide/focus-loss cancellation, UI touch blocking, cloth double-sided override/26 surfaces/next-pass/parameter copying/authored-source preservation, zero-overlap LOD ranges, stations/lighting/inspection mode, collapsible sections/panel, friendly labels, 48 px targets, diagnostics isolation, and responsive layout across 7 resolutions/aspects × 2 safe-area insets. Nine completion sentinels remain. |
| `godot --headless --path . --script res://tests/smoke_player.gd` | Exit 0; player scene loads all components, 2 guards/2 skeletons, Idle playing, default appearance, MEDIUM tier stats. |
| `godot --headless --path . --script res://tests/smoke_playground.gd` | Exit 0; playground loads player/UI/overlay, 34 world children, panel layout, default state; overlay starts disabled. |
| `godot --headless --path . --quit-after 120 res://scenes/demo.tscn` | Exit 0; legacy demo scene runs without script errors. |
| `godot --headless --editor --path . --quit` | Exit 0; import/editor startup clean (only host fontconfig warnings). |

The test suite verifies save-file backup/restore for the default user path and
removes its temporary saves. Measured headless telemetry is host-only: on this
dummy-renderer host FPS is minimal (~2 reported), draw calls/primitives are 0
and video adapter is empty, so those values must **not** be presented as GPU or
Android performance evidence.

### 6.5 Remaining limitations / unverified items

- **Physical Android/GPU/device verification has only first-playtest
  evidence.** One physical Android playtest of the Phase 1 APK established
  that the app launches and renders the playground, and exposed movement/camera
  mapping, cloth-backface, touch-state and mobile-UI defects. GitHub-hosted CI
  exports and statically verifies the ARM64 debug APK; this host and the CI
  runner have no physical Android device or rendered GPU window. Therefore
  Phase 2 visual cloth output under Mobile/Vulkan, touch feel/deadzone tuning,
  live IK/ribbon visuals, multi-resolution device layout, launcher icon
  rendering, thermal behaviour and real FPS/draw-call/memory measurements
  remain unconfirmed until a second physical playtest; they are not claimed
  fixed from automated checks alone. The local host itself also still
  lacks Java/JDK, Gradle, adb, Android SDK, export templates and a GPU/display;
  its local Android export probe reaches only the expected missing-toolchain
  errors.
- The prebuilt Godot 4.7.2 template produces a non-fatal `aapt2` warning that
  `com.godot.game:mipmap/themed_icon` (`anydpi-v26`) is missing; launcher and
  themed-icon behavior require device confirmation.
- Visual appearance, shadows, ribbon placement, IK quality during live
  animation, and debug overlay readability require human review in a rendered
  window/device; headless checks prove API/state/geometry logic only.
- Appearance replacement for required fused slots is intentionally unsupported
  because no alternate authored art exists; body parameters are bounded
  skeleton scaling, not body morphs or new anatomy.
- Run/jump/dash/landing presentation remains the documented animation fallback
  described above.

### 6.6 Android packaging and GitHub Actions CI (verified in CI)

- **Entry point:** `project.godot` sets
  `run/main_scene="res://scenes/character_playground.tscn"`. The original
  `scenes/demo.tscn` remains untouched and is exercised by a 120-frame legacy
  smoke run. Touch controls live in `scenes/player_character.tscn` as a
  CanvasLayer overlay (`CharacterTouchControls`) separate from
  `CharacterInputDriver`; both use isolated input paths.
- **Android preset:** `export_presets.cfg` keeps the upstream Windows Desktop
  preset and adds `[preset.1]` named `Android` (the contiguous index matters:
  Godot's loader skips presets after a missing index; an earlier draft at
  `preset.2` was ignored). It uses the official prebuilt template export,
  `arm64-v8a` only, package `com.kntdec02.characterfoundation`, debug
  signing and excludes
  `tests/*,docs/*,tools/*,screenshots/*,.github/*` from the APK payload.
  Min/target SDK overrides are left empty because Godot rejects non-empty
  overrides with prebuilt-template export; the built APK manifest reports min
  SDK 24 (Godot 4.7.2 prebuilt template default) and target SDK 36, verified
  from the built APK with `aapt2`.
- **Render/texture settings:** ETC2/ASTC import is enabled for Android export
  validation; desktop default remains Forward Plus and only the Android
  platform override selects Mobile (Vulkan). This avoids the Forward Plus
  Android exporter warning while keeping desktop rendering unchanged. Actual
  Mobile shader compilation/visual output is unverified without a GPU/device.
- **Workflow:** `.github/workflows/ci.yml` triggers on pushes to `main`, pull
  requests and manual `workflow_dispatch`. On `ubuntu-24.04` it installs
  official Godot 4.7.2 Linux x86_64 and Android export templates (cached),
  Temurin JDK 17, Android SDK platform-tools/platform 36/build-tools 36.1.0,
  creates a debug keystore and Godot editor settings, and runs:
  headless editor import; `tests/test_character_foundation.gd`;
  `tests/smoke_player.gd`; `tests/smoke_playground.gd`; legacy
  `scenes/demo.tscn`; `tools/ci/verify_project.py`; and the Android export.
  `tools/ci/check_log.py` fails on non-zero status, missing completion markers
  (including the suite's 9/9 sentinel and smoke PASS markers), or engine/script
  error lines. `tools/ci/verify_apk.py` checks manifest metadata, APK signature,
  ARM64-only native libraries and the bundled PCK; `aapt2` badging and
  `apksigner --verbose --print-certs` logs are captured. Artifacts uploaded with
  `actions/upload-artifact@v4` are `test-reports` and
  `rosalie-character-foundation-android-debug` (APK + SHA-256).
- **Local validation before CI:** after adding the workflow/preset, a clean
  import simulation and project self-check pass; full suite remains
  **1,166 checks, 0 failures** with **9/9 completion sentinels**, both smoke
  tests print their PASS markers and exit 0, and legacy demo loads and exits 0
  after 120 frames. The workflow's static config verifier passes 40/40 checks.
- **GitHub Actions result (first green run):** commit
  `cee9e57001529bb685eeda9da68dec1f7ee0f6db` on `main`, run
  [`51780797760`](https://github.com/kntdec02/character-foundation/actions/runs/51780797760)
  completed **success** on `ubuntu-24.04` with official Godot
  `4.7.2.stable.official.ed1daf0bf`. CI logs: headless import check PASS
  (exit 0); foundation suite **PASS: 1,166 checks, 0 failures** with **9/9
  completion sentinels** (exit 0); player smoke `SMOKE: PASS player`;
  playground smoke `SMOKE: PASS playground`; legacy `scenes/demo.tscn` ran 120
  frames (exit 0) and loaded `res://scenes/demo.tscn`; config verifier
  **40/40**; APK verifier **16/16**. The built APK is
  `com.kntdec02.characterfoundation` version `1.1.0-foundation`, min SDK 24,
  target SDK 36, signed with APK Signature Scheme v2+v3 using the generated CI
  debug certificate (DN `CN=Godot, OU=Godot Engine, O=Stichting Godot, C=NL`,
  certificate SHA-256
  `2830ba390d4836e0e4e8120aaeb3eef73a530b30ba0352773ffb062bafc208e6`),
  contains only `arm64-v8a` (including `libgodot_android.so`) and bundles
  `AndroidManifest.xml`, `resources.arsc` and the project PCK; test/docs/tools
  payload is excluded. `aapt2` reported a non-fatal prebuilt-template warning
  that `com.godot.game:mipmap/themed_icon` (`anydpi-v26`) is missing; launcher
  icon behavior needs device confirmation.
- **Artifacts from that run:** `rosalie-character-foundation-android-debug`
  ([artifact 17846399677](https://github.com/kntdec02/character-foundation/actions/runs/51780797760/artifacts/17846399677),
  zip 48,668,451 bytes, expires 2027-01-24): APK
  `rosalie-character-foundation-arm64-debug.apk`, **49,518,733 bytes**
  (47.22 MiB), SHA-256
  `04fef02e4fbac13a829cd0c15aab05587ba478df7c1b7dd508003c20862d2b92`;
  `test-reports` ([artifact 17846990926](https://github.com/kntdec02/character-foundation/actions/runs/51780797760/artifacts/17846990926),
  zip 12,460 bytes, expires 2027-01-08). GitHub artifact downloads require a
  signed-in account and expire; re-run the workflow (`workflow_dispatch`) or
  push to `main` to regenerate. Documentation/CI-summary follow-up commits
  re-run the same workflow; check the repository Actions page for the latest
  run.
- **CI bring-up fixes:** the runner's prebuilt cmdline-tools made
  `android-actions/setup-android@v3` fail while installing the removed `tools`
  package, so the workflow invokes `sdkmanager` directly (with a 24.0 download
  fallback); Godot rejected non-empty min/target SDK overrides with prebuilt
  export, so they are empty (actual manifest 24/36 verified); and legacy
  `aapt` exited non-zero on Godot's manifest `android:required` attribute, so
  APK badging uses `aapt2` and accepts its `minSdkVersion` spelling.
- **Physical Android playtest checklist (must be done by a human on device):**
  1. Install the debug APK on an ARM64 Android 10+ device (API 29+); allow
     unknown sources if side-loading.
  2. Launch and confirm the playground is the first scene; wait for import/
     loading; check logs for shader/Vulkan errors and no crash.
  3. Check default camera/character visuals, shadows, ribbon accessory
     placement, hair physics and debug overlay readability.
  4. Verify touch stick movement, drag-orbit, two-finger pinch zoom,
     Jump/Dash/Run buttons, and that taps on UI tabs/panels do not move the
     character or orbit the camera.
  5. Exercise each playground tab (movement limits/obstacles, camera reset/
     presets, pose/IK toggles, appearance presets/tints/accessory swap/save,
     performance tiers, debug overlay).
  6. Measure real FPS/draw calls/memory/thermal behaviour at each performance
     tier and both LOD distances; record device model, Android version and GPU.
  7. Verify rotation/resume and backgrounding; test with a second touch layout/
     resolution and confirm no touch controls overlap critical UI.


### 6.7 Phase 2 — Physical Android playtest corrections (2026-12-25)

The first physical device playtest of the Phase 1 APK established launch/
rendering of the playground and identified four defect groups. Phase 2 keeps
the Phase 1 architecture and authored assets intact and applies the following
corrections:

- **Movement/camera mapping:** `OrbitCameraRig.GetRight()` now returns
  `forward x up` (`(-cos yaw, 0, sin yaw)`), so `right * x + forward * (-y)`
  maps stick up/down to camera ground-projected forward/back and left/right to
  screen-relative sides; mouse/gamepad/touch horizontal look input is negated
  so rightward input turns the view right while `Orbit()` keeps additive yaw
  semantics. Idle rig facing is never written by camera orbit. Default pitch
  limits are `[-20°, 65°]`, near clip `0.08 m`, collision sphere radius `0.26 m`,
  margin `0.16 m`; below `0.8 m` actual spring distance the visual rig hides
  to avoid clipped interior views. Tests cover all four yaws, eight cardinal/
  diagonal inputs, actual movement drift, mouse/gamepad/touch signs, orbit
  idle stability and collision hide/restore.
- **Rendering root cause and fix:** authored open cloth shells use
  `Cloth_Material.tres` overriding the GLB's double-sided flag with
  `cell_shader.gdshader` (`cull_back`) plus an outline next pass
  (`cull_front`), exposing dark interior/backfaces from inside/rear views.
  `CharacterRig` now runtime-overrides only the 26 cloth surfaces across both
  LODs with a derived `scripts/character/shaders/character_double_sided_cell.gdshader`
  (`cull_disabled`), copying all shader parameters, textures, render priority
  and the outline `next_pass`; authored GLB, `.tres` materials and both
  original shaders are byte-for-byte untouched and regression-tested. The
  earlier LOD overlap (`4.5–5.0 m`) is removed with equal handoff distances
  and zero margins: MEDIUM `4.5/4.5 m`, LOW `2.2/2.2 m`, HIGH `7.0/7.0 m`,
  including generated accessories. This is automated/static proof of state
  and shader configuration, not visual confirmation on device.
- **Touch/interaction:** `CharacterTouchControls` tracks joystick, camera and
  button touch indices independently with 48 dp+ Run/Dash/Jump targets,
  safe-area layout and a full-screen camera drag area; the radial stick uses
  deadzone `0.16`, release hysteresis `0.10`, response exponent `1.25`,
  acceleration `16.0`/deceleration `22.0`, and immediate `Stop()` on release/
  cancel. Visible top bar, panel and inspection bar consume touches; tab
  changes, collapse/hide/inspection, focus loss/backgrounding, resize/
  orientation and disabling controls cancel all tracked touches atomically so
  no joystick/action remains stuck. Simultaneous stick + camera + button
  gestures and top-bar/inspection-bar isolation are covered by tests.
- **Mobile-first UI/UX:** the playground uses six grouped categories
  (Movement, Camera, Body & Pose, Customize, Graphics, Diagnostics) with
  collapsible sections, visible slider values and per-control reset buttons,
  friendly action labels, disabled fixed-slot explanation, `Reset Character`
  and other direct reversible resets without confirmation prompts, and raw
  status/diagnostics isolated to Diagnostics. The panel is fully closable via
  `Close`/`Open Controls`; safe-area-aware layout is computed from logical
  pixels and tested at 800×480, 1024×600, 1152×648, 1280×720, 1600×720,
  1680×720 and 2048×1536 with both full-screen and 36 px cutout insets,
  asserting no control/panel overlap and retained gameplay controls.
- **Playground:** six labelled stations, brighter fill/background contrast,
  and a clean `Inspect` mode that hides stations/features, displays a studio
  stage/ring, teleports to spawn, resets orbit camera to 2.8 m/8° pitch, and
  exposes independent zoom/exit controls; exiting restores the arena/panel.

Automated verification on this host after these changes: foundation suite
**PASS: 1,405 checks, 0 failures** with 9/9 sentinels, `smoke_player` PASS,
`smoke_playground` PASS (34 world children, panel layout), `verify_project.py`
PASS, and local import clean. GitHub Actions workflow now requires the exact
1,405-check count alongside the 9/9 section sentinels and clean-error log check.

**Verification boundary:** these are headless API/state/math/logic checks.
Mobile/Vulkan visual output, actual touch ergonomics and multi-resolution
device rendering require the Phase 2 physical Android retest checklist in
`README.md`; until that second device playtest passes, the device-level visual/
touch/layout defects are not claimed resolved.

**Phase 2 GitHub Actions run and APK (static/automated verification):**

- **Run:** [workflow run
  51797558320](https://github.com/kntdec02/character-foundation/actions/runs/51797558320)
  on `main` at commit
  `65e58e6b167c885c2cf2db135c6028a043c304b6` completed **success** on
  `ubuntu-24.04` with Godot `4.7.2.stable.official.ed1daf0bf`. Steps passed:
  project config **40/40**, headless import, foundation suite **PASS: 1405
  checks, 0 failures** with **9/9 sentinels**, player smoke `SMOKE: PASS
  player`, playground smoke `SMOKE: PASS playground` (34 world children),
  legacy `scenes/demo.tscn` 120-frame run, signed ARM64 debug APK export, and
  APK verification **16/16**.
- **Artifacts:** `rosalie-character-foundation-android-debug`
  ([artifact 17852934677](https://github.com/kntdec02/character-foundation/actions/runs/51797558320/artifacts/17852934677),
  zip 48,697,321 bytes, expires 2027-01-24) contains
  `rosalie-character-foundation-arm64-debug.apk`, **49,547,701 bytes
  (47.25 MiB)**, SHA-256
  `d7b1a2855d3a7e2263d2f2a744fa3257c98b837d6884a1a2b17e2d6c23c6a894`;
  `test-reports`
  ([artifact 17853521962](https://github.com/kntdec02/character-foundation/actions/runs/51797558320/artifacts/17853521962),
  zip 12,535 bytes, expires 2027-01-08). Artifact downloads require a
  signed-in GitHub account. The APK is package
  `com.kntdec02.characterfoundation`, version `1.1.0-foundation`, min SDK 24,
  target SDK 36, only `arm64-v8a` ABI, and verified with APK Signature Scheme
  v2+v3 by the CI-generated debug certificate `CN=Godot, OU=Godot Engine,
  O=Stichting Godot, C=NL`, certificate SHA-256
  `562a2786ac9b70d530ac2bfe5dd2781f33f78b92dab4fa1479171a0d39af946c`.
- **Signing persistence:** the workflow now accepts optional encrypted
  repository secrets `ANDROID_DEBUG_KEYSTORE_BASE64`,
  `ANDROID_DEBUG_KEYSTORE_PASSWORD` and optional
  `ANDROID_DEBUG_KEY_ALIAS`, validates the keystore with `keytool`, and writes
  editor settings without printing secret values. In run 51797558320 CI
  logged `Persistent signing secrets are not configured; using an ephemeral CI
  debug keystore.`, so the certificate digest differs from the Phase 1 run
  (`2830ba39…`) and will differ on later runs; the session's OAuth grant was
  limited to `repo`/`workflow` and could not administer Actions secrets.
  Persistent signing therefore remains an optional admin setup, not a completed
  configuration; no keystore/password was committed or exposed.
- **Still requires physical device:** these CI results prove automated logic,
  configuration, build and static APK verification only. A second physical
  Android playtest is required for the visual/touch/layout/performance items
  in the README Phase 2 checklist.

### 6.8 Integrated Mode 5, mobile scrolling and Model visibility (2026-12-26)

Development continues on `feature/character-foundation`, based on `7cc50dc`.
The original baseline and diagnostic worktrees remain separate. Physical
diagnostic Mode 5 (no opaque ALPHA writes plus original outlines) passed the
user's test; reference commit `4c0bf38889ee38ae75b910331574db569efbd75e` is read-only.

The foundation now delegates runtime material variants to
`CharacterMaterialManager`: 41 surfaces, 37 opaque with no ALPHA output, four
transparent eye surfaces, 26 double-sided cloth surfaces, two toon dots and
31 preserved outline passes. Authored geometry/materials/shaders are unchanged.

`CharacterVisibilityManager` defines 21 leaves and nine groups, including all
13 high/low clothing pairs. Hiding shared body components uses reversible
discard overrides; the body has seven high-detail and six low-detail surfaces.
An initial assumed low-detail surface 6 was removed after runtime inspection
proved it did not exist. All visibility targets are now range-checked in tests.
New ribbons apply appearance visibility before the equipment-ID commit, avoiding
the previous transient mismatch. Performance and appearance visibility gates
both apply. Visibility is separate from equipment and never creates body geometry.

The Model tab exposes tri-state groups and individual controls. Customize's
long OptionButton labels previously expanded the drawer to 694px; concise
labels and disabled longest-item sizing restore the intended width. Content
minimum widths fit 360px drawers. Reset/Show All labels fit their buttons.
Panel touch arbitration supports thresholded content scrolling, inertia and
native slider ownership. Horizontal swipes cancel taps; focus, resize and
Android cancellation clear panel ownership.

Schema 1 retains compatibility through optional visibility booleans. Explicit
Save JSON persists the look and boot-time loading restores it. Tests run write,
read and malformed-save startup in separate processes with isolated user data.

Local foundation evidence: **1,633 checks / zero failures**, **12/12 sections**.
Existing walking/running/jumping/dash, state transitions, camera direction/orbit/
zoom/collision, look-at, pose guards, IK, body limits, morphs and performance
contracts still pass. No replacement controller, skeleton or animation system
was introduced. There are still no authored run/jump/dash/landing clips.

Hosted CI run
[51873511048](https://github.com/kntdec02/character-foundation/actions/runs/51873511048)
passed for build commit `5177a1d3243e3f0ffa198b9e5987a15dfb768c5f`: project checks
40/40, clean editor import, 1,633-check suite with 12/12 sentinels, isolated
startup write/read/invalid processes, all smoke tests, signed ARM64 debug export
and `aapt2`/`apksigner`/payload verification. The APK package is
`com.kntdec02.characterfoundation`, version `1.2.0-mode5` (code 2), SHA-256
`1407f4fd0d4b06f7516f97e2a7027ac5096027e17d365fd628ca54dc8890ec0b`.
The CI debug certificate is ephemeral because persistent signing secrets are
not configured, so an in-place update over an earlier differently signed build
is not guaranteed.

See [integrated delivery](mode5-mobile-delivery.md) for the build record,
architecture decisions, performance limits and physical-device checklist.
The diagnostic result does not substitute for visual/touch/performance testing
of the integrated APK.

## 7. Phase 1 universal foundation audit and root-cause findings (2026-12-26)

This audit was performed on `feature/character-foundation` after confirming
commit `bfcb5b3` was clean and synced with origin. No Phase 1 archive, legacy
scene or diagnostic worktree was used as the working base.

### 7.1 Reproduced landing problem

`tools/inspect_landing.gd` drives the real playground player through jumps
while logging physics state, floor contact, horizontal/vertical velocity, the
active clip and its position/playback scale, guard clamps, pelvis height and both
foot heights every physics tick. The pre-change run is evidence, not an
animation-only observation:

- A walk jump with held intent lands at about `1.40 m/s`; a run jump lands at
  about `3.20 m/s`. In both cases the controller emits `landed`, but the only
  consequence is a fallback notice. Locomotion unconditionally enters
  `Walk_Start` at scale `1.0` for its authored `0.467 s` length, even though the
  character is already moving at full run speed (`docs`-referenced tool log and
  code path `update_locomotion()` → `_enter_start()`).
- While `Walk_Start` plays at scale `1.0`, physics continues moving the capsule
  at `3.20 m/s`. This deliberately slow restart cycle creates the visible lurch
  and foot sliding reported as a "stumble"; it is a state/animation mismatch,
  not a bad authored clip. At the end of `Walk_Start`, `Walk` switches abruptly
  to speed-scaled playback.
- The old path has no landing classification: soft, normal, running, hard and
  slope landings all take the same branch. Impact speed is ignored except for a
  signal and a fallback event. There is no balance resource, recovery window,
  control scaling or distinction between a normal jump and a genuine loss of
  stability.
- `_on_animation_finished` always enters `Walk` when `Walk_Start` ends, even if
  intent was cleared or the character is blocked against a wall. This can leave
  a stationary controller displaying a moving locomotion cycle.
- Ground contact is reduced to `is_on_floor()` inside the controller. There is
  no explicit contact record for pre-move velocity, slope angle, landing
  normal/impact, air time or step events. There is no step-up logic; capsules
  stop at risers that should be climbable with a configurable step height.

### 7.2 Universality and anatomical gaps

- `CharacterController`, `CharacterRig`, `PoseGuardModifier` and
  `LocomotionAnimator` contain Rosalie-specific skeleton paths
  (`Armature/Skeleton3D`, `Armature_001/Skeleton3D`), bone names
  (`Tigh.L`, `Upper_Arm.L`, `Foot.L`, `Mch_Eye.L`), clip names and profile
  construction. `PoseGuardModifier` also hardcodes the bones used for body
  scaling and foot-control translation. Nothing consumes a character definition
  or skeleton mapping resource.
- No second humanoid rig exists to prove that proportions, hierarchy, naming and
  clip names can differ without code changes. The 20 joint profiles are built in
  script and keyed by Rosalie bone names, so another character cannot supply
  its own limits as data.
- Swing-twist profiles all use `Vector3.UP` as the twist axis. This is only
  correct where the authored bone's local longitudinal axis happens to be Y;
  there is no automatic rest-axis resolution. `SetJointPose` clamps using the
  same fixed axis and does not share a resolved axis with the guard modifier.
- Guardrails cover the existing profiles and clamp count, but there is no
  skeleton-mapping validation, no data-defined joint set for another rig and no
  continuity limit enabled by default. Existing tests pass the scripted 20
  profiles; they do not prove portability.

### 7.3 Mobile/input and performance findings

- Mode 5's panel gesture arbitration in `_input`, thresholded drag scrolling,
  inertia, native slider/popup ownership and gameplay/UI pointer separation
  already have direct regression coverage (intentional taps, horizontal swipe
  cancellation, focus/resize cancellation, hidden UI and panel touch blocking).
  Phase 1 must preserve these behaviors and add coverage around the new
  movement/landing diagnostics rather than replacing the gesture stack.
- Desktop input distinguishes walk and run (`Shift`) but has no sprint gait.
  Touch has walk/run plus jump/dash; there is no sprint API path beyond a raw
  run speed. Movement parameters are centralized in `CharacterMovementConfig`,
  but it lacks step height, coyote/buffer tuning, landing thresholds, balance
  recovery and quality-independent physical tuning.
- Headless timing cannot prove Android frame pacing. The existing performance
  manager and LOD/foot-IK toggles remain; new work must avoid per-frame
  allocation in hot paths, keep contact/balance math scalar, probe steps only
  while blocked on the ground, and measure script/physics timings on this host
  without claiming device FPS.

### 7.4 Phase 1 implementation targets

The following changes are justified directly by the findings above:

1. Introduce a resource-based `CharacterDefinition` (identity, collision/proportion
   dimensions, movement config, skeleton paths, semantic bone-role mapping,
   animation-clip mapping, joint profiles, foot/camera offsets) with Rosalie as
   the first definition and a second, differently proportioned/named procedural
   mannequin definition for validation. Keep Rosalie's authored visuals,
   appearance, materials and Mode 5 behavior intact.
2. Replace the landing branch with explicit ground-contact and landing/balance
   assessment driven by actual velocity and floor normal. Resume `Walk` at
   momentum-appropriate speed for moving landings, use `Walk_Start` only for
   near-stationary starts, use stop/idle only where physical momentum warrants
   it, and expose soft/normal/running/hard/unstable outcomes. Trigger recovery
   only for measured hard/steep/lateral conditions, never a normal jump.
3. Add configurable step-up, sprint gait, coyote time and slope/support data;
   keep public `Move` cap behavior compatible while adding gait-aware movement.
4. Add automatic longitudinal twist axes, mapped bone roles and reusable
   `Skeleton3D` modifier setup so Rosalie and the second mannequin share the
   same controller, rig, guardrails and tests.
5. Keep mobile gesture handling and visibility/customization regressions intact,
   add optional diagnostics to the existing overlay/Diagnostics tab, and record
   measured host results plus honest device limits.

## 8. Phase 1 universal foundation delivery (2026-12-26)

Phase 1 implementation completed on `feature/character-foundation` after the
root-cause audit above. The full delivery record is
[phase1-universal-foundation.md](phase1-universal-foundation.md).

- **Root-cause landing fix:** explicit ground-contact and landing assessment now
  distinguishes soft/normal/running/hard/unstable landings from measured impact
  and floor normal. Moving landings resume momentum-appropriate locomotion
  directly; normal jumps stay stable; hard/unstable conditions alone trigger
  bounded balance recovery/control scaling. The controlled diagnostic finishes
  `idle_jump` 6.17 m/s normal, `walk_jump_hold`/`run_jump_hold` 6.17 m/s moving
  resume, air-release to Idle, and a 3.6 m moving drop at 12.00 m/s classified
  `hard` with scale 0.65, compression 0.08 and 0.28 s recovery to stable, with
  zero joint violations in all five runs.
- **Universality:** `CharacterDefinition` data drives Rosalie and a generated
  25-bone Scout mannequin (different proportions, names, skeleton mapping,
  primitive attachments and authored code clips). `JointProfile` resolves
  longitudinal axes from actual rest skeletons, fixes pure-twist swing
  decomposition, records violations and repairs non-finite rotations.
  `CharacterSwitcher` moves position/facing between complete isolated character
  stacks. Rosalie's authored Head look and Walk reaches were measured against
  the corrected guardrail and their data limits/margins adjusted so preserved
  Mode 5 poses do not clip per frame; Scout start/air/handoff clips were made
  pose-continuous and its authored clips stay inside its limits.
- **Mobile/input/diagnostics:** gait-aware desktop/touch intent is preserved;
  existing panel scroll/tap arbitration, interruption cancellation and
  gameplay/UI separation regressions remain green. Opt-in HUD/snapshot
  diagnostics cover movement state, contact, velocity, normal, balance,
  collision shape, skeleton orientation, joint violations, foot probes and
  timing.
- **Verification boundary:** local foundation suite **PASS 1,841 checks, 0
  failures, 13/13 sentinels** (three consecutive clean runs); both smoke tests
  and isolated startup `write`/`read`/`invalid` phases pass. Host headless
  physics-tick averages were 234.5–324.9 µs with maxima 375–1745 µs across the
  five landing scenarios; these are not Android frame-pacing measurements. No
  physical Android device/GPU is available, so Mobile/Vulkan visuals, touch
  feel, layout, sustained FPS and thermal behavior remain unverified on
  hardware. **Hosted result:** GitHub Actions run
  [`51915389559`](https://github.com/kntdec02/character-foundation/actions/runs/51915389559)
  passed on build commit `35660b2d51dafece1362a6cf509c9c9309039857` (project
  checks 40/40, APK checks 16/16). Verified ARM64 debug APK artifact
  [`17899491738`](https://github.com/kntdec02/character-foundation/actions/runs/51915389559/artifacts/17899491738):
  `rosalie-character-foundation-arm64-debug.apk`, 49,664,837 bytes, SHA-256
  `ad6dbccde0b71bdc309e8d458c1998097e2babb30d1b97a500c9f94d0f95aae9`,
  package `com.kntdec02.characterfoundation`, version `1.3.0-phase1` (code 3),
  `arm64-v8a`, valid v2/v3 debug signatures. An earlier CI dispatch exposed a
  headless dummy-renderer teardown warning from retaining a PackedScene on a
  runtime definition; definitions now use `visual_scene_path` loaded on demand
  and the warning is absent. The artifact is not an on-device/GPU test.

## 9. Pre-Phase 2 jump, selector and mobile UX refinement (2026-12-27)

Phase 1's functional foundation left three visible mobile gaps before Phase 2:
Rosalie's jumps used an idle pose plus fallback locomotion, character switching
had no in-playground UI, and small landscape screens had limited room for the
drawer and character. This round addresses those without starting Phase 2 or
changing Mode 5/Rosalie assets.

- **Jump:** `CharacterJumpAnimator` supplies deterministic anticipation,
  takeoff, ascent, apex, descent, landing flexion/absorption and recovery for
  stationary/walk/run/sprint gaits and fall entry. `CharacterRig` maps semantic
  roles into the existing guardrail pipeline (including detached Rosalie foot
  controls); `PoseGuardModifier` pre-clamps procedural targets inside
  `JointProfile` while final guardrails stay authoritative. Authored clips
  remain intact with scaled overlay/fade continuity.
- **Selection:** built-in `CharacterSwitcher` plus `CharacterSelectorBar`
  exposes Rosalie and Scout with generated silhouette badges, names, active
  state and `48–56 dp` touch targets. Switching preserves world position/yaw,
  transfers active cameras/input/touch and rebuilds UI in place retaining tab,
  UI mode and Rosalie customization values; Scout explains unavailable
  appearance controls. Imported registrations appear automatically.
- **Mobile layout:** selector sits below the top bar in portrait and left of
  the drawer in landscape. Compact landscape (`height <= 400 px`) uses `52/54`
  px bars, a drawer capped near `44%` width, `Category` dropdown + `Close`,
  hidden tab grid/banner, safe-area containment and non-overlap with gameplay
  controls; selector swipes are isolated from switching/camera/movement.
- **Verification boundary:** local suite **PASS 1,978 checks, 0 failures,
  15/15 sentinels**; smoke, isolated startup persistence, project checks 40/40,
  headless import and legacy demo pass. Build commit
  `6b04ee75b5cdebbcddda34461aebfd7980718ec1`, Android
  `1.4.0-prephase2`/code 4. Hosted CI run
  [`52047661221`](https://github.com/kntdec02/character-foundation/actions/runs/52047661221)
  **passed** (project 40/40, APK checks 16/16). Verified artifact
  [`17951570115`](https://github.com/kntdec02/character-foundation/actions/runs/52047661221/artifacts/17951570115):
  APK 49,718,485 bytes, SHA-256
  `09e6854ca65de1982eb66eb449707dd9aca38b68cbcb5078bb188d5231ee0755`,
  `1.4.0-prephase2`/code 4, `arm64-v8a`, valid v2/v3 ephemeral debug
  signatures. No physical Android/GPU is attached; jump visual feel, touch
  ergonomics, compact layout, frame pacing and thermals remain unverified on
  hardware. Full record and checklist:
  [pre-phase2-mobile-refinement.md](pre-phase2-mobile-refinement.md).
