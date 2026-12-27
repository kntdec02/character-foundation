class_name CharacterController
extends CharacterBody3D

## Authoritative third-person character controller.
## Public gameplay methods live here: Move, MoveTo, Stop, Face, Jump, Dash,
## optional Follow/Climb. Every request returns CharacterCommandResult.
## Physics coordinates are only moved by move_and_slide() (plus explicit
## TeleportTo for safe resets); cameras, animation, appearance and UI never
## write the body transform.

signal command_processed(result: CharacterCommandResult)
signal command_rejected(result: CharacterCommandResult)
signal state_changed(state: StringName)
signal jumped
signal landed(impact_speed: float)
signal landing_classified(info: Dictionary)
signal balance_state_changed(state: StringName)
signal stepped_up(height: float)
signal dash_started(direction: Vector3)
signal move_to_finished(result: CharacterCommandResult)
signal follow_target_changed(target: Node3D)

const STATE_IDLE: StringName = &"idle"
const STATE_MOVING: StringName = &"moving"
const STATE_AIRBORNE: StringName = &"airborne"
const STATE_DASHING: StringName = &"dashing"
const GAIT_WALK: StringName = &"walk"
const GAIT_RUN: StringName = &"run"
const GAIT_SPRINT: StringName = &"sprint"

@export var character_definition: CharacterDefinition
@export var movement_config: CharacterMovementConfig
@export var model_pivot_path: NodePath = ^"ModelPivot"
@export var collision_shape_path: NodePath = ^"CollisionShape3D"
@export var camera_rig_path: NodePath = ^"CameraRig"
@export var locomotion_path: NodePath = ^"Locomotion"
@export var auto_look_targets: bool = true
@export var max_result_history: int = 32
## Opt-in lightweight timing counters sampled from physics processing.
@export var collect_timing_diagnostics: bool = false

var _model_pivot: CharacterRig
var _collision: CollisionShape3D
var _camera_rig: OrbitCameraRig
var _locomotion: LocomotionAnimator
var _action_runtime: CharacterActionRuntime

var _input_direction: Vector3 = Vector3.ZERO
var _move_throttle: float = 0.0
var _move_speed: float = 0.0
var _move_active: bool = false
var _move_gait: StringName = GAIT_WALK

var _dash_timer: float = 0.0
var _dash_cooldown_timer: float = 0.0
var _dash_direction: Vector3 = Vector3.ZERO
var _coyote_timer: float = 0.0
var _was_on_floor: bool = false
var _airborne_from_jump: bool = false
var _target_yaw: float = 0.0
var _current_state: StringName = STATE_IDLE

var _ground: CharacterGroundContact = CharacterGroundContact.new()
var _balance: CharacterBalanceController = CharacterBalanceController.new()
var _last_landing: Dictionary = {}
var _last_balance_state: StringName = &"stable"
var _step_count: int = 0
var _last_step_height: float = 0.0

var _move_to_active: bool = false
var _move_to_target: Vector3 = Vector3.ZERO
var _move_to_elapsed: float = 0.0
var _follow_target: Node3D = null
var _follow_stop_distance: float = 1.4

var _recent_results: Array[Dictionary] = []
var _rejected_results: Array[Dictionary] = []
var _last_result: CharacterCommandResult
var _last_move_to_result: CharacterCommandResult

var _base_capsule_height: float = 1.72
var _base_capsule_radius: float = 0.3
var _character_height: float = 1.72
var _ready_done: bool = false
var _definition: CharacterDefinition
var _visual_yaw_offset_degrees: float = 0.0
var _last_physics_usec: int = 0
var _total_physics_usec: int = 0
var _max_physics_usec: int = 0
var _physics_timing_samples: int = 0


func _enter_tree() -> void:
	_resolve_character_definition()
	_prepare_definition_nodes()


func _ready() -> void:
	_bind_and_configure()


func _resolve_character_definition() -> void:
	var source := character_definition
	if source == null and ResourceLoader.exists(CharacterRig.DEFAULT_DEFINITION_PATH):
		source = load(CharacterRig.DEFAULT_DEFINITION_PATH) as CharacterDefinition
	if source == null:
		source = CharacterRig._build_fallback_definition()
	_definition = source.sanitized_copy()
	character_definition = _definition
	_visual_yaw_offset_degrees = _definition.visual_yaw_offset_degrees


func _prepare_definition_nodes() -> void:
	## Runs before child _ready so a definition can select its visuals scene,
	## configure the rig mapping and detach Rosalie-only systems when absent.
	if _definition == null:
		return
	var pivot := get_node_or_null(model_pivot_path) as CharacterRig
	if pivot != null:
		pivot.set_definition(_definition)
		var visual_path := _definition.get_visual_scene_path()
		if visual_path != "":
			var visual_name := String(_definition.visuals_node_path).get_file()
			if visual_name == "":
				visual_name = "Visuals"
			var current := pivot.get_node_or_null(NodePath(visual_name))
			var current_path := current.scene_file_path if current != null else ""
			if current == null or current_path != visual_path:
				var visual_scene := _definition.load_visual_scene()
				if visual_scene != null:
					if current != null:
						pivot.remove_child(current)
						current.free()
					var instance := visual_scene.instantiate()
					instance.name = StringName(visual_name)
					pivot.add_child(instance)
	if not _definition.supports_appearance:
		var appearance := get_node_or_null("Appearance")
		if appearance != null:
			remove_child(appearance)
			appearance.free()


func _bind_and_configure() -> void:
	if _ready_done:
		return
	_ready_done = true
	if _definition == null:
		_resolve_character_definition()
	if movement_config == null:
		if _definition != null and _definition.movement_config != null:
			movement_config = _definition.movement_config.sanitized_copy()
		else:
			movement_config = CharacterMovementConfig.new()
	movement_config = movement_config.sanitized_copy()
	_model_pivot = get_node_or_null(model_pivot_path) as CharacterRig
	_collision = get_node_or_null(collision_shape_path) as CollisionShape3D
	_camera_rig = get_node_or_null(camera_rig_path) as OrbitCameraRig
	_locomotion = get_node_or_null(locomotion_path) as LocomotionAnimator
	if _model_pivot != null:
		_model_pivot.set_definition(_definition)
	if _collision != null and _collision.shape is CapsuleShape3D:
		# Per-character shape instance so body-scale changes never leak between players.
		_collision.shape = _collision.shape.duplicate()
		var capsule := _collision.shape as CapsuleShape3D
		_base_capsule_height = capsule.height
		_base_capsule_radius = capsule.radius
		if _definition != null:
			_base_capsule_height = _definition.capsule_height
			_base_capsule_radius = _definition.capsule_radius
			capsule.height = _base_capsule_height
			capsule.radius = _base_capsule_radius
			_collision.position.y = _base_capsule_height * 0.5
	_character_height = _base_capsule_height
	if _camera_rig != null and _definition != null:
		_camera_rig.SetFollowTargetHeight(_definition.camera_follow_height)
	_balance.configure(movement_config)
	_apply_config_properties()
	_target_yaw = _model_pivot.rotation.y if _model_pivot != null else rotation.y
	if _model_pivot != null:
		_model_pivot.set_ground_collision_mask(movement_config.world_collision_mask)
		_model_pivot.auto_look_targets = auto_look_targets
	if _locomotion != null and _model_pivot != null:
		var setup_result := _locomotion.setup(_model_pivot, _definition)
		if not setup_result.is_ok():
			_emit_result(setup_result)
	_ground.reset(is_on_floor(), global_position)
	_was_on_floor = _ground.grounded
	_last_balance_state = _balance.get_state_name()
	_current_state = STATE_IDLE
	_ensure_action_runtime()


func _ensure_action_runtime() -> CharacterActionRuntime:
	## The Action SDK runtime is a per-character child node created on demand.
	## It owns no physics state of its own: commands go through the public
	## controller API and poses through the rig action layer.
	if _action_runtime != null and is_instance_valid(_action_runtime):
		return _action_runtime
	_action_runtime = CharacterActionRuntime.new()
	_action_runtime.name = &"ActionRuntime"
	add_child(_action_runtime)
	_action_runtime.configure(self)
	return _action_runtime


func _apply_config_properties() -> void:
	floor_max_angle = deg_to_rad(movement_config.max_slope_degrees)
	floor_snap_length = movement_config.floor_snap_length
	up_direction = Vector3.UP
	motion_mode = CharacterBody3D.MOTION_MODE_GROUNDED
	_balance.configure(movement_config)
	if _model_pivot != null:
		_model_pivot.set_ground_collision_mask(movement_config.world_collision_mask)


# ---------------------------------------------------------------------------
# Physics loop
# ---------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if not _ready_done:
		return
	var timing_start := Time.get_ticks_usec() if collect_timing_diagnostics else 0
	if _dash_cooldown_timer > 0.0:
		_dash_cooldown_timer = maxf(0.0, _dash_cooldown_timer - delta)
	# is_on_floor() can still be true for one tick right after Jump() sets a
	# positive vertical velocity (before the next move_and_slide). Treat upward
	# motion as airborne immediately so gravity/coyote/air control are correct
	# and a second Jump() cannot consume stale floor contact.
	var grounded_at_start := is_on_floor() and velocity.y <= 0.001
	if grounded_at_start:
		_coyote_timer = movement_config.coyote_time
	elif _coyote_timer > 0.0:
		_coyote_timer = maxf(0.0, _coyote_timer - delta)

	_update_follow_target()
	_update_move_to(delta)

	var has_intent := false
	var wants_run := false
	var wants_sprint := false
	var control_scale := _balance.get_control_scale() if grounded_at_start else 1.0
	if _dash_timer > 0.0:
		_dash_timer = maxf(0.0, _dash_timer - delta)
		velocity.x = _dash_direction.x * movement_config.dash_speed
		velocity.z = _dash_direction.z * movement_config.dash_speed
		has_intent = true
		wants_run = true
		_set_facing_target_from_direction(_dash_direction)
	else:
		var target_x := 0.0
		var target_z := 0.0
		if _move_active and _move_throttle > 0.0 and movement_config.can_move:
			has_intent = true
			var target_speed := _move_speed * _move_throttle * control_scale
			target_x = _input_direction.x * target_speed
			target_z = _input_direction.z * target_speed
			wants_run = _move_gait == GAIT_RUN or _move_gait == GAIT_SPRINT \
				or (_move_gait != GAIT_WALK and _move_speed > movement_config.walk_speed * 1.05)
			wants_sprint = _move_gait == GAIT_SPRINT and _move_speed > movement_config.run_speed * 1.05
			if movement_config.face_movement_direction:
				_set_facing_target_from_direction(_input_direction)
		var current_planar := Vector2(velocity.x, velocity.z)
		var target_planar := Vector2(target_x, target_z)
		var rate: float
		if has_intent:
			rate = movement_config.acceleration * (1.0 if grounded_at_start else movement_config.air_control)
			if grounded_at_start:
				rate *= control_scale
		else:
			rate = movement_config.deceleration * (1.0 if grounded_at_start else maxf(movement_config.air_control, 0.15))
		var next_planar := current_planar.move_toward(target_planar, rate * delta)
		velocity.x = next_planar.x
		velocity.z = next_planar.y

	if not grounded_at_start:
		velocity.y = maxf(velocity.y - movement_config.gravity * delta, -movement_config.terminal_fall_speed)
	elif velocity.y < 0.0:
		velocity.y = 0.0

	_enforce_restricted_zone(delta)
	_rotate_visual_facing(delta)
	var pre_move_velocity := velocity
	move_and_slide()
	if grounded_at_start and has_intent and _dash_timer <= 0.0:
		_try_step_up(pre_move_velocity)

	_ground.update_contact(self, pre_move_velocity, delta)
	var landed_now := _ground.just_landed
	var landing_kind: StringName = &"none"
	if landed_now:
		var landing_horizontal := Vector2(pre_move_velocity.x, pre_move_velocity.z).length()
		_last_landing = _balance.evaluate_landing(_ground.last_impact_speed, landing_horizontal, _ground.slope_degrees)
		_last_landing["serial"] = _ground.landing_serial
		landing_kind = _last_landing.get("kind", KIND_NONE_FALLBACK) as StringName
		landed.emit(_ground.last_impact_speed)
		landing_classified.emit(_last_landing)
		if _locomotion != null:
			_locomotion.notify_landed(_ground.last_impact_speed, landing_kind)
	else:
		_balance.update(delta, _ground.grounded)
	_sync_balance_signal()

	if _ground.grounded:
		_airborne_from_jump = false
	_was_on_floor = _ground.grounded

	if _move_to_active:
		_check_move_to_progress(delta)

	var planar_speed := Vector2(velocity.x, velocity.z).length()
	if _locomotion != null:
		_locomotion.update_locomotion(delta, planar_speed, has_intent, wants_run, _ground.grounded, velocity.y, landing_kind, wants_sprint)
	if _model_pivot != null:
		_model_pivot.UpdateAutoLookTargets()

	var new_state := _compute_state(_ground.grounded)
	if new_state != _current_state:
		_current_state = new_state
		state_changed.emit(_current_state)
	if collect_timing_diagnostics:
		_last_physics_usec = maxi(0, Time.get_ticks_usec() - timing_start)
		_total_physics_usec += _last_physics_usec
		_max_physics_usec = maxi(_max_physics_usec, _last_physics_usec)
		_physics_timing_samples += 1


const KIND_NONE_FALLBACK: StringName = &"none"


func _sync_balance_signal() -> void:
	var current_balance := _balance.get_state_name()
	if current_balance != _last_balance_state:
		_last_balance_state = current_balance
		balance_state_changed.emit(current_balance)


func _try_step_up(pre_move_velocity: Vector3) -> bool:
	## Collision-validated grounded step assist. The capsule is first swept up by
	## step_height and forward over the riser; a downward ray confirms a walkable
	## top no higher than the configured step. The final origin translation is
	## only committed after all checks pass. Cost occurs only while a grounded
	## movement intent is blocked by a wall.
	if movement_config.step_height <= 0.001 or not is_on_floor():
		return false
	if _collision == null or not (_collision.shape is CapsuleShape3D):
		return false
	if _input_direction.length_squared() < 0.000001:
		return false
	var blocked_by_riser := false
	var floor_cos := cos(floor_max_angle)
	for i in get_slide_collision_count():
		var collision := get_slide_collision(i)
		if collision == null:
			continue
		var normal := collision.get_normal()
		if normal.y < floor_cos - 0.001 and normal.y > -0.5:
			blocked_by_riser = true
			break
	if not blocked_by_riser:
		return false
	var direction := Vector3(_input_direction.x, 0.0, _input_direction.z)
	if direction.length_squared() < 0.000001:
		return false
	direction = direction.normalized()
	var step_height := movement_config.step_height
	var up_motion := Vector3.UP * (step_height + 0.01)
	var start_xf := global_transform
	if test_move(start_xf, up_motion):
		return false
	var raised := start_xf.translated(up_motion)
	var forward_distance := maxf(_capsule_radius() + 0.04, movement_config.step_min_forward)
	var forward_motion := direction * forward_distance
	if test_move(raised, forward_motion):
		return false
	var stepped := raised.translated(forward_motion)
	var space := get_world_3d().direct_space_state
	if space == null:
		return false
	var ray_from := Vector3(stepped.origin.x, start_xf.origin.y + step_height + 0.03, stepped.origin.z)
	var ray_to := Vector3(ray_from.x, start_xf.origin.y - 0.05, ray_from.z)
	var ray_query := PhysicsRayQueryParameters3D.create(ray_from, ray_to, collision_mask)
	ray_query.exclude = [get_rid()]
	ray_query.collide_with_areas = false
	var hit := space.intersect_ray(ray_query)
	if hit.is_empty():
		return false
	var hit_normal: Vector3 = hit.get("normal", Vector3.UP)
	if hit_normal.dot(up_direction) < floor_cos:
		return false
	var hit_position: Vector3 = hit.get("position", ray_to)
	var ground_offset := _collision.position.y - (_collision.shape as CapsuleShape3D).height * 0.5
	var candidate_y := hit_position.y - ground_offset
	var rise := candidate_y - start_xf.origin.y
	if rise <= 0.02 or rise > step_height + 0.01:
		return false
	var candidate := Vector3(stepped.origin.x, candidate_y + 0.001, stepped.origin.z)
	if not _is_restricted_point(global_position) and _is_restricted_point(candidate):
		return false
	global_position = candidate
	apply_floor_snap()
	velocity.y = 0.0
	# Preserve the planar velocity that existed before move_and_slide stopped
	# against the riser; the step replaces that blocked portion of the move.
	velocity.x = pre_move_velocity.x
	velocity.z = pre_move_velocity.z
	_step_count += 1
	_last_step_height = rise
	stepped_up.emit(rise)
	return true


func _compute_state(grounded: bool) -> StringName:
	if _dash_timer > 0.0:
		return STATE_DASHING
	if not grounded:
		return STATE_AIRBORNE
	if _move_active and _move_throttle > 0.0 and Vector2(velocity.x, velocity.z).length() > 0.05:
		return STATE_MOVING
	return STATE_IDLE


func _rotate_visual_facing(delta: float) -> void:
	if _model_pivot == null:
		return
	var speed := movement_config.rotation_speed_degrees
	if speed <= 0.0:
		_model_pivot.rotation.y = wrapf(_target_yaw, -PI, PI)
		return
	var diff := wrapf(_target_yaw - _model_pivot.rotation.y, -PI, PI)
	var step := deg_to_rad(speed) * delta
	if absf(diff) <= step:
		_model_pivot.rotation.y = wrapf(_target_yaw, -PI, PI)
	else:
		_model_pivot.rotation.y = wrapf(_model_pivot.rotation.y + signf(diff) * step, -PI, PI)


func _set_facing_target_from_direction(direction: Vector3) -> void:
	if direction.length_squared() < 0.000001:
		return
	_target_yaw = atan2(direction.x, direction.z) + deg_to_rad(_visual_yaw_offset_degrees)


func _update_follow_target() -> void:
	if _follow_target == null:
		return
	if not is_instance_valid(_follow_target):
		_follow_target = null
		_clear_move_intent()
		return
	var to_target := _follow_target.global_position - global_position
	to_target.y = 0.0
	var distance := to_target.length()
	if distance <= _follow_stop_distance:
		_clear_move_intent()
		return
	_input_direction = to_target.normalized()
	_move_throttle = 1.0
	_move_speed = minf(movement_config.walk_speed, movement_config.run_speed)
	_move_gait = GAIT_WALK
	_move_active = true


func _update_move_to(delta: float) -> void:
	if not _move_to_active:
		return
	if not movement_config.can_move_to:
		_finish_move_to(CharacterCommandResult.blocked(&"move_to_disabled", "MoveTo capability was disabled; active MoveTo cancelled."))
		return
	if not movement_config.can_move:
		_finish_move_to(CharacterCommandResult.blocked(&"movement_disabled", "Movement capability was disabled; active MoveTo cancelled."))
		return
	var to_target := _move_to_target - global_position
	to_target.y = 0.0
	var distance := to_target.length()
	if distance <= movement_config.move_to_arrival_radius:
		_finish_move_to(CharacterCommandResult.accepted(&"arrived", "MoveTo reached its destination.", {"target": _move_to_target}))
		return
	_move_to_elapsed += delta
	if _move_to_elapsed >= movement_config.move_to_timeout:
		_finish_move_to(CharacterCommandResult.blocked(&"timeout", "MoveTo did not reach its destination within %.1f s." % movement_config.move_to_timeout, {"target": _move_to_target, "remaining_distance": distance}))
		return
	_input_direction = to_target / distance
	_move_throttle = 1.0
	_move_speed = minf(_move_speed, movement_config.run_speed)
	_move_gait = GAIT_RUN if _move_speed > movement_config.walk_speed * 1.05 else GAIT_WALK
	_move_active = true


func _check_move_to_progress(_delta: float) -> void:
	if not _move_to_active:
		return
	var planar := _move_to_target - global_position
	planar.y = 0.0
	if planar.length() <= movement_config.move_to_arrival_radius:
		_finish_move_to(CharacterCommandResult.accepted(&"arrived", "MoveTo reached its destination.", {"target": _move_to_target}))


func _finish_move_to(result: CharacterCommandResult) -> void:
	var was_active := _move_to_active
	_move_to_active = false
	_clear_move_intent()
	_last_move_to_result = result
	_record_result(result, true)
	if was_active:
		move_to_finished.emit(result)


func _clear_move_intent() -> void:
	_move_active = false
	_move_throttle = 0.0
	_input_direction = Vector3.ZERO
	_move_gait = GAIT_WALK


func _cancel_move_to_if_any(reason: StringName, message: String) -> void:
	if not _move_to_active:
		return
	_finish_move_to(CharacterCommandResult.blocked(reason, message))


# ---------------------------------------------------------------------------
# Public movement API
# ---------------------------------------------------------------------------

func Move(direction: Vector3, speed: float = -1.0) -> CharacterCommandResult:
	## Planar world-space movement request. Direction's planar length is analog
	## throttle (clamped to 1); speed is m/s (default walk speed; capped at run).
	if not movement_config.can_move:
		return _finish(CharacterCommandResult.unsupported(&"movement_disabled", "Movement is disabled in this configuration."))
	if not direction.is_finite():
		return _finish(CharacterCommandResult.blocked(&"invalid_direction", "Move direction must be finite."))
	if not is_finite(speed):
		return _finish(CharacterCommandResult.blocked(&"invalid_speed", "Move speed must be finite."))
	var planar := Vector3(direction.x, 0.0, direction.z)
	if planar.length() < 0.000001:
		return _finish(CharacterCommandResult.blocked(&"invalid_direction", "Move direction must have a non-zero horizontal component."))
	if is_equal_approx(speed, -1.0):
		speed = movement_config.walk_speed
	if speed < 0.0:
		return _finish(CharacterCommandResult.blocked(&"invalid_speed", "Move speed must not be negative."))
	var gait := GAIT_RUN if speed > movement_config.walk_speed * 1.05 else GAIT_WALK
	return _request_move(direction, speed, gait, 1.0, movement_config.run_speed, false)


func MoveWithGait(direction: Vector3, gait: StringName = GAIT_WALK, throttle: float = 1.0) -> CharacterCommandResult:
	## Gait-aware movement request used by input adapters. Unlike Move(), which
	## keeps its historical run-speed cap, this supports walk, run and sprint
	## speeds from the movement config. Direction carries screen/world direction;
	## throttle [0, 1] is the shared analog magnitude.
	if not movement_config.can_move:
		return _finish(CharacterCommandResult.unsupported(&"movement_disabled", "Movement is disabled in this configuration."))
	if not direction.is_finite():
		return _finish(CharacterCommandResult.blocked(&"invalid_direction", "Move direction must be finite."))
	if not is_finite(throttle):
		return _finish(CharacterCommandResult.blocked(&"invalid_throttle", "Move throttle must be finite."))
	if throttle <= 0.0:
		return _finish(CharacterCommandResult.blocked(&"invalid_throttle", "Move throttle must be greater than zero."))
	if gait != GAIT_WALK and gait != GAIT_RUN and gait != GAIT_SPRINT:
		return _finish(CharacterCommandResult.blocked(&"invalid_gait", "Gait must be 'walk', 'run' or 'sprint'.", {"gait": String(gait)}))
	var clamped_throttle := clampf(throttle, 0.0, 1.0)
	var speed := movement_config.speed_for_gait(gait)
	return _request_move(direction, speed, gait, clamped_throttle, speed, clamped_throttle != throttle)


func _request_move(direction: Vector3, speed: float, gait: StringName, throttle_scale: float, max_move_speed: float, throttle_was_clamped: bool) -> CharacterCommandResult:
	var planar := Vector3(direction.x, 0.0, direction.z)
	var magnitude := planar.length()
	if magnitude < 0.000001:
		return _finish(CharacterCommandResult.blocked(&"invalid_direction", "Move direction must have a non-zero horizontal component."))
	var status := CharacterCommandResult.accepted(&"move", "Movement intent updated.")
	if throttle_was_clamped:
		status = CharacterCommandResult.clamped(&"throttle_clamped", "Move throttle clamped to [0, 1].", {"throttle": throttle_scale})
	if magnitude > 1.0 and status.status == CharacterCommandResult.Status.ACCEPTED:
		status = CharacterCommandResult.clamped(&"direction_clamped", "Move direction magnitude clamped to 1.", {"throttle": 1.0})
	planar = planar / magnitude
	var throttle := minf(magnitude, 1.0) * throttle_scale
	if throttle <= 0.000001:
		return _finish(CharacterCommandResult.blocked(&"invalid_throttle", "Move throttle must be greater than zero."))
	if speed > max_move_speed:
		speed = max_move_speed
		if status.status == CharacterCommandResult.Status.ACCEPTED:
			status = CharacterCommandResult.clamped(&"speed_limited", "Move speed capped at %.2f m/s." % max_move_speed, {"speed": speed})
	# Restricted-zone look-ahead. Leaving a zone remains possible.
	var probe := maxf(0.35, _capsule_radius() * 1.15)
	var next_point := global_position + planar * probe
	if not _is_restricted_point(global_position) and _is_restricted_point(next_point):
		return _finish(CharacterCommandResult.blocked(&"restricted_zone", "Movement into a restricted zone was blocked.", {"point": next_point}))
	_follow_target = null
	_cancel_move_to_if_any(&"overridden", "MoveTo was overridden by Move().")
	_input_direction = planar
	_move_throttle = throttle
	_move_speed = speed
	_move_gait = gait
	_move_active = speed > 0.0 and throttle > 0.0
	if movement_config.face_movement_direction:
		_set_facing_target_from_direction(planar)
	status.context = {"direction": planar, "speed": speed, "throttle": throttle, "gait": String(gait)}
	return _finish(status)


func Stop() -> CharacterCommandResult:
	## Clears movement/follow intent and cancels an active MoveTo. Deceleration
	## is performed by physics acceleration limits.
	_follow_target = null
	_clear_move_intent()
	_cancel_move_to_if_any(&"cancelled", "MoveTo was cancelled by Stop().")
	return _finish(CharacterCommandResult.accepted(&"stopped", "Movement intent cleared."))


func Face(direction: Vector3) -> CharacterCommandResult:
	## Turns only the visual pivot toward a planar direction. Never writes the
	## camera or the physics body. Current facing continues to be overridden by
	## movement while face_movement_direction is enabled.
	if not direction.is_finite():
		return _finish(CharacterCommandResult.blocked(&"invalid_direction", "Face direction must be finite."))
	var planar := Vector3(direction.x, 0.0, direction.z)
	if planar.length() < 0.000001:
		return _finish(CharacterCommandResult.blocked(&"invalid_direction", "Face direction needs a horizontal component."))
	_target_yaw = atan2(planar.x, planar.z) + deg_to_rad(_visual_yaw_offset_degrees)
	return _finish(CharacterCommandResult.accepted(&"facing_set", "Visual facing target updated.", {"yaw_degrees": rad_to_deg(wrapf(_target_yaw - deg_to_rad(_visual_yaw_offset_degrees), -PI, PI))}))


func get_facing_yaw_degrees() -> float:
	## Logical facing yaw with any definition visual orientation offset removed.
	return rad_to_deg(wrapf(_target_yaw - deg_to_rad(_visual_yaw_offset_degrees), -PI, PI))


func Jump() -> CharacterCommandResult:
	if not movement_config.can_jump:
		return _finish(CharacterCommandResult.unsupported(&"jump_disabled", "Jump is disabled in this configuration."))
	if _airborne_from_jump or (not is_on_floor() and _coyote_timer <= 0.0):
		return _finish(CharacterCommandResult.blocked(&"not_grounded", "Jump requires a floor contact or active coyote time."))
	# Ceiling probe via shape sweep so low ceilings reject without moving.
	var probe_height := minf(0.25, movement_config.jump_height * 0.5)
	if test_move(global_transform, Vector3.UP * probe_height):
		return _finish(CharacterCommandResult.blocked(&"ceiling_blocked", "Not enough headroom to jump."))
	var launch := sqrt(2.0 * movement_config.gravity * movement_config.jump_height)
	velocity.y = launch
	_dash_timer = 0.0
	_coyote_timer = 0.0
	_ground.mark_airborne()
	_was_on_floor = false
	_airborne_from_jump = true
	_balance.begin_airborne()
	_sync_balance_signal()
	if _locomotion != null:
		var jump_planar := Vector2(velocity.x, velocity.z)
		var jump_has_intent := _move_active and _move_throttle > 0.0 and movement_config.can_move
		var jump_wants_run := jump_has_intent and (_move_gait == GAIT_RUN or _move_gait == GAIT_SPRINT \
			or (_move_gait != GAIT_WALK and _move_speed > movement_config.walk_speed * 1.05))
		var jump_wants_sprint := jump_has_intent and _move_gait == GAIT_SPRINT and _move_speed > movement_config.run_speed * 1.05
		# Start the procedural lifecycle immediately (no waiting for the next
		# physics tick) so takeoff is visually synchronized with velocity.y.
		_locomotion.notify_jump(launch, movement_config.jump_height, jump_planar.length(), jump_has_intent, jump_wants_run, jump_wants_sprint)
	jumped.emit()
	return _finish(CharacterCommandResult.accepted(&"jumped", "Jump launched.", {"launch_speed": launch, "height": movement_config.jump_height}))


func Dash(direction: Vector3 = Vector3.ZERO) -> CharacterCommandResult:
	## Short burst at dash_speed for dash_duration. World direction defaults to
	## current movement intent, then MoveTo direction, then current facing.
	if not movement_config.can_dash:
		return _finish(CharacterCommandResult.unsupported(&"dash_disabled", "Dash is disabled in this configuration."))
	if not direction.is_finite():
		return _finish(CharacterCommandResult.blocked(&"invalid_direction", "Dash direction must be finite."))
	if _dash_timer > 0.0:
		return _finish(CharacterCommandResult.blocked(&"dash_in_progress", "A dash is already in progress.", {"remaining": _dash_timer}))
	if _dash_cooldown_timer > 0.0:
		return _finish(CharacterCommandResult.blocked(&"dash_cooldown", "Dash is cooling down for another %.2f s." % _dash_cooldown_timer, {"remaining": _dash_cooldown_timer}))
	var planar := Vector3(direction.x, 0.0, direction.z)
	if planar.length_squared() < 0.000001:
		if _move_active and _input_direction.length_squared() > 0.000001:
			planar = _input_direction
		elif _move_to_active:
			planar = _move_to_target - global_position
			planar.y = 0.0
		else:
			var basis := _model_pivot.global_transform.basis if _model_pivot != null else global_transform.basis
			planar = Vector3(basis.z.x, 0.0, basis.z.z)
	if planar.length_squared() < 0.000001:
		return _finish(CharacterCommandResult.blocked(&"invalid_direction", "Dash needs a planar direction."))
	planar = planar.normalized()
	var probe := maxf(0.4, _capsule_radius() * 1.4)
	if not _is_restricted_point(global_position):
		if _is_restricted_point(global_position + planar * probe):
			return _finish(CharacterCommandResult.blocked(&"restricted_zone", "Dash into a restricted zone was blocked."))
		# A dash covers dash_speed * dash_duration; reject up-front if any point
		# of the travel segment lies inside a restricted area.
		var dash_travel := movement_config.dash_speed * movement_config.dash_duration
		var samples := maxi(1, ceili(dash_travel / 0.25))
		for i in range(1, samples + 1):
			var sample := global_position + planar * (dash_travel * float(i) / float(samples))
			if _is_restricted_point(sample):
				return _finish(CharacterCommandResult.blocked(&"restricted_zone", "Dash into a restricted zone was blocked.", {"point": sample}))
	_cancel_move_to_if_any(&"overridden", "MoveTo was overridden by Dash().")
	_follow_target = null
	_dash_direction = planar
	_dash_timer = movement_config.dash_duration
	_dash_cooldown_timer = movement_config.dash_cooldown
	_set_facing_target_from_direction(planar)
	dash_started.emit(planar)
	return _finish(CharacterCommandResult.accepted(&"dash_started", "Dash started.", {"direction": planar, "speed": movement_config.dash_speed, "duration": movement_config.dash_duration}))


func MoveTo(target_position: Vector3, speed: float = -1.0) -> CharacterCommandResult:
	## Limited local straight-line movement. Not navigation-mesh pathfinding:
	## bounded by move_to_max_distance, horizontal obstruction rays, height
	## delta, restricted-zone sampling and a timeout. Arrival/timeout/override is
	## reported through move_to_finished(result).
	if not movement_config.can_move_to:
		return _finish(CharacterCommandResult.unsupported(&"move_to_disabled", "MoveTo is disabled in this configuration."))
	if not target_position.is_finite():
		return _finish(CharacterCommandResult.blocked(&"invalid_target", "MoveTo target must be finite."))
	if not is_finite(speed):
		return _finish(CharacterCommandResult.blocked(&"invalid_speed", "MoveTo speed must be finite."))
	if is_equal_approx(speed, -1.0):
		speed = movement_config.walk_speed
	if speed < 0.0:
		return _finish(CharacterCommandResult.blocked(&"invalid_speed", "MoveTo speed must not be negative."))
	var status := CharacterCommandResult.accepted(&"moving_to", "MoveTo accepted.")
	if speed > movement_config.run_speed:
		speed = movement_config.run_speed
		status = CharacterCommandResult.clamped(&"speed_limited", "MoveTo speed capped at run speed.", {"speed": speed})
	var height_delta := target_position.y - global_position.y
	if absf(height_delta) > movement_config.move_to_max_height_delta:
		return _finish(CharacterCommandResult.blocked(&"target_height_unreachable", "MoveTo target height differs by %.2f m (limit %.2f m)." % [height_delta, movement_config.move_to_max_height_delta], {"height_delta": height_delta}))
	if _is_restricted_point(target_position):
		return _finish(CharacterCommandResult.blocked(&"restricted_zone", "MoveTo target is inside a restricted zone.", {"target": target_position}))
	var planar_delta := Vector3(target_position.x - global_position.x, 0.0, target_position.z - global_position.z)
	var distance := planar_delta.length()
	if distance <= movement_config.move_to_arrival_radius:
		_follow_target = null
		_move_to_active = false
		_clear_move_intent()
		var arrived := CharacterCommandResult.accepted(&"arrived", "Already at the requested target.")
		_last_move_to_result = arrived
		move_to_finished.emit(arrived)
		return _finish(arrived)
	var planned := target_position
	if distance > movement_config.move_to_max_distance:
		planned = global_position + planar_delta / distance * movement_config.move_to_max_distance
		planned.y = target_position.y
		if status.status == CharacterCommandResult.Status.ACCEPTED:
			status = CharacterCommandResult.clamped(&"target_clamped_distance", "MoveTo target clamped to %.2f m local range." % movement_config.move_to_max_distance, {"target": planned, "original_target": target_position})
	# Restricted-zone sampling along the straight path.
	var sample_count := int(ceil(minf(distance, movement_config.move_to_max_distance) / 0.5))
	for i in range(1, maxi(sample_count, 1) + 1):
		var t := float(i) / float(maxi(sample_count, 1))
		var sample := global_position.lerp(planned, t)
		if _is_restricted_point(sample):
			return _finish(CharacterCommandResult.blocked(&"restricted_zone", "MoveTo path crosses a restricted zone.", {"point": sample}))
	var obstruction := _path_obstruction(planned)
	if obstruction != null:
		return _finish(CharacterCommandResult.blocked(&"path_obstructed", "MoveTo path is obstructed by '%s'." % obstruction.name, {"collider": obstruction}))
	_follow_target = null
	_move_to_active = true
	_move_to_target = planned
	_move_to_elapsed = 0.0
	_input_direction = Vector3(planned.x - global_position.x, 0.0, planned.z - global_position.z).normalized()
	_move_throttle = 1.0
	_move_speed = speed
	_move_gait = GAIT_RUN if speed > movement_config.walk_speed * 1.05 else GAIT_WALK
	_move_active = true
	if movement_config.face_movement_direction:
		_set_facing_target_from_direction(_input_direction)
	status.context = {"target": planned, "speed": speed, "distance": global_position.distance_to(planned)}
	return _finish(status)


func Follow(target: Node3D, stop_distance: float = -1.0) -> CharacterCommandResult:
	## Optional local follow: continuously walks toward a target until within
	## stop_distance. Obstacles are resolved by ordinary collision sliding; it
	## is not navigation-mesh pathfinding.
	if not movement_config.can_follow:
		return _finish(CharacterCommandResult.unsupported(&"follow_disabled", "Follow is disabled in this configuration."))
	if target == null or not is_instance_valid(target):
		return _finish(CharacterCommandResult.blocked(&"invalid_target", "Follow requires a valid Node3D target."))
	if not is_finite(stop_distance):
		return _finish(CharacterCommandResult.blocked(&"invalid_distance", "Follow stop distance must be finite."))
	if is_equal_approx(stop_distance, -1.0):
		stop_distance = movement_config.follow_stop_distance
	if stop_distance < 0.0:
		return _finish(CharacterCommandResult.blocked(&"invalid_distance", "Follow stop distance must not be negative."))
	_cancel_move_to_if_any(&"overridden", "MoveTo was overridden by Follow().")
	_follow_target = target
	_follow_stop_distance = stop_distance
	follow_target_changed.emit(target)
	return _finish(CharacterCommandResult.accepted(&"following", "Following target.", {"target_name": String(target.name), "stop_distance": stop_distance}))


func Climb(_direction: Vector3 = Vector3.ZERO, _height: float = 1.0) -> CharacterCommandResult:
	## Optional interface, intentionally not implemented for this character.
	return _finish(CharacterCommandResult.unsupported(&"climb_not_implemented", "Climb is not implemented for this character foundation.", {"can_climb": movement_config.can_climb}))


func RequestAction(action_id: StringName, parameters: Dictionary = {}, requester: StringName = &"api") -> CharacterCommandResult:
	## High-level Action SDK request: intent -> validation -> physical
	## execution -> animation presentation -> observed outcome. Returns the
	## validation/start result; follow the instance returned in context for
	## terminal completion/failure/interruption (and runtime signals).
	return get_action_runtime().submit(action_id, parameters, requester)


func CancelAction() -> CharacterCommandResult:
	## Cancels the active action when the action policy allows it. Teleport and
	## character deactivation force interruption regardless of this policy.
	return get_action_runtime().cancel_active_action()


func InterruptActions(reason: StringName, message: String = "", context: Dictionary = {}) -> CharacterCommandResult:
	return get_action_runtime().force_interrupt_active(reason, message, context)


func get_action_runtime() -> CharacterActionRuntime:
	return _ensure_action_runtime()


func TeleportTo(target_position: Vector3, yaw_degrees: float = NAN) -> CharacterCommandResult:
	## Administrative reset used by the playground's safe spawn. Not part of
	## normal movement; checks finite input and clears all active motion.
	if not target_position.is_finite():
		return _finish(CharacterCommandResult.blocked(&"invalid_target", "Teleport position must be finite."))
	if not is_nan(yaw_degrees) and not is_finite(yaw_degrees):
		return _finish(CharacterCommandResult.blocked(&"invalid_yaw", "Teleport yaw must be finite or omitted."))
	if _action_runtime != null and is_instance_valid(_action_runtime):
		_action_runtime.force_interrupt_active(&"teleported", "Action interrupted by TeleportTo().", {"target": target_position})
	_cancel_move_to_if_any(&"cancelled", "MoveTo was cancelled by TeleportTo().")
	_follow_target = null
	_clear_move_intent()
	_dash_timer = 0.0
	_dash_direction = Vector3.ZERO
	_dash_cooldown_timer = 0.0
	velocity = Vector3.ZERO
	global_position = target_position
	_was_on_floor = false
	_airborne_from_jump = false
	_coyote_timer = 0.0
	_ground.reset(false, target_position)
	_balance.reset()
	_sync_balance_signal()
	_last_landing = {}
	if is_finite(yaw_degrees):
		_target_yaw = deg_to_rad(yaw_degrees) + deg_to_rad(_visual_yaw_offset_degrees)
		if _model_pivot != null:
			_model_pivot.rotation.y = wrapf(_target_yaw, -PI, PI)
	else:
		_target_yaw = _model_pivot.rotation.y if _model_pivot != null else 0.0
	if _locomotion != null:
		_locomotion.force_idle()
	reset_physics_interpolation()
	return _finish(CharacterCommandResult.accepted(&"teleported", "Character reset to the requested safe point.", {"target": target_position}))


# ---------------------------------------------------------------------------
# Configuration / appearance integration
# ---------------------------------------------------------------------------

func ApplyMovementConfig(new_config: CharacterMovementConfig) -> CharacterCommandResult:
	if new_config == null:
		return _finish(CharacterCommandResult.blocked(&"invalid_config", "Movement config cannot be null."))
	movement_config = new_config.sanitized_copy()
	_apply_config_properties()
	if not movement_config.can_move:
		_clear_move_intent()
		_cancel_move_to_if_any(&"movement_disabled", "MoveTo cancelled because movement was disabled.")
	elif not movement_config.can_move_to:
		_cancel_move_to_if_any(&"move_to_disabled", "MoveTo cancelled because its capability was disabled.")
	if not movement_config.can_dash:
		_dash_timer = 0.0
	return _finish(CharacterCommandResult.accepted(&"config_applied", "Movement configuration applied."))


func ApplyBodyVisualAdjustments(height_scale: float, width_scale: float, leg_extension: float) -> CharacterCommandResult:
	## Keeps the capsule (physical body) synchronized with the rig's committed
	## shared-skeleton body parameters. The CharacterBody origin stays at ground
	## level; capsule center rises by half the new total height. Visual offset
	## for leg length is owned by AppearanceManager on ModelPivot.
	if not is_finite(height_scale) or not is_finite(width_scale) or not is_finite(leg_extension):
		return CharacterCommandResult.blocked(&"invalid_body_scale", "Body scale inputs must be finite.")
	var h := clampf(height_scale, 0.8, 1.25)
	var w := clampf(width_scale, 0.8, 1.25)
	var ext := clampf(leg_extension, -0.12, 0.2)
	_character_height = clampf(_base_capsule_height * h + ext, 1.2, 2.4)
	if _collision != null and _collision.shape is CapsuleShape3D:
		var capsule := _collision.shape as CapsuleShape3D
		capsule.height = _character_height
		capsule.radius = clampf(_base_capsule_radius * w, 0.18, 0.6)
		_collision.position.y = _character_height * 0.5
	if _camera_rig != null:
		var follow_ratio := 0.78
		if _definition != null and _definition.height_m > 0.0:
			follow_ratio = _definition.camera_follow_height / _definition.height_m
		_camera_rig.SetFollowTargetHeight(_character_height * follow_ratio)
	var status := CharacterCommandResult.accepted(&"body_adjusted", "Collision capsule synchronized.", {"height": _character_height, "radius": _capsule_radius()})
	if not is_equal_approx(height_scale, h) or not is_equal_approx(width_scale, w) or not is_equal_approx(leg_extension, ext):
		status.status = CharacterCommandResult.Status.CLAMPED
		status.reason = &"body_scale_clamped"
	return status


# ---------------------------------------------------------------------------
# Queries and helpers
# ---------------------------------------------------------------------------

func get_horizontal_speed() -> float:
	return Vector2(velocity.x, velocity.z).length()


func get_state_name() -> StringName:
	return _current_state


func get_last_result() -> CharacterCommandResult:
	return _last_result


func get_last_move_to_result() -> CharacterCommandResult:
	return _last_move_to_result


func get_recent_results() -> Array[Dictionary]:
	return _recent_results.duplicate(true)


func get_rejected_results() -> Array[Dictionary]:
	return _rejected_results.duplicate(true)


func is_move_to_active() -> bool:
	return _move_to_active


func get_move_to_target() -> Vector3:
	return _move_to_target


func get_dash_cooldown_remaining() -> float:
	return _dash_cooldown_timer


func is_dashing() -> bool:
	return _dash_timer > 0.0


func get_character_height() -> float:
	return _character_height


func get_character_definition() -> CharacterDefinition:
	return _definition


func get_timing_diagnostics() -> Dictionary:
	return {
		"enabled": collect_timing_diagnostics,
		"last_physics_usec": _last_physics_usec,
		"avg_physics_usec": float(_total_physics_usec) / float(maxi(_physics_timing_samples, 1)),
		"max_physics_usec": _max_physics_usec,
		"samples": _physics_timing_samples,
		"fps": Engine.get_frames_per_second(),
	}


func reset_timing_diagnostics() -> void:
	_last_physics_usec = 0
	_total_physics_usec = 0
	_max_physics_usec = 0
	_physics_timing_samples = 0


func get_definition_diagnostics() -> Dictionary:
	return {
		"controller_definition": _definition.describe() if _definition != null else {},
		"capsule_height": _character_height,
		"capsule_radius": _capsule_radius(),
		"movement_walk_speed": movement_config.walk_speed if movement_config != null else 0.0,
		"movement_run_speed": movement_config.run_speed if movement_config != null else 0.0,
		"movement_sprint_speed": movement_config.sprint_speed if movement_config != null else 0.0,
		"step_height": movement_config.step_height if movement_config != null else 0.0,
		"rig": _model_pivot.get_definition_diagnostics() if _model_pivot != null else {},
		"animation": _locomotion.get_diagnostics() if _locomotion != null else {},
	}


func get_gait_name() -> StringName:
	if _current_state == STATE_DASHING:
		return &"dash"
	if _current_state == STATE_AIRBORNE:
		return &"airborne"
	if _move_active and _move_throttle > 0.0 and movement_config.can_move:
		if _move_gait == GAIT_SPRINT and _move_speed > movement_config.run_speed * 1.05:
			return GAIT_SPRINT
		if _move_gait == GAIT_RUN or _move_speed > movement_config.walk_speed * 1.05:
			return GAIT_RUN
		return GAIT_WALK
	if get_horizontal_speed() > 0.05:
		return &"decelerating"
	return &"idle"


func get_ground_contact() -> CharacterGroundContact:
	return _ground


func get_balance_controller() -> CharacterBalanceController:
	return _balance


func get_last_landing() -> Dictionary:
	return _last_landing.duplicate(true)


func is_grounded() -> bool:
	return _ground.grounded


func get_step_up_count() -> int:
	return _step_count


func get_last_step_height() -> float:
	return _last_step_height


func get_physical_snapshot() -> Dictionary:
	## Optional diagnostics/telemetry snapshot. Not called in the physics hot
	## path; allocating the dictionary here is intentional and bounded.
	var rig_diagnostics: Dictionary = _model_pivot.get_diagnostics_snapshot() if _model_pivot != null else {}
	return {
		"character_id": String(_definition.character_id) if _definition != null else "",
		"state": _current_state,
		"gait": get_gait_name(),
		"grounded": _ground.grounded,
		"just_landed": _ground.just_landed,
		"floor_normal": _ground.floor_normal,
		"slope_degrees": _ground.slope_degrees,
		"air_time": _ground.air_time,
		"impact_speed": _ground.last_impact_speed,
		"contact_position": _ground.contact_position,
		"horizontal_speed": get_horizontal_speed(),
		"vertical_speed": velocity.y,
		"move_intent": _move_active,
		"move_gait": _move_gait,
		"move_throttle": _move_throttle,
		"landing_kind": _last_landing.get("kind", &"none"),
		"landing_reason": _last_landing.get("reason", ""),
		"balance_state": _balance.get_state_name(),
		"balance_control_scale": _balance.get_control_scale(),
		"balance_compression": _balance.get_compression(),
		"recovery_remaining": _balance.get_recovery_remaining(),
		"step_up_count": _step_count,
		"last_step_height": _last_step_height,
		"coyote_remaining": _coyote_timer,
		"collision_shape": {
			"type": "capsule",
			"height": _character_height,
			"radius": _capsule_radius(),
			"center_y": _collision.position.y if _collision != null else 0.0,
		},
		"orientation": rig_diagnostics.get("orientation", {}),
		"feet": rig_diagnostics.get("feet", {}),
		"joint_violations": rig_diagnostics.get("joint_violations", {}),
		"total_joint_clamps": int(rig_diagnostics.get("total_joint_clamps", 0)),
		"animation": _locomotion.get_diagnostics() if _locomotion != null else {},
		"timing": get_timing_diagnostics(),
	}


func get_model_pivot() -> CharacterRig:
	return _model_pivot


func get_camera_rig() -> OrbitCameraRig:
	return _camera_rig


func get_locomotion() -> LocomotionAnimator:
	return _locomotion


func _capsule_radius() -> float:
	if _collision != null and _collision.shape is CapsuleShape3D:
		return (_collision.shape as CapsuleShape3D).radius
	return _base_capsule_radius


func _enforce_restricted_zone(delta: float) -> bool:
	## Continuous guard for held movement intents: Move()/MoveTo() also check
	## ahead, but physics must independently prevent crossing a zone boundary
	## after an accepted request. Leaving a zone is always allowed.
	var horizontal := Vector3(velocity.x, 0.0, velocity.z)
	if horizontal.length_squared() < 0.000001:
		return false
	if _is_restricted_point(global_position):
		return false
	var direction := horizontal.normalized()
	var probe := global_position + horizontal * maxf(delta, 0.0) + direction * maxf(_capsule_radius() * 0.9, 0.2)
	if not _is_restricted_point(probe):
		return false
	velocity.x = 0.0
	velocity.z = 0.0
	if _dash_timer > 0.0:
		_dash_timer = 0.0
	var was_move_to := _move_to_active
	_follow_target = null
	var blocked_result := CharacterCommandResult.blocked(&"restricted_zone", "Movement into a restricted zone was blocked.", {"point": probe})
	_last_result = blocked_result
	if was_move_to:
		_finish_move_to(blocked_result)
	else:
		_clear_move_intent()
		_record_result(blocked_result, false)
	return true


func _is_restricted_point(point: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	if space == null:
		return false
	var query := PhysicsPointQueryParameters3D.new()
	query.position = Vector3(point.x, global_position.y + 0.65, point.z)
	query.collision_mask = movement_config.restricted_collision_mask
	query.collide_with_areas = true
	query.collide_with_bodies = false
	query.exclude = [get_rid()]
	return not space.intersect_point(query, 1).is_empty()


func _path_obstruction(target: Vector3) -> Node:
	var space := get_world_3d().direct_space_state
	if space == null:
		return null
	for height_offset in [0.45, 1.15]:
		var from: Vector3 = global_position + Vector3.UP * float(height_offset)
		var to: Vector3 = target + Vector3.UP * float(height_offset)
		var query := PhysicsRayQueryParameters3D.create(from, to, movement_config.world_collision_mask)
		query.exclude = [get_rid()]
		query.collide_with_areas = false
		var hit := space.intersect_ray(query)
		if not hit.is_empty():
			return hit.get("collider") as Node
	return null


func _finish(result: CharacterCommandResult) -> CharacterCommandResult:
	_last_result = result
	_record_result(result, false)
	return result


func _record_result(result: CharacterCommandResult, from_signal_only: bool) -> void:
	var entry := result.to_dict()
	entry["time_ms"] = Time.get_ticks_msec()
	_recent_results.append(entry)
	if _recent_results.size() > max_result_history:
		_recent_results.pop_front()
	if not result.is_ok():
		_rejected_results.append(entry)
		if _rejected_results.size() > max_result_history:
			_rejected_results.pop_front()
	if not from_signal_only:
		command_processed.emit(result)
		if not result.is_ok():
			command_rejected.emit(result)


func _emit_result(result: CharacterCommandResult) -> void:
	_last_result = result
	_record_result(result, false)
