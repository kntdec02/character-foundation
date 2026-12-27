# Integrated Mode 5 mobile delivery

> Historical build record: this document covers the `1.2.0-mode5` delivery.
> Later Phase 1 and pre-Phase 2 refinement changed test counts, Android version
> and mobile layout; see [phase1-universal-foundation.md](phase1-universal-foundation.md)
> and [pre-phase2-mobile-refinement.md](pre-phase2-mobile-refinement.md).

Branch: `feature/character-foundation`. Built on foundation tip `7cc50dc`.
Application ID: `com.kntdec02.characterfoundation`.
Android version: `1.2.0-mode5`, version code `2` (incremented to identify this build).

## Build delivery record (2026-12-26)

- Branch: `feature/character-foundation` (based on `7cc50dc`; build commit
  `5177a1d3243e3f0ffa198b9e5987a15dfb768c5f`).
- CI: [run 51873511048](https://github.com/kntdec02/character-foundation/actions/runs/51873511048)
  — **success** (1m15s), `workflow_dispatch`.
- APK artifact: `rosalie-character-foundation-android-debug` on that run
  ([artifact 17882313262](https://github.com/kntdec02/character-foundation/actions/runs/51873511048/artifacts/17882313262),
  ZIP 48,739,038 bytes, digest `sha256:3238042974501677540233a4a6ba63ef2632a55428a7d0e0eda37f48b8351246`);
  the ZIP contains `rosalie-character-foundation-arm64-debug.apk` and its
  `.sha256` file.
- APK: `49,593,502` bytes, SHA-256
  `1407f4fd0d4b06f7516f97e2a7027ac5096027e17d365fd628ca54dc8890ec0b`.
- Verified by `aapt2`/`apksigner`/`tools/ci/verify_apk.py`: package
  `com.kntdec02.characterfoundation`, version code `2`, version name
  `1.2.0-mode5`, `arm64-v8a` only, valid v2/v3 signatures, debug signer
  `CN=Godot, OU=Godot Engine, O=Stichting Godot, C=NL`.
- CI passed static project checks 40/40, clean headless import, foundation
  **1,633 checks / 0 failures / 12/12 sentinels**, startup write/read/invalid
  phases, player/playground/legacy smoke tests, and APK payload verification.
- Test logs and APK verification reports: `test-reports` artifact (13,862 bytes,
  artifact 17882434201). Persistent debug-signing Actions secrets were not
  configured, so this run used an ephemeral debug certificate.

## Rendering decision

The user's physical diagnostic results were: STD pass, OUT pass, CELL fail,
D.AW pass, NOA pass, NOA+O pass, ORIG fail. Mode 5 (NOA+O) is the preferred fix.
The read-only diagnostic reference is `diagnose-render-depth` at
`4c0bf38889ee38ae75b910331574db569efbd75e`.

`CharacterMaterialManager` creates cached runtime overrides for 41 authored
shader surfaces: 37 opaque with zero `ALPHA` writers, four transparent eye
surfaces, 26 double-sided cloth surfaces, two toon-dot surfaces and 31 outline
`next_pass` references. Texture, lighting parameters and outline resources are
preserved. Hair, skin and iris tints update the cached variants in place.
Authored shader/material/mesh assets are untouched.

Only eye shadow and eye highlights/glare retain transparent variants. The
opaque variants preserve the confirmed shader's depth-testing/render modes
while removing unnecessary `ALPHA` outputs. Visual depth correctness under
Mobile/Vulkan remains a physical-device acceptance item for this integrated build.

## Visibility and persistence

`CharacterVisibilityManager` owns 21 leaves under nine groups. Labels and
high/low clothing pairs are based on the actual scene, rather than source
mesh names presented to users. The Model tab supplies mixed-state checkboxes,
Show All, Hide All and Restore Defaults.

- Hair and 13 clothing items use node visibility for both LODs.
- Body, face, nose, iris, eye shadow and highlights share body meshes. A cached
  discard material conceals only their surfaces, with no depth/shadow output
  and no outline pass. Showing a part restores its cached material.
- There are **13 body surfaces**, seven high-detail and six low-detail. The
  second high-detail skin surface has no corresponding low-detail surface.
- Nodes, skinning, skeletons, 34 high-detail facial morphs and animations remain
  intact. Hiding does not alter collision or anatomical limits.
- Ribbon visibility combines the appearance toggle with the performance
  accessory gate. Equipping or loading a hidden ribbon preserves its state.
- Visibility does not unequip anything. Authored slots still lack replacement
  assets; clothing concealment cannot generate skin beneath missing geometry.
- Schema version 1 gains an optional `visibility` dictionary of leaf booleans.
  Older saves default to all visible. Invalid values are rejected transactionally.
- **Save JSON** persists the current look to `user://rosalie_appearance.json`.
  A fresh app process automatically restores it; malformed saves leave defaults.
  Unsaved edits remain session-only. Restore Defaults changes only visibility;
  Reset Appearance also restores colors, body parameters, morphs and equipment.

## Mobile UI and input

The drawer has seven tabs plus Close in a compact grid. Long authored-slot
descriptions no longer force the Customize panel off-screen. Reset/action
labels fit, controls retain 48px minimum heights, and horizontal scrolling is
disabled. Technical render/rig counters remain under Diagnostics.

Scrollable content arbitrates taps and vertical swipes in `_input`. Buttons,
checkboxes and section headings activate only after a short movement below the
12px threshold. Vertical swipes scroll with damped inertia; horizontal swipes
cancel taps. Sliders, scrollbars and popup controls keep native ownership.
Focus loss, backgrounding, canceled touches, viewport resize, closing/hiding
the panel and tab changes cancel panel gestures. Consumed touch events suppress
their duplicate emulated mouse events.

The existing touch controller still owns joystick, orbit/pinch and actions by
finger index. Tests cover simultaneous joystick movement and panel scrolling,
plus the existing joystick/camera/pinch/action combinations. Nested scroll
containers are passed through to native handling; this UI currently has none.

## Automated evidence

- Foundation: **1,633 checks, zero failures, 12/12 completion sentinels**.
- Fresh-process persistence: write, read and malformed-save startup phases pass
  in an isolated user-data directory.
- Player, playground and legacy-demo smoke logs pass error/sentinel checks;
  static project configuration passes 40/40. Hosted CI's headless editor
  import passed cleanly; the local Android-hosted Linux editor import logs
  missing `libfontconfig` support, which is specific to this local host.
- Tests exercise rendering classification, source/outline preservation, cached
  tint updates, visibility groups/LOD pairs/surface concealment, accessory gates,
  validation, JSON save/load, reset and startup restoration.
- UI tests cover content swipes, tap threshold, inertia, bounds, cancellation,
  mixed checkboxes, slider isolation, label widths and horizontal overflow.
- Existing movement, run/jump/dash transitions, directional inputs, orbit/zoom/
  collision, look-at, anatomical pose guards, reach/foot IK, bounded body scaling,
  morphs and performance tiers remain regression-tested.

These checks validate behavior and scene state. They do not measure GPU output,
touch latency or thermal performance. Cached overrides and the shared discard
material avoid per-toggle material creation; hidden surfaces still incur mesh
processing, so concealment is not a draw-call optimization.

## Physical Android acceptance

Install the integrated APK and record device, Android version, GPU and quality tier.

1. Inspect front, rear, both sides, elevated and lowered views. Check opaque
   depth ordering, cel shading, texture colors, outlines and transparent eyes.
2. Walk, run, jump and dash while rotating/zooming. Check start/stop transitions,
   obstacle collision, camera wall avoidance, head/eye orientation and joint limits.
3. Use two fingers for movement plus camera; test pinch and action buttons. Add
   panel interaction and confirm each finger keeps its role until release.
4. Swipe every panel from labels, checkboxes and buttons. Check inertia and
   stopping, short taps, horizontal swipes, nested popup scrolling, slider drags,
   background/foreground, notification cancellation and orientation changes.
5. Hide/show individual garments and groups, then Show All/Hide All/Restore.
   Move through each LOD handoff; check hair, body surfaces, transparent eyes
   and ribbon visibility without animation or skeleton changes.
6. Change body/morph/color values, hide parts and equip a ribbon. Save JSON,
   force-stop and reopen. Confirm restoration, then test individual/global resets.
7. Check narrow/wide landscape and portrait layouts, system safe areas, complete
   Reset labels, reachable controls and useful character preview space.
8. Measure FPS, frame-time spikes, memory and thermal behavior at LOW/MEDIUM/HIGH,
   especially with outlines, secondary motion and foot IK enabled.

Debug signing uses the workflow's existing persistent-secret support or an
ephemeral CI certificate. A changed certificate can prevent an in-place Android
update; uninstalling removes local saves. Preserve any needed save before doing so.
