# Rosalie Blackwood — Anime-Style Third-Person Character Base

A stylized anime 3D character for Godot 4.x, set up as a **base for third-person
games**. Includes two custom shaders, LOD support, procedural hair physics,
a locomotion animation set with footstep audio, facial expressions with
procedural blinking, eye jitter, and a configurable third-person camera
and controller.

> **Note:** This is a **foundation**, not a full gameplay character.
> Walking is implemented; running, sprinting, jumping and combat are **not**
> included and are left for you to build on top.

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

- **Godot 4.4 or newer** (uses `SkeletonModifier3D`, `LookAtModifier3D`, `ModifierBoneTarget3D`).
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

---

## Project Structure
res://
├── addons/wigglebone/ # MIT-licensed hair physics addon
├── assets/Rosalie_Blackwood/
│ ├── animation/ # Locomotion animations
│ ├── materials/
│ ├── resources/ # Transition resources (.tres)
│ ├── scripts/ # AnimationStateMachine, Transition, etc.
│ ├── shaders/ # Two custom shaders
│ ├── sound/ # Footstep audio
│ ├── textures/
│ └── Rosalie Blackwood.glb
├── scenes/
│ ├── character_body.tscn # CharacterBody3D + camera + collision
│ └── rosalie_blackwood.tscn # Inherited scene from the .glb
├── scripts/
│ └── player_controller.gd
├── icon.svg
├── LICENSE
└── README.md

---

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

All original assets (model, textures, shaders, animations, scripts) are
distributed under the license in the root `LICENSE` file.

---

## Changelog

### 1.0.0
- Initial release.
