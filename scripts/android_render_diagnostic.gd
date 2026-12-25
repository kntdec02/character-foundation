extends Control

## Runtime-only material diagnosis overlay for the untouched original v1.0.1
## character. It never edits authored files, meshes, transforms, visibility
## ranges or LODs. Every mode only assigns temporary per-surface overrides on
## the existing MeshInstance3D nodes; mode 6 clears them again.
##
## Test order:
##   0 STD OPAQUE            - fully opaque StandardMaterial3D, all custom shaders
##                             and outline next_pass disabled (double-sided)
##   1 STD + OUTLINE         - restore original outline next_pass only
##   2 CELL NO OUTLINE       - restore original cell_shader base only (writes ALPHA)
##   3 CELL DEPTH_ALWAYS     - original base + depth_draw_always, no outline
##   4 CELL NO ALPHA WRITE   - derived base without ALPHA output, no outline
##   5 CELL NO ALPHA+OUTLINE - derived opaque base + original outline next_pass
##   6 ORIGINAL FULL         - untouched authored materials (control)

const MODE_IDS: Array[StringName] = [
	&"standard_opaque",
	&"standard_outline",
	&"cell_no_outline",
	&"cell_depth_always",
	&"cell_alpha_removed",
	&"cell_alpha_removed_outline",
	&"original_full",
]

const MODE_TITLES: PackedStringArray = [
	"STD OPAQUE",
	"STD + OUTLINE",
	"CELL NO OUTLINE",
	"CELL DEPTH_ALWAYS",
	"CELL NO ALPHA WRITE",
	"CELL NO ALPHA + OUTLINE",
	"ORIGINAL FULL",
]

const MODE_CHIP_LABELS: PackedStringArray = [
	"0 STD",
	"1 OUT",
	"2 CELL",
	"3 D.AW",
	"4 NOA",
	"5 NOA+O",
	"6 ORIG",
]

const MODE_DESCRIPTIONS: PackedStringArray = [
	"Fully opaque StandardMaterial3D, double-sided, no custom shaders, no outline next_pass.",
	"Fully opaque StandardMaterial3D base + original outline next_pass only.",
	"Original cell_shader (unconditionally writes ALPHA), outline next_pass disabled.",
	"Original cell_shader (writes ALPHA) + depth_draw_always, outline next_pass disabled.",
	"Derived cell_shader with ALPHA output removed, outline next_pass disabled.",
	"Derived cell_shader with ALPHA output removed + original outline next_pass.",
	"Untouched original materials, cell_shader and outline next_pass (control).",
]

var _mode_index: int = 0
var _demo: Node = null
var _touch_overlay: Control = null
var _mesh_instances: Array[MeshInstance3D] = []
var _derived_shader_cache: Dictionary = {}
var _last_stats: Dictionary = {}


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	process_mode = Node.PROCESS_MODE_ALWAYS
	_demo = _find_demo()
	_touch_overlay = get_node_or_null("../../TouchLayer/TouchOverlay") as Control
	_collect_mesh_instances()
	if not resized.is_connected(_on_layout_changed):
		resized.connect(_on_layout_changed)
	if not get_viewport().size_changed.is_connected(_on_layout_changed):
		get_viewport().size_changed.connect(_on_layout_changed)
	set_mode(0)


func _exit_tree() -> void:
	if _touch_overlay != null and is_instance_valid(_touch_overlay) and "blocked_touch_rects" in _touch_overlay:
		_touch_overlay.set("blocked_touch_rects", [] as Array[Rect2])


func _find_demo() -> Node:
	var parent := get_parent()
	if parent == null:
		return null
	var root := parent.get_parent()
	if root == null:
		return null
	return root.get_node_or_null("Demo")


func _collect_mesh_instances() -> void:
	_mesh_instances.clear()
	if _demo == null:
		return
	var stack: Array[Node] = [_demo]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		for child in node.get_children():
			stack.append(child)
		if node is MeshInstance3D:
			_mesh_instances.append(node as MeshInstance3D)


func _screen_size() -> Vector2:
	if size.x >= 2.0 and size.y >= 2.0:
		return size
	var viewport_size := get_viewport_rect().size
	if viewport_size.x >= 2.0 and viewport_size.y >= 2.0:
		return viewport_size
	return Vector2(1280.0, 720.0)


func get_panel_rect() -> Rect2:
	var screen := _screen_size()
	var width := clampf(screen.x - 220.0, 300.0, 820.0)
	if screen.x < 540.0:
		width = maxf(260.0, screen.x - 32.0)
	return Rect2(16.0, 16.0, width, 168.0)


func get_chip_rects() -> Array[Rect2]:
	var panel := get_panel_rect()
	var padding := 12.0
	var gap := 6.0
	var count := MODE_IDS.size()
	var width := (panel.size.x - padding * 2.0 - gap * float(count - 1)) / float(count)
	var top := panel.position.y + 108.0
	var height := 40.0
	var rects: Array[Rect2] = []
	for index in count:
		rects.append(Rect2(panel.position.x + padding + float(index) * (width + gap), top, width, height))
	return rects


func get_mode_index() -> int:
	return _mode_index


func get_mode_id() -> StringName:
	return MODE_IDS[_mode_index]


func get_mode_count() -> int:
	return MODE_IDS.size()


func get_mode_stats() -> Dictionary:
	return _last_stats.duplicate(true)


func _refresh_blocked_regions() -> void:
	if _touch_overlay != null and is_instance_valid(_touch_overlay) and "blocked_touch_rects" in _touch_overlay:
		var regions: Array[Rect2] = [get_panel_rect()]
		_touch_overlay.set("blocked_touch_rects", regions)


func _on_layout_changed() -> void:
	_refresh_blocked_regions()
	queue_redraw()


func _chip_index_at(position: Vector2) -> int:
	var rects := get_chip_rects()
	for index in rects.size():
		if rects[index].has_point(position):
			return index
	return -1


func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed and get_panel_rect().has_point(touch.position):
			var index := _chip_index_at(touch.position)
			if index >= 0:
				set_mode(index)
			get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if mouse.pressed and mouse.button_index == MOUSE_BUTTON_LEFT and get_panel_rect().has_point(mouse.position):
			var index := _chip_index_at(mouse.position)
			if index >= 0:
				set_mode(index)
			get_viewport().set_input_as_handled()


func set_mode(index: int) -> void:
	if index < 0 or index >= MODE_IDS.size():
		return
	_mode_index = index
	_apply_mode()
	_refresh_blocked_regions()
	queue_redraw()
	print("DIAG: mode=%d id=%s meshes=%d surfaces=%d overrides=%d standard=%d shader=%d outline=%d" % [
		_mode_index,
		str(MODE_IDS[_mode_index]),
		int(_last_stats.get("meshes", 0)),
		int(_last_stats.get("surfaces", 0)),
		int(_last_stats.get("overrides", 0)),
		int(_last_stats.get("standard_bases", 0)),
		int(_last_stats.get("shader_bases", 0)),
		int(_last_stats.get("outline_next_passes", 0)),
	])


func _clear_overrides() -> void:
	for mesh_instance in _mesh_instances:
		if mesh_instance == null or not is_instance_valid(mesh_instance):
			continue
		mesh_instance.material_override = null
		if mesh_instance.mesh == null:
			continue
		for surface_index in mesh_instance.mesh.get_surface_count():
			mesh_instance.set_surface_override_material(surface_index, null)


func _apply_mode() -> void:
	_clear_overrides()
	if _mesh_instances.is_empty():
		_collect_mesh_instances()
	var total_meshes := 0
	var total_surfaces := 0
	var overrides := 0
	var standard_bases := 0
	var shader_bases := 0
	var outline_next_passes := 0
	for mesh_instance in _mesh_instances:
		if mesh_instance == null or not is_instance_valid(mesh_instance):
			continue
		total_meshes += 1
		if mesh_instance.mesh == null:
			continue
		for surface_index in mesh_instance.mesh.get_surface_count():
			total_surfaces += 1
			var source := mesh_instance.get_active_material(surface_index)
			if source == null:
				continue
			var override: Material = null
			match _mode_index:
				0:
					override = _make_standard(source, false)
				1:
					override = _make_standard(source, true)
				2:
					override = _make_cell_material(source, false, "")
				3:
					override = _make_cell_material(source, false, "depth")
				4:
					override = _make_cell_material(source, false, "opaque")
				5:
					override = _make_cell_material(source, true, "opaque")
				6:
					continue
			if override == null:
				continue
			mesh_instance.set_surface_override_material(surface_index, override)
			overrides += 1
			if override is StandardMaterial3D:
				standard_bases += 1
			elif override is ShaderMaterial:
				shader_bases += 1
			if override.next_pass != null:
				outline_next_passes += 1
	_last_stats = {
		"mode": _mode_index,
		"id": String(MODE_IDS[_mode_index]),
		"meshes": total_meshes,
		"surfaces": total_surfaces,
		"overrides": overrides,
		"standard_bases": standard_bases,
		"shader_bases": shader_bases,
		"outline_next_passes": outline_next_passes,
	}


func _make_standard(source: Material, keep_outline: bool) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.resource_name = "DIAG_StandardOpaque"
	# Fully opaque, double-sided, depth testing/writing enabled.
	material.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	material.no_depth_test = false
	material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY
	material.roughness = 1.0
	material.metallic = 0.0
	if source is ShaderMaterial:
		var shader_material := source as ShaderMaterial
		var use_texture_value = shader_material.get_shader_parameter("use_texture")
		var use_texture := bool(use_texture_value) if use_texture_value != null else true
		var albedo_texture := shader_material.get_shader_parameter("albedo_texture") as Texture2D
		if use_texture and albedo_texture != null:
			material.albedo_texture = albedo_texture
			material.albedo_color = Color(1.0, 1.0, 1.0, 1.0)
		else:
			var albedo_value = shader_material.get_shader_parameter("albedo_color")
			var albedo_color: Color = albedo_value if albedo_value is Color else Color(1.0, 1.0, 1.0, 1.0)
			material.albedo_color = Color(albedo_color.r, albedo_color.g, albedo_color.b, 1.0)
		if keep_outline and shader_material.next_pass != null:
			material.next_pass = shader_material.next_pass.duplicate(true) as Material
	elif source is BaseMaterial3D:
		var base_material := source as BaseMaterial3D
		if base_material.albedo_texture != null:
			material.albedo_texture = base_material.albedo_texture
		material.albedo_color = Color(
			base_material.albedo_color.r,
			base_material.albedo_color.g,
			base_material.albedo_color.b,
			1.0
		)
		if keep_outline and base_material.next_pass != null:
			material.next_pass = base_material.next_pass.duplicate(true) as Material
	return material


func _make_cell_material(source: Material, keep_outline: bool, variant: String) -> ShaderMaterial:
	if not (source is ShaderMaterial):
		return null
	var original := source as ShaderMaterial
	var material := original.duplicate(true) as ShaderMaterial
	if not keep_outline:
		material.next_pass = null
	if variant != "" and original.shader != null:
		var derived := _derive_shader(original.shader, variant)
		if derived != null:
			material.shader = derived
	if keep_outline and original.next_pass != null:
		material.next_pass = original.next_pass.duplicate(true) as Material
	return material


func _derive_shader(source_shader: Shader, variant: String) -> Shader:
	var source_code := source_shader.code
	var cache_key := variant + "|" + source_code
	if _derived_shader_cache.has(cache_key):
		return _derived_shader_cache[cache_key] as Shader
	var code := source_code
	if variant == "depth":
		if code.contains("depth_draw_opaque"):
			code = code.replace("depth_draw_opaque", "depth_draw_always")
		else:
			code = code.replace("render_mode ", "render_mode depth_draw_always, ")
	elif variant == "opaque":
		var lines := code.split("\n")
		for index in lines.size():
			var stripped := lines[index].strip_edges()
			if stripped.begins_with("ALPHA =") or stripped.begins_with("ALPHA=") or stripped.contains("final_alpha"):
				lines[index] = "\t// diagnostic opaque mode: alpha output removed"
		code = "\n".join(lines)
	else:
		return null
	var derived := Shader.new()
	derived.code = code
	_derived_shader_cache[cache_key] = derived
	return derived


func _draw() -> void:
	var font: Font = ThemeDB.fallback_font
	var panel := get_panel_rect()
	draw_rect(panel, Color(0.03, 0.04, 0.07, 0.88), true)
	draw_rect(panel, Color(1.0, 1.0, 1.0, 0.58), false, 2.0)
	draw_string(
		font,
		Vector2(panel.position.x + 12.0, panel.position.y + 28.0),
		"DEPTH DIAG %d/%d: %s" % [_mode_index, MODE_IDS.size() - 1, MODE_TITLES[_mode_index]],
		HORIZONTAL_ALIGNMENT_LEFT,
		panel.size.x - 24.0,
		21,
		Color(1.0, 0.93, 0.6, 1.0)
	)
	draw_multiline_string(
		font,
		Vector2(panel.position.x + 12.0, panel.position.y + 52.0),
		MODE_DESCRIPTIONS[_mode_index],
		HORIZONTAL_ALIGNMENT_LEFT,
		panel.size.x - 24.0,
		14,
		2,
		Color(0.9, 0.92, 0.96, 0.95)
	)
	var rects := get_chip_rects()
	for index in rects.size():
		var rect := rects[index]
		var selected := index == _mode_index
		draw_rect(
			rect,
			Color(0.9, 0.55, 0.15, 0.94) if selected else Color(0.13, 0.16, 0.22, 0.92),
			true
		)
		draw_rect(rect, Color(1.0, 1.0, 1.0, 0.72), false, 1.5)
		draw_string(
			font,
			Vector2(rect.position.x, rect.position.y + rect.size.y * 0.68),
			MODE_CHIP_LABELS[index],
			HORIZONTAL_ALIGNMENT_CENTER,
			rect.size.x,
			13,
			Color(1.0, 1.0, 1.0, 1.0)
		)
