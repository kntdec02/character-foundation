class_name CharacterTouchControls
extends Control

## Multitouch overlay for real devices and the test playground:
##  - Virtual analog stick (left thumb) -> camera-relative Move()/Stop().
##  - Any free finger drag -> OrbitCameraRig.Orbit().
##  - Two free fingers = pinch -> OrbitCameraRig.Zoom().
##  - Action buttons (right thumb) -> Jump, Dash, Run toggle.
##
## Every touch is tracked by its pointer index in exactly one role (stick,
## camera/pinch, or button). Events are read in _unhandled_input(), so touch
## events consumed by Control-based UI/panels never leak into gameplay. The
## overlay itself ignores mouse input; it has no overlap with keyboard/gamepad
## polling in CharacterInputDriver.

signal action_result(action: StringName, result: CharacterCommandResult)

const JOYSTICK_RADIUS: float = 96.0
const JOYSTICK_KNOB_RADIUS: float = 40.0
const JOYSTICK_HIT_RADIUS: float = 150.0
const BUTTON_RADIUS: float = 52.0
const JOYSTICK_DEADZONE: float = 0.12

@export var controller_path: NodePath = ^"../.."
@export var camera_rig_path: NodePath = ^"../../CameraRig"
@export var enabled: bool = true
@export var touch_yaw_sensitivity: float = 0.24
@export var touch_pitch_sensitivity: float = 0.18
@export var pinch_zoom_factor: float = 0.02
@export var prefer_touch_ui: bool = true

var _controller: CharacterController
var _camera_rig: OrbitCameraRig
var _joystick_touch_id: int = -1
var _joystick_vector: Vector2 = Vector2.ZERO
var _camera_touches: Dictionary = {}  # int index -> Vector2 position
var _button_touches: Dictionary = {}  # int index -> StringName button
var _pinch_last_distance: float = -1.0
var _run_toggle: bool = false
var _last_world_direction: Vector3 = Vector3.ZERO
var _last_speed: float = -1.0
var _had_move_intent: bool = false
var _action_log: Array[Dictionary] = []
var _ready_done: bool = false
var _last_result: CharacterCommandResult
var _ui_blocker: Callable = Callable()


func _ready() -> void:
	_ensure_ready()
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if not get_viewport().size_changed.is_connected(_on_viewport_resized):
		get_viewport().size_changed.connect(_on_viewport_resized)
	queue_redraw()


func _ensure_ready() -> void:
	if _ready_done:
		return
	_ready_done = true
	_controller = get_node_or_null(controller_path) as CharacterController
	_camera_rig = get_node_or_null(camera_rig_path) as OrbitCameraRig
	if _controller == null and get_parent() != null and get_parent().get_parent() is CharacterController:
		_controller = get_parent().get_parent() as CharacterController


func _on_viewport_resized() -> void:
	_last_world_direction = Vector3.ZERO
	queue_redraw()


func _screen_size() -> Vector2:
	if size.x > 1.0 and size.y > 1.0:
		return size
	if is_inside_tree():
		return get_viewport_rect().size
	return Vector2(1280.0, 720.0)


# ---------------------------------------------------------------------------
# Layout queries (also used by tests and drawing)
# ---------------------------------------------------------------------------

func get_joystick_center() -> Vector2:
	var screen := _screen_size()
	return Vector2(38.0 + JOYSTICK_HIT_RADIUS * 0.82, screen.y - 38.0 - JOYSTICK_HIT_RADIUS * 0.82)


func get_button_center(button_name: StringName) -> Vector2:
	var screen := _screen_size()
	var jump := Vector2(screen.x - 38.0 - BUTTON_RADIUS - 10.0, screen.y - 38.0 - BUTTON_RADIUS - 22.0)
	var dash := Vector2(jump.x - BUTTON_RADIUS * 2.0 - 18.0, screen.y - 38.0 - BUTTON_RADIUS - 2.0)
	var run := Vector2(screen.x - 38.0 - BUTTON_RADIUS, screen.y - 38.0 - BUTTON_RADIUS * 4.0)
	match button_name:
		&"jump":
			return jump
		&"dash":
			return dash
		&"run":
			return run
		_:
			return Vector2.ZERO


func get_button_radius(_button_name: StringName) -> float:
	return BUTTON_RADIUS


func _button_at(position: Vector2) -> StringName:
	for button in [&"jump", &"dash", &"run"]:
		if position.distance_to(get_button_center(button)) <= _button_radius_for(button):
			return button
	return &""


func _button_radius_for(button: StringName) -> float:
	if button == &"jump":
		return BUTTON_RADIUS + 6.0
	return BUTTON_RADIUS


func is_in_joystick_zone(position: Vector2) -> bool:
	return position.distance_to(get_joystick_center()) <= JOYSTICK_HIT_RADIUS


func get_joystick_hit_radius() -> float:
	return JOYSTICK_HIT_RADIUS


# ---------------------------------------------------------------------------
# Touch input state machine
# ---------------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if not enabled or not is_visible_in_tree():
		return
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		# New touches on visible UI are consumed by GUI controls even if the
		# platform does not mark the raw ScreenTouch handled. Existing tracked
		# gestures continue if they drag across the UI.
		if touch.pressed and not _is_tracked_index(touch.index) and _is_blocked_by_ui(touch.position):
			return
		_handle_screen_touch(touch)
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if not _is_tracked_index(drag.index) and _is_blocked_by_ui(drag.position):
			return
		_handle_screen_drag(drag)


func set_ui_blocker(blocker: Callable) -> void:
	## Optional callback(position: Vector2) -> bool. Positions inside visible
	## UI regions are ignored for new touches so taps on panels/buttons never
	## start camera orbit, pinch zoom or joystick state.
	_ui_blocker = blocker


func _is_blocked_by_ui(position: Vector2) -> bool:
	return _ui_blocker.is_valid() and bool(_ui_blocker.call(position))


func _handle_screen_touch(event: InputEventScreenTouch) -> void:
	var index := event.index
	if event.pressed:
		if _joystick_touch_id == -1 and not _is_tracked_index(index) and is_in_joystick_zone(event.position):
			_joystick_touch_id = index
			_update_joystick(event.position)
			_consume_event()
			return
		var button := _button_at(event.position)
		if button != &"" and not _is_tracked_index(index):
			_button_touches[index] = button
			_trigger_button(button)
			_consume_event()
			return
		if not _is_tracked_index(index) and _camera_touches.size() < 2:
			_camera_touches[index] = event.position
			_pinch_last_distance = -1.0 if _camera_touches.size() < 2 else _current_pinch_distance()
			_consume_event()
	else:
		if index == _joystick_touch_id:
			_release_joystick()
			_consume_event()
		elif _button_touches.has(index):
			_button_touches.erase(index)
			_consume_event()
		elif _camera_touches.has(index):
			_camera_touches.erase(index)
			_pinch_last_distance = _current_pinch_distance() if _camera_touches.size() >= 2 else -1.0
			_consume_event()


func _handle_screen_drag(event: InputEventScreenDrag) -> void:
	var index := event.index
	if index == _joystick_touch_id:
		_update_joystick(event.position)
		_consume_event()
		return
	if _button_touches.has(index):
		# Buttons trigger on press; drag off does not create a second action.
		_consume_event()
		return
	if not _camera_touches.has(index):
		return
	var previous: Vector2 = _camera_touches[index]
	var delta := event.position - previous
	_camera_touches[index] = event.position
	if _camera_touches.size() >= 2:
		var distance := _current_pinch_distance()
		if _pinch_last_distance > 0.0 and distance > 0.0:
			var zoom_delta := (_pinch_last_distance - distance) * pinch_zoom_factor
			if absf(zoom_delta) > 0.0005 and _camera_rig != null:
				var result := _camera_rig.Zoom(zoom_delta)
				_log_result(&"pinch", result)
		_pinch_last_distance = distance
	elif _camera_rig != null:
		var orbit := Vector2(delta.x * touch_yaw_sensitivity, delta.y * touch_pitch_sensitivity)
		if orbit.length_squared() > 0.000001:
			var result := _camera_rig.Orbit(orbit)
			_log_result(&"orbit", result)
	_consume_event()


func _consume_event() -> void:
	if is_inside_tree() and get_viewport() != null:
		get_viewport().set_input_as_handled()


func _is_tracked_index(index: int) -> bool:
	return index == _joystick_touch_id or _camera_touches.has(index) or _button_touches.has(index)


func _update_joystick(position: Vector2) -> void:
	var offset := position - get_joystick_center()
	var vector := offset / JOYSTICK_RADIUS
	if vector.length() > 1.0:
		vector = vector.normalized()
	_joystick_vector = vector
	queue_redraw()


func _release_joystick() -> void:
	_joystick_touch_id = -1
	_joystick_vector = Vector2.ZERO
	queue_redraw()


func _current_pinch_distance() -> float:
	if _camera_touches.size() < 2:
		return -1.0
	var points := _camera_touches.values()
	return (points[0] as Vector2).distance_to(points[1] as Vector2)


func _trigger_button(button: StringName) -> void:
	if _controller == null:
		return
	match button:
		&"jump":
			var result := _controller.Jump()
			_log_result(&"jump", result)
			action_result.emit(&"jump", result)
		&"dash":
			var result := _controller.Dash()
			_log_result(&"dash", result)
			action_result.emit(&"dash", result)
		&"run":
			_run_toggle = not _run_toggle
			queue_redraw()


func _physics_process(_delta: float) -> void:
	if not enabled or _controller == null:
		return
	var vector := _joystick_vector if _joystick_touch_id != -1 else Vector2.ZERO
	if vector.length() > JOYSTICK_DEADZONE:
		var right := Vector3.RIGHT
		var forward := Vector3(0.0, 0.0, 1.0)
		if _camera_rig != null:
			right = _camera_rig.GetRight()
			forward = _camera_rig.GetForward()
		var world_direction := right * vector.x + forward * (-vector.y)
		var throttle := clampf(vector.length(), 0.0, 1.0)
		if world_direction.length_squared() > 1.0:
			world_direction = world_direction.normalized()
		var speed := _controller.movement_config.run_speed if _run_toggle else _controller.movement_config.walk_speed
		var changed := not _had_move_intent \
			or _last_world_direction.dot(world_direction.normalized() if world_direction.length_squared() > 0.000001 else Vector3.ZERO) < 0.999 \
			or absf(_last_speed - speed) > 0.001 \
			or absf(throttle - _last_throttle) > 0.01
		if changed:
			var move_result := _controller.Move(world_direction * throttle, speed)
			_log_result(&"move", move_result)
			_last_world_direction = world_direction.normalized() if world_direction.length_squared() > 0.000001 else Vector3.ZERO
			_last_speed = speed
			_last_throttle = throttle
		_had_move_intent = true
	elif _had_move_intent:
		var stop_result := _controller.Stop()
		_log_result(&"stop", stop_result)
		_had_move_intent = false
		_last_speed = -1.0


var _last_throttle: float = -1.0


# ---------------------------------------------------------------------------
# Public controls / test hooks
# ---------------------------------------------------------------------------

func set_enabled(value: bool) -> CharacterCommandResult:
	enabled = value
	if not enabled:
		if _had_move_intent and _controller != null:
			_controller.Stop()
		_had_move_intent = false
		_release_all_touches()
	queue_redraw()
	return CharacterCommandResult.accepted(&"touch_controls", "Touch controls %s." % ("enabled" if value else "disabled"))


func _release_all_touches() -> void:
	_joystick_touch_id = -1
	_joystick_vector = Vector2.ZERO
	_camera_touches.clear()
	_button_touches.clear()
	_pinch_last_distance = -1.0


func set_run_enabled(value: bool) -> void:
	_run_toggle = value
	queue_redraw()


func is_run_enabled() -> bool:
	return _run_toggle


func is_joystick_active() -> bool:
	return _joystick_touch_id != -1


func get_joystick_touch_id() -> int:
	return _joystick_touch_id


func get_joystick_vector() -> Vector2:
	return _joystick_vector


func get_camera_touch_indices() -> Array[int]:
	var indices: Array[int] = []
	for key in _camera_touches:
		indices.append(int(key))
	return indices


func get_button_touch_indices() -> Array[int]:
	var indices: Array[int] = []
	for key in _button_touches:
		indices.append(int(key))
	return indices


func get_action_log() -> Array[Dictionary]:
	return _action_log.duplicate(true)


func get_last_result() -> CharacterCommandResult:
	return _last_result


func _log_result(action: StringName, result: CharacterCommandResult) -> void:
	if result == null:
		return
	_last_result = result
	_action_log.append({"action": String(action), "result": result.to_dict()})
	if _action_log.size() > 32:
		_action_log.pop_front()


# ---------------------------------------------------------------------------
# Drawing (pure vector primitives; no image/font dependency in headless tests)
# ---------------------------------------------------------------------------

func _draw() -> void:
	var center := get_joystick_center()
	var base_color := Color(0.08, 0.09, 0.11, 0.42)
	var ring_color := Color(1.0, 0.78, 0.86, 0.55).lerp(Color(1, 1, 1, 0.7), 0.25)
	if _joystick_touch_id != -1:
		ring_color = Color(1.0, 0.72, 0.82, 0.9)
	draw_circle(center, JOYSTICK_RADIUS, base_color)
	draw_arc(center, JOYSTICK_RADIUS, 0.0, TAU, 48, ring_color, 2.4, true)
	var knob := center + _joystick_vector * JOYSTICK_RADIUS
	draw_circle(knob, JOYSTICK_KNOB_RADIUS, Color(1.0, 0.85, 0.9, 0.32))
	draw_arc(knob, JOYSTICK_KNOB_RADIUS, 0.0, TAU, 32, Color(1, 0.94, 0.96, 0.85), 2.0, true)
	# Action buttons.
	for button in [&"jump", &"dash", &"run"]:
		var c := get_button_center(button)
		var r := _button_radius_for(button)
		var active := _is_button_pressed(button)
		var fill := Color(0.09, 0.1, 0.13, 0.52)
		var edge := Color(1.0, 0.83, 0.9, 0.65)
		if button == &"jump":
			fill = Color(0.76, 0.22, 0.34, 0.48 if not active else 0.8)
			edge = Color(1.0, 0.85, 0.9, 0.9)
		elif button == &"run" and _run_toggle:
			fill = Color(0.23, 0.62, 0.55, 0.62)
			edge = Color(0.65, 1.0, 0.9, 0.95)
		elif active:
			fill = Color(0.35, 0.37, 0.42, 0.78)
		draw_circle(c, r, fill)
		draw_arc(c, r, 0.0, TAU, 36, edge, 2.5, true)
		_draw_button_icon(button, c, edge)
	# Font is unavailable under --headless (no fontconfig); skip labels there.
	var font := ThemeDB.fallback_font
	if font != null:
		draw_string(font, Vector2(center.x - 42.0, center.y + JOYSTICK_RADIUS + 32.0), "MOVE", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(1, 1, 1, 0.8))
		for button in [&"jump", &"dash", &"run"]:
			var label := String(button).to_upper()
			if button == &"run":
				label = "RUN ON" if _run_toggle else "RUN"
			var c := get_button_center(button)
			draw_string(font, c + Vector2(-24.0, BUTTON_RADIUS + 22.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 1, 1, 0.85))


func _is_button_pressed(button: StringName) -> bool:
	for key in _button_touches:
		if _button_touches[key] == button:
			return true
	return false


func _draw_button_icon(button: StringName, c: Vector2, color: Color) -> void:
	match button:
		&"jump":
			# Upward chevron.
			draw_polyline(PackedVector2Array([c + Vector2(-15, 6), c + Vector2(0, -11), c + Vector2(15, 6)]), color, 3.2, true)
		&"dash":
			# Double arrow to the right.
			draw_polyline(PackedVector2Array([c + Vector2(-15, -10), c + Vector2(-2, 0), c + Vector2(-15, 10)]), color, 3.0, true)
			draw_polyline(PackedVector2Array([c + Vector2(0, -10), c + Vector2(13, 0), c + Vector2(0, 10)]), color, 3.0, true)
		&"run":
			# Two horizontal motion bars / toggle indicator.
			draw_line(c + Vector2(-15, -8), c + Vector2(14, -8), color, 3.2, true)
			draw_line(c + Vector2(-8, 0), c + Vector2(14, 0), color, 3.2, true)
			draw_circle(c + Vector2(-14, 9), 4.0, color)
			draw_line(c + Vector2(-2, 9), c + Vector2(14, 9), color, 3.2, true)
