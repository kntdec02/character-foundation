class_name CharacterTouchControls
extends Control

## Multitouch overlay for real devices and the test playground:
##  - Virtual analog stick (left thumb) -> camera-relative Move()/Stop().
##    Up = toward camera view on the ground, right = screen-right.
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
const JOYSTICK_KNOB_RADIUS: float = 38.0
const JOYSTICK_HIT_RADIUS: float = 140.0
const BUTTON_RADIUS: float = 52.0
const JOYSTICK_DEADZONE: float = 0.16
const JOYSTICK_RELEASE_DEADZONE: float = 0.10
const JOYSTICK_RESPONSE_EXPONENT: float = 1.25
const JOYSTICK_ACCELERATION: float = 16.0
const JOYSTICK_DECELERATION: float = 22.0
const SAFE_MARGIN: float = 32.0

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
var _smoothed_intent: Vector2 = Vector2.ZERO
var _stick_engaged: bool = false
var _camera_touches: Dictionary = {}  # int index -> Vector2 position
var _button_touches: Dictionary = {}  # int index -> StringName button
var _pinch_last_distance: float = -1.0
var _run_toggle: bool = false
var _last_world_direction: Vector3 = Vector3.ZERO
var _last_speed: float = -1.0
var _last_throttle: float = -1.0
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


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT \
			or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT \
			or what == NOTIFICATION_APPLICATION_PAUSED \
			or what == NOTIFICATION_WM_CLOSE_REQUEST:
		if _has_active_touch():
			cancel_active_touches()


func _exit_tree() -> void:
	if _has_active_touch() or _had_move_intent:
		cancel_active_touches()


func _has_active_touch() -> bool:
	return _joystick_touch_id != -1 or not _camera_touches.is_empty() or not _button_touches.is_empty()


func _on_viewport_resized() -> void:
	if _has_active_touch() or _had_move_intent:
		# Orientation/layout changes can strand touch indices on mobile.
		cancel_active_touches()
	_last_world_direction = Vector3.ZERO
	queue_redraw()


func _screen_size() -> Vector2:
	if size.x > 1.0 and size.y > 1.0:
		return size
	if is_inside_tree():
		return get_viewport_rect().size
	return Vector2(1280.0, 720.0)


func get_safe_rect() -> Rect2:
	return MobileLayout.get_safe_rect(_screen_size())


# ---------------------------------------------------------------------------
# Layout queries (also used by tests and drawing)
# ---------------------------------------------------------------------------

static func compute_layout(screen_size: Vector2, safe_rect: Rect2) -> Dictionary:
	var joy := Vector2(safe_rect.position.x + SAFE_MARGIN + JOYSTICK_HIT_RADIUS * 0.82,
		safe_rect.end.y - SAFE_MARGIN - JOYSTICK_HIT_RADIUS * 0.82)
	var jump := Vector2(safe_rect.end.x - SAFE_MARGIN - BUTTON_RADIUS - 10.0,
		safe_rect.end.y - SAFE_MARGIN - BUTTON_RADIUS - 14.0)
	var dash := Vector2(jump.x - BUTTON_RADIUS * 2.0 - 16.0, jump.y)
	var run := Vector2(dash.x - BUTTON_RADIUS * 2.0 - 16.0, jump.y)
	return {
		"joystick_center": joy,
		"jump_center": jump,
		"dash_center": dash,
		"run_center": run,
		"joystick_hit_radius": JOYSTICK_HIT_RADIUS,
		"button_radius": BUTTON_RADIUS,
	}


func get_touch_layout() -> Dictionary:
	return compute_layout(_screen_size(), get_safe_rect())


func get_joystick_center() -> Vector2:
	return get_touch_layout().get("joystick_center", Vector2.ZERO) as Vector2


func get_button_center(button_name: StringName) -> Vector2:
	var layout := get_touch_layout()
	match button_name:
		&"jump":
			return layout.get("jump_center", Vector2.ZERO) as Vector2
		&"dash":
			return layout.get("dash_center", Vector2.ZERO) as Vector2
		&"run":
			return layout.get("run_center", Vector2.ZERO) as Vector2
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
			_stick_engaged = false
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
		# Drag right turns the view right (orbit yaw decreases); drag down
		# raises the camera and looks down.
		var orbit := Vector2(-delta.x * touch_yaw_sensitivity, delta.y * touch_pitch_sensitivity)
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
	_stick_engaged = false
	_stop_movement(&"stop")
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


func _processed_stick_vector() -> Vector2:
	if _joystick_touch_id == -1:
		_stick_engaged = false
		return Vector2.ZERO
	var magnitude := clampf(_joystick_vector.length(), 0.0, 1.0)
	if not _stick_engaged:
		if magnitude <= JOYSTICK_DEADZONE:
			return Vector2.ZERO
		_stick_engaged = true
	elif magnitude < JOYSTICK_RELEASE_DEADZONE:
		_stick_engaged = false
		return Vector2.ZERO
	# Remap through the lower release threshold once engaged so a finger
	# between 0.10 and 0.16 keeps smooth partial output until the real release.
	var base_deadzone := JOYSTICK_RELEASE_DEADZONE if _stick_engaged else JOYSTICK_DEADZONE
	var remapped := clampf((magnitude - base_deadzone) / (1.0 - base_deadzone), 0.0, 1.0)
	var shaped := pow(remapped, JOYSTICK_RESPONSE_EXPONENT)
	return _joystick_vector.normalized() * shaped


func get_movement_direction_for_stick(vector: Vector2) -> Vector3:
	## Maps a screen-space stick vector (x right, y down) to a planar world
	## direction using the camera's actual ground-projected screen basis.
	var right := Vector3(-1.0, 0.0, 0.0)
	var forward := Vector3(0.0, 0.0, 1.0)
	if _camera_rig != null:
		right = _camera_rig.GetRight()
		forward = _camera_rig.GetForward()
	var world_direction := right * vector.x + forward * (-vector.y)
	if world_direction.length_squared() > 1.0:
		world_direction = world_direction.normalized()
	return world_direction


func get_processed_stick_vector() -> Vector2:
	return _processed_stick_vector()


func _stop_movement(action: StringName = &"stop") -> void:
	_smoothed_intent = Vector2.ZERO
	if (_had_move_intent or action != &"stop") and _controller != null:
		var stop_result := _controller.Stop()
		_log_result(action, stop_result)
	_had_move_intent = false
	_last_speed = -1.0
	_last_throttle = -1.0
	_last_world_direction = Vector3.ZERO


func _physics_process(delta: float) -> void:
	if not enabled or _controller == null:
		return
	var target := _processed_stick_vector() if _joystick_touch_id != -1 else Vector2.ZERO
	if target.length_squared() > 0.000001:
		var rate := JOYSTICK_DECELERATION if target.length() < _smoothed_intent.length() else JOYSTICK_ACCELERATION
		_smoothed_intent = _smoothed_intent.move_toward(target, rate * delta)
	else:
		_smoothed_intent = _smoothed_intent.move_toward(Vector2.ZERO, JOYSTICK_DECELERATION * delta)
	if _smoothed_intent.length() <= 0.004:
		_smoothed_intent = Vector2.ZERO
	if _smoothed_intent.length_squared() > 0.000001:
		var world_direction := get_movement_direction_for_stick(_smoothed_intent)
		var throttle := clampf(world_direction.length(), 0.0, 1.0)
		var flat_direction := world_direction.normalized() if throttle > 0.0001 else Vector3.ZERO
		var gait: StringName = CharacterController.GAIT_RUN if _run_toggle else CharacterController.GAIT_WALK
		var speed := _controller.movement_config.speed_for_gait(gait)
		var changed := not _had_move_intent \
			or _last_world_direction.dot(flat_direction) < 0.999 \
			or absf(_last_speed - speed) > 0.001 \
			or absf(throttle - _last_throttle) > 0.01
		if changed:
			var move_result := _controller.MoveWithGait(flat_direction, gait, throttle)
			_log_result(&"move", move_result)
			_last_world_direction = flat_direction
			_last_speed = speed
			_last_throttle = throttle
		_had_move_intent = true
	elif _had_move_intent:
		_stop_movement(&"stop")


# ---------------------------------------------------------------------------
# Public controls / test hooks
# ---------------------------------------------------------------------------

func cancel_active_touches() -> void:
	## Drops every tracked pointer index and stops movement. Called on focus loss,
	## backgrounding, orientation changes and UI/panel transitions so no touch or
	## action can remain stuck.
	_release_all_touches()
	_smoothed_intent = Vector2.ZERO
	if _had_move_intent and _controller != null:
		_stop_movement(&"cancel")
	else:
		_had_move_intent = false
		_last_speed = -1.0
		_last_throttle = -1.0
		_last_world_direction = Vector3.ZERO
	queue_redraw()


func set_enabled(value: bool) -> CharacterCommandResult:
	enabled = value
	if not enabled:
		cancel_active_touches()
	queue_redraw()
	return CharacterCommandResult.accepted(&"touch_controls", "Touch controls %s." % ("enabled" if value else "disabled"))


func _release_all_touches() -> void:
	_joystick_touch_id = -1
	_joystick_vector = Vector2.ZERO
	_stick_engaged = false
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
	var base_color := Color(0.03, 0.05, 0.08, 0.56)
	var ring_color := Color(1.0, 0.82, 0.9, 0.9)
	if _joystick_touch_id != -1:
		ring_color = Color(1.0, 0.93, 0.97, 1.0)
	draw_circle(center, JOYSTICK_RADIUS + 3.0, Color(0, 0, 0, 0.24))
	draw_circle(center, JOYSTICK_RADIUS, base_color)
	draw_arc(center, JOYSTICK_RADIUS, 0.0, TAU, 48, ring_color, 3.0, true)
	# Subtle cardinal ticks make camera-relative directions readable.
	for dir in [Vector2(0, -1), Vector2(0, 1), Vector2(-1, 0), Vector2(1, 0)]:
		draw_line(center + dir * (JOYSTICK_RADIUS - 14.0), center + dir * (JOYSTICK_RADIUS - 5.0), Color(1, 1, 1, 0.55), 2.4, true)
	var knob := center + _joystick_vector * JOYSTICK_RADIUS
	draw_circle(knob, JOYSTICK_KNOB_RADIUS, Color(1.0, 0.80, 0.88, 0.48))
	draw_arc(knob, JOYSTICK_KNOB_RADIUS, 0.0, TAU, 32, Color(1, 0.96, 0.98, 0.96), 2.5, true)
	# Action buttons.
	for button in [&"jump", &"dash", &"run"]:
		var c := get_button_center(button)
		var r := _button_radius_for(button)
		var active := _is_button_pressed(button)
		var fill := Color(0.05, 0.07, 0.11, 0.62)
		var edge := Color(1.0, 0.86, 0.92, 0.9)
		if button == &"jump":
			fill = Color(0.76, 0.22, 0.34, 0.58 if not active else 0.88)
			edge = Color(1.0, 0.88, 0.93, 0.98)
		elif button == &"run" and _run_toggle:
			fill = Color(0.2, 0.6, 0.53, 0.8)
			edge = Color(0.75, 1.0, 0.92, 1.0)
		elif active:
			fill = Color(0.35, 0.37, 0.42, 0.86)
		draw_circle(c, r + 2.0, Color(0, 0, 0, 0.22))
		draw_circle(c, r, fill)
		draw_arc(c, r, 0.0, TAU, 36, edge, 2.8, true)
		_draw_button_icon(button, c, edge)
	# Font is unavailable under --headless (no fontconfig); skip labels there.
	var font := ThemeDB.fallback_font
	if font != null:
		draw_string(font, Vector2(center.x - 24.0, center.y + JOYSTICK_RADIUS + 24.0), "MOVE", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(1, 1, 1, 0.95))
		for button in [&"jump", &"dash", &"run"]:
			var label := String(button).to_upper()
			if button == &"run":
				label = "RUN ON" if _run_toggle else "RUN"
			var c := get_button_center(button)
			draw_string(font, c + Vector2(-25.0, BUTTON_RADIUS + 19.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 1, 1, 0.95))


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
