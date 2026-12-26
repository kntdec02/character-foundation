class_name CharacterInputDriver
extends Node

## Desktop/gamepad input adapter. Reads keyboard and gamepad through Godot
## InputMap actions (adding missing actions at runtime so project.godot stays
## backwards compatible with the legacy controller), applies mouse drag/wheel
## camera control, and calls only the public CharacterController /
## OrbitCameraRig APIs. Movement is camera-relative. Touch controls are a
## separate adapter (CharacterTouchControls) and never share pointer state.

signal debug_toggle_requested
signal camera_action_result(result: CharacterCommandResult)

@export var controller_path: NodePath = ^".."
@export var camera_rig_path: NodePath = ^"../CameraRig"
@export var enabled: bool = true
@export var camera_stick_yaw_speed: float = 150.0
@export var camera_stick_pitch_speed: float = 100.0
@export var camera_zoom_axis_speed: float = 3.0
@export var mouse_yaw_sensitivity: float = 0.22
@export var mouse_pitch_sensitivity: float = 0.18
@export var mouse_wheel_zoom_step: float = 0.45
@export var capture_mouse_on_start: bool = false
@export var require_right_mouse_for_drag: bool = true

const CAMERA_PRESET_ORDER: Array[StringName] = [&"back", &"front", &"left", &"right"]

var _controller: CharacterController
var _camera_rig: OrbitCameraRig
var _last_world_direction: Vector3 = Vector3.ZERO
var _last_speed: float = -1.0
var _last_gait: StringName = &""
var _had_move_intent: bool = false
var _last_input_vector: Vector2 = Vector2.ZERO
var _preset_index: int = 0
var _action_log: Array[Dictionary] = []
var _ready_done: bool = false


func _ready() -> void:
	_ensure_ready()
	if capture_mouse_on_start and not DisplayServer.get_name().contains("headless"):
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _ensure_ready() -> void:
	if _ready_done:
		return
	_ready_done = true
	_ensure_actions()
	_controller = get_node_or_null(controller_path) as CharacterController
	_camera_rig = get_node_or_null(camera_rig_path) as OrbitCameraRig
	if _controller == null and get_parent() is CharacterController:
		_controller = get_parent() as CharacterController


static func ensure_input_actions() -> void:
	_add_key_action(&"jump", KEY_SPACE)
	_add_joy_button_action(&"jump", JOY_BUTTON_A)
	_add_key_action(&"dash", KEY_Q)
	_add_joy_button_action(&"dash", JOY_BUTTON_B)
	_add_key_action(&"run", KEY_SHIFT)
	_add_joy_button_action(&"run", JOY_BUTTON_LEFT_SHOULDER)
	_add_key_action(&"sprint", KEY_CTRL)
	_add_joy_button_action(&"sprint", JOY_BUTTON_RIGHT_SHOULDER)
	_add_key_action(&"camera_reset", KEY_R)
	_add_joy_button_action(&"camera_reset", JOY_BUTTON_RIGHT_STICK)
	_add_key_action(&"camera_preset_next", KEY_C)
	_add_joy_button_action(&"camera_preset_next", JOY_BUTTON_Y)
	_add_key_action(&"toggle_debug", KEY_F3)
	_add_joy_button_action(&"toggle_debug", JOY_BUTTON_BACK)


func _ensure_actions() -> void:
	ensure_input_actions()


static func _ensure_action(action: StringName) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action, 0.2)
	else:
		# Leave existing project.godot actions (forward/back/left/right/...) intact.
		pass


static func _add_key_action(action: StringName, keycode: Key) -> void:
	_ensure_action(action)
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey and (ev as InputEventKey).physical_keycode == keycode:
			return
	var key := InputEventKey.new()
	key.physical_keycode = keycode
	InputMap.action_add_event(action, key)


static func _add_joy_button_action(action: StringName, button: JoyButton) -> void:
	_ensure_action(action)
	for ev in InputMap.action_get_events(action):
		if ev is InputEventJoypadButton and (ev as InputEventJoypadButton).button_index == button:
			return
	var joy := InputEventJoypadButton.new()
	joy.button_index = button
	InputMap.action_add_event(action, joy)


func set_enabled(value: bool) -> void:
	enabled = value
	if not enabled and _had_move_intent and _controller != null:
		_controller.Stop()
		_had_move_intent = false
		_last_speed = -1.0
		_last_gait = &""


func _physics_process(delta: float) -> void:
	if not enabled or _controller == null:
		return
	var input_vec := Input.get_vector(&"left", &"right", &"forward", &"backward", 0.2)
	_last_input_vector = input_vec
	var world_direction := Vector3.ZERO
	if input_vec.length_squared() > 0.0001:
		world_direction = _camera_relative_direction(input_vec)
	var run_pressed := Input.is_action_pressed(&"run")
	var sprint_pressed := Input.is_action_pressed(&"sprint")
	var config := _controller.movement_config
	var gait: StringName = CharacterController.GAIT_SPRINT if sprint_pressed \
		else (CharacterController.GAIT_RUN if run_pressed else CharacterController.GAIT_WALK)
	var speed := config.speed_for_gait(gait)
	if world_direction.length_squared() > 0.0001:
		var flat_direction := world_direction.normalized()
		var throttle := clampf(world_direction.length(), 0.0, 1.0)
		var changed := not _had_move_intent \
			or _last_world_direction.dot(flat_direction) < 0.9995 \
			or absf(_last_speed - speed) > 0.001 \
			or gait != _last_gait
		if changed:
			var result := _controller.MoveWithGait(flat_direction, gait, throttle)
			_log_result(&"move", result)
			_last_world_direction = flat_direction
			_last_speed = speed
			_last_gait = gait
		_had_move_intent = true
	elif _had_move_intent:
		var result := _controller.Stop()
		_log_result(&"stop", result)
		_had_move_intent = false
		_last_speed = -1.0
		_last_gait = &""
	if Input.is_action_just_pressed(&"jump"):
		var result := _controller.Jump()
		_log_result(&"jump", result)
	if Input.is_action_just_pressed(&"dash"):
		var dash_result := _controller.Dash(world_direction if world_direction.length_squared() > 0.0001 else Vector3.ZERO)
		_log_result(&"dash", dash_result)
	if Input.is_action_just_pressed(&"camera_reset"):
		if _camera_rig != null:
			var result := _camera_rig.ResetCamera()
			_log_result(&"camera_reset", result)
			camera_action_result.emit(result)
	if Input.is_action_just_pressed(&"camera_preset_next"):
		if _camera_rig != null:
			_preset_index = (_preset_index + 1) % CAMERA_PRESET_ORDER.size()
			var result := _camera_rig.SetPreset(CAMERA_PRESET_ORDER[_preset_index])
			_log_result(&"camera_preset", result)
			camera_action_result.emit(result)
	if Input.is_action_just_pressed(&"toggle_debug"):
		debug_toggle_requested.emit()
	_update_gamepad_camera(delta)


func _camera_relative_direction(input_vec: Vector2) -> Vector3:
	## Input x = right, y = down/back (W gives y = -1).
	## Camera rig exposes world planar right/forward directions.
	var right := Vector3.RIGHT
	var forward := Vector3.FORWARD * -1.0
	if _camera_rig != null:
		right = _camera_rig.GetRight()
		forward = _camera_rig.GetForward()
	elif _controller != null and _controller.get_model_pivot() != null:
		var basis := _controller.get_model_pivot().global_transform.basis
		right = Vector3(basis.x.x, 0.0, basis.x.z).normalized()
		forward = Vector3(basis.z.x, 0.0, basis.z.z).normalized()
	var direction := right * input_vec.x + forward * (-input_vec.y)
	if direction.length_squared() > 1.0:
		direction = direction.normalized()
	return direction


func _update_gamepad_camera(delta: float) -> void:
	if _camera_rig == null:
		return
	var look := Input.get_vector(&"look_left", &"look_right", &"look_up", &"look_down", 0.2)
	if look.length_squared() > 0.0001:
		# Stick right turns the view right (decreasing orbit yaw); stick down
		# raises the camera / looks down (increasing pitch).
		var orbit := Vector2(-look.x * camera_stick_yaw_speed * delta, look.y * camera_stick_pitch_speed * delta)
		_camera_rig.Orbit(orbit)
	var zoom_in := Input.get_action_strength(&"gamepad_zoom_in")
	var zoom_out := Input.get_action_strength(&"gamepad_zoom_out")
	var zoom_axis := zoom_out - zoom_in
	if absf(zoom_axis) > 0.01:
		_camera_rig.Zoom(zoom_axis * camera_zoom_axis_speed * delta)


func _unhandled_input(event: InputEvent) -> void:
	if not enabled or _camera_rig == null:
		return
	if event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		var captured := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
		var right_down := (motion.button_mask & MOUSE_BUTTON_MASK_RIGHT) != 0
		if captured or (right_down if require_right_mouse_for_drag else true):
			# Mouse right turns the view right; mouse down looks down.
			_camera_rig.Orbit(Vector2(-motion.relative.x * mouse_yaw_sensitivity, motion.relative.y * mouse_pitch_sensitivity))
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.pressed:
			if button.button_index == MOUSE_BUTTON_WHEEL_UP:
				var result := _camera_rig.Zoom(-mouse_wheel_zoom_step)
				camera_action_result.emit(result)
				get_viewport().set_input_as_handled()
			elif button.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				var result := _camera_rig.Zoom(mouse_wheel_zoom_step)
				camera_action_result.emit(result)
				get_viewport().set_input_as_handled()


func _log_result(source: StringName, result: CharacterCommandResult) -> void:
	if result == null:
		return
	_action_log.append({"source": String(source), "result": result.to_dict()})
	if _action_log.size() > 24:
		_action_log.pop_front()


func get_last_input_vector() -> Vector2:
	return _last_input_vector


func get_action_log() -> Array[Dictionary]:
	return _action_log.duplicate(true)


func get_controller() -> CharacterController:
	return _controller


func get_camera_rig() -> OrbitCameraRig:
	return _camera_rig
