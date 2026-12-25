extends Control

## Minimal additive touch overlay for the untouched upstream v1.0.1 demo.
## It only translates raw touch gestures into the input events the original
## player_controller.gd already understands:
##   - left virtual stick -> forward/backward/left/right input actions
##   - drag outside the stick -> synthetic relative mouse motion (camera orbit)
##   - pinch or +/- buttons -> synthetic mouse wheel (camera zoom)

const MOVE_ACTIONS: Array[StringName] = [&"forward", &"backward", &"left", &"right"]

@export_group("Touch Layout")
@export var joystick_radius: float = 92.0
@export var joystick_hit_radius: float = 150.0
@export var edge_margin: float = 28.0
@export var deadzone: float = 0.15
@export var pinch_step_pixels: float = 24.0
@export var zoom_button_size: float = 56.0
@export var zoom_button_gap: float = 14.0

var _joystick_touch: int = -1
var _joystick_vector: Vector2 = Vector2.ZERO

var _other_touches: Dictionary = {}
var _orbit_touch: int = -1
var _pinch_distance: float = -1.0
var _pinch_accum: float = 0.0
var _zoom_button_touches: Dictionary = {}

## Additive diagnostic UI regions (if present) that must not start a gameplay
## touch gesture. Diagnostics only observe/override materials at runtime.
var blocked_touch_rects: Array[Rect2] = []


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	process_mode = Node.PROCESS_MODE_ALWAYS
	resized.connect(queue_redraw)
	get_viewport().size_changed.connect(_on_viewport_size_changed)
	queue_redraw()


func _exit_tree() -> void:
	_cancel_all_touches()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT \
			or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT \
			or what == NOTIFICATION_APPLICATION_PAUSED \
			or what == NOTIFICATION_WM_CLOSE_REQUEST:
		_cancel_all_touches()


func _on_viewport_size_changed() -> void:
	_cancel_all_touches()


func _screen_size() -> Vector2:
	if size.x >= 2.0 and size.y >= 2.0:
		return size
	var viewport_size := get_viewport_rect().size
	if viewport_size.x >= 2.0 and viewport_size.y >= 2.0:
		return viewport_size
	return Vector2(1280.0, 720.0)


func get_joystick_center() -> Vector2:
	var screen := _screen_size()
	return Vector2(
		edge_margin + joystick_hit_radius,
		screen.y - edge_margin - joystick_hit_radius
	)


func get_zoom_button_rects() -> Dictionary:
	var screen := _screen_size()
	var top := edge_margin
	var right := screen.x - edge_margin - zoom_button_size
	return {
		&"in": Rect2(right, top, zoom_button_size, zoom_button_size),
		&"out": Rect2(right - zoom_button_size - zoom_button_gap, top, zoom_button_size, zoom_button_size),
	}


func get_joystick_vector() -> Vector2:
	return _joystick_vector


func is_gesture_active() -> bool:
	return _joystick_touch != -1 or _orbit_touch != -1 or not _other_touches.is_empty()


func _is_in_joystick_zone(position: Vector2) -> bool:
	return position.distance_to(get_joystick_center()) <= joystick_hit_radius


func _zoom_button_at(position: Vector2) -> int:
	var rects := get_zoom_button_rects()
	if (rects[&"in"] as Rect2).has_point(position):
		return 1
	if (rects[&"out"] as Rect2).has_point(position):
		return -1
	return 0


func _is_touch_blocked(position: Vector2) -> bool:
	for rect in blocked_touch_rects:
		if rect.has_point(position):
			return true
	return false


func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		_handle_screen_touch(event as InputEventScreenTouch)
	elif event is InputEventScreenDrag:
		_handle_screen_drag(event as InputEventScreenDrag)


func _handle_screen_touch(event: InputEventScreenTouch) -> void:
	var touch_id := event.index
	if event.pressed:
		if _is_touch_blocked(event.position):
			return
		var zoom_direction := _zoom_button_at(event.position)
		if zoom_direction != 0:
			_zoom_button_touches[touch_id] = zoom_direction
			_emit_zoom_wheel(zoom_direction > 0)
			queue_redraw()
			get_viewport().set_input_as_handled()
			return
		if _joystick_touch == -1 and _is_in_joystick_zone(event.position):
			_joystick_touch = touch_id
			_update_joystick(event.position)
		else:
			_other_touches[touch_id] = event.position
			_refresh_other_gesture()
		queue_redraw()
		get_viewport().set_input_as_handled()
		return

	if touch_id == _joystick_touch:
		_joystick_touch = -1
		_joystick_vector = Vector2.ZERO
		_release_movement_actions()
	elif _zoom_button_touches.has(touch_id):
		_zoom_button_touches.erase(touch_id)
	elif _other_touches.has(touch_id):
		_other_touches.erase(touch_id)
		_refresh_other_gesture()
	else:
		return
	queue_redraw()
	get_viewport().set_input_as_handled()


func _handle_screen_drag(event: InputEventScreenDrag) -> void:
	var touch_id := event.index
	if touch_id == _joystick_touch:
		_update_joystick(event.position)
		queue_redraw()
		get_viewport().set_input_as_handled()
		return
	if _zoom_button_touches.has(touch_id):
		get_viewport().set_input_as_handled()
		return
	if not _other_touches.has(touch_id):
		return
	_other_touches[touch_id] = event.position
	if _other_touches.size() >= 2:
		_update_pinch()
	elif _orbit_touch == touch_id:
		_emit_orbit_motion(event.relative)
	queue_redraw()
	get_viewport().set_input_as_handled()


func _update_joystick(position: Vector2) -> void:
	var offset := (position - get_joystick_center()) / joystick_radius
	if offset.length() > 1.0:
		offset = offset.normalized()
	_joystick_vector = offset
	var magnitude := offset.length()
	if magnitude <= deadzone:
		_release_movement_actions()
		return
	var strength := clampf((magnitude - deadzone) / (1.0 - deadzone), 0.0, 1.0)
	var direction := offset / magnitude
	_apply_movement_direction(direction * strength)


func _apply_movement_direction(vector: Vector2) -> void:
	var values := {
		&"forward": maxf(0.0, -vector.y),
		&"backward": maxf(0.0, vector.y),
		&"left": maxf(0.0, -vector.x),
		&"right": maxf(0.0, vector.x),
	}
	for action in MOVE_ACTIONS:
		var strength: float = float(values[action])
		if strength > 0.001:
			Input.action_press(action, strength)
		else:
			Input.action_release(action)


func _release_movement_actions() -> void:
	for action in MOVE_ACTIONS:
		Input.action_release(action)


func _refresh_other_gesture() -> void:
	if _other_touches.has(_joystick_touch):
		_other_touches.erase(_joystick_touch)
	if _other_touches.size() >= 2:
		_orbit_touch = -1
		_pinch_distance = _current_pinch_distance()
		_pinch_accum = 0.0
	elif _other_touches.size() == 1:
		_orbit_touch = int(_other_touches.keys()[0])
		_pinch_distance = -1.0
		_pinch_accum = 0.0
	else:
		_orbit_touch = -1
		_pinch_distance = -1.0
		_pinch_accum = 0.0


func _current_pinch_distance() -> float:
	if _other_touches.size() < 2:
		return -1.0
	var keys := _other_touches.keys()
	keys.sort()
	var first := _other_touches[keys[0]] as Vector2
	var second := _other_touches[keys[1]] as Vector2
	return first.distance_to(second)


func _update_pinch() -> void:
	var distance := _current_pinch_distance()
	if distance < 0.0:
		return
	if _pinch_distance < 0.0:
		_pinch_distance = distance
		return
	var delta := distance - _pinch_distance
	_pinch_distance = distance
	_pinch_accum += delta
	while absf(_pinch_accum) >= pinch_step_pixels:
		if _pinch_accum > 0.0:
			_emit_zoom_wheel(true)
			_pinch_accum -= pinch_step_pixels
		else:
			_emit_zoom_wheel(false)
			_pinch_accum += pinch_step_pixels


func _emit_orbit_motion(relative: Vector2) -> void:
	if relative == Vector2.ZERO:
		return
	var motion := InputEventMouseMotion.new()
	motion.position = _screen_size() * 0.5
	motion.relative = relative
	# in_local_coords=true keeps the relative drag in logical touch pixels and
	# dispatches synchronously to the original player controller _input handler.
	get_viewport().push_input(motion, true)


func _emit_zoom_wheel(zoom_in: bool) -> void:
	for pressed in [true, false]:
		var wheel := InputEventMouseButton.new()
		wheel.button_index = MOUSE_BUTTON_WHEEL_UP if zoom_in else MOUSE_BUTTON_WHEEL_DOWN
		wheel.pressed = bool(pressed)
		wheel.position = _screen_size() * 0.5
		get_viewport().push_input(wheel, true)


func _cancel_all_touches() -> void:
	_joystick_touch = -1
	_joystick_vector = Vector2.ZERO
	_other_touches.clear()
	_orbit_touch = -1
	_pinch_distance = -1.0
	_pinch_accum = 0.0
	_zoom_button_touches.clear()
	_release_movement_actions()
	if is_inside_tree():
		queue_redraw()


func _draw() -> void:
	var font: Font = ThemeDB.fallback_font
	var screen := _screen_size()
	var center := get_joystick_center()

	draw_circle(center, joystick_radius, Color(0.06, 0.08, 0.12, 0.34))
	draw_arc(center, joystick_radius, 0.0, TAU, 56, Color(1.0, 1.0, 1.0, 0.58), 3.0, true)
	var knob_center := center + _joystick_vector * (joystick_radius * 0.62)
	draw_circle(knob_center, joystick_radius * 0.34, Color(0.16, 0.24, 0.34, 0.72))
	draw_arc(knob_center, joystick_radius * 0.34, 0.0, TAU, 40, Color(1.0, 1.0, 1.0, 0.92), 2.5, true)

	var rects := get_zoom_button_rects()
	var in_rect := rects[&"in"] as Rect2
	var out_rect := rects[&"out"] as Rect2
	_draw_zoom_button(font, in_rect, "+")
	_draw_zoom_button(font, out_rect, "-")

	var hint := "Move: left stick  |  Look: drag  |  Zoom: pinch or +/-"
	draw_string(
		font,
		Vector2(edge_margin, edge_margin + 22.0),
		hint,
		HORIZONTAL_ALIGNMENT_LEFT,
		maxf(1.0, screen.x - edge_margin * 2.0 - zoom_button_size * 2.0 - zoom_button_gap - 16.0),
		15,
		Color(1.0, 1.0, 1.0, 0.82)
	)


func _draw_zoom_button(font: Font, rect: Rect2, label: String) -> void:
	draw_circle(rect.get_center(), rect.size.x * 0.5, Color(0.06, 0.08, 0.12, 0.46))
	draw_arc(rect.get_center(), rect.size.x * 0.5, 0.0, TAU, 40, Color(1.0, 1.0, 1.0, 0.72), 2.5, true)
	draw_string(
		font,
		Vector2(rect.position.x, rect.position.y + rect.size.y * 0.72),
		label,
		HORIZONTAL_ALIGNMENT_CENTER,
		rect.size.x,
		32,
		Color(1.0, 1.0, 1.0, 0.95)
	)
