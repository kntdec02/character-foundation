class_name CharacterMaterialManager
extends Node

## Owns the runtime material variants that implement the confirmed Mode 5
## rendering fix without editing authored shaders, materials or geometry.
##
## Opaque body, face, iris, hair, dot and cloth surfaces use derived shaders
## that never write ALPHA, so Godot classifies them as opaque and performs
## normal depth writes/ordering. The original outline next_pass is preserved.
## Only genuinely transparent eye surfaces (Eye_Shadow and the alpha-textured
## Iris_Higlights / Eye_Glare) keep the authored ALPHA-writing shader.
##
## Accessory meshes generated later use an opaque StandardMaterial3D and are
## intentionally not touched. All variant creation/caching lives here; the
## AppearanceManager only supplies colour values and reads override counts.

const OPAQUE_CELL_SHADER_PATH: String = "res://scripts/character/shaders/character_tint_cell.gdshader"
const DOUBLE_SIDED_CLOTH_SHADER_PATH: String = "res://scripts/character/shaders/character_double_sided_cell.gdshader"
const OPAQUE_DOT_SHADER_PATH: String = "res://scripts/character/shaders/character_opaque_dot.gdshader"
const TRANSPARENT_CELL_SHADER_PATH: String = "res://scripts/character/shaders/character_transparent_cell.gdshader"
const DISCARD_SHADER_PATH: String = "res://scripts/character/shaders/character_discard.gdshader"
const AUTHORED_CELL_SHADER_PATH: String = "res://assets/Rosalie_Blackwood/shaders/cell_shader.gdshader"

const CLOTH_MATERIAL_FILES: Array[String] = ["Cloth_Material.tres", "Jacket_Material.tres", "Raincoat_Material.tres"]
const TRANSPARENT_MATERIAL_FILES: Array[String] = ["Eye_Shadow_Material.tres", "Iris_Higlights_Material.tres"]
const TRANSPARENT_TEXTURE_TOKENS: Array[String] = ["Eye_Glare"]
const SKIN_MATERIAL_FILES: Array[String] = ["Body_Skin_Material.tres", "Face_Skin_Material.tres"]
const EYE_MATERIAL_FILES: Array[String] = ["Iris_Color_Material.tres"]
const HAIR_MATERIAL_FILES: Array[String] = ["Hair_Material.tres"]

var _visuals: Node3D
var _shaders: Dictionary = {}
var _entries: Array[Dictionary] = []
var _color_values: Dictionary = {}
var _setup_done: bool = false
var _hidden_material: ShaderMaterial
var _hidden_surface_count: int = 0


func _ready() -> void:
	set_process(false)


func setup(visuals: Node3D) -> void:
	_visuals = visuals
	if _setup_done:
		return
	_setup_done = true
	_shaders = {
		"opaque_cell": load(OPAQUE_CELL_SHADER_PATH) as Shader,
		"cloth": load(DOUBLE_SIDED_CLOTH_SHADER_PATH) as Shader,
		"opaque_dot": load(OPAQUE_DOT_SHADER_PATH) as Shader,
		"transparent_eye": load(TRANSPARENT_CELL_SHADER_PATH) as Shader,
		"discard": load(DISCARD_SHADER_PATH) as Shader,
	}
	_hidden_material = ShaderMaterial.new()
	_hidden_material.resource_name = "CharacterSurfaceDiscard"
	_hidden_material.shader = _shaders.get("discard") as Shader
	_hidden_material.set_meta(&"render_fix", &"surface_discard")
	for key in _shaders:
		if _shaders[key] == null:
			push_warning("CharacterMaterialManager: shader variant '%s' is unavailable." % String(key))
	_collect_and_apply()


func _collect_and_apply() -> void:
	_entries.clear()
	if _visuals == null:
		return
	for node in _visuals.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for surface_index in mi.mesh.get_surface_count():
			var source := mi.mesh.surface_get_material(surface_index) as ShaderMaterial
			if source == null or source.shader == null:
				continue
			var category := _classify_surface(mi, source)
			if category == "":
				continue
			var entry := _build_entry(mi, surface_index, source, category)
			_entries.append(entry)
			mi.set_surface_override_material(surface_index, entry["override"] as ShaderMaterial)
	# Re-apply any colour state requested before collection (defensive for
	# scenes that query colour before the deferred initial apply).
	for channel in _color_values:
		_apply_channel_color(String(channel), _color_values[channel] as Color)


func _classify_surface(mi: MeshInstance3D, source: ShaderMaterial) -> String:
	var file := source.resource_path.get_file()
	if CLOTH_MATERIAL_FILES.has(file):
		return "cloth"
	if _is_transparent_surface(source):
		return "transparent_eye"
	if _is_dot_material(mi, source):
		return "opaque_dot"
	var shader_file := source.shader.resource_path.get_file()
	if shader_file == "cell_shader.gdshader" or source.shader.resource_path == AUTHORED_CELL_SHADER_PATH:
		return "opaque_cell"
	# Only known authored character shader materials are converted. Standard
	# materials and any future unrelated material are left untouched.
	return ""


func _is_dot_material(mi: MeshInstance3D, source: ShaderMaterial) -> bool:
	var file := source.resource_path.get_file()
	if file == "Dot_Material.tres":
		return true
	if source.shader.resource_path.is_empty() and mi.name.begins_with("Body"):
		return source.get_shader_parameter("sss_strength") != null and source.get_shader_parameter("shadow_color") != null
	return false


func _is_transparent_surface(source: ShaderMaterial) -> bool:
	var file := source.resource_path.get_file()
	if TRANSPARENT_MATERIAL_FILES.has(file):
		return true
	var alpha_value: Variant = source.get_shader_parameter("alpha")
	if alpha_value is float or alpha_value is int:
		if float(alpha_value) < 0.999:
			return true
	var texture: Variant = source.get_shader_parameter("albedo_texture")
	if texture is Texture2D:
		var texture_path := (texture as Texture2D).resource_path
		for token in TRANSPARENT_TEXTURE_TOKENS:
			if texture_path.contains(token):
				return true
	return false


func _build_entry(mi: MeshInstance3D, surface_index: int, source: ShaderMaterial, category: String) -> Dictionary:
	var shader: Shader = _shaders.get(category) as Shader
	var override := ShaderMaterial.new()
	override.resource_name = "%s_%s_%d" % [String(mi.name), category, surface_index]
	override.shader = shader
	override.render_priority = source.render_priority
	# Keep the authored outline pass (or any other next_pass) by reference: no
	# duplicated materials and no change to the authored resource.
	override.next_pass = source.next_pass
	for prop in source.get_property_list():
		var prop_name := String(prop.get("name", ""))
		if not prop_name.begins_with("shader_parameter/"):
			continue
		var param_name := prop_name.trim_prefix("shader_parameter/")
		var value: Variant = source.get_shader_parameter(param_name)
		if value != null:
			override.set_shader_parameter(param_name, value)
	var meta_value: StringName = &"opaque_cell"
	match category:
		"cloth":
			meta_value = &"double_sided_cloth"
		"opaque_dot":
			meta_value = &"opaque_dot"
		"transparent_eye":
			meta_value = &"transparent_eye"
	override.set_meta(&"render_fix", meta_value)
	override.set_meta(&"authored_material", source.resource_path)
	override.set_meta(&"render_category", category)
	var channel := _channel_for(mi, source)
	if category != "transparent_eye" and category != "opaque_dot" and channel != "":
		override.set_shader_parameter("albedo_color", Color.WHITE)
	return {
		"mesh": mi,
		"surface": surface_index,
		"source": source,
		"override": override,
		"category": category,
		"channel": channel,
		"material_file": source.resource_path.get_file(),
		"has_outline": override.next_pass != null,
		"writes_alpha": _shader_writes_alpha(shader),
		"hidden": false,
	}


func _channel_for(mi: MeshInstance3D, source: ShaderMaterial) -> String:
	var file := source.resource_path.get_file()
	if SKIN_MATERIAL_FILES.has(file):
		return "skin"
	if EYE_MATERIAL_FILES.has(file):
		return "eyes"
	if HAIR_MATERIAL_FILES.has(file) and String(mi.name).begins_with("Hair_"):
		return "hair"
	return ""


func _shader_writes_alpha(shader: Shader) -> bool:
	if shader == null:
		return false
	for raw_line in shader.code.split("\n"):
		var line := raw_line
		var comment_index := line.find("//")
		if comment_index >= 0:
			line = line.substr(0, comment_index)
		var compact := line.replace(" ", "").replace("\t", "")
		if compact.contains("ALPHA=") or compact.contains(".ALPHA="):
			return true
	return false



# ---------------------------------------------------------------------------
# Safe per-surface concealment (shared-mesh components)
# ---------------------------------------------------------------------------

func set_surface_hidden(mi: MeshInstance3D, surface_index: int, hidden: bool) -> bool:
	for entry in _entries:
		if entry.get("mesh") != mi or int(entry.get("surface", -1)) != surface_index:
			continue
		var was_hidden := bool(entry.get("hidden", false))
		entry["hidden"] = hidden
		if _hidden_material == null or _hidden_material.shader == null:
			return false
		if hidden:
			mi.set_surface_override_material(surface_index, _hidden_material)
		else:
			mi.set_surface_override_material(surface_index, entry["override"] as ShaderMaterial)
		if was_hidden != hidden:
			_hidden_surface_count += 1 if hidden else -1
		return true
	return false


func is_surface_hidden(mi: MeshInstance3D, surface_index: int) -> bool:
	for entry in _entries:
		if entry.get("mesh") == mi and int(entry.get("surface", -1)) == surface_index:
			return bool(entry.get("hidden", false))
	return false


func get_hidden_surface_count() -> int:
	return _hidden_surface_count


# ---------------------------------------------------------------------------
# Appearance colour API (called by AppearanceManager)
# ---------------------------------------------------------------------------

func apply_color(channel: StringName, color: Color) -> int:
	var channel_name := String(channel)
	_color_values[channel_name] = color
	if _entries.is_empty():
		return 0
	var is_neutral := color.r >= 0.999 and color.g >= 0.999 and color.b >= 0.999
	var matched := _apply_channel_color(channel_name, color)
	return 0 if is_neutral else matched


func _apply_channel_color(channel_name: String, color: Color) -> int:
	var count := 0
	for entry in _entries:
		if String(entry.get("channel", "")) != channel_name:
			continue
		var override := entry.get("override") as ShaderMaterial
		if override == null:
			continue
		override.set_shader_parameter("albedo_color", Color(color.r, color.g, color.b, 1.0))
		count += 1
	return count


func get_override_count(channel: StringName) -> int:
	var channel_name := String(channel)
	var color: Color = _color_values.get(channel_name, Color.WHITE) as Color
	if color.r >= 0.999 and color.g >= 0.999 and color.b >= 0.999:
		return 0
	var count := 0
	for entry in _entries:
		if String(entry.get("channel", "")) == channel_name:
			count += 1
	return count


# ---------------------------------------------------------------------------
# Audit / diagnostics
# ---------------------------------------------------------------------------

func get_surface_audit() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for entry in _entries:
		result.append({
			"mesh": String((entry["mesh"] as Node).name),
			"surface": int(entry["surface"]),
			"category": String(entry["category"]),
			"material_file": String(entry["material_file"]),
			"shader_path": _shader_path(entry["override"] as ShaderMaterial),
			"has_outline": bool(entry["has_outline"]),
			"writes_alpha": bool(entry["writes_alpha"]),
			"authored_material": String((entry["override"] as ShaderMaterial).get_meta(&"authored_material", "")),
		})
	return result


func get_render_audit() -> Dictionary:
	var opaque := 0
	var transparent := 0
	var cloth := 0
	var dot := 0
	var outlines := 0
	var opaque_alpha_writers := 0
	var transparent_alpha_writers := 0
	var transparent_materials: Array[String] = []
	for entry in _entries:
		var category := String(entry["category"])
		var writes_alpha := bool(entry["writes_alpha"])
		if bool(entry["has_outline"]):
			outlines += 1
		if category == "transparent_eye":
			transparent += 1
			if writes_alpha:
				transparent_alpha_writers += 1
			var file_name := String(entry["material_file"])
			if not transparent_materials.has(file_name):
				transparent_materials.append(file_name)
		else:
			opaque += 1
			if writes_alpha:
				opaque_alpha_writers += 1
		if category == "cloth":
			cloth += 1
		elif category == "opaque_dot":
			dot += 1
	return {
		"surfaces": _entries.size(),
		"opaque_surfaces": opaque,
		"transparent_surfaces": transparent,
		"cloth_surfaces": cloth,
		"dot_surfaces": dot,
		"outline_next_passes": outlines,
		"concealed_surfaces": _hidden_surface_count,
		"opaque_alpha_writers": opaque_alpha_writers,
		"transparent_alpha_writers": transparent_alpha_writers,
		"transparent_materials": transparent_materials,
		"double_sided": cloth > 0,
		"shader_paths": {
			"opaque_cell": OPAQUE_CELL_SHADER_PATH,
			"double_sided_cloth": DOUBLE_SIDED_CLOTH_SHADER_PATH,
			"opaque_dot": OPAQUE_DOT_SHADER_PATH,
			"transparent_eye": TRANSPARENT_CELL_SHADER_PATH,
		},
		"authored_materials_untouched": true,
	}


func _shader_path(material: ShaderMaterial) -> String:
	if material == null or material.shader == null:
		return "<none>"
	return material.shader.resource_path


func get_surface_override(mi: MeshInstance3D, surface_index: int) -> ShaderMaterial:
	for entry in _entries:
		if entry.get("mesh") == mi and int(entry.get("surface", -1)) == surface_index:
			return entry.get("override") as ShaderMaterial
	return null
