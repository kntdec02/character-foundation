class_name CharacterPlaygroundUI
extends CanvasLayer

## Touch-friendly procedural UI for the character playground. All gameplay
## actions go through the public typed APIs of the controller, camera rig, rig,
## appearance manager and performance manager. UI controls consume touch input
## at the GUI level, keeping CharacterTouchControls' _unhandled_input gestures
## isolated from taps on panels/buttons.

const TAB_IDS: Array[StringName] = [&"movement", &"camera", &"pose", &"appearance", &"performance", &"debug"]
const TAB_LABELS := {
	&"movement": "Movement",
	&"camera": "Camera",
	&"pose": "Pose",
	&"appearance": "Appearance",
	&"performance": "Performance",
	&"debug": "Debug",
}
const CAPABILITY_OPTIONS := [
	["can_move", "Allow movement"],
	["can_jump", "Allow jump"],
	["can_dash", "Allow dash"],
	["can_move_to", "Allow MoveTo"],
	["can_follow", "Allow Follow"],
]
const BODY_PARAMETER_ROWS := [
	["height", "Height"],
	["limb_length", "Limb length"],
	["body_width", "Body width"],
	["head_size", "Head size"],
]
const COLOR_ROWS := [
	["hair", "Hair tint"],
	["eyes", "Eye tint"],
	["skin", "Skin tint"],
]
const ACCENT := Color(1.0, 0.61, 0.72, 1.0)
const MINT := Color(0.64, 0.92, 0.84, 1.0)
const TEXT_COLOR := Color(0.94, 0.92, 0.96, 1.0)
const MUTED := Color(0.72, 0.73, 0.82, 1.0)

var _playground: CharacterPlayground
var _player: CharacterController
var _world: CharacterPlaygroundWorld
var _rig: CharacterRig
var _camera: OrbitCameraRig
var _appearance: AppearanceManager
var _performance: PerformanceManager
var _touch: CharacterTouchControls
var _driver: CharacterInputDriver
var _overlay: CharacterPlaygroundDebugOverlay

var _root: Control
var _top_bar: PanelContainer
var _top_box: HBoxContainer
var _panel: PanelContainer
var _show_button: Button
var _result_label: Label
var _scroll: ScrollContainer
var _scroll_content: VBoxContainer
var _content_holders: Dictionary = {}
var _tab_buttons: Dictionary = {}
var _tab_group: ButtonGroup
var _active_tab: StringName = &"movement"
var _ui_visible: bool = true
var _refresh_timer: float = 0.0
var _updating_ui: bool = false
var _config_draft: CharacterMovementConfig
var _last_banner_result: CharacterCommandResult

# Movement tab
var _movement_status: Label
var _cap_checks: Dictionary = {}

# Camera tab
var _camera_status: Label
var _camera_sliders: Dictionary = {}
var _camera_value_labels: Dictionary = {}

# Pose tab
var _pose_status: Label
var _joint_option: OptionButton
var _joint_bone_names: Array[StringName] = []
var _selected_joint: StringName = &"Head"
var _joint_sliders: Array[HSlider] = []
var _joint_axis_labels: Array[Label] = []
var _pose_secondary_check: CheckButton
var _pose_foot_check: CheckButton

# Appearance tab
var _appearance_status: Label
var _appearance_asset_info: Label
var _slot_options: Dictionary = {}
var _slot_asset_ids: Dictionary = {}
var _color_buttons: Dictionary = {}
var _body_sliders: Dictionary = {}
var _body_value_labels: Dictionary = {}
var _morph_names: Array[StringName] = []
var _morph_option: OptionButton
var _morph_slider: HSlider
var _morph_value_label: Label
var _morph_selected_index: int = 0

# Performance tab
var _perf_desc: Label
var _perf_stats: Label
var _perf_show_accessories_check: CheckButton
var _perf_secondary_check: CheckButton
var _perf_foot_check: CheckButton

# Debug tab
var _debug_status: Label
var _debug_rejected: Label
var _debug_overlay_check: CheckButton


func _ready() -> void:
	_ensure_refs()
	_build_theme_and_root()
	_layout_ui()
	if not get_viewport().size_changed.is_connected(_layout_ui):
		get_viewport().size_changed.connect(_layout_ui)
	if _player != null:
		if not _player.command_processed.is_connected(_on_command_result):
			_player.command_processed.connect(_on_command_result)
		if not _player.move_to_finished.is_connected(_on_command_result):
			_player.move_to_finished.connect(_on_command_result)
	if _performance != null and not _performance.stats_updated.is_connected(_on_stats_updated):
		_performance.stats_updated.connect(_on_stats_updated)
	if _playground != null and not _playground.debug_overlay_toggled.is_connected(_on_overlay_toggled_external):
		_playground.debug_overlay_toggled.connect(_on_overlay_toggled_external)
	if _touch != null:
		_touch.set_ui_blocker(Callable(self, "is_screen_point_blocked"))
	set_process(true)


func is_screen_point_blocked(screen_point: Vector2) -> bool:
	## UI exclusion region queried by CharacterTouchControls for new touches.
	if _ui_visible:
		if _top_bar != null and _top_bar.is_visible_in_tree() and _top_bar.get_global_rect().has_point(screen_point):
			return true
		if _panel != null and _panel.is_visible_in_tree() and _panel.get_global_rect().has_point(screen_point):
			return true
	elif _show_button != null and _show_button.is_visible_in_tree() and _show_button.get_global_rect().has_point(screen_point):
		return true
	return false


func _ensure_refs() -> void:
	_playground = get_parent() as CharacterPlayground
	if _playground == null:
		push_error("CharacterPlaygroundUI must be a child of CharacterPlayground.")
		return
	_player = _playground.get_player()
	_world = _playground.get_world()
	_overlay = _playground.get_debug_overlay()
	if _player == null:
		return
	_rig = _player.get_model_pivot()
	_camera = _player.get_camera_rig()
	_appearance = _player.get_node_or_null("Appearance") as AppearanceManager
	_performance = _player.get_node_or_null("Performance") as PerformanceManager
	_touch = _player.get_node_or_null("TouchLayer/TouchControls") as CharacterTouchControls
	_driver = _player.get_node_or_null("InputDriver") as CharacterInputDriver
	_config_draft = _player.movement_config.duplicate(true) as CharacterMovementConfig


# ---------------------------------------------------------------------------
# Theme / construction helpers
# ---------------------------------------------------------------------------

func _stylebox(bg: Color, border: Color, radius: int = 10, pad_h: int = 10, pad_v: int = 7, border_width: int = 1) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_width)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = pad_h
	sb.content_margin_right = pad_h
	sb.content_margin_top = pad_v
	sb.content_margin_bottom = pad_v
	return sb


func _make_theme() -> Theme:
	var theme := Theme.new()
	theme.default_font_size = 16
	theme.set_stylebox("normal", "Button", _stylebox(Color(0.14, 0.15, 0.21, 0.96), Color(0.31, 0.33, 0.44, 0.95), 10, 10, 8))
	theme.set_stylebox("hover", "Button", _stylebox(Color(0.2, 0.21, 0.3, 0.98), ACCENT, 10, 10, 8))
	theme.set_stylebox("pressed", "Button", _stylebox(Color(0.36, 0.18, 0.27, 0.98), ACCENT, 10, 10, 8))
	theme.set_stylebox("disabled", "Button", _stylebox(Color(0.11, 0.12, 0.16, 0.7), Color(0.24, 0.25, 0.32, 0.7), 10, 10, 8))
	theme.set_stylebox("focus", "Button", _stylebox(Color(0, 0, 0, 0), ACCENT, 10, 10, 8, 2))
	theme.set_color("font_color", "Button", TEXT_COLOR)
	theme.set_color("font_hover_color", "Button", Color(1.0, 0.93, 0.96, 1.0))
	theme.set_color("font_pressed_color", "Button", Color(1.0, 1.0, 1.0, 1.0))
	theme.set_color("font_focus_color", "Button", Color(1.0, 1.0, 1.0, 1.0))
	theme.set_color("font_disabled_color", "Button", Color(0.55, 0.56, 0.64, 0.8))
	theme.set_font_size("font_size", "Button", 16)
	theme.set_stylebox("panel", "PanelContainer", _stylebox(Color(0.055, 0.06, 0.095, 0.95), Color(0.31, 0.31, 0.44, 0.8), 14, 12, 10))
	theme.set_stylebox("panel", "PopupMenu", _stylebox(Color(0.09, 0.1, 0.15, 0.99), Color(0.4, 0.4, 0.55, 0.9), 8, 6, 6))
	theme.set_color("font_color", "PopupMenu", TEXT_COLOR)
	theme.set_color("font_hover_color", "PopupMenu", Color(1.0, 0.93, 0.96, 1.0))
	theme.set_font_size("font_size", "PopupMenu", 16)
	theme.set_color("font_color", "Label", TEXT_COLOR)
	theme.set_font_size("font_size", "Label", 16)
	theme.set_color("font_color", "CheckButton", TEXT_COLOR)
	theme.set_color("font_hover_color", "CheckButton", Color(1.0, 0.93, 0.96, 1.0))
	theme.set_font_size("font_size", "CheckButton", 16)
	theme.set_stylebox("normal", "OptionButton", _stylebox(Color(0.14, 0.15, 0.21, 0.96), Color(0.31, 0.33, 0.44, 0.95), 10, 10, 7))
	theme.set_stylebox("hover", "OptionButton", _stylebox(Color(0.2, 0.21, 0.3, 0.98), ACCENT, 10, 10, 7))
	theme.set_stylebox("pressed", "OptionButton", _stylebox(Color(0.36, 0.18, 0.27, 0.98), ACCENT, 10, 10, 7))
	theme.set_stylebox("focus", "OptionButton", _stylebox(Color(0, 0, 0, 0), ACCENT, 10, 10, 7, 2))
	theme.set_color("font_color", "OptionButton", TEXT_COLOR)
	theme.set_font_size("font_size", "OptionButton", 16)
	theme.set_stylebox("panel", "ScrollContainer", StyleBoxEmpty.new())
	return theme


func _label(text: String, node_name: String = "", font_size: int = 16, color: Color = TEXT_COLOR) -> Label:
	var label := Label.new()
	label.text = text
	if node_name != "":
		label.name = StringName(node_name)
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label


func _section(parent: Control, text: String) -> Label:
	var label := _label(text, "", 17, ACCENT)
	label.custom_minimum_size = Vector2(0, 26)
	parent.add_child(label)
	return label


func _note(parent: Control, text: String) -> Label:
	var label := _label(text, "", 14, MUTED)
	parent.add_child(label)
	return label


func _row(parent: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 8)
	parent.add_child(row)
	return row


func _make_button(parent: Control, text: String, node_name: String, callback: Callable, expand: bool = true, min_size: Vector2 = Vector2(0, 46)) -> Button:
	var button := Button.new()
	button.text = text
	button.name = StringName(node_name)
	button.custom_minimum_size = min_size
	button.clip_text = true
	if expand:
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if callback.is_valid():
		button.pressed.connect(callback)
	parent.add_child(button)
	return button


func _make_check(parent: Control, text: String, node_name: String, callback: Callable, pressed: bool = false) -> CheckButton:
	var check := CheckButton.new()
	check.text = text
	check.name = StringName(node_name)
	check.button_pressed = pressed
	check.custom_minimum_size = Vector2(0, 42)
	check.add_theme_font_size_override("font_size", 16)
	if callback.is_valid():
		check.toggled.connect(callback)
	parent.add_child(check)
	return check


func _make_slider_row(parent: Control, caption: String, min_value: float, max_value: float, step: float, value: float, callback: Callable, node_name: String) -> Array:
	var row := _row(parent)
	var caption_label := _label(caption, "", 15, MUTED)
	caption_label.custom_minimum_size = Vector2(72, 0)
	caption_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	row.add_child(caption_label)
	var slider := HSlider.new()
	slider.name = StringName(node_name)
	slider.min_value = min_value
	slider.max_value = max_value
	slider.step = step
	slider.value = value
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.custom_minimum_size = Vector2(120, 40)
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if callback.is_valid():
		slider.value_changed.connect(callback)
	row.add_child(slider)
	var value_label := _label("%.2f" % value, "", 14, TEXT_COLOR)
	value_label.custom_minimum_size = Vector2(54, 0)
	value_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(value_label)
	return [slider, value_label]


func _new_tab_holder(tab: StringName) -> VBoxContainer:
	var holder := VBoxContainer.new()
	holder.name = StringName("TabContent_%s" % String(tab))
	holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	holder.add_theme_constant_override("separation", 8)
	holder.mouse_filter = Control.MOUSE_FILTER_STOP
	holder.visible = false
	_scroll_content.add_child(holder)
	_content_holders[tab] = holder
	return holder


# ---------------------------------------------------------------------------
# Root layout
# ---------------------------------------------------------------------------

func _build_theme_and_root() -> void:
	_root = Control.new()
	_root.name = &"UIRoot"
	_root.theme = _make_theme()
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_top_bar = PanelContainer.new()
	_top_bar.name = &"TopBar"
	_top_bar.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(_top_bar)
	_top_bar.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_top_bar.offset_left = 8.0
	_top_bar.offset_right = -8.0
	_top_bar.offset_top = 8.0
	_top_bar.offset_bottom = 68.0
	_top_box = HBoxContainer.new()
	_top_box.add_theme_constant_override("separation", 8)
	_top_box.mouse_filter = Control.MOUSE_FILTER_STOP
	_top_bar.add_child(_top_box)
	var title := _label("ROSALIE PLAYGROUND", "", 18, ACCENT)
	title.autowrap_mode = TextServer.AUTOWRAP_OFF
	title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_top_box.add_child(title)
	var tab_scroll := ScrollContainer.new()
	tab_scroll.name = &"TabScroll"
	tab_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tab_scroll.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tab_scroll.custom_minimum_size = Vector2(0, 50)
	tab_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	tab_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	tab_scroll.mouse_filter = Control.MOUSE_FILTER_STOP
	_top_box.add_child(tab_scroll)
	var tab_box := HBoxContainer.new()
	tab_box.name = &"TabButtons"
	tab_box.add_theme_constant_override("separation", 6)
	tab_scroll.add_child(tab_box)
	_tab_group = ButtonGroup.new()
	for tab in TAB_IDS:
		var button := Button.new()
		button.name = StringName("Tab_%s" % String(tab))
		button.text = String(TAB_LABELS[tab])
		button.toggle_mode = true
		button.button_group = _tab_group
		button.custom_minimum_size = Vector2(108, 46)
		button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		button.add_theme_font_size_override("font_size", 16)
		button.pressed.connect(_show_tab.bind(tab))
		tab_box.add_child(button)
		_tab_buttons[tab] = button
	_make_button(_top_box, "Safe reset", "ButtonSafeReset", Callable(self, "_on_safe_reset_pressed"), false, Vector2(108, 46))
	_make_button(_top_box, "Hide UI", "ButtonHideUI", Callable(self, "_on_hide_ui_pressed"), false, Vector2(86, 46))

	_panel = PanelContainer.new()
	_panel.name = &"MainPanel"
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_panel.anchor_left = 1.0
	_panel.anchor_right = 1.0
	_panel.anchor_top = 0.0
	_panel.anchor_bottom = 0.0
	_root.add_child(_panel)
	var panel_box := VBoxContainer.new()
	panel_box.add_theme_constant_override("separation", 8)
	_panel.add_child(panel_box)
	_result_label = _label("Last: no commands yet.", "ResultBanner", 15, MINT)
	_result_label.custom_minimum_size = Vector2(0, 34)
	panel_box.add_child(_result_label)
	_scroll = ScrollContainer.new()
	_scroll.name = &"PanelScroll"
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_scroll.follow_focus = false
	_scroll.mouse_filter = Control.MOUSE_FILTER_STOP
	_scroll.custom_minimum_size = Vector2(0, 160)
	panel_box.add_child(_scroll)
	_scroll_content = VBoxContainer.new()
	_scroll_content.name = &"PanelContent"
	_scroll_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll_content.add_theme_constant_override("separation", 8)
	_scroll_content.mouse_filter = Control.MOUSE_FILTER_PASS
	_scroll.add_child(_scroll_content)

	_show_button = Button.new()
	_show_button.name = &"ButtonShowUI"
	_show_button.text = "Show UI"
	_show_button.visible = false
	_show_button.custom_minimum_size = Vector2(112, 46)
	_show_button.pressed.connect(_on_show_ui_pressed)
	_root.add_child(_show_button)
	_show_button.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_show_button.offset_left = -126.0
	_show_button.offset_right = -12.0
	_show_button.offset_top = 12.0
	_show_button.offset_bottom = 58.0

	_build_movement_tab()
	_build_camera_tab()
	_build_pose_tab()
	_build_appearance_tab()
	_build_performance_tab()
	_build_debug_tab()
	_show_tab(&"movement")
	_set_ui_visible(true)


func _layout_ui() -> void:
	if _root == null or not is_inside_tree():
		return
	var screen := get_viewport().get_visible_rect().size
	if screen.x <= 1.0 or screen.y <= 1.0:
		return
	var panel_width := clampf(screen.x * 0.37, 340.0, 460.0)
	var panel_top := 76.0
	var bottom_limit := screen.y - 290.0
	if _touch != null:
		bottom_limit = _touch.get_button_center(&"run").y - _touch.get_button_radius(&"run") - 14.0
	var panel_height := clampf(bottom_limit - panel_top, 190.0, 560.0)
	_panel.offset_left = -panel_width - 12.0
	_panel.offset_right = -12.0
	_panel.offset_top = panel_top
	_panel.offset_bottom = panel_top + panel_height


func _show_tab(tab: StringName) -> void:
	if not _content_holders.has(tab):
		return
	_active_tab = tab
	for key in _content_holders:
		(_content_holders[key] as Control).visible = key == tab
	var button := _tab_buttons.get(tab) as Button
	if button != null and not button.button_pressed:
		button.set_pressed_no_signal(true)
	_scroll.scroll_vertical = 0
	_refresh_active_tab()


func _set_ui_visible(visible_value: bool) -> void:
	_ui_visible = visible_value
	_top_bar.visible = visible_value
	_panel.visible = visible_value
	_show_button.visible = not visible_value
	if visible_value:
		_refresh_active_tab()


func _on_hide_ui_pressed() -> void:
	_set_ui_visible(false)


func _on_show_ui_pressed() -> void:
	_set_ui_visible(true)


func _on_safe_reset_pressed() -> void:
	if _playground != null:
		_show_result(_playground.safe_reset())


# ---------------------------------------------------------------------------
# Movement tab
# ---------------------------------------------------------------------------

func _build_movement_tab() -> void:
	var holder := _new_tab_holder(&"movement")
	_movement_status = _label("", "MovementStatus", 15, TEXT_COLOR)
	holder.add_child(_movement_status)
	_section(holder, "Direct commands")
	var row1 := _row(holder)
	_make_button(row1, "Jump", "ButtonJump", Callable(self, "_on_jump_pressed"))
	_make_button(row1, "Dash", "ButtonDash", Callable(self, "_on_dash_pressed"))
	_make_button(row1, "Stop", "ButtonStop", Callable(self, "_on_stop_pressed"))
	var row2 := _row(holder)
	_make_button(row2, "MoveTo +fwd 2.5m", "ButtonMoveToForward", Callable(self, "_on_move_to_forward_pressed"))
	_make_button(row2, "MoveTo orb", "ButtonMoveToOrb", Callable(self, "_on_move_to_orb_pressed"))
	var row3 := _row(holder)
	_make_button(row3, "Face cam fwd", "ButtonFaceCamera", Callable(self, "_on_face_camera_pressed"))
	_make_button(row3, "Face opposite", "ButtonFaceOpposite", Callable(self, "_on_face_opposite_pressed"))
	_note(holder, "Move()/MoveTo() return accepted/clamped/blocked/unsupported outcomes. MoveTo is bounded straight-line motion with wall, height and restricted-zone validation (not navigation mesh pathfinding).")
	_section(holder, "Capability flags")
	for entry in CAPABILITY_OPTIONS:
		var prop: String = entry[0]
		var callback := Callable(self, "_on_capability_toggled").bind(prop)
		var check := _make_check(holder, String(entry[1]), "Cap_%s" % prop, callback, bool(_config_draft.get(prop)))
		_cap_checks[prop] = check
	_note(holder, "Climb is intentionally unsupported for this character; disable capability flags to verify UNSUPPORTED responses in the result banner.")


func _on_jump_pressed() -> void:
	if _player != null:
		_player.Jump()


func _on_dash_pressed() -> void:
	if _player != null:
		_player.Dash()


func _on_stop_pressed() -> void:
	if _player != null:
		_player.Stop()


func _on_move_to_forward_pressed() -> void:
	if _player == null or _rig == null:
		return
	var forward := _rig.global_transform.basis.z
	forward.y = 0.0
	if forward.length_squared() < 0.0001:
		forward = Vector3(0, 0, 1)
	forward = forward.normalized()
	var target := _player.global_position + forward * 2.5
	target.y = _player.global_position.y
	_player.MoveTo(target)


func _on_move_to_orb_pressed() -> void:
	if _player == null or _world == null:
		return
	var orb := _world.get_look_target_node().global_position
	var target := Vector3(orb.x, _player.global_position.y, orb.z)
	_player.MoveTo(target)


func _on_face_camera_pressed() -> void:
	if _player != null and _camera != null:
		_player.Face(_camera.GetForward())


func _on_face_opposite_pressed() -> void:
	if _player != null and _camera != null:
		_player.Face(-_camera.GetForward())


func _on_capability_toggled(pressed: bool, prop: String) -> void:
	if _updating_ui or _player == null or _config_draft == null:
		return
	_config_draft.set(prop, pressed)
	var result := _player.ApplyMovementConfig(_config_draft)
	_config_draft = _player.movement_config.duplicate(true) as CharacterMovementConfig
	_show_result(result)
	_refresh_active_tab()


func _refresh_movement_tab() -> void:
	if _player == null or _rig == null:
		return
	var cfg := _player.movement_config
	var move_to_text := "idle"
	if _player.is_move_to_active():
		move_to_text = "active -> %s" % str(_player.get_move_to_target())
	_movement_status.text = "State: %s | speed %.2f m/s (h) | floor: %s | dash cd %.2f s | anim: %s (%s)\nMoveTo: %s\nWalk %.2f / Run %.2f m/s | Jump %.2f m | caps: move=%s jump=%s dash=%s moveTo=%s follow=%s\nRejected/blocked commands are listed in Debug." % [
		String(_player.get_state_name()), _player.get_horizontal_speed(), str(_player.is_on_floor()),
		_player.get_dash_cooldown_remaining(),
		String(_player.get_locomotion().get_current_animation()) if _player.get_locomotion() != null else "?",
		_player.get_locomotion().get_state_name() if _player.get_locomotion() != null else "?",
		move_to_text, cfg.walk_speed, cfg.run_speed, cfg.jump_height,
		str(cfg.can_move), str(cfg.can_jump), str(cfg.can_dash), str(cfg.can_move_to), str(cfg.can_follow),
	]


# ---------------------------------------------------------------------------
# Camera tab
# ---------------------------------------------------------------------------

func _build_camera_tab() -> void:
	var holder := _new_tab_holder(&"camera")
	_camera_status = _label("", "CameraStatus", 15, TEXT_COLOR)
	holder.add_child(_camera_status)
	_section(holder, "Presets")
	var row1 := _row(holder)
	for preset in [&"back", &"front", &"left", &"right"]:
		var label := String(preset).capitalize()
		_make_button(row1, label, "ButtonCameraPreset_%s" % String(preset), Callable(self, "_on_camera_preset_pressed").bind(preset))
	var row2 := _row(holder)
	_make_button(row2, "Reset camera", "ButtonCameraReset", Callable(self, "_on_camera_reset_pressed"))
	_make_button(row2, "Zoom in", "ButtonZoomIn", Callable(self, "_on_zoom_pressed").bind(-0.5))
	_make_button(row2, "Zoom out", "ButtonZoomOut", Callable(self, "_on_zoom_pressed").bind(0.5))
	_section(holder, "Yaw / pitch / distance")
	var yaw_row := _make_slider_row(holder, "Yaw", 0.0, 360.0, 1.0, 0.0, Callable(self, "_on_camera_slider_changed").bind("yaw"), "CameraSliderYaw")
	_camera_sliders["yaw"] = yaw_row[0]
	_camera_value_labels["yaw"] = yaw_row[1]
	var min_pitch := _camera.min_pitch_degrees if _camera != null else -55.0
	var max_pitch := _camera.max_pitch_degrees if _camera != null else 70.0
	var pitch_row := _make_slider_row(holder, "Pitch", min_pitch, max_pitch, 1.0, 12.0, Callable(self, "_on_camera_slider_changed").bind("pitch"), "CameraSliderPitch")
	_camera_sliders["pitch"] = pitch_row[0]
	_camera_value_labels["pitch"] = pitch_row[1]
	var min_dist := _camera.min_distance if _camera != null else 1.2
	var max_dist := _camera.max_distance if _camera != null else 8.0
	var dist_row := _make_slider_row(holder, "Distance", min_dist, max_dist, 0.05, 3.6, Callable(self, "_on_camera_slider_changed").bind("distance"), "CameraSliderDistance")
	_camera_sliders["distance"] = dist_row[0]
	_camera_value_labels["distance"] = dist_row[1]
	_note(holder, "Camera orbit is independent: full 360 yaw, configurable pitch limits, smooth clamped zoom and SpringArm collision. Orbiting never rotates an idle character. On screen: drag an empty area to orbit, pinch or use the wheel/right stick to zoom.")


func _on_camera_preset_pressed(preset: StringName) -> void:
	if _camera == null:
		return
	_show_result(_camera.SetPreset(preset))
	_refresh_active_tab()


func _on_camera_reset_pressed() -> void:
	if _camera == null:
		return
	_show_result(_camera.ResetCamera())
	_refresh_active_tab()


func _on_zoom_pressed(delta: float) -> void:
	if _camera == null:
		return
	_show_result(_camera.Zoom(delta))
	_refresh_active_tab()


func _on_camera_slider_changed(value: float, which: String) -> void:
	if _updating_ui or _camera == null:
		return
	match which:
		"yaw":
			_show_result(_camera.SetYawDegrees(value))
		"pitch":
			_show_result(_camera.SetPitchDegrees(value))
		"distance":
			_show_result(_camera.SetDistance(value))
	_refresh_active_tab()


func _refresh_camera_tab() -> void:
	if _camera == null:
		return
	_camera_status.text = "Yaw %.1f deg | Pitch %.1f deg | Distance target %.2f m / actual %.2f m | pitch limits [%.0f, %.0f] deg\nNo character rotation is applied by the camera." % [
		_camera.GetYawDegrees(), _camera.GetPitchDegrees(), _camera.GetTargetDistance(), _camera.GetActualDistance(),
		_camera.min_pitch_degrees, _camera.max_pitch_degrees,
	]
	_updating_ui = true
	(_camera_sliders["yaw"] as HSlider).value = _camera.GetYawDegrees()
	(_camera_sliders["pitch"] as HSlider).value = _camera.GetPitchDegrees()
	(_camera_sliders["distance"] as HSlider).value = _camera.GetTargetDistance()
	_updating_ui = false
	(_camera_value_labels["yaw"] as Label).text = "%.0f deg" % _camera.GetYawDegrees()
	(_camera_value_labels["pitch"] as Label).text = "%.0f deg" % _camera.GetPitchDegrees()
	(_camera_value_labels["distance"] as Label).text = "%.2f m" % _camera.GetTargetDistance()


# ---------------------------------------------------------------------------
# Pose tab
# ---------------------------------------------------------------------------

func _build_pose_tab() -> void:
	var holder := _new_tab_holder(&"pose")
	_pose_status = _label("", "PoseStatus", 15, TEXT_COLOR)
	holder.add_child(_pose_status)
	_section(holder, "Joint pose (rest-local additive Euler degrees)")
	var joint_row := _row(holder)
	var joint_label := _label("Joint", "", 15, MUTED)
	joint_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	joint_label.custom_minimum_size = Vector2(56, 0)
	joint_row.add_child(joint_label)
	_joint_option = OptionButton.new()
	_joint_option.name = &"JointOption"
	_joint_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_joint_option.custom_minimum_size = Vector2(0, 44)
	_joint_option.clip_text = true
	joint_row.add_child(_joint_option)
	_joint_bone_names.clear()
	if _rig != null:
		for bone_key in _rig.get_joint_profiles().keys():
			_joint_bone_names.append(StringName(String(bone_key)))
	_joint_bone_names.sort_custom(func(a: StringName, b: StringName) -> bool: return String(a) < String(b))
	for i in _joint_bone_names.size():
		_joint_option.add_item(String(_joint_bone_names[i]), i)
		if _joint_bone_names[i] == &"Head":
			_selected_joint = &"Head"
			_joint_option.select(i)
	_joint_option.item_selected.connect(_on_joint_selected)
	var axis_names: Array[String] = ["X", "Y", "Z"]
	for axis_index in 3:
		var axis_name: String = axis_names[axis_index]
		var slider_row := _make_slider_row(holder, "Rot %s" % axis_name, -180.0, 180.0, 1.0, 0.0, Callable(self, "_on_joint_axis_changed").bind(axis_index), "JointAxis%s" % axis_name)
		_joint_sliders.append(slider_row[0] as HSlider)
		_joint_axis_labels.append(slider_row[1] as Label)
	var row_apply := _row(holder)
	_make_button(row_apply, "Apply pose", "ButtonApplyJointPose", Callable(self, "_on_apply_joint_pressed"))
	_make_button(row_apply, "Clear joint", "ButtonClearJointPose", Callable(self, "_on_clear_joint_pressed"))
	var row_quick1 := _row(holder)
	_make_button(row_quick1, "Head 120 deg", "ButtonQuickHead", Callable(self, "_on_quick_pose_pressed").bind(&"Head", Vector3(120, 0, 0)))
	_make_button(row_quick1, "Knee -120 deg", "ButtonQuickKnee", Callable(self, "_on_quick_pose_pressed").bind(&"Shin.L", Vector3(-120, 0, 0)))
	_make_button(row_quick1, "Elbow 160 deg", "ButtonQuickElbow", Callable(self, "_on_quick_pose_pressed").bind(&"Lower_Arm.L", Vector3(160, 0, 0)))
	_section(holder, "Look-at / aim")
	var row_look := _row(holder)
	_make_button(row_look, "Look at orb", "ButtonLookAtOrb", Callable(self, "_on_look_at_orb_pressed"))
	_make_button(row_look, "Aim head orb", "ButtonAimHeadOrb", Callable(self, "_on_aim_head_orb_pressed"))
	_make_button(row_look, "Auto look", "ButtonAutoLook", Callable(self, "_on_auto_look_pressed"))
	_section(holder, "Arm reach IK")
	var row_reach := _row(holder)
	_make_button(row_reach, "Reach L side", "ButtonReachLeft", Callable(self, "_on_reach_pressed").bind(&"left", false))
	_make_button(row_reach, "Reach R far", "ButtonReachRightFar", Callable(self, "_on_reach_pressed").bind(&"right", true))
	_make_button(row_reach, "Release arms", "ButtonReleaseArms", Callable(self, "_on_release_arms_pressed"))
	_section(holder, "Feet / secondary motion")
	var row_feet := _row(holder)
	_make_button(row_feet, "Lift foot L target", "ButtonFootTargetLeft", Callable(self, "_on_foot_target_pressed"))
	_make_button(row_feet, "Release feet", "ButtonReleaseFeet", Callable(self, "_on_release_feet_pressed"))
	_pose_foot_check = _make_check(holder, "Foot placement IK (raycast)", "PoseFootPlacementCheck", Callable(self, "_on_pose_foot_toggled"), false)
	_pose_secondary_check = _make_check(holder, "Secondary motion (hair, springs, eyes)", "PoseSecondaryCheck", Callable(self, "_on_pose_secondary_toggled"), true)
	_note(holder, "Limits are applied in the final PoseGuard pass on both skeletons after secondary/look-at motion. Requesting beyond a limit (quick buttons) returns CLAMPED; unknown bones/axes return UNSUPPORTED/BLOCKED. Elbow/knee use measured hinge axes; other joints use swing/twist. IK targets beyond reach return CLAMPED.")


func _on_joint_selected(index: int) -> void:
	if index < 0 or index >= _joint_bone_names.size():
		return
	_selected_joint = _joint_bone_names[index]
	_updating_ui = true
	for slider in _joint_sliders:
		slider.value = 0.0
	_updating_ui = false
	for label in _joint_axis_labels:
		label.text = "0 deg"
	_refresh_active_tab()


func _on_joint_axis_changed(value: float, axis_index: int) -> void:
	if axis_index >= 0 and axis_index < _joint_axis_labels.size():
		_joint_axis_labels[axis_index].text = "%.0f deg" % value


func _on_apply_joint_pressed() -> void:
	if _rig == null:
		return
	var rotation_deg := Vector3(_joint_sliders[0].value, _joint_sliders[1].value, _joint_sliders[2].value)
	_show_result(_rig.SetJointPose(_selected_joint, rotation_deg))
	_refresh_active_tab()


func _on_clear_joint_pressed() -> void:
	if _rig == null:
		return
	_show_result(_rig.ClearJointPose(_selected_joint))
	_refresh_active_tab()


func _on_quick_pose_pressed(bone_name: StringName, rotation_deg: Vector3) -> void:
	if _rig == null:
		return
	_show_result(_rig.SetJointPose(bone_name, rotation_deg))
	_refresh_active_tab()


func _orb_position() -> Vector3:
	if _world != null and _world.get_look_target_node() != null:
		return _world.get_look_target_node().global_position
	return Vector3(1.4, 1.45, 2.4)


func _on_look_at_orb_pressed() -> void:
	if _rig == null:
		return
	_show_result(_rig.LookAt(_orb_position(), true))
	_refresh_active_tab()


func _on_aim_head_orb_pressed() -> void:
	if _rig == null:
		return
	_show_result(_rig.AimHead(_orb_position(), 1.0))
	_refresh_active_tab()


func _on_auto_look_pressed() -> void:
	if _rig == null:
		return
	_show_result(_rig.ClearLookAt())
	_rig.UpdateAutoLookTargets()
	_refresh_active_tab()


func _on_reach_pressed(hand: StringName, far: bool) -> void:
	if _rig == null or _player == null:
		return
	var basis := _rig.global_transform.basis
	var target: Vector3
	if far:
		target = _player.global_position + basis.z * 2.6 + Vector3.UP * 1.2 - basis.x * 0.22
	else:
		target = _player.global_position + basis.z * 0.28 + basis.x * (0.32 if hand == &"left" else -0.32) + Vector3.UP * 1.18
	_show_result(_rig.Reach(hand, target))
	_refresh_active_tab()


func _on_release_arms_pressed() -> void:
	if _rig == null:
		return
	var left := _rig.ReleaseReach(&"left")
	var right := _rig.ReleaseReach(&"right")
	_show_result(left if left.is_ok() else right)
	_refresh_active_tab()


func _on_foot_target_pressed() -> void:
	if _rig == null or _player == null:
		return
	var skeleton := _rig.get_primary_skeleton()
	if skeleton == null:
		return
	var foot_i := skeleton.find_bone("Foot.L")
	if foot_i < 0:
		_show_result(CharacterCommandResult.unsupported(&"foot_missing", "Foot.L bone missing."))
		return
	var foot_world := skeleton.global_transform * skeleton.get_bone_global_pose(foot_i).origin
	var result := _rig.SetFootTarget(&"left", foot_world + Vector3.UP * 0.18, 1.0)
	_show_result(result)
	_refresh_active_tab()


func _on_release_feet_pressed() -> void:
	if _rig == null:
		return
	var left := _rig.ReleaseFootTarget(&"left")
	var right := _rig.ReleaseFootTarget(&"right")
	_show_result(left if left.is_ok() else right)
	_refresh_active_tab()


func _on_pose_secondary_toggled(pressed: bool) -> void:
	if _updating_ui or _rig == null:
		return
	_show_result(_rig.SetSecondaryEnabled(pressed))
	_refresh_active_tab()


func _on_pose_foot_toggled(pressed: bool) -> void:
	if _updating_ui or _rig == null:
		return
	_show_result(_rig.SetFootPlacementEnabled(pressed))
	_refresh_active_tab()


func _refresh_pose_tab() -> void:
	if _rig == null:
		return
	var state := _rig.GetJointState(_selected_joint)
	var look_paths := _rig.GetLookTargetPaths()
	var reach_info := _rig.GetChainInfo(&"reach_left")
	var foot_info := _rig.GetChainInfo(&"foot_left")
	var lines := "Joint '%s': delta %.1f deg | clamped-if-needed %.1f deg | within=%s | %s\n" % [
		String(_selected_joint), float(state.get("delta_degrees", 0.0)), float(state.get("clamped_delta_degrees", 0.0)),
		str(state.get("within_limit", true)), String(state.get("mode", "?")),
	]
	lines += "Look manual=%s | head target: %s | eyes target: %s\n" % [str(look_paths.get("manual", false)), String(look_paths.get("head", "")), String(look_paths.get("eyes", ""))]
	lines += "Reach L: %s | Foot L: %s\n" % [_compact_chain(reach_info), _compact_chain(foot_info)]
	lines += "Final guards: %d skeletons | clamps counted: %d | secondary=%s foot IK=%s" % [
		_rig.get_guards().size(), _rig.GetTotalClampCount(), str(_rig.is_secondary_enabled()), str(_rig.is_foot_placement_enabled()),
	]
	_pose_status.text = lines
	_updating_ui = true
	_pose_secondary_check.button_pressed = _rig.is_secondary_enabled()
	_pose_foot_check.button_pressed = _rig.is_foot_placement_enabled()
	_updating_ui = false


func _compact_chain(info: Dictionary) -> String:
	if info.is_empty():
		return "inactive"
	if info.has("missing_bone"):
		return "missing bone"
	return "d=%.2f/%.2f m err=%.3f%s" % [float(info.get("distance", 0.0)), float(info.get("reachable", 0.0)), float(info.get("error", 0.0)), " clamped" if bool(info.get("clamped", false)) else ""]


# ---------------------------------------------------------------------------
# Appearance tab
# ---------------------------------------------------------------------------

func _build_appearance_tab() -> void:
	var holder := _new_tab_holder(&"appearance")
	if _appearance == null:
		holder.add_child(_label("Appearance manager is unavailable.", "AppearanceStatus"))
		return
	_appearance_status = _label("", "AppearanceStatus", 15, TEXT_COLOR)
	holder.add_child(_appearance_status)
	_appearance_asset_info = _label("", "AppearanceAssetInfo", 14, MUTED)
	holder.add_child(_appearance_asset_info)
	_section(holder, "Presets (versioned JSON)")
	var preset_row := _row(holder)
	for preset_id in _appearance.get_preset_ids():
		_make_button(preset_row, String(preset_id), "ButtonPreset_%s" % preset_id, Callable(self, "_on_preset_pressed").bind(StringName(preset_id)))
	_make_button(preset_row, "Reset", "ButtonAppearanceReset", Callable(self, "_on_appearance_reset_pressed"))
	_section(holder, "Equipment slots")
	for slot_name in _appearance.get_slots():
		var slot := StringName(slot_name)
		var slot_row := _row(holder)
		var slot_label := _label(String(slot).replace("_", " ").capitalize(), "", 14, MUTED)
		slot_label.custom_minimum_size = Vector2(112, 0)
		slot_label.autowrap_mode = TextServer.AUTOWRAP_OFF
		slot_row.add_child(slot_label)
		var option := OptionButton.new()
		option.name = StringName("SlotOption_%s" % String(slot))
		option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		option.custom_minimum_size = Vector2(0, 44)
		option.clip_text = true
		var ids: Array[StringName] = _appearance.get_asset_ids(slot)
		_slot_asset_ids[slot] = ids
		for i in ids.size():
			var asset := _appearance.get_asset(slot, ids[i])
			option.add_item(String(ids[i]), i)
			option.set_item_metadata(i, ids[i])
			if asset != null:
				option.set_item_tooltip(i, "%s\nLicense: %s\n%s" % [asset.display_name, asset.license, asset.provenance])
		option.item_selected.connect(_on_slot_selected.bind(slot))
		slot_row.add_child(option)
		_slot_options[slot] = option
	var accessory_row := _row(holder)
	_make_button(accessory_row, "Remove accessory", "ButtonUnequipAccessory", Callable(self, "_on_unequip_accessory_pressed"))
	_make_button(accessory_row, "Validate accessory", "ButtonValidateAccessory", Callable(self, "_on_validate_accessory_pressed"))
	_note(holder, "Body, face, hair and fused outfit are validated authored slots with no alternate art, so replacement/removal is rejected explicitly. Accessories genuinely swap: two original primitive test ribbons and an empty slot. No external art is vendored.")
	_section(holder, "Colors (backed by original textures via tint override)")
	for entry in COLOR_ROWS:
		var channel := StringName(entry[0])
		var color_row := _row(holder)
		var color_label := _label(String(entry[1]), "", 15, MUTED)
		color_label.custom_minimum_size = Vector2(96, 0)
		color_label.autowrap_mode = TextServer.AUTOWRAP_OFF
		color_row.add_child(color_label)
		var picker := ColorPickerButton.new()
		picker.name = StringName("Color_%s" % String(channel))
		picker.edit_alpha = false
		picker.custom_minimum_size = Vector2(118, 46)
		picker.size_flags_horizontal = Control.SIZE_SHRINK_END
		picker.color = _appearance.get_color(channel)
		picker.color_changed.connect(_on_color_changed.bind(channel))
		color_row.add_child(picker)
		_color_buttons[channel] = picker
	_make_button(holder, "Reset tints to white", "ButtonResetTints", Callable(self, "_on_reset_tints_pressed"))
	_section(holder, "Body parameters (shared skeleton scale; capsule synchronized)")
	for entry in BODY_PARAMETER_ROWS:
		var param := String(entry[0])
		var limits: Vector2 = AppearanceManager.BODY_PARAMETER_LIMITS[param]
		var current := float(_appearance.get_body_parameters().get(param, 1.0))
		var slider_row := _make_slider_row(holder, String(entry[1]), limits.x, limits.y, 0.01, current, Callable(self, "_on_body_slider_changed").bind(param), "BodyParam_%s" % param)
		_body_sliders[param] = slider_row[0]
		_body_value_labels[param] = slider_row[1]
	_note(holder, "Height/width use bounded Root scale; limb_length scales upper arm/thigh bones; head_size scales Head. Longer/shorter legs are offset against the capsule so feet stay near the ground. Extreme values clamp with CLAMPED.")
	_section(holder, "Facial morph (actual high-poly blend shapes)")
	var morph_row := _row(holder)
	var morph_label := _label("Morph", "", 15, MUTED)
	morph_label.custom_minimum_size = Vector2(72, 0)
	morph_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	morph_row.add_child(morph_label)
	_morph_option = OptionButton.new()
	_morph_option.name = &"MorphOption"
	_morph_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_morph_option.custom_minimum_size = Vector2(0, 44)
	_morph_option.clip_text = true
	_morph_names.clear()
	if _rig != null and _rig.get_face_animator() != null:
		for shape in _rig.get_face_animator().get_morph_shapes():
			_morph_names.append(StringName(shape))
	for i in _morph_names.size():
		_morph_option.add_item(String(_morph_names[i]), i)
		if _morph_names[i] == &"Mounth_Smile":
			_morph_selected_index = i
			_morph_option.select(i)
	if _morph_names.is_empty():
		_morph_option.add_item("No morph shapes available", 0)
		_morph_option.disabled = true
	_morph_option.item_selected.connect(_on_morph_selected)
	morph_row.add_child(_morph_option)
	var morph_slider_row := _make_slider_row(holder, "Weight", 0.0, 1.0, 0.01, 0.0, Callable(self, "_on_morph_slider_changed"), "MorphSlider")
	_morph_slider = morph_slider_row[0] as HSlider
	_morph_value_label = morph_slider_row[1] as Label
	_note(holder, "Only morphs imported on this rig are exposed (34 on high-poly Body_Highpoly; the low-poly LOD has none). Values are additive manual layer weights max-blended with automatic expressions/blinks, clamped to [0, 1].")
	_section(holder, "Data-only JSON save / load")
	var json_row := _row(holder)
	_make_button(json_row, "Save JSON", "ButtonSaveAppearance", Callable(self, "_on_save_appearance_pressed"))
	_make_button(json_row, "Load JSON", "ButtonLoadAppearance", Callable(self, "_on_load_appearance_pressed"))
	_note(holder, "Saves plain JSON (no scripts/resources) at %s. Invalid presets/saves are rejected with a reason and leave the current valid appearance untouched." % AppearanceManager.DEFAULT_SAVE_PATH)


func _on_preset_pressed(preset_id: StringName) -> void:
	if _appearance == null:
		return
	var result := _appearance.LoadPreset(preset_id)
	_show_result(result)
	_refresh_active_tab()


func _on_appearance_reset_pressed() -> void:
	if _appearance == null:
		return
	_show_result(_appearance.ResetAppearance())
	_refresh_active_tab()


func _on_slot_selected(index: int, slot: StringName) -> void:
	if _updating_ui or _appearance == null:
		return
	var option := _slot_options[slot] as OptionButton
	var asset_id: Variant = option.get_item_metadata(index)
	if asset_id == null:
		return
	_show_result(_appearance.Equip(slot, StringName(String(asset_id))))
	_refresh_active_tab()


func _on_unequip_accessory_pressed() -> void:
	if _appearance == null:
		return
	_show_result(_appearance.Unequip(&"accessory"))
	_refresh_active_tab()


func _on_validate_accessory_pressed() -> void:
	if _appearance == null:
		return
	var current := _appearance.get_equipped(&"accessory")
	_show_result(_appearance.ValidateAsset(current, &"accessory"))


func _on_color_changed(color: Color, channel: StringName) -> void:
	if _updating_ui or _appearance == null:
		return
	_show_result(_appearance.SetColor(channel, color))
	_refresh_active_tab()


func _on_reset_tints_pressed() -> void:
	if _appearance == null:
		return
	var last := CharacterCommandResult.accepted(&"tints_reset", "All tint channels reset to white.")
	for channel in AppearanceManager.COLOR_CHANNELS:
		last = _appearance.SetColor(StringName(channel), Color.WHITE)
	_show_result(last)
	_refresh_active_tab()


func _on_body_slider_changed(value: float, param: String) -> void:
	if _updating_ui or _appearance == null:
		return
	_show_result(_appearance.SetBodyParameter(StringName(param), value))
	_refresh_active_tab()


func _on_morph_selected(index: int) -> void:
	if index < 0 or index >= _morph_names.size():
		return
	_morph_selected_index = index
	_sync_morph_slider()
	_refresh_active_tab()


func _on_morph_slider_changed(value: float) -> void:
	if _updating_ui or _appearance == null or _morph_names.is_empty():
		return
	var shape_name := _morph_names[clampi(_morph_selected_index, 0, _morph_names.size() - 1)]
	var result := _appearance.SetBodyParameter(StringName("morph:%s" % String(shape_name)), value)
	_show_result(result)
	_morph_value_label.text = "%.2f" % value
	_refresh_active_tab()


func _on_save_appearance_pressed() -> void:
	if _appearance == null:
		return
	_show_result(_appearance.Save())


func _on_load_appearance_pressed() -> void:
	if _appearance == null:
		return
	_show_result(_appearance.Load())
	_refresh_active_tab()


func _sync_morph_slider() -> void:
	if _morph_slider == null or _morph_names.is_empty():
		return
	var shape_name := String(_morph_names[clampi(_morph_selected_index, 0, _morph_names.size() - 1)])
	var weight := float(_appearance.get_morphs().get(shape_name, 0.0)) if _appearance != null else 0.0
	_updating_ui = true
	_morph_slider.value = weight
	_updating_ui = false
	if _morph_value_label != null:
		_morph_value_label.text = "%.2f" % weight


func _refresh_appearance_tab() -> void:
	if _appearance == null or _appearance_status == null:
		return
	var params := _appearance.get_body_parameters()
	var morphs := _appearance.get_morphs()
	var total_morphs := _morph_names.size()
	_appearance_status.text = "Preset: %s | Accessory: %s | leg offset %.3f m\nRender scales: height %.2f, limb %.2f, width %.2f, head %.2f | active morphs %d / %d\nTint material overrides: skin %d, eyes %d, hair %d | state schema v%d" % [
		String(_appearance.get_active_preset_id()), String(_appearance.get_equipped(&"accessory")), _appearance.get_last_leg_extension(),
		float(params["height"]), float(params["limb_length"]), float(params["body_width"]), float(params["head_size"]),
		morphs.size(), total_morphs,
		_appearance.get_material_override_count(&"skin"), _appearance.get_material_override_count(&"eyes"), _appearance.get_material_override_count(&"hair"),
		AppearanceManager.SCHEMA_VERSION,
	]
	var accessory_id := _appearance.get_equipped(&"accessory")
	var accessory_asset := _appearance.get_asset(&"accessory", accessory_id)
	if accessory_asset != null and accessory_id != &"none":
		_appearance_asset_info.text = "%s | License: %s | Provenance: %s" % [accessory_asset.display_name, accessory_asset.license, accessory_asset.provenance]
	else:
		_appearance_asset_info.text = "Required slots use authored fused assets (validated, non-replaceable). Accessory slot is empty; choose test_ribbon_crimson or test_ribbon_azure to test real swapping."
	_updating_ui = true
	for slot_key in _slot_options:
		var option := _slot_options[slot_key] as OptionButton
		var current_id := _appearance.get_equipped(StringName(String(slot_key)))
		for i in option.item_count:
			var metadata: Variant = option.get_item_metadata(i)
			if metadata != null and StringName(String(metadata)) == current_id:
				option.select(i)
				break
	for channel_key in _color_buttons:
		var picker := _color_buttons[channel_key] as ColorPickerButton
		picker.color = _appearance.get_color(StringName(String(channel_key)))
	for param in _body_sliders:
		var slider := _body_sliders[param] as HSlider
		var value := float(params.get(param, 1.0))
		slider.value = value
		(_body_value_labels[param] as Label).text = "%.2f" % value
	_updating_ui = false
	_sync_morph_slider()


# ---------------------------------------------------------------------------
# Performance tab
# ---------------------------------------------------------------------------

func _build_performance_tab() -> void:
	var holder := _new_tab_holder(&"performance")
	if _performance == null:
		holder.add_child(_label("Performance manager unavailable.", "PerformanceStats"))
		return
	_perf_desc = _label("", "PerformanceDesc", 14, MUTED)
	holder.add_child(_perf_desc)
	_section(holder, "Runtime quality tier")
	var row := _row(holder)
	_make_button(row, "Low", "ButtonTierLow", Callable(self, "_on_tier_pressed").bind(PerformanceManager.QualityTier.LOW))
	_make_button(row, "Medium", "ButtonTierMedium", Callable(self, "_on_tier_pressed").bind(PerformanceManager.QualityTier.MEDIUM))
	_make_button(row, "High", "ButtonTierHigh", Callable(self, "_on_tier_pressed").bind(PerformanceManager.QualityTier.HIGH))
	_perf_show_accessories_check = _make_check(holder, "Show accessories", "PerfShowAccessoriesCheck", Callable(self, "_on_perf_show_accessories_toggled"), true)
	_perf_secondary_check = _make_check(holder, "Secondary motion (hair/springs/eyes)", "PerfSecondaryCheck", Callable(self, "_on_perf_secondary_toggled"), true)
	_perf_foot_check = _make_check(holder, "Foot placement IK", "PerfFootCheck", Callable(self, "_on_perf_foot_toggled"), false)
	_section(holder, "Telemetry")
	_perf_stats = _label("", "PerformanceStats", 15, TEXT_COLOR)
	holder.add_child(_perf_stats)
	_make_button(holder, "Sample now", "ButtonSampleStats", Callable(self, "_on_sample_stats_pressed"))
	_note(holder, "Low: 0.75x 3D render scale, shorter LOD (2.5/2.2 m), sun shadows off, camera far 80 m, secondary motion + foot IK off. Medium: authored LOD (5.0/4.5 m), 25 m shadows, far 150 m, secondary on. High: longer LOD (7.5/7.0 m), 45 m shadows, far 200 m, secondary + foot IK on.\nTier changes are runtime-only. Headless/desktop numbers here are NOT Android device measurements; validate FPS, draw calls, memory and shader behavior on a real device build.")


func _on_tier_pressed(tier: int) -> void:
	if _performance == null:
		return
	_show_result(_performance.SetTier(tier))
	_refresh_active_tab()


func _on_perf_show_accessories_toggled(pressed: bool) -> void:
	if _updating_ui or _performance == null:
		return
	_show_result(_performance.SetAccessoriesVisible(pressed))
	_refresh_active_tab()


func _on_perf_secondary_toggled(pressed: bool) -> void:
	if _updating_ui or _rig == null:
		return
	_show_result(_rig.SetSecondaryEnabled(pressed))
	_refresh_active_tab()


func _on_perf_foot_toggled(pressed: bool) -> void:
	if _updating_ui or _rig == null:
		return
	_show_result(_rig.SetFootPlacementEnabled(pressed))
	_refresh_active_tab()


func _on_sample_stats_pressed() -> void:
	if _performance == null:
		return
	var stats := _performance.sample_now()
	_show_result(CharacterCommandResult.accepted(&"stats_sampled", "Telemetry sampled: %.1f FPS (headless/host value), %d draw calls." % [float(stats.get("fps", 0.0)), int(stats.get("draw_calls", 0))]))
	_refresh_active_tab()


func _on_stats_updated(stats: Dictionary) -> void:
	if _active_tab == &"performance" and _perf_stats != null:
		_apply_stats_text(stats)


func _apply_stats_text(stats: Dictionary) -> void:
	_perf_stats.text = "Tier: %s | render scale %.2fx | viewport %s\nFPS (host): %.1f | draw calls: %d | primitives: %d\nStatic memory: %.1f MB | adapter: %s\nSecondary: %s | Foot IK: %s | Accessories visible: %s (%d meshes)" % [
		String(stats.get("tier_name", "?")), float(stats.get("render_scale", 1.0)), str(stats.get("viewport_size", Vector2.ZERO)),
		float(stats.get("fps", 0.0)), int(stats.get("draw_calls", 0)), int(stats.get("primitives", 0)),
		float(stats.get("static_memory_mb", 0.0)), String(stats.get("video_adapter", "unknown")),
		str(stats.get("secondary_enabled", false)), str(stats.get("foot_placement_enabled", false)),
		str(stats.get("accessories_visible", true)), int(stats.get("accessory_mesh_count", 0)),
	]


func _refresh_performance_tab() -> void:
	if _performance == null or _perf_stats == null:
		return
	_perf_desc.text = "Current tier: %s\n%s" % [String(_performance.get_tier_name()).capitalize(), _performance.get_tier_description()]
	_apply_stats_text(_performance.GetStats())
	_updating_ui = true
	_perf_show_accessories_check.button_pressed = _performance.are_accessories_visible()
	_perf_secondary_check.button_pressed = _rig.is_secondary_enabled() if _rig != null else true
	_perf_foot_check.button_pressed = _rig.is_foot_placement_enabled() if _rig != null else false
	_updating_ui = false


# ---------------------------------------------------------------------------
# Debug tab
# ---------------------------------------------------------------------------

func _build_debug_tab() -> void:
	var holder := _new_tab_holder(&"debug")
	_debug_overlay_check = _make_check(holder, "Show debug overlay (F3)", "DebugOverlayCheck", Callable(self, "_on_debug_overlay_toggled"), false)
	_debug_status = _label("", "DebugStatus", 14, TEXT_COLOR)
	holder.add_child(_debug_status)
	var row := _row(holder)
	_make_button(row, "Reset pose", "ButtonResetPose", Callable(self, "_on_reset_pose_pressed"))
	_make_button(row, "Reset camera", "ButtonResetCamera", Callable(self, "_on_reset_camera_pressed"))
	_make_button(row, "Safe reset", "ButtonDebugSafeReset", Callable(self, "_on_safe_reset_pressed"))
	_section(holder, "Recent rejected / blocked commands")
	_debug_rejected = _label("No rejected commands yet.", "DebugRejected", 14, MUTED)
	holder.add_child(_debug_rejected)
	_note(holder, "Debug lines show the primary skeleton, capsule wireframe and active IK reach/foot targets. Rejections retain stable reason codes and do not change state. HUD labels are skipped automatically when no font service exists under --headless.")


func _on_debug_overlay_toggled(pressed: bool) -> void:
	if _updating_ui or _playground == null:
		return
	_show_result(_playground.set_debug_overlay_enabled(pressed))
	_refresh_active_tab()


func _on_overlay_toggled_external(enabled: bool) -> void:
	if _debug_overlay_check != null:
		_updating_ui = true
		_debug_overlay_check.button_pressed = enabled
		_updating_ui = false


func _on_reset_pose_pressed() -> void:
	if _rig == null:
		return
	_show_result(_rig.ResetPose())
	_refresh_active_tab()


func _on_reset_camera_pressed() -> void:
	if _camera == null:
		return
	_show_result(_camera.ResetCamera())
	_refresh_active_tab()


func _refresh_debug_tab() -> void:
	if _debug_status == null or _player == null or _rig == null or _camera == null:
		return
	var loco := _player.get_locomotion()
	var guard_count := _rig.get_guards().size()
	var secondary_nodes := _rig.get_secondary_nodes().size()
	var look_paths := _rig.GetLookTargetPaths()
	var look_manual := bool(look_paths.get("manual", false))
	var input_vec := _driver.get_last_input_vector() if _driver != null else Vector2.ZERO
	var touch_vec := _touch.get_joystick_vector() if _touch != null else Vector2.ZERO
	_debug_status.text = "State: %s | floor: %s | vel: %s | dash cd %.2f s\nAnimation: %s (%s) | cycle speed %.2fx | legacy competing state machine removed: %s\nLocomotion fallbacks: run=Walk faster rate; air=Idle; no authored run/jump/dash clips. Landing clip absent.\nRig: guards %d | clamps %d | secondary nodes %d (enabled=%s) | foot IK=%s\nLook: manual=%s | head target '%s' | eyes target '%s'\nInput: keyboard/gamepad vector %s | touch stick %s | cursor/touch: drag faces after UI consumption\nClimb: %s" % [
		String(_player.get_state_name()), str(_player.is_on_floor()), str(_player.velocity), _player.get_dash_cooldown_remaining(),
		String(loco.get_current_animation()) if loco != null else "?",
		loco.get_state_name() if loco != null else "?",
		loco.get_cycle_speed_scale() if loco != null else 1.0,
		str(loco.was_legacy_state_machine_removed()) if loco != null else "n/a",
		guard_count, _rig.GetTotalClampCount(), secondary_nodes, str(_rig.is_secondary_enabled()), str(_rig.is_foot_placement_enabled()),
		str(look_manual), String(look_paths.get("head", "")), String(look_paths.get("eyes", "")),
		str(input_vec), str(touch_vec), "unsupported (Climb returns UNSUPPORTED)",
	]
	var rejected := _player.get_rejected_results()
	if rejected.is_empty():
		_debug_rejected.text = "No rejected commands yet."
	else:
		var lines := PackedStringArray()
		var start := maxi(0, rejected.size() - 8)
		for i in range(start, rejected.size()):
			var entry: Dictionary = rejected[i]
			lines.append("%s:%s - %s" % [String(entry.get("status", "?")), String(entry.get("reason", "?")), String(entry.get("message", ""))])
		_debug_rejected.text = "\n".join(lines)
	_updating_ui = true
	_debug_overlay_check.button_pressed = _playground.is_debug_overlay_enabled() if _playground != null else false
	_updating_ui = false


# ---------------------------------------------------------------------------
# Refresh / results
# ---------------------------------------------------------------------------

func _show_result(result: CharacterCommandResult) -> void:
	if result == null:
		return
	_last_banner_result = result
	var color := MINT
	match result.status:
		CharacterCommandResult.Status.CLAMPED:
			color = Color(1.0, 0.8, 0.48, 1.0)
		CharacterCommandResult.Status.BLOCKED:
			color = Color(1.0, 0.48, 0.56, 1.0)
		CharacterCommandResult.Status.UNSUPPORTED:
			color = Color(0.78, 0.68, 1.0, 1.0)
	var message := result.message
	if message.length() > 150:
		message = message.substr(0, 147) + "..."
	_result_label.text = "Last: %s:%s - %s" % [result.status_name(), String(result.reason), message]
	_result_label.add_theme_color_override("font_color", color)


func _on_command_result(result: CharacterCommandResult) -> void:
	_show_result(result)


func _process(delta: float) -> void:
	_refresh_timer += delta
	if _refresh_timer < 0.12:
		return
	_refresh_timer = 0.0
	if _ui_visible:
		_refresh_active_tab()


func _refresh_active_tab() -> void:
	match _active_tab:
		&"movement":
			_refresh_movement_tab()
		&"camera":
			_refresh_camera_tab()
		&"pose":
			_refresh_pose_tab()
		&"appearance":
			_refresh_appearance_tab()
		&"performance":
			_refresh_performance_tab()
		&"debug":
			_refresh_debug_tab()


# Public helpers for automated tests/debugging.

func get_active_tab() -> StringName:
	return _active_tab


func is_ui_visible() -> bool:
	return _ui_visible


func get_banner_text() -> String:
	return _result_label.text if _result_label != null else ""


func get_last_banner_result() -> CharacterCommandResult:
	return _last_banner_result


func get_panel() -> PanelContainer:
	return _panel


func get_root() -> Control:
	return _root
