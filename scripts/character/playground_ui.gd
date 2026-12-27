class_name CharacterPlaygroundUI
extends CanvasLayer

## Mobile-first procedural UI for the character playground. All gameplay
## actions go through the public typed APIs of the controller, camera rig, rig,
## appearance manager and performance manager. UI controls consume touch input
## at the GUI level, keeping CharacterTouchControls' _unhandled_input gestures
## isolated from taps on panels/buttons.
##
## Layout: slim top bar (inspection toggle, reset, hide UI) + a closable
## right-hand drawer with eight collapsible categories (Movement, Actions,
## Camera, Body & Pose, Customize, Model, Graphics, Diagnostics). Technical
## state/raw output lives only in Diagnostics. Safe-area insets are applied to
## all HUD rects.
##
## Scrollable content uses custom pointer arbitration in _input(): a touch or
## drag anywhere in the panel content scrolls with natural inertia, while
## sliders/scrollbars/option menus/color pickers keep exclusive ownership of
## touches starting on them. Taps on buttons/checkboxes are replayed only when
## the pointer stayed inside the drag threshold, so a swipe never toggles a
## control and a slider drag never scrolls the panel. All panel touches are
## consumed before CharacterTouchControls, so they cannot move the character
## or rotate the camera.

const TAB_IDS: Array[StringName] = [&"movement", &"actions", &"camera", &"body_pose", &"customize", &"model", &"graphics", &"diagnostics"]
const TAB_LABELS := {
	&"movement": "Movement",
	&"actions": "Actions",
	&"camera": "Camera",
	&"body_pose": "Body & Pose",
	&"customize": "Customize",
	&"model": "Model",
	&"graphics": "Graphics",
	&"diagnostics": "Diagnostics",
}
const CAPABILITY_OPTIONS := [
	["can_move", "Allow walking"],
	["can_jump", "Allow jumping"],
	["can_dash", "Allow dashing"],
	["can_move_to", "Allow walking to a target"],
	["can_follow", "Allow following the marker"],
]
const BODY_PARAMETER_ROWS := [
	["height", "Height"],
	["limb_length", "Arm & leg length"],
	["body_width", "Body width"],
	["head_size", "Head size"],
]
const COLOR_ROWS := [
	["hair", "Hair color"],
	["eyes", "Eye color"],
	["skin", "Skin color"],
]
const ACCENT := Color(1.0, 0.66, 0.77, 1.0)
const MINT := Color(0.68, 0.96, 0.88, 1.0)
const TEXT_COLOR := Color(0.96, 0.96, 0.99, 1.0)
const MUTED := Color(0.76, 0.79, 0.88, 1.0)
const PANEL_BG := Color(0.045, 0.055, 0.082, 0.96)
const CONTROL_BG := Color(0.15, 0.17, 0.24, 0.97)
const CONTROL_BORDER := Color(0.36, 0.39, 0.52, 0.95)
const SAFE_MARGIN := 10.0
const TOP_BAR_HEIGHT := 68.0
const PANEL_DRAG_THRESHOLD: float = 12.0
const PANEL_TAP_MAX_DURATION_MS: int = 900
const PANEL_FLING_MIN_SPEED: float = 140.0
const PANEL_FLING_MAX_SPEED: float = 4500.0
const PANEL_FLING_FRICTION: float = 4.5
const PANEL_EMULATED_MOUSE_GUARD_MS: int = 160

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
var _top_title: Label
var _expand_panel_button: Button
var _inspect_button: Button
var _safe_reset_button: Button
var _hide_ui_button: Button
var _inspection_bar: PanelContainer
var _inspection_zoom_label: Label
var _selector_bar: CharacterSelectorBar
var _panel: PanelContainer
var _collapse_button: Button
var _tab_flow: GridContainer
var _compact_nav_row: HBoxContainer
var _category_option: OptionButton
var _compact_collapse_button: Button
var _show_button: Button
var _result_label: Label
var _scroll: ScrollContainer
var _scroll_content: VBoxContainer
var _content_holders: Dictionary = {}
var _tab_buttons: Dictionary = {}
var _tab_group: ButtonGroup
var _sections: Dictionary = {}
var _active_tab: StringName = &"movement"
var _ui_visible: bool = true
var _panel_collapsed: bool = false
var _panel_was_expanded_before_inspection: bool = true
var _refresh_timer: float = 0.0
var _updating_ui: bool = false
var _config_draft: CharacterMovementConfig
var _last_banner_result: CharacterCommandResult

# Panel touch scrolling / gesture ownership
var _panel_touches: Dictionary = {}  # pointer index -> gesture dictionary
var _panel_scroll_touch_index: int = -1
var _panel_scroll_dragging: bool = false
var _panel_scroll_velocity: float = 0.0
var _suppress_emulated_mouse_until_msec: int = 0
var _suppress_emulated_mouse_origin: Vector2 = Vector2.ZERO
var _last_layout_size: Vector2 = Vector2.ZERO
var _compact_top_bar: bool = false
var _compact_top_bar_applied: bool = false
var _compact_landscape: bool = false
var _compact_landscape_applied: bool = false
var _rebuild_pending: bool = false

# Movement
var _movement_status: Label
var _cap_checks: Dictionary = {}

# Actions
var _action_status: Label
var _action_buttons: Dictionary = {}
var _action_cancel_button: Button

# Camera
var _camera_status: Label
var _camera_sliders: Dictionary = {}
var _camera_value_labels: Dictionary = {}

# Body & Pose
var _pose_summary: Label
var _joint_option: OptionButton
var _joint_bone_names: Array[StringName] = []
var _selected_joint: StringName = &"Head"
var _joint_sliders: Array[HSlider] = []
var _joint_axis_labels: Array[Label] = []
var _pose_secondary_check: CheckButton
var _pose_foot_check: CheckButton

# Customize
var _customize_summary: Label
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

# Model & Clothing visibility
var _visibility_summary: Label
var _visibility_checks: Dictionary = {}
var _visibility_icons: Dictionary = {}

# Graphics
var _perf_desc: Label
var _graphics_summary: Label
var _perf_show_accessories_check: CheckButton
var _perf_secondary_check: CheckButton
var _perf_foot_check: CheckButton

# Diagnostics
var _pose_status: Label
var _appearance_status: Label
var _perf_stats: Label
var _render_status: Label
var _visibility_status: Label
var _debug_status: Label
var _debug_rejected: Label
var _debug_overlay_check: CheckButton


func _ready() -> void:
	_ensure_refs()
	_build_theme_and_root()
	_layout_ui()
	if not get_viewport().size_changed.is_connected(_layout_ui):
		get_viewport().size_changed.connect(_layout_ui)
	_bind_player_signals()
	if _playground != null and not _playground.debug_overlay_toggled.is_connected(_on_overlay_toggled_external):
		_playground.debug_overlay_toggled.connect(_on_overlay_toggled_external)
	if _playground != null and not _playground.inspection_mode_changed.is_connected(_on_inspection_mode_changed):
		_playground.inspection_mode_changed.connect(_on_inspection_mode_changed)
	if _touch != null:
		_touch.set_ui_blocker(Callable(self, "is_screen_point_blocked"))
	_bind_character_switcher.call_deferred()
	set_process_input(true)
	set_process(true)


func _bind_player_signals() -> void:
	if _player != null:
		if not _player.command_processed.is_connected(_on_command_result):
			_player.command_processed.connect(_on_command_result)
		if not _player.move_to_finished.is_connected(_on_command_result):
			_player.move_to_finished.connect(_on_command_result)
	if _performance != null and not _performance.stats_updated.is_connected(_on_stats_updated):
		_performance.stats_updated.connect(_on_stats_updated)


func _bind_character_switcher() -> void:
	if _playground == null:
		return
	var switcher := _playground.get_character_switcher()
	if switcher == null:
		return
	if _selector_bar != null:
		_selector_bar.bind_switcher(switcher)
	if not switcher.active_character_changed.is_connected(_on_switcher_active_changed):
		switcher.active_character_changed.connect(_on_switcher_active_changed)


func _on_switcher_active_changed(character: CharacterController, previous: CharacterController) -> void:
	if character == _player:
		return
	if _rebuild_pending:
		return
	_rebuild_pending = true
	_rebuild_for_active_character.call_deferred(previous)


func _rebuild_for_active_character(previous: CharacterController = null) -> void:
	_rebuild_pending = false
	if _playground == null or not is_inside_tree():
		return
	var saved_tab := _active_tab
	var saved_ui_visible := _ui_visible
	var saved_collapsed := _panel_collapsed
	var saved_sections: Dictionary = {}
	for section_id in _sections:
		saved_sections[section_id] = is_section_expanded(String(section_id))
	_unbind_player_refs()
	if _root != null and is_instance_valid(_root):
		_root.free()
	_root = null
	_reset_ui_collections()
	_ensure_refs()
	_build_theme_and_root()
	_bind_player_signals()
	_bind_character_switcher()
	for section_id in saved_sections:
		set_section_expanded(String(section_id), bool(saved_sections[section_id]))
	if _content_holders.has(saved_tab):
		_show_tab(saved_tab)
	_set_ui_visible(saved_ui_visible)
	if saved_collapsed:
		_set_panel_collapsed(true)
	_layout_ui()
	if _selector_bar != null and previous != null:
		_selector_bar.refresh_states()


func _unbind_player_refs() -> void:
	if _player != null:
		if _player.command_processed.is_connected(_on_command_result):
			_player.command_processed.disconnect(_on_command_result)
		if _player.move_to_finished.is_connected(_on_command_result):
			_player.move_to_finished.disconnect(_on_command_result)
	if _performance != null and _performance.stats_updated.is_connected(_on_stats_updated):
		_performance.stats_updated.disconnect(_on_stats_updated)
	if _touch != null:
		_touch.set_ui_blocker(Callable())


func _reset_ui_collections() -> void:
	_content_holders.clear()
	_tab_buttons.clear()
	_sections.clear()
	_cap_checks.clear()
	_action_buttons.clear()
	_action_status = null
	_action_cancel_button = null
	_camera_sliders.clear()
	_camera_value_labels.clear()
	_slot_options.clear()
	_slot_asset_ids.clear()
	_color_buttons.clear()
	_body_sliders.clear()
	_body_value_labels.clear()
	_morph_names.clear()
	_visibility_checks.clear()
	_visibility_icons.clear()
	_joint_bone_names.clear()
	_joint_sliders.clear()
	_joint_axis_labels.clear()
	_tab_group = null
	_morph_option = null
	_morph_slider = null
	_morph_value_label = null
	_panel = null
	_scroll = null
	_scroll_content = null
	_selector_bar = null
	_result_label = null
	_compact_nav_row = null
	_category_option = null
	_compact_collapse_button = null


func _notification(what: int) -> void:
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED]:
		cancel_panel_gestures()


func is_screen_point_blocked(screen_point: Vector2) -> bool:
	## UI exclusion region queried by CharacterTouchControls for new touches.
	## An open embedded popup (OptionButton/ColorPicker) blocks the whole screen:
	## popup sliders/list items must never leak into gameplay gestures.
	if _ui_visible and _has_open_popup():
		return true
	if _ui_visible:
		if _top_bar != null and _top_bar.is_visible_in_tree() and _top_bar.get_global_rect().has_point(screen_point):
			return true
		if _selector_bar != null and _selector_bar.is_visible_in_tree() and _selector_bar.get_global_rect().has_point(screen_point):
			return true
		if _panel != null and _panel.is_visible_in_tree() and _panel.get_global_rect().has_point(screen_point):
			return true
		if _inspection_bar != null and _inspection_bar.is_visible_in_tree() and _inspection_bar.get_global_rect().has_point(screen_point):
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
	theme.set_stylebox("normal", "Button", _stylebox(CONTROL_BG, CONTROL_BORDER, 10, 10, 8))
	theme.set_stylebox("hover", "Button", _stylebox(Color(0.23, 0.25, 0.36, 0.99), ACCENT, 10, 10, 8))
	theme.set_stylebox("pressed", "Button", _stylebox(Color(0.46, 0.22, 0.33, 0.99), ACCENT, 10, 10, 8))
	theme.set_stylebox("disabled", "Button", _stylebox(Color(0.10, 0.11, 0.15, 0.72), Color(0.24, 0.25, 0.32, 0.65), 10, 10, 8))
	theme.set_stylebox("focus", "Button", _stylebox(Color(0, 0, 0, 0), ACCENT, 10, 10, 8, 2))
	theme.set_color("font_color", "Button", TEXT_COLOR)
	theme.set_color("font_hover_color", "Button", Color(1.0, 0.94, 0.97, 1.0))
	theme.set_color("font_pressed_color", "Button", Color(1.0, 1.0, 1.0, 1.0))
	theme.set_color("font_focus_color", "Button", Color(1.0, 1.0, 1.0, 1.0))
	theme.set_color("font_disabled_color", "Button", Color(0.58, 0.60, 0.68, 0.85))
	theme.set_font_size("font_size", "Button", 16)
	theme.set_stylebox("panel", "PanelContainer", _stylebox(PANEL_BG, Color(0.38, 0.40, 0.56, 0.92), 14, 12, 10))
	theme.set_stylebox("panel", "PopupMenu", _stylebox(Color(0.09, 0.10, 0.15, 0.995), Color(0.46, 0.48, 0.65, 0.95), 8, 8, 8))
	theme.set_color("font_color", "PopupMenu", TEXT_COLOR)
	theme.set_color("font_hover_color", "PopupMenu", Color(1.0, 0.94, 0.97, 1.0))
	theme.set_font_size("font_size", "PopupMenu", 17)
	theme.set_constant("v_separation", "PopupMenu", 12)
	theme.set_constant("item_start_padding", "PopupMenu", 14)
	theme.set_constant("item_end_padding", "PopupMenu", 14)
	theme.set_color("font_color", "Label", TEXT_COLOR)
	theme.set_font_size("font_size", "Label", 16)
	theme.set_color("font_color", "CheckButton", TEXT_COLOR)
	theme.set_color("font_hover_color", "CheckButton", Color(1.0, 0.94, 0.97, 1.0))
	theme.set_color("font_pressed_color", "CheckButton", MINT)
	theme.set_font_size("font_size", "CheckButton", 16)
	theme.set_stylebox("normal", "OptionButton", _stylebox(CONTROL_BG, CONTROL_BORDER, 10, 10, 7))
	theme.set_stylebox("hover", "OptionButton", _stylebox(Color(0.23, 0.25, 0.36, 0.99), ACCENT, 10, 10, 7))
	theme.set_stylebox("pressed", "OptionButton", _stylebox(Color(0.46, 0.22, 0.33, 0.99), ACCENT, 10, 10, 7))
	theme.set_stylebox("disabled", "OptionButton", _stylebox(Color(0.10, 0.11, 0.15, 0.72), Color(0.24, 0.25, 0.32, 0.65), 10, 10, 7))
	theme.set_stylebox("focus", "OptionButton", _stylebox(Color(0, 0, 0, 0), ACCENT, 10, 10, 7, 2))
	theme.set_color("font_color", "OptionButton", TEXT_COLOR)
	theme.set_color("font_disabled_color", "OptionButton", Color(0.62, 0.64, 0.72, 0.9))
	theme.set_font_size("font_size", "OptionButton", 16)
	theme.set_stylebox("panel", "ScrollContainer", StyleBoxEmpty.new())
	theme.set_stylebox("slider", "HSlider", _stylebox(Color(0.20, 0.22, 0.31, 1.0), Color(0.26, 0.28, 0.38, 1.0), 6, 0, 2, 0))
	theme.set_stylebox("grabber_area", "HSlider", _stylebox(ACCENT, ACCENT, 6, 0, 2, 0))
	theme.set_stylebox("grabber_area_highlight", "HSlider", _stylebox(MINT, MINT, 6, 0, 2, 0))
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


func _raw_label(node_name: String, font_size: int = 13) -> Label:
	return _label("", node_name, font_size, Color(0.86, 0.89, 0.96, 1.0))


func _note(parent: Control, text: String, font_size: int = 14) -> Label:
	var label := _label(text, "", font_size, MUTED)
	parent.add_child(label)
	return label


func _row(parent: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 8)
	parent.add_child(row)
	return row


func _make_button(parent: Control, text: String, node_name: String, callback: Callable, expand: bool = true, min_size: Vector2 = Vector2(0, 48)) -> Button:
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
	check.custom_minimum_size = Vector2(0, 48)
	check.add_theme_font_size_override("font_size", 14)
	if callback.is_valid():
		check.toggled.connect(callback)
	parent.add_child(check)
	return check


func _make_slider_row(parent: Control, caption: String, min_value: float, max_value: float, step: float, value: float, callback: Callable, node_name: String, reset_callback: Callable = Callable(), reset_node_name: String = "") -> Array:
	var block := VBoxContainer.new()
	block.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	block.add_theme_constant_override("separation", 2)
	parent.add_child(block)
	var header := HBoxContainer.new()
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_theme_constant_override("separation", 6)
	block.add_child(header)
	var caption_label := _label(caption, "", 15, MUTED)
	caption_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	caption_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	caption_label.clip_text = true
	caption_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(caption_label)
	var value_label := _label("%.2f" % value, "", 14, TEXT_COLOR)
	value_label.custom_minimum_size = Vector2(58, 0)
	value_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(value_label)
	if reset_callback.is_valid():
		_make_button(header, "Reset", reset_node_name, reset_callback, false, Vector2(68, 48))
	var slider := HSlider.new()
	slider.name = StringName(node_name)
	slider.min_value = min_value
	slider.max_value = max_value
	slider.step = step
	slider.value = value
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.custom_minimum_size = Vector2(120, 48)
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if callback.is_valid():
		slider.value_changed.connect(callback)
	block.add_child(slider)
	return [slider, value_label]


func _collapsible_section(parent: Control, title: String, section_id: String, expanded: bool = true) -> VBoxContainer:
	var wrapper := VBoxContainer.new()
	wrapper.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	wrapper.add_theme_constant_override("separation", 6)
	parent.add_child(wrapper)
	var header := Button.new()
	header.name = StringName("Section_%s" % section_id)
	header.text = ("▾ " if expanded else "▸ ") + title
	header.alignment = HORIZONTAL_ALIGNMENT_LEFT
	header.toggle_mode = true
	header.clip_text = false
	header.custom_minimum_size = Vector2(0, 48)
	header.add_theme_font_size_override("font_size", 16)
	header.add_theme_color_override("font_color", ACCENT)
	header.add_theme_color_override("font_hover_color", Color(1.0, 0.9, 0.95, 1.0))
	header.set_pressed_no_signal(expanded)
	wrapper.add_child(header)
	var content := VBoxContainer.new()
	content.name = StringName("SectionContent_%s" % section_id)
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 8)
	content.visible = expanded
	wrapper.add_child(content)
	header.toggled.connect(_on_section_toggled.bind(section_id))
	_sections[section_id] = {"header": header, "content": content, "title": title, "expanded": expanded}
	return content


func _on_section_toggled(expanded: bool, section_id: String) -> void:
	var entry := _sections.get(section_id, {}) as Dictionary
	if entry.is_empty():
		return
	entry["expanded"] = expanded
	var header := entry.get("header") as Button
	var content := entry.get("content") as Control
	if content != null:
		content.visible = expanded
	if header != null:
		header.text = ("▾ " if expanded else "▸ ") + String(entry.get("title", ""))


func set_section_expanded(section_id: String, expanded: bool) -> bool:
	if not _sections.has(section_id):
		return false
	var entry := _sections[section_id] as Dictionary
	var header := entry.get("header") as Button
	if header != null:
		header.set_pressed_no_signal(expanded)
	_on_section_toggled(expanded, section_id)
	return true


func is_section_expanded(section_id: String) -> bool:
	if not _sections.has(section_id):
		return false
	return bool((_sections[section_id] as Dictionary).get("expanded", false))


func _new_tab_holder(tab: StringName) -> VBoxContainer:
	var holder := VBoxContainer.new()
	holder.name = StringName("TabContent_%s" % String(tab))
	holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	holder.add_theme_constant_override("separation", 10)
	holder.mouse_filter = Control.MOUSE_FILTER_STOP
	holder.visible = false
	_scroll_content.add_child(holder)
	_content_holders[tab] = holder
	return holder


func _set_rect(control: Control, rect: Rect2) -> void:
	if control == null:
		return
	control.set_anchors_preset(Control.PRESET_TOP_LEFT)
	control.position = rect.position
	control.size = rect.size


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
	_top_box = HBoxContainer.new()
	_top_box.add_theme_constant_override("separation", 8)
	_top_box.mouse_filter = Control.MOUSE_FILTER_STOP
	_top_bar.add_child(_top_box)
	var title_name := "Character Lab"
	if _player != null and _player.get_character_definition() != null:
		title_name = "%s Lab" % String(_player.get_character_definition().display_name).get_slice(" ", 0)
	_top_title = _label(title_name, "", 19, ACCENT)
	_top_title.autowrap_mode = TextServer.AUTOWRAP_OFF
	_top_title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_top_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_top_box.add_child(_top_title)
	_expand_panel_button = _make_button(_top_box, "Open Controls", "ButtonExpandPanel", Callable(self, "_on_expand_panel_pressed"), false, Vector2(128, 48))
	_expand_panel_button.visible = false
	_inspect_button = _make_button(_top_box, "Inspect", "ButtonInspect", Callable(self, "_on_inspect_pressed"), false, Vector2(102, 48))
	_safe_reset_button = _make_button(_top_box, "Reset Character", "ButtonSafeReset", Callable(self, "_on_safe_reset_pressed"), false, Vector2(140, 48))
	_hide_ui_button = _make_button(_top_box, "Hide UI", "ButtonHideUI", Callable(self, "_on_hide_ui_pressed"), false, Vector2(84, 48))

	_inspection_bar = PanelContainer.new()
	_inspection_bar.name = &"InspectionBar"
	_inspection_bar.mouse_filter = Control.MOUSE_FILTER_STOP
	_inspection_bar.visible = false
	_root.add_child(_inspection_bar)
	var inspection_box := HBoxContainer.new()
	inspection_box.add_theme_constant_override("separation", 6)
	_inspection_bar.add_child(inspection_box)
	_make_button(inspection_box, "Zoom -", "ButtonInspectZoomOut", Callable(self, "_on_inspection_zoom_pressed").bind(0.35), false, Vector2(74, 48))
	_make_button(inspection_box, "Zoom +", "ButtonInspectZoomIn", Callable(self, "_on_inspection_zoom_pressed").bind(-0.35), false, Vector2(74, 48))
	_inspection_zoom_label = _label("View 2.80 m", "InspectionZoomLabel", 14, MUTED)
	_inspection_zoom_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	_inspection_zoom_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_inspection_zoom_label.custom_minimum_size = Vector2(78, 0)
	inspection_box.add_child(_inspection_zoom_label)
	_make_button(inspection_box, "Exit Inspect", "ButtonInspectExit", Callable(self, "_on_inspect_exit_pressed"), false, Vector2(104, 48))

	_selector_bar = CharacterSelectorBar.new()
	_selector_bar.character_selected.connect(_on_selector_character_selected)
	_root.add_child(_selector_bar)

	_panel = PanelContainer.new()
	_panel.name = &"MainPanel"
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(_panel)
	var panel_box := VBoxContainer.new()
	panel_box.name = &"PanelBox"
	panel_box.add_theme_constant_override("separation", 6)
	_panel.add_child(panel_box)
	_compact_nav_row = HBoxContainer.new()
	_compact_nav_row.name = &"CompactCategoryRow"
	_compact_nav_row.visible = false
	_compact_nav_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_compact_nav_row.add_theme_constant_override("separation", 6)
	panel_box.add_child(_compact_nav_row)
	_category_option = OptionButton.new()
	_category_option.name = &"CategoryOption"
	_category_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_category_option.custom_minimum_size = Vector2(0, 48)
	_category_option.clip_text = true
	_category_option.fit_to_longest_item = false
	_category_option.add_theme_font_size_override("font_size", 15)
	for tab in TAB_IDS:
		_category_option.add_item(String(TAB_LABELS[tab]))
	_category_option.select(TAB_IDS.find(_active_tab))
	_category_option.item_selected.connect(_on_category_option_selected)
	_compact_nav_row.add_child(_category_option)
	_compact_collapse_button = _make_button(_compact_nav_row, "Close", "ButtonCollapsePanelCompact", Callable(self, "_on_collapse_panel_pressed"), false, Vector2(76, 48))
	_compact_collapse_button.add_theme_font_size_override("font_size", 14)
	_tab_flow = GridContainer.new()
	_tab_flow.name = &"TabButtons"
	_tab_flow.columns = 4
	_tab_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tab_flow.add_theme_constant_override("h_separation", 4)
	_tab_flow.add_theme_constant_override("v_separation", 4)
	_tab_flow.mouse_filter = Control.MOUSE_FILTER_STOP
	panel_box.add_child(_tab_flow)
	_tab_group = ButtonGroup.new()
	for tab in TAB_IDS:
		var button := Button.new()
		button.name = StringName("Tab_%s" % String(tab))
		button.text = String(TAB_LABELS[tab])
		button.toggle_mode = true
		button.button_group = _tab_group
		button.custom_minimum_size = Vector2(64, 48)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		button.clip_text = true
		# 12px + tight horizontal padding keeps "Body & Pose" untruncated in a
		# 360px drawer (4 columns) while retaining 48px vertical touch targets.
		button.add_theme_font_size_override("font_size", 12)
		button.add_theme_stylebox_override("normal", _stylebox(CONTROL_BG, CONTROL_BORDER, 9, 2, 4))
		button.add_theme_stylebox_override("hover", _stylebox(Color(0.23, 0.25, 0.36, 0.99), ACCENT, 9, 2, 4))
		button.add_theme_stylebox_override("pressed", _stylebox(Color(0.46, 0.22, 0.33, 0.99), ACCENT, 9, 2, 4))
		button.add_theme_stylebox_override("focus", _stylebox(Color(0, 0, 0, 0), ACCENT, 9, 2, 4, 2))
		button.pressed.connect(_show_tab.bind(tab))
		_tab_flow.add_child(button)
		_tab_buttons[tab] = button
	_collapse_button = Button.new()
	_collapse_button.name = &"ButtonCollapsePanel"
	_collapse_button.text = "Close"
	_collapse_button.custom_minimum_size = Vector2(64, 48)
	_collapse_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_collapse_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_collapse_button.clip_text = true
	_collapse_button.add_theme_font_size_override("font_size", 12)
	_collapse_button.add_theme_stylebox_override("normal", _stylebox(CONTROL_BG, CONTROL_BORDER, 9, 2, 4))
	_collapse_button.add_theme_stylebox_override("hover", _stylebox(Color(0.23, 0.25, 0.36, 0.99), ACCENT, 9, 2, 4))
	_collapse_button.add_theme_stylebox_override("pressed", _stylebox(Color(0.46, 0.22, 0.33, 0.99), ACCENT, 9, 2, 4))
	_collapse_button.pressed.connect(_on_collapse_panel_pressed)
	_tab_flow.add_child(_collapse_button)
	_result_label = _label("Last: no commands yet.", "ResultBanner", 13, MINT)
	_result_label.custom_minimum_size = Vector2(0, 30)
	panel_box.add_child(_result_label)
	_scroll = ScrollContainer.new()
	_scroll.name = &"PanelScroll"
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_scroll.follow_focus = false
	_scroll.mouse_filter = Control.MOUSE_FILTER_STOP
	_scroll.custom_minimum_size = Vector2(0, 48)
	panel_box.add_child(_scroll)
	_scroll_content = VBoxContainer.new()
	_scroll_content.name = &"PanelContent"
	_scroll_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll_content.add_theme_constant_override("separation", 10)
	_scroll_content.mouse_filter = Control.MOUSE_FILTER_PASS
	_scroll.add_child(_scroll_content)

	_show_button = Button.new()
	_show_button.name = &"ButtonShowUI"
	_show_button.text = "Show UI"
	_show_button.visible = false
	_show_button.custom_minimum_size = Vector2(116, 48)
	_show_button.pressed.connect(_on_show_ui_pressed)
	_root.add_child(_show_button)

	_build_movement_tab()
	_build_actions_tab()
	_build_camera_tab()
	_build_body_pose_tab()
	_build_customize_tab()
	_build_visibility_tab()
	_build_graphics_tab()
	_build_diagnostics_tab()
	_show_tab(&"movement")
	_set_ui_visible(true)
	_bind_character_switcher()
	_deferred_initial_layout()


func _deferred_initial_layout() -> void:
	# Containers settle their minimum sizes on the next process frame; re-apply
	# the computed drawer/top-bar rect so the panel never keeps a transient size.
	await get_tree().process_frame
	if is_inside_tree():
		_layout_ui()


static func compute_layout(screen_size: Vector2, safe: Rect2, touch_layout: Dictionary) -> Dictionary:
	var compact_landscape := screen_size.x > screen_size.y and screen_size.y <= 400.0
	var margin := 8.0 if compact_landscape else SAFE_MARGIN
	var available_width := maxf(280.0, safe.size.x - margin * 2.0)
	var top_height := 52.0 if compact_landscape else TOP_BAR_HEIGHT
	var top_left := Vector2(safe.position.x + margin, safe.position.y + (5.0 if compact_landscape else 8.0))
	var top_rect := Rect2(top_left, Vector2(available_width, top_height))
	var base_panel_top := top_rect.end.y + (6.0 if compact_landscape else 8.0)
	var jump_center: Vector2 = touch_layout.get("jump_center", Vector2(safe.end.x - 94.0, safe.end.y - 98.0))
	var button_radius := float(touch_layout.get("button_radius", CharacterTouchControls.BUTTON_RADIUS))
	var panel_width := 0.0
	if compact_landscape:
		# Small landscape phones: cap the drawer under half the screen width so
		# the character stays visible between the selector and the panel.
		panel_width = clampf(available_width * 0.44, 250.0, 320.0)
		panel_width = minf(panel_width, available_width)
	else:
		panel_width = minf(clampf(screen_size.x * 0.40, 360.0, 440.0), maxf(280.0, available_width * 0.56))
		# On narrow/split-screen viewports the 56% preview cap would shrink the drawer
		# below its control minimum. Reserve the tab content's measured chrome-free
		# width (about 284px) when it fits; otherwise use all available width.
		panel_width = maxf(panel_width, minf(312.0, available_width))
		panel_width = minf(panel_width, available_width)
	var panel_left := safe.end.x - margin - panel_width
	var narrow_portrait := screen_size.x < 520.0 and not compact_landscape
	var selector_height := 68.0 if compact_landscape else 78.0
	var selector_rect := Rect2()
	var panel_top := base_panel_top
	if narrow_portrait:
		selector_rect = Rect2(Vector2(safe.position.x + margin, top_rect.end.y + 8.0), Vector2(available_width, selector_height))
		panel_top = selector_rect.end.y + 8.0
	elif compact_landscape:
		var selector_width := maxf(180.0, panel_left - margin - 6.0 - (safe.position.x + margin))
		selector_rect = Rect2(Vector2(safe.position.x + margin, top_rect.end.y + 6.0), Vector2(selector_width, selector_height))
	else:
		var selector_width := maxf(200.0, panel_left - margin - 8.0 - (safe.position.x + margin))
		selector_rect = Rect2(Vector2(safe.position.x + margin, top_rect.end.y + 8.0), Vector2(selector_width, selector_height))
	var bottom_limit := jump_center.y - button_radius - (10.0 if compact_landscape else 18.0)
	var min_panel_height := 96.0 if compact_landscape else 100.0
	var panel_height := maxf(min_panel_height, minf(bottom_limit - panel_top, 560.0))
	panel_height = minf(panel_height, maxf(min_panel_height, safe.end.y - margin - panel_top))
	var tab_columns := 4 if panel_width >= 352.0 else 3
	var panel_rect := Rect2(Vector2(panel_left, panel_top), Vector2(panel_width, panel_height))
	var show_rect := Rect2(Vector2(safe.end.x - margin - 116.0, safe.position.y + (5.0 if compact_landscape else 8.0)), Vector2(116.0, 48.0))
	var inspect_width := minf(300.0 if compact_landscape else 404.0, available_width)
	var inspect_rect := Rect2(Vector2(safe.position.x + margin, top_rect.end.y + (6.0 if compact_landscape else 8.0)), Vector2(inspect_width, 54.0 if compact_landscape else TOP_BAR_HEIGHT))
	return {
		"top_bar": top_rect,
		"selector": selector_rect,
		"panel": panel_rect,
		"show_button": show_rect,
		"inspection_bar": inspect_rect,
		"tab_columns": tab_columns,
		"top_title_visible": screen_size.x >= 940.0 and not compact_landscape,
		"compact_landscape": compact_landscape,
		"compact_landscape_threshold_y": 400.0,
	}


func _layout_ui() -> void:
	cancel_panel_gestures()
	if _root == null or not is_inside_tree():
		return
	var screen := get_viewport().get_visible_rect().size
	if screen.x <= 1.0 or screen.y <= 1.0:
		return
	var safe := MobileLayout.get_safe_rect(screen)
	var touch_layout := _touch.get_touch_layout() if _touch != null else CharacterTouchControls.compute_layout(screen, safe)
	var layout := compute_layout(screen, safe, touch_layout)
	var compact_landscape := bool(layout.get("compact_landscape", false))
	_set_compact_landscape(compact_landscape)
	_set_rect(_top_bar, layout.get("top_bar", Rect2()) as Rect2)
	if _top_title != null:
		_top_title.visible = bool(layout.get("top_title_visible", true))
	if _selector_bar != null:
		_set_rect(_selector_bar, layout.get("selector", Rect2()) as Rect2)
	_set_rect(_panel, layout.get("panel", Rect2()) as Rect2)
	_set_rect(_show_button, layout.get("show_button", Rect2()) as Rect2)
	_set_rect(_inspection_bar, layout.get("inspection_bar", Rect2()) as Rect2)
	if _tab_flow != null:
		_tab_flow.columns = int(layout.get("tab_columns", 4))
	_set_compact_top_bar(screen.x < 400.0 or compact_landscape)
	_sync_inspection_ui()


func _set_compact_landscape(compact: bool) -> void:
	if _compact_landscape_applied and _compact_landscape == compact:
		return
	_compact_landscape = compact
	_compact_landscape_applied = true
	if _panel != null:
		if compact:
			_panel.add_theme_stylebox_override("panel", _stylebox(PANEL_BG, Color(0.38, 0.40, 0.56, 0.92), 10, 8, 6))
		else:
			_panel.remove_theme_stylebox_override("panel")
	if _top_bar != null:
		if compact:
			_top_bar.add_theme_stylebox_override("panel", _stylebox(PANEL_BG, Color(0.38, 0.40, 0.56, 0.92), 10, 8, 2))
		else:
			_top_bar.remove_theme_stylebox_override("panel")
	if _inspection_bar != null:
		if compact:
			_inspection_bar.add_theme_stylebox_override("panel", _stylebox(PANEL_BG, Color(0.38, 0.40, 0.56, 0.92), 10, 8, 2))
		else:
			_inspection_bar.remove_theme_stylebox_override("panel")
	if _compact_nav_row != null:
		_compact_nav_row.visible = compact
	if _tab_flow != null:
		_tab_flow.visible = not compact
	if _result_label != null:
		_result_label.visible = not compact
	if _scroll_content != null:
		_scroll_content.add_theme_constant_override("separation", 6 if compact else 10)
	if _selector_bar != null:
		_selector_bar.set_compact_mode(compact)
	if _category_option != null:
		var tab_index := TAB_IDS.find(_active_tab)
		if tab_index >= 0:
			_category_option.select(tab_index)


func _on_category_option_selected(index: int) -> void:
	if index >= 0 and index < TAB_IDS.size():
		_show_tab(TAB_IDS[index])


func _on_selector_character_selected(character: CharacterController) -> void:
	if character != null and character.get_character_definition() != null:
		_show_result(CharacterCommandResult.accepted(&"character_activated", "Switched to %s." % character.get_character_definition().display_name, {"character_id": String(character.get_character_definition().character_id)}))


func _set_compact_top_bar(compact: bool) -> void:
	if _compact_top_bar_applied and _compact_top_bar == compact:
		return
	_compact_top_bar = compact
	_compact_top_bar_applied = true
	var buttons: Array[Button] = [_expand_panel_button, _inspect_button, _safe_reset_button, _hide_ui_button]
	for button in buttons:
		if button == null:
			continue
		if compact:
			button.add_theme_font_size_override("font_size", 12)
		else:
			button.remove_theme_font_size_override("font_size")
	if _top_box != null:
		_top_box.add_theme_constant_override("separation", 4 if compact else 8)
	if _expand_panel_button != null:
		_expand_panel_button.text = "Menu" if compact else "Open Controls"
		_expand_panel_button.tooltip_text = "Open controls panel." if compact else ""
		_expand_panel_button.custom_minimum_size = Vector2(64 if compact else 128, 48)
	if _safe_reset_button != null:
		_safe_reset_button.text = "Reset" if compact else "Reset Character"
		_safe_reset_button.tooltip_text = "Reset character position, pose and movement to a safe state." if compact else ""
		_safe_reset_button.custom_minimum_size = Vector2(70 if compact else 140, 48)
	if _hide_ui_button != null:
		_hide_ui_button.custom_minimum_size = Vector2(64 if compact else 84, 48)


func _show_tab(tab: StringName) -> void:
	if not _content_holders.has(tab):
		return
	var changed := _active_tab != tab
	_active_tab = tab
	for key in _content_holders:
		(_content_holders[key] as Control).visible = key == tab
	var button := _tab_buttons.get(tab) as Button
	if button != null and not button.button_pressed:
		button.set_pressed_no_signal(true)
	if _category_option != null:
		var tab_index := TAB_IDS.find(tab)
		if tab_index >= 0:
			_category_option.select(tab_index)
	cancel_panel_gestures()
	if changed and _touch != null:
		_touch.cancel_active_touches()
	_scroll.scroll_vertical = 0
	_refresh_active_tab()


func _set_ui_visible(visible_value: bool) -> void:
	if not visible_value:
		cancel_panel_gestures()
		if _touch != null:
			_touch.cancel_active_touches()
	_ui_visible = visible_value
	_top_bar.visible = visible_value
	_panel.visible = visible_value and not _panel_collapsed
	if _selector_bar != null:
		_selector_bar.visible = visible_value
	_show_button.visible = not visible_value
	if _expand_panel_button != null:
		_expand_panel_button.visible = visible_value and _panel_collapsed
	_sync_inspection_ui()
	if visible_value:
		_refresh_active_tab()


func _on_hide_ui_pressed() -> void:
	_set_ui_visible(false)


func _on_show_ui_pressed() -> void:
	_set_ui_visible(true)


func _on_collapse_panel_pressed() -> void:
	_set_panel_collapsed(true)


func _on_expand_panel_pressed() -> void:
	_set_panel_collapsed(false)


func _set_panel_collapsed(collapsed: bool) -> void:
	if _panel_collapsed == collapsed and _panel != null and _panel.visible == (_ui_visible and not _panel_collapsed):
		return
	_panel_collapsed = collapsed
	cancel_panel_gestures()
	if _touch != null:
		_touch.cancel_active_touches()
	if _panel != null:
		_panel.visible = _ui_visible and not _panel_collapsed
	if _expand_panel_button != null:
		_expand_panel_button.visible = _ui_visible and _panel_collapsed
	if _ui_visible and not _panel_collapsed:
		_refresh_active_tab()


func is_panel_collapsed() -> bool:
	return _panel_collapsed


func _on_safe_reset_pressed() -> void:
	if _playground != null:
		_show_result(_playground.safe_reset())
		_refresh_active_tab()


# ---------------------------------------------------------------------------
# Inspection mode
# ---------------------------------------------------------------------------

func _is_inspection_active() -> bool:
	return _playground != null and _playground.is_inspection_mode()


func _on_inspect_pressed() -> void:
	if _playground == null:
		return
	_show_result(_playground.set_inspection_mode(not _playground.is_inspection_mode()))


func _on_inspect_exit_pressed() -> void:
	if _playground == null or not _playground.is_inspection_mode():
		return
	_show_result(_playground.set_inspection_mode(false))


func _on_inspection_zoom_pressed(delta: float) -> void:
	if _camera == null:
		return
	_show_result(_camera.Zoom(delta))
	_sync_inspection_ui()


func _on_inspection_mode_changed(enabled: bool) -> void:
	if enabled:
		_panel_was_expanded_before_inspection = not _panel_collapsed
		_set_panel_collapsed(true)
	elif _panel_was_expanded_before_inspection:
		_set_panel_collapsed(false)
	_sync_inspection_ui()
	if _ui_visible and not _panel_collapsed:
		_refresh_active_tab()


func _sync_inspection_ui() -> void:
	var inspecting := _is_inspection_active()
	if _inspect_button != null:
		if _compact_top_bar:
			_inspect_button.text = "Exit" if inspecting else "Inspect"
			_inspect_button.tooltip_text = "Leave inspection mode." if inspecting else "Inspect the character in clean studio lighting."
			_inspect_button.custom_minimum_size = Vector2(64, 48)
		else:
			_inspect_button.text = "Exit Inspect" if inspecting else "Inspect"
			_inspect_button.tooltip_text = ""
			_inspect_button.custom_minimum_size = Vector2(112 if inspecting else 102, 48)
	if _inspection_bar != null:
		_inspection_bar.visible = _ui_visible and inspecting
	if _selector_bar != null:
		# Keep the clean inspection stage unobstructed; the selector returns as
		# soon as inspection mode exits.
		_selector_bar.visible = _ui_visible and not inspecting
	if _inspection_zoom_label != null and _camera != null:
		_inspection_zoom_label.text = "View %.2f m" % _camera.GetTargetDistance()


# ---------------------------------------------------------------------------
# Movement tab
# ---------------------------------------------------------------------------

func _build_movement_tab() -> void:
	var holder := _new_tab_holder(&"movement")
	_movement_status = _label("", "MovementStatus", 15, TEXT_COLOR)
	holder.add_child(_movement_status)
	var actions := _collapsible_section(holder, "Quick actions", "movement_actions", true)
	var row1 := _row(actions)
	_make_button(row1, "Jump", "ButtonJump", Callable(self, "_on_jump_pressed"))
	_make_button(row1, "Dash", "ButtonDash", Callable(self, "_on_dash_pressed"))
	_make_button(row1, "Stop", "ButtonStop", Callable(self, "_on_stop_pressed"))
	var row2 := _row(actions)
	_make_button(row2, "Walk Forward 2.5 m", "ButtonMoveToForward", Callable(self, "_on_move_to_forward_pressed"))
	_make_button(row2, "Walk to Marker", "ButtonMoveToOrb", Callable(self, "_on_move_to_orb_pressed"))
	var row3 := _row(actions)
	_make_button(row3, "Face Camera Direction", "ButtonFaceCamera", Callable(self, "_on_face_camera_pressed"))
	_make_button(row3, "Turn Around", "ButtonFaceOpposite", Callable(self, "_on_face_opposite_pressed"))
	_note(actions, "Quick actions send movement requests. Blocked or unsupported requests leave your state unchanged and appear in the status line.")
	var permissions := _collapsible_section(holder, "Walking permissions", "movement_permissions", true)
	for entry in CAPABILITY_OPTIONS:
		var prop: String = entry[0]
		var callback := Callable(self, "_on_capability_toggled").bind(prop)
		var check := _make_check(permissions, String(entry[1]), "Cap_%s" % prop, callback, bool(_config_draft.get(prop)))
		_cap_checks[prop] = check
	_note(permissions, "Climbing is not available for this character. Turn permissions off to test blocked actions.")
	var guide := _collapsible_section(holder, "Arena stations", "movement_stations", false)
	_note(guide, "Green pad: Movement • Amber: Slopes • Pink: Obstacles • Blue: Camera • Gold: Posing & look target • Violet: Appearance. Walk to each labelled station to test it.")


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
	var move_to_text := "None"
	if _player.is_move_to_active():
		move_to_text = "Walking to selected target"
	var anim_name := "?"
	if _player.get_locomotion() != null:
		anim_name = String(_player.get_locomotion().get_current_animation())
	_movement_status.text = "State: %s • Speed: %.2f m/s • Animation: %s\nOn ground: %s • Run ready in %.2f s • Walk target: %s\nWalk %.2f m/s • Run %.2f m/s • Jump height %.2f m\nPermissions: walking %s, jumping %s, dashing %s, walking to target %s, following %s" % [
		String(_player.get_state_name()), _player.get_horizontal_speed(), anim_name,
		"yes" if _player.is_on_floor() else "no", _player.get_dash_cooldown_remaining(), move_to_text,
		cfg.walk_speed, cfg.run_speed, cfg.jump_height,
		"on" if cfg.can_move else "off", "on" if cfg.can_jump else "off", "on" if cfg.can_dash else "off",
		"on" if cfg.can_move_to else "off", "on" if cfg.can_follow else "off",
	]


# ---------------------------------------------------------------------------
# Actions tab
# ---------------------------------------------------------------------------

func _build_actions_tab() -> void:
	var holder := _new_tab_holder(&"actions")
	_action_status = _label("", "ActionStatus", 15, TEXT_COLOR)
	holder.add_child(_action_status)
	var library_section := _collapsible_section(holder, "Character actions", "actions_library", true)
	_action_buttons.clear()
	var runtime: CharacterActionRuntime = _player.get_action_runtime() if _player != null else null
	var available: Array[CharacterActionDefinition] = []
	if runtime != null:
		available = runtime.get_available_actions()
	if available.is_empty():
		_note(library_section, "No high-level actions are available for this character. Check Diagnostics or the character's action declaration.")
	else:
		for action in available:
			if action == null:
				continue
			var label := action.display_name if action.display_name != "" else String(action.action_id)
			var row := _row(library_section)
			var button := _make_button(row, label, "ButtonAction_%s" % String(action.action_id), Callable(self, "_on_action_pressed").bind(action.action_id))
			button.tooltip_text = action.description
			_action_buttons[action.action_id] = button
	_action_cancel_button = _make_button(library_section, "Cancel Active Action", "ButtonCancelAction", Callable(self, "_on_cancel_action_pressed"))
	var guide := _collapsible_section(holder, "About actions", "actions_guide", false)
	_note(guide, "Actions run through the Action SDK: request, validation, physical execution, procedural pose presentation and observed outcome. Unsupported or blocked actions explain why they failed and leave the character unchanged. Teleport, reset and switching characters force an interruption; committed actions such as Dash may reject cancellation.")


func _on_action_pressed(action_id: StringName) -> void:
	if _player == null:
		return
	var runtime := _player.get_action_runtime()
	if runtime == null:
		return
	_show_result(runtime.submit(action_id, {}, &"ui"))
	_refresh_actions_tab()


func _on_cancel_action_pressed() -> void:
	if _player == null:
		return
	_show_result(_player.CancelAction())
	_refresh_actions_tab()


func _refresh_actions_tab() -> void:
	if _action_status == null or _player == null:
		return
	var runtime := _player.get_action_runtime()
	if runtime == null or not runtime.is_configured():
		_action_status.text = "Actions unavailable: the character has no action runtime."
		return
	var snapshot := runtime.get_status_snapshot()
	var lines: Array[String] = []
	if bool(snapshot.get("library_valid", false)):
		var available_ids: Array = snapshot.get("available_actions", [])
		var names: Array[String] = []
		for id in available_ids:
			names.append(String(id))
		lines.append("Action library: %s • %d available: %s" % [String(snapshot.get("library_id", "")), names.size(), ", ".join(names) if not names.is_empty() else "(none)"])
	else:
		lines.append("Action library unavailable: %s" % String(snapshot.get("library_error", "no library resource")))
	var active: Dictionary = snapshot.get("active", {}) as Dictionary
	if not active.is_empty():
		var active_definition := runtime.get_action_definition(StringName(String(active.get("action_id", ""))))
		var cancel_policy := "cancelable" if active_definition == null or active_definition.cancelable else "committed, cannot cancel"
		lines.append("Active: %s (%s) • step %d/%d • %.2f s • pose %.0f%% • %s" % [
			String(active.get("display_name", "")), String(active.get("state", "")),
			int(active.get("step_index", 0)) + 1, maxi(1, int(active.get("steps_total", 0))),
			float(active.get("elapsed_seconds", 0.0)), clampf(float(active.get("pose_weight", 0.0)), 0.0, 1.0) * 100.0,
			cancel_policy,
		])
	else:
		lines.append("Active: none")
	var last: Dictionary = snapshot.get("last", {}) as Dictionary
	if not last.is_empty():
		lines.append("Last: %s -> %s (%s): %s" % [
			String(last.get("action_id", "")), String(last.get("state", "")),
			String(last.get("reason", "")), String(last.get("message", "")),
		])
	else:
		lines.append("Last: none yet. Choose an action to request it.")
	_action_status.text = "\n".join(lines)


# ---------------------------------------------------------------------------
# Camera tab
# ---------------------------------------------------------------------------

func _build_camera_tab() -> void:
	var holder := _new_tab_holder(&"camera")
	_camera_status = _label("", "CameraStatus", 15, TEXT_COLOR)
	holder.add_child(_camera_status)
	var presets := _collapsible_section(holder, "View presets", "camera_presets", true)
	var row1 := _row(presets)
	for preset in [&"back", &"front", &"left", &"right"]:
		var label := String(preset).capitalize()
		_make_button(row1, label, "ButtonCameraPreset_%s" % String(preset), Callable(self, "_on_camera_preset_pressed").bind(preset))
	var row2 := _row(presets)
	_make_button(row2, "Reset View", "ButtonCameraReset", Callable(self, "_on_camera_reset_pressed"))
	_make_button(row2, "Zoom In", "ButtonZoomIn", Callable(self, "_on_zoom_pressed").bind(-0.5))
	_make_button(row2, "Zoom Out", "ButtonZoomOut", Callable(self, "_on_zoom_pressed").bind(0.5))
	var manual := _collapsible_section(holder, "Orbit & zoom", "camera_orbit", true)
	var yaw_row := _make_slider_row(manual, "Orbit angle", 0.0, 360.0, 1.0, 0.0, Callable(self, "_on_camera_slider_changed").bind("yaw"), "CameraSliderYaw", Callable(self, "_on_camera_slider_reset").bind("yaw"), "ButtonCameraResetYaw")
	_camera_sliders["yaw"] = yaw_row[0]
	_camera_value_labels["yaw"] = yaw_row[1]
	var min_pitch := _camera.min_pitch_degrees if _camera != null else -20.0
	var max_pitch := _camera.max_pitch_degrees if _camera != null else 65.0
	var pitch_row := _make_slider_row(manual, "Vertical angle", min_pitch, max_pitch, 1.0, 12.0, Callable(self, "_on_camera_slider_changed").bind("pitch"), "CameraSliderPitch", Callable(self, "_on_camera_slider_reset").bind("pitch"), "ButtonCameraResetPitch")
	_camera_sliders["pitch"] = pitch_row[0]
	_camera_value_labels["pitch"] = pitch_row[1]
	var min_dist := _camera.min_distance if _camera != null else 1.2
	var max_dist := _camera.max_distance if _camera != null else 8.0
	var dist_row := _make_slider_row(manual, "Distance", min_dist, max_dist, 0.05, 3.6, Callable(self, "_on_camera_slider_changed").bind("distance"), "CameraSliderDistance", Callable(self, "_on_camera_slider_reset").bind("distance"), "ButtonCameraResetDistance")
	_camera_sliders["distance"] = dist_row[0]
	_camera_value_labels["distance"] = dist_row[1]
	_note(manual, "Drag an empty area of the screen to orbit, or pinch and use the zoom buttons. The camera never rotates an idle character; walls and slopes push the camera closer automatically.")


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


func _on_camera_slider_reset(which: String) -> void:
	if _camera == null:
		return
	match which:
		"yaw":
			_show_result(_camera.SetYawDegrees(_camera.default_yaw_degrees))
		"pitch":
			_show_result(_camera.SetPitchDegrees(_camera.default_pitch_degrees))
		"distance":
			_show_result(_camera.SetDistance(_camera.default_distance))
	_refresh_active_tab()


func _refresh_camera_tab() -> void:
	if _camera == null:
		return
	_camera_status.text = "Orbit angle %.1f deg • Tilt %.1f deg • Distance %.2f m (clear view %.2f m)\nTilt limits: %.0f to %.0f deg. Camera motion never turns the character." % [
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
	if _inspection_zoom_label != null:
		_inspection_zoom_label.text = "View %.2f m" % _camera.GetTargetDistance()


# ---------------------------------------------------------------------------
# Body & Pose tab
# ---------------------------------------------------------------------------

func _build_body_pose_tab() -> void:
	var holder := _new_tab_holder(&"body_pose")
	_pose_summary = _label("", "PoseSummary", 15, TEXT_COLOR)
	holder.add_child(_pose_summary)
	var quick := _collapsible_section(holder, "Quick poses", "pose_quick", true)
	var quick_row := _row(quick)
	_make_button(quick_row, "Turn Head", "ButtonQuickHead", Callable(self, "_on_quick_pose_pressed").bind(&"Head", Vector3(120, 0, 0)))
	_make_button(quick_row, "Bend Knee", "ButtonQuickKnee", Callable(self, "_on_quick_pose_pressed").bind(&"Shin.L", Vector3(-120, 0, 0)))
	_make_button(quick_row, "Bend Elbow", "ButtonQuickElbow", Callable(self, "_on_quick_pose_pressed").bind(&"Lower_Arm.L", Vector3(160, 0, 0)))
	var joint_section := _collapsible_section(holder, "Adjust a joint", "pose_joint", true)
	var joint_row := _row(joint_section)
	var joint_label := _label("Joint", "", 15, MUTED)
	joint_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	joint_label.custom_minimum_size = Vector2(52, 0)
	joint_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	joint_row.add_child(joint_label)
	_joint_option = OptionButton.new()
	_joint_option.name = &"JointOption"
	_joint_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_joint_option.custom_minimum_size = Vector2(0, 48)
	_joint_option.clip_text = true
	_joint_option.fit_to_longest_item = false
	joint_row.add_child(_joint_option)
	_joint_bone_names.clear()
	if _rig != null:
		for bone_key in _rig.get_joint_profiles().keys():
			_joint_bone_names.append(StringName(String(bone_key)))
	_joint_bone_names.sort_custom(func(a: StringName, b: StringName) -> bool: return String(a) < String(b))
	for i in _joint_bone_names.size():
		_joint_option.add_item(_friendly_joint_name(_joint_bone_names[i]), i)
		if _joint_bone_names[i] == &"Head":
			_selected_joint = &"Head"
			_joint_option.select(i)
	_joint_option.item_selected.connect(_on_joint_selected)
	var axis_names: Array[String] = ["X", "Y", "Z"]
	for axis_index in 3:
		var axis_name: String = axis_names[axis_index]
		var axis_slider_row := _make_slider_row(joint_section, "Tilt %s" % axis_name, -180.0, 180.0, 1.0, 0.0, Callable(self, "_on_joint_axis_changed").bind(axis_index), "JointAxis%s" % axis_name, Callable(self, "_on_joint_axis_reset").bind(axis_index), "ButtonJointReset%s" % axis_name)
		_joint_sliders.append(axis_slider_row[0] as HSlider)
		_joint_axis_labels.append(axis_slider_row[1] as Label)
		(axis_slider_row[1] as Label).text = "0 deg"
	var row_apply := _row(joint_section)
	_make_button(row_apply, "Apply Joint Pose", "ButtonApplyJointPose", Callable(self, "_on_apply_joint_pressed"))
	_make_button(row_apply, "Reset Joint", "ButtonClearJointPose", Callable(self, "_on_clear_joint_pressed"))
	var gaze := _collapsible_section(holder, "Look & gaze", "pose_gaze", true)
	var row_look1 := _row(gaze)
	_make_button(row_look1, "Look at Marker", "ButtonLookAtOrb", Callable(self, "_on_look_at_orb_pressed"))
	_make_button(row_look1, "Aim Head at Marker", "ButtonAimHeadOrb", Callable(self, "_on_aim_head_orb_pressed"))
	var row_look2 := _row(gaze)
	_make_button(row_look2, "Automatic Gaze", "ButtonAutoLook", Callable(self, "_on_auto_look_pressed"))
	var arms := _collapsible_section(holder, "Arm reach", "pose_arms", false)
	var row_reach := _row(arms)
	_make_button(row_reach, "Reach Left Side", "ButtonReachLeft", Callable(self, "_on_reach_pressed").bind(&"left", false))
	_make_button(row_reach, "Reach Far Right", "ButtonReachRightFar", Callable(self, "_on_reach_pressed").bind(&"right", true))
	_make_button(row_reach, "Release Arms", "ButtonReleaseArms", Callable(self, "_on_release_arms_pressed"))
	var feet := _collapsible_section(holder, "Feet & body physics", "pose_feet", true)
	var row_feet := _row(feet)
	_make_button(row_feet, "Raise Left Foot", "ButtonFootTargetLeft", Callable(self, "_on_foot_target_pressed"))
	_make_button(row_feet, "Reset Feet", "ButtonReleaseFeet", Callable(self, "_on_release_feet_pressed"))
	_pose_foot_check = _make_check(feet, "Automatic Foot Placement", "PoseFootPlacementCheck", Callable(self, "_on_pose_foot_toggled"), false)
	_pose_secondary_check = _make_check(feet, "Hair & Body Physics", "PoseSecondaryCheck", Callable(self, "_on_pose_secondary_toggled"), true)
	_note(feet, "Automatic Foot Placement keeps feet near the ground on slopes. Hair & Body Physics adds spring motion to hair and accessories. Limits are applied after posing, so extreme angles are safely reduced.")


func _friendly_joint_name(bone: StringName) -> String:
	var text := String(bone)
	text = text.replace("Lower_Arm", "Lower Arm").replace("Upper_Arm", "Upper Arm")
	text = text.replace("Tigh", "Thigh").replace("_", " ")
	text = text.replace(".L", " (left)").replace(".R", " (right)")
	return text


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


func _on_joint_axis_reset(axis_index: int) -> void:
	if axis_index < 0 or axis_index >= _joint_sliders.size():
		return
	_updating_ui = true
	_joint_sliders[axis_index].value = 0.0
	_updating_ui = false
	_joint_axis_labels[axis_index].text = "0 deg"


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
	if _pose_summary != null:
		_pose_summary.text = "Selected joint: %s • Requested tilt: X %.0f deg / Y %.0f deg / Z %.0f deg\nAutomatic Foot Placement: %s • Hair & Body Physics: %s\nLook target: %s • Arm reach: %s • Foot helper: %s" % [
			_friendly_joint_name(_selected_joint),
			_joint_sliders[0].value if _joint_sliders.size() == 3 else 0.0,
			_joint_sliders[1].value if _joint_sliders.size() == 3 else 0.0,
			_joint_sliders[2].value if _joint_sliders.size() == 3 else 0.0,
			"On" if _rig.is_foot_placement_enabled() else "Off",
			"On" if _rig.is_secondary_enabled() else "Off",
			"Manual" if bool(look_paths.get("manual", false)) else "Automatic",
			"Active" if not reach_info.is_empty() else "Idle",
			"Active" if not foot_info.is_empty() else "Idle",
		]
	if _pose_status != null:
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
	if _pose_secondary_check != null:
		_pose_secondary_check.button_pressed = _rig.is_secondary_enabled()
	if _pose_foot_check != null:
		_pose_foot_check.button_pressed = _rig.is_foot_placement_enabled()
	_updating_ui = false


func _compact_chain(info: Dictionary) -> String:
	if info.is_empty():
		return "inactive"
	if info.has("missing_bone"):
		return "missing bone"
	return "d=%.2f/%.2f m err=%.3f%s" % [float(info.get("distance", 0.0)), float(info.get("reachable", 0.0)), float(info.get("error", 0.0)), " clamped" if bool(info.get("clamped", false)) else ""]


# ---------------------------------------------------------------------------
# Customize tab
# ---------------------------------------------------------------------------

func _friendly_slot_name(slot: StringName) -> String:
	match String(slot):
		"top": return "Top outfit"
		"bottom": return "Bottom outfit"
		"accessory": return "Accessory"
		"body": return "Body"
		"face": return "Face"
		"hair": return "Hair"
		"shoes": return "Footwear"
		_: return String(slot).replace("_", " ").capitalize()


func _friendly_asset_name(slot: StringName, asset_id: StringName) -> String:
	# Short, non-technical names keep the option lists readable and prevent a
	# single authored slot from widening the entire drawer on narrow phones.
	if slot == &"accessory":
		match String(asset_id):
			"none": return "None (empty slot)"
			"test_ribbon_crimson": return "Crimson Ribbon"
			"test_ribbon_azure": return "Azure Ribbon"
	match slot:
		&"body": return "Rosalie body (fixed)"
		&"face": return "Rosalie face (fixed)"
		&"hair": return "Rosalie hair (fixed)"
		&"upper_clothing": return "Authored upper outfit"
		&"lower_clothing": return "Authored lower outfit"
		&"footwear": return "Rosalie boots (fixed)"
	var asset := _appearance.get_asset(slot, asset_id) if _appearance != null else null
	if asset != null and asset.display_name != "":
		return asset.display_name
	return String(asset_id).replace("_", " ").capitalize()


func _friendly_preset_name(preset_id: StringName) -> String:
	match String(preset_id):
		"default": return "Default Look"
		"test_styled": return "Styled Test Look"
		_: return String(preset_id).replace("_", " ").capitalize()


func _build_customize_tab() -> void:
	var holder := _new_tab_holder(&"customize")
	_customize_summary = _label("", "CustomizeSummary", 15, TEXT_COLOR)
	holder.add_child(_customize_summary)
	if _appearance == null:
		var active_name := "This character"
		if _player != null and _player.get_character_definition() != null:
			active_name = _player.get_character_definition().display_name
		_customize_summary.text = "%s uses procedural visuals; appearance controls are unavailable." % active_name
		var unavailable_note := _note(holder, "Switch to a character with authored visuals to edit outfits, colors and body shape.")
		unavailable_note.name = &"CustomizeUnavailable"
		return
	var presets := _collapsible_section(holder, "Saved looks", "customize_presets", true)
	var preset_flow := HFlowContainer.new()
	preset_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preset_flow.add_theme_constant_override("h_separation", 8)
	preset_flow.add_theme_constant_override("v_separation", 8)
	presets.add_child(preset_flow)
	for preset_id in _appearance.get_preset_ids():
		_make_button(preset_flow, _friendly_preset_name(StringName(preset_id)), "ButtonPreset_%s" % preset_id, Callable(self, "_on_preset_pressed").bind(StringName(preset_id)), false, Vector2(148, 48))
	_make_button(preset_flow, "Reset Look", "ButtonAppearanceReset", Callable(self, "_on_appearance_reset_pressed"), false, Vector2(118, 48))
	var outfit := _collapsible_section(holder, "Outfit & accessories", "customize_outfit", true)
	for slot_name in _appearance.get_slots():
		var slot := StringName(slot_name)
		var slot_row := _row(outfit)
		var slot_label := _label(_friendly_slot_name(slot), "", 15, MUTED)
		slot_label.custom_minimum_size = Vector2(108, 0)
		slot_label.autowrap_mode = TextServer.AUTOWRAP_OFF
		slot_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		slot_row.add_child(slot_label)
		var option := OptionButton.new()
		option.name = StringName("SlotOption_%s" % String(slot))
		option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		option.custom_minimum_size = Vector2(0, 48)
		option.clip_text = true
		option.fit_to_longest_item = false
		var ids: Array[StringName] = _appearance.get_asset_ids(slot)
		_slot_asset_ids[slot] = ids
		for i in ids.size():
			var asset := _appearance.get_asset(slot, ids[i])
			option.add_item(_friendly_asset_name(slot, ids[i]), i)
			option.set_item_metadata(i, ids[i])
			if asset != null:
				option.set_item_tooltip(i, "%s\nLicense: %s\n%s" % [asset.display_name, asset.license, asset.provenance])
		if slot != &"accessory" and ids.size() <= 1:
			option.disabled = true
			option.tooltip_text = "Authored %s is fixed — no alternate art is bundled for this slot." % _friendly_slot_name(slot)
			option.focus_mode = Control.FOCUS_NONE
		option.item_selected.connect(_on_slot_selected.bind(slot))
		slot_row.add_child(option)
		_slot_options[slot] = option
	var accessory_row := _row(outfit)
	_make_button(accessory_row, "Remove Accessory", "ButtonUnequipAccessory", Callable(self, "_on_unequip_accessory_pressed"))
	_make_button(accessory_row, "Check Accessory", "ButtonValidateAccessory", Callable(self, "_on_validate_accessory_pressed"))
	_note(outfit, "The authored outfit is fixed. Accessories can be swapped between the empty slot and the two original test ribbons.")
	var colors := _collapsible_section(holder, "Colors", "customize_colors", true)
	for entry in COLOR_ROWS:
		var channel := StringName(entry[0])
		var color_row := _row(colors)
		var color_label := _label(String(entry[1]), "", 15, MUTED)
		color_label.custom_minimum_size = Vector2(108, 0)
		color_label.autowrap_mode = TextServer.AUTOWRAP_OFF
		color_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		color_row.add_child(color_label)
		var picker := ColorPickerButton.new()
		picker.name = StringName("Color_%s" % String(channel))
		picker.edit_alpha = false
		picker.custom_minimum_size = Vector2(128, 48)
		picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		picker.color = _appearance.get_color(channel)
		picker.color_changed.connect(_on_color_changed.bind(channel))
		color_row.add_child(picker)
		_color_buttons[channel] = picker
	_make_button(colors, "Reset Colors", "ButtonResetTints", Callable(self, "_on_reset_tints_pressed"))
	var body := _collapsible_section(holder, "Body shape", "customize_body", true)
	for entry in BODY_PARAMETER_ROWS:
		var param := String(entry[0])
		var limits: Vector2 = AppearanceManager.BODY_PARAMETER_LIMITS[param]
		var current := float(_appearance.get_body_parameters().get(param, 1.0))
		var slider_row := _make_slider_row(body, String(entry[1]), limits.x, limits.y, 0.01, current, Callable(self, "_on_body_slider_changed").bind(param), "BodyParam_%s" % param, Callable(self, "_on_body_slider_reset").bind(param), "ButtonBodyReset_%s" % param)
		_body_sliders[param] = slider_row[0]
		_body_value_labels[param] = slider_row[1]
	_note(body, "Shape changes stay within safe limits; height and leg length keep the character grounded.")
	var face := _collapsible_section(holder, "Face expression", "customize_face", true)
	var morph_row := _row(face)
	var morph_label := _label("Expression", "", 15, MUTED)
	morph_label.custom_minimum_size = Vector2(86, 0)
	morph_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	morph_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	morph_row.add_child(morph_label)
	_morph_option = OptionButton.new()
	_morph_option.name = &"MorphOption"
	_morph_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_morph_option.custom_minimum_size = Vector2(0, 48)
	_morph_option.clip_text = true
	_morph_option.fit_to_longest_item = false
	_morph_names.clear()
	if _rig != null and _rig.get_face_animator() != null:
		for shape in _rig.get_face_animator().get_morph_shapes():
			_morph_names.append(StringName(shape))
	for i in _morph_names.size():
		_morph_option.add_item(String(_morph_names[i]).replace("_", " "), i)
		if _morph_names[i] == &"Mounth_Smile":
			_morph_selected_index = i
			_morph_option.select(i)
	if _morph_names.is_empty():
		_morph_option.add_item("No expressions available", 0)
		_morph_option.disabled = true
	_morph_option.item_selected.connect(_on_morph_selected)
	morph_row.add_child(_morph_option)
	var morph_slider_row := _make_slider_row(face, "Strength", 0.0, 1.0, 0.01, 0.0, Callable(self, "_on_morph_slider_changed"), "MorphSlider", Callable(self, "_on_morph_reset"), "ButtonMorphReset")
	_morph_slider = morph_slider_row[0] as HSlider
	_morph_value_label = morph_slider_row[1] as Label
	_note(face, "Expressions blend with automatic blinking and face animation. Set strength to 0 to turn an expression off.")
	var save := _collapsible_section(holder, "Save & load", "customize_save", true)
	var json_row := _row(save)
	_make_button(json_row, "Save Look", "ButtonSaveAppearance", Callable(self, "_on_save_appearance_pressed"))
	_make_button(json_row, "Load Look", "ButtonLoadAppearance", Callable(self, "_on_load_appearance_pressed"))
	_note(save, "Saves only data (no scripts or resources). Invalid files are rejected and your current look stays unchanged. File location is listed in Diagnostics.")
	var details := _collapsible_section(holder, "Asset details & licenses", "customize_details", false)
	_appearance_asset_info = _label("", "AppearanceAssetInfo", 14, MUTED)
	details.add_child(_appearance_asset_info)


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
	var last := CharacterCommandResult.accepted(&"tints_reset", "All color tints reset to neutral white.")
	for channel in AppearanceManager.COLOR_CHANNELS:
		last = _appearance.SetColor(StringName(channel), Color.WHITE)
	_show_result(last)
	_refresh_active_tab()


func _on_body_slider_changed(value: float, param: String) -> void:
	if _updating_ui or _appearance == null:
		return
	_show_result(_appearance.SetBodyParameter(StringName(param), value))
	_refresh_active_tab()


func _on_body_slider_reset(param: String) -> void:
	if _appearance == null:
		return
	_show_result(_appearance.SetBodyParameter(StringName(param), 1.0))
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
	if _morph_value_label != null:
		_morph_value_label.text = "%.2f" % value
	_refresh_active_tab()


func _on_morph_reset() -> void:
	if _morph_slider != null:
		_updating_ui = true
		_morph_slider.value = 0.0
		_updating_ui = false
	if _morph_value_label != null:
		_morph_value_label.text = "0.00"
	if _appearance != null and not _morph_names.is_empty():
		var shape_name := _morph_names[clampi(_morph_selected_index, 0, _morph_names.size() - 1)]
		_show_result(_appearance.SetBodyParameter(StringName("morph:%s" % String(shape_name)), 0.0))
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
	if _appearance == null:
		return
	var params := _appearance.get_body_parameters()
	var morphs := _appearance.get_morphs()
	var total_morphs := _morph_names.size()
	if _customize_summary != null:
		_customize_summary.text = "Look: %s • Accessory: %s • Expressions active: %d\nHeight %.2f • Arm & leg %.2f • Width %.2f • Head %.2f" % [
			_friendly_preset_name(_appearance.get_active_preset_id()),
			_friendly_asset_name(&"accessory", _appearance.get_equipped(&"accessory")),
			morphs.size(),
			float(params["height"]), float(params["limb_length"]), float(params["body_width"]), float(params["head_size"]),
		]
	if _appearance_status != null:
		_appearance_status.text = "Preset: %s | Accessory: %s | leg offset %.3f m\nRender scales: height %.2f, limb %.2f, width %.2f, head %.2f | active morphs %d / %d\nTint material overrides: skin %d, eyes %d, hair %d | state schema v%d\nDefault save path: %s" % [
			String(_appearance.get_active_preset_id()), String(_appearance.get_equipped(&"accessory")), _appearance.get_last_leg_extension(),
			float(params["height"]), float(params["limb_length"]), float(params["body_width"]), float(params["head_size"]),
			morphs.size(), total_morphs,
			_appearance.get_material_override_count(&"skin"), _appearance.get_material_override_count(&"eyes"), _appearance.get_material_override_count(&"hair"),
			AppearanceManager.SCHEMA_VERSION, AppearanceManager.DEFAULT_SAVE_PATH,
		]
	var accessory_id := _appearance.get_equipped(&"accessory")
	var accessory_asset := _appearance.get_asset(&"accessory", accessory_id)
	if _appearance_asset_info != null:
		if accessory_asset != null and accessory_id != &"none":
			_appearance_asset_info.text = "%s | License: %s | Provenance: %s" % [accessory_asset.display_name, accessory_asset.license, accessory_asset.provenance]
		else:
			_appearance_asset_info.text = "Required slots use authored fused assets (validated, non-replaceable). Accessory slot is empty; choose Crimson Ribbon or Azure Ribbon to test swapping."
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
# Model & Clothing visibility tab
# ---------------------------------------------------------------------------

func _ensure_visibility_icons() -> void:
	if not _visibility_icons.is_empty():
		return
	_visibility_icons["checked"] = _make_visibility_icon("checked")
	_visibility_icons["unchecked"] = _make_visibility_icon("unchecked")
	_visibility_icons["mixed"] = _make_visibility_icon("mixed")


func _make_visibility_icon(kind: String) -> ImageTexture:
	var size := 28
	var image := Image.create(size, size, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	var border := Color(0.84, 0.86, 0.95, 1.0)
	var fill := Color(0.11, 0.13, 0.19, 1.0)
	if kind == "checked":
		fill = Color(0.50, 0.25, 0.37, 1.0)
	elif kind == "mixed":
		fill = Color(0.27, 0.30, 0.40, 1.0)
	for y in range(3, size - 3):
		for x in range(3, size - 3):
			var is_border := x == 3 or x == size - 4 or y == 3 or y == size - 4
			image.set_pixel(x, y, border if is_border else fill)
	if kind == "checked":
		_draw_icon_line(image, Vector2i(7, 14), Vector2i(12, 19), Color(1.0, 0.90, 0.95, 1.0))
		_draw_icon_line(image, Vector2i(12, 19), Vector2i(21, 8), Color(1.0, 0.90, 0.95, 1.0))
	elif kind == "mixed":
		_draw_icon_line(image, Vector2i(7, 14), Vector2i(20, 14), Color(0.75, 1.0, 0.92, 1.0))
	return ImageTexture.create_from_image(image)


func _draw_icon_line(image: Image, from: Vector2i, to: Vector2i, color: Color) -> void:
	var steps := maxi(absi(to.x - from.x), absi(to.y - from.y))
	for i in range(steps + 1):
		var t := float(i) / float(maxi(1, steps))
		var x := int(round(lerpf(float(from.x), float(to.x), t)))
		var y := int(round(lerpf(float(from.y), float(to.y), t)))
		for oy in range(-1, 2):
			for ox in range(-1, 2):
				var px := clampi(x + ox, 0, image.get_width() - 1)
				var py := clampi(y + oy, 0, image.get_height() - 1)
				image.set_pixel(px, py, color)


func _build_visibility_tab() -> void:
	var holder := _new_tab_holder(&"model")
	_visibility_summary = _label("", "VisibilitySummary", 15, TEXT_COLOR)
	holder.add_child(_visibility_summary)
	if _appearance == null:
		_note(holder, "Model and clothing visibility controls are unavailable in this scene.")
		return
	_ensure_visibility_icons()
	var actions := _collapsible_section(holder, "Visibility actions", "visibility_actions", true)
	var flow := HFlowContainer.new()
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	flow.add_theme_constant_override("h_separation", 6)
	flow.add_theme_constant_override("v_separation", 6)
	actions.add_child(flow)
	_make_button(flow, "Show All", "ButtonVisibilityShowAll", Callable(self, "_on_visibility_show_all"), false, Vector2(90, 48))
	_make_button(flow, "Hide All", "ButtonVisibilityHideAll", Callable(self, "_on_visibility_hide_all"), false, Vector2(84, 48))
	_make_button(flow, "Restore Defaults", "ButtonVisibilityRestoreDefaults", Callable(self, "_on_visibility_restore_defaults"), false, Vector2(148, 48))
	_note(actions, "Visibility is temporary and reversible. It never changes which outfit or accessory is equipped, and saved looks include these show/hide choices.")
	var tree := _collapsible_section(holder, "Character & clothing parts", "visibility_tree", true)
	var manager := _appearance.get_visibility_manager()
	if manager == null:
		_note(holder, "Visibility model is unavailable.")
		return
	for item_id in manager.get_ordered_ids():
		var def := manager.get_item_definition(item_id)
		var depth := manager.get_depth(item_id)
		var row := HBoxContainer.new()
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_theme_constant_override("separation", 0)
		tree.add_child(row)
		var indent := Control.new()
		indent.custom_minimum_size = Vector2(float(depth) * 14.0, 1.0)
		indent.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(indent)
		var check := CheckBox.new()
		check.name = StringName("Visibility_%s" % String(item_id))
		check.text = String(def.get("label", String(item_id)))
		check.custom_minimum_size = Vector2(0, 48)
		check.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		check.clip_text = false
		check.tooltip_text = String(def.get("description", ""))
		check.add_theme_font_size_override("font_size", 14 if manager.is_leaf(item_id) else 15)
		if manager.is_group(item_id):
			check.add_theme_color_override("font_color", ACCENT)
			check.add_theme_color_override("font_pressed_color", ACCENT)
		check.add_theme_icon_override("checked", _visibility_icons["checked"] as Texture2D)
		check.add_theme_icon_override("unchecked", _visibility_icons["unchecked"] as Texture2D)
		check.add_theme_icon_override("checked_disabled", _visibility_icons["checked"] as Texture2D)
		check.add_theme_icon_override("unchecked_disabled", _visibility_icons["unchecked"] as Texture2D)
		check.toggled.connect(_on_visibility_toggled.bind(item_id))
		row.add_child(check)
		_visibility_checks[item_id] = check
	var notes := _collapsible_section(holder, "How hiding works", "visibility_notes", false)
	_note(notes, "Body skin, face, nose detail, eye shadow, iris and eye highlights share the authored Body_Highpoly and Body_Lowpoly meshes. They are concealed safely at surface level (discarded fragments) without deleting nodes, changing materials/resources, breaking morphs or skinning, or inventing replacement body geometry. Hiding skin therefore leaves no fabricated body under clothing; showing it restores the authored surface exactly.")
	_note(notes, "Hair, each clothing piece and equipped ribbon accessories are separate meshes; each clothing toggle hides its paired high- and low-detail meshes together. Item names are descriptive labels derived from the authored mesh regions and weights because the source meshes are only named Cloth_Highpoly_### / Cloth_Lowpoly_###. The equipped ribbon visibility is combined with the Graphics tab's global Show Accessories switch.")


func _on_visibility_toggled(pressed: bool, item_id: StringName) -> void:
	if _updating_ui or _appearance == null:
		return
	var manager := _appearance.get_visibility_manager()
	if manager == null:
		return
	var target := pressed
	if manager.is_group(item_id):
		# Mixed state is displayed as pressed; a tap on mixed reveals the whole group.
		if _appearance.get_visibility_group_state(item_id) == "mixed":
			target = true
	_show_result(_appearance.SetItemVisible(item_id, target))
	_refresh_visibility_tab()


func _on_visibility_show_all() -> void:
	if _appearance == null:
		return
	_show_result(_appearance.SetAllVisible(true))
	_refresh_visibility_tab()


func _on_visibility_hide_all() -> void:
	if _appearance == null:
		return
	_show_result(_appearance.SetAllVisible(false))
	_refresh_visibility_tab()


func _on_visibility_restore_defaults() -> void:
	if _appearance == null:
		return
	_show_result(_appearance.RestoreVisibilityDefaults())
	_refresh_visibility_tab()


func _refresh_visibility_tab() -> void:
	if _appearance == null or _visibility_summary == null:
		return
	var manager := _appearance.get_visibility_manager()
	if manager == null:
		return
	var summary := _appearance.get_visibility_summary()
	var accessory_id := _appearance.get_equipped(&"accessory")
	_visibility_summary.text = "Model & Clothing\n%d of %d parts shown • %d hidden • %d clothing pieces\nMixed groups: %d • Accessory equipped: %s" % [
		int(summary.get("visible_leaves", 0)), int(summary.get("leaves", 0)),
		int(summary.get("hidden_leaves", 0)), int(summary.get("clothing_items", 0)),
		int(summary.get("mixed_groups", 0)),
		_friendly_asset_name(&"accessory", accessory_id),
	]
	_updating_ui = true
	for raw_id in _visibility_checks:
		var item_id := StringName(String(raw_id))
		var check := _visibility_checks[raw_id] as CheckBox
		if check == null:
			continue
		if manager.is_group(item_id):
			var group_state := _appearance.get_visibility_group_state(item_id)
			check.set_pressed_no_signal(group_state != "off")
			check.add_theme_icon_override("checked", (_visibility_icons["mixed"] if group_state == "mixed" else _visibility_icons["checked"]) as Texture2D)
			check.tooltip_text = "%s\n%s" % [manager.get_description(item_id), "State: %s" % group_state.capitalize()]
		else:
			check.set_pressed_no_signal(_appearance.is_item_visible(item_id))
			check.add_theme_icon_override("checked", _visibility_icons["checked"] as Texture2D)
			if item_id == &"accessory_ribbon":
				if accessory_id == &"none":
					check.tooltip_text = "%s\nNo ribbon is currently equipped; equipping one will obey this visibility choice." % manager.get_description(item_id)
				else:
					check.tooltip_text = manager.get_description(item_id)
	_updating_ui = false


func is_visibility_group_mixed(item_id: StringName) -> bool:
	if _appearance == null or _appearance.get_visibility_manager() == null:
		return false
	if not _appearance.get_visibility_manager().is_group(item_id):
		return false
	return _appearance.get_visibility_group_state(item_id) == "mixed"


func is_visibility_control_mixed(item_id: StringName) -> bool:
	## True when the visible tri-state checkbox currently shows the mixed icon.
	var check := _visibility_checks.get(item_id) as CheckBox
	if check == null:
		return false
	var mixed_icon := _visibility_icons.get("mixed") as Texture2D
	return mixed_icon != null and check.get_theme_icon(&"checked") == mixed_icon


# ---------------------------------------------------------------------------
# Graphics tab
# ---------------------------------------------------------------------------

func _friendly_tier_label(tier_name: StringName) -> String:
	match String(tier_name):
		"low": return "Battery Saver"
		"medium": return "Balanced"
		"high": return "High Detail"
		_: return String(tier_name).capitalize()


func _build_graphics_tab() -> void:
	var holder := _new_tab_holder(&"graphics")
	if _performance == null:
		_perf_desc = _label("Graphics controls are unavailable.", "PerformanceDesc", 14, MUTED)
		holder.add_child(_perf_desc)
		return
	_perf_desc = _label("", "PerformanceDesc", 14, MUTED)
	holder.add_child(_perf_desc)
	_graphics_summary = _label("", "GraphicsSummary", 15, TEXT_COLOR)
	holder.add_child(_graphics_summary)
	var detail := _collapsible_section(holder, "Detail level", "graphics_detail", true)
	var row := _row(detail)
	_make_button(row, "Battery Saver", "ButtonTierLow", Callable(self, "_on_tier_pressed").bind(PerformanceManager.QualityTier.LOW))
	_make_button(row, "Balanced", "ButtonTierMedium", Callable(self, "_on_tier_pressed").bind(PerformanceManager.QualityTier.MEDIUM))
	_make_button(row, "High Detail", "ButtonTierHigh", Callable(self, "_on_tier_pressed").bind(PerformanceManager.QualityTier.HIGH))
	_note(detail, "Lower detail levels save battery and improve frame rate. Changes apply immediately at runtime; authored assets and saved looks are never modified.")
	var visual := _collapsible_section(holder, "Visual options", "graphics_options", true)
	_perf_show_accessories_check = _make_check(visual, "Show Accessories", "PerfShowAccessoriesCheck", Callable(self, "_on_perf_show_accessories_toggled"), true)
	_perf_secondary_check = _make_check(visual, "Hair & Body Physics", "PerfSecondaryCheck", Callable(self, "_on_perf_secondary_toggled"), true)
	_perf_foot_check = _make_check(visual, "Automatic Foot Placement", "PerfFootCheck", Callable(self, "_on_perf_foot_toggled"), false)
	_note(visual, "Automatic Foot Placement and Hair & Body Physics are also available in Body & Pose. Raw performance numbers and debug output are in Diagnostics.")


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
	_show_result(CharacterCommandResult.accepted(&"stats_sampled", "Performance sampled: %.1f FPS (host value), %d draw calls." % [float(stats.get("fps", 0.0)), int(stats.get("draw_calls", 0))]))
	_refresh_active_tab()


func _on_stats_updated(stats: Dictionary) -> void:
	if _perf_stats != null:
		_apply_stats_text(stats)


func _apply_stats_text(stats: Dictionary) -> void:
	if _perf_stats == null:
		return
	_perf_stats.text = "Tier: %s | render scale %.2fx | viewport %s\nFPS (host): %.1f | draw calls: %d | primitives: %d\nStatic memory: %.1f MB | adapter: %s\nSecondary: %s | Foot IK: %s | Accessories visible: %s (%d meshes)" % [
		String(stats.get("tier_name", "?")), float(stats.get("render_scale", 1.0)), str(stats.get("viewport_size", Vector2.ZERO)),
		float(stats.get("fps", 0.0)), int(stats.get("draw_calls", 0)), int(stats.get("primitives", 0)),
		float(stats.get("static_memory_mb", 0.0)), String(stats.get("video_adapter", "unknown")),
		str(stats.get("secondary_enabled", false)), str(stats.get("foot_placement_enabled", false)),
		str(stats.get("accessories_visible", true)), int(stats.get("accessory_mesh_count", 0)),
	]


func _refresh_performance_tab() -> void:
	if _performance == null:
		return
	if _perf_desc != null:
		_perf_desc.text = "Detail level: %s\n%s" % [_friendly_tier_label(_performance.get_tier_name()), _performance.get_tier_description()]
	if _graphics_summary != null:
		_graphics_summary.text = "Current detail level: %s • Resolution scale %.2fx\nAccessories shown: %s • Hair & Body Physics: %s • Automatic Foot Placement: %s" % [
			_friendly_tier_label(_performance.get_tier_name()), float(_performance.GetStats().get("render_scale", 1.0)),
			"yes" if _performance.are_accessories_visible() else "no",
			"on" if (_rig != null and _rig.is_secondary_enabled()) else "off",
			"on" if (_rig != null and _rig.is_foot_placement_enabled()) else "off",
		]
	if _perf_stats != null:
		_apply_stats_text(_performance.GetStats())
	_updating_ui = true
	if _perf_show_accessories_check != null:
		_perf_show_accessories_check.button_pressed = _performance.are_accessories_visible()
	if _perf_secondary_check != null:
		_perf_secondary_check.button_pressed = _rig.is_secondary_enabled() if _rig != null else true
	if _perf_foot_check != null:
		_perf_foot_check.button_pressed = _rig.is_foot_placement_enabled() if _rig != null else false
	_updating_ui = false


# ---------------------------------------------------------------------------
# Diagnostics tab
# ---------------------------------------------------------------------------

func _build_diagnostics_tab() -> void:
	var holder := _new_tab_holder(&"diagnostics")
	var tools := _collapsible_section(holder, "Inspection tools", "diagnostics_tools", true)
	_debug_overlay_check = _make_check(tools, "Skeleton & collision overlay", "DebugOverlayCheck", Callable(self, "_on_debug_overlay_toggled"), false)
	_debug_overlay_check.tooltip_text = "Show bone and collision shapes for inspection (keyboard shortcut F3)."
	var tool_row := _row(tools)
	_make_button(tool_row, "Reset Pose", "ButtonResetPose", Callable(self, "_on_reset_pose_pressed"))
	_make_button(tool_row, "Reset Camera", "ButtonResetCamera", Callable(self, "_on_reset_camera_pressed"))
	_make_button(tools, "Reset Character", "ButtonDebugSafeReset", Callable(self, "_on_safe_reset_pressed"))
	_make_button(tools, "Sample Performance Now", "ButtonSampleStats", Callable(self, "_on_sample_stats_pressed"))
	var raw := _collapsible_section(holder, "System status (raw)", "diagnostics_raw", true)
	raw.add_child(_label("Character & controls", "", 14, ACCENT))
	_debug_status = _raw_label("DebugStatus")
	raw.add_child(_debug_status)
	raw.add_child(_label("Pose & rig", "", 14, ACCENT))
	_pose_status = _raw_label("PoseStatus")
	raw.add_child(_pose_status)
	raw.add_child(_label("Appearance", "", 14, ACCENT))
	_appearance_status = _raw_label("AppearanceStatus")
	raw.add_child(_appearance_status)
	raw.add_child(_label("Graphics & rendering state", "", 14, ACCENT))
	_perf_stats = _raw_label("PerformanceStats")
	raw.add_child(_perf_stats)
	_render_status = _raw_label("RenderStatus")
	raw.add_child(_render_status)
	raw.add_child(_label("Model & clothing visibility", "", 14, ACCENT))
	_visibility_status = _raw_label("VisibilityStatus")
	raw.add_child(_visibility_status)
	var rejected_section := _collapsible_section(holder, "Recent blocked requests", "diagnostics_rejected", true)
	_debug_rejected = _raw_label("DebugRejected")
	rejected_section.add_child(_debug_rejected)
	var notes := _collapsible_section(holder, "Technical notes", "diagnostics_notes", false)
	var tech_text := "Rendering root cause (Phase 2): the authored GLB declares cloth materials double-sided, but the extracted upstream Cloth_Material overrides them with cell_shader cull_back plus an inflated outline next-pass using cull_front. Open coat/cape shells therefore showed the dark outline pass from inside. Fix: a runtime-only derived shader with cull_disabled applied to cloth surfaces, preserving original textures, parameters, outline pass and authored files. Skin/eyes/hair are not blindly forced two-sided.\n\nDetail handoff: high and low meshes previously overlapped by 0.5 m (5.0 m end vs 4.5 m begin), allowing both LODs to render together. Boundaries are now equal with zero margin; no authored mesh is modified.\n\nCamera & input: screen-right is forward x world-up (-cos(yaw), 0, sin(yaw)); look input is negated so dragging/pushing right turns the view right. The camera never writes character facing. SpringArm collision shortens the arm; below 0.8 m the body is hidden to avoid clipped inner geometry. Tilt limits are -20 to +65 degrees.\n\nTouch: joystick uses radial deadzone + release hysteresis, response curve, acceleration/deceleration smoothing, and cancels all pointers on focus loss, backgrounding, resize, tab/panel changes and UI hide. New touches inside visible HUD regions are ignored by the gameplay overlay; existing tracked gestures retain ownership.\n\nPose limits are applied in the final PoseGuard pass on both skeletons after secondary/look-at motion. Unknown bones/axes are rejected; IK targets beyond reach clamp. Headless/desktop checks cannot validate Android GPU shader output, touch feel, FPS or layout on physical hardware."
	notes.add_child(_label(tech_text, "TechnicalNotes", 13, MUTED))
	_note(notes, "Rendering and camera fixes here are structurally verified by automated state checks; final visual and touch confirmation requires a physical Android playtest.")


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
	if _debug_rejected != null:
		if rejected.is_empty():
			_debug_rejected.text = "No blocked commands yet."
		else:
			var lines := PackedStringArray()
			var start := maxi(0, rejected.size() - 8)
			for i in range(start, rejected.size()):
				var entry: Dictionary = rejected[i]
				lines.append("%s:%s - %s" % [String(entry.get("status", "?")), String(entry.get("reason", "?")), String(entry.get("message", ""))])
			_debug_rejected.text = "\n".join(lines)
	_refresh_render_status()
	_updating_ui = true
	if _debug_overlay_check != null:
		_debug_overlay_check.button_pressed = _playground.is_debug_overlay_enabled() if _playground != null else false
	_updating_ui = false


func _refresh_render_status() -> void:
	if _render_status == null:
		return
	var cloth := _rig.get_cloth_material_state() if _rig != null else {}
	var lod := _performance.get_lod_scheme() if _performance != null else {}
	var audit := _rig.get_render_audit() if _rig != null else {}
	_render_status.text = "Render material fix (Mode 5): %d surfaces — %d opaque (ALPHA writers %d), %d transparent eye (ALPHA writers %d), %d cloth double-sided, %d dot, %d outline passes, %d concealed\nTransparent eye materials: %s | authored materials untouched: %s\nCloth double-sided override: %s (%d surfaces) | source shader derived, original outline next-pass preserved\nDetail handoff: high end %.1f m / low begin %.1f m (overlap %.1f m)\nCamera near clip %.2f m | collision sphere radius %.2f m + %.2f m margin | hide body under %.2f m\nCamera actual/target distance: %.2f / %.2f m | body hidden for camera: %s" % [
		int(audit.get("surfaces", 0)), int(audit.get("opaque_surfaces", 0)), int(audit.get("opaque_alpha_writers", 0)),
		int(audit.get("transparent_surfaces", 0)), int(audit.get("transparent_alpha_writers", 0)),
		int(audit.get("cloth_surfaces", 0)), int(audit.get("dot_surfaces", 0)),
		int(audit.get("outline_next_passes", 0)), int(audit.get("concealed_surfaces", 0)),
		", ".join(audit.get("transparent_materials", []) if audit.get("transparent_materials", []) is Array else PackedStringArray()),
		str(audit.get("authored_materials_untouched", false)),
		str(cloth.get("double_sided", false)), int(cloth.get("surfaces", 0)),
		float(lod.get("high_end", 0.0)), float(lod.get("low_begin", 0.0)), float(lod.get("overlap", 0.0)),
		_camera.near_clip if _camera != null else 0.0,
		_camera.collision_radius if _camera != null else 0.0,
		_camera.collision_margin if _camera != null else 0.0,
		_camera.occlusion_hide_distance if _camera != null else 0.0,
		_camera.GetActualDistance() if _camera != null else 0.0,
		_camera.GetTargetDistance() if _camera != null else 0.0,
		str(_rig.is_hidden_for_camera()) if _rig != null else "false",
	]
	if _visibility_status != null and _appearance != null:
		var vis_summary := _appearance.get_visibility_summary()
		var hidden_ids := PackedStringArray()
		for item_id in _appearance.get_visibility_manager().get_leaf_ids():
			if not _appearance.is_item_visible(item_id):
				hidden_ids.append(String(item_id))
		var visible_count := 0
		var total_leaves := 0
		if _appearance.get_visibility_manager() != null:
			for leaf in _appearance.get_visibility_manager().get_leaf_ids():
				total_leaves += 1
				if _appearance.is_item_visible(leaf):
					visible_count += 1
		_visibility_status.text = "Temporary visibility: %d / %d parts shown | hidden parts: %s | mixed groups: %d\nVisibility is separate from equipment IDs. Hidden body parts use discarded surface overrides; hidden meshes use MeshInstance3D.visible. Clothing hides paired high/low nodes; saving persists these booleans." % [
			visible_count, total_leaves,
			", ".join(hidden_ids) if not hidden_ids.is_empty() else "none",
			int(vis_summary.get("mixed_groups", 0)),
		]


# ---------------------------------------------------------------------------
# Panel touch scrolling, tap-versus-drag and input ownership
# ---------------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	# Only the expanded, visible panel scrolls. All other touches are left to
	# native GUI controls or CharacterTouchControls exactly as before.
	if event is InputEventScreenTouch:
		_handle_panel_screen_touch(event as InputEventScreenTouch)
	elif event is InputEventScreenDrag:
		_handle_panel_screen_drag(event as InputEventScreenDrag)
	elif event is InputEventMouseButton or event is InputEventMouseMotion:
		# On Android Godot may additionally emulate mouse events from the same
		# touch. Touch gestures already consumed by the panel must not reach
		# buttons a second time through that emulation. Excluded controls
		# (sliders, popups) never arm this guard, so their native input works.
		if _should_suppress_emulated_mouse(event):
			get_viewport().set_input_as_handled()


func _panel_accepts_gestures() -> bool:
	return _ui_visible and not _panel_collapsed and _panel != null and _panel.visible and _scroll != null and _scroll.is_visible_in_tree()


func _handle_panel_screen_touch(event: InputEventScreenTouch) -> void:
	if not _panel_accepts_gestures():
		if event.pressed and not _panel_touches.is_empty():
			cancel_panel_gestures()
		return
	var pos := event.position
	if _has_open_popup():
		return
	var inside := _scroll.get_global_rect().has_point(pos)
	if event.canceled:
		if _panel_touches.has(event.index):
			_panel_touches.erase(event.index)
			if _panel_scroll_touch_index == event.index:
				_panel_scroll_touch_index = -1
				_panel_scroll_dragging = false
			_panel_scroll_velocity = 0.0
			get_viewport().set_input_as_handled()
		return
	if event.pressed:
		if not inside:
			return
		# A new finger on the panel stops any remaining fling immediately.
		_panel_scroll_velocity = 0.0
		if _is_pointer_over_exclusive_control(pos):
			# Slider/scrollbar/OptionButton/ColorPicker keeps native ownership;
			# do not consume, do not scroll, do not replay a tap.
			return
		if _panel_touches.has(event.index):
			# Defensive: a lost release must not leave a stale gesture behind.
			_panel_touches.erase(event.index)
		var now := Time.get_ticks_msec()
		_panel_touches[event.index] = {
			"start": pos,
			"last": pos,
			"start_msec": now,
			"last_msec": now,
			"scrolling": false,
			"cancelled": _panel_scroll_touch_index != -1,
			"velocity": 0.0,
		}
		_arm_emulated_mouse_guard(pos)
		get_viewport().set_input_as_handled()
		return
	# Release.
	if not _panel_touches.has(event.index):
		# Release for a touch that never belonged to the panel (e.g. slider,
		# header, game gesture): leave native handling untouched.
		return
	var info := _panel_touches[event.index] as Dictionary
	_panel_touches.erase(event.index)
	get_viewport().set_input_as_handled()
	_arm_emulated_mouse_guard(pos)
	var now := Time.get_ticks_msec()
	var was_scroller := _panel_scroll_touch_index == event.index
	if was_scroller:
		_panel_scroll_touch_index = -1
		_panel_scroll_dragging = false
		var fling_velocity := float(info.get("velocity", 0.0))
		var since_last_drag := now - int(info.get("last_msec", now))
		if since_last_drag <= 110 and absf(fling_velocity) >= PANEL_FLING_MIN_SPEED:
			_panel_scroll_velocity = clampf(fling_velocity, -PANEL_FLING_MAX_SPEED, PANEL_FLING_MAX_SPEED)
		else:
			_panel_scroll_velocity = 0.0
		return
	if bool(info.get("scrolling", false)) or bool(info.get("cancelled", false)):
		return
	# Tap versus drag: only a short, nearly stationary touch activates a control.
	var start_pos: Vector2 = info.get("start", pos) as Vector2
	var duration := now - int(info.get("start_msec", now))
	if pos.distance_to(start_pos) <= PANEL_DRAG_THRESHOLD and duration <= PANEL_TAP_MAX_DURATION_MS:
		var button := _find_tappable_button_at(start_pos)
		if button != null:
			_activate_button_manually(button)


func _handle_panel_screen_drag(event: InputEventScreenDrag) -> void:
	if not _panel_touches.has(event.index):
		return
	if not _panel_accepts_gestures():
		cancel_panel_gestures()
		return
	var info := _panel_touches[event.index] as Dictionary
	var pos := event.position
	var last: Vector2 = info.get("last", pos) as Vector2
	var delta := pos - last
	if delta.is_zero_approx() and not event.relative.is_zero_approx():
		delta = event.relative
	var start: Vector2 = info.get("start", pos) as Vector2
	var now := Time.get_ticks_msec()
	var previous_msec := int(info.get("last_msec", now))
	info["last"] = pos
	info["last_msec"] = now
	var scrolling := bool(info.get("scrolling", false))
	if not scrolling:
		var travel := pos - start
		if travel.length() < PANEL_DRAG_THRESHOLD:
			_panel_touches[event.index] = info
			get_viewport().set_input_as_handled()
			return
		# Vertical swipes scroll; clearly horizontal swipes stay inert (no
		# horizontal scrolling in this drawer).
		if absf(travel.x) > absf(travel.y) * 1.35:
			# Preserve the original press point; a completed swipe is never a tap.
			info["cancelled"] = true
			info["velocity"] = 0.0
			_panel_touches[event.index] = info
			get_viewport().set_input_as_handled()
			return
		if _panel_scroll_touch_index != -1 and _panel_scroll_touch_index != event.index:
			# Another finger already owns scrolling; this pointer stays a no-op.
			_panel_touches[event.index] = info
			get_viewport().set_input_as_handled()
			return
		info["scrolling"] = true
		_panel_scroll_touch_index = event.index
		_panel_scroll_dragging = true
		_panel_scroll_velocity = 0.0
		# A second resting finger must not turn into an accidental tap while the
		# first finger is scrolling.
		for other_index in _panel_touches:
			if int(other_index) != event.index:
				var other := _panel_touches[other_index] as Dictionary
				other["cancelled"] = true
				_panel_touches[other_index] = other
		# Anchor content to the finger: apply the full travel since press.
		_scroll_panel_by(-travel.y)
		var dt := maxf(0.001, float(now - int(info.get("start_msec", now))) / 1000.0)
		info["velocity"] = clampf(travel.y / dt, -PANEL_FLING_MAX_SPEED, PANEL_FLING_MAX_SPEED)
		_panel_touches[event.index] = info
		get_viewport().set_input_as_handled()
		return
	if _panel_scroll_touch_index != event.index:
		_panel_touches[event.index] = info
		get_viewport().set_input_as_handled()
		return
	var dt := maxf(0.001, float(now - previous_msec) / 1000.0)
	_scroll_panel_by(-delta.y)
	# Exponential smoothing avoids jitter from irregular Android touch rates.
	var prev_velocity := float(info.get("velocity", 0.0))
	var inst_velocity := delta.y / dt
	info["velocity"] = clampf(lerpf(prev_velocity, inst_velocity, 0.55), -PANEL_FLING_MAX_SPEED, PANEL_FLING_MAX_SPEED)
	_panel_touches[event.index] = info
	get_viewport().set_input_as_handled()


func _scroll_panel_by(delta_pixels: float) -> void:
	if _scroll == null:
		return
	var max_scroll := _max_panel_scroll()
	if max_scroll <= 0:
		return
	var target := clampf(float(_scroll.scroll_vertical) + delta_pixels, 0.0, float(max_scroll))
	_scroll.scroll_vertical = int(round(target))


func _max_panel_scroll() -> int:
	if _scroll == null:
		return 0
	var bar := _scroll.get_v_scroll_bar()
	if bar == null:
		return 0
	return maxi(0, int(ceil(bar.max_value - bar.page)))


func _update_panel_inertia(delta: float) -> void:
	if absf(_panel_scroll_velocity) < 1.0:
		_panel_scroll_velocity = 0.0
		return
	if not _panel_accepts_gestures() or _panel_scroll_touch_index != -1 or not _panel_touches.is_empty():
		_panel_scroll_velocity = 0.0
		return
	var before := _scroll.scroll_vertical
	_scroll_panel_by(-_panel_scroll_velocity * delta)
	var after := _scroll.scroll_vertical
	if after == before:
		_panel_scroll_velocity = 0.0
		return
	_panel_scroll_velocity *= exp(-PANEL_FLING_FRICTION * delta)
	if absf(_panel_scroll_velocity) < 12.0:
		_panel_scroll_velocity = 0.0


func cancel_panel_gestures() -> void:
	_panel_touches.clear()
	_panel_scroll_touch_index = -1
	_panel_scroll_dragging = false
	_panel_scroll_velocity = 0.0


func is_panel_scroll_dragging() -> bool:
	return _panel_scroll_dragging


func get_panel_scroll_velocity() -> float:
	return _panel_scroll_velocity


func _arm_emulated_mouse_guard(pos: Vector2) -> void:
	_suppress_emulated_mouse_until_msec = Time.get_ticks_msec() + PANEL_EMULATED_MOUSE_GUARD_MS
	_suppress_emulated_mouse_origin = pos


func _should_suppress_emulated_mouse(event: InputEvent) -> bool:
	if Time.get_ticks_msec() > _suppress_emulated_mouse_until_msec:
		return false
	if not _panel_touches.is_empty() or _panel_scroll_touch_index != -1:
		return true
	var pos: Vector2 = event.position
	return pos.distance_to(_suppress_emulated_mouse_origin) <= 120.0


func _collect_controls_at(node: Node, pos: Vector2, out: Array[Control]) -> void:
	# Depth-first, back-to-front order: later siblings draw on top.
	if node is Control:
		var control := node as Control
		if not control.is_visible_in_tree():
			return
		if control.get_global_rect().has_point(pos):
			for child in control.get_children():
				_collect_controls_at(child, pos, out)
			out.append(control)
			return
	for child in node.get_children():
		_collect_controls_at(child, pos, out)


func _controls_under_scroll_point(pos: Vector2) -> Array[Control]:
	var result: Array[Control] = []
	if _scroll == null or not _scroll.is_visible_in_tree():
		return result
	if not _scroll.get_global_rect().has_point(pos):
		return result
	# Only controls inside the current tab's content can be hit. Start from the
	# ScrollContainer so its clipping viewport semantics apply.
	_collect_controls_at(_scroll, pos, result)
	return result


func _is_scroll_excluded_control(control: Control) -> bool:
	# Range covers HSlider/VSlider and HScrollBar/VScrollBar. OptionButton and
	# ColorPickerButton open popups with their own touch handling. Text entries
	# and SpinBox are not used in this UI but are kept exclusive for safety.
	return control is Range or control is OptionButton or control is ColorPickerButton or control is LineEdit or control is TextEdit or control is SpinBox


func _is_pointer_over_exclusive_control(pos: Vector2) -> bool:
	for control in _controls_under_scroll_point(pos):
		if _is_scroll_excluded_control(control):
			return true
	# A nested ScrollContainer (none today) would also own its own scrolling.
	for node in _scroll_content.find_children("*", "ScrollContainer", true, false):
		var nested := node as ScrollContainer
		if nested != null and nested != _scroll and nested.is_visible_in_tree() and nested.get_global_rect().has_point(pos):
			return true
	return false


func _is_manual_button(control: Control) -> bool:
	if not (control is Button):
		return false
	if control is OptionButton or control is ColorPickerButton or control is MenuButton:
		return false
	return true


func _find_tappable_button_at(pos: Vector2) -> Button:
	var controls := _controls_under_scroll_point(pos)
	# Controls are appended deepest-first/back-to-front, so the first tappable
	# button is the topmost one under the finger.
	for i in range(controls.size() - 1, -1, -1):
		var control := controls[i]
		if not _is_manual_button(control):
			continue
		var button := control as Button
		if button.disabled or not button.is_visible_in_tree():
			continue
		# Ignore buttons clipped outside the scroll viewport (their rect may
		# mathematically touch a point under an overlapping sibling header).
		if not _scroll.get_global_rect().intersects(button.get_global_rect()):
			continue
		return button
	return null


func _activate_button_manually(button: Button) -> void:
	if button == null or button.disabled:
		return
	if button.toggle_mode:
		var target := not button.button_pressed
		if button.button_group != null:
			# Same behavior as a native click: select this member, keep one on.
			for other in button.button_group.get_buttons():
				if other != button:
					other.set_pressed_no_signal(false)
		# Programmatic assignment emits toggled (used by section headers and all
		# CheckBox/CheckButton controls).
		button.button_pressed = target
		button.pressed.emit()
		return
	button.pressed.emit()


func _has_open_popup() -> bool:
	if _root == null or not _root.is_inside_tree():
		return false
	for node in _root.find_children("*", "Popup", true, false):
		var popup := node as Window
		if popup != null and popup.visible:
			return true
	for node in _root.find_children("*", "Window", true, false):
		var window := node as Window
		if window != null and window != get_window() and window.visible:
			return true
	return false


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
			color = Color(1.0, 0.82, 0.5, 1.0)
		CharacterCommandResult.Status.BLOCKED:
			color = Color(1.0, 0.52, 0.6, 1.0)
		CharacterCommandResult.Status.UNSUPPORTED:
			color = Color(0.82, 0.72, 1.0, 1.0)
	var message := result.message
	if message.length() > 150:
		message = message.substr(0, 147) + "..."
	_result_label.text = "Last: %s:%s - %s" % [result.status_name(), String(result.reason), message]
	_result_label.add_theme_color_override("font_color", color)


func _on_command_result(result: CharacterCommandResult) -> void:
	_show_result(result)


func _process(delta: float) -> void:
	_update_panel_inertia(delta)
	_refresh_timer += delta
	if _refresh_timer < 0.12:
		return
	_refresh_timer = 0.0
	if _ui_visible and not _panel_collapsed:
		_refresh_active_tab()


func _refresh_active_tab() -> void:
	match _active_tab:
		&"movement":
			_refresh_movement_tab()
		&"actions":
			_refresh_actions_tab()
		&"camera":
			_refresh_camera_tab()
		&"body_pose":
			_refresh_pose_tab()
		&"customize":
			_refresh_appearance_tab()
		&"model":
			_refresh_visibility_tab()
		&"graphics":
			_refresh_performance_tab()
		&"diagnostics":
			_refresh_diagnostics_tab()


func _refresh_diagnostics_tab() -> void:
	_refresh_pose_tab()
	_refresh_appearance_tab()
	_refresh_performance_tab()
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


func get_section_ids() -> Array[String]:
	var ids: Array[String] = []
	for key in _sections:
		ids.append(String(key))
	return ids


func get_tab_button_rects() -> Dictionary:
	var result: Dictionary = {}
	for tab in _tab_buttons:
		var button := _tab_buttons[tab] as Control
		if button != null:
			result[tab] = button.get_global_rect()
	return result
