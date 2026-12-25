extends SceneTree

## Headless verification for the runtime-only depth-order diagnostic overlay.
## It proves each mode swaps only per-surface material overrides, leaves all
## authored resources/geometry/LOD/visibility data untouched, restores the
## original materials in mode 6, and keeps the touch overlay's original control
## zones working while ignoring the diagnostic bar.

const CLOTH_MATERIAL_PATH := "res://assets/Rosalie_Blackwood/materials/Cloth_Material.tres"
const CELL_SHADER_PATH := "res://assets/Rosalie_Blackwood/shaders/cell_shader.gdshader"
const OUTLINE_SHADER_PATH := "res://assets/Rosalie_Blackwood/shaders/outline_shader.gdshader"

var _checks: int = 0
var _failures: Array[String] = []


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if condition:
		print("  [PASS] ", label)
	else:
		_failures.append(label)
		print("  [FAIL] ", label)


func _gather_meshes(root: Node) -> Array[MeshInstance3D]:
	var result: Array[MeshInstance3D] = []
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		for child in node.get_children():
			stack.append(child)
		if node is MeshInstance3D:
			result.append(node as MeshInstance3D)
	return result


func _surface_total(meshes: Array[MeshInstance3D]) -> int:
	var total := 0
	for mesh_instance in meshes:
		if mesh_instance.mesh != null:
			total += mesh_instance.mesh.get_surface_count()
	return total


func _geometry_snapshot(meshes: Array[MeshInstance3D]) -> Array:
	var snapshot: Array = []
	for mesh_instance in meshes:
		snapshot.append({
			"node_id": mesh_instance.get_instance_id(),
			"mesh_id": mesh_instance.mesh.get_instance_id() if mesh_instance.mesh != null else 0,
			"surfaces": mesh_instance.mesh.get_surface_count() if mesh_instance.mesh != null else 0,
			"transform": mesh_instance.transform,
			"global_transform": mesh_instance.global_transform,
			"visible": mesh_instance.visible,
			"visibility_range_begin": mesh_instance.visibility_range_begin,
			"visibility_range_end": mesh_instance.visibility_range_end,
			"visibility_range_begin_margin": mesh_instance.visibility_range_begin_margin,
			"visibility_range_end_margin": mesh_instance.visibility_range_end_margin,
			"skeleton": str(mesh_instance.skeleton),
			"skin_id": mesh_instance.skin.get_instance_id() if mesh_instance.skin != null else 0,
		})
	return snapshot


func _override_counts(meshes: Array[MeshInstance3D]) -> Dictionary:
	var total := 0
	var overrides := 0
	var standard := 0
	var shaders := 0
	var outlines := 0
	var opaque_standard := 0
	var null_next_pass := 0
	for mesh_instance in meshes:
		if mesh_instance.mesh == null:
			continue
		for surface_index in mesh_instance.mesh.get_surface_count():
			total += 1
			var material := mesh_instance.get_surface_override_material(surface_index)
			if material == null:
				continue
			overrides += 1
			if material.next_pass == null:
				null_next_pass += 1
			else:
				outlines += 1
			if material is StandardMaterial3D:
				standard += 1
				var standard_material := material as StandardMaterial3D
				if standard_material.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED:
					opaque_standard += 1
			elif material is ShaderMaterial:
				shaders += 1
	return {
		"total": total,
		"overrides": overrides,
		"standard": standard,
		"shaders": shaders,
		"outlines": outlines,
		"opaque_standard": opaque_standard,
		"null_next_pass": null_next_pass,
	}


func _code_lines(code: String, needle: String) -> bool:
	for line in code.split("\n"):
		if line.strip_edges().contains(needle):
			return true
	return false


func _initialize() -> void:
	print("Render depth diagnostic smoke verification")
	_check(ResourceLoader.exists("res://scripts/android_render_diagnostic.gd"), "diagnostic script exists")
	var packed: PackedScene = load("res://scenes/android_baseline.tscn") as PackedScene
	_check(packed != null, "baseline wrapper scene loads with diagnostic layer")
	if packed == null:
		_finish()
		return
	var baseline: Node = packed.instantiate()
	get_root().add_child(baseline)
	await process_frame
	await process_frame

	var demo := baseline.get_node_or_null("Demo")
	var diagnostic := baseline.get_node_or_null("DiagnosticLayer/DiagnosticOverlay") as Control
	var touch_overlay := baseline.get_node_or_null("TouchLayer/TouchOverlay") as Control
	_check(demo != null, "original demo scene remains instanced unchanged")
	_check(diagnostic != null, "runtime-only diagnostic overlay exists")
	_check(touch_overlay != null, "original additive touch overlay exists")
	if diagnostic == null or touch_overlay == null or demo == null:
		_finish()
		return

	var meshes := _gather_meshes(demo)
	var total_surfaces := _surface_total(meshes)
	var snapshot := _geometry_snapshot(meshes)
	_check(meshes.size() == 30, "30 original MeshInstance3D nodes are present (got %d)" % meshes.size())
	_check(total_surfaces == 41, "41 original character surfaces are present (got %d)" % total_surfaces)
	_check(int(diagnostic.call("get_mode_count")) == 7, "seven ordered diagnostic modes are available")
	_check(int(diagnostic.call("get_mode_index")) == 0, "diagnostic starts in mode 0")
	_check(StringName(diagnostic.call("get_mode_id")) == &"standard_opaque", "mode 0 id is standard_opaque")

	# Mode 0, the requested first test: fully opaque StandardMaterial3D with
	# all custom shaders and outline next passes disabled.
	var initial := _override_counts(meshes)
	_check(initial["overrides"] == total_surfaces, "mode 0 overrides every surface (%d)" % initial["overrides"])
	_check(initial["standard"] == total_surfaces, "mode 0 uses StandardMaterial3D on every surface")
	_check(initial["opaque_standard"] == total_surfaces, "mode 0 StandardMaterial3D is fully opaque")
	_check(initial["shaders"] == 0, "mode 0 has no custom ShaderMaterial base")
	_check(initial["outlines"] == 0 and initial["null_next_pass"] == total_surfaces, "mode 0 disables every outline next_pass")
	var std_depth_ok := true
	var std_double_sided := true
	var std_depth_testing := true
	for mesh_instance in meshes:
		for surface_index in mesh_instance.mesh.get_surface_count():
			var standard_material := mesh_instance.get_surface_override_material(surface_index) as StandardMaterial3D
			if standard_material == null:
				std_depth_ok = false
				continue
			if standard_material.depth_draw_mode != BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY:
				std_depth_ok = false
			if standard_material.cull_mode != BaseMaterial3D.CULL_DISABLED:
				std_double_sided = false
			if standard_material.no_depth_test:
				std_depth_testing = false
	_check(std_depth_ok, "mode 0 StandardMaterial3D writes depth via default opaque depth draw")
	_check(std_double_sided, "mode 0 StandardMaterial3D keeps authored double-sided coverage")
	_check(std_depth_testing, "mode 0 StandardMaterial3D has depth testing enabled")

	# Mode 6: restore originals and inspect authored resources/state.
	diagnostic.call("set_mode", 6)
	await process_frame
	var restored := _override_counts(meshes)
	_check(restored["overrides"] == 0, "mode 6 clears all per-surface material overrides")
	var originals: Array = []
	var original_cloth := 0
	var original_outlines := 0
	var original_shader_bases := 0
	var original_alpha_writers := 0
	var original_depth_writers := 0
	var original_outline_ok := true
	var original_cloth_ok := true
	var original_bases_keep_alpha_features := true
	for mesh_instance in meshes:
		for surface_index in mesh_instance.mesh.get_surface_count():
			var material := mesh_instance.get_active_material(surface_index)
			originals.append(material)
			if material is ShaderMaterial:
				original_shader_bases += 1
				var shader_material := material as ShaderMaterial
				var base_code := shader_material.shader.code if shader_material.shader != null else ""
				if _code_lines(base_code, "ALPHA =") or _code_lines(base_code, "ALPHA="):
					original_alpha_writers += 1
				if _code_lines(base_code, "DEPTH =") or _code_lines(base_code, "DEPTH="):
					original_depth_writers += 1
				if shader_material.resource_path == CLOTH_MATERIAL_PATH:
					original_cloth += 1
					if shader_material.shader == null \
							or shader_material.shader.resource_path != CELL_SHADER_PATH \
							or not base_code.contains("cull_back") \
							or not base_code.contains("depth_draw_opaque") \
							or not base_code.contains("depth_prepass_alpha") \
							or not base_code.contains("blend_mix"):
						original_cloth_ok = false
				if shader_material.next_pass is ShaderMaterial:
					original_outlines += 1
					var outline := shader_material.next_pass as ShaderMaterial
					var outline_code := outline.shader.code if outline.shader != null else ""
					if outline.shader == null \
							or outline.shader.resource_path != OUTLINE_SHADER_PATH \
							or not outline_code.contains("cull_front") \
							or not outline_code.contains("depth_draw_never") \
							or _code_lines(outline_code, "ALPHA =") \
							or _code_lines(outline_code, "DEPTH ="):
						original_outline_ok = false
				if shader_material.next_pass == null and shader_material.resource_path != CLOTH_MATERIAL_PATH:
					pass
	_check(original_shader_bases == total_surfaces, "all 41 original base materials are ShaderMaterial (%d)" % original_shader_bases)
	_check(original_cloth == 26, "26 original cloth surfaces use authored Cloth_Material.tres")
	_check(original_cloth_ok, "original cloth keeps cell_shader cull_back + depth_draw_opaque + depth_prepass_alpha")
	_check(original_outlines > 0, "original materials include outline next_pass surfaces (%d)" % original_outlines)
	_check(original_outline_ok, "original outline next_pass is cull_front + depth_draw_never without ALPHA/DEPTH outputs")
	_check(original_alpha_writers == original_shader_bases, "all original base shaders unconditionally write ALPHA (%d)" % original_alpha_writers)
	_check(original_depth_writers == 0, "no original custom shader writes a custom DEPTH output")
	var cell_code: String = (load(CELL_SHADER_PATH) as Shader).code
	var outline_code: String = (load(OUTLINE_SHADER_PATH) as Shader).code
	_check(cell_code.contains("depth_draw_opaque") and cell_code.contains("depth_prepass_alpha") and cell_code.contains("blend_mix"), "original cell_shader mode string preserved")
	_check(cell_code.contains("ALPHA = final_alpha;"), "original cell_shader writes ALPHA unconditionally")
	_check(outline_code.contains("depth_draw_never") and outline_code.contains("cull_front"), "original outline_shader mode string preserved")
	_check(_geometry_snapshot(meshes) == snapshot, "mode 6 leaves geometry, transforms, visibility ranges and LODs untouched")

	# Mode 1: only outline next passes restored on top of opaque StandardMaterial3D.
	diagnostic.call("set_mode", 1)
	await process_frame
	var mode1 := _override_counts(meshes)
	_check(mode1["overrides"] == total_surfaces and mode1["standard"] == total_surfaces, "mode 1 keeps opaque StandardMaterial3D on every surface")
	_check(mode1["opaque_standard"] == total_surfaces, "mode 1 StandardMaterial3D remains fully opaque")
	_check(mode1["shaders"] == 0, "mode 1 does not restore custom base shaders")
	_check(mode1["outlines"] == original_outlines, "mode 1 restores exactly the original outline next_pass count (%d)" % mode1["outlines"])
	var mode1_outline_ok := true
	for mesh_instance in meshes:
		for surface_index in mesh_instance.mesh.get_surface_count():
			var material := mesh_instance.get_surface_override_material(surface_index)
			if material == null:
				mode1_outline_ok = false
				continue
			if material.next_pass != null:
				if not (material.next_pass is ShaderMaterial):
					mode1_outline_ok = false
				elif (material.next_pass as ShaderMaterial).shader == null \
						or (material.next_pass as ShaderMaterial).shader.resource_path != OUTLINE_SHADER_PATH:
					mode1_outline_ok = false
	_check(mode1_outline_ok, "mode 1 outline passes are the original outline_shader")
	_check(_geometry_snapshot(meshes) == snapshot, "mode 1 leaves geometry and visibility untouched")

	# Mode 2: original cell_shader base only, no outline next passes.
	diagnostic.call("set_mode", 2)
	await process_frame
	var mode2 := _override_counts(meshes)
	_check(mode2["overrides"] == total_surfaces and mode2["shaders"] == total_surfaces, "mode 2 restores custom base shaders on every surface")
	_check(mode2["outlines"] == 0 and mode2["null_next_pass"] == total_surfaces, "mode 2 disables all outline next passes")
	var mode2_ok := true
	var mode2_index := 0
	for mesh_instance in meshes:
		for surface_index in mesh_instance.mesh.get_surface_count():
			var material := mesh_instance.get_surface_override_material(surface_index) as ShaderMaterial
			var original := originals[mode2_index] as ShaderMaterial
			mode2_index += 1
			if material == null or original == null or material.shader == null or original.shader == null:
				mode2_ok = false
				continue
			if material.shader.code != original.shader.code:
				mode2_ok = false
			if not (material.shader.code.contains("ALPHA =") and material.shader.code.contains("depth_prepass_alpha")):
				mode2_ok = false
			if is_same(material, original):
				mode2_ok = false
	_check(mode2_ok, "mode 2 uses original cell/Dot shader code with ALPHA writes, as duplicated overrides")
	_check(_geometry_snapshot(meshes) == snapshot, "mode 2 leaves geometry and visibility untouched")

	# Mode 3: original base shader + depth_draw_always, still writing ALPHA, no outline.
	diagnostic.call("set_mode", 3)
	await process_frame
	var mode3 := _override_counts(meshes)
	_check(mode3["overrides"] == total_surfaces and mode3["shaders"] == total_surfaces, "mode 3 uses custom shader bases on every surface")
	_check(mode3["outlines"] == 0 and mode3["null_next_pass"] == total_surfaces, "mode 3 disables all outline next passes")
	var mode3_ok := true
	var mode3_index := 0
	for mesh_instance in meshes:
		for surface_index in mesh_instance.mesh.get_surface_count():
			var material := mesh_instance.get_surface_override_material(surface_index) as ShaderMaterial
			var original := originals[mode3_index] as ShaderMaterial
			mode3_index += 1
			if material == null or material.shader == null or original == null or original.shader == null:
				mode3_ok = false
				continue
			var code := material.shader.code
			var original_code := original.shader.code
			var expected := original_code
			if expected.contains("depth_draw_opaque"):
				expected = expected.replace("depth_draw_opaque", "depth_draw_always")
			else:
				expected = expected.replace("render_mode ", "render_mode depth_draw_always, ")
			if code != expected:
				mode3_ok = false
			if not code.contains("depth_draw_always") or code.contains("depth_draw_opaque"):
				mode3_ok = false
			if not code.contains("ALPHA ="):
				mode3_ok = false
	_check(mode3_ok, "mode 3 changes only depth_draw_opaque to depth_draw_always while keeping ALPHA")
	_check(_geometry_snapshot(meshes) == snapshot, "mode 3 leaves geometry and visibility untouched")

	# Mode 4: derived base shader with ALPHA output removed, no outline.
	diagnostic.call("set_mode", 4)
	await process_frame
	var mode4 := _override_counts(meshes)
	_check(mode4["overrides"] == total_surfaces and mode4["shaders"] == total_surfaces, "mode 4 uses custom shader bases on every surface")
	_check(mode4["outlines"] == 0 and mode4["null_next_pass"] == total_surfaces, "mode 4 disables all outline next passes")
	var mode4_ok := true
	var mode4_index := 0
	for mesh_instance in meshes:
		for surface_index in mesh_instance.mesh.get_surface_count():
			var material := mesh_instance.get_surface_override_material(surface_index) as ShaderMaterial
			var original := originals[mode4_index] as ShaderMaterial
			mode4_index += 1
			if material == null or material.shader == null or original == null or original.shader == null:
				mode4_ok = false
				continue
			var code := material.shader.code
			var original_code := original.shader.code
			if code.contains("ALPHA =") or code.contains("ALPHA=") or code.contains("final_alpha"):
				mode4_ok = false
			if not code.contains("void fragment()") or not code.contains("void light()"):
				mode4_ok = false
			for marker in ["depth_draw_opaque", "blend_mix", "cull_back", "diffuse_toon", "depth_prepass_alpha"]:
				if code.contains(marker) != original_code.contains(marker):
					mode4_ok = false
	_check(mode4_ok, "mode 4 removes only ALPHA/final_alpha lines from derived shaders")
	_check(_geometry_snapshot(meshes) == snapshot, "mode 4 leaves geometry and visibility untouched")

	# Mode 5: derived no-ALPHA base + original outline next passes.
	diagnostic.call("set_mode", 5)
	await process_frame
	var mode5 := _override_counts(meshes)
	_check(mode5["overrides"] == total_surfaces and mode5["shaders"] == total_surfaces, "mode 5 uses derived shader bases on every surface")
	_check(mode5["outlines"] == original_outlines, "mode 5 restores original outline next_pass count (%d)" % mode5["outlines"])
	var mode5_ok := true
	for mesh_instance in meshes:
		for surface_index in mesh_instance.mesh.get_surface_count():
			var material := mesh_instance.get_surface_override_material(surface_index) as ShaderMaterial
			if material == null or material.shader == null:
				mode5_ok = false
				continue
			var code := material.shader.code
			if code.contains("ALPHA =") or code.contains("ALPHA=") or code.contains("final_alpha"):
				mode5_ok = false
			if material.next_pass != null:
				if not (material.next_pass is ShaderMaterial) \
						or (material.next_pass as ShaderMaterial).shader == null \
						or (material.next_pass as ShaderMaterial).shader.resource_path != OUTLINE_SHADER_PATH:
					mode5_ok = false
	_check(mode5_ok, "mode 5 combines no-ALPHA base with original outline_shader next passes")
	_check(_geometry_snapshot(meshes) == snapshot, "mode 5 leaves geometry and visibility untouched")

	# Mode 6 again: original material references come back unchanged.
	diagnostic.call("set_mode", 6)
	await process_frame
	var mode6 := _override_counts(meshes)
	_check(mode6["overrides"] == 0, "mode 6 clears overrides again after all diagnostic modes")
	var restoration_ok := true
	var restore_index := 0
	for mesh_instance in meshes:
		for surface_index in mesh_instance.mesh.get_surface_count():
			var active := mesh_instance.get_active_material(surface_index)
			if not is_same(active, originals[restore_index]):
				restoration_ok = false
			restore_index += 1
	_check(restoration_ok, "mode 6 restores the exact original material resource for every surface")
	_check(_geometry_snapshot(meshes) == snapshot, "all seven diagnostic modes leave geometry, transforms, visibility ranges and LODs untouched")

	# Diagnostic input/touch isolation and chip hit-testing.
	var panel: Rect2 = diagnostic.call("get_panel_rect")
	var chip_rects: Array = diagnostic.call("get_chip_rects")
	_check(chip_rects.size() == 7, "diagnostic UI exposes seven chip targets")
	_check(int(diagnostic.call("_chip_index_at", (chip_rects[4] as Rect2).get_center())) == 4, "chip hit-testing resolves chip 4 center")
	var blocked_regions: Array = touch_overlay.get("blocked_touch_rects")
	_check(blocked_regions.size() == 1 and (blocked_regions[0] as Rect2) == panel, "touch overlay blocks exactly the diagnostic panel rect")
	var panel_touch := InputEventScreenTouch.new()
	panel_touch.index = 7
	panel_touch.position = panel.get_center()
	panel_touch.pressed = true
	touch_overlay.call("_handle_screen_touch", panel_touch)
	_check(not bool(touch_overlay.call("is_gesture_active")), "a touch inside diagnostic panel does not start gameplay gesture")
	var tap := InputEventScreenTouch.new()
	tap.index = 8
	tap.position = (chip_rects[4] as Rect2).get_center()
	tap.pressed = true
	diagnostic.call("_input", tap)
	await process_frame
	_check(int(diagnostic.call("get_mode_index")) == 4, "tapping chip 4 through diagnostic input switches to mode 4")
	diagnostic.call("set_mode", 0)
	await process_frame
	var mode_back := _override_counts(meshes)
	_check(mode_back["overrides"] == total_surfaces and mode_back["opaque_standard"] == total_surfaces, "switching back to mode 0 restores the StandardMaterial3D test")
	_check(_geometry_snapshot(meshes) == snapshot, "round-trip mode switching leaves geometry and visibility untouched")

	print("DIAG SMOKE: modes=7 meshes=%d surfaces=%d original_outlines=%d alpha_writers=%d depth_outputs=%d" % [
		meshes.size(), total_surfaces, original_outlines, original_alpha_writers, original_depth_writers
	])
	baseline.queue_free()
	await process_frame
	_finish()


func _finish() -> void:
	print("DIAG SMOKE: %d checks, %d failures" % [_checks, _failures.size()])
	if _failures.is_empty():
		print("DIAG SMOKE: PASS render_diagnostic")
		quit(0)
	else:
		for failure in _failures:
			print("FAIL: ", failure)
		quit(1)
