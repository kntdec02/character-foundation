# Phase 2 Action SDK Slice

Date: 2026-12-27. Branch: `feature/character-foundation`.
Build commit: `4067ff02618744b2b0d4aa52a38d84c677b9b941`.
Continues from `5dd2fcc` (pre-Phase 2 delivery; implementation parent `6b04ee7`).
Engine: Godot `4.7.2.stable.official.ed1daf0bf` (headless host).
Android version: `1.5.0-phase2`, version code `5`.

This is the first increment of Phase 2: a standardized, data-authored,
character-agnostic high-level **Action SDK**. It separates an action request
into intent, validation, physical execution, animation presentation and an
observed outcome. It is validated on Rosalie Blackwood and the Scout mannequin
without hard-coding either character in the runtime.

It deliberately does not implement the rest of the Phase 2 roadmap candidates:
AI choreography, importable customization packages, a modular clothing runtime,
downloadable character/action packs or procedural worlds. No authored animation
clips, combat system, new dependency or Phase 1 shakeup was added. Mode 5
materials/outlines, original Rosalie assets, legacy scenes and existing
movement/camera/touch/scroll behavior are preserved.

## Pipeline and ownership

```
intent          CharacterActionRequest / controller.RequestAction()
                  action id, parameters, requester, request id
validation      CharacterActionRuntime.validate_request()
                  declaration, library, schema, capability, preconditions, policy
physical        CharacterController public API only
                  Jump(), Dash(), MoveTo(), Face(), Stop()
presentation    CharacterRig -> PoseGuardModifier action_rotations layer
                  semantic roles -> bone mapping -> final guardrails
observed        CharacterActionInstance.outcome + transitions + signal
                  state, reason, message, displacement, controller results
```

Key decisions:

- **The controller stays the only physical authority.** Action steps call the
  public `CharacterController` API. The runtime never writes body transforms,
  bypasses `MoveTo`/`Dash` validation, or replaces collision, locomotion,
  balance or recovery logic.
- **`PoseGuardModifier` stays the final joint authority.** Action poses are a
  separate `action_rotations` layer applied after manual and jump/landing
  procedural rotations and before the existing final guardrail pass. Extreme
  action rotations are pre-resolved for hinge roles and still clamped by the
  same `JointProfile` limits. Rosalie and Scout semantic bone roles are
  resolved through each `CharacterDefinition`.
- **Jump/landing presentation and action gestures can coexist.** The jump
  procedural layer (`procedural_rotations`) and the Action SDK layer
  (`action_rotations`) are independent; cancelling an action gesture does not
  clear an active jump overlay, and reset/teleport clears both.
- **One active action per character, with explicit policy.** Higher or equal
  priority requests may interrupt an interruptible action; otherwise the new
  request fails with `action_busy`. Committed actions (`dash`) are
  non-interruptible/non-cancelable by normal requests, but administrative
  interruptions (`TeleportTo`, safe reset, character deactivation) always
  force an interrupt and clear the action pose and owned MoveTo intent.
  Teleport separately resets controller velocity and dash state.
- **Failures are honest and stage-isolated.** A failed validation produces a
  terminal `failed` instance with empty execution, no pose layer and no
  controller call. Unsupported, unavailable, disabled-capability, invalid,
  busy and precondition failures each have a stable reason and an explanatory
  message. Pose-role mapping limitations are listed below.
- **The runtime is per-character and data-driven.** `CharacterController`
  creates an `ActionRuntime` child on demand and configures it from the active
  `CharacterDefinition`. Character definitions declare a library reference/path
  and the action ids they support; an empty declaration inherits every library
  action.

## Data model and authoring

Source files:

| Area | Location |
| --- | --- |
| Action resource/schema/timeline | `scripts/character/character_action_definition.gd` |
| Reusable library resource | `scripts/character/character_action_library.gd` |
| Request value object | `scripts/character/character_action_request.gd` |
| Lifecycle instance/stages/outcome | `scripts/character/character_action_instance.gd` |
| Runtime, validation, execution, signals | `scripts/character/character_action_runtime.gd` |
| Universal data library | `data/actions/universal_actions.tres` |
| Generator for library + definitions | `tools/generate_character_definitions.gd` |
| Character declaration fields | `scripts/character/character_definition.gd` |
| Controller entry points | `scripts/character/character_controller.gd` |
| Rig pose layer API | `scripts/character/character_rig.gd` |
| Final guardrail layer | `scripts/character/pose_guard_modifier.gd` |
| Deactivation interrupt | `scripts/character/character_switcher.gd` |
| Playground Actions tab | `scripts/character/playground_ui.gd` |
| Automated suite `_test_action_sdk` | `tests/test_character_foundation.gd` |
| CI static checks | `tools/ci/verify_project.py` |
| CI workflow expectations/export | `.github/workflows/ci.yml`, `export_presets.cfg` |

### `CharacterActionDefinition`

Authored as a Godot `Resource` (properties editable in a `.tres` or the
inspector). Main fields:

- Identity: `action_id`, `display_name`, `category`, `description`, `tags`.
- Policy: `priority` (`-100..100`), `interruptible`, `cancelable`.
- Requirements: `requires_capability` (a `CharacterMovementConfig` capability
  such as `can_jump`, `can_dash`, `can_move_to`, `can_move`, `can_follow`),
  `requires_grounded`, `requires_idle`.
- Parameters: `parameters` dictionary of schemas.
- Timeline: ordered `steps: Array[Dictionary]`.

Supported step kinds:

- `controller`: `command` = `jump`, `dash`, `stop`, `face` or `move_to`;
  optional local planar `direction` (Vector3), `speed`/`speed_param`,
  `distance`/`distance_param`; `await` = `immediate`, `dash_complete` or
  `move_to_complete`. `move_to` requires `move_to_complete`; `dash` accepts
  `immediate` or `dash_complete`.
- `pose`: `roles` mapping semantic bone roles (for example `head`,
  `upper_arm_right`, `ribcage`) to skeleton-frame Euler degrees (`Vector3`),
  plus `duration`, `blend_in`, `blend_out`. The runtime converts each pose to
  a weighted quaternion, sets the rig action layer, and clears it at step end.
- `wait`: `duration` seconds.

Parameter schema example (schema keys are cleaned/sanitized copies, defaults
are clamped/truncated):

```gdscript
"parameters": {
    "distance": {"type": "float", "default": 2.0, "min": 0.25, "max": 5.0},
    "speed": {"type": "float", "default": 1.4, "min": 0.4, "max": 2.4},
}
```

Supported schema types are `float`, `int`, `bool`, `vector3` (with optional
`max_length`) and `string` (with optional `max_length`, trimmed before
truncation). Missing supplied values use defaults. Unknown supplied names,
wrong types and non-finite values are `BLOCKED` (`unknown_parameter` /
`invalid_parameter`). Out-of-range numbers and over-length vectors/strings are
clamped deterministically and reported as `CLAMPED` (`parameters_clamped`),
with a per-parameter clamp list.

Pose/wait durations must be finite and within `0.01..30.0 s` (a zero pose
duration is allowed by schema validation and runtime clamps the effective
duration to at least `0.01 s`). Invalid definitions fail validation rather than
partially executing.

### `CharacterActionLibrary`

A reusable resource containing `library_id`, `display_name` and
`actions: Array[CharacterActionDefinition]`. `validate()` rejects missing ids,
empty libraries, null entries, invalid action definitions and duplicate action
ids. `describe()`, lookup and `sanitized_copy()` are provided.

### Character declarations

`CharacterDefinition` adds:

- `action_library_path` (defaults to
  `res://data/actions/universal_actions.tres`),
- optional `action_library` resource reference (referenced/embedded resource
  takes precedence over the path),
- `supported_actions: Array[StringName]` (empty = inherit all library actions).

The sanitizer trims/dedupes declared action ids and copies the library safely.
Generated characters reference `universal_actions.tres` directly and declare:

- **Rosalie Blackwood:** `jump`, `dash`, `walk_forward`, `wave`, `nod`, `bow`,
  `present_pose`.
- **Scout mannequin:** `jump`, `dash`, `walk_forward`, `wave`, `nod`, `bow`
  (deliberately opts out of `present_pose` to prove per-character declaration).

### Universal library actions

| Action | Category | Priority | Requirements / policy | Timeline |
| --- | --- | ---: | --- | --- |
| `jump` | locomotion | 20 | `can_jump`, grounded | controller `jump` |
| `dash` | locomotion | 25 | `can_dash`, committed (not interruptible/cancelable) | controller `dash` forward, await `dash_complete` |
| `walk_forward` | locomotion | 15 | `can_move_to`, grounded; parameters `distance` `0.25..5.0` (default `2.0`), `speed` `0.4..2.4` (default `1.4`) | controller `move_to` local forward, await `move_to_complete` |
| `wave` | gesture | 10 | cancelable/interruptible | 1.1 s pose: upper_arm_right Z-80, lower_arm_right X-55, head Y12 |
| `nod` | gesture | 5 | default policy | 0.55 s pose: head X18, neck X8 |
| `bow` | emote | 8 | grounded, idle | 1.0 s pose: ribcage X24, waist X16, head X-12 |
| `present_pose` | emote | 12 | default policy | 1.0 s pose: upper arms ±35, head Y-10 |

The generator validates the library before saving it, loads it back, and
attaches the resource reference to the generated character definitions. The
committed `.tres` files are regenerated build artifacts and are checked in.

## Runtime contract

`CharacterController` additions:

- `RequestAction(action_id, parameters = {}, requester = &"api") -> CharacterCommandResult`
- `CancelAction() -> CharacterCommandResult`
- `InterruptActions(reason, message = "", context = {}) -> CharacterCommandResult`
- `get_action_runtime() -> CharacterActionRuntime`

`CharacterActionRuntime` emits `action_requested`, `action_started`,
`action_state_changed`, `action_completed`, `action_cancelled`,
`action_interrupted` and `action_failed`. `submit()`/`submit_request()` returns
the validation/start `CharacterCommandResult`; the live `CharacterActionInstance`
is in `context.instance`, and follow-up stage snapshots are available on the
instance, `runtime.get_status_snapshot()`, `runtime.describe()`, `get_instance()`,
`get_last_instance()` and bounded `get_history()` (max 24).

Instance states: `requested -> validated -> executing -> completing -> completed`,
or terminal `cancelled`, `interrupted` or `failed`. Every instance records
`validation_result`, `normalized_parameters`, `execution` (controller results,
steps, start/end/displacement), `animation` (presentation, applied roles/bones,
pose weight, steps completed, cleared flag), `outcome` (success, reason,
message, elapsed, displacement, context) and `transitions`.

Validation order and stable reasons:

1. `invalid_request` (null request or empty action id).
2. `runtime_not_configured` if not attached to a character.
3. `action_library_unavailable` if the resolved library is missing/invalid
   (message includes character id and path where available).
4. `unknown_action` if the id is not in the library.
5. `action_not_supported` if the character did not declare the action.
6. `invalid_action_definition` if the library action fails structural checks.
7. `capability_unknown` / `capability_disabled` for movement capability flags.
8. `unknown_parameter` / `invalid_parameter` / `parameters_clamped`.
9. `not_grounded` / `not_idle` preconditions.
10. `action_busy` when an active action cannot be interrupted.
11. `action_validated` or `parameters_clamped` on success.

Submit outcome: accepted start (`action_started`), clamped start
(`parameters_clamped` with `context.instance`), or blocked/unsupported failure (validation
failure copy carrying the failed instance and request id). An immediate
controller rejection (for example dash cooldown) returns `BLOCKED` with a
failed instance whose execution stage records the controller result.

Execution details:

- A `walk_forward`/`move_to` step owns `MoveTo`; cancel/interruption calls
  `Stop()` only when the action owned that motion. Obstruction or controller
  failure propagates as an explicit failed outcome (`path_obstructed`, etc.).
- `jump` completes when the controller accepts the launch, not at landing or
  recovery. Its zero-duration outcome is a command result; locomotion continues
  tracking the physical flight independently.
- `dash` awaits the configured duration and records displacement. Completion
  does not certify a clear path or a minimum distance travelled.
- Pose steps ramp in/out, report applied semantic roles and mapped bone names,
  and clear the action layer at step completion, cancellation, interruption,
  failure or action completion.
- External `TeleportTo` and `CharacterSwitcher.activate` force-interrupt active
  actions with reasons `teleported` and `character_deactivated`; playground
  `safe_reset` goes through `TeleportTo`. `InterruptActions` is the generic
  forced path.
- `ResetPose()` clears the action layer as well as jump/manual layers for that
  pass; an active action can reapply it on its next tick. Use `CancelAction()`
  or safe reset when the action timeline must also stop.
- The runtime holds no physics state and does not override guardrails.

## Playground Actions tab

`CharacterPlaygroundUI` now has **eight** tabs:
`Movement, Actions, Camera, Body & Pose, Customize, Model, Graphics, Diagnostics`.
The Actions tab (inserted after Movement) contains:

- `ActionStatus`: library id and available actions, active action state
  (name, step, elapsed, pose weight, cancel policy), and last outcome.
- `Character actions` collapsible section with one 48dp+ button per available
  declared action (`ButtonAction_<id>`) using the library display name and
  description tooltip, plus a 48dp `Cancel Active Action` button.
- `About actions` collapsible section explaining the pipeline, failures and
  interruption rules.

Button presses call `runtime.submit(id, {}, &"ui")` and show the typed result in
the existing banner. The status refreshes periodically while the tab is active
and when switching characters; buttons are rebuilt per character and the
selected tab is preserved across Rosalie/Scout switching. In compact landscape,
the existing `Category` dropdown includes Actions automatically through
`TAB_IDS`. Existing touch targets, swipe-anywhere panel scrolling, gesture
isolation and compact layout tests remain green.

## Automated tests and local evidence

`tests/test_character_foundation.gd` adds the 16th sentinel section
`_test_action_sdk` (~680 lines) covering:

- Universal library structure/descriptions/validation; all seven definitions,
  priorities, policies, preconditions and parameter schemas.
- Parameter defaults, normalization, clamping, type rejection, non-finite
  rejection and exact error messages for float/int/bool/vector3/string.
- Definition and library structural failure cases (missing id/steps, bad
  step kind/command/await/pose/duration/blend, unsupported schema type,
  inverted range, duplicates, null entries, multi-step validation).
- Rosalie/Scout declarations, sanitizer trimming/dedup, embedded/path library
  resolution and definitions descriptions.
- Runtime configuration, status/describe, unconfigured runtime behavior,
  unknown action stage isolation/events/request ids and no reference cycle.
- Capability disabling, grounded/idle preconditions, priority interruption,
  busy conflict, committed dash non-cancelable and cooldown failure, walk
  displacement/clamping/cancel/invalid params/real obstruction failure.
- Wave/nod/bow pose presentation, semantic role → bone mapping on both
  skeletons, guardrail limits/evaluated deltas, natural completion, cancel
  clearing, extreme-pose guardrail clamping, jump+action layer coexistence
  and cancel-preserves-jump-layer behavior.
- Teleport/safe reset/deactivation forced interruptions, Rosalie→Scout→Rosalie
  switching with action interruption and per-character available actions.
- Custom in-memory Scout-based definition: inherited-all vs explicit subset,
  missing library, unknown capability, every parameter type, multi-step
  `wait -> pose -> stop` timeline, wait-step completion and history cap 24.
- Actions tab UI: 48dp buttons/tooltips, status text, cancel, natural
  completion refresh, Scout rebuild and tab preservation, no stale Rosalie-only
  `present_pose` button.

Local verification on this host (Godot `4.7.2.stable.official.ed1daf0bf`,
headless):

- Foundation suite: `SENTINELS: 16/16 test sections reached their completion
  sentinel.` and `PASS: 2289 checks, 0 failures.` (RC 0; two clean runs).
- `python3 tools/ci/verify_project.py`: `CI PROJECT CHECKS: 50/50 passed`
  (10 new static checks cover the five SDK scripts, universal library,
  character declarations, Actions UI and generator).
- Headless editor import: RC 0 (host-only harmless `libfontconfig` warnings).
- Player and playground smoke tests: `SMOKE: PASS player`,
  `SMOKE: PASS playground` (RC 0).
- Isolated fresh-process startup persistence: `STARTUP: PASS write`,
  `STARTUP: PASS read`, `STARTUP: PASS invalid` (RC 0).
- Legacy `scenes/demo.tscn`: ran 120 frames and exited 0 with
  `Completed load for: 'res://scenes/demo.tscn'`.

## Hosted CI and verified APK

Run [52057558071](https://github.com/kntdec02/character-foundation/actions/runs/52057558071)
passed for build commit `4067ff02618744b2b0d4aa52a38d84c677b9b941` on
`ubuntu-24.04`, Godot `4.7.2.stable.official.ed1daf0bf` (04:35:33–04:37:29 UTC).
Every job step succeeded: project checks **50/50**, editor import, **2,289
checks / 0 failures / 16 completion sentinels**, isolated startup
`write`/`read`/`invalid`, player/playground smoke tests, legacy demo, signed
ARM64 export, and APK verification **16/16**.

- **Download:** [rosalie-character-foundation-android-debug, artifact 17954024970](https://github.com/kntdec02/character-foundation/actions/runs/52057558071/artifacts/17954024970).
  ZIP: **48,918,111 bytes**, SHA-256
  `9824aecf086a4a4ac47af9f5be1b8fd66c6ec4bc882d8bcd5d0b41a05da74a26`;
  expires 2027-01-26. Downloaded locally and matched the GitHub artifact digest.
- **APK:** `rosalie-character-foundation-arm64-debug.apk`, **49,777,086 bytes**,
  SHA-256 `69c65c3fa117c130040350fb368e3adf9eba922048290100e6d4c0fd1a4a242f`.
  Locally extracted bytes match the accompanying checksum and CI summary.
- **Identity:** `com.kntdec02.characterfoundation`, `1.5.0-phase2` / code `5`,
  min SDK 24, target SDK 36, only `arm64-v8a`. Hosted `apksigner` verified v2/v3
  signatures with ephemeral debug signer `CN=Godot`; certificate SHA-256
  `425adc92cb4d2f40e3ef8f6c267b1b40f42958abaa7b8fcdc00085cb9eb5463b`.
  Local verification used the downloaded APK plus hosted badging/signature
  reports; no local Java signing check or device installation was performed.
- **Reports:** [test-reports, artifact 17955555034](https://github.com/kntdec02/character-foundation/actions/runs/52057558071/artifacts/17955555034),
  ZIP **14,335 bytes**, SHA-256
  `0cb42e473fff001034b8135a94cc4e35c44585b4632f2c0a9e72726e5add60c3`;
  expires 2027-01-10. Downloaded and digest-verified locally.

Reproduce the local checks with:

```sh
python3 tools/ci/verify_project.py
godot --headless --path . --import
godot --headless --path . --script res://tests/test_character_foundation.gd
godot --headless --path . --script res://tests/smoke_player.gd
godot --headless --path . --script res://tests/smoke_playground.gd
godot --headless --path . --quit-after 120 res://scenes/demo.tscn
```

The workflow contains the isolated persistence phases and Android export
commands. Dispatch it explicitly against `kntdec02/character-foundation`;
without `-R`, GitHub CLI selected the upstream repository and returned 404
during the first dispatch attempt. The explicit-repository dispatch succeeded.

## Honest limitations, failures and unverified work

- **Physical Android verification is not done here.** This host has no Android
  device/GPU/display, Android SDK or JDK, so APK installation, touch ergonomics,
  Mobile/Vulkan gesture visuals, sustained frame rate and thermal behavior
  remain unverified on hardware. Headless and hosted APK checks only prove
  import, tests, signature/packaging and ABI/manifest correctness.
- **Procedural gesture poses, not authored gesture clips.** `wave`, `nod`,
  `bow` and `present_pose` use single static target rotations with a
  smooth in/out envelope; they do not animate a wave cycle or use authored
  emote clips. They are intentionally conservative and guarded, but visual
  polish needs GPU review.
- **One action at a time and no queue/scheduling layer.** Conflicts resolve by
  static priority/interruptibility; there is no action queue, combo graph,
  cooldown metadata in the library (controller dash cooldown still applies) or
  per-action speed scaling.
- **No action UI parameter editor.** Actions tab requests use defaults; custom
  parameters such as `walk_forward` distance/speed are available through the
  API and tested, not editable in the mobile UI yet.
- **No cross-validation of pose role names against a character definition.**
  Unknown semantic roles are skipped gracefully by `CharacterRig` mapping; a
  future authoring/import tool should warn or reject unmapped roles. Current
  universal roles exist on both Rosalie and Scout and are covered by tests.
- **Completion and ownership remain narrow.** Jump completion means launch
  acceptance; dash completion uses elapsed duration; pose completion means the
  timeline ended, not that every requested rotation was achieved. Preconditions
  are checked at submission, not continuously. Direct low-level commands can
  supersede action motion, and there is no command-ownership token for a newer
  external MoveTo. Generic forced interruption does not brake an already
  launched dash or jump; safe reset is the controller-level reset path.
- **Action definitions are inspector-editable data resources, not a visual
  timeline editor; `steps` remain typed-dictionary entries validated at load
  time.** Importable customization/action packs are a later roadmap item.
- **CI signing is ephemeral** unless persistent debug signing secrets are
  configured; the APK certificate/SHA-256 can change between runs. Artifact
  links require a signed-in GitHub account and expire.
- **Teleport settling can briefly show the existing landing overlay.** During
  test development a wave-layer assertion failed because a teleport produced a
  short jump/landing procedural overlay; the test now waits for that overlay to
  clear before asserting clean action-layer isolation. No runtime guardrail or
  controller defect was involved.
- **Test harness hang fixed during development.** A Scout-phase test initially
  awaited Rosalie's disabled guard modifiers; Scout-specific guard awaits are
  now used. This was a test-only issue; runtime guard processing was correct.

## Remaining Phase 2 roadmap (not implemented)

In dependency order, the remaining candidates from the Phase 1/Phase 2
boundaries are:

1. AI choreography that consumes the Action SDK request/validation/outcome
   contract (and can react to failures/interruptions) without direct rig or
   transform access.
2. Importable customization packages with manifests/validation building on
   `CharacterDefinition` and the appearance/preset/save layers.
3. Modular clothing runtime building on the current Model & Clothing
   visibility and appearance slots.
4. Downloadable data packs (characters, libraries, presets) with safe load and
   rollback rules.
5. Procedural worlds/environment generation after gameplay environment
   contracts are defined.

None of these were started in this slice.

## Physical-device acceptance checklist (Action SDK build)

After installing the artifact APK on an ARM64 Android 10+ device, verify in
addition to the existing checklist in
[`pre-phase2-mobile-refinement.md`](pre-phase2-mobile-refinement.md#pre-phase-2-device-acceptance-checklist):

1. **Actions entry:** opening the drawer shows an `Actions` tab in portrait,
   landscape and compact small-landscape `Category` dropdown; the panel still
   opens/closes and scrolls by dragging anywhere on its content.
2. **Touch targets/isolation:** every action button and `Cancel Active Action`
   is at least 48dp and comfortable; tapping them never starts movement or
   camera orbit; joystick/camera remain usable with one finger while another
   taps an action; no stuck touches after tab switch/backgrounding.
3. **Pose gestures:** tap `Wave`, `Nod`, `Bow` and (on Rosalie) `Present Pose`;
   confirm the intended arm/head/spine motion is readable, smooth and returns
   to idle, with no mesh exploding, reverse elbow/knee bend or clipping through
   the body/outfit. Observe the status line showing active step/pose percentage
   and final outcome.
4. **Cancel:** tap `Cancel Active Action` during `Wave`/`Bow`/`Present Pose`;
   confirm motion clears immediately, no pose remains, and status shows
   `cancelled`.
5. **Locomotion actions:** `Jump` launches only while grounded and lands
   normally; `Dash` is committed (Cancel shows a blocked/not cancelable result
   and status reports the busy/active state), completes and rejects immediate
   re-dash during cooldown; `Walk Forward` walks forward ~2 m by default and
   stops cleanly; test walking into a wall/obstacle to confirm failure is
   reported.
6. **Character switching:** switch Rosalie → Scout while an action is active;
   the action interrupts, Rosalie holds no leftover pose, Scout shows six
   actions (no `Present Pose`), selected tab survives; run Scout `Wave` and
   `Bow`, then switch back mid-action and confirm clean interruption and
   Rosalie's seven buttons restored.
7. **Administrative resets:** with an action active, press top-bar `Reset` and
   exercise safe reset; motion/pose clear and status shows interrupted
   with `teleported`. `Bow` while moving should be rejected with a readable
   idle/grounded explanation rather than playing.
8. **Guardrails/visuals:** during extreme combination of jump + nod/wave, check
   the neck/elbows/spine stay within believable anatomical limits and the
   original Mode 5 clothing/outline/hair look is unchanged.
9. **Performance:** sample frame rate, input latency and thermal behavior on
   LOW/MEDIUM/HIGH tiers with gesture actions and dash/walk while watching
   Diagnostics; record device model, Android version, GPU/resolution, pass/fail
   per item and screenshots/logcat for any defect.
