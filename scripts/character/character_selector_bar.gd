class_name CharacterSelectorBar
extends PanelContainer

## Reusable mobile character selector populated from a CharacterSwitcher.
## Each registered controller gets a 48-56dp button with a generated portrait
## badge, short display name and an unmistakable active state. The bar observes
## switcher registration/activation so imported characters appear automatically.

signal character_selected(character: CharacterController)

const ACCENT := Color(1.0, 0.66, 0.77, 1.0)
const TEXT_COLOR := Color(0.96, 0.96, 0.99, 1.0)
const MUTED := Color(0.76, 0.79, 0.88, 1.0)
const BAR_BG := Color(0.045, 0.055, 0.082, 0.94)
const BORDER := Color(0.38, 0.40, 0.56, 0.92)
const CONTROL_BG := Color(0.15, 0.17, 0.24, 0.97)
const CONTROL_BORDER := Color(0.36, 0.39, 0.52, 0.95)

var _switcher: CharacterSwitcher
var _scroll: ScrollContainer
var _row: HBoxContainer
var _buttons: Dictionary = {}  # String character_id -> Button
var _controller_ids: Dictionary = {}  # Button instance id -> String character_id
var _compact: bool = false
var _portrait_cache: Dictionary = {}


func _init() -> void:
	name = &"CharacterSelectorBar"
	mouse_filter = Control.MOUSE_FILTER_STOP
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_stylebox_override("panel", _make_bar_style(false))
	_scroll = ScrollContainer.new()
	_scroll.name = &"SelectorScroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.follow_focus = false
	_scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_scroll)
	_row = HBoxContainer.new()
	_row.name = &"SelectorRow"
	_row.alignment = BoxContainer.ALIGNMENT_BEGIN
	_row.add_theme_constant_override("separation", 8)
	_row.mouse_filter = Control.MOUSE_FILTER_STOP
	_scroll.add_child(_row)


func _make_bar_style(compact: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = BAR_BG
	sb.border_color = BORDER
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(12)
	var pad_h := 6
	var pad_v := 4
	sb.content_margin_left = pad_h
	sb.content_margin_right = pad_h
	sb.content_margin_top = pad_v
	sb.content_margin_bottom = pad_v
	return sb


func _button_style(bg: Color, border: Color, border_width: int = 1) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_width)
	sb.set_corner_radius_all(10)
	sb.content_margin_left = 8
	sb.content_margin_right = 8
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	return sb


func bind_switcher(switcher: CharacterSwitcher) -> void:
	if _switcher == switcher:
		if _switcher != null:
			rebuild()
		return
	if _switcher != null:
		if _switcher.character_registered.is_connected(_on_roster_changed):
			_switcher.character_registered.disconnect(_on_roster_changed)
		if _switcher.character_unregistered.is_connected(_on_roster_unregistered):
			_switcher.character_unregistered.disconnect(_on_roster_unregistered)
		if _switcher.active_character_changed.is_connected(_on_active_changed):
			_switcher.active_character_changed.disconnect(_on_active_changed)
	_switcher = switcher
	if _switcher != null:
		_switcher.character_registered.connect(_on_roster_changed)
		_switcher.character_unregistered.connect(_on_roster_unregistered)
		_switcher.active_character_changed.connect(_on_active_changed)
	rebuild()


func get_bound_switcher() -> CharacterSwitcher:
	return _switcher


func _on_roster_changed(_character: CharacterController) -> void:
	rebuild()


func _on_roster_unregistered(_character: CharacterController) -> void:
	rebuild()


func _on_active_changed(_character: CharacterController, _previous: CharacterController) -> void:
	refresh_states()


func rebuild() -> void:
	if _row == null:
		return
	for child in _row.get_children():
		_row.remove_child(child)
		child.queue_free()
	_buttons.clear()
	_controller_ids.clear()
	if _switcher == null:
		return
	var active := _switcher.get_active_character()
	for character in _switcher.get_registered_characters():
		if character == null or not is_instance_valid(character):
			continue
		var definition := character.get_character_definition()
		if definition == null:
			continue
		var character_id := String(definition.character_id)
		if character_id == "":
			character_id = "character_%d" % _buttons.size()
		var button := Button.new()
		button.name = StringName("ButtonCharacter_%s" % character_id)
		button.toggle_mode = true
		button.button_pressed = character == active
		button.text = _button_label(definition, character == active)
		button.tooltip_text = "%s — tap to switch characters without restarting.\nID: %s" % [definition.display_name, character_id]
		button.clip_text = true
		button.custom_minimum_size = Vector2(148 if _compact else 158, 48 if _compact else 56)
		button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		button.add_theme_font_size_override("font_size", 13 if _compact else 14)
		button.add_theme_color_override("font_color", TEXT_COLOR)
		button.add_theme_color_override("font_hover_color", Color.WHITE)
		button.add_theme_color_override("font_pressed_color", Color.WHITE)
		button.add_theme_color_override("font_focus_color", Color.WHITE)
		button.add_theme_stylebox_override("normal", _button_style(CONTROL_BG, CONTROL_BORDER))
		button.add_theme_stylebox_override("hover", _button_style(Color(0.23, 0.25, 0.36, 0.99), ACCENT))
		button.add_theme_stylebox_override("pressed", _button_style(Color(0.46, 0.22, 0.33, 0.99), ACCENT, 2))
		button.add_theme_stylebox_override("hover_pressed", _button_style(Color(0.52, 0.25, 0.37, 0.99), ACCENT, 2))
		button.add_theme_stylebox_override("focus", _button_style(Color(0, 0, 0, 0), ACCENT, 2))
		var icon := _get_portrait(character_id)
		if icon != null:
			button.icon = icon
			button.expand_icon = true
			button.add_theme_constant_override("icon_max_width", 34 if _compact else 40)
		button.pressed.connect(_on_button_pressed.bind(character))
		_row.add_child(button)
		_buttons[character_id] = button
		_controller_ids[button.get_instance_id()] = character_id
	refresh_states()


func _display_short_name(definition: CharacterDefinition) -> String:
	var full := definition.display_name.strip_edges()
	if full == "":
		full = String(definition.character_id).replace("_", " ").capitalize()
	var pieces := full.split(" ", false)
	if pieces.is_empty():
		return full
	return pieces[0]


func _button_label(definition: CharacterDefinition, active: bool) -> String:
	return ("● %s" if active else "%s") % _display_short_name(definition)


func _on_button_pressed(character: CharacterController) -> void:
	select_character(character)


func select_character(character: CharacterController) -> CharacterCommandResult:
	if _switcher == null:
		return CharacterCommandResult.blocked(&"switcher_missing", "Character selector is not bound to a switcher.")
	if character == null or not _switcher.get_registered_characters().has(character):
		return CharacterCommandResult.blocked(&"character_not_registered", "Character is not available in the selector.")
	if character == _switcher.get_active_character():
		refresh_states()
		return CharacterCommandResult.accepted(&"character_already_active", "Character is already active.", {"character_id": String(character.get_character_definition().character_id)})
	var result := _switcher.activate(character, true)
	refresh_states()
	if result.is_ok():
		character_selected.emit(character)
	return result


func refresh_states() -> void:
	var active := _switcher.get_active_character() if _switcher != null else null
	var characters: Array[CharacterController] = []
	if _switcher != null:
		characters = _switcher.get_registered_characters()
	for character in characters:
		if character == null or not is_instance_valid(character):
			continue
		var definition := character.get_character_definition()
		if definition == null:
			continue
		var button := _buttons.get(String(definition.character_id)) as Button
		if button == null:
			continue
		var is_active := character == active
		button.set_pressed_no_signal(is_active)
		button.text = _button_label(definition, is_active)
		button.add_theme_stylebox_override("normal", _button_style(Color(0.20, 0.22, 0.31, 0.99) if is_active else CONTROL_BG, ACCENT if is_active else CONTROL_BORDER, 2 if is_active else 1))


func set_compact_mode(compact: bool) -> void:
	if _compact == compact:
		return
	_compact = compact
	add_theme_stylebox_override("panel", _make_bar_style(compact))
	_row.add_theme_constant_override("separation", 6 if compact else 8)
	for character_id in _buttons:
		var button := _buttons[character_id] as Button
		button.custom_minimum_size = Vector2(148 if compact else 158, 48 if compact else 56)
		button.add_theme_font_size_override("font_size", 13 if compact else 14)
		button.add_theme_constant_override("icon_max_width", 34 if compact else 40)
	# Text/labels need refresh after state style change.
	refresh_states()


func get_selector_buttons() -> Dictionary:
	return _buttons.duplicate()


func get_character_button(character_id: String) -> Button:
	return _buttons.get(character_id) as Button


func get_active_character_id() -> String:
	if _switcher == null or _switcher.get_active_character() == null:
		return ""
	return String(_switcher.get_active_character().get_character_definition().character_id)


func _get_portrait(character_id: String) -> ImageTexture:
	if _portrait_cache.has(character_id):
		return _portrait_cache[character_id] as ImageTexture
	var palette: Array[Color] = [
		Color(0.94, 0.47, 0.64, 1.0), Color(0.97, 0.70, 0.80, 1.0), Color(0.30, 0.24, 0.34, 1.0)]
	if character_id.contains("scout"):
		palette = [Color(0.28, 0.73, 0.74, 1.0), Color(0.62, 0.92, 0.90, 1.0), Color(0.16, 0.27, 0.34, 1.0)]
	elif not character_id.contains("rosalie"):
		var seed_value: int = absi(character_id.hash())
		palette = [
			Color.from_hsv(float(seed_value % 360) / 360.0, 0.55, 0.88, 1.0),
			Color.from_hsv(float((seed_value / 7) % 360) / 360.0, 0.32, 0.98, 1.0),
			Color.from_hsv(float((seed_value / 13) % 360) / 360.0, 0.45, 0.25, 1.0)]
	var size := 64
	var image := Image.create(size, size, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	var center := Vector2(size * 0.5, size * 0.5)
	var radius := size * 0.48
	for y in size:
		for x in size:
			var p := Vector2(x + 0.5, y + 0.5)
			var d := p.distance_to(center)
			if d > radius:
				continue
			var color := palette[1]
			if d > radius - 2.5:
				color = palette[0].darkened(0.22)
			# Head
			if p.distance_to(Vector2(size * 0.5, size * 0.37)) <= size * 0.16:
				color = palette[1]
			# Shoulders / torso silhouette
			var shoulder_y := (y - float(size) * 0.58) / (float(size) * 0.24)
			var shoulder_x := (x - float(size) * 0.5) / (float(size) * 0.30)
			if y >= int(size * 0.56) and shoulder_x * shoulder_x + shoulder_y * shoulder_y * 1.7 <= 1.0:
				color = palette[2]
			# Small collar highlight for a readable character badge
			if y >= int(size * 0.56) and y <= int(size * 0.61) and absf(float(x) - float(size) * 0.5) <= float(size) * 0.10:
				color = palette[1]
			image.set_pixel(x, y, color)
	var texture := ImageTexture.create_from_image(image)
	_portrait_cache[character_id] = texture
	return texture
