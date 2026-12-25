class_name LocomotionAnimator
extends Node

## Drives the authored Rosalie locomotion clips from controller state.
##
## Authored clips: Idle, Walk_Start, Walk, Walk_Stop_Left, Walk_Stop_Right.
## Missing clips are handled explicitly:
##  - Run/sprint: reuses Walk with a faster, bounded playback rate (derived
##    fallback; no authored run clip exists).
##  - Airborne (jump/fall): reuses Idle (derived fallback; no authored jump or
##    fall clip exists). Motion itself is implemented by CharacterController.
##  - Dash: same locomotion layer as the current ground/air state; no clip.
## Footstep method tracks remain in the authored Walk clips.

enum State { IDLE, START, MOVE, STOP, AIR }

signal state_changed(new_state: State, animation_name: StringName)
signal fallback_used(kind: StringName)

@export var idle_animation: StringName = &"Idle"
@export var walk_animation: StringName = &"Walk"
@export var start_animation: StringName = &"Walk_Start"
@export var stop_left_animation: StringName = &"Walk_Stop_Left"
@export var stop_right_animation: StringName = &"Walk_Stop_Right"
## Speed at which the authored Walk cycle was authored (legacy controller).
@export var walk_reference_speed: float = 1.0
@export_range(0.5, 5.0, 0.05) var run_cycle_speed_scale: float = 2.15
@export_range(0.2, 2.0, 0.05) var min_cycle_speed_scale: float = 0.65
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
var _air_fallback_announced: bool = false


func setup(rig: CharacterRig) -> CharacterCommandResult:
	if rig == null:
		return CharacterCommandResult.blocked(&"rig_missing", "LocomotionAnimator requires a CharacterRig.")
	_rig = rig
	_animation_player = rig.get_animation_player()
	if _animation_player == null:
		return CharacterCommandResult.blocked(&"animation_player_missing", "No AnimationPlayer exists on the rig.")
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
	if _animation_player.has_animation(start_animation):
		_walk_start_length = _animation_player.get_animation(start_animation).length
	_state = State.IDLE
	_play(idle_animation, 0.0)
	return CharacterCommandResult.accepted(&"locomotion_ready", "Authored clips resolved: %s." % ", ".join(PackedStringArray(_clip_report())))


func _clip_report() -> Array[String]:
	var names: Array[String] = []
	for n in [idle_animation, start_animation, walk_animation, stop_left_animation, stop_right_animation]:
		if _animation_player != null and _animation_player.has_animation(n):
			names.append(String(n))
	return names


func update_locomotion(delta: float, planar_speed: float, has_move_intent: bool, wants_run: bool, grounded: bool, _vertical_velocity: float) -> void:
	if _animation_player == null:
		return
	if not grounded:
		if _state != State.AIR:
			_enter_air()
		_set_player_speed(1.0)
		return
	# Grounded after air.
	if _state == State.AIR:
		if has_move_intent:
			_enter_start()
		else:
			_enter_idle(idle_blend)
	match _state:
		State.IDLE:
			if has_move_intent:
				_enter_start()
		State.START:
			if not has_move_intent:
				_enter_stop()
		State.MOVE:
			if not has_move_intent:
				_enter_stop()
		State.STOP:
			if has_move_intent:
				_enter_start()
		State.AIR:
			pass
	_update_cycle_speed(planar_speed, wants_run, has_move_intent)


func notify_landed(impact_speed: float) -> void:
	if _animation_player == null:
		return
	if _state != State.AIR:
		return
	if impact_speed > 2.0:
		fallback_used.emit(&"landing_no_clip")


func _enter_start() -> void:
	if _animation_player.has_animation(start_animation):
		_set_state(State.START)
		_play(start_animation, start_blend)
	else:
		_enter_move()


func _enter_move() -> void:
	if _animation_player.has_animation(walk_animation):
		_set_state(State.MOVE)
		_play(walk_animation, enter_move_blend)
	else:
		_enter_idle(idle_blend)


func _enter_stop() -> void:
	var stop_clip := _choose_stop_clip()
	if _animation_player.has_animation(stop_clip):
		_set_state(State.STOP)
		_play(stop_clip, stop_blend)
	else:
		_enter_idle(stop_blend)


func _enter_idle(blend: float) -> void:
	_set_state(State.IDLE)
	_play(idle_animation, blend)


func _enter_air() -> void:
	_set_state(State.AIR)
	_play(idle_animation, idle_blend)
	if not _air_fallback_announced:
		_air_fallback_announced = true
		fallback_used.emit(&"airborne_idle_fallback")


func _choose_stop_clip() -> StringName:
	## Preserve the original phase-based left/right stop selection.
	var phase := 0.5
	if _animation_player.has_animation(walk_animation):
		var walk_len := _animation_player.get_animation(walk_animation).length
		if walk_len > 0.001 and _animation_player.current_animation == walk_animation:
			phase = fposmod(_animation_player.current_animation_position / walk_len, 1.0)
		elif walk_len > 0.001 and _state == State.START:
			phase = clampf(_animation_player.current_animation_position / _walk_start_length, 0.0, 1.0) if _walk_start_length > 0.001 else 0.5
	if phase > 0.2 and phase < 0.75:
		return stop_right_animation
	return stop_left_animation


func _set_player_speed(value: float) -> void:
	_cycle_speed_scale = clampf(value, min_cycle_speed_scale, run_cycle_speed_scale)
	if _animation_player != null:
		_animation_player.speed_scale = _cycle_speed_scale


func _update_cycle_speed(planar_speed: float, wants_run: bool, _has_move_intent: bool) -> void:
	if _state != State.MOVE:
		if _state == State.START:
			_set_player_speed(1.0)
		elif _state == State.STOP or _state == State.IDLE:
			_set_player_speed(1.0)
		return
	var rate := planar_speed / maxf(walk_reference_speed, 0.01)
	rate = clampf(rate, min_cycle_speed_scale, run_cycle_speed_scale)
	_set_player_speed(rate)
	if wants_run and planar_speed > walk_reference_speed * 1.35 and not _run_fallback_announced:
		_run_fallback_announced = true
		fallback_used.emit(&"run_walk_speed_scale")


func _on_animation_finished(anim_name: StringName) -> void:
	if anim_name == start_animation and _state == State.START:
		_enter_move()
	elif (anim_name == stop_left_animation or anim_name == stop_right_animation) and _state == State.STOP:
		_enter_idle(idle_blend)


func _play(anim_name: StringName, blend: float) -> void:
	if _animation_player == null or not _animation_player.has_animation(anim_name):
		return
	_animation_player.play(anim_name, blend)


func _set_state(new_state: State) -> void:
	if new_state == _state:
		return
	_state = new_state
	state_changed.emit(_state, _animation_player.current_animation if _animation_player != null else &"")


func force_idle() -> void:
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


func was_legacy_state_machine_removed() -> bool:
	return _legacy_state_machine_removed


func has_authored_run_clip() -> bool:
	return false


func has_authored_jump_clip() -> bool:
	return false
