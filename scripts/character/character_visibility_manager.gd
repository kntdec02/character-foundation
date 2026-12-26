class_name CharacterVisibilityManager
extends RefCounted

## Asset-driven, reversible Model & Clothing visibility model.
##
## All IDs and labels below were discovered from the authored scene at runtime
## (30 MeshInstance3D nodes, 41 surfaces, 13 cloth meshes per LOD). Visibility
## is temporary presentation state kept separate from equipment IDs: hiding a
## garment never unequips it, never deletes nodes/materials and never changes
## skeleton bindings, blend shapes, animations or collision.
##
## Whole-mesh components (hair, each cloth piece on both LODs, accessories) use
## MeshInstance3D.visible. Components fused into Body_Highpoly/Body_Lowpoly
## (skin, face, nose dot, eye shadow, iris, eye highlights) use a discarded
## fragment override on just that surface via CharacterMaterialManager. That is
## safe and reversible while morphs/skinning stay intact; it conceals only and
## never fabricates underlying body geometry.

const BODY_NODE_NAMES: Array[String] = ["Body_Highpoly", "Body_Lowpoly"]

## DFS order: groups precede their children, which is the order shown in UI.
const ITEM_DEFS: Array[Dictionary] = [
	{"id": &"character", "label": "Character", "parent": &"", "kind": &"group",
		"description": "Whole character model visibility. Toggling a group shows or hides every item below it."},
	{"id": &"body", "label": "Body", "parent": &"character", "kind": &"group",
		"description": "Authored body, face and eye components. Body parts share the Body_Highpoly and Body_Lowpoly meshes."},
	{"id": &"body_skin", "label": "Body skin", "parent": &"body", "kind": &"surface",
		"description": "Body skin surfaces (torso, limbs and hands) on both body LOD meshes.",
		"targets": {"Body_Highpoly": [0, 6], "Body_Lowpoly": [0]}},
	{"id": &"face", "label": "Face", "parent": &"body", "kind": &"group",
		"description": "Face skin and nose detail surfaces."},
	{"id": &"face_skin", "label": "Face skin", "parent": &"face", "kind": &"surface",
		"description": "Face surface. Concealment leaves no replacement face geometry beneath it.",
		"targets": {"Body_Highpoly": [2], "Body_Lowpoly": [2]}},
	{"id": &"nose_detail", "label": "Nose detail", "parent": &"face", "kind": &"surface",
		"description": "Authored toon nose dot surface.",
		"targets": {"Body_Highpoly": [1], "Body_Lowpoly": [1]}},
	{"id": &"eyes", "label": "Eyes", "parent": &"body", "kind": &"group",
		"description": "Eye shadow, iris and highlight surfaces. The transparent eye materials stay intact when shown."},
	{"id": &"eye_shadow", "label": "Eye shadow", "parent": &"eyes", "kind": &"surface",
		"description": "Genuinely transparent eye shadow surface.",
		"targets": {"Body_Highpoly": [3], "Body_Lowpoly": [3]}},
	{"id": &"iris", "label": "Iris", "parent": &"eyes", "kind": &"surface",
		"description": "Opaque textured iris surface.",
		"targets": {"Body_Highpoly": [4], "Body_Lowpoly": [4]}},
	{"id": &"eye_highlights", "label": "Eye highlights", "parent": &"eyes", "kind": &"surface",
		"description": "Genuinely transparent Eye_Glare highlight surface.",
		"targets": {"Body_Highpoly": [5], "Body_Lowpoly": [5]}},
	{"id": &"hair", "label": "Hair", "parent": &"character", "kind": &"mesh",
		"description": "Authored hair meshes on both LODs; rig modifiers keep running while hidden.",
		"target_nodes": ["Hair_Highpoly", "Hair_Lowpoly"]},
	{"id": &"clothing", "label": "Clothing", "parent": &"character", "kind": &"group",
		"description": "All authored clothing pieces. Each item hides its paired high- and low-detail mesh."},
	{"id": &"upper_clothing", "label": "Upper clothing", "parent": &"clothing", "kind": &"group",
		"description": "Upper outfit pieces."},
	{"id": &"upper_chest_wrap", "label": "Chest wrap", "parent": &"upper_clothing", "kind": &"mesh",
		"description": "Upper torso wrap (authored chest wrap).",
		"target_nodes": ["Cloth_Highpoly_001", "Cloth_Lowpoly_001"]},
	{"id": &"upper_chest_overlay", "label": "Chest overlay", "parent": &"upper_clothing", "kind": &"mesh",
		"description": "Layered chest overlay (authored bust overlay).",
		"target_nodes": ["Cloth_Highpoly_002", "Cloth_Lowpoly_002"]},
	{"id": &"upper_jacket", "label": "Short jacket", "parent": &"upper_clothing", "kind": &"mesh",
		"description": "Short shoulder and sleeve jacket.",
		"target_nodes": ["Cloth_Highpoly_003", "Cloth_Lowpoly_003"]},
	{"id": &"upper_cape", "label": "Back cape", "parent": &"upper_clothing", "kind": &"mesh",
		"description": "Large back cape driven by the skirt/cape secondary bones. Legacy names Cloth_Highpoly_005 and Cloth_Lowpoly_012.",
		"target_nodes": ["Cloth_Highpoly_005", "Cloth_Lowpoly_012"]},
	{"id": &"upper_arm_sleeves", "label": "Arm sleeves", "parent": &"upper_clothing", "kind": &"mesh",
		"description": "Forearm sleeves/gloves weighted to the lower-arm twist bones. Legacy names Cloth_Highpoly_010 and Cloth_Lowpoly_009.",
		"target_nodes": ["Cloth_Highpoly_010", "Cloth_Lowpoly_009"]},
	{"id": &"upper_chest_bow", "label": "Chest bow", "parent": &"upper_clothing", "kind": &"mesh",
		"description": "Small chest ribbon bow (authored 187-vertex high-detail piece). Legacy names Cloth_Highpoly_012 and Cloth_Lowpoly_011.",
		"target_nodes": ["Cloth_Highpoly_012", "Cloth_Lowpoly_011"]},
	{"id": &"lower_clothing", "label": "Lower clothing", "parent": &"clothing", "kind": &"group",
		"description": "Lower outfit and waist pieces."},
	{"id": &"lower_waist_belt", "label": "Waist belt", "parent": &"lower_clothing", "kind": &"mesh",
		"description": "Waist/hip belt weighted to the pelvis and waist.",
		"target_nodes": ["Cloth_Highpoly", "Cloth_Lowpoly"]},
	{"id": &"lower_front_skirt", "label": "Front skirt panel", "parent": &"lower_clothing", "kind": &"mesh",
		"description": "Hanging front skirt panel weighted to pelvis, waist and ribcage.",
		"target_nodes": ["Cloth_Highpoly_004", "Cloth_Lowpoly_004"]},
	{"id": &"lower_inner_dress", "label": "Inner dress", "parent": &"lower_clothing", "kind": &"mesh",
		"description": "Full torso dress piece weighted from neck to pelvis.",
		"target_nodes": ["Cloth_Highpoly_007", "Cloth_Lowpoly_006"]},
	{"id": &"lower_waist_wrap", "label": "Waist wrap", "parent": &"lower_clothing", "kind": &"mesh",
		"description": "Cloth wrap around the waist weighted to the waist and belt bones. Legacy names Cloth_Highpoly_008 and Cloth_Lowpoly_007.",
		"target_nodes": ["Cloth_Highpoly_008", "Cloth_Lowpoly_007"]},
	{"id": &"lower_hip_pouch", "label": "Hip pouch", "parent": &"lower_clothing", "kind": &"mesh",
		"description": "Left hip pouch weighted to the holster bones. Legacy names Cloth_Highpoly_009 and Cloth_Lowpoly_008.",
		"target_nodes": ["Cloth_Highpoly_009", "Cloth_Lowpoly_008"]},
	{"id": &"lower_waist_ornament", "label": "Front waist ornament", "parent": &"lower_clothing", "kind": &"mesh",
		"description": "Front pelvis ornament/buckle piece. Legacy names Cloth_Highpoly_011 and Cloth_Lowpoly_010.",
		"target_nodes": ["Cloth_Highpoly_011", "Cloth_Lowpoly_010"]},
	{"id": &"footwear", "label": "Footwear", "parent": &"clothing", "kind": &"group",
		"description": "Authored legwear/footwear group."},
	{"id": &"footwear_boots", "label": "Thigh-high boots", "parent": &"footwear", "kind": &"mesh",
		"description": "Thigh-high boots weighted to thigh, shin and foot. Legacy names Cloth_Highpoly_006 and Cloth_Lowpoly_005.",
		"target_nodes": ["Cloth_Highpoly_006", "Cloth_Lowpoly_005"]},
	{"id": &"accessories", "label": "Accessories", "parent": &"character", "kind": &"group",
		"description": "Equipped accessories. Visibility is separate from which accessory is equipped."},
	{"id": &"accessory_ribbon", "label": "Hair ribbon (equipped)", "parent": &"accessories", "kind": &"accessory",
		"description": "Temporary visibility for the currently equipped generated ribbon. Equipping/removing the ribbon is controlled on the Customize tab."},
]

var _rig: CharacterRig
var _defs: Dictionary = {}  # StringName -> Dictionary
var _order: Array[StringName] = []
var _children: Dictionary = {}  # StringName -> Array[StringName]
var _leaf_ids: Array[StringName] = []
var _states: Dictionary = {}  # StringName leaf -> bool
var _accessory_apply_callback: Callable


func setup(rig: CharacterRig) -> void:
	_rig = rig
	_index_definitions()
	restore_defaults(false)


func _index_definitions() -> void:
	_defs.clear()
	_order.clear()
	_children.clear()
	_leaf_ids.clear()
	for def in ITEM_DEFS:
		var id: StringName = def["id"]
		_defs[id] = def
		_order.append(id)
		_children[id] = []
		if String(def["kind"]) != "group":
			_leaf_ids.append(id)
	for def in ITEM_DEFS:
		var id: StringName = def["id"]
		var parent: StringName = def["parent"]
		if parent != &"" and _children.has(parent):
			(_children[parent] as Array).append(id)


func set_accessory_apply_callback(callback: Callable) -> void:
	_accessory_apply_callback = callback


func has_item(id: StringName) -> bool:
	return _defs.has(id)


func is_group(id: StringName) -> bool:
	return _defs.has(id) and String((_defs[id] as Dictionary).get("kind", "")) == "group"


func is_leaf(id: StringName) -> bool:
	return _defs.has(id) and String((_defs[id] as Dictionary).get("kind", "")) != "group"


func get_item_definition(id: StringName) -> Dictionary:
	return (_defs.get(id, {}) as Dictionary).duplicate(true)


func get_label(id: StringName) -> String:
	return String((_defs.get(id, {}) as Dictionary).get("label", String(id)))


func get_description(id: StringName) -> String:
	return String((_defs.get(id, {}) as Dictionary).get("description", ""))


func get_parent_id(id: StringName) -> StringName:
	return (_defs.get(id, {}) as Dictionary).get("parent", &"") as StringName


func get_children(id: StringName) -> Array[StringName]:
	var result: Array[StringName] = []
	for child in (_children.get(id, []) as Array):
		result.append(child as StringName)
	return result


func get_ordered_ids() -> Array[StringName]:
	return _order.duplicate()


func get_depth(id: StringName) -> int:
	var depth := 0
	var cursor := id
	while _defs.has(cursor):
		var parent: StringName = (_defs[cursor] as Dictionary).get("parent", &"")
		if parent == &"":
			break
		depth += 1
		cursor = parent
	return depth


func get_leaf_ids() -> Array[StringName]:
	return _leaf_ids.duplicate()


func get_descendant_leaves(id: StringName) -> Array[StringName]:
	var result: Array[StringName] = []
	if not _defs.has(id):
		return result
	if is_leaf(id):
		result.append(id)
		return result
	for child in (_children.get(id, []) as Array):
		for leaf in get_descendant_leaves(child as StringName):
			result.append(leaf)
	return result


func restore_defaults(apply: bool = true) -> void:
	_states.clear()
	for id in _leaf_ids:
		_states[id] = true
	if apply:
		apply_all()


func set_visibility_state(data: Dictionary, apply: bool = true) -> bool:
	for raw_key in data:
		var id := StringName(String(raw_key))
		if not is_leaf(id):
			return false
		var value: Variant = data[raw_key]
		if not (value is bool):
			return false
	for id in _leaf_ids:
		_states[id] = bool(data.get(String(id), true))
	if apply:
		apply_all()
	return true


func get_visibility_state() -> Dictionary:
	var out: Dictionary = {}
	for id in _leaf_ids:
		out[String(id)] = bool(_states.get(id, true))
	return out


func is_item_visible(id: StringName) -> bool:
	if not _defs.has(id):
		return false
	if is_leaf(id):
		return bool(_states.get(id, true))
	for leaf in get_descendant_leaves(id):
		if not bool(_states.get(leaf, true)):
			return false
	return true


func is_group_mixed(id: StringName) -> bool:
	if not is_group(id):
		return false
	var visible_count := 0
	var leaves := get_descendant_leaves(id)
	for leaf in leaves:
		if bool(_states.get(leaf, true)):
			visible_count += 1
	return visible_count > 0 and visible_count < leaves.size()


func get_group_state_name(id: StringName) -> String:
	if not is_group(id):
		return "on" if is_item_visible(id) else "off"
	var visible_count := 0
	var leaves := get_descendant_leaves(id)
	for leaf in leaves:
		if bool(_states.get(leaf, true)):
			visible_count += 1
	if visible_count == 0:
		return "off"
	if visible_count == leaves.size():
		return "on"
	return "mixed"


func set_item_visible(id: StringName, visible: bool, apply: bool = true) -> Dictionary:
	if not _defs.has(id):
		return {"known": false, "changed": 0}
	var changed_leaves: Array[StringName] = []
	for leaf in get_descendant_leaves(id):
		if bool(_states.get(leaf, true)) != visible:
			_states[leaf] = visible
			changed_leaves.append(leaf)
	if apply:
		for leaf in changed_leaves:
			apply_leaf(leaf)
	return {"known": true, "changed": changed_leaves.size(), "leaves": changed_leaves}


func set_all_visible(visible: bool, apply: bool = true) -> int:
	return int(set_item_visible(&"character", visible, apply).get("changed", 0))


func apply_all() -> void:
	for leaf in _leaf_ids:
		apply_leaf(leaf)


func apply_leaf(id: StringName) -> bool:
	var def: Dictionary = _defs.get(id, {}) as Dictionary
	if def.is_empty() or String(def.get("kind", "")) == "group":
		return false
	var visible := bool(_states.get(id, true))
	var kind := String(def.get("kind", ""))
	if kind == "surface":
		if _rig == null:
			return false
		var manager := _rig.get_material_manager()
		var visuals := _rig.get_visuals()
		if manager == null or visuals == null:
			return false
		var applied := false
		var targets: Dictionary = def.get("targets", {}) as Dictionary
		for mesh_name in targets:
			var mi := visuals.find_child(String(mesh_name), true, false) as MeshInstance3D
			if mi == null:
				continue
			for surface_index in (targets[mesh_name] as Array):
				if manager.set_surface_hidden(mi, int(surface_index), not visible):
					applied = true
		return applied
	if kind == "mesh":
		if _rig == null or _rig.get_visuals() == null:
			return false
		var visuals := _rig.get_visuals()
		var applied := false
		for node_name in (def.get("target_nodes", []) as Array):
			var mi := visuals.find_child(String(node_name), true, false) as MeshInstance3D
			if mi == null:
				continue
			mi.visible = visible
			applied = true
		return applied
	if kind == "accessory":
		if _accessory_apply_callback.is_valid():
			_accessory_apply_callback.call(visible)
			return true
		return false
	return false


func get_summary() -> Dictionary:
	var visible_leaves := 0
	for id in _leaf_ids:
		if bool(_states.get(id, true)):
			visible_leaves += 1
	var hidden_leaves := _leaf_ids.size() - visible_leaves
	return {
		"leaves": _leaf_ids.size(),
		"visible_leaves": visible_leaves,
		"hidden_leaves": hidden_leaves,
		"clothing_items": 13,
		"mixed_groups": _count_mixed_groups(),
	}


func _count_mixed_groups() -> int:
	var count := 0
	for id in _order:
		if is_group(id) and is_group_mixed(id):
			count += 1
	return count
