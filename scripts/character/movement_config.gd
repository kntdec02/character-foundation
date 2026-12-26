class_name CharacterMovementConfig
extends Resource

## Tunable movement/capability settings for CharacterController.
## Units are metres, seconds and degrees unless noted.

@export_group("Speeds")
@export_range(0.1, 6.0, 0.05) var walk_speed: float = 1.4
@export_range(0.1, 12.0, 0.05) var run_speed: float = 3.2
@export_range(0.1, 20.0, 0.05) var sprint_speed: float = 4.8
@export_range(0.0, 30.0, 0.1) var dash_speed: float = 7.5
@export_range(0.02, 1.0, 0.01) var dash_duration: float = 0.18
@export_range(0.0, 5.0, 0.05) var dash_cooldown: float = 0.8

@export_group("Acceleration")
@export_range(0.0, 100.0, 0.1) var acceleration: float = 14.0
@export_range(0.0, 100.0, 0.1) var deceleration: float = 18.0
@export_range(0.0, 2.0, 0.01) var air_control: float = 0.35
@export_range(0.0, 100.0, 0.1) var stop_animation_deceleration: float = 9.0
@export_range(0.0, 2000.0, 1.0) var rotation_speed_degrees: float = 720.0

@export_group("Jump and gravity")
@export_range(1.0, 60.0, 0.1) var gravity: float = 20.0
@export_range(0.1, 3.0, 0.01) var jump_height: float = 0.95
## Terminal fall speed (positive value). Prevents unbounded downward velocity.
@export_range(1.0, 100.0, 0.5) var terminal_fall_speed: float = 35.0
## Grace window after walking off a ledge during which Jump() is accepted.
@export_range(0.0, 0.4, 0.01) var coyote_time: float = 0.1

@export_group("Ground")
@export_range(0.0, 1.0, 0.01) var floor_snap_length: float = 0.25
@export_range(1.0, 60.0, 0.5) var max_slope_degrees: float = 45.0
@export_flags_3d_physics var world_collision_mask: int = 1
## Areas on this layer are treated as restricted movement zones.
@export_flags_3d_physics var restricted_collision_mask: int = 2
## Maximum vertical riser climbed while grounded and blocked. 0 disables.
@export_range(0.0, 0.6, 0.01) var step_height: float = 0.28
## Extra forward reach for the step probe; also bounded by capsule radius.
@export_range(0.02, 0.5, 0.01) var step_min_forward: float = 0.12

@export_group("Landing and balance")
## Vertical/normal impact speeds (m/s) separating landing classes.
@export_range(0.0, 10.0, 0.1) var landing_soft_impact: float = 3.0
@export_range(0.0, 20.0, 0.1) var landing_normal_impact: float = 8.5
@export_range(0.0, 30.0, 0.1) var landing_hard_impact: float = 12.0
@export_range(0.0, 40.0, 0.1) var unstable_landing_impact: float = 14.0
@export_range(0.0, 60.0, 0.5) var unstable_slope_degrees: float = 28.0
@export_range(0.0, 30.0, 0.1) var unstable_slope_impact: float = 8.0
@export_range(0.0, 12.0, 0.1) var unstable_slope_speed: float = 2.5
@export_range(0.0, 2.0, 0.01) var normal_recovery_time: float = 0.12
@export_range(0.0, 2.0, 0.01) var hard_recovery_time: float = 0.28
@export_range(0.0, 3.0, 0.01) var unstable_recovery_time: float = 0.55
@export_range(0.0, 1.0, 0.01) var hard_control_scale: float = 0.65
@export_range(0.0, 1.0, 0.01) var unstable_control_scale: float = 0.35

@export_group("Limited local MoveTo")
## There is no navigation mesh in the source project. MoveTo is a local
## straight-line move bounded by this distance, with obstruction checks.
@export_range(0.5, 30.0, 0.5) var move_to_max_distance: float = 6.0
@export_range(0.02, 0.5, 0.01) var move_to_arrival_radius: float = 0.08
@export_range(0.1, 10.0, 0.1) var move_to_max_height_delta: float = 3.0
@export_range(0.5, 60.0, 0.5) var move_to_timeout: float = 12.0
@export_range(0.0, 2.0, 0.05) var follow_stop_distance: float = 1.4

@export_group("Behaviour")
## Visual facing follows movement direction. Camera-relative input is resolved
## before calling Move(); the camera never rotates the body while idle.
@export var face_movement_direction: bool = true

@export_group("Capabilities")
@export var can_move: bool = true
@export var can_jump: bool = true
@export var can_dash: bool = true
@export var can_move_to: bool = true
@export var can_follow: bool = true
## Climbing is intentionally not implemented; Climb() returns UNSUPPORTED.
@export var can_climb: bool = false


func speed_for_gait(gait: StringName) -> float:
	match gait:
		&"sprint":
			return maxf(sprint_speed, run_speed)
		&"run":
			return maxf(run_speed, walk_speed)
		_:
			return walk_speed


func sanitized_copy() -> CharacterMovementConfig:
	var copy := duplicate(true) as CharacterMovementConfig
	copy.walk_speed = _finite_or(copy.walk_speed, 1.4, 0.05, 6.0)
	copy.run_speed = _finite_or(copy.run_speed, 3.2, 0.05, 12.0)
	if copy.run_speed < copy.walk_speed:
		copy.run_speed = copy.walk_speed
	copy.sprint_speed = _finite_or(copy.sprint_speed, 4.8, 0.05, 20.0)
	if copy.sprint_speed < copy.run_speed:
		copy.sprint_speed = copy.run_speed
	copy.dash_speed = _finite_or(copy.dash_speed, 7.5, 0.0, 30.0)
	copy.dash_duration = _finite_or(copy.dash_duration, 0.18, 0.02, 1.0)
	copy.dash_cooldown = _finite_or(copy.dash_cooldown, 0.8, 0.0, 5.0)
	copy.acceleration = _finite_or(copy.acceleration, 14.0, 0.0, 100.0)
	copy.deceleration = _finite_or(copy.deceleration, 18.0, 0.0, 100.0)
	copy.air_control = _finite_or(copy.air_control, 0.35, 0.0, 2.0)
	copy.stop_animation_deceleration = _finite_or(copy.stop_animation_deceleration, 9.0, 0.0, 100.0)
	copy.rotation_speed_degrees = _finite_or(copy.rotation_speed_degrees, 720.0, 0.0, 2000.0)
	copy.gravity = _finite_or(copy.gravity, 20.0, 1.0, 60.0)
	copy.jump_height = _finite_or(copy.jump_height, 0.95, 0.1, 3.0)
	copy.terminal_fall_speed = _finite_or(copy.terminal_fall_speed, 35.0, 1.0, 100.0)
	copy.coyote_time = _finite_or(copy.coyote_time, 0.1, 0.0, 0.4)
	copy.floor_snap_length = _finite_or(copy.floor_snap_length, 0.25, 0.0, 1.0)
	copy.max_slope_degrees = _finite_or(copy.max_slope_degrees, 45.0, 1.0, 60.0)
	copy.step_height = _finite_or(copy.step_height, 0.28, 0.0, 0.6)
	copy.step_min_forward = _finite_or(copy.step_min_forward, 0.12, 0.02, 0.5)
	copy.landing_soft_impact = _finite_or(copy.landing_soft_impact, 3.0, 0.0, 10.0)
	copy.landing_normal_impact = _finite_or(copy.landing_normal_impact, 8.5, 0.0, 20.0)
	if copy.landing_normal_impact < copy.landing_soft_impact:
		copy.landing_normal_impact = copy.landing_soft_impact
	copy.landing_hard_impact = _finite_or(copy.landing_hard_impact, 12.0, 0.0, 30.0)
	if copy.landing_hard_impact < copy.landing_normal_impact:
		copy.landing_hard_impact = copy.landing_normal_impact
	copy.unstable_landing_impact = _finite_or(copy.unstable_landing_impact, 14.0, 0.0, 40.0)
	if copy.unstable_landing_impact < copy.landing_hard_impact:
		copy.unstable_landing_impact = copy.landing_hard_impact
	copy.unstable_slope_degrees = _finite_or(copy.unstable_slope_degrees, 28.0, 0.0, 60.0)
	copy.unstable_slope_impact = _finite_or(copy.unstable_slope_impact, 8.0, 0.0, 30.0)
	copy.unstable_slope_speed = _finite_or(copy.unstable_slope_speed, 2.5, 0.0, 12.0)
	copy.normal_recovery_time = _finite_or(copy.normal_recovery_time, 0.12, 0.0, 2.0)
	copy.hard_recovery_time = _finite_or(copy.hard_recovery_time, 0.28, 0.0, 2.0)
	copy.unstable_recovery_time = _finite_or(copy.unstable_recovery_time, 0.55, 0.0, 3.0)
	copy.hard_control_scale = _finite_or(copy.hard_control_scale, 0.65, 0.0, 1.0)
	copy.unstable_control_scale = _finite_or(copy.unstable_control_scale, 0.35, 0.0, 1.0)
	copy.move_to_max_distance = _finite_or(copy.move_to_max_distance, 6.0, 0.5, 30.0)
	copy.move_to_arrival_radius = _finite_or(copy.move_to_arrival_radius, 0.08, 0.02, 0.5)
	copy.move_to_max_height_delta = _finite_or(copy.move_to_max_height_delta, 3.0, 0.1, 10.0)
	copy.move_to_timeout = _finite_or(copy.move_to_timeout, 12.0, 0.5, 60.0)
	copy.follow_stop_distance = _finite_or(copy.follow_stop_distance, 1.4, 0.0, 2.0)
	return copy


static func _finite_or(value: float, fallback: float, lo: float, hi: float) -> float:
	if not is_finite(value):
		return fallback
	return clampf(value, lo, hi)
