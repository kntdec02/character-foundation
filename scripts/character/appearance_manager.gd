class_name AppearanceManager
extends Node

## Modular appearance layer for Rosalie. Owns stable slots/assets, colours,
## bounded body parameters, facial morph overlays, accessories and JSON
## presets/saves. State is data only (no scripts or object serialization).
##
## Authored asset reality (see docs/character-audit.md): body, face, hair and
## the fused outfit are monolithic with no alternatives. Those slots exist and
## are validated, but replacement/removal is rejected instead of hiding pieces.
## Accessories are genuinely swappable, with two original test ribbons.

signal appearance_changed(state: Dictionary)
signal body_parameters_changed(parameters: Dictionary, height_scale: float, width_scale: float, leg_extension: float)
signal slot_changed(slot: StringName, asset_id: StringName)

const SCHEMA_VERSION: int = 1
const TINT_SHADER_PATH: String = "res://scripts/character/shaders/character_tint_cell.gdshader"
const PRESET_DIR: String = "res://data/appearance/"
const DEFAULT_SAVE_PATH: String = "user://rosalie_appearance.json"

const SLOTS = [
	"body", "face", "hair", "upper_clothing", "lower_clothing", "footwear", "accessory",
]
const COLOR_CHANNELS = ["hair", "eyes", "skin"]

const BODY_PARAMETER_LIMITS := {
	"height": Vector2(0.85, 1.15),
	"limb_length": Vector2(0.85, 1.15),
	"body_width": Vector2(0.85, 1.15),
	"head_size": Vector2(0.80, 1.25),
}
const BODY_PARAMETER_DEFAULTS := {
	"height": 1.0,
	"limb_length": 1.0,
	"body_width": 1.0,
	"head_size": 1.0,
}

const SKIN_MATERIAL_FILES = ["Body_Skin_Material.tres", "Face_Skin_Material.tres"]
const EYE_MATERIAL_FILES = ["Iris_Color_Material.tres"]
const HAIR_MATERIAL_FILES = ["Hair_Material.tres"]

const HIGH_LOD_END: float = 5.0
const LOW_LOD_BEGIN: float = 4.5

@export var rig_path: NodePath = ^"../ModelPivot"
@export var controller_path: NodePath = ^".."

var _rig: CharacterRig
var _controller: CharacterController
var _face_animator: FaceAnimator
var _primary_skeleton: Skeleton3D
var _contract: SkeletonContract
var _tint_shader: Shader
var _assets: Dictionary = {}  # StringName slot -> {StringName id -> AppearanceAsset}
var _defaults: Dictionary = {}  # StringName slot -> StringName id
var _equipped: Dictionary = {}  # StringName slot -> StringName id
var _body_parameters: Dictionary = BODY_PARAMETER_DEFAULTS.duplicate()
var _morphs: Dictionary = {}  # String shape name -> float
var _colors: Dictionary = {}  # String channel -> Color
var _material_override_counts: Dictionary = {}
var _accessory_attachments: Array[Node] = []
var _accessory_meshes: Array[MeshInstance3D] = []
var _active_preset: StringName = &""
var _last_leg_extension: float = 0.0
var _setup_done: bool = false
var _state_applied: bool = false


func _ready() -> void:
	_ensure_setup()
	call_deferred("_deferred_initial_apply")


func _deferred_initial_apply() -> void:
	if not _state_applied:
		_apply_all_state()


func _ensure_setup() -> bool:
	if _setup_done:
		return true
	_setup_done = true
	_tint_shader = load(TINT_SHADER_PATH) as Shader
	_rig = get_node_or_null(rig_path) as CharacterRig
	_controller = get_node_or_null(controller_path) as CharacterController
	if _rig == null and get_parent() != null:
		_rig = get_parent().get_node_or_null("ModelPivot") as CharacterRig
	if _controller == null and get_parent() is CharacterController:
		_controller = get_parent() as CharacterController
	if _rig == null:
		push_error("AppearanceManager: CharacterRig (ModelPivot) not found.")
		return false
	_rig._ensure_setup()
	_face_animator = _rig.get_face_animator()
	_primary_skeleton = _rig.get_primary_skeleton()
	if _primary_skeleton == null:
		push_error("AppearanceManager: primary Skeleton3D not found.")
		return false
	_contract = SkeletonContract.new()
	_contract.compute_from_skeleton(_primary_skeleton)
	_build_registry()
	_reset_state_to_defaults_in_memory()
	return true


func _reset_state_to_defaults_in_memory() -> void:
	_equipped.clear()
	for slot in SLOTS:
		_equipped[StringName(slot)] = _defaults[StringName(slot)]
	_body_parameters = BODY_PARAMETER_DEFAULTS.duplicate()
	_morphs.clear()
	_colors.clear()
	for channel in COLOR_CHANNELS:
		_colors[channel] = Color.WHITE
	_active_preset = &"default"
	_material_override_counts.clear()


# ---------------------------------------------------------------------------
# Registry (stable IDs)
# ---------------------------------------------------------------------------

func _build_registry() -> void:
	_assets.clear()
	_defaults.clear()
	for slot in SLOTS:
		_assets[StringName(slot)] = {}
	# Body / face / hair / fused outfit slots: authored, validated, not replaceable.
	_register_authored(&"body", &"rosalie_body", "Rosalie body (authored, fused)",
		PackedStringArray(["Root", "Torso", "Pelvis", "Ribcage", "Neck", "Head", "Tigh.L", "Tigh.R"]),
		PackedStringArray(["Body_Highpoly", "Body_Lowpoly"]))
	_register_authored(&"face", &"rosalie_face", "Rosalie face, eyes and 34 high-poly morphs (authored, fused)",
		PackedStringArray(["Head", "Neck", "Mch_Eye.L", "Mch_Eye.R"]),
		PackedStringArray(["Body_Highpoly", "Body_Lowpoly"]))
	_register_authored(&"hair", &"rosalie_hair", "Rosalie hair (authored)",
		PackedStringArray(["Head"]),
		PackedStringArray(["Hair_Highpoly", "Hair_Lowpoly"]))
	_register_authored(&"upper_clothing", &"rosalie_upper_outfit", "Rosalie upper outfit (authored fused set)",
		PackedStringArray(["Root", "Pelvis", "Ribcage", "Upper_Arm.L", "Upper_Arm.R"]),
		PackedStringArray([
			"Cloth_Highpoly_001", "Cloth_Highpoly_002", "Cloth_Highpoly_003", "Cloth_Highpoly_005",
			"Cloth_Highpoly_010", "Cloth_Highpoly_012",
			"Cloth_Lowpoly_001", "Cloth_Lowpoly_002", "Cloth_Lowpoly_003", "Cloth_Lowpoly_009",
			"Cloth_Lowpoly_011", "Cloth_Lowpoly_012",
		]))
	_register_authored(&"lower_clothing", &"rosalie_lower_outfit", "Rosalie lower outfit (authored fused set)",
		PackedStringArray(["Root", "Pelvis", "Waist", "Tigh.L", "Tigh.R"]),
		PackedStringArray([
			"Cloth_Highpoly", "Cloth_Highpoly_004", "Cloth_Highpoly_007", "Cloth_Highpoly_008",
			"Cloth_Highpoly_009", "Cloth_Highpoly_011",
			"Cloth_Lowpoly", "Cloth_Lowpoly_004", "Cloth_Lowpoly_006", "Cloth_Lowpoly_007",
			"Cloth_Lowpoly_008", "Cloth_Lowpoly_010",
		]))
	_register_authored(&"footwear", &"rosalie_boots", "Rosalie thigh-high boots (authored)",
		PackedStringArray(["Tigh.L", "Shin.L", "Foot.L", "Tigh.R", "Shin.R", "Foot.R"]),
		PackedStringArray(["Cloth_Highpoly_006", "Cloth_Lowpoly_005"]))
	# Accessory slot: none + two original test ribbons.
	var none_asset := AppearanceAsset.new()
	none_asset.id = &"none"
	none_asset.slot = &"accessory"
	none_asset.display_name = "No accessory"
	none_asset.kind = &"none"
	none_asset.license = "Project original"
	none_asset.provenance = "Built-in empty slot."
	none_asset.replaceable = true
	none_asset.required_slot = true
	_register_asset(none_asset)
	_defaults[&"accessory"] = &"none"
	_register_test_ribbon(&"test_ribbon_crimson", "Test Ribbon - Crimson", Color(0.78, 0.12, 0.16, 1.0))
	_register_test_ribbon(&"test_ribbon_azure", "Test Ribbon - Azure", Color(0.12, 0.40, 0.82, 1.0))
	# Defaults for authored slots are their single registered asset.
	for slot in SLOTS:
		var s := StringName(slot)
		if not _defaults.has(s):
			var ids: Array = (_assets[s] as Dictionary).keys()
			if not ids.is_empty():
				_defaults[s] = ids[0]


func _register_authored(slot: StringName, id: StringName, display_name: String,
		required_bones: PackedStringArray, mesh_nodes: PackedStringArray) -> void:
	var asset := AppearanceAsset.new()
	asset.id = id
	asset.slot = slot
	asset.display_name = display_name
	asset.kind = &"authored"
	asset.license = "MIT (Rosalie Blackwood project, Copyright (c) 2026 BonBon)"
	asset.provenance = "Original repository asset: assets/Rosalie_Blackwood/Rosalie Blackwood.glb and scenes/rosalie_blackwood.tscn."
	asset.replaceable = false
	asset.required_slot = true
	asset.required_bones = required_bones
	asset.mesh_nodes = mesh_nodes
	_register_asset(asset)
	_defaults[slot] = id


func _register_test_ribbon(id: StringName, display_name: String, color: Color) -> void:
	var asset := AppearanceAsset.new()
	asset.id = id
	asset.slot = &"accessory"
	asset.display_name = display_name
	asset.kind = &"test_original"
	asset.license = "MIT (original project test asset generated by this repository)"
	asset.provenance = "Runtime primitive ribbon generated by scripts/character/appearance_manager.gd. Not external/third-party art."
	asset.replaceable = true
	asset.required_slot = false
	asset.required_bones = PackedStringArray(["Head"])
	asset.generator = &"ribbon"
	asset.color = color
	_register_asset(asset)


func _register_asset(asset: AppearanceAsset) -> void:
	if asset == null or asset.id == &"" or not _assets.has(asset.slot):
		return
	(_assets[asset.slot] as Dictionary)[asset.id] = asset


func get_slots() -> PackedStringArray:
	return PackedStringArray(SLOTS)


func get_asset_ids(slot: StringName) -> Array[StringName]:
	var ids: Array[StringName] = []
	if _assets.has(slot):
		for id in (_assets[slot] as Dictionary).keys():
			ids.append(StringName(String(id)))
	return ids


func get_asset(slot: StringName, asset_id: StringName) -> AppearanceAsset:
	if not _assets.has(slot):
		return null
	return (_assets[slot] as Dictionary).get(asset_id) as AppearanceAsset


func get_equipped(slot: StringName) -> StringName:
	return _equipped.get(slot, &"") as StringName


func get_contract() -> SkeletonContract:
	return _contract


func get_primary_skeleton() -> Skeleton3D:
	return _primary_skeleton


func get_body_parameters() -> Dictionary:
	return _body_parameters.duplicate()


func get_morphs() -> Dictionary:
	return _morphs.duplicate()


func get_color(channel: StringName) -> Color:
	return _colors.get(String(channel), Color.WHITE) as Color


func get_active_preset_id() -> StringName:
	return _active_preset


func get_last_leg_extension() -> float:
	return _last_leg_extension


func get_accessory_meshes() -> Array[MeshInstance3D]:
	return _accessory_meshes


func get_material_override_count(channel: StringName) -> int:
	return int(_material_override_counts.get(String(channel), 0))


# ---------------------------------------------------------------------------
# Validation / compatibility
# ---------------------------------------------------------------------------

func ValidateAsset(asset_id: StringName, slot_hint: StringName = &"") -> CharacterCommandResult:
	_ensure_setup()
	if _rig == null or _primary_skeleton == null:
		return CharacterCommandResult.blocked(&"rig_not_ready", "Character rig is not ready.")
	var slot := slot_hint
	var asset: AppearanceAsset = null
	if slot != &"":
		asset = get_asset(slot, asset_id)
		if asset == null:
			return CharacterCommandResult.blocked(&"asset_not_found", "Asset '%s' is not registered in slot '%s'." % [String(asset_id), String(slot)], {"slot": String(slot), "asset": String(asset_id)})
	else:
		for s in _assets:
			if (_assets[s] as Dictionary).has(asset_id):
				slot = s
				asset = (_assets[s] as Dictionary)[asset_id]
				break
		if asset == null:
			return CharacterCommandResult.blocked(&"asset_not_found", "Asset '%s' is not registered." % String(asset_id), {"asset": String(asset_id)})
	return _validate_asset(slot, asset)


func _validate_asset(slot: StringName, asset: AppearanceAsset) -> CharacterCommandResult:
	if asset == null:
		return CharacterCommandResult.blocked(&"asset_not_found", "Appearance asset is missing.")
	if asset.slot != slot:
		return CharacterCommandResult.blocked(&"incompatible_slot", "Asset '%s' belongs to slot '%s', not '%s'." % [String(asset.id), String(asset.slot), String(slot)], {"expected_slot": String(asset.slot), "slot": String(slot)})
	if asset.kind == &"none":
		return CharacterCommandResult.accepted(&"asset_valid", "Empty accessory slot.")
	if _primary_skeleton.find_bone("Root") < 0:
		return CharacterCommandResult.blocked(&"incompatible_rig", "Primary skeleton is missing its Root bone.")
	var contract_result := _contract.validate_skeleton(_primary_skeleton, asset.required_bones)
	if not contract_result.is_ok():
		return contract_result
	var secondary := _rig.get_secondary_skeleton()
	if secondary != null:
		for bone_name in asset.required_bones:
			if secondary.find_bone(bone_name) < 0:
				return CharacterCommandResult.blocked(&"missing_required_bone", "Secondary LOD skeleton is missing required bone '%s'." % bone_name, {"bone": bone_name, "lod": "low"})
		if secondary.get_bone_count() != _contract.bone_count:
			return CharacterCommandResult.blocked(&"bone_count_mismatch", "Secondary LOD skeleton bone count does not match the contract.")
	if asset.kind == &"authored":
		for mesh_name in asset.mesh_nodes:
			if _rig.get_visuals().find_child(mesh_name, true, false) == null:
				return CharacterCommandResult.blocked(&"asset_node_missing", "Required mesh node '%s' is missing for asset '%s'." % [mesh_name, String(asset.id)], {"node": mesh_name, "asset": String(asset.id)})
	elif asset.kind == &"test_original":
		if asset.generator != &"ribbon":
			return CharacterCommandResult.unsupported(&"generator_unsupported", "Unknown procedural asset generator '%s'." % String(asset.generator))
		if asset.slot != &"accessory":
			return CharacterCommandResult.blocked(&"incompatible_slot", "Generated test ribbons are only valid in the accessory slot.")
	else:
		return CharacterCommandResult.blocked(&"asset_kind_invalid", "Unknown appearance asset kind.")
	return CharacterCommandResult.accepted(&"asset_valid", "Asset '%s' is compatible with slot '%s'." % [String(asset.id), String(slot)], {"slot": String(slot), "asset": String(asset.id)})


# ---------------------------------------------------------------------------
# Equipment API
# ---------------------------------------------------------------------------

func Equip(slot: StringName, asset_id: StringName) -> CharacterCommandResult:
	## Validates first; on any failure the previous valid appearance is untouched.
	if not _ensure_setup():
		return CharacterCommandResult.blocked(&"rig_not_ready", "Appearance rig is not ready.")
	if not _assets.has(slot):
		return CharacterCommandResult.unsupported(&"unknown_slot", "Unknown appearance slot '%s'." % String(slot), {"slot": String(slot)})
	var asset := get_asset(slot, asset_id)
	if asset == null:
		return CharacterCommandResult.blocked(&"asset_not_found", "Asset '%s' is not registered in slot '%s'." % [String(asset_id), String(slot)], {"slot": String(slot), "asset": String(asset_id)})
	var validation := _validate_asset(slot, asset)
	if not validation.is_ok():
		return validation
	_ensure_applied()
	var current := get_equipped(slot)
	if slot == &"accessory":
		if asset_id == &"none":
			return _set_accessory_none()
		if current == asset_id:
			return CharacterCommandResult.accepted(&"already_equipped", "Accessory '%s' is already equipped." % String(asset_id), {"slot": String(slot), "asset": String(asset_id)})
		var build_result := _build_ribbon_accessory(asset)
		if not build_result.is_ok():
			return build_result
		_equipped[slot] = asset_id
		slot_changed.emit(slot, asset_id)
		appearance_changed.emit(get_state())
		return CharacterCommandResult.accepted(&"equipped", "Equipped accessory '%s'." % String(asset_id), {"slot": String(slot), "asset": String(asset_id)})
	var current_asset := get_asset(slot, current)
	if current_asset != null and not current_asset.replaceable and current != asset_id:
		return CharacterCommandResult.unsupported(&"slot_not_replaceable", "Slot '%s' uses a fused authored asset and has no alternate replacement; current appearance kept." % String(slot), {"slot": String(slot), "requested": String(asset_id), "current": String(current)})
	if current == asset_id:
		return CharacterCommandResult.accepted(&"already_equipped", "Asset '%s' is already equipped in slot '%s'." % [String(asset_id), String(slot)], {"slot": String(slot), "asset": String(asset_id)})
	return CharacterCommandResult.unsupported(&"slot_not_replaceable", "Slot '%s' has no runtime replacement implementation for this asset." % String(slot), {"slot": String(slot), "asset": String(asset_id)})


func Unequip(slot: StringName) -> CharacterCommandResult:
	if not _ensure_setup():
		return CharacterCommandResult.blocked(&"rig_not_ready", "Appearance rig is not ready.")
	if not _assets.has(slot):
		return CharacterCommandResult.unsupported(&"unknown_slot", "Unknown appearance slot '%s'." % String(slot), {"slot": String(slot)})
	if slot == &"accessory":
		return _set_accessory_none()
	var asset := get_asset(slot, get_equipped(slot))
	if asset != null and asset.required_slot:
		return CharacterCommandResult.unsupported(&"required_slot", "Slot '%s' is required and has no compatible alternative; current appearance kept." % String(slot), {"slot": String(slot)})
	return CharacterCommandResult.unsupported(&"unequip_not_supported", "Slot '%s' cannot be unequipped." % String(slot), {"slot": String(slot)})


func _set_accessory_none() -> CharacterCommandResult:
	_ensure_applied()
	if get_equipped(&"accessory") == &"none" and _accessory_attachments.is_empty():
		return CharacterCommandResult.accepted(&"already_unequipped", "Accessory slot is already empty.", {"slot": "accessory", "asset": "none"})
	_remove_accessory_nodes()
	_equipped[&"accessory"] = &"none"
	slot_changed.emit(&"accessory", &"none")
	appearance_changed.emit(get_state())
	return CharacterCommandResult.accepted(&"unequipped", "Accessory removed.", {"slot": "accessory", "asset": "none"})


func _build_ribbon_accessory(asset: AppearanceAsset) -> CharacterCommandResult:
	if asset.generator != &"ribbon":
		return CharacterCommandResult.unsupported(&"generator_unsupported", "Unknown accessory generator.")
	var material := StandardMaterial3D.new()
	material.resource_name = "TestRibbon_%s" % String(asset.id)
	material.albedo_color = asset.color
	material.roughness = 0.8
	material.metallic = 0.0
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	# Build both before swapping so failure leaves previous accessory intact.
	var new_attachments: Array[Node] = []
	var new_meshes: Array[MeshInstance3D] = []
	var skeleton_index := 0
	for skeleton in [_rig.get_primary_skeleton(), _rig.get_secondary_skeleton()]:
		if skeleton == null:
			skeleton_index += 1
			continue
		var attachment := BoneAttachment3D.new()
		attachment.name = &"AccessoryAttachment"
		skeleton.add_child(attachment)
		attachment.bone_name = &"Head"
		var pieces := _create_ribbon_pieces(material, skeleton_index)
		for piece in pieces:
			attachment.add_child(piece)
			new_meshes.append(piece)
		new_attachments.append(attachment)
		skeleton_index += 1
	if new_attachments.is_empty():
		return CharacterCommandResult.blocked(&"skeleton_missing", "No skeleton available for accessory attachment.")
	_remove_accessory_nodes()
	_accessory_attachments = new_attachments
	_accessory_meshes = new_meshes
	return CharacterCommandResult.accepted(&"accessory_built", "Built ribbon accessory on %d skeletons." % new_attachments.size())


func _create_ribbon_pieces(material: Material, lod_index: int) -> Array[MeshInstance3D]:
	var pieces: Array[MeshInstance3D] = []
	# Stylized side bow near the top-left of the head (character left = +X).
	# Head bone local axes align with world X right, Y up, Z forward at rest.
	var specs: Array[Dictionary] = [
		{"name": "RibbonLoopA", "shape": "box", "size": Vector3(0.105, 0.055, 0.026), "pos": Vector3(0.155, 0.105, 0.015), "rot": Vector3(0.0, 0.0, 0.45)},
		{"name": "RibbonLoopB", "shape": "box", "size": Vector3(0.105, 0.055, 0.026), "pos": Vector3(0.155, 0.035, 0.015), "rot": Vector3(0.0, 0.0, -0.45)},
		{"name": "RibbonTailA", "shape": "box", "size": Vector3(0.028, 0.125, 0.018), "pos": Vector3(0.135, -0.02, 0.02), "rot": Vector3(0.0, 0.0, 0.25)},
		{"name": "RibbonTailB", "shape": "box", "size": Vector3(0.028, 0.105, 0.018), "pos": Vector3(0.17, -0.01, 0.02), "rot": Vector3(0.0, 0.0, -0.2)},
		{"name": "RibbonKnot", "shape": "sphere", "size": Vector3(0.048, 0.06, 0.05), "pos": Vector3(0.125, 0.07, 0.022), "rot": Vector3.ZERO},
	]
	for spec in specs:
		var mi := MeshInstance3D.new()
		mi.name = StringName(String(spec["name"]))
		if spec["shape"] == "sphere":
			var sphere := SphereMesh.new()
			sphere.radius = float((spec["size"] as Vector3).x) * 0.5
			sphere.height = float((spec["size"] as Vector3).y)
			sphere.radial_segments = 12
			sphere.rings = 6
			mi.mesh = sphere
		else:
			var box := BoxMesh.new()
			box.size = spec["size"] as Vector3
			mi.mesh = box
		mi.material_override = material
		mi.position = spec["pos"] as Vector3
		mi.rotation = spec["rot"] as Vector3
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		mi.add_to_group(&"character_accessory")
		if lod_index == 0:
			mi.visibility_range_end = HIGH_LOD_END
			mi.visibility_range_end_margin = 0.0
		else:
			mi.visibility_range_begin = LOW_LOD_BEGIN
			mi.visibility_range_begin_margin = 0.0
		pieces.append(mi)
	return pieces


func _remove_accessory_nodes() -> void:
	for node in _accessory_attachments:
		if is_instance_valid(node):
			var parent := node.get_parent()
			if parent != null:
				parent.remove_child(node)
			node.queue_free()
	_accessory_attachments.clear()
	_accessory_meshes.clear()


# ---------------------------------------------------------------------------
# Colors
# ---------------------------------------------------------------------------

func SetColor(channel: StringName, color: Color) -> CharacterCommandResult:
	if not _ensure_setup():
		return CharacterCommandResult.blocked(&"rig_not_ready", "Appearance rig is not ready.")
	var channel_name := String(channel)
	if not COLOR_CHANNELS.has(channel_name):
		return CharacterCommandResult.unsupported(&"unknown_color_channel", "Unknown color channel '%s'." % channel_name, {"channel": channel_name})
	if not _color_components_finite(color):
		return CharacterCommandResult.blocked(&"invalid_color", "Color components must be finite.")
	_ensure_applied()
	var status := CharacterCommandResult.accepted(&"color_set", "Applied %s tint." % channel_name, {"channel": channel_name})
	var clamped := false
	var r := clampf(color.r, 0.0, 2.0)
	var g := clampf(color.g, 0.0, 2.0)
	var b := clampf(color.b, 0.0, 2.0)
	if not is_equal_approx(r, color.r) or not is_equal_approx(g, color.g) or not is_equal_approx(b, color.b) or not is_equal_approx(color.a, 1.0):
		clamped = true
		status = CharacterCommandResult.clamped(&"color_clamped", "%s tint components clamped to [0, 2] with alpha 1." % channel_name, {"channel": channel_name})
	var applied := Color(r, g, b, 1.0)
	_colors[channel_name] = applied
	_apply_color(channel_name, applied)
	status.context["color"] = applied
	appearance_changed.emit(get_state())
	return status


func _color_components_finite(color: Color) -> bool:
	return is_finite(color.r) and is_finite(color.g) and is_finite(color.b) and is_finite(color.a)


func _apply_color(channel: String, color: Color) -> void:
	var visuals := _rig.get_visuals()
	if visuals == null:
		return
	var count := 0
	var is_neutral := color.r >= 0.999 and color.g >= 0.999 and color.b >= 0.999
	for node in visuals.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null:
			continue
		for si in mi.mesh.get_surface_count():
			var source := mi.mesh.surface_get_material(si) as ShaderMaterial
			if source == null or not _material_matches_channel(mi, source, channel):
				continue
			if is_neutral:
				mi.set_surface_override_material(si, null)
			else:
				var override_material := _make_tint_material(source, color)
				mi.set_surface_override_material(si, override_material)
				count += 1
	_material_override_counts[channel] = count


func _material_matches_channel(mi: MeshInstance3D, material: ShaderMaterial, channel: String) -> bool:
	var file := material.resource_path.get_file()
	if channel == "skin":
		return SKIN_MATERIAL_FILES.has(file)
	if channel == "eyes":
		return EYE_MATERIAL_FILES.has(file)
	if channel == "hair":
		return HAIR_MATERIAL_FILES.has(file) and String(mi.name).begins_with("Hair_")
	return false


func _make_tint_material(source: ShaderMaterial, color: Color) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = _tint_shader
	mat.resource_name = "%s_tinted" % source.resource_path.get_file().get_basename()
	mat.render_priority = source.render_priority
	mat.next_pass = source.next_pass
	for prop in source.get_property_list():
		var prop_name: String = prop["name"]
		if prop_name.begins_with("shader_parameter/"):
			var key := prop_name.trim_prefix("shader_parameter/")
			var value: Variant = source.get_shader_parameter(key)
			if value != null:
				mat.set_shader_parameter(key, value)
	mat.set_shader_parameter("albedo_color", color)
	return mat


# ---------------------------------------------------------------------------
# Body parameters and morphs
# ---------------------------------------------------------------------------

func SetBodyParameter(parameter: StringName, value: float) -> CharacterCommandResult:
	## Core parameter IDs: height, limb_length, body_width, head_size.
	## Morph IDs: "morph:<actual imported blend-shape name>" (e.g. morph:Mounth_Smile).
	if not _ensure_setup():
		return CharacterCommandResult.blocked(&"rig_not_ready", "Appearance rig is not ready.")
	if not is_finite(value):
		return CharacterCommandResult.blocked(&"invalid_parameter_value", "Body parameter value must be finite.")
	_ensure_applied()
	var pname := String(parameter)
	if pname.begins_with("morph:") or pname.begins_with("morph."):
		var shape_name := pname.substr(6)
		return _set_morph_parameter(shape_name, value)
	if not BODY_PARAMETER_LIMITS.has(pname):
		return CharacterCommandResult.unsupported(&"unknown_body_parameter", "Unknown body parameter '%s'." % pname, {"parameter": pname})
	var limits: Vector2 = BODY_PARAMETER_LIMITS[pname]
	var clamped := clampf(value, limits.x, limits.y)
	_body_parameters[pname] = clamped
	_apply_body_state()
	appearance_changed.emit(get_state())
	if not is_equal_approx(value, clamped):
		return CharacterCommandResult.clamped(&"parameter_clamped", "%s clamped to [%.2f, %.2f]." % [pname, limits.x, limits.y], {"parameter": pname, "requested": value, "applied": clamped, "limits": limits})
	return CharacterCommandResult.accepted(&"parameter_set", "%s set to %.3f." % [pname, clamped], {"parameter": pname, "applied": clamped})


func _set_morph_parameter(shape_name: String, value: float) -> CharacterCommandResult:
	if _face_animator == null:
		return CharacterCommandResult.unsupported(&"morphs_unavailable", "No FaceAnimator is available for facial morphs.")
	if shape_name == "Basis" or shape_name.is_empty():
		return CharacterCommandResult.blocked(&"reserved_morph", "'%s' is not a valid manual morph." % shape_name)
	if not _face_animator.has_morph_shape(StringName(shape_name)):
		return CharacterCommandResult.blocked(&"unknown_morph", "Blend shape '%s' does not exist on this rig. Morphs are high-poly only." % shape_name, {"morph": shape_name})
	var clamped := clampf(value, 0.0, 1.0)
	_face_animator.set_manual_shape(StringName(shape_name), clamped)
	if clamped <= 0.0001:
		_morphs.erase(shape_name)
	else:
		_morphs[shape_name] = clamped
	appearance_changed.emit(get_state())
	if not is_equal_approx(value, clamped):
		return CharacterCommandResult.clamped(&"morph_clamped", "Morph '%s' clamped to [0, 1]." % shape_name, {"morph": shape_name, "requested": value, "applied": clamped})
	return CharacterCommandResult.accepted(&"morph_set", "Morph '%s' set to %.3f." % [shape_name, clamped], {"morph": shape_name, "applied": clamped})


func _apply_body_state() -> void:
	if _rig == null:
		return
	var h := float(_body_parameters["height"])
	var w := float(_body_parameters["body_width"])
	var limb := float(_body_parameters["limb_length"])
	var head := float(_body_parameters["head_size"])
	var root_scale := Vector3(w, h, w)
	for guard in _rig.get_guards():
		guard.set_body_scales(root_scale, head, limb)
	var leg_extension := _compute_leg_extension(h, limb)
	_last_leg_extension = leg_extension
	_rig.position.y = leg_extension
	if _controller != null:
		_controller.ApplyBodyVisualAdjustments(h, w, leg_extension)
	body_parameters_changed.emit(_body_parameters.duplicate(), h, w, leg_extension)


func _compute_leg_extension(height_scale: float, limb_length: float) -> float:
	if _primary_skeleton == null:
		return 0.0
	var hip_i := _primary_skeleton.find_bone("Tigh.L")
	var foot_i := _primary_skeleton.find_bone("Foot.L")
	if hip_i < 0 or foot_i < 0:
		return 0.0
	var hip := _primary_skeleton.get_bone_global_rest(hip_i).origin
	var foot := _primary_skeleton.get_bone_global_rest(foot_i).origin
	var leg_length := hip.distance_to(foot)
	var extension := leg_length * height_scale * (limb_length - 1.0)
	return clampf(extension, -0.12, 0.2)


# ---------------------------------------------------------------------------
# State, presets and save/load
# ---------------------------------------------------------------------------

func get_state() -> Dictionary:
	var morphs: Dictionary = {}
	for k in _morphs:
		morphs[String(k)] = float(_morphs[k])
	var colors: Dictionary = {}
	for channel in COLOR_CHANNELS:
		var c: Color = _colors.get(channel, Color.WHITE) as Color
		colors[channel] = [c.r, c.g, c.b, 1.0]
	var equipment: Dictionary = {}
	for slot in SLOTS:
		equipment[slot] = String(get_equipped(StringName(slot)))
	return {
		"schema_version": SCHEMA_VERSION,
		"id": String(_active_preset) if _active_preset != &"" else "custom",
		"parameters": {
			"height": float(_body_parameters["height"]),
			"limb_length": float(_body_parameters["limb_length"]),
			"body_width": float(_body_parameters["body_width"]),
			"head_size": float(_body_parameters["head_size"]),
			"morphs": morphs,
		},
		"colors": colors,
		"equipment": equipment,
	}


func SetAppearance(data: Dictionary, preset_id: StringName = &"") -> CharacterCommandResult:
	## Transactional apply: validate/migrate/coerce the complete state first.
	## On failure nothing in the current appearance changes.
	if not _ensure_setup():
		return CharacterCommandResult.blocked(&"rig_not_ready", "Appearance rig is not ready.")
	var validation := _validate_state(data)
	if not validation.is_ok():
		return validation
	var normalized: Dictionary = validation.context["normalized"]
	_ensure_applied()
	_apply_normalized_state(normalized)
	_active_preset = preset_id
	if _active_preset == &"":
		_active_preset = StringName(String(normalized.get("id", "custom")))
	appearance_changed.emit(get_state())
	return validation


func ResetAppearance() -> CharacterCommandResult:
	var default_state := _builtin_default_state()
	var result := SetAppearance(default_state, &"default")
	if result.is_ok():
		result.message = "Appearance reset to the built-in defaults."
	return result


func LoadPreset(preset_id: StringName) -> CharacterCommandResult:
	var id := String(preset_id)
	if not _is_safe_id(id):
		return CharacterCommandResult.blocked(&"invalid_preset_id", "Preset ID '%s' contains unsupported characters." % id)
	var path := "%spreset_%s.json" % [PRESET_DIR, id]
	if not FileAccess.file_exists(path):
		return CharacterCommandResult.blocked(&"preset_not_found", "Preset '%s' was not found; current appearance kept." % id, {"preset": id, "path": path})
	var data: Variant = _read_json_dictionary(path)
	if data == null:
		return CharacterCommandResult.blocked(&"invalid_preset", "Preset '%s' is not valid JSON; current appearance kept." % id, {"preset": id, "path": path})
	var result := SetAppearance(data as Dictionary, StringName(id))
	if not result.is_ok():
		result.reason = &"invalid_preset"
		result.message = "Preset '%s' failed validation; current appearance kept. %s" % [id, result.message]
		return result
	result.reason = &"preset_loaded" if result.status == CharacterCommandResult.Status.ACCEPTED else &"preset_loaded_clamped"
	result.message = "Preset '%s' loaded." % id
	return result


func get_preset_ids() -> PackedStringArray:
	var ids := PackedStringArray()
	var dir := DirAccess.open(PRESET_DIR)
	if dir == null:
		return ids
	for file_name in dir.get_files():
		if file_name.begins_with("preset_") and file_name.ends_with(".json"):
			var id := file_name.trim_prefix("preset_").trim_suffix(".json")
			ids.append(id)
	ids.sort()
	return ids


func Save(path: String = DEFAULT_SAVE_PATH) -> CharacterCommandResult:
	if not _ensure_setup():
		return CharacterCommandResult.blocked(&"rig_not_ready", "Appearance rig is not ready.")
	if path.is_empty() or not (path.begins_with("user://") or path.begins_with("res://") or path.is_absolute_path()):
		return CharacterCommandResult.blocked(&"invalid_path", "Save path must be user://, res:// or absolute.", {"path": path})
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return CharacterCommandResult.blocked(&"save_failed", "Could not open '%s' for writing (error %d)." % [path, FileAccess.get_open_error()], {"path": path})
	var state := get_state()
	file.store_string(JSON.stringify(state, "\t"))
	file.close()
	return CharacterCommandResult.accepted(&"saved", "Appearance saved as data-only JSON.", {"path": path})


func Load(path: String = DEFAULT_SAVE_PATH) -> CharacterCommandResult:
	if not _ensure_setup():
		return CharacterCommandResult.blocked(&"rig_not_ready", "Appearance rig is not ready.")
	if not FileAccess.file_exists(path):
		return CharacterCommandResult.blocked(&"save_not_found", "Appearance save '%s' was not found; current appearance kept." % path, {"path": path})
	var data: Variant = _read_json_dictionary(path)
	if data == null:
		return CharacterCommandResult.blocked(&"invalid_save", "Appearance save '%s' is not a valid JSON object; current appearance kept." % path, {"path": path})
	var result := SetAppearance(data as Dictionary)
	if result.is_ok():
		if result.status == CharacterCommandResult.Status.CLAMPED:
			result.reason = &"loaded_clamped"
			result.message = "Appearance loaded from '%s' with clamped values." % path
		else:
			result.reason = &"loaded"
			result.message = "Appearance loaded from '%s'." % path
	else:
		result.reason = &"invalid_save"
		result.message = "Appearance save failed validation; current appearance kept. %s" % result.message
	return result


func _read_json_dictionary(path: String) -> Variant:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return null
	var text := file.get_as_text()
	file.close()
	var parser := JSON.new()
	if parser.parse(text) != OK:
		return null
	var parsed: Variant = parser.data
	if not (parsed is Dictionary):
		return null
	return parsed


func _state_result(status: CharacterCommandResult, normalized: Dictionary) -> CharacterCommandResult:
	var out := CharacterCommandResult.new()
	out.status = status.status
	out.reason = status.reason
	out.message = status.message
	out.context = {"normalized": normalized}
	return out


func _validate_state(data: Dictionary) -> CharacterCommandResult:
	var status := CharacterCommandResult.accepted(&"state_valid", "Appearance state is valid.")
	if data.is_empty():
		return CharacterCommandResult.blocked(&"invalid_state", "Appearance data must be a non-empty dictionary.")
	var migrated := _migrate_state(data)
	if bool(migrated.get("migrated", false)):
		status = CharacterCommandResult.clamped(&"state_migrated", "Appearance state migrated to schema version %d." % SCHEMA_VERSION)
	var state: Dictionary = migrated["state"]
	var version: Variant = state.get("schema_version", null)
	if not (version is int or version is float) or not is_finite(float(version)) or float(version) != float(SCHEMA_VERSION):
		return CharacterCommandResult.blocked(&"unsupported_schema", "Unsupported appearance schema version '%s'." % str(version), {"expected": SCHEMA_VERSION, "found": version})
	var normalized := _builtin_default_state()
	normalized["id"] = String(state.get("id", "custom"))
	# Equipment.
	var equipment_data: Variant = state.get("equipment", {})
	if not (equipment_data is Dictionary):
		return CharacterCommandResult.blocked(&"invalid_equipment", "equipment must be a dictionary.")
	for slot_key in (equipment_data as Dictionary):
		var slot := StringName(String(slot_key))
		if not _assets.has(slot):
			return CharacterCommandResult.blocked(&"unknown_slot", "Equipment references unknown slot '%s'." % String(slot_key), {"slot": String(slot_key)})
		var requested_id: Variant = (equipment_data as Dictionary)[slot_key]
		if not (requested_id is String):
			return CharacterCommandResult.blocked(&"invalid_asset_id", "Equipment asset id for slot '%s' must be a string." % String(slot_key))
		var asset_id := StringName(requested_id as String)
		var asset := get_asset(slot, asset_id)
		if asset == null:
			return CharacterCommandResult.blocked(&"asset_not_found", "Equipment references unknown asset '%s' in slot '%s'." % [String(asset_id), String(slot)], {"slot": String(slot), "asset": String(asset_id)})
		if asset.kind == &"none" and slot != &"accessory":
			return CharacterCommandResult.blocked(&"required_slot_missing", "Slot '%s' cannot use the empty asset." % String(slot))
		if slot != &"accessory" and not asset.replaceable and asset.id != _defaults[slot]:
			return CharacterCommandResult.blocked(&"slot_not_replaceable", "Slot '%s' only supports its authored/default asset." % String(slot))
		var validation := _validate_asset(slot, asset)
		if not validation.is_ok():
			return CharacterCommandResult.blocked(&"incompatible_asset", "Equipment asset '%s' failed compatibility validation: %s" % [String(asset_id), validation.message], {"slot": String(slot), "asset": String(asset_id), "cause": String(validation.reason)})
		(normalized["equipment"] as Dictionary)[String(slot)] = String(asset_id)
	# Parameters.
	var parameters_data: Variant = state.get("parameters", {})
	if not (parameters_data is Dictionary):
		return CharacterCommandResult.blocked(&"invalid_parameters", "parameters must be a dictionary.")
	var pdata := parameters_data as Dictionary
	for key in ["height", "limb_length", "body_width", "head_size"]:
		if not pdata.has(key):
			continue
		var raw: Variant = pdata[key]
		if not (raw is int or raw is float) or not is_finite(float(raw)):
			return CharacterCommandResult.blocked(&"invalid_parameters", "Parameter '%s' must be a finite number." % key)
		var limits: Vector2 = BODY_PARAMETER_LIMITS[key]
		var clamped := clampf(float(raw), limits.x, limits.y)
		if not is_equal_approx(float(raw), clamped):
			status = CharacterCommandResult.clamped(&"parameter_clamped", "Preset/load parameter '%s' clamped to [%.2f, %.2f]." % [key, limits.x, limits.y], {"parameter": key, "requested": float(raw), "applied": clamped})
		(normalized["parameters"] as Dictionary)[key] = clamped
	var morphs_data: Variant = pdata.get("morphs", {})
	if not (morphs_data is Dictionary):
		return CharacterCommandResult.blocked(&"invalid_parameters", "parameters.morphs must be a dictionary.")
	var normalized_morphs: Dictionary = {}
	for shape_key in (morphs_data as Dictionary):
		var shape := String(shape_key)
		var raw_weight: Variant = (morphs_data as Dictionary)[shape_key]
		if not (raw_weight is int or raw_weight is float) or not is_finite(float(raw_weight)):
			return CharacterCommandResult.blocked(&"invalid_parameters", "Morph '%s' weight must be a finite number." % shape)
		if shape == "Basis" or _face_animator == null or not _face_animator.has_morph_shape(StringName(shape)):
			return CharacterCommandResult.blocked(&"unknown_morph", "Morph '%s' does not exist on this rig." % shape, {"morph": shape})
		var w := clampf(float(raw_weight), 0.0, 1.0)
		if not is_equal_approx(float(raw_weight), w):
			status = CharacterCommandResult.clamped(&"morph_clamped", "Morph '%s' clamped to [0, 1]." % shape, {"morph": shape})
		if w > 0.0001:
			normalized_morphs[shape] = w
	(normalized["parameters"] as Dictionary)["morphs"] = normalized_morphs
	# Colors.
	var colors_data: Variant = state.get("colors", {})
	if not (colors_data is Dictionary):
		return CharacterCommandResult.blocked(&"invalid_colors", "colors must be a dictionary.")
	for channel_key in (colors_data as Dictionary):
		var channel := String(channel_key)
		if not COLOR_CHANNELS.has(channel):
			return CharacterCommandResult.blocked(&"unknown_color_channel", "colors references unknown channel '%s'." % channel)
		var raw_color: Variant = (colors_data as Dictionary)[channel_key]
		if not (raw_color is Array) or ((raw_color as Array).size() < 3 or (raw_color as Array).size() > 4):
			return CharacterCommandResult.blocked(&"invalid_colors", "Color '%s' must be an [r, g, b] or [r, g, b, a] array." % channel)
		var arr := raw_color as Array
		for c in arr:
			if not (c is int or c is float) or not is_finite(float(c)):
				return CharacterCommandResult.blocked(&"invalid_colors", "Color '%s' components must be finite numbers." % channel)
		var col := Color(clampf(float(arr[0]), 0.0, 2.0), clampf(float(arr[1]), 0.0, 2.0), clampf(float(arr[2]), 0.0, 2.0), 1.0)
		for i in mini(arr.size(), 3):
			if not is_equal_approx(float(arr[i]), clampf(float(arr[i]), 0.0, 2.0)):
				status = CharacterCommandResult.clamped(&"color_clamped", "Color '%s' channel clamped to [0, 2]." % channel, {"channel": channel})
		(normalized["colors"] as Dictionary)[channel] = [col.r, col.g, col.b, 1.0]
	return _state_result(status, normalized)


func _migrate_state(data: Dictionary) -> Dictionary:
	## Hook for future schema changes. Version 0 (missing schema_version) is an
	## early pre-release shape with parameters/colors/equipment only; adding the
	## version and missing sections produces a valid v1 state.
	var state := data.duplicate(true)
	if not state.has("schema_version"):
		state["schema_version"] = SCHEMA_VERSION
		state["id"] = String(state.get("id", "legacy"))
		return {"migrated": true, "state": state}
	var raw_version: Variant = state.get("schema_version")
	if (raw_version is int or raw_version is float) and is_finite(float(raw_version)) and float(raw_version) == 0.0:
		state["schema_version"] = SCHEMA_VERSION
		return {"migrated": true, "state": state}
	return {"migrated": false, "state": state}


func _apply_normalized_state(normalized: Dictionary) -> void:
	# Parameters.
	var p: Dictionary = normalized["parameters"]
	for key in ["height", "limb_length", "body_width", "head_size"]:
		_body_parameters[key] = float(p[key])
	_morphs.clear()
	if _face_animator != null:
		_face_animator.clear_manual_shapes()
		var morphs: Dictionary = p.get("morphs", {})
		for shape_key in morphs:
			var w := float(morphs[shape_key])
			_face_animator.set_manual_shape(StringName(shape_key), w)
			if w > 0.0001:
				_morphs[String(shape_key)] = w
	# Colors.
	for channel in COLOR_CHANNELS:
		var raw: Variant = (normalized["colors"] as Dictionary).get(channel, [1.0, 1.0, 1.0, 1.0])
		var col := Color(float(raw[0]), float(raw[1]), float(raw[2]), 1.0)
		_colors[channel] = col
		_apply_color(channel, col)
	# Equipment.
	var equipment: Dictionary = normalized["equipment"]
	var target_accessory := StringName(String(equipment.get("accessory", "none")))
	for slot in SLOTS:
		var s := StringName(slot)
		if s == &"accessory":
			continue
		_equipped[s] = StringName(String(equipment.get(slot, _defaults[s])))
	if target_accessory == &"none" or target_accessory == &"":
		_remove_accessory_nodes()
		_equipped[&"accessory"] = &"none"
	else:
		var asset := get_asset(&"accessory", target_accessory)
		if asset == null:
			_remove_accessory_nodes()
			_equipped[&"accessory"] = &"none"
		elif get_equipped(&"accessory") == target_accessory and not _accessory_attachments.is_empty():
			pass
		else:
			var build_result := _build_ribbon_accessory(asset)
			_equipped[&"accessory"] = target_accessory if build_result.is_ok() else &"none"
	_apply_body_state()
	_state_applied = true


func _ensure_applied() -> void:
	if not _state_applied and _ensure_setup():
		_apply_all_state()


func _apply_all_state() -> void:
	if not _ensure_setup():
		return
	var normalized := _builtin_default_state()
	for key in ["height", "limb_length", "body_width", "head_size"]:
		(normalized["parameters"] as Dictionary)[key] = float(_body_parameters.get(key, 1.0))
	var morphs: Dictionary = {}
	for shape in _morphs:
		morphs[String(shape)] = float(_morphs[shape])
	(normalized["parameters"] as Dictionary)["morphs"] = morphs
	for channel in COLOR_CHANNELS:
		var c: Color = _colors.get(channel, Color.WHITE) as Color
		(normalized["colors"] as Dictionary)[channel] = [c.r, c.g, c.b, 1.0]
	for slot in SLOTS:
		var s := StringName(slot)
		(normalized["equipment"] as Dictionary)[slot] = String(_equipped.get(s, _defaults[s]))
	_apply_normalized_state(normalized)


func _builtin_default_state() -> Dictionary:
	var colors: Dictionary = {}
	for channel in COLOR_CHANNELS:
		colors[channel] = [1.0, 1.0, 1.0, 1.0]
	var equipment: Dictionary = {}
	for slot in SLOTS:
		equipment[slot] = String(_defaults[StringName(slot)])
	return {
		"schema_version": SCHEMA_VERSION,
		"id": "default",
		"parameters": {
			"height": 1.0,
			"limb_length": 1.0,
			"body_width": 1.0,
			"head_size": 1.0,
			"morphs": {},
		},
		"colors": colors,
		"equipment": equipment,
	}


func _is_safe_id(id: String) -> bool:
	if id.is_empty() or id.length() > 48:
		return false
	for i in id.length():
		var code := id.unicode_at(i)
		var ok := (code >= 97 and code <= 122) or (code >= 48 and code <= 57) or code == 95 or code == 45
		if not ok:
			return false
	return true
