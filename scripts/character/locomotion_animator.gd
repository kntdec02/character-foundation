class_name LocomotionAnimator
extends Node

## Drives mapped humanoid locomotion clips from controller state.
##
## Clips and cadence references come from CharacterDefinition when setup is
## given one. Missing optional clips are handled explicitly:
##  - Run/sprint without authored clips: reuse Walk with a bounded playback rate
##    (Rosalie's authored sanity set has no run/sprint clip).
##  - Airborne without an authored air clip: reuse Idle (documented fallback).
##  - Hard/unstable landings play a mapped landing clip when one exists;
##    ordinary walking/running landings continue the locomotion cycle directly.
##  - Dash: same locomotion layer as the current ground/air state; no clip.
## Footstep method tracks remain in authored Walk clips.

enum State { IDLE, START, MOVE, STOP, AIR, LAND }

signal state_changed(new_state: State, animation_name: StringName)
signal fallback_used(kind: StringName)

@export var idle_animation: StringName = &"Idle"
@export var walk_animation: StringName = &"Walk"
@export var start_animation: StringName = &"Walk_Start"
@export var stop_left_animation: StringName = &"Walk_Stop_Left"
@export var stop_right_animation: StringName = &"Walk_Stop_Right"
## Optional authored clips resolved from CharacterDefinition.animation_clips.
@export var run_animation: StringName = &""
@export var sprint_animation: StringName = &""
@export var air_animation: StringName = &""
@export var landing_animation: StringName = &""
## Speed at which the authored Walk cycle was authored (legacy controller).
@export var walk_reference_speed: float = 1.0
@export_range(0.5, 5.0, 0.05) var run_cycle_speed_scale: float = 2.15
@export_range(0.5, 6.0, 0.05) var sprint_cycle_speed_scale: float = 2.6
@export_range(0.2, 2.0, 0.05) var min_cycle_speed_scale: float = 0.65
## Moving landings above this speed resume the walk cycle directly instead of
## replaying the slow stationary Walk_Start clip.
@export_range(0.1, 3.0, 0.05) var landing_move_resume_speed: float = 1.15
## Momentum above this speed without move intent uses the authored stop clip
## after landing; slower landings settle directly to Idle.
@export_range(0.0, 2.0, 0.05) var landing_stop_threshold: float = 0.6
@export_range(0.0, 1.0, 0.01) var start_blend: float = 0.12
@export_range(0.0, 1.0, 0.01) var enter_move_blend: float = 0.12
@export_range(0.0, 1.0, 0.01) var stop_blend: float = 0.15
@export_range(0.0, 1.0, 0.01) var idle_blend: float = 0.2

var _animation_player: AnimationPlayer
var _state: State = State.IDLE
var _rig: CharacterRig
var _walk_start_length: float = 0.467
var _legacy_state_machine_removed: bool = false
var _cycle_speed_scale: float = 1.0
var _run_fallback_announced: bool = false
var _sprint_fallback_announced: bool = false
var _air_fallback_announced: bool = false
var _last_has_intent: bool = false
var _last_planar_speed: float = 0.0
var _last_grounded: bool = true
var _last_wants_run: bool = false
var _last_wants_sprint: bool = false
var _last_landing_kind: StringName = &"none"
var _move_clip: StringName = &""
var _run_clip_reference_speed: float = 2.6
var _sprint_clip_reference_speed: float = 3.8
var _definition_id: StringName = &""
var _walk_speed: float = 1.4
var _run_speed: float = 3.2
var _sprint_speed: float = 4.8
var _jump_animator: CharacterJumpAnimator
var _last_vertical_velocity: float = 0.0
var _jump_counter: int = 0
var _landing_authored_clip_active: bool = false
const AUTHORED_AIR_OVERLAY_SCALE: float = 0.65
const AUTHORED_LANDING_OVERLAY_SCALE: float = 0.0


func setup(rig: CharacterRig, definition: CharacterDefinition = null) -> CharacterCommandResult:
	if rig == null:
		return CharacterCommandResult.blocked(&"rig_missing", "LocomotionAnimator requires a CharacterRig.")
	_rig = rig
	_jump_animator = CharacterJumpAnimator.new()
	_landing_authored_clip_active = false
	_animation_player = rig.get_animation_player()
	if _animation_player == null:
		return CharacterCommandResult.blocked(&"animation_player_missing", "No AnimationPlayer exists on the rig.")
	if definition == null:
		definition = rig.get_definition()
	_apply_definition_mapping(definition)
	_move_clip = &""
	_walk_start_length = 0.467
	# The legacy AnimationStateMachine also listens to animation_finished and
	# would compete with this animator on the new controller. Remove only the
	# state-machine node from the instanced visuals; the packaged scene file is
	# untouched and remains usable by the legacy controller.
	var visuals := rig.get_visuals()
	if visuals != null:
		var legacy := visuals.get_node_or_null("AnimationStateMachine")
		if legacy != null:
			legacy.queue_free()
			_legacy_state_machine_removed = true
	if not _animation_player.animation_finished.is_connected(_on_animation_finished):
		_animation_player.animation_finished.connect(_on_animation_finished)
	if start_animation != &"" and _animation_player.has_animation(start_animation):
		_walk_start_length = _animation_player.get_animation(start_animation).length
	_state = State.IDLE
	_play(idle_animation, 0.0)
	return CharacterCommandResult.accepted(&"locomotion_ready", "Mapped clips resolved: %s." % ", ".join(PackedStringArray(_clip_report())))


func _apply_definition_mapping(definition: CharacterDefinition) -> void:
	if definition == null:
		return
	_definition_id = definition.character_id
	idle_animation = definition.get_animation_clip(&"idle", idle_animation)
	walk_animation = definition.get_animation_clip(&"walk", walk_animation)
	start_animation = definition.get_animation_clip(&"start", &"")
	stop_left_animation = definition.get_animation_clip(&"stop_left", &"")
	stop_right_animation = definition.get_animation_clip(&"stop_right", &"")
	run_animation = definition.get_animation_clip(&"run", &"")
	sprint_animation = definition.get_animation_clip(&"sprint", &"")
	air_animation = definition.get_animation_clip(&"air", &"")
	landing_animation = definition.get_animation_clip(&"landing", &"")
	walk_reference_speed = definition.walk_reference_speed
	_run_clip_reference_speed = definition.run_clip_reference_speed
	_sprint_clip_reference_speed = definition.sprint_clip_reference_speed
	run_cycle_speed_scale = definition.run_cycle_speed_scale
	sprint_cycle_speed_scale = definition.sprint_cycle_speed_scale
	min_cycle_speed_scale = definition.min_cycle_speed_scale
	if definition.movement_config != null:
		_walk_speed = maxf(0.1, definition.movement_config.walk_speed)
		_run_speed = maxf(_walk_speed, definition.movement_config.run_speed)
		_sprint_speed = maxf(_run_speed, definition.movement_config.sprint_speed)


func _clip_report() -> Array[String]:
	var names: Array[String] = []
	for n in [idle_animation, start_animation, walk_animation, stop_left_animation, stop_right_animation, run_animation, sprint_animation, air_animation, landing_animation]:
		if n != &"" and _animation_player != null and _animation_player.has_animation(n):
			names.append(String(n))
	return names


func update_locomotion(delta: float, planar_speed: float, has_move_intent: bool, wants_run: bool, grounded: bool, vertical_velocity: float, landing_kind: StringName = &"none", wants_sprint: bool = false) -> void:
	if _animation_player == null:
		return
	_last_has_intent = has_move_intent
	_last_planar_speed = planar_speed
	_last_grounded = grounded
	_last_wants_run = wants_run
	_last_wants_sprint = wants_sprint
	_last_landing_kind = landing_kind
	_last_vertical_velocity = vertical_velocity
	var current_gait := _classify_gait(planar_speed, has_move_intent, wants_run, wants_sprint)
	if _jump_animator != null:
		if not grounded and _jump_animator.is_landing():
			# Stepped off a ledge during landing recovery: cancel the ground
			# absorption and let _enter_air start a fresh airborne preparation.
			_jump_animator.force_idle()
		_jump_animator.update(delta, grounded, vertical_velocity, current_gait)
	if not grounded:
		if _state != State.AIR:
			_enter_air()
		_set_player_speed(1.0)
		_apply_jump_pose()
		return
	# Grounded after air. A landing with real horizontal momentum continues the
	# matching locomotion cycle; only a near-stationary start uses Walk_Start.
	if _state == State.AIR:
		_resume_after_landing(has_move_intent, planar_speed)
	if _state != State.LAND:
		match _state:
			State.IDLE:
				if has_move_intent and planar_speed > 0.04:
					_enter_start()
			State.START:
				if not has_move_intent:
					_enter_stop()
				elif planar_speed <= 0.04:
					_enter_idle(enter_move_blend)
			State.MOVE:
				if not has_move_intent:
					_enter_stop()
				elif planar_speed <= 0.04:
					# Blocked against a wall while intent is still held: never keep
					# walking in place or force a stop clip for zero momentum.
					_enter_idle(enter_move_blend)
				else:
					_update_move_clip(planar_speed, wants_run, wants_sprint)
			State.STOP:
				if has_move_intent and planar_speed > 0.04:
					_enter_start()
			State.AIR:
				pass
			State.LAND:
				pass
	_update_cycle_speed(planar_speed, wants_run, has_move_intent, wants_sprint)
	_apply_jump_pose()


func _classify_gait(horizontal_speed: float, has_move_intent: bool, wants_run: bool, wants_sprint: bool) -> StringName:
	if not has_move_intent or horizontal_speed < 0.15:
		return CharacterJumpAnimator.GAIT_STATIONARY
	if wants_sprint and horizontal_speed >= _walk_speed * 1.45:
		return CharacterJumpAnimator.GAIT_SPRINT
	if wants_run and horizontal_speed >= _walk_speed * 1.12:
		return CharacterJumpAnimator.GAIT_RUN
	if horizontal_speed >= _sprint_speed * 0.85:
		return CharacterJumpAnimator.GAIT_SPRINT
	if horizontal_speed >= _run_speed * 0.85:
		return CharacterJumpAnimator.GAIT_RUN
	return CharacterJumpAnimator.GAIT_WALK


func _pick_jump_lead_is_left() -> bool:
	var phase := 0.5
	if _move_clip != &"" and _animation_player != null and _animation_player.has_animation(_move_clip):
		var length := _animation_player.get_animation(_move_clip).length
		if length > 0.001 and _animation_player.current_animation == _move_clip:
			phase = fposmod(_animation_player.current_animation_position / length, 1.0)
			# Alternate with the authored stride half so the pose layer tracks the
			# leg that is already cycling; this repeats if a jump happens in the
			# same half stride, which is preferable to snapping sides mid-cycle.
			return phase < 0.5
	var lead_left := (_jump_counter % 2) == 0
	_jump_counter += 1
	return lead_left


func notify_jump(launch_speed: float, jump_height: float, horizontal_speed: float,
		has_move_intent: bool = true, wants_run: bool = false, wants_sprint: bool = false) -> void:
	if _jump_animator == null:
		_jump_animator = CharacterJumpAnimator.new()
	var gait := _classify_gait(horizontal_speed, has_move_intent, wants_run, wants_sprint)
	var lead_left := _pick_jump_lead_is_left()
	_landing_authored_clip_active = false
	_jump_animator.notify_jump(launch_speed, jump_height, horizontal_speed, gait, lead_left)
	_apply_jump_pose()


func _get_jump_pose_frame() -> Dictionary:
	if _jump_animator == null:
		return {}
	var authored_air := _has_authored_air_clip()
	var air_scale := AUTHORED_AIR_OVERLAY_SCALE if authored_air else 1.0
	# Keep the landing overlay amplitude continuous with the airborne overlay
	# when authored clips are present. Jumping from 0.65 to 1.0 at contact
	# caused a single-frame arm snap and guardrail speed clamp on Scout.
	var land_scale := air_scale
	if _landing_authored_clip_active:
		# Match the airborne overlay amplitude at contact, then fade smoothly to
		# zero while the authored landing clip's own absorption takes over.
		land_scale = AUTHORED_AIR_OVERLAY_SCALE
	var frame := _jump_animator.build_pose_frame(air_scale, land_scale)
	if _landing_authored_clip_active and bool(frame.get("active", false)):
		var root_fade := 1.0 - smoothstep(0.0, 0.12, _jump_animator.get_landing_elapsed())
		if root_fade < 0.999:
			var faded: Dictionary = {}
			var rotations: Dictionary = frame.get("rotations", {}) as Dictionary
			for role in rotations:
				var q: Quaternion = rotations[role]
				var scaled := Quaternion.IDENTITY.slerp(q, root_fade).normalized()
				if absf(scaled.dot(Quaternion.IDENTITY)) < 0.999999:
					faded[role] = scaled
			frame["rotations"] = faded
	return frame


func _apply_jump_pose() -> void:
	if _rig == null:
		return
	if _jump_animator == null or not _jump_animator.is_active():
		_rig.ClearProceduralJumpPose()
		return
	var frame := _get_jump_pose_frame()
	var rotations: Dictionary = frame.get("rotations", {}) as Dictionary
	_rig.SetProceduralJumpPose(rotations)


func get_jump_animator() -> CharacterJumpAnimator:
	return _jump_animator


func get_jump_diagnostics() -> Dictionary:
	if _jump_animator == null:
		return {"available": false}
	var diag := _jump_animator.get_diagnostics()
	diag["available"] = true
	diag["overlay_scale"] = AUTHORED_AIR_OVERLAY_SCALE if _has_authored_air_clip() else 1.0
	diag["overlay_bones"] = _rig.GetProceduralJumpPoseBones() if _rig != null else []
	return diag


func _resume_after_landing(has_move_intent: bool, planar_speed: float) -> void:
	if has_move_intent:
		if planar_speed > landing_move_resume_speed:
			_enter_move(enter_move_blend)
		else:
			_enter_start()
	elif planar_speed > landing_stop_threshold and _has_stop_clip():
		_enter_stop()
	else:
		_enter_idle(idle_blend)


func _has_stop_clip() -> bool:
	return _animation_player != null \
		and stop_left_animation != &"" and stop_right_animation != &"" \
		and (_animation_player.has_animation(stop_left_animation) or _animation_player.has_animation(stop_right_animation))


func _has_authored_run_clip() -> bool:
	return _animation_player != null and run_animation != &"" and _animation_player.has_animation(run_animation)


func _has_authored_sprint_clip() -> bool:
	return _animation_player != null and sprint_animation != &"" and _animation_player.has_animation(sprint_animation)


func _has_authored_air_clip() -> bool:
	return _animation_player != null and air_animation != &"" and _animation_player.has_animation(air_animation)


func _has_authored_landing_clip() -> bool:
	return _animation_player != null and landing_animation != &"" and _animation_player.has_animation(landing_animation)


func _desired_move_clip(planar_speed: float, wants_run: bool, wants_sprint: bool) -> StringName:
	var fast_threshold := walk_reference_speed * 1.35
	if wants_sprint and _has_authored_sprint_clip() and planar_speed > fast_threshold:
		return sprint_animation
	if wants_run and _has_authored_run_clip() and planar_speed > fast_threshold:
		return run_animation
	return walk_animation


func _update_move_clip(planar_speed: float, wants_run: bool, wants_sprint: bool) -> void:
	if _state != State.MOVE:
		return
	var desired := _desired_move_clip(planar_speed, wants_run, wants_sprint)
	if desired != _move_clip and _animation_player.has_animation(desired):
		_move_clip = desired
		_play(desired, enter_move_blend)


func notify_landed(impact_speed: float, landing_kind: StringName = &"") -> void:
	if _animation_player == null:
		return
	if landing_kind != &"":
		_last_landing_kind = landing_kind
	var effective_kind: StringName = landing_kind if landing_kind != &"" else _last_landing_kind
	var from_air := _state == State.AIR
	if _jump_animator == null:
		_jump_animator = CharacterJumpAnimator.new()
	_landing_authored_clip_active = from_air and (effective_kind == &"hard" or effective_kind == &"unstable") and _has_authored_landing_clip()
	var max_landing_duration := -1.0
	if _landing_authored_clip_active:
		var landing_len := _animation_player.get_animation(landing_animation).length
		# Finish procedural recovery inside the authored clip so clearing the
		# overlay never snaps a modified pose during the clip's crossfade out.
		max_landing_duration = landing_len * 0.85
	_jump_animator.notify_landed(impact_speed, effective_kind, -1.0, &"", max_landing_duration)
	_apply_jump_pose()
	if not from_air:
		return
	if impact_speed > 2.0:
		if _landing_authored_clip_active:
			_set_state(State.LAND)
			_play(landing_animation, 0.08)
			return
		if not _has_authored_landing_clip():
			fallback_used.emit(&"landing_no_clip")


func _enter_start() -> void:
	if start_animation != &"" and _animation_player.has_animation(start_animation):
		_set_state(State.START)
		_play(start_animation, start_blend)
	else:
		_enter_move()


func _enter_move(blend: float = -1.0) -> void:
	_move_clip = _desired_move_clip(_last_planar_speed, _last_wants_run, _last_wants_sprint)
	if _move_clip == &"" or not _animation_player.has_animation(_move_clip):
		_move_clip = walk_animation
	if _move_clip != &"" and _animation_player.has_animation(_move_clip):
		_set_state(State.MOVE)
		_play(_move_clip, enter_move_blend if blend < 0.0 else blend)
	else:
		_enter_idle(idle_blend)


func _enter_stop() -> void:
	var stop_clip := _choose_stop_clip()
	_move_clip = &""
	if _animation_player.has_animation(stop_clip):
		_set_state(State.STOP)
		_play(stop_clip, stop_blend)
	else:
		_enter_idle(stop_blend)


func _enter_idle(blend: float) -> void:
	_move_clip = &""
	_set_state(State.IDLE)
	_play(idle_animation, blend)


func _enter_air() -> void:
	_move_clip = &""
	_landing_authored_clip_active = false
	_set_state(State.AIR)
	if _jump_animator != null and not _jump_animator.is_active():
		# Falling or stepping off a ledge without Jump(): start from the descent
		# preparation pose so the character never floats in an idle silhouette.
		var gait := _classify_gait(_last_planar_speed, _last_has_intent, _last_wants_run, _last_wants_sprint)
		_jump_animator.notify_fall(_last_vertical_velocity, _last_planar_speed, gait, _pick_jump_lead_is_left())
	if _has_authored_air_clip():
		_play(air_animation, idle_blend)
	else:
		_play(idle_animation, idle_blend)
		if not _air_fallback_announced:
			_air_fallback_announced = true
			fallback_used.emit(&"airborne_idle_fallback")


func _choose_stop_clip() -> StringName:
	## Preserve the original phase-based left/right stop selection.
	var phase := 0.5
	if walk_animation != &"" and _animation_player.has_animation(walk_animation):
		var walk_len := _animation_player.get_animation(walk_animation).length
		if walk_len > 0.001 and _animation_player.current_animation == walk_animation:
			phase = fposmod(_animation_player.current_animation_position / walk_len, 1.0)
		elif walk_len > 0.001 and _state == State.START:
			phase = clampf(_animation_player.current_animation_position / _walk_start_length, 0.0, 1.0) if _walk_start_length > 0.001 else 0.5
	if phase > 0.2 and phase < 0.75:
		return stop_right_animation
	return stop_left_animation


func _set_player_speed(value: float) -> void:
	_cycle_speed_scale = clampf(value, min_cycle_speed_scale, sprint_cycle_speed_scale)
	if _animation_player != null:
		_animation_player.speed_scale = _cycle_speed_scale


func _update_cycle_speed(planar_speed: float, wants_run: bool, _has_move_intent: bool, wants_sprint: bool = false) -> void:
	if _state != State.MOVE:
		_set_player_speed(1.0)
		return
	if _move_clip == run_animation and _has_authored_run_clip():
		_set_player_speed(clampf(planar_speed / maxf(_run_clip_reference_speed, 0.1), 0.6, 1.6))
		return
	if _move_clip == sprint_animation and _has_authored_sprint_clip():
		_set_player_speed(clampf(planar_speed / maxf(_sprint_clip_reference_speed, 0.1), 0.6, 1.6))
		return
	var max_scale := sprint_cycle_speed_scale if wants_sprint else run_cycle_speed_scale
	var rate := planar_speed / maxf(walk_reference_speed, 0.01)
	rate = clampf(rate, min_cycle_speed_scale, max_scale)
	_set_player_speed(rate)
	if wants_run and planar_speed > walk_reference_speed * 1.35 and not _has_authored_run_clip() and not _run_fallback_announced:
		_run_fallback_announced = true
		fallback_used.emit(&"run_walk_speed_scale")
	if wants_sprint and planar_speed > walk_reference_speed * 3.6 and not _has_authored_sprint_clip() and not _sprint_fallback_announced:
		_sprint_fallback_announced = true
		fallback_used.emit(&"sprint_walk_speed_scale")


func _on_animation_finished(anim_name: StringName) -> void:
	if anim_name == start_animation and _state == State.START:
		if not _last_grounded:
			_enter_air()
		elif not _last_has_intent:
			if _last_planar_speed > landing_stop_threshold and _has_stop_clip():
				_enter_stop()
			else:
				_enter_idle(idle_blend)
		elif _last_planar_speed <= 0.04:
			_enter_idle(enter_move_blend)
		else:
			_enter_move()
	elif anim_name == stop_left_animation or anim_name == stop_right_animation:
		if _state == State.STOP:
			_enter_idle(idle_blend)
	elif anim_name == landing_animation and _state == State.LAND:
		_resume_after_landing(_last_has_intent, _last_planar_speed)


func _play(anim_name: StringName, blend: float) -> void:
	if _animation_player == null or not _animation_player.has_animation(anim_name):
		return
	# Repeated idle requests (spawn/teleport/safe reset in one frame) must not
	# restart the current clip before the mixer has processed a blend step.
	if _animation_player.current_animation == anim_name and _animation_player.is_playing():
		return
	_animation_player.play(anim_name, blend)


func _set_state(new_state: State) -> void:
	if new_state == _state:
		return
	_state = new_state
	state_changed.emit(_state, _animation_player.current_animation if _animation_player != null else &"")


func force_idle() -> void:
	_last_has_intent = false
	_last_planar_speed = 0.0
	_last_grounded = true
	_last_wants_run = false
	_last_wants_sprint = false
	_last_landing_kind = &"none"
	_last_vertical_velocity = 0.0
	_landing_authored_clip_active = false
	if _jump_animator != null:
		_jump_animator.force_idle()
	if _rig != null:
		_rig.ClearProceduralJumpPose(true)
	_enter_idle(0.1)
	_set_player_speed(1.0)


func get_state() -> State:
	return _state


func get_state_name() -> String:
	return State.keys()[_state]


func get_current_animation() -> StringName:
	return _animation_player.current_animation if _animation_player != null else &""


func get_cycle_speed_scale() -> float:
	return _cycle_speed_scale


func get_last_landing_kind() -> StringName:
	return _last_landing_kind


func was_legacy_state_machine_removed() -> bool:
	return _legacy_state_machine_removed


func has_authored_run_clip() -> bool:
	return _has_authored_run_clip()


func has_authored_sprint_clip() -> bool:
	return _has_authored_sprint_clip()


func has_authored_jump_clip() -> bool:
	return _has_authored_air_clip()


func get_diagnostics() -> Dictionary:
	return {
		"definition_id": String(_definition_id),
		"state": get_state_name(),
		"animation": String(get_current_animation()),
		"cycle_speed_scale": _cycle_speed_scale,
		"move_clip": String(_move_clip),
		"clips": {
			"idle": String(idle_animation), "walk": String(walk_animation),
			"start": String(start_animation), "stop_left": String(stop_left_animation),
			"stop_right": String(stop_right_animation), "run": String(run_animation),
			"sprint": String(sprint_animation), "air": String(air_animation),
			"landing": String(landing_animation),
		},
		"authored_run": _has_authored_run_clip(),
		"authored_sprint": _has_authored_sprint_clip(),
		"authored_air": _has_authored_air_clip(),
		"authored_landing": _has_authored_landing_clip(),
		"legacy_state_machine_removed": _legacy_state_machine_removed,
		"jump": get_jump_diagnostics(),
	}
