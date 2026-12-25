extends SceneTree

## Headless audit tool. Run with:
##   godot --headless --path . --script res://tools/inspect_character.gd
## Prints the actual imported rig, mesh, animation and material facts used by
## docs/character-audit.md. It never modifies assets.

func _initialize() -> void:
	var packed := load("res://scenes/rosalie_blackwood.tscn") as PackedScene
	if packed == null:
		printerr("Could not load Rosalie scene")
		quit(1)
		return
	var scene := packed.instantiate()
	root.add_child(scene)
	await process_frame

	print("== NODE TREE (depth <= 2)")
	_print_tree(scene, 0, 2)

	var skeletons := scene.find_children("*", "Skeleton3D", true, false)
	print("== SKELETONS (%d)" % skeletons.size())
	for skel in skeletons:
		var s := skel as Skeleton3D
		print("SKELETON %s bones=%d" % [scene.get_path_to(s), s.get_bone_count()])
		if scene.get_path_to(s) == ^"Armature/Skeleton3D":
			for i in s.get_bone_count():
				print("  BONE %d name=%s parent=%d rest_origin=%s" % [
					i, s.get_bone_name(i), s.get_bone_parent(i), s.get_bone_rest(i).origin
				])

	print("== MESH INSTANCES")
	var totals := {"surfaces": 0, "verts": 0, "tris": 0, "blend_shapes": 0, "instances": 0}
	for n in scene.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		totals["instances"] += 1
		var surfaces := mi.mesh.get_surface_count()
		var verts := 0
		var tris := 0
		for si in surfaces:
			var arrays := mi.mesh.surface_get_arrays(si)
			if arrays.size() > Mesh.ARRAY_VERTEX and arrays[Mesh.ARRAY_VERTEX] != null:
				verts += (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
			if arrays.size() > Mesh.ARRAY_INDEX and arrays[Mesh.ARRAY_INDEX] != null:
				tris += (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
		totals["surfaces"] += surfaces
		totals["verts"] += verts
		totals["tris"] += tris
		totals["blend_shapes"] = maxi(totals["blend_shapes"], mi.mesh.get_blend_shape_count())
		var mats: Array[String] = []
		for si in surfaces:
			var mat := mi.get_active_material(si)
			if mat == null:
				mats.append("<none>")
			else:
				var sh := mat.get("shader") as Shader
				mats.append("%s:%s" % [mat.resource_name, sh.resource_path.get_file() if sh else mat.get_class()])
		print("MESH %s path=%s surfaces=%d verts=%d tris=%d shapes=%d aabb=%s mats=%s skin=%s" % [
			mi.name, scene.get_path_to(mi), surfaces, verts, tris,
			mi.mesh.get_blend_shape_count(), mi.mesh.get_aabb(), mats, mi.skin != null
		])
	print("TOTALS %s" % [totals])

	var ap := scene.get_node_or_null("AnimationPlayer") as AnimationPlayer
	print("== ANIMATIONS")
	if ap:
		for anim_name in ap.get_animation_list():
			var anim := ap.get_animation(anim_name)
			var unresolved := 0
			for ti in anim.get_track_count():
				if anim.track_get_path(ti) == NodePath("") or not scene.has_node(anim.track_get_path(ti)):
					unresolved += 1
			print("ANIM %s length=%.3f loop=%d tracks=%d unresolved=%d" % [
				anim_name, anim.length, anim.loop_mode, anim.get_track_count(), unresolved
			])

	print("== MODIFIERS")
	for n in (scene.find_children("*", "SkeletonModifier3D", true, false)
			+ scene.find_children("*", "ModifierBoneTarget3D", true, false)):
		var node := n as Node
		if node.get_script() != null or node.get_class() in ["LookAtModifier3D", "SpringBoneSimulator3D"]:
			print("MODIFIER %s class=%s" % [scene.get_path_to(node), node.get_class()])

	scene.queue_free()
	await process_frame
	quit(0)


func _print_tree(node: Node, depth: int, max_depth: int) -> void:
	print("%s%s (%s)" % ["  ".repeat(depth), node.name, node.get_class()])
	if depth >= max_depth:
		return
	for child in node.get_children():
		_print_tree(child, depth + 1, max_depth)
