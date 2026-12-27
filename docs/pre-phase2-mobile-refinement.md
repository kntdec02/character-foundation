# Pre-Phase 2 Jump, Character Selector and Mobile UX Refinement

**Subsequent delivery:** [Phase 2 Action SDK](phase2-action-sdk.md), build
`4067ff0`, adds an eighth Actions tab and shared high-level actions for Rosalie
and Scout. Hosted run `52057558071` passed 2,289 checks / 16 sentinels and
exported the verified `1.5.0-phase2` / code 5 ARM64 APK. The evidence and counts
below remain the historical pre-Phase 2 record.

Date: 2026-12-27. Branch: `feature/character-foundation`.
Build commit: `6b04ee75b5cdebbcddda34461aebfd7980718ec1`.
Engine: Godot `4.7.2.stable.official.ed1daf0bf` (headless host).
Android version: `1.4.0-prephase2`, version code `4`.

This round addresses physical-Android concerns before Phase 2 work begins:
jump readability, discoverable character switching and compact mobile layout.
It stays inside the Phase 1 boundary: `CharacterDefinition` remains the single
data-authored source, Mode 5 rendering and Rosalie's authored appearance are
unchanged, and no Phase 2 action SDK, AI choreography, importable customization
packages, modular clothing runtime, downloadable packs or procedural worlds
were added.

## Procedural jump and landing coordination

Rosalie has no dedicated authored run/jump/landing clips, and Scout only has
authored validation clips. A deterministic `CharacterJumpAnimator` now converts
the controller's physical jump state into additive anatomical rotations for
both characters and future definitions.

- **Lifecycle:** `anticipation -> takeoff -> ascent -> apex -> descent ->
  landing -> recovery -> inactive`. Jump responsiveness is not delayed:
  `CharacterController.Jump()` starts anticipation on the launch tick, visual
  compression is brief, takeoff extends the legs and swings both arms, apex
  tucks the lead leg and balances the arms, descent closes the tuck and
  dorsiflexes the feet, and landing flexes knees/torso with coordinated elbow
  absorption before blending back to neutral.
- **Gait differentiation:** stationary, walk, run and sprint jumps normalize
  and store distinct gait profiles with progressive trailing-leg tuck, torso
  lean and lead-leg asymmetry for left/right lead feet. Near-zero horizontal
  speed normalizes to a stationary jump. Ledge/fall entry starts directly in
  descent preparation instead of replaying anticipation.
- **Timing and impact:** flight/apex estimates come from launch speed and jump
  height. Landing intensity and duration scale with impact speed/classification;
  soft landings stay lighter and shorter than hard landings. Authored landing
  clip length caps procedural recovery where one exists.
- **Authored clip continuity:** Rosalie keeps its `Idle` fallback while airborne
  and layers the procedural pose. Scout keeps its authored air clip and applies
  the procedural overlay at `0.65` amplitude; landing overlay fades over
  `0.12 s` so the authored landing absorption takes over without a pop.
- **Rig mapping and guardrails:** `CharacterRig` maps semantic jump roles to
  rest-local deltas, remaps hinge roles to profile hinge axes and carries
  Rosalie's detached `Foot.L`/`Foot.R` IK controls with the rotating legs.
  `PoseGuardModifier` applies procedural rotations after manual deltas and
  before the final anatomical pass, and pre-resolves procedural targets inside
  the same authoritative `JointProfile` to avoid avoidable clamp telemetry.
  Guardrails remain the final authority; forced idle/teleport clears the
  overlay and resets speed history so no stale jump pose survives.

## Visible character selector and live switching

`CharacterSwitcher` owns the character roster; the built-in playground owns a
switcher with Rosalie active and Scout registered as a hidden, disabled,
non-colliding stack. A reusable `CharacterSelectorBar` is populated from
switcher registrations:

- Each button shows a generated silhouette portrait badge, readable short name,
  tooltip and an unmistakable active state (`●` plus pressed/highlighted
  styling). Buttons are `56 dp` high normally and `48 dp` in compact layout;
  the bar keeps a `48 dp` minimum target and horizontal scrolling for larger
  rosters.
- Pressing a character calls the switcher without reloading the scene.
  Position and facing transfer to the incoming stack; the previous stack is
  hidden, disabled and removed from collision; inactive cameras are released
  and the active camera is reasserted. Touch, input driver and debug driver
  rebind to the active character.
- `CharacterPlaygroundUI` rebuilds in place for the active character while
  preserving the selected tab, UI visibility and collapsed/expanded state.
  Rosalie's modified customization controls refresh with their values intact;
  Scout shows a named summary plus a `CustomizeUnavailable` explanation instead
  of stale Rosalie controls. Switching back restores Rosalie's controls and
  modified values.
- Registration/unregistration updates the selector automatically, so imported
  characters appear as they are registered and disappear when unregistered.
- Inspection mode hides the selector for the clean studio stage; leaving
  inspection and closing/reopening the drawer keep it reachable otherwise.

## Compact and accessible mobile layout

- Portrait places the selector as a safe-area row directly below the top bar
  and moves the controls panel below it; both keep usable width and never
  overlap. Landscape places the selector to the left of the panel.
- Small landscape (`width > height` and `height <= 400 px`) becomes a compact
  mode: a `52 px` top bar, a `54 px` inspection bar, tighter padding, the
  selector beside (not over) the panel, and the panel capped near `44%` of
  screen width so the character stays visible between selector and drawer.
- Compact mode replaces the tab grid and result banner with a `Category`
  dropdown covering all seven tabs plus a `Close` button, both at least `48 dp`
  tall, preserving at least `60 px` of scrollable content. The panel remains
  collapsible and reopens from `Open Controls`. Wider landscape restores the
  tab grid, result banner and normal spacing.
- Layout rects respect notched safe areas, stay inside the viewport and avoid
  the joystick and Jump button. The selector/panel block gameplay touches over
  their visible areas so horizontal swipes across the selector do not switch
  characters, orbit the camera or move the player; ignored selector swipes do
  not rebuild the UI.
- Existing touch/scroll arbitration remains in force: tap-versus-drag threshold,
  inertial content scrolling, native slider/popup ownership, horizontal swipe
  cancellation, focus/resize/tab/close cancellation and gameplay pointer
  separation are all reached by the suite. Controls and sliders retain at least
  `48 px` targets with readable labels and values.

## Automated coverage

`tests/test_character_foundation.gd` now has two additional sections:

- **Jump lifecycle:** deterministic anticipation/takeoff/ascent/apex/descent
  channel checks, mapped rotation emission, weight progression, landing
  flexion/recovery decay, soft-versus-hard and authored-clip-duration scaling,
  gait ordering and left/right lead asymmetry, fall-only entry, live Rosalie
  stationary/running jumps (including detached foot controls and zero guardrail
  violations/clamps), and Scout authored-air overlay plus landing/recovery.
- **Selector and mobile UX:** built-in Rosalie/Scout registration and hidden
  Scout state, selector placement and touch blocking, portrait/landscape and
  `640x360` compact layout non-overlap and safe-area checks, `48 dp` targets,
  category dropdown/tab switching and panel close/reopen, inspection hiding,
  selector swipe isolation, Rosalie state preservation across round-trip
  switching, UI rebuild/state/customization refresh, Scout jump through the
  switched stack, and imported character registration/unregistration.

Local verification on this host:

- `PASS: 1978 checks, 0 failures.` with
  `SENTINELS: 15/15 test sections reached their completion sentinel.`
  (two consecutive clean runs after the final test isolation adjustment).
- `tests/smoke_player.gd` and `tests/smoke_playground.gd` exit 0 with
  `SMOKE: PASS`.
- Isolated fresh-process startup persistence `write`/`read`/`invalid` all exit
  0 with `STARTUP: PASS <phase>`.
- `tools/ci/verify_project.py` passes `40/40`; headless editor import exits 0
  (local host only emits harmless `libfontconfig` warnings); legacy
  `scenes/demo.tscn` runs 120 frames and exits 0.

## Hosted CI and APK

Hosted CI run
[`52047661221`](https://github.com/kntdec02/character-foundation/actions/runs/52047661221)
succeeded for build commit `6b04ee75b5cdebbcddda34461aebfd7980718ec1` on
`ubuntu-24.04` with Godot `4.7.2.stable.official.ed1daf0bf` (all job steps
green, 02:59:48–03:01:42 UTC). It verified project configuration **40/40**,
headless editor import, foundation suite **1,978 checks / 0 failures** with
**15/15 sentinels**, isolated startup `write`/`read`/`invalid`, player and
playground smoke tests (`SMOKE: PASS`), legacy `scenes/demo.tscn`, signed ARM64
export and APK checks **16/16**.

- **APK artifact:** `rosalie-character-foundation-android-debug`
  ([artifact 17951570115](https://github.com/kntdec02/character-foundation/actions/runs/52047661221/artifacts/17951570115)),
  zip **48,862,891 bytes**, GitHub digest
  `sha256:7192dcf5e9f6bfd24d60a0f41d66b42bff0e642a1b80b7bc5efa3d2f058a2cab`
  (locally downloaded zip matched this SHA-256), expires 2027-01-26.
- **APK inside artifact:** `rosalie-character-foundation-arm64-debug.apk`,
  **49,718,485 bytes**, SHA-256
  `09e6854ca65de1982eb66eb449707dd9aca38b68cbcb5078bb188d5231ee0755`
  (matching the artifact's `.sha256` file and verified locally after download).
- **Identity/verification:** package `com.kntdec02.characterfoundation`,
  version `1.4.0-prephase2` (code `4`), min SDK 24, target SDK 36, only
  `arm64-v8a` native ABI, v2/v3 signatures valid (v3.1 false), ephemeral CI
  debug signer `CN=Godot, OU=Godot Engine, O=Stichting Godot, C=NL` with
  certificate SHA-256
  `0344c5c93c1c61654ecbb46bede1c6a8e544a59e8c6ec542d2e95c703d6534d3`;
  test/docs/tools payload excluded.
- **Test reports:** `test-reports`
  ([artifact 17950039752](https://github.com/kntdec02/character-foundation/actions/runs/52047661221/artifacts/17950039752)),
  zip 14,039 bytes, GitHub digest
  `sha256:076f5a12a2b24f3a1b821451b72c18ad0332e1c0106e7eaf50d815df601fef42`,
  expires 2027-01-10.
- **Signing:** persistent signing secrets were not configured, so this run used
  an ephemeral debug keystore; a later CI run will have a different APK
  SHA-256/certificate. Artifact download links require a signed-in GitHub
  account and expire; re-running the workflow regenerates them.

## Honest limitations and verification boundary

- No physical Android device, GPU or display is attached to this host. Actual
  Mobile/Vulkan visual quality of the procedural jump and landing, touch
  ergonomics of the selector/layout, sustained frame rate and thermal behavior
  remain unverified on hardware.
- Rosalie still uses procedural presentation for run/jump/landing because no
  dedicated authored clips exist. Scout is a procedural validation mannequin,
  and live-art foot IK/hinge review still needs a GPU device.
- Selector portraits are deterministic generated silhouette badges, not live
  character renders. Imported characters must be registered with the switcher,
  provide their own definition/rig/clips and declare customization capability;
  appearance controls are not synthesized for them.
- CI uses an ephemeral debug signing certificate unless persistent signing
  secrets are configured. A changed certificate can prevent an in-place update;
  preserve user saves before uninstalling.

## Pre-Phase 2 device acceptance checklist

Install the CI APK on an ARM64 Android 10+ device and record device, Android
version, GPU, resolution and results:

1. **Jump feel:** stationary, walking, running and sprinting jumps show
   anticipation, leg extension at takeoff, arm coordination, airborne pose,
   landing flexion and recovery to the right locomotion state without stutter,
   standing pose, exaggerated crouch or delayed launch. Also drop from the ramp
   and jump while moving to check landing absorption.
2. **Selector usability:** Rosalie and Scout buttons are visible without
   opening the drawer, show names/previews/active highlight and respond to
   comfortable taps. Switching changes the visible character without restart,
   preserves position/facing and transfers camera/touch controls. Switching back
   restores Rosalie's modified customization values; Scout explains missing
   appearance controls.
3. **Portrait/landscape layout:** at narrow portrait and small landscape
   (including a notched device), confirm selector and panel do not cover the
   character or each other, joystick/Jump/Dash/Run remain reachable, compact
   category dropdown/Close work, `Open Controls` reopens the panel, and safe
   areas are respected. Rotate mid-action and confirm no stuck touches.
4. **Scrolling/gesture isolation:** swipe across panel labels, buttons,
   checkboxes and the selector; confirm scrolling/tap thresholds, slider drags
   and horizontal-swipe cancellation do not trigger accidental switches,
   movement or camera orbit. Confirm close/reopen and inspect mode restore the
   selector correctly.
5. **Visual/performance check:** inspect cloth/outline/Mode 5 visuals after
   switching and jumping, verify Scout's authored jump transitions, and sample
   FPS/draw calls/memory/thermal behavior at LOW/MEDIUM/HIGH.
