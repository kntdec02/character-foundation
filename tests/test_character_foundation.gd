extends SceneTree

## Headless automated verification for the character foundation.
## Run:
##   godot --headless --path . --script res://tests/test_character_foundation.gd
## Covers public typed APIs, runtime behaviour on the real scenes, touch/UI
## isolation and transactional appearance/persistence. Android device/GPU
## performance and visual quality cannot be verified under --headless.

var failures: Array[String] = []
var checks: int = 0

var playground: CharacterPlayground
var player: CharacterController
var world: CharacterPlaygroundWorld
var ui: CharacterPlaygroundUI
var overlay: CharacterPlaygroundDebugOverlay
var rig: CharacterRig
var cam: OrbitCameraRig
var app: AppearanceManager
var perf: PerformanceManager
var driver: CharacterInputDriver
var touch: CharacterTouchControls
var default_config: CharacterMovementConfig
var default_cam_smooth: float = 10.0
var default_cam_min_pitch: float = -20.0
var default_cam_max_pitch: float = 65.0
var _user_save_tracked: bool = false
var _user_save_had_backup: bool = false
var _user_save_backup: String = ""
var _completed_sections: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, label: String) -> bool:
	checks += 1
	if not condition:
		failures.append(label)
		print("  FAIL: ", label)
	return condition


func _check_close(actual: float, expected: float, tolerance: float, label: String) -> bool:
	var ok := absf(actual - expected) <= tolerance
	if not ok:
		label += " [actual %.4f expected %.4f +/- %.4f]" % [actual, expected, tolerance]
	return _check(ok, label)


func _check_vec(actual: Vector3, expected: Vector3, tolerance: float, label: String) -> bool:
	var ok := actual.distance_to(expected) <= tolerance
	if not ok:
		label += " [actual %s expected %s]" % [str(actual), str(expected)]
	return _check(ok, label)


func _expect(result: CharacterCommandResult, status: CharacterCommandResult.Status, reason: StringName, label: String) -> bool:
	if result == null:
		return _check(false, "%s [result was null]" % label)
	var ok := result.status == status
	if reason != &"":
		ok = ok and result.reason == reason
	if not ok:
		label += " [got %s:%s '%s']" % [result.status_name(), String(result.reason), result.message]
	return _check(ok, label)


func _expect_ok(result: CharacterCommandResult, label: String) -> bool:
	return _expect(result, CharacterCommandResult.Status.ACCEPTED, &"", label) or _expect(result, CharacterCommandResult.Status.CLAMPED, &"", label)


func _wait_process(count: int) -> void:
	for i in count:
		await process_frame


func _wait_physics(count: int) -> void:
	for i in count:
		await physics_frame


func _wait_until(predicate: Callable, max_ticks: int) -> bool:
	for i in max_ticks + 1:
		if bool(predicate.call()):
			return true
		if i < max_ticks:
			await physics_frame
	return false


func _guard_frame() -> void:
	# Modifiers are updated by the engine after animation and then rolled back
	# to the base pose at the next advance; sample inside modification_processed.
	await rig.get_guards()[0].modification_processed
	await rig.get_guards()[1].modification_processed


func _guard_frames(count: int) -> void:
	for i in count:
		await _guard_frame()


func _guard_frames_for(target_rig: CharacterRig, count: int) -> void:
	# Use when the rig under test is not the globally active Rosalie (for
	# example Scout while Rosalie is disabled and emits no modifier passes).
	if target_rig == null:
		return
	for i in count:
		for guard in target_rig.get_guards():
			if guard != null and guard.is_inside_tree() and guard.can_process():
				await guard.modification_processed


func _force_guard_eval(dt: float = 1.0) -> void:
	for guard in rig.get_guards():
		guard._process_modification_with_delta(dt)


func _ui_find(node_name: String) -> Node:
	if ui == null or ui.get_root() == null:
		return null
	return ui.get_root().find_child(node_name, true, false)


func _collect_ui_controls(node: Node, out: Array) -> void:
	if node is BaseButton or node is HSlider:
		out.append(node)
	for child in node.get_children():
		_collect_ui_controls(child, out)


func _press_ui(node_name: String, label: String = "") -> bool:
	var button := _ui_find(node_name) as Button
	var extra := label if label != "" else node_name
	var ok := _check(button != null, "UI button '%s' exists (%s)" % [node_name, extra])
	if ok:
		button.emit_signal("pressed")
	return ok


func _set_ui_check(node_name: String, pressed: bool, label: String = "") -> bool:
	var check := _ui_find(node_name) as CheckButton
	var extra := label if label != "" else node_name
	var ok := _check(check != null, "UI check '%s' exists (%s)" % [node_name, extra])
	if ok:
		check.set_pressed_no_signal(pressed)
		check.toggled.emit(pressed)
	return ok


func _set_ui_slider(node_name: String, value: float, label: String = "") -> bool:
	var slider := _ui_find(node_name) as HSlider
	var extra := label if label != "" else node_name
	var ok := _check(slider != null, "UI slider '%s' exists (%s)" % [node_name, extra])
	if ok:
		slider.set_value_no_signal(value)
		slider.value_changed.emit(value)
	return ok


func _select_ui_option_metadata(node_name: String, value: StringName, label: String = "") -> bool:
	var option := _ui_find(node_name) as OptionButton
	var extra := label if label != "" else node_name
	if not _check(option != null, "UI option '%s' exists (%s)" % [node_name, extra]):
		return false
	for i in option.item_count:
		var metadata: Variant = option.get_item_metadata(i)
		if metadata != null and StringName(String(metadata)) == value:
			option.select(i)
			option.item_selected.emit(i)
			return _check(true, "UI option '%s' selects '%s' (%s)" % [node_name, String(value), extra])
	return _check(false, "UI option '%s' contains '%s' (%s)" % [node_name, String(value), extra])


func _track_user_save_once() -> void:
	if _user_save_tracked:
		return
	_user_save_tracked = true
	var path := AppearanceManager.DEFAULT_SAVE_PATH
	_user_save_had_backup = FileAccess.file_exists(path)
	if _user_save_had_backup:
		_user_save_backup = FileAccess.get_file_as_string(path)


func _restore_default_save() -> void:
	if not _user_save_tracked:
		return
	var path := AppearanceManager.DEFAULT_SAVE_PATH
	if _user_save_had_backup:
		var file := FileAccess.open(path, FileAccess.WRITE)
		if file != null:
			file.store_string(_user_save_backup)
			file.close()
	elif FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _reset_player(also_reset_appearance: bool = false) -> void:
	player.Stop()
	player.ApplyMovementConfig(default_config.duplicate(true) as CharacterMovementConfig)
	playground.safe_reset()
	if also_reset_appearance:
		app.ResetAppearance()
	await _wait_physics(8)


func _section(title: String) -> void:
	print("\n[%s]" % title)


func _section_done() -> void:
	_completed_sections += 1


func _push_touch(position: Vector2, index: int, pressed: bool) -> void:
	var ev := InputEventScreenTouch.new()
	ev.position = position
	ev.index = index
	ev.pressed = pressed
	root.push_input(ev, true)


func _push_drag(position: Vector2, index: int, relative: Vector2 = Vector2.ZERO) -> void:
	var ev := InputEventScreenDrag.new()
	ev.position = position
	ev.index = index
	ev.relative = relative
	root.push_input(ev, true)


func _push_mouse_motion(position: Vector2, relative: Vector2, mask: int) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = position
	ev.relative = relative
	ev.button_mask = mask
	root.push_input(ev, true)


func _push_mouse_button(position: Vector2, button_index: MouseButton, pressed: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.position = position
	ev.button_index = button_index
	ev.pressed = pressed
	ev.button_mask = 0
	root.push_input(ev, true)


func _action_log_contains(log_entries: Array, key: String, value: Variant) -> bool:
	for entry in log_entries:
		if entry is Dictionary and (entry as Dictionary).get(key) == value:
			return true
	return false


func _spawn_test_box(body_name: String, center: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = StringName(body_name)
	body.collision_layer = 1
	body.collision_mask = 0
	var shape_node := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape_node.shape = box
	body.add_child(shape_node)
	world.add_child(body)
	body.position = center
	return body


func _free_test_body(body: Node) -> void:
	if body == null:
		return
	world.remove_child(body)
	body.free()


func _run() -> void:
	_check(CharacterCommandResult.accepted(&"ok").status_name() == "accepted", "command result status names")
	_check(CharacterCommandResult.clamped(&"x").status_name() == "clamped", "command result clamped name")
	_check(CharacterCommandResult.blocked(&"x").status_name() == "blocked", "command result blocked name")
	_check(CharacterCommandResult.unsupported(&"x").status_name() == "unsupported", "command result unsupported name")
	var sample := CharacterCommandResult.blocked(&"why", "msg", {"a": 1})
	_check(sample.to_dict().get("reason") == "why" and sample.to_dict().get("context", {}).get("a") == 1, "command result to_dict preserves reason/context")
	_check(not sample.is_ok(), "blocked result is not ok")

	# Isolate tests from any real user save; boot-time auto-load is covered
	# explicitly and the original save is restored during cleanup.
	_track_user_save_once()
	if FileAccess.file_exists(AppearanceManager.DEFAULT_SAVE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(AppearanceManager.DEFAULT_SAVE_PATH))
	var packed := load("res://scenes/character_playground.tscn") as PackedScene
	if not _check(packed != null, "playground scene loads"):
		_finish()
		return
	playground = packed.instantiate() as CharacterPlayground
	root.add_child(playground)
	await _wait_process(2)
	await _wait_physics(12)

	player = playground.get_player()
	world = playground.get_world()
	ui = playground.get_ui()
	overlay = playground.get_debug_overlay()
	if not _check(player != null and world != null and ui != null and overlay != null, "playground nodes resolve"):
		_finish()
		return
	rig = player.get_model_pivot()
	cam = player.get_camera_rig()
	app = player.get_node("Appearance") as AppearanceManager
	perf = player.get_node("Performance") as PerformanceManager
	driver = player.get_node("InputDriver") as CharacterInputDriver
	touch = player.get_node("TouchLayer/TouchControls") as CharacterTouchControls
	default_config = player.movement_config.duplicate(true) as CharacterMovementConfig
	default_cam_smooth = cam.zoom_smooth
	default_cam_min_pitch = cam.min_pitch_degrees
	default_cam_max_pitch = cam.max_pitch_degrees

	await _test_scene()
	await _test_mode5_rendering()
	await _test_movement()
	await _test_camera()
	await _test_input_and_touch()
	await _test_rig()
	await _test_appearance()
	await _test_visibility_controls()
	await _test_performance()
	await _test_ui_and_debug()
	await _test_mobile_panel_gestures()
	await _test_universal_definitions()
	await _test_action_sdk()
	await _test_jump_animation()
	await _test_selector_and_mobile_ux()
	await _test_cleanup_checks()
	if _check(_completed_sections == 16, "all 16 test sections reached their completion sentinel without a runtime abort (%d/16)" % _completed_sections):
		print("SENTINELS: 16/16 test sections reached their completion sentinel.")
	_finish()


func _finish() -> void:
	print("\n======================================================")
	if failures.is_empty():
		print("PASS: %d checks, 0 failures." % checks)
	else:
		print("FAIL: %d checks, %d failures." % [checks, failures.size()])
		for f in failures:
			print("  - ", f)
	print("======================================================")
	quit(0 if failures.is_empty() else 1)


func _test_scene() -> void:
	_section("Scene composition and authored assets")
	_check(app.get_startup_save_status() == "defaults" and app.is_item_visible(&"character") and int(app.get_visibility_summary().get("hidden_leaves", -1)) == 0, "fresh startup with no saved file uses built-in appearance defaults with all parts visible")
	_check(rig != null and cam != null and app != null and perf != null and driver != null and touch != null, "player components resolve")
	_check(rig.get_guards().size() == 2, "two PoseGuard modifiers installed")
	_check(rig.get_skeletons().size() == 2, "two Skeleton3D rigs")
	for sk in rig.get_skeletons():
		_check(sk.get_bone_count() == 141, "skeleton has 141 authored bones")
	_check(rig.get_face_animator() != null, "FaceAnimator preserved")
	_check(rig.get_face_animator().get_morph_shapes().size() == 34, "34 real facial morphs exposed (Basis excluded)")
	var loco := player.get_locomotion()
	_check(loco != null, "locomotion animator exists")
	_check(loco.get_current_animation() == &"Idle", "initial authored Idle clip playing")
	_check(loco.was_legacy_state_machine_removed(), "competing legacy state machine disabled")
	_check(world.get_child_count() >= 32, "playground world built with stations, cover and inspection stage (children=%d)" % world.get_child_count())
	_check(world.get_look_target_node() != null and world.get_sun() != null and world.get_restricted_zone_area() != null, "world landmark nodes exist")
	_check(world.get_fill_light() != null and world.get_environment() != null, "playground fill light and environment exist for improved contrast")
	var env := world.get_environment()
	_check(env != null and env.background_color.v > 0.15 and env.ambient_light_energy > 0.5, "arena background and ambient lighting provide visible contrast")
	var station_summary := world.get_station_summary()
	var station_titles: Array[String] = []
	for station_entry in station_summary:
		station_titles.append(String(station_entry.get("title", "")))
		_check(String(station_entry.get("label_text", "")).length() > 6, "station '%s' has readable signed label" % String(station_entry.get("name", "?")))
	_check(world.get_station_nodes().size() == 6, "six identifiable arena stations exist")
	for required_station in ["MOVEMENT", "SLOPES", "OBSTACLES", "CAMERA", "POSING", "APPEARANCE"]:
		_check(station_titles.has(required_station), "arena station '%s' is labelled" % required_station)
	_check(ProjectSettings.get_setting("rendering/renderer/rendering_method.mobile", "") == "mobile", "Android override uses Mobile/Vulkan renderer setting")
	_check(bool(ProjectSettings.get_setting("rendering/textures/vram_compression/import_etc2_astc", false)), "ETC2/ASTC texture import enabled for mobile")
	_check(world.get_restricted_zone_area().is_in_group(&"restricted_zone"), "restricted zone marked")
	_check(cam.GetCamera() != null and cam.GetCamera().current, "independent current camera")
	_check(ui.get_active_tab() == &"movement", "UI defaults to movement tab")
	_check(ui.is_ui_visible(), "UI visible by default")
	_check(not ui.get_banner_text().is_empty(), "UI result banner populated")
	_check(not overlay.is_debug_enabled(), "debug overlay starts disabled")
	var snap := overlay.get_overlay_snapshot()
	_check(snap.get("enabled") == false and int(snap.get("skeleton_points", -1)) == 0, "disabled overlay emits no debug lines")
	_check(app.get_material_override_count(&"skin") == 0 and app.get_material_override_count(&"hair") == 0, "no tint overrides at start")
	_check(player.is_on_floor(), "player settled on floor")
	# Authored source assets remain the original imported resources.
	var visuals := rig.get_visuals()
	_check(visuals != null and visuals.scene_file_path == "res://scenes/rosalie_blackwood.tscn", "original Rosalie scene instanced intact")
	var hair_mesh := rig.get_primary_skeleton().get_node_or_null("Hair_Highpoly") as MeshInstance3D
	if _check(hair_mesh != null, "Hair_Highpoly mesh present"):
		var authored_hair := hair_mesh.mesh.surface_get_material(0) if hair_mesh.mesh != null else null
		_check(authored_hair != null and authored_hair.resource_path == "res://assets/Rosalie_Blackwood/materials/Hair_Material.tres", "authored hair material untouched")
		var active_hair := hair_mesh.get_active_material(0) as ShaderMaterial
		_check(active_hair != null and active_hair != authored_hair and active_hair.get_meta(&"render_fix", &"") == &"opaque_cell" and active_hair.shader != null and active_hair.shader.resource_path == AppearanceManager.TINT_SHADER_PATH, "hair uses runtime opaque no-ALPHA variant with original authored resource preserved")

	# Phase 2 rendering regression: runtime-only double-sided cloth fix and original assets intact.
	var cloth_state := rig.get_cloth_material_state()
	var cloth_surfaces := rig.get_double_sided_cloth_surface_count()
	_check(cloth_surfaces == 26 and int(cloth_state.get("surfaces", -1)) == 26, "all 26 authored cloth surfaces receive runtime override (actual=%d)" % cloth_surfaces)
	_check(bool(cloth_state.get("double_sided", false)) and String(cloth_state.get("shader_path", "")) == CharacterRig.DOUBLE_SIDED_CLOTH_SHADER_PATH, "cloth state reports derived double-sided shader")
	var derived_shader := load(CharacterRig.DOUBLE_SIDED_CLOTH_SHADER_PATH) as Shader
	_check(derived_shader != null and derived_shader.code.contains("cull_disabled"), "derived cloth shader uses cull_disabled")
	var authored_cell := load("res://assets/Rosalie_Blackwood/shaders/cell_shader.gdshader") as Shader
	var authored_outline := load("res://assets/Rosalie_Blackwood/shaders/outline_shader.gdshader") as Shader
	_check(authored_cell != null and authored_cell.code.contains("cull_back"), "authored cell shader still original cull_back")
	_check(authored_outline != null and authored_outline.code.contains("cull_front"), "authored outline shader still original cull_front")
	var authored_cloth_text := FileAccess.get_file_as_string("res://assets/Rosalie_Blackwood/materials/Cloth_Material.tres")
	_check(authored_cloth_text.contains("cell_shader.gdshader") and authored_cloth_text.contains("outline_shader.gdshader"), "authored Cloth_Material.tres resource still references original shaders/pass")
	var cloth_checked := 0
	var cloth_overrides_ok := true
	var cloth_params_ok := true
	var non_cloth_forced := 0
	for candidate in visuals.find_children("*", "MeshInstance3D", true, false):
		var mi := candidate as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for si in mi.mesh.get_surface_count():
			var source := mi.mesh.surface_get_material(si)
			var active := mi.get_active_material(si)
			var is_cloth := source != null and source.resource_path.ends_with("Cloth_Material.tres")
			if is_cloth:
				cloth_checked += 1
				var override_mat := active as ShaderMaterial
				if override_mat == null or override_mat == source or override_mat.shader != derived_shader or override_mat.get_meta(&"render_fix", "") != &"double_sided_cloth" or override_mat.next_pass == null or override_mat.get_shader_parameter("albedo_texture") == null:
					cloth_overrides_ok = false
				if source is ShaderMaterial and override_mat != null:
					if override_mat.render_priority != (source as ShaderMaterial).render_priority:
						cloth_params_ok = false
					for prop in (source as ShaderMaterial).get_property_list():
						var pname := String(prop.get("name", ""))
						if not pname.begins_with("shader_parameter/"):
							continue
						var key := pname.trim_prefix("shader_parameter/")
						var src_val: Variant = (source as ShaderMaterial).get_shader_parameter(key)
						if src_val != null and override_mat.get_shader_parameter(key) != src_val:
							cloth_params_ok = false
			elif active != source and active is ShaderMaterial and (active as ShaderMaterial).shader == derived_shader:
				non_cloth_forced += 1
	_check(cloth_checked == 26, "probe found 26 cloth surfaces across both LODs (actual=%d)" % cloth_checked)
	_check(cloth_overrides_ok, "every cloth surface override is derived, double-sided, textured and keeps outline next_pass")
	_check(cloth_params_ok, "cloth overrides copy shader parameters and render priority")
	_check(non_cloth_forced == 0, "non-cloth surfaces are not blindly forced two-sided")
	_section_done()


func _shader_has_alpha_write(shader: Shader) -> bool:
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


func _capture_character_material_ids(visuals: Node) -> Dictionary:
	var ids: Dictionary = {}
	if visuals == null:
		return ids
	for node in visuals.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for surface_index in mi.mesh.get_surface_count():
			var active := mi.get_active_material(surface_index) as Material
			if active != null and active.has_meta(&"render_fix") and active.get_meta(&"render_fix") != &"surface_discard":
				ids["%s:%d" % [String(mi.name), surface_index]] = active.get_instance_id()
	return ids


func _material_ids_equal(a: Dictionary, b: Dictionary) -> bool:
	if a.size() != b.size():
		return false
	for key in a:
		if int(b.get(key, -1)) != int(a[key]):
			return false
	return true


func _test_mode5_rendering() -> void:
	_section("Mode 5 opaque/transparent material fix, outlines and runtime stability")
	var manager := rig.get_material_manager()
	if not _check(manager != null, "CharacterMaterialManager available on rig"):
		_section_done()
		return
	var audit := manager.get_render_audit()
	_check(int(audit.get("surfaces", 0)) == 41, "render audit covers all 41 authored character shader surfaces")
	_check(int(audit.get("opaque_surfaces", 0)) == 37 and int(audit.get("transparent_surfaces", 0)) == 4, "37 opaque surfaces and 4 genuinely transparent eye surfaces classified")
	_check(int(audit.get("cloth_surfaces", 0)) == 26 and int(audit.get("dot_surfaces", 0)) == 2, "all 26 cloth surfaces double-sided and 2 dot surfaces handled")
	_check(int(audit.get("outline_next_passes", 0)) == 31, "all 31 authored outline next-pass entries preserved")
	_check(int(audit.get("opaque_alpha_writers", -1)) == 0, "no opaque variant writes ALPHA (Mode 5 depth-ordering fix)")
	_check(int(audit.get("transparent_alpha_writers", -1)) == 4, "all 4 transparent eye surfaces still write ALPHA")
	var transparent_materials: Array = audit.get("transparent_materials", []) as Array
	_check(transparent_materials.size() == 2 and transparent_materials.has("Eye_Shadow_Material.tres") and transparent_materials.has("Iris_Higlights_Material.tres"), "transparent materials are exactly authored eye shadow and eye glare")
	_check(bool(audit.get("authored_materials_untouched", false)), "runtime overrides report authored materials untouched")
	_check(int(audit.get("concealed_surfaces", -1)) == 0, "no surfaces concealed in default state")

	var authored_cell_shader := load(CharacterMaterialManager.AUTHORED_CELL_SHADER_PATH) as Shader
	var opaque_cell_shader := load(CharacterMaterialManager.OPAQUE_CELL_SHADER_PATH) as Shader
	var cloth_shader := load(CharacterMaterialManager.DOUBLE_SIDED_CLOTH_SHADER_PATH) as Shader
	var dot_shader := load(CharacterMaterialManager.OPAQUE_DOT_SHADER_PATH) as Shader
	var transparent_shader := load(CharacterMaterialManager.TRANSPARENT_CELL_SHADER_PATH) as Shader
	var discard_shader := load(CharacterMaterialManager.DISCARD_SHADER_PATH) as Shader
	_check(authored_cell_shader != null and _shader_has_alpha_write(authored_cell_shader), "authored cell shader reference still contains authored ALPHA output")
	_check(opaque_cell_shader != null and not _shader_has_alpha_write(opaque_cell_shader) and opaque_cell_shader.code.contains("ALBEDO = final_albedo") and opaque_cell_shader.code.contains("EMISSION") and opaque_cell_shader.code.contains("tex_color.rgb * albedo_color"), "opaque cell variant removes ALPHA while preserving cel shading, rim emission and tint multiply")
	_check(cloth_shader != null and not _shader_has_alpha_write(cloth_shader) and cloth_shader.code.contains("cull_disabled") and cloth_shader.code.contains("ALBEDO = final_albedo"), "cloth variant removes ALPHA, keeps cull_disabled and cel shading")
	_check(dot_shader != null and not _shader_has_alpha_write(dot_shader) and dot_shader.code.contains("diffuse_toon") and dot_shader.code.contains("specular_toon"), "dot variant removes ALPHA and keeps toon shading")
	_check(transparent_shader != null and _shader_has_alpha_write(transparent_shader) and transparent_shader.code.contains("ALPHA = final_alpha") and transparent_shader.code.contains("ALBEDO = final_albedo"), "transparent eye variant intentionally keeps authored ALPHA blending and cel shading")
	_check(discard_shader != null and not _shader_has_alpha_write(discard_shader) and discard_shader.code.contains("discard") and discard_shader.code.contains("depth_draw_never") and discard_shader.code.contains("shadows_disabled"), "surface concealment shader discards fragments with no depth or shadow writes")

	var visuals := rig.get_visuals()
	var surface_issues: Array[String] = []
	var surface_count := 0
	var outline_count := 0
	var transparent_count := 0
	var category_counts: Dictionary = {"opaque_cell": 0, "double_sided_cloth": 0, "opaque_dot": 0, "transparent_eye": 0}
	for node in visuals.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for surface_index in mi.mesh.get_surface_count():
			var source := mi.mesh.surface_get_material(surface_index) as ShaderMaterial
			if source == null or source.shader == null:
				continue
			var active := mi.get_active_material(surface_index) as ShaderMaterial
			if active == null or not active.has_meta(&"render_fix"):
				continue
			var meta := StringName(active.get_meta(&"render_fix", &""))
			if meta == &"surface_discard":
				continue
			surface_count += 1
			var tag := "%s[%d]" % [String(mi.name), surface_index]
			if active == source:
				surface_issues.append("%s active is authored source" % tag)
			if active.shader == null or active.shader == source.shader:
				surface_issues.append("%s did not use derived shader" % tag)
			if active.next_pass != source.next_pass:
				surface_issues.append("%s next_pass not preserved" % tag)
			if source.next_pass != null:
				outline_count += 1
			var authored_file := source.resource_path.get_file()
			var stored_authored := String(active.get_meta(&"authored_material", ""))
			if source.resource_path != "" and stored_authored != source.resource_path:
				surface_issues.append("%s authored path meta mismatch" % tag)
			if not category_counts.has(String(meta)):
				surface_issues.append("%s unknown category %s" % [tag, String(meta)])
				continue
			category_counts[String(meta)] = int(category_counts[String(meta)]) + 1
			match meta:
				&"opaque_cell":
					if active.shader != opaque_cell_shader or _shader_has_alpha_write(active.shader):
						surface_issues.append("%s opaque shader mismatch" % tag)
					if active.get_shader_parameter("albedo_texture") != source.get_shader_parameter("albedo_texture"):
						surface_issues.append("%s albedo texture not preserved" % tag)
					if active.get_shader_parameter("albedo_saturation") != source.get_shader_parameter("albedo_saturation"):
						surface_issues.append("%s saturation not preserved" % tag)
					if active.get_shader_parameter("emission_color") != source.get_shader_parameter("emission_color"):
						surface_issues.append("%s rim emission parameters not copied" % tag)
				&"double_sided_cloth":
					if active.shader != cloth_shader or _shader_has_alpha_write(active.shader):
						surface_issues.append("%s cloth shader mismatch" % tag)
					if not CharacterMaterialManager.CLOTH_MATERIAL_FILES.has(authored_file):
						surface_issues.append("%s unexpected cloth source %s" % [tag, authored_file])
					if active.get_shader_parameter("albedo_texture") != source.get_shader_parameter("albedo_texture"):
						surface_issues.append("%s cloth texture not preserved" % tag)
				&"opaque_dot":
					if active.shader != dot_shader or _shader_has_alpha_write(active.shader):
						surface_issues.append("%s dot shader mismatch" % tag)
					if active.get_shader_parameter("shadow_color") != source.get_shader_parameter("shadow_color"):
						surface_issues.append("%s dot toon parameter not preserved" % tag)
				&"transparent_eye":
					transparent_count += 1
					if active.shader != transparent_shader or not _shader_has_alpha_write(active.shader):
						surface_issues.append("%s transparent shader mismatch" % tag)
					if not CharacterMaterialManager.TRANSPARENT_MATERIAL_FILES.has(authored_file):
						surface_issues.append("%s unexpected transparent source %s" % [tag, authored_file])
					if active.get_shader_parameter("albedo_texture") != source.get_shader_parameter("albedo_texture"):
						surface_issues.append("%s eye texture not preserved" % tag)
					if authored_file == "Eye_Shadow_Material.tres" and not is_equal_approx(float(active.get_shader_parameter("alpha")), float(source.get_shader_parameter("alpha"))):
						surface_issues.append("%s eye shadow alpha changed" % tag)
					if authored_file == "Iris_Higlights_Material.tres":
						var glare_texture := source.get_shader_parameter("albedo_texture") as Texture2D
						if glare_texture == null or not glare_texture.resource_path.contains("Eye_Glare"):
							surface_issues.append("%s glare texture missing" % tag)
	_check(surface_count == 41, "runtime audit walked all 41 derived surfaces with render_fix metadata")
	_check(_capture_character_material_ids(visuals).size() == 41, "all 41 managed surface overrides are discoverable on meshes")
	_check(outline_count == 31 and transparent_count == 4, "walked outline count 31 and transparent eye count 4 match audit")
	_check(int(category_counts.get("double_sided_cloth", 0)) == 26 and int(category_counts.get("opaque_dot", 0)) == 2 and int(category_counts.get("opaque_cell", 0)) == 9, "per-surface categories match audited authored assets (cloth 26, dot 2, opaque cell 9)")
	_check(surface_issues.is_empty(), "all derived surface variants preserve source parameters, outlines and shader category (%s)" % ", ".join(surface_issues.slice(0, 4)))

	# Colour tinting must update cached materials without replacing the render fix.
	var body_hi := visuals.find_child("Body_Highpoly", true, false) as MeshInstance3D
	var hair_hi := visuals.find_child("Hair_Highpoly", true, false) as MeshInstance3D
	var cloth_hi := visuals.find_child("Cloth_Highpoly", true, false) as MeshInstance3D
	if not _check(body_hi != null and hair_hi != null and cloth_hi != null, "body, hair and cloth meshes available for override stability checks"):
		_section_done()
		return
	var body_override := body_hi.get_surface_override_material(0) as ShaderMaterial
	var hair_override := hair_hi.get_surface_override_material(0) as ShaderMaterial
	var cloth_override := cloth_hi.get_surface_override_material(0) as ShaderMaterial
	var iris_override := body_hi.get_surface_override_material(4) as ShaderMaterial
	var eye_shadow_override := body_hi.get_surface_override_material(3) as ShaderMaterial
	var authored_hair := hair_hi.mesh.surface_get_material(0) as ShaderMaterial
	var authored_hair_color: Variant = authored_hair.get_shader_parameter("albedo_color")
	var eye_shadow_color: Variant = eye_shadow_override.get_shader_parameter("albedo_color")
	var initial_ids := _capture_character_material_ids(visuals)
	_check(body_override != null and hair_override != null and cloth_override != null and iris_override != null and eye_shadow_override != null, "cached overrides exist for body skin, hair, cloth, iris and eye shadow")
	_check((body_override.get_shader_parameter("albedo_color") as Color).is_equal_approx(Color.WHITE) and (hair_override.get_shader_parameter("albedo_color") as Color).is_equal_approx(Color.WHITE), "default tints are neutral white on opaque skin and hair overrides")
	var skin_tint := Color(0.86, 0.68, 0.60, 1.0)
	var hair_tint := Color(0.72, 0.48, 0.90, 1.0)
	var eye_tint := Color(0.45, 0.75, 0.95, 1.0)
	_expect(app.SetColor(&"skin", skin_tint), CharacterCommandResult.Status.ACCEPTED, &"color_set", "skin tint applies through MaterialManager")
	_expect(app.SetColor(&"hair", hair_tint), CharacterCommandResult.Status.ACCEPTED, &"color_set", "hair tint applies through MaterialManager")
	_expect(app.SetColor(&"eyes", eye_tint), CharacterCommandResult.Status.ACCEPTED, &"color_set", "eye tint applies to opaque iris through MaterialManager")
	_check(body_hi.get_surface_override_material(0) == body_override and (body_override.get_shader_parameter("albedo_color") as Color).is_equal_approx(Color(skin_tint.r, skin_tint.g, skin_tint.b, 1.0)), "skin tint updates cached no-ALPHA override in place")
	_check(hair_hi.get_surface_override_material(0) == hair_override and (hair_override.get_shader_parameter("albedo_color") as Color).is_equal_approx(Color(hair_tint.r, hair_tint.g, hair_tint.b, 1.0)), "hair tint updates cached no-ALPHA override in place")
	_check(body_hi.get_surface_override_material(4) == iris_override and (iris_override.get_shader_parameter("albedo_color") as Color).is_equal_approx(Color(eye_tint.r, eye_tint.g, eye_tint.b, 1.0)), "iris tint updates opaque iris override")
	_check(cloth_hi.get_surface_override_material(0) == cloth_override and body_hi.get_surface_override_material(3) == eye_shadow_override, "tinting does not replace cloth or transparent eye materials")
	_check(authored_hair.get_shader_parameter("albedo_color") == authored_hair_color and eye_shadow_override.get_shader_parameter("albedo_color") == eye_shadow_color, "authored hair and transparent eye parameters are untouched by opaque tints")
	_check(_material_ids_equal(initial_ids, _capture_character_material_ids(visuals)), "tinting reuses all 41 cached material instances (no per-change duplication)")

	# Rendering fix survives movement, animation, camera orbit/zoom and customization.
	_expect(app.ResetAppearance(), CharacterCommandResult.Status.ACCEPTED, &"state_valid", "reset appearance before stability run")
	await _guard_frames(1)
	_reset_player()
	_expect(player.Move(Vector3(0, 0, 1), 1.6), CharacterCommandResult.Status.ACCEPTED, &"move", "movement starts for render stability check")
	await _wait_physics(5)
	_expect(cam.Orbit(Vector2(35.0, 4.0)), CharacterCommandResult.Status.ACCEPTED, &"orbited", "camera orbit side view during render stability check")
	_expect(cam.Orbit(Vector2(90.0, -32.0)), CharacterCommandResult.Status.ACCEPTED, &"orbited", "camera lowered view during render stability check")
	_expect(cam.Orbit(Vector2(55.0, 28.0)), CharacterCommandResult.Status.ACCEPTED, &"orbited", "camera elevated view during render stability check")
	_expect(cam.Zoom(-0.4), CharacterCommandResult.Status.ACCEPTED, &"distance_set", "camera zoom during render stability check")
	_expect(app.SetBodyParameter(&"height", 1.04), CharacterCommandResult.Status.ACCEPTED, &"parameter_set", "body customization during render stability check")
	_expect(app.SetBodyParameter(&"morph:Mounth_Smile", 0.6), CharacterCommandResult.Status.ACCEPTED, &"morph_set", "facial morph customization during render stability check")
	_expect(app.SetColor(&"hair", hair_tint), CharacterCommandResult.Status.ACCEPTED, &"color_set", "hair tint during render stability check")
	await _wait_physics(3)
	await _guard_frames(2)
	player.Stop()
	_check(_material_ids_equal(initial_ids, _capture_character_material_ids(visuals)), "all 41 render-fix material instances survive movement, camera views and customization")
	var audit_after := manager.get_render_audit()
	_check(int(audit_after.get("opaque_alpha_writers", -1)) == 0 and int(audit_after.get("transparent_alpha_writers", -1)) == 4 and int(audit_after.get("outline_next_passes", 0)) == 31 and int(audit_after.get("surfaces", 0)) == 41, "render audit invariants hold after runtime movement/customization")
	var loco := player.get_locomotion()
	_check(loco != null and loco.get_current_animation() != &"", "locomotion animation still active after render stability run")
	for skeleton in rig.get_skeletons():
		_check(skeleton.get_bone_count() == 141, "skeleton bone count remains 141 after movement/camera/customization")
	_check(rig.get_face_animator() != null and rig.get_face_animator().get_morph_shapes().size() == 34, "all 34 facial morphs remain available after render changes")
	_reset_player(true)
	cam.ResetCamera()
	await _wait_process(1)
	await _guard_frames(2)
	_section_done()


func _test_movement() -> void:
	_section("Movement, jump, dash, MoveTo, obstacles and capability flags")
	await _reset_player()
	var start := player.global_position
	_expect(player.Move(Vector3(INF, 0, 0), 1.4), CharacterCommandResult.Status.BLOCKED, &"invalid_direction", "Move rejects non-finite direction")
	_expect(player.Move(Vector3(1, 0, 0), NAN), CharacterCommandResult.Status.BLOCKED, &"invalid_speed", "Move rejects NaN speed")
	_expect(player.Move(Vector3(1, 0, 0), -0.5), CharacterCommandResult.Status.BLOCKED, &"invalid_speed", "Move rejects negative speed")
	_expect(player.Move(Vector3(0, 0, 1)), CharacterCommandResult.Status.ACCEPTED, &"move", "Move default speed sentinel accepted")
	player.Stop()
	_expect(player.Move(Vector3(0, 5, 0), 1.4), CharacterCommandResult.Status.BLOCKED, &"invalid_direction", "Move rejects vertical-only direction")
	_expect(player.Face(Vector3(0, 0, 0)), CharacterCommandResult.Status.BLOCKED, &"invalid_direction", "Face rejects zero vector")
	_expect(player.Face(Vector3(NAN, 0, 1)), CharacterCommandResult.Status.BLOCKED, &"invalid_direction", "Face rejects NaN")
	_expect(player.MoveTo(Vector3(NAN, 0, 0)), CharacterCommandResult.Status.BLOCKED, &"invalid_target", "MoveTo rejects NaN target")
	_expect(player.MoveTo(Vector3(0, 0, 1), INF), CharacterCommandResult.Status.BLOCKED, &"invalid_speed", "MoveTo rejects infinite speed")
	_expect(player.Dash(Vector3(INF, 0, 0)), CharacterCommandResult.Status.BLOCKED, &"invalid_direction", "Dash rejects non-finite direction")
	_expect(player.TeleportTo(Vector3(NAN, 0, 0)), CharacterCommandResult.Status.BLOCKED, &"invalid_target", "Teleport rejects NaN")
	_expect(player.TeleportTo(Vector3.ZERO, INF), CharacterCommandResult.Status.BLOCKED, &"invalid_yaw", "Teleport rejects infinite yaw")
	_check(player.get_rejected_results().size() >= 10, "rejected results recorded for debug UI")

	# Speed clamp and walk/run state.
	var move_res := player.Move(Vector3(0, 0, 1), 99.0)
	_expect(move_res, CharacterCommandResult.Status.CLAMPED, &"speed_limited", "Move clamps speed to run speed")
	await _wait_physics(14)
	_check(player.global_position.z > start.z + 0.2, "accepted movement advances +Z")
	_check(player.get_horizontal_speed() <= default_config.run_speed + 0.2, "horizontal speed respects run speed cap")
	_check(player.get_state_name() == &"moving", "state is moving")
	var anim := player.get_locomotion().get_current_animation()
	_check(anim == &"Walk" or anim == &"Walk_Start", "run fallback uses authored Walk/Walk_Start clip (got %s)" % String(anim))
	var in_walk := await _wait_until(func() -> bool: return player.get_locomotion().get_current_animation() == &"Walk" and player.get_locomotion().get_cycle_speed_scale() > 1.5, 60)
	_check(in_walk, "Walk_Start blends into Walk with faster cycle scale while holding run intent")
	_check(player.get_locomotion().get_cycle_speed_scale() > 1.5, "run fallback increases Walk playback rate (%.2fx)" % player.get_locomotion().get_cycle_speed_scale())
	_check(rig.GetJointViolations().is_empty(), "Rosalie Walk cycle stays inside configured anatomical guardrails")
	_check(player.get_locomotion().has_authored_run_clip() == false and player.get_locomotion().has_authored_jump_clip() == false, "missing run/jump clips reported honestly")
	_expect(player.Stop(), CharacterCommandResult.Status.ACCEPTED, &"stopped", "Stop clears movement intent")
	var stopped := await _wait_until(func() -> bool: return player.get_horizontal_speed() < 0.05 and player.get_locomotion().get_current_animation() == &"Idle", 90)
	_check(stopped, "character stops and returns to Idle")
	_check(player.get_state_name() == &"idle", "idle state after stop")

	# Throttle clamp.
	_expect(player.Move(Vector3(3, 0, 0), 1.4), CharacterCommandResult.Status.CLAMPED, &"direction_clamped", "Move clamps direction magnitude to 1")
	player.Stop()
	await _wait_physics(8)

	# Camera-relative conversion and actual movement.
	await _reset_player()
	cam.SetYawDegrees(90.0)
	var rel := driver._camera_relative_direction(Vector2(0, -1))
	_check_vec(rel, Vector3(1, 0, 0), 0.01, "forward input maps to camera forward at yaw 90")
	_expect(player.Move(rel, 1.4), CharacterCommandResult.Status.ACCEPTED, &"move", "Move accepts camera-relative direction")
	await _wait_physics(14)
	_check(player.global_position.x > 0.15, "camera-relative forward moves along +X at yaw 90")
	_check(absf(player.global_position.z) < 0.12, "camera-relative forward has no baseline +Z drift")
	player.Stop()
	await _wait_physics(10)

	# Phase 2 regression: verify all four cardinal directions and diagonals at
	# camera yaw 0/90/180/270 against ground-projected forward x up ground truth.
	var mapping_cases := {
		"up": [Vector2(0, -1), "forward"],
		"down": [Vector2(0, 1), "back"],
		"left": [Vector2(-1, 0), "left"],
		"right": [Vector2(1, 0), "right"],
		"up_left": [Vector2(-1, -1), "forward_left"],
		"up_right": [Vector2(1, -1), "forward_right"],
		"down_left": [Vector2(-1, 1), "back_left"],
		"down_right": [Vector2(1, 1), "back_right"],
	}
	for yaw_value in [0.0, 90.0, 180.0, 270.0]:
		cam.SetYawDegrees(yaw_value)
		var forward := cam.GetForward()
		forward.y = 0.0
		forward = forward.normalized()
		var expected_right := forward.cross(Vector3.UP).normalized()
		var right := cam.GetRight()
		_check_vec(right, expected_right, 0.001, "yaw %.0f GetRight equals forward x up" % yaw_value)
		for case_name in mapping_cases:
			var stick_input: Vector2 = mapping_cases[case_name][0]
			var expected: Vector3
			match String(mapping_cases[case_name][1]):
				"forward": expected = forward
				"back": expected = -forward
				"left": expected = -right
				"right": expected = right
				"forward_left": expected = (forward - right).normalized()
				"forward_right": expected = (forward + right).normalized()
				"back_left": expected = (-forward - right).normalized()
				"back_right": expected = (-forward + right).normalized()
			var actual_dir := touch.get_movement_direction_for_stick(stick_input)
			_check_vec(actual_dir, expected, 0.001, "yaw %.0f joystick %s maps screen-relative" % [yaw_value, case_name])
	# Actual motion for two cardinal directions at different yaws.
	await _reset_player()
	cam.SetYawDegrees(90.0)
	var right_move := touch.get_movement_direction_for_stick(Vector2(1, 0))
	_expect(player.Move(right_move, 1.4), CharacterCommandResult.Status.ACCEPTED, &"move", "Move accepts yaw 90 screen-right direction")
	await _wait_physics(14)
	_check(player.global_position.z > 0.12 and absf(player.global_position.x) < 0.1, "yaw 90 joystick right moves +Z without +X drift")
	player.Stop()
	await _reset_player()
	cam.SetYawDegrees(180.0)
	var up_move := touch.get_movement_direction_for_stick(Vector2(0, -1))
	_expect(player.Move(up_move, 1.4), CharacterCommandResult.Status.ACCEPTED, &"move", "Move accepts yaw 180 screen-up direction")
	await _wait_physics(14)
	_check(player.global_position.z < -0.12 and absf(player.global_position.x) < 0.1, "yaw 180 joystick up moves -Z without X drift")
	player.Stop()
	await _wait_physics(8)

	# Facing and camera independence.
	await _reset_player()
	_expect(player.Face(Vector3(1, 0, 0)), CharacterCommandResult.Status.ACCEPTED, &"facing_set", "Face sets facing target")
	await _wait_physics(20)
	var facing_yaw := rig.rotation.y
	_check_close(wrapf(rad_to_deg(facing_yaw), -180.0, 180.0), 90.0, 2.0, "visual rig faces +X yaw")
	var cam_before := cam.GetYawDegrees()
	_expect(cam.Orbit(Vector2(95.0, 12.0)), CharacterCommandResult.Status.ACCEPTED, &"orbited", "camera orbit accepted")
	await _wait_physics(4)
	_check_close(cam.GetYawDegrees(), fposmod(cam_before + 95.0, 360.0), 0.01, "camera yaw orbits independently")
	_check_close(rig.rotation.y, facing_yaw, 0.0001, "camera orbit does not rotate idle character")
	_check_close(player.rotation.y, 0.0, 0.0001, "controller root rotation never written by camera")
	for yaw_value in [0.0, 90.0, 180.0, 270.0]:
		cam.SetYawDegrees(yaw_value)
		_expect(cam.Orbit(Vector2(15.0, 4.0)), CharacterCommandResult.Status.ACCEPTED, &"orbited", "orbit accepted at yaw %.0f" % yaw_value)
		await _wait_physics(2)
		_check_close(rig.rotation.y, facing_yaw, 0.0001, "orbiting at yaw %.0f leaves idle character facing unchanged" % yaw_value)
		_check(player.get_horizontal_speed() < 0.05 and player.get_state_name() == &"idle", "orbiting at yaw %.0f leaves character idle/stationary" % yaw_value)

	# Jump, immediate double-jump rejection, airborne fallback, landing.
	await _reset_player()
	_expect(player.Jump(), CharacterCommandResult.Status.ACCEPTED, &"jumped", "Jump launches from floor")
	_expect(player.Jump(), CharacterCommandResult.Status.BLOCKED, &"not_grounded", "immediate second Jump rejected")
	var airborne := await _wait_until(func() -> bool: return not player.is_on_floor() and player.global_position.y > 0.15, 20)
	_check(airborne, "character rises off the floor")
	_check(player.get_locomotion().get_current_animation() == &"Idle", "airborne uses documented Idle fallback")
	var landed := await _wait_until(func() -> bool: return player.is_on_floor() and player.get_state_name() == &"idle", 150)
	_check(landed, "character lands and returns to grounded Idle")
	_check(player.global_position.y < 0.2, "landed near floor height")
	var idle_landing := player.get_last_landing()
	_check(idle_landing.get("kind") == &"normal", "stationary jump lands as normal impact (got %s, reason: %s)" % [String(idle_landing.get("kind", &"")), String(idle_landing.get("reason", ""))])
	_check(idle_landing.get("balance_state") == &"absorbing" or idle_landing.get("balance_state") == &"stable", "normal jump uses stable/absorbing balance, never unstable")
	_check_close(float(idle_landing.get("control_scale", 0.0)), 1.0, 0.001, "normal jump keeps full movement control")
	_check(player.get_locomotion().get_current_animation() == &"Idle", "stationary jump landing remains Idle (no Walk_Start stumble)")
	_check(await _wait_until(func() -> bool: return player.get_balance_controller().get_state_name() == &"stable", 30), "normal landing absorption returns to stable")

	# Repeated jump after a normal landing remains normal and stable.
	var serial_before_repeat := player.get_ground_contact().landing_serial
	_expect(player.Jump(), CharacterCommandResult.Status.ACCEPTED, &"jumped", "second jump after landing accepted")
	var repeated_landed := await _wait_until(func() -> bool: return player.get_ground_contact().landing_serial > serial_before_repeat and player.is_grounded(), 150)
	_check(repeated_landed and player.get_last_landing().get("kind") == &"normal", "repeated ordinary jump lands normally without accumulating stumble state")

	# Walking landing resumes the Walk cycle directly at the measured speed.
	await _reset_player()
	_expect(player.MoveWithGait(Vector3(0, 0, 1), &"walk", 1.0), CharacterCommandResult.Status.ACCEPTED, &"move", "walk gait request accepted")
	await _wait_until(func() -> bool: return player.get_locomotion().get_current_animation() == &"Walk" and player.get_horizontal_speed() > 1.2, 70)
	var walk_serial := player.get_ground_contact().landing_serial
	_expect(player.Jump(), CharacterCommandResult.Status.ACCEPTED, &"jumped", "walking jump accepted")
	var walk_landed := await _wait_until(func() -> bool: return player.get_ground_contact().landing_serial > walk_serial and player.is_grounded(), 120)
	_check(walk_landed, "walking jump lands")
	_check(player.get_locomotion().get_current_animation() == &"Walk", "walking landing resumes Walk immediately instead of slow Walk_Start (got %s)" % String(player.get_locomotion().get_current_animation()))
	_check(player.get_last_landing().get("kind") == &"normal" or player.get_last_landing().get("kind") == &"running", "walking jump has measured normal/running landing class")
	_check(player.get_locomotion().get_cycle_speed_scale() > 1.15, "walking landing cycle rate matches measured walking speed (>1.15x)")

	# Running landing keeps its momentum and run-rate cycle; no forced restart.
	await _reset_player()
	_expect(player.MoveWithGait(Vector3(0, 0, 1), &"run", 1.0), CharacterCommandResult.Status.ACCEPTED, &"move", "run gait request accepted")
	await _wait_until(func() -> bool: return player.get_locomotion().get_current_animation() == &"Walk" and player.get_locomotion().get_cycle_speed_scale() > 1.7, 70)
	var run_serial := player.get_ground_contact().landing_serial
	_expect(player.Jump(), CharacterCommandResult.Status.ACCEPTED, &"jumped", "running jump accepted")
	var run_landed := await _wait_until(func() -> bool: return player.get_ground_contact().landing_serial > run_serial and player.is_grounded(), 120)
	_check(run_landed, "running jump lands")
	_check(player.get_last_landing().get("kind") == &"running", "running jump classifies as running landing (got %s, reason: %s)" % [String(player.get_last_landing().get("kind", &"")), String(player.get_last_landing().get("reason", ""))])
	_check(player.get_locomotion().get_current_animation() == &"Walk", "running landing resumes Walk immediately (no Walk_Start)")
	_check(player.get_locomotion().get_cycle_speed_scale() > 1.8, "running landing cycle rate stays run-scaled (%.2fx)" % player.get_locomotion().get_cycle_speed_scale())
	_check(player.get_horizontal_speed() > default_config.run_speed * 0.85, "running momentum is preserved through landing")
	_check(player.get_gait_name() == &"run", "running landing keeps run gait while intent is held")
	player.Stop()
	await _wait_physics(12)

	# Sprint gait is a public, data-driven speed above run.
	await _reset_player()
	_expect(player.MoveWithGait(Vector3(0, 0, 1), &"sprint", 1.0), CharacterCommandResult.Status.ACCEPTED, &"move", "sprint gait request accepted")
	await _wait_physics(40)
	_check(player.get_gait_name() == &"sprint", "sprint gait reported by controller")
	_check(player.get_horizontal_speed() > default_config.run_speed + 0.5, "sprint exceeds run speed (%.2f m/s)" % player.get_horizontal_speed())
	_check(player.get_locomotion().get_cycle_speed_scale() <= player.get_locomotion().sprint_cycle_speed_scale + 0.001, "sprint fallback stays within sprint cycle cap")
	player.Stop()
	await _wait_physics(8)

	# Invalid gait/throttle validation.
	_expect(player.MoveWithGait(Vector3(0, 0, 1), &"gallop", 1.0), CharacterCommandResult.Status.BLOCKED, &"invalid_gait", "MoveWithGait rejects unknown gait")
	_expect(player.MoveWithGait(Vector3(0, 0, 1), &"walk", NAN), CharacterCommandResult.Status.BLOCKED, &"invalid_throttle", "MoveWithGait rejects NaN throttle")
	_expect(player.MoveWithGait(Vector3(0, 0, 1), &"walk", 0.0), CharacterCommandResult.Status.BLOCKED, &"invalid_throttle", "MoveWithGait rejects zero throttle")
	_expect(player.MoveWithGait(Vector3(0, 0, 1), &"walk", 2.0), CharacterCommandResult.Status.CLAMPED, &"throttle_clamped", "MoveWithGait clamps throttle above 1")
	player.Stop()
	await _wait_physics(4)

	# Hard landing from a measured 2.6 m fall: bounded recovery, never a stumble.
	await _reset_player()
	var fall_serial := player.get_ground_contact().landing_serial
	player.TeleportTo(Vector3(-3.0, 2.6, 6.5), 0.0)
	var hard_landed := await _wait_until(func() -> bool: return player.get_ground_contact().landing_serial > fall_serial and player.is_grounded(), 120)
	_check(hard_landed, "character falls and lands from 2.6 m")
	var hard_info := player.get_last_landing()
	_check(hard_info.get("kind") == &"hard", "2.6 m fall classifies hard from impact speed (got %s, %s)" % [String(hard_info.get("kind", &"")), String(hard_info.get("reason", ""))])
	_check(float(hard_info.get("impact_speed", 0.0)) > default_config.landing_normal_impact, "hard landing impact measured above normal threshold")
	_check(player.get_balance_controller().get_state_name() == &"recovering", "hard landing enters bounded recovering state")
	_check(player.get_balance_controller().get_control_scale() < 1.0 and player.get_balance_controller().get_control_scale() >= default_config.hard_control_scale - 0.001, "hard landing applies configured partial control scale")
	_check(player.get_locomotion().get_current_animation() == &"Idle", "hard landing without intent does not invent a Walk_Start stumble")
	_check(await _wait_until(func() -> bool: return player.get_balance_controller().get_state_name() == &"stable", 40), "hard landing recovery expires normally")
	_check_close(player.get_balance_controller().get_control_scale(), 1.0, 0.001, "control restored after hard landing recovery")

	# Balance classification unit checks: slope is only unstable with measured
	# hard/fast conditions; a normal jump on a steep-ish slope stays stable.
	var balance := CharacterBalanceController.new(default_config)
	var class_normal := balance.evaluate_landing(6.2, 0.0, 0.0)
	_check(class_normal.get("kind") == &"normal" and balance.get_control_scale() == 1.0, "ordinary jump impact is normal with full control")
	var class_slope_normal := balance.evaluate_landing(6.2, 3.2, 30.0)
	_check(class_slope_normal.get("kind") == &"running", "ordinary running jump on a 30 degree slope is not automatically unstable")
	var class_hard_slope := balance.evaluate_landing(8.6, 1.0, 30.0)
	_check(class_hard_slope.get("kind") == &"unstable" and balance.get_state_name() == &"unstable", "hard impact on a steep slope is genuinely unstable")
	_check(balance.get_control_scale() < 0.5, "unstable landing applies configured reduced control")
	var class_extreme := balance.evaluate_landing(15.0, 0.0, 5.0)
	_check(class_extreme.get("kind") == &"unstable", "extreme flat landing impact is unstable")
	var class_soft := balance.evaluate_landing(1.2, 0.0, 0.0)
	_check(class_soft.get("kind") == &"soft" and balance.get_state_name() == &"stable", "gentle contact is soft/stable")
	_check(CharacterBalanceController.new(default_config).evaluate_landing(3.0, 1.4, 0.0).get("kind") == &"normal", "walking-speed low landing is normal, not unstable")
	balance.evaluate_landing(15.0, 0.0, 0.0)
	for i in 80:
		balance.update(1.0 / 60.0, true)
	_check(balance.get_state_name() == &"stable" and balance.get_control_scale() == 1.0 and balance.get_recovery_remaining() <= 0.0001, "balance recovery decays to stable with full control")

	# Dash, active rejection, cooldown, retry.
	await _reset_player()
	var dash_res := player.Dash(Vector3(0, 0, 1))
	_expect(dash_res, CharacterCommandResult.Status.ACCEPTED, &"dash_started", "Dash starts")
	_expect(player.Dash(Vector3(0, 0, 1)), CharacterCommandResult.Status.BLOCKED, &"dash_in_progress", "Dash rejects while active")
	await _wait_physics(8)
	_check(player.global_position.z > 0.3, "dash displaces character quickly")
	await _wait_until(func() -> bool: return not player.is_dashing(), 40)
	_check(player.get_dash_cooldown_remaining() > 0.0, "dash cooldown remains after dash window")
	_expect(player.Dash(Vector3(0, 0, 1)), CharacterCommandResult.Status.BLOCKED, &"dash_cooldown", "Dash rejected during cooldown")
	var dash_ready := await _wait_until(func() -> bool: return player.get_dash_cooldown_remaining() <= 0.001, 100)
	_check(dash_ready, "dash cooldown expires")
	_expect(player.Dash(Vector3(0, 0, 1)), CharacterCommandResult.Status.ACCEPTED, &"dash_started", "Dash available again after cooldown")
	await _wait_physics(25)

	# MoveTo: valid arrival, obstruction, restricted target, height, clamping, cancellation.
	await _reset_player()
	_expect(player.MoveTo(Vector3(0, 0.02, 2.5), 3.2), CharacterCommandResult.Status.ACCEPTED, &"moving_to", "MoveTo accepts local target")
	_check(player.is_move_to_active(), "MoveTo active state set")
	var arrived := await _wait_until(func() -> bool: return not player.is_move_to_active(), 160)
	_check(arrived, "MoveTo finishes")
	_check(player.get_last_move_to_result() != null and player.get_last_move_to_result().reason == &"arrived", "MoveTo reports arrived")
	_check_close(player.global_position.z, 2.5, 0.16, "MoveTo stops within arrival radius")
	player.Stop()
	await _wait_physics(8)

	await _reset_player()
	_expect(player.MoveTo(Vector3(2.75, 0.02, 4.0), 3.2), CharacterCommandResult.Status.BLOCKED, &"path_obstructed", "MoveTo rejects path obstructed by wall")
	_expect(player.MoveTo(Vector3(4.2, 0.02, -2.0), 3.2), CharacterCommandResult.Status.BLOCKED, &"restricted_zone", "MoveTo rejects restricted-zone target")
	_expect(player.MoveTo(Vector3(0, 5.0, 0), 3.2), CharacterCommandResult.Status.BLOCKED, &"target_height_unreachable", "MoveTo rejects excessive height delta")
	var clamped_target := player.MoveTo(Vector3(0, 0.02, 8.0), 3.2)
	_expect(clamped_target, CharacterCommandResult.Status.CLAMPED, &"target_clamped_distance", "MoveTo clamps target to local range")
	_check(player.is_move_to_active(), "clamped MoveTo starts")
	_check_close(player.get_move_to_target().z, default_config.move_to_max_distance, 0.25, "MoveTo target clamped to max distance")
	_expect(player.Stop(), CharacterCommandResult.Status.ACCEPTED, &"stopped", "Stop cancels active MoveTo")
	await _wait_physics(2)
	_check(not player.is_move_to_active(), "MoveTo no longer active after Stop")
	_check(player.get_last_move_to_result() != null and player.get_last_move_to_result().status == CharacterCommandResult.Status.BLOCKED, "MoveTo cancellation result recorded")

	# Wall collision with held movement and dash.
	await _reset_player()
	player.TeleportTo(Vector3(2.75, 0.02, 2.8), 0.0)
	await _wait_physics(5)
	_expect(player.Move(Vector3(0, 0, 1), 3.2), CharacterCommandResult.Status.ACCEPTED, &"move", "Move toward obstacle accepted")
	await _wait_physics(35)
	_check(player.global_position.z > 3.2 and player.global_position.z < 3.76, "wall stops walking character before penetration (z=%.3f)" % player.global_position.z)
	player.Stop()
	await _wait_physics(8)
	player.TeleportTo(Vector3(2.75, 0.02, 2.8), 0.0)
	await _wait_physics(5)
	_expect(player.Dash(Vector3(0, 0, 1)), CharacterCommandResult.Status.ACCEPTED, &"dash_started", "Dash toward wall starts")
	await _wait_physics(28)
	_check(player.global_position.z < 3.76, "dash cannot tunnel through wall (z=%.3f)" % player.global_position.z)
	player.Stop()
	await _wait_physics(8)

	# Continuous held movement and dash into restricted zone.
	await _reset_player()
	player.TeleportTo(Vector3(2.6, 0.02, -2.0), 0.0)
	await _wait_physics(6)
	_expect(player.Move(Vector3(1, 0, 0), 3.2), CharacterCommandResult.Status.ACCEPTED, &"move", "Move near restricted zone accepted")
	await _wait_physics(35)
	_check(player.global_position.x < 3.2, "held movement cannot enter restricted zone (x=%.3f)" % player.global_position.x)
	_expect(player.Move(Vector3(1, 0, 0), 3.2), CharacterCommandResult.Status.BLOCKED, &"restricted_zone", "new Move toward restricted zone blocked")
	player.Stop()
	await _wait_physics(6)
	player.TeleportTo(Vector3(2.6, 0.02, -2.0), 0.0)
	await _wait_physics(5)
	_expect(player.Dash(Vector3(1, 0, 0)), CharacterCommandResult.Status.BLOCKED, &"restricted_zone", "Dash into restricted zone blocked")

	# Ramp/platform traversal (walkable < 45 degrees) and steep slope (> max_slope).
	await _reset_player()
	player.TeleportTo(Vector3(-4.5, 0.75, -1.2), 0.0)
	await _wait_physics(24)
	var on_ramp := await _wait_until(func() -> bool: return player.is_on_floor(), 40)
	_check(on_ramp, "character lands on authored ramp")
	await _wait_physics(4)
	var ramp_y := player.global_position.y
	_check(ramp_y > 0.3 and ramp_y < 0.65, "settled on ramp surface height (y=%.3f)" % ramp_y)
	_expect(player.Move(Vector3(0, 0, 1), 3.0), CharacterCommandResult.Status.ACCEPTED, &"move", "Move up ramp accepted")
	await _wait_physics(24)
	_check(player.is_on_floor(), "character stays grounded on walkable ramp")
	_check(player.global_position.y > ramp_y + 0.06, "character climbs ramp surface (y %.3f -> %.3f)" % [ramp_y, player.global_position.y])
	player.Stop()
	await _wait_physics(8)

	# Add a temporary 55-degree test slope on free floor space.
	var steep_body := StaticBody3D.new()
	steep_body.name = &"TestSteepSlope"
	steep_body.collision_layer = 1
	steep_body.collision_mask = 0
	var steep_shape := CollisionShape3D.new()
	var steep_box := BoxShape3D.new()
	steep_box.size = Vector3(1.8, 0.2, 2.8)
	steep_shape.shape = steep_box
	steep_body.add_child(steep_shape)
	world.add_child(steep_body)
	steep_body.position = Vector3(7.0, 0.65, 4.0)
	steep_body.rotation_degrees = Vector3(-55.0, 0.0, 0.0)
	await _wait_physics(2)
	await _reset_player()
	player.TeleportTo(Vector3(7.0, 0.02, 2.4), 0.0)
	await _wait_physics(8)
	_expect(player.Move(Vector3(0, 0, 1), 3.2), CharacterCommandResult.Status.ACCEPTED, &"move", "Move toward steep slope accepted")
	await _wait_physics(45)
	_check(player.global_position.y < 0.55, "character cannot climb 55-degree slope beyond 45-degree limit (y=%.3f)" % player.global_position.y)
	_check(player.global_position.z < 4.3, "steep slope blocks forward progression (z=%.3f)" % player.global_position.z)
	player.Stop()
	world.remove_child(steep_body)
	steep_body.free()
	await _wait_physics(4)

	# Configurable grounded step-up: three 0.18 m risers (below 0.28 m limit)
	# placed in free floor space. The capsule must climb them without jumping.
	var stair_bodies: Array[StaticBody3D] = []
	var stair_origin := Vector3(-7.0, 0.0, 5.0)
	var stair_rise := 0.18
	var stair_depth := 0.55
	for step_index in 3:
		var step_top := stair_rise * float(step_index + 1)
		var step_center := stair_origin + Vector3(0.0, step_top * 0.5, stair_depth * (float(step_index) + 0.5))
		stair_bodies.append(_spawn_test_box("TestStep%d" % step_index, step_center, Vector3(1.7, step_top, stair_depth)))
	await _wait_physics(3)
	await _reset_player()
	player.TeleportTo(Vector3(stair_origin.x, 0.02, stair_origin.z - 0.75), 0.0)
	await _wait_physics(6)
	var step_count_before := player.get_step_up_count()
	_expect(player.MoveWithGait(Vector3(0, 0, 1), &"walk", 1.0), CharacterCommandResult.Status.ACCEPTED, &"move", "Move toward test stairs accepted")
	var climbed := await _wait_until(func() -> bool: return player.global_position.y > stair_rise * 2.5 + 0.02 and player.is_grounded(), 180)
	_check(climbed, "character climbs 0.18 m steps via grounded step assist (y=%.3f, z=%.3f)" % [player.global_position.y, player.global_position.z])
	_check(player.get_step_up_count() >= step_count_before + 2, "step events counted for climbed risers (%d)" % (player.get_step_up_count() - step_count_before))
	_check(player.get_last_step_height() > stair_rise - 0.03 and player.get_last_step_height() <= default_config.step_height + 0.01, "measured step height is within configured step_height (%.3f)" % player.get_last_step_height())
	player.Stop()
	await _wait_physics(6)

	# With step_height configured to 0 the same riser blocks movement.
	await _reset_player()
	player.TeleportTo(Vector3(stair_origin.x, 0.02, stair_origin.z - 0.75), 0.0)
	await _wait_physics(6)
	var no_step_cfg := default_config.duplicate(true) as CharacterMovementConfig
	no_step_cfg.step_height = 0.0
	_expect(player.ApplyMovementConfig(no_step_cfg), CharacterCommandResult.Status.ACCEPTED, &"config_applied", "step_height=0 config accepted")
	var no_step_count := player.get_step_up_count()
	_expect(player.Move(Vector3(0, 0, 1), 1.4), CharacterCommandResult.Status.ACCEPTED, &"move", "Move toward stairs with stepping disabled accepted")
	await _wait_physics(55)
	_check(player.get_step_up_count() == no_step_count and player.global_position.y < 0.1, "step_height=0 leaves riser blocking movement (y=%.3f)" % player.global_position.y)
	player.Stop()
	await _reset_player()
	for stair_body in stair_bodies:
		_free_test_body(stair_body)
	await _wait_physics(3)

	# Ledge coyote time: Jump accepted shortly after walking off a platform.
	var ledge_body := _spawn_test_box("TestLedge", Vector3(7.0, 0.3, -6.0), Vector3(2.0, 0.6, 2.0))
	await _wait_physics(3)
	await _reset_player()
	player.TeleportTo(Vector3(6.5, 0.62, -6.0), 0.0)
	await _wait_physics(10)
	_check(player.is_on_floor() and player.global_position.y > 0.55, "character stands on test ledge")
	_expect(player.MoveWithGait(Vector3(1, 0, 0), &"run", 1.0), CharacterCommandResult.Status.ACCEPTED, &"move", "Move toward ledge edge accepted")
	var off_ledge := await _wait_until(func() -> bool: return not player.is_on_floor(), 60)
	_check(off_ledge, "character walks off ledge")
	if off_ledge:
		_expect(player.Jump(), CharacterCommandResult.Status.ACCEPTED, &"jumped", "coyote-time Jump accepted just after leaving ledge")
		_check(player.get_physical_snapshot().get("gait") == &"airborne", "coyote jump enters airborne state")
	player.Stop()
	await _wait_until(func() -> bool: return player.is_on_floor(), 150)
	_free_test_body(ledge_body)
	await _reset_player()

	# Wall block must not leave a walking cycle playing while controller is idle.
	await _reset_player()
	player.TeleportTo(Vector3(2.75, 0.02, 2.8), 0.0)
	await _wait_physics(5)
	_expect(player.Move(Vector3(0, 0, 1), 3.2), CharacterCommandResult.Status.ACCEPTED, &"move", "Move into wall for animation desync check accepted")
	await _wait_physics(45)
	_check(player.get_state_name() == &"idle", "blocked controller reports idle at wall")
	_check(player.get_locomotion().get_current_animation() == &"Idle", "blocked controller also shows Idle (got %s)" % String(player.get_locomotion().get_current_animation()))
	player.Stop()
	await _wait_physics(6)

	# Follow target.
	await _reset_player()
	_expect(player.Follow(null), CharacterCommandResult.Status.BLOCKED, &"invalid_target", "Follow rejects null target")
	_expect(player.Follow(world.get_look_target_node(), NAN), CharacterCommandResult.Status.BLOCKED, &"invalid_distance", "Follow rejects NaN stop distance")
	_expect(player.Follow(world.get_look_target_node(), -0.5), CharacterCommandResult.Status.BLOCKED, &"invalid_distance", "Follow rejects negative stop distance")
	var orb := world.get_look_target_node()
	var dist_before := Vector2(player.global_position.x - orb.global_position.x, player.global_position.z - orb.global_position.z).length()
	_expect(player.Follow(orb, 0.8), CharacterCommandResult.Status.ACCEPTED, &"following", "Follow accepts valid target")
	await _wait_physics(35)
	var dist_after := Vector2(player.global_position.x - orb.global_position.x, player.global_position.z - orb.global_position.z).length()
	_check(dist_after < dist_before - 0.2, "Follow moves character toward target")
	_expect(player.Stop(), CharacterCommandResult.Status.ACCEPTED, &"stopped", "Stop clears Follow")
	await _wait_physics(10)
	_check(player.Climb(Vector3(0, 0, 1), 1.0).status == CharacterCommandResult.Status.UNSUPPORTED, "Climb explicitly unsupported")
	_expect(player.Climb(), CharacterCommandResult.Status.UNSUPPORTED, &"climb_not_implemented", "Climb reason stable")

	# Config sanitization and capability flags.
	await _reset_player()
	_expect(player.ApplyMovementConfig(null), CharacterCommandResult.Status.BLOCKED, &"invalid_config", "null movement config rejected")
	var cfg := default_config.duplicate(true) as CharacterMovementConfig
	cfg.walk_speed = NAN
	cfg.run_speed = 0.01
	cfg.sprint_speed = NAN
	cfg.dash_speed = INF
	cfg.terminal_fall_speed = NAN
	cfg.coyote_time = -5.0
	cfg.step_height = INF
	cfg.landing_soft_impact = NAN
	cfg.landing_normal_impact = INF
	cfg.landing_hard_impact = NAN
	cfg.unstable_landing_impact = INF
	cfg.unstable_slope_degrees = NAN
	cfg.unstable_slope_impact = INF
	cfg.unstable_slope_speed = NAN
	cfg.normal_recovery_time = INF
	cfg.hard_recovery_time = NAN
	cfg.unstable_recovery_time = -1.0
	cfg.hard_control_scale = INF
	cfg.unstable_control_scale = NAN
	cfg.move_to_timeout = NAN
	cfg.move_to_max_height_delta = INF
	cfg.follow_stop_distance = 99.0
	cfg.stop_animation_deceleration = NAN
	cfg.max_slope_degrees = INF
	cfg.can_move = false
	cfg.can_jump = false
	cfg.can_dash = false
	cfg.can_move_to = false
	cfg.can_follow = false
	cfg.can_climb = true
	_expect(player.ApplyMovementConfig(cfg), CharacterCommandResult.Status.ACCEPTED, &"config_applied", "ApplyMovementConfig accepts sanitized config")
	var applied := player.movement_config
	_check_close(applied.walk_speed, 1.4, 0.001, "NaN walk_speed falls back")
	_check_close(applied.run_speed, 1.4, 0.001, "too-small run_speed clamped and lifted to walk_speed")
	_check_close(applied.sprint_speed, 4.8, 0.001, "NaN sprint_speed falls back and stays above run_speed")
	_check_close(applied.dash_speed, 7.5, 0.001, "infinite dash_speed falls back")
	_check_close(applied.terminal_fall_speed, 35.0, 0.001, "terminal_fall_speed sanitized")
	_check_close(applied.coyote_time, 0.0, 0.001, "negative coyote_time clamped to zero")
	_check_close(applied.step_height, 0.28, 0.001, "infinite step_height falls back")
	_check_close(applied.landing_soft_impact, 3.0, 0.001, "NaN landing_soft_impact falls back")
	_check_close(applied.landing_normal_impact, 8.5, 0.001, "infinite landing_normal_impact falls back")
	_check_close(applied.landing_hard_impact, 12.0, 0.001, "NaN landing_hard_impact falls back")
	_check_close(applied.unstable_landing_impact, 14.0, 0.001, "infinite unstable_landing_impact falls back")
	_check_close(applied.unstable_slope_degrees, 28.0, 0.001, "NaN unstable_slope_degrees falls back")
	_check_close(applied.unstable_slope_impact, 8.0, 0.001, "infinite unstable_slope_impact falls back")
	_check_close(applied.unstable_slope_speed, 2.5, 0.001, "NaN unstable_slope_speed falls back")
	_check_close(applied.normal_recovery_time, 0.12, 0.001, "infinite normal_recovery_time falls back")
	_check_close(applied.hard_recovery_time, 0.28, 0.001, "NaN hard_recovery_time falls back")
	_check_close(applied.unstable_recovery_time, 0.0, 0.001, "negative unstable_recovery_time clamped to zero")
	_check_close(applied.hard_control_scale, 0.65, 0.001, "infinite hard_control_scale falls back")
	_check_close(applied.unstable_control_scale, 0.35, 0.001, "NaN unstable_control_scale falls back")
	_check_close(applied.move_to_timeout, 12.0, 0.001, "move_to_timeout sanitized")
	_check_close(applied.move_to_max_height_delta, 3.0, 0.001, "move_to_max_height_delta sanitized")
	_check_close(applied.follow_stop_distance, 2.0, 0.001, "follow_stop_distance clamped")
	_check_close(applied.stop_animation_deceleration, 9.0, 0.001, "stop_animation_deceleration sanitized")
	_check_close(applied.max_slope_degrees, 45.0, 0.001, "max_slope_degrees sanitized")
	_expect(player.Move(Vector3(0, 0, 1), 1.4), CharacterCommandResult.Status.UNSUPPORTED, &"movement_disabled", "Move unsupported when disabled")
	_expect(player.Jump(), CharacterCommandResult.Status.UNSUPPORTED, &"jump_disabled", "Jump unsupported when disabled")
	_expect(player.Dash(Vector3(0, 0, 1)), CharacterCommandResult.Status.UNSUPPORTED, &"dash_disabled", "Dash unsupported when disabled")
	_expect(player.MoveTo(Vector3(0, 0, 1)), CharacterCommandResult.Status.UNSUPPORTED, &"move_to_disabled", "MoveTo unsupported when disabled")
	_expect(player.Follow(world.get_look_target_node()), CharacterCommandResult.Status.UNSUPPORTED, &"follow_disabled", "Follow unsupported when disabled")
	_expect(player.Climb(), CharacterCommandResult.Status.UNSUPPORTED, &"climb_not_implemented", "Climb remains unsupported even with flag true")
	# Disabling capabilities cancels active MoveTo.
	_expect(player.ApplyMovementConfig(default_config), CharacterCommandResult.Status.ACCEPTED, &"config_applied", "default config restored")
	_expect(player.MoveTo(Vector3(0, 0.02, 2.0), 2.0), CharacterCommandResult.Status.ACCEPTED, &"moving_to", "MoveTo starts before capability disable")
	await _wait_physics(4)
	cfg = default_config.duplicate(true) as CharacterMovementConfig
	cfg.can_move_to = false
	_expect(player.ApplyMovementConfig(cfg), CharacterCommandResult.Status.ACCEPTED, &"config_applied", "config with MoveTo disabled applied")
	await _wait_physics(2)
	_check(not player.is_move_to_active(), "disabling MoveTo capability cancels active MoveTo")
	_check(player.get_last_move_to_result() != null and player.get_last_move_to_result().reason == &"move_to_disabled", "cancelled MoveTo reason recorded")
	await _reset_player()
	_section_done()


func _test_camera() -> void:
	_section("Independent orbit camera: yaw, pitch, smooth clamped zoom, collision")
	await _reset_player()
	_expect(cam.ResetCamera(), CharacterCommandResult.Status.ACCEPTED, &"camera_reset", "ResetCamera accepted")
	_check_close(cam.GetYawDegrees(), 0.0, 0.01, "reset yaw defaults to 0")
	_check_close(cam.GetPitchDegrees(), 12.0, 0.01, "reset pitch defaults to 12")
	_check_close(cam.GetTargetDistance(), 3.6, 0.01, "reset distance defaults to 3.6")
	_check_close(cam.min_pitch_degrees, -20.0, 0.01, "default minimum pitch is -20 deg")
	_check_close(cam.max_pitch_degrees, 65.0, 0.01, "default maximum pitch is 65 deg")
	_check_close(cam.near_clip, 0.08, 0.001, "camera near clip tightened to 0.08 m")
	_check_close(cam.collision_radius, 0.26, 0.001, "camera collision sphere radius is 0.26 m")
	_check_close(cam.collision_margin, 0.16, 0.001, "camera collision margin is 0.16 m")
	_check_close(cam.occlusion_hide_distance, 0.8, 0.001, "camera interior-hide threshold is 0.8 m")
	_expect(cam.SetYawDegrees(370.0), CharacterCommandResult.Status.ACCEPTED, &"yaw_set", "yaw 370 accepted")
	_check_close(cam.GetYawDegrees(), 10.0, 0.01, "yaw wraps into [0,360)")
	_expect(cam.SetYawDegrees(-90.0), CharacterCommandResult.Status.ACCEPTED, &"yaw_set", "negative yaw accepted")
	_check_close(cam.GetYawDegrees(), 270.0, 0.01, "negative yaw wraps")
	_expect(cam.SetYawDegrees(NAN), CharacterCommandResult.Status.BLOCKED, &"invalid_yaw", "SetYaw rejects NaN")
	_expect(cam.Orbit(Vector2(NAN, 0)), CharacterCommandResult.Status.BLOCKED, &"invalid_orbit", "Orbit rejects NaN")
	_expect(cam.Orbit(Vector2(INF, 0)), CharacterCommandResult.Status.BLOCKED, &"invalid_orbit", "Orbit rejects infinity")
	_expect(cam.SetYawDegrees(0.0), CharacterCommandResult.Status.ACCEPTED, &"yaw_set", "yaw reset to 0")

	_expect(cam.SetPitchDegrees(1.0), CharacterCommandResult.Status.ACCEPTED, &"pitch_set", "pitch in range accepted")
	_expect(cam.SetPitchDegrees(999.0), CharacterCommandResult.Status.CLAMPED, &"pitch_limited", "high pitch clamped")
	_check_close(cam.GetPitchDegrees(), default_cam_max_pitch, 0.01, "pitch at configured max")
	_expect(cam.SetPitchDegrees(-999.0), CharacterCommandResult.Status.CLAMPED, &"pitch_limited", "low pitch clamped")
	_check_close(cam.GetPitchDegrees(), default_cam_min_pitch, 0.01, "pitch at configured min")
	_expect(cam.SetPitchDegrees(NAN), CharacterCommandResult.Status.BLOCKED, &"invalid_pitch", "SetPitch rejects NaN")
	_expect(cam.Orbit(Vector2(5.0, 999.0)), CharacterCommandResult.Status.CLAMPED, &"pitch_limited", "Orbit clamps pitch")
	_check_close(cam.GetYawDegrees(), 5.0, 0.01, "Orbit still applies yaw when pitch clamped")
	_expect(cam.Orbit(Vector2(-10.0, -200.0)), CharacterCommandResult.Status.CLAMPED, &"pitch_limited", "Orbit low pitch clamped")
	_check_close(cam.GetYawDegrees(), 355.0, 0.01, "Orbit wraps negative yaw")
	_expect(cam.ResetCamera(), CharacterCommandResult.Status.ACCEPTED, &"camera_reset", "camera reset")
	# Configurable pitch limits at runtime.
	cam.min_pitch_degrees = -30.0
	cam.max_pitch_degrees = 40.0
	_expect(cam.SetPitchDegrees(50.0), CharacterCommandResult.Status.CLAMPED, &"pitch_limited", "new max pitch limit respected")
	_check_close(cam.GetPitchDegrees(), 40.0, 0.01, "pitch equals runtime max")
	_expect(cam.SetPitchDegrees(-50.0), CharacterCommandResult.Status.CLAMPED, &"pitch_limited", "new min pitch limit respected")
	_check_close(cam.GetPitchDegrees(), -30.0, 0.01, "pitch equals runtime min")
	cam.min_pitch_degrees = default_cam_min_pitch
	cam.max_pitch_degrees = default_cam_max_pitch
	cam.ResetCamera()

	# Distance clamps and zoom.
	_expect(cam.SetDistance(999.0), CharacterCommandResult.Status.CLAMPED, &"distance_limited", "max distance clamp")
	_check_close(cam.GetTargetDistance(), cam.max_distance, 0.01, "target distance at max")
	_expect(cam.SetDistance(0.0), CharacterCommandResult.Status.CLAMPED, &"distance_limited", "min distance clamp")
	_check_close(cam.GetTargetDistance(), cam.min_distance, 0.01, "target distance at min")
	_expect(cam.SetDistance(NAN), CharacterCommandResult.Status.BLOCKED, &"invalid_distance", "SetDistance rejects NaN")
	_expect(cam.SetDistance(3.6, false), CharacterCommandResult.Status.ACCEPTED, &"distance_set", "immediate distance set")
	cam.ResetCamera()
	_expect(cam.Zoom(1.0), CharacterCommandResult.Status.ACCEPTED, &"distance_set", "Zoom out accepted")
	_check_close(cam.GetTargetDistance(), 4.6, 0.01, "Zoom updates target distance")
	_check_close(cam.GetSpringArm().spring_length, 3.6, 0.01, "smooth zoom does not jump immediately")
	var zoomed := await _wait_until(func() -> bool: return cam.GetSpringArm().spring_length > 3.65, 80)
	_check(zoomed, "smooth zoom advances spring length over frames")
	cam.zoom_smooth = default_cam_smooth
	cam.ResetCamera()
	_expect(cam.Zoom(999.0), CharacterCommandResult.Status.CLAMPED, &"zoom_limited", "Zoom clamps at max")
	_check_close(cam.GetTargetDistance(), cam.max_distance, 0.01, "zoom target at max")
	cam.ResetCamera()
	_expect(cam.Zoom(-999.0), CharacterCommandResult.Status.CLAMPED, &"zoom_limited", "Zoom clamps at min")
	_check_close(cam.GetTargetDistance(), cam.min_distance, 0.01, "zoom target at min")
	_expect(cam.Zoom(NAN), CharacterCommandResult.Status.BLOCKED, &"invalid_zoom", "Zoom rejects NaN")
	cam.ResetCamera()

	# Follow target height.
	_expect(cam.SetFollowTargetHeight(NAN), CharacterCommandResult.Status.BLOCKED, &"invalid_height", "follow height rejects NaN")
	_expect(cam.SetFollowTargetHeight(999.0), CharacterCommandResult.Status.CLAMPED, &"height_limited", "follow height clamps")
	_check_close(cam.follow_target_height, 4.0, 0.01, "follow height max")
	_expect(cam.SetFollowTargetHeight(1.3), CharacterCommandResult.Status.ACCEPTED, &"height_set", "follow height accepted")
	_check_close(cam.follow_target_height, 1.3, 0.01, "follow height applied")
	cam.SetFollowTargetHeight(1.35)

	# Presets and forward/right basis.
	_expect(cam.SetPreset(&"front"), CharacterCommandResult.Status.ACCEPTED, &"camera_preset", "front preset")
	_check_close(cam.GetYawDegrees(), 180.0, 0.01, "front preset yaw 180")
	_check_vec(cam.GetForward(), Vector3(0, 0, -1), 0.01, "front preset forward -Z")
	_expect(cam.SetPreset(&"right"), CharacterCommandResult.Status.ACCEPTED, &"camera_preset", "right preset")
	_check_close(cam.GetYawDegrees(), 90.0, 0.01, "right preset yaw 90")
	_check_vec(cam.GetForward(), Vector3(1, 0, 0), 0.01, "yaw 90 forward +X")
	_check_vec(cam.GetRight(), Vector3(0, 0, 1), 0.01, "yaw 90 right +Z (forward x up)")
	_check_vec(cam.GetPlanarBasis().x, Vector3(0, 0, 1), 0.01, "planar basis right column")
	_check_vec(cam.GetPlanarBasis().z, Vector3(1, 0, 0), 0.01, "planar basis forward column")
	_expect(cam.SetPreset(&"left"), CharacterCommandResult.Status.ACCEPTED, &"camera_preset", "left preset")
	_check_close(cam.GetYawDegrees(), 270.0, 0.01, "left preset yaw 270")
	_expect(cam.SetPreset(&"back"), CharacterCommandResult.Status.ACCEPTED, &"camera_preset", "back preset")
	_check_close(cam.GetYawDegrees(), 0.0, 0.01, "back preset yaw 0")
	_expect(cam.SetPreset(&"diagonal"), CharacterCommandResult.Status.BLOCKED, &"unknown_preset", "unknown preset rejected")
	_check_close(cam.GetYawDegrees(), 0.0, 0.01, "rejected preset changes nothing")

	# Collision: park character just inside the front perimeter wall with camera
	# behind (yaw 0); the SpringArm must shorten camera distance.
	await _reset_player()
	var facing_before := rig.rotation.y
	player.TeleportTo(Vector3(0.0, 0.02, -8.65), 0.0)
	cam.ResetCamera()
	await _wait_physics(20)
	await _wait_process(3)
	_check(cam.GetActualDistance() < 1.3, "camera collision shortens spring arm near perimeter wall (actual %.3f)" % cam.GetActualDistance())
	_check(cam.GetActualDistance() >= 0.0, "collision distance non-negative")
	_check_close(cam.GetTargetDistance(), 3.6, 0.01, "zoom target unchanged by collision")
	_check(cam.GetActualDistance() < cam.occlusion_hide_distance, "collision test brings camera inside interior-hide threshold (actual %.3f)" % cam.GetActualDistance())
	_check(rig.is_hidden_for_camera() and not rig.get_visuals().visible, "visual rig hides when camera is too close to avoid clipped interior geometry")
	await _reset_player()
	await _wait_physics(20)
	await _wait_process(3)
	_check(cam.GetActualDistance() > 3.0, "camera returns toward target distance in open space (actual %.3f)" % cam.GetActualDistance())
	_check(not rig.is_hidden_for_camera() and rig.get_visuals().visible, "visual rig restores when camera returns to open space")
	_check_close(rig.rotation.y, facing_before, 0.0001, "camera edits never wrote character facing")
	_check(player.is_on_floor(), "player settles after camera tests")
	_section_done()


func _test_input_and_touch() -> void:
	_section("Keyboard/mouse/gamepad adapter and multitouch controls")
	for action in [&"jump", &"dash", &"run", &"sprint", &"camera_reset", &"camera_preset_next", &"toggle_debug"]:
		_check(InputMap.has_action(action), "runtime InputMap action '%s' exists" % String(action))
	for legacy in [&"forward", &"backward", &"left", &"right", &"look_left", &"look_right", &"look_up", &"look_down", &"gamepad_zoom_in", &"gamepad_zoom_out"]:
		_check(InputMap.has_action(legacy), "legacy/input action '%s' remains available" % String(legacy))
	var jump_has_key := false
	for ev in InputMap.action_get_events(&"jump"):
		if ev is InputEventKey and (ev as InputEventKey).physical_keycode == KEY_SPACE:
			jump_has_key = true
	_check(jump_has_key, "jump action bound to Space")
	var dash_has_key := false
	for ev in InputMap.action_get_events(&"dash"):
		if ev is InputEventKey and (ev as InputEventKey).physical_keycode == KEY_Q:
			dash_has_key = true
	_check(dash_has_key, "dash action bound to Q")

	# Polling adapter: keyboard actions move camera-relative, run changes speed,
	# release stops, jump action launches, F3-equivalent toggles overlay.
	await _reset_player()
	cam.ResetCamera()
	var start := player.global_position
	Input.action_press(&"forward")
	await _wait_physics(12)
	_check(player.global_position.z > start.z + 0.12, "pressed forward moves character camera-relative")
	Input.action_press(&"run")
	await _wait_physics(4)
	_check(player.get_locomotion().get_current_animation() == &"Walk" or player.get_locomotion().get_current_animation() == &"Walk_Start", "run modifier still uses Walk fallback")
	Input.action_press(&"sprint")
	await _wait_physics(36)
	_check(player.get_gait_name() == &"sprint", "sprint action selects sprint gait through adapter")
	_check(player.get_horizontal_speed() > default_config.run_speed + 0.3, "sprint action accelerates above run speed (%.2f m/s)" % player.get_horizontal_speed())
	var sprint_logged := false
	for entry in driver.get_action_log():
		var logged_result: Dictionary = entry.get("result", {})
		var logged_context: Dictionary = logged_result.get("context", {})
		if entry.get("source") == "move" and logged_context.get("gait") == "sprint":
			sprint_logged = true
	_check(sprint_logged, "input driver logs gait-aware sprint MoveWithGait command")
	Input.action_release(&"sprint")
	Input.action_release(&"forward")
	Input.action_release(&"run")
	await _wait_physics(28)
	_check(player.get_horizontal_speed() < 0.1, "releasing forward stops movement")
	_check(_action_log_contains(driver.get_action_log(), "source", "move"), "input driver logs move commands")
	_check(_action_log_contains(driver.get_action_log(), "source", "stop"), "input driver logs stop commands")

	# Jump and camera/debug action edges.
	await _reset_player()
	Input.action_press(&"jump")
	await physics_frame
	Input.action_release(&"jump")
	await _wait_physics(2)
	_check(player.global_position.y > 0.05 or not player.is_on_floor(), "jump action launches character")
	await _wait_until(func() -> bool: return player.is_on_floor(), 150)
	cam.ResetCamera()
	driver._preset_index = 0
	Input.action_press(&"camera_preset_next")
	await physics_frame
	Input.action_release(&"camera_preset_next")
	await _wait_physics(2)
	_check_close(cam.GetYawDegrees(), 180.0, 0.01, "camera_preset_next cycles to front preset")
	Input.action_press(&"camera_reset")
	await physics_frame
	Input.action_release(&"camera_reset")
	await _wait_physics(2)
	_check_close(cam.GetYawDegrees(), 0.0, 0.01, "camera_reset action resets yaw")
	var overlay_before := overlay.is_debug_enabled()
	Input.action_press(&"toggle_debug")
	await physics_frame
	Input.action_release(&"toggle_debug")
	await _wait_physics(2)
	_check(overlay.is_debug_enabled() != overlay_before, "toggle_debug action toggles overlay")
	Input.action_press(&"toggle_debug")
	await physics_frame
	Input.action_release(&"toggle_debug")
	await _wait_physics(2)
	_check(overlay.is_debug_enabled() == overlay_before, "toggle_debug action restores overlay state")

	# Gamepad right stick orbit via existing actions.
	await _reset_player()
	cam.ResetCamera()
	Input.action_press(&"look_right")
	await _wait_physics(3)
	Input.action_release(&"look_right")
	await _wait_physics(1)
	_check(wrapf(cam.GetYawDegrees(), -180.0, 180.0) < -0.5, "gamepad right stick orbits camera yaw rightward")
	cam.ResetCamera()

	# Mouse drag requires right button; wheel zoom; free screen position.
	await _reset_player()
	cam.ResetCamera()
	var free_pos := Vector2(500, 300)
	_push_mouse_motion(free_pos, Vector2(60, 0), 0)
	await _wait_process(1)
	_check_close(cam.GetYawDegrees(), 0.0, 0.001, "left/unbuttoned mouse motion does not orbit when right-drag required")
	_push_mouse_motion(free_pos, Vector2(50, 20), MOUSE_BUTTON_MASK_RIGHT)
	await _wait_process(1)
	_check_close(wrapf(cam.GetYawDegrees(), -180.0, 180.0), -50.0 * driver.mouse_yaw_sensitivity, 0.05, "right mouse drag orbits yaw rightward by sensitivity")
	_check_close(cam.GetPitchDegrees(), 12.0 + 20.0 * driver.mouse_pitch_sensitivity, 0.05, "mouse drag adjusts pitch by sensitivity")
	var dist_before_wheel := cam.GetTargetDistance()
	_push_mouse_button(free_pos, MOUSE_BUTTON_WHEEL_UP, true)
	_push_mouse_button(free_pos, MOUSE_BUTTON_WHEEL_UP, false)
	await _wait_process(1)
	_check_close(cam.GetTargetDistance(), dist_before_wheel - driver.mouse_wheel_zoom_step, 0.02, "mouse wheel up zooms in")
	_push_mouse_button(free_pos, MOUSE_BUTTON_WHEEL_DOWN, true)
	_push_mouse_button(free_pos, MOUSE_BUTTON_WHEEL_DOWN, false)
	await _wait_process(1)
	_check_close(cam.GetTargetDistance(), dist_before_wheel, 0.02, "mouse wheel down zooms back out")

	# Multitouch: joystick, jump button on separate finger, drag orbit, pinch zoom.
	await _reset_player()
	cam.ResetCamera()
	touch.set_enabled(true)
	touch.set_run_enabled(false)
	var joy_center := touch.get_joystick_center()
	var jump_center := touch.get_button_center(&"jump")
	var dash_center := touch.get_button_center(&"dash")
	var run_center := touch.get_button_center(&"run")
	_check(not ui.is_screen_point_blocked(joy_center), "joystick region is not covered by UI")
	_check(not ui.is_screen_point_blocked(jump_center), "jump button region is not covered by UI")
	_push_touch(joy_center + Vector2(60, 0), 0, true)
	await _wait_physics(2)
	_check(touch.get_joystick_touch_id() == 0 and touch.is_joystick_active(), "touch index 0 captures joystick")
	_check_close(touch.get_joystick_vector().x, 60.0 / CharacterTouchControls.JOYSTICK_RADIUS, 0.01, "joystick vector scaled by radius")
	_check(touch.get_camera_touch_indices().is_empty() and touch.get_button_touch_indices().is_empty(), "joystick touch not also camera/button")
	var joy_x0 := player.global_position.x
	await _wait_physics(24)
	_check(player.global_position.x < joy_x0 - 0.07, "joystick right moves character screen-right (-X at yaw 0, dx=%.3f)" % (player.global_position.x - joy_x0))
	_check(_action_log_contains(touch.get_action_log(), "action", "move"), "touch joystick logs Move command")

	# Second finger on jump button while joystick remains captured.
	_push_touch(jump_center, 1, true)
	await _wait_physics(2)
	_check(touch.get_button_touch_indices().has(1), "second finger captures jump button independently")
	_check(touch.get_joystick_touch_id() == 0, "jump finger does not steal joystick")
	_check(touch.get_camera_touch_indices().is_empty(), "action button finger is not treated as camera touch")
	var jump_logged := false
	for entry in touch.get_action_log():
		if entry.get("action") == "jump" and entry.get("result", {}).get("status") == "accepted":
			jump_logged = true
	_check(jump_logged, "touch jump button invokes Jump public API")
	_check(player.global_position.y > 0.05 or not player.is_on_floor(), "touch jump launches character")
	_push_touch(jump_center, 1, false)
	await _wait_physics(2)
	_check(touch.get_button_touch_indices().is_empty() and touch.get_joystick_touch_id() == 0, "releasing button keeps joystick finger tracked")
	_push_touch(joy_center + Vector2(60, 0), 0, false)
	await _wait_physics(3)
	_check(not touch.is_joystick_active() and touch.get_joystick_vector() == Vector2.ZERO, "releasing joystick clears stick state")
	await _wait_until(func() -> bool: return player.is_on_floor(), 150)
	player.Stop()
	await _wait_physics(8)

	# Phase 2 regression: deadzone, response curve, release hysteresis and immediate stop.
	await _reset_player()
	cam.ResetCamera()
	var dz_center := touch.get_joystick_center()
	_push_touch(dz_center + Vector2(10, 0), 10, true)
	await _wait_physics(2)
	_check(touch.is_joystick_active() and touch.get_processed_stick_vector() == Vector2.ZERO, "stick inside radial deadzone produces zero movement intent")
	var still_pos := player.global_position
	await _wait_physics(8)
	_check(player.global_position.distance_to(still_pos) < 0.02, "deadzone stick does not move character")
	_push_drag(dz_center + Vector2(50, 0), 10, Vector2(40, 0))
	await _wait_physics(1)
	var shaped_expected := pow((50.0 / CharacterTouchControls.JOYSTICK_RADIUS - CharacterTouchControls.JOYSTICK_RELEASE_DEADZONE) / (1.0 - CharacterTouchControls.JOYSTICK_RELEASE_DEADZONE), CharacterTouchControls.JOYSTICK_RESPONSE_EXPONENT)
	_check_close(touch.get_processed_stick_vector().length(), shaped_expected, 0.01, "stick response curve applies deadzone remap + exponent")
	_check(touch.get_processed_stick_vector().length() > 0.0 and touch.get_processed_stick_vector().length() < 1.0, "stick response is progressive below full deflection")
	await _wait_physics(14)
	_check(player.get_horizontal_speed() > 0.05, "joystick acceleration reaches movement within a few frames")
	_push_drag(dz_center + Vector2(12, 0), 10, Vector2(-38, 0))
	await _wait_physics(1)
	_check(touch.get_processed_stick_vector().length() > 0.0, "release hysteresis keeps small deflection engaged between 0.10 and 0.16")
	_push_drag(dz_center + Vector2(8, 0), 10, Vector2(-4, 0))
	await _wait_physics(1)
	_check(touch.get_processed_stick_vector() == Vector2.ZERO, "pulling below release deadzone drops processed stick intent")
	await _wait_physics(12)
	_check(player.get_horizontal_speed() < 0.1, "deceleration stops character after stick enters release deadzone")
	_push_touch(dz_center + Vector2(8, 0), 10, false)
	await _wait_physics(2)
	_check(not touch.is_joystick_active() and touch.get_joystick_vector() == Vector2.ZERO, "releasing low-deflection stick resets state")

	# Touches on top bar/inspection bar UI never start camera/joystick gestures.
	await _reset_player()
	cam.ResetCamera()
	var top_bar_center := (_ui_find("TopBar") as Control).get_global_rect().get_center()
	var yaw_before_top := cam.GetYawDegrees()
	_push_touch(top_bar_center, 11, true)
	_push_drag(top_bar_center + Vector2(30, 0), 11, Vector2(30, 0))
	_push_touch(top_bar_center + Vector2(30, 0), 11, false)
	await _wait_physics(2)
	_check(touch.get_camera_touch_indices().is_empty() and not touch.is_joystick_active() and touch.get_button_touch_indices().is_empty(), "top bar touch never starts gameplay gesture")
	_check(cam.GetYawDegrees() == yaw_before_top, "top bar touch/drag does not orbit camera")

	# Dash and run touch buttons.
	_push_touch(dash_center, 2, true)
	await _wait_physics(2)
	_check(touch.get_button_touch_indices().has(2), "dash finger tracked as button")
	_check(player.is_dashing() or player.get_dash_cooldown_remaining() > 0.0, "touch dash invokes Dash and starts cooldown")
	_push_touch(dash_center, 2, false)
	await _wait_physics(30)
	_push_touch(run_center, 3, true)
	await _wait_physics(1)
	_check(touch.is_run_enabled(), "touch run button toggles run on")
	_push_touch(run_center, 3, false)
	await _wait_physics(2)
	_push_touch(run_center, 3, true)
	await _wait_physics(1)
	_check(not touch.is_run_enabled(), "touch run button toggles run off")
	_push_touch(run_center, 3, false)
	await _wait_physics(2)
	player.Stop()
	await _wait_physics(6)

	# Camera drag orbit with a free finger. Keep tutorial-visible UI untouched
	# (panel occupies x >= ~714 at 1152 width).
	await _reset_player()
	cam.ResetCamera()
	_push_touch(Vector2(420, 300), 4, true)
	await _wait_physics(1)
	_check(touch.get_camera_touch_indices().size() == 1 and touch.get_camera_touch_indices().has(4), "free touch captures camera drag index")
	_push_drag(Vector2(480, 300), 4, Vector2(60, 0))
	await _wait_physics(1)
	_check_close(wrapf(cam.GetYawDegrees(), -180.0, 180.0), -60.0 * touch.touch_yaw_sensitivity, 0.05, "touch drag right orbits camera yaw rightward")
	_check_close(cam.GetPitchDegrees(), 12.0, 0.01, "pure horizontal drag does not change pitch")
	# Second camera finger enters pinch: first offset is captured without jump.
	_push_touch(Vector2(680, 300), 5, true)
	await _wait_physics(1)
	_check(touch.get_camera_touch_indices().size() == 2, "second free finger adds pinch touch")
	var yaw_before_pinch := cam.GetYawDegrees()
	var target_before_pinch := cam.GetTargetDistance()
	_push_drag(Vector2(580, 300), 5, Vector2(-100, 0))
	await _wait_physics(1)
	_check(cam.GetYawDegrees() == yaw_before_pinch, "pinch fingers do not rotate camera")
	_check_close(cam.GetTargetDistance(), target_before_pinch + (200.0 - 100.0) * touch.pinch_zoom_factor, 0.02, "pinch-in zooms camera out")
	_push_drag(Vector2(380, 300), 4, Vector2(-100, 0))
	await _wait_physics(1)
	_check_close(cam.GetTargetDistance(), target_before_pinch, 0.02, "pinch-out zooms camera back")
	_push_touch(Vector2(380, 300), 4, false)
	await _wait_physics(1)
	_check(touch.get_camera_touch_indices().size() == 1 and touch.get_camera_touch_indices().has(5), "lifting one pinch finger keeps remaining finger tracked")
	_push_touch(Vector2(580, 300), 5, false)
	await _wait_physics(1)
	_check(touch.get_camera_touch_indices().is_empty(), "lifting final camera finger clears camera touches")

	# UI panel touch isolation (new touches and drags on UI never enter gameplay).
	# Use the panel's outer margin so no interactive child control is pressed.
	var panel_rect := ui.get_panel().get_global_rect()
	var panel_margin := panel_rect.position + Vector2(3, 3)
	_check(ui.is_screen_point_blocked(panel_margin), "UI panel reports blocked touch region")
	_check(ui.is_screen_point_blocked(panel_rect.get_center()), "UI panel interior is blocked too")
	var yaw_before_ui := cam.GetYawDegrees()
	var dist_before_ui := cam.GetTargetDistance()
	_push_touch(panel_margin, 6, true)
	_push_drag(panel_margin + Vector2(40, 10), 6, Vector2(40, 10))
	_push_touch(panel_margin + Vector2(40, 10), 6, false)
	await _wait_physics(2)
	_check(touch.get_camera_touch_indices().is_empty() and not touch.is_joystick_active() and touch.get_button_touch_indices().is_empty(), "panel touches never start camera/joystick/button gestures")
	_check(cam.GetYawDegrees() == yaw_before_ui and cam.GetTargetDistance() == dist_before_ui, "panel touches do not orbit or zoom camera")

	# Tab/panel/hide changes and interruption cancel active touches atomically.
	await _reset_player()
	cam.SetYawDegrees(30.0)
	_push_touch(joy_center + Vector2(70, 0), 12, true)
	_push_touch(jump_center, 13, true)
	_push_touch(Vector2(420, 300), 14, true)
	await _wait_physics(4)
	_check(touch.get_joystick_touch_id() == 12 and touch.get_button_touch_indices().has(13) and touch.get_camera_touch_indices().has(14), "three independent fingers own joystick, button and camera simultaneously")
	ui.call("_show_tab", &"camera")
	await _wait_physics(6)
	_check(not touch.is_joystick_active() and touch.get_button_touch_indices().is_empty() and touch.get_camera_touch_indices().is_empty(), "changing panel tab cancels every tracked touch index")
	_check(player.get_horizontal_speed() < 0.1, "changing panel tab stops active joystick movement")
	_push_touch(joy_center + Vector2(70, 0), 12, false)
	_push_touch(jump_center, 13, false)
	_push_touch(Vector2(420, 300), 14, false)
	await _wait_physics(2)
	ui.call("_show_tab", &"movement")
	_check(ui.get_active_tab() == &"movement", "movement tab restored after tab-switch cancellation test")
	await _reset_player()
	cam.ResetCamera()
	_push_touch(joy_center + Vector2(70, 0), 15, true)
	_push_touch(Vector2(420, 300), 16, true)
	await _wait_physics(4)
	ui.call("_on_hide_ui_pressed")
	await _wait_physics(6)
	_check(not touch.is_joystick_active() and touch.get_camera_touch_indices().is_empty() and player.get_horizontal_speed() < 0.1, "hiding UI cancels active joystick/camera and stops movement")
	_push_touch(joy_center + Vector2(70, 0), 15, false)
	_push_touch(Vector2(420, 300), 16, false)
	ui.call("_set_ui_visible", true)
	await _reset_player()
	cam.ResetCamera()
	_push_touch(joy_center + Vector2(70, 0), 17, true)
	_push_touch(Vector2(420, 300), 18, true)
	await _wait_physics(5)
	_check(touch.is_joystick_active() and touch.get_camera_touch_indices().has(18), "joystick and camera active before OS focus loss")
	# Simulate OS interruption/backgrounding notification path directly.
	touch.notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
	await _wait_physics(12)
	_check(not touch.is_joystick_active() and touch.get_button_touch_indices().is_empty() and touch.get_camera_touch_indices().is_empty(), "focus loss notification cancels all touch ownership")
	_check(player.get_horizontal_speed() < 0.1, "focus loss interruption stops joystick movement")
	_push_touch(joy_center + Vector2(70, 0), 17, false)
	_push_touch(Vector2(420, 300), 18, false)
	await _wait_physics(4)
	await _reset_player()
	cam.ResetCamera()

	# Disabling controls releases all touch indices and stops active intent.
	_push_touch(joy_center + Vector2(40, 0), 7, true)
	await _wait_physics(2)
	_check(touch.is_joystick_active(), "joystick active before disable")
	_expect(touch.set_enabled(false), CharacterCommandResult.Status.ACCEPTED, &"touch_controls", "touch controls can be disabled")
	_check(not touch.is_joystick_active() and touch.get_camera_touch_indices().is_empty() and touch.get_button_touch_indices().is_empty(), "disable releases all touches")
	await _wait_physics(12)
	_check(player.get_horizontal_speed() < 0.1, "disable stops movement (speed=%.3f)" % player.get_horizontal_speed())
	_push_touch(joy_center + Vector2(40, 0), 7, true)
	await _wait_physics(2)
	_check(not touch.is_joystick_active(), "disabled overlay ignores new touches")
	_push_touch(joy_center + Vector2(40, 0), 7, false)
	touch.set_enabled(true)
	await _wait_physics(2)
	_check(touch.is_joystick_active() == false, "re-enabled controls start idle")
	await _reset_player()
	_section_done()


func _test_rig() -> void:
	_section("Rig guardrails, IK, look-at, body scales, secondary motion and reset")
	await _reset_player(true)
	rig.ResetPose()
	await _guard_frames(2)
	var profiles := rig.get_joint_profiles()
	_check(profiles.size() == 20, "20 default joint profiles registered")
	for expected in [&"Head", &"Neck", &"Ribcage", &"Waist", &"Upper_Arm.L", &"Lower_Arm.L", &"Tigh.L", &"Tigh.R", &"Shin.L", &"Foot.R", &"Mch_Eye.L"]:
		_check(profiles.has(expected), "joint profile '%s' exists" % String(expected))
	_check(not profiles.has(&"Thigh.L") and not profiles.has(&"Thigh.R"), "profiles use authored bone names Tigh.L/Tigh.R")
	var head_profile := profiles[&"Head"] as JointProfile
	_check(head_profile.mode == JointProfile.Mode.SWING_TWIST and is_equal_approx(head_profile.swing_limit_degrees, 45.0) and is_equal_approx(head_profile.twist_limit_degrees, 55.0), "Head default swing/twist limits 45/55")
	var shin_profile := profiles[&"Shin.L"] as JointProfile
	_check(shin_profile.mode == JointProfile.Mode.HINGE and is_equal_approx(shin_profile.hinge_min_degrees, -15.0) and is_equal_approx(shin_profile.hinge_max_degrees, 140.0), "Shin hinge limits -15/140")
	_check(rig.GetTotalClampCount() == 0, "baseline animation produces no guardrail clamps at spawn")

	# Both LOD skeletons preserve authored look-at/secondary modifiers.
	for skeleton in rig.get_skeletons():
		var head_look := false
		var eye_looks := 0
		var secondary_count := 0
		for child in skeleton.get_children():
			if child is LookAtModifier3D:
				if (child as LookAtModifier3D).bone_name == &"Head":
					head_look = true
				else:
					eye_looks += 1
			elif child is SpringBoneSimulator3D or child.name == &"EyeJitterModifier" or (child.get_script() != null and String((child.get_script() as Script).resource_path).contains("wigglebone")):
				secondary_count += 1
		_check(head_look, "skeleton %s preserves Head LookAtModifier3D" % skeleton.name)
		_check(eye_looks >= 1, "skeleton %s preserves eye LookAtModifier3D" % skeleton.name)
		var nodes := rig.get_secondary_nodes()
		_check(not nodes.is_empty(), "secondary motion modifiers discovered")
		break
	_check(world.get_look_target_node().is_in_group(&"look_target"), "authored look target is in look_target group")
	_check(not bool(rig.GetLookTargetPaths().get("manual", true)), "manual look-at inactive initially")

	# Joint validation and outcomes.
	_expect(rig.SetJointPose(&"Head", Vector3(INF, 0, 0)), CharacterCommandResult.Status.BLOCKED, &"invalid_rotation", "SetJointPose rejects infinite rotation")
	_expect(rig.SetJointPose(&"NoSuchBone", Vector3(1, 0, 0)), CharacterCommandResult.Status.BLOCKED, &"bone_not_found", "SetJointPose rejects unknown bone")
	_expect(rig.SetJointPose(&"Root", Vector3(1, 0, 0)), CharacterCommandResult.Status.UNSUPPORTED, &"joint_not_profiled", "SetJointPose rejects unprofiled bone")
	var unknown_state := rig.GetJointState(&"NoSuchBone")
	_check(unknown_state.get("found") == false, "GetJointState reports missing bone")
	var root_state := rig.GetJointState(&"Root")
	_check(root_state.get("found") == true and root_state.get("profiled") == false, "Root bone exists without profile")
	var head_state0 := rig.GetJointState(&"Head")
	_check(head_state0.get("found") == true and head_state0.get("profiled") == true and head_state0.get("within_limit") == true, "Head state reports profile and limit status")
	_check(head_state0.get("from_evaluated_pass") == true, "GetJointState uses modifier-evaluated delta when available")

	_expect(rig.SetJointPose(&"Head", Vector3(120, 0, 0)), CharacterCommandResult.Status.CLAMPED, &"joint_limit", "SetJointPose clamps excessive Head rotation")
	await _guard_frames(2)
	_expect(rig.SetJointPose(&"Neck", Vector3(8, 0, 0)), CharacterCommandResult.Status.ACCEPTED, &"joint_pose_set", "SetJointPose accepts rotation inside limits")
	var primary := rig.get_primary_skeleton()
	var head_idx := primary.find_bone("Head")
	var rest_q := primary.get_bone_rest(head_idx).basis.get_rotation_quaternion()
	await rig.get_guards()[0].modification_processed
	var final_head_q := primary.get_bone_pose_rotation(head_idx)
	var final_head_delta := (rest_q.inverse() * final_head_q).normalized()
	_check(head_profile.fits(final_head_delta), "final evaluated primary Head pose stays within configured joint limits inside modifier pass")
	_check(rad_to_deg(final_head_delta.get_angle()) > 10.0, "primary Head pose is actually modified by manual layer")
	var primary_state := rig.GetJointState(&"Head")
	_check(primary_state.get("from_evaluated_pass") == true and primary_state.get("within_limit") == true, "GetJointState reports within_limit after evaluation")
	var primary_guard := rig.get_guards()[0]
	var secondary_guard := rig.get_guards()[1]
	_check(primary_guard.manual_rotations.has(&"Head") and secondary_guard.manual_rotations.has(&"Head"), "manual joint delta is applied to both skeleton guards")
	_check(secondary_guard.has_evaluated_delta(&"Head"), "secondary skeleton guard records evaluated Head delta")
	var secondary_delta := secondary_guard.get_evaluated_delta(&"Head", final_head_delta)
	_check(head_profile.fits(secondary_delta), "secondary Head evaluated delta also fits joint limits")
	_check(rad_to_deg(secondary_delta.get_angle()) > 10.0, "secondary Head pose is actually modified")
	# Wait for secondary pass this frame before touching other pose logic.
	await rig.get_guards()[1].modification_processed
	_expect(rig.ClearJointPose(&"Head"), CharacterCommandResult.Status.ACCEPTED, &"joint_pose_cleared", "ClearJointPose accepted")
	await _guard_frames(2)
	_check(not primary_guard.manual_rotations.has(&"Head") and not secondary_guard.manual_rotations.has(&"Head"), "ClearJointPose removes manual layer from both guards")
	var cleared_state := rig.GetJointState(&"Head")
	_check(cleared_state.get("within_limit") == true, "cleared Head remains within limits")
	_check(rad_to_deg((cleared_state.get("delta_degrees", 999.0) as float) * PI / 180.0) < rad_to_deg(final_head_delta.get_angle()) + 1.0, "clearing manual Head pose reduces its delta")
	rig.ClearJointPose(&"Neck")
	await _guard_frames(2)
	# Feed the guard layer an unclamped rotation directly (bypassing the rig's
	# pre-clamp API) to prove final-pose guardrails actively clamp both LODs.
	# Stop any landing overlay first: the procedural jump layer legitimately
	# pre-clamps the combined pose, which would hide the final guardrail pass.
	player.get_locomotion().force_idle()
	await _wait_physics(1)
	var clamps_before := rig.GetTotalClampCount()
	# 175 degrees remains unambiguously over-limit regardless of the current
	# look-at head pose; 120 could compose with look-at down to ~44 degrees of
	# swing and sit on the 45-degree boundary.
	var over_q := Quaternion(Vector3.RIGHT, deg_to_rad(175.0))
	for guard in rig.get_guards():
		guard.clear_procedural_rotations()
		guard.set_manual_delta(&"Head", over_q)
	await _wait_physics(2)
	_check(rig.GetTotalClampCount() >= clamps_before + 2, "clamp counter increments when guardrails clamp both LODs (before=%d after=%d)" % [clamps_before, rig.GetTotalClampCount()])
	for guard in rig.get_guards():
		var guarded_delta := guard.get_evaluated_delta(&"Head")
		_check(guard.has_evaluated_delta(&"Head") and head_profile.fits(guarded_delta), "guardrail leaves over-limit Head delta within profile on skeleton %s" % guard.name)
		guard.clear_manual_delta(&"Head")
	await _guard_frames(2)

	# Runtime limit edits with validation and restore.
	_expect(rig.SetJointLimit(&"NoSuchBone", 10.0), CharacterCommandResult.Status.UNSUPPORTED, &"joint_not_profiled", "SetJointLimit rejects unknown profile")
	_expect(rig.SetJointLimit(&"Head", 200.0, -5.0), CharacterCommandResult.Status.CLAMPED, &"limit_clamped", "SetJointLimit clamps out-of-range limits")
	_check(is_equal_approx(head_profile.swing_limit_degrees, 180.0) and is_equal_approx(head_profile.twist_limit_degrees, 0.0), "SetJointLimit applied clamped values")
	_expect(rig.SetJointLimit(&"Head", INF), CharacterCommandResult.Status.BLOCKED, &"invalid_limit", "SetJointLimit rejects infinite limit")
	_check(is_equal_approx(head_profile.swing_limit_degrees, 180.0), "rejected SetJointLimit leaves previous limit")
	_expect(rig.SetJointLimit(&"Head", 45.0, 55.0), CharacterCommandResult.Status.ACCEPTED, &"joint_limit_set", "SetJointLimit restores Head limits")
	_expect(rig.SetJointLimit(&"Shin.L", NAN, NAN, 100.0, 20.0), CharacterCommandResult.Status.BLOCKED, &"invalid_limit", "SetJointLimit rejects max below min")
	_check(is_equal_approx(shin_profile.hinge_min_degrees, -15.0) and is_equal_approx(shin_profile.hinge_max_degrees, 140.0), "invalid hinge edit leaves limits unchanged")
	_expect(rig.SetJointLimit(&"Shin.L", NAN, NAN, -180.0, 180.0), CharacterCommandResult.Status.ACCEPTED, &"joint_limit_set", "SetJointLimit accepts hinge range")
	_expect(rig.SetJointLimit(&"Shin.L", NAN, NAN, -15.0, 140.0), CharacterCommandResult.Status.ACCEPTED, &"joint_limit_set", "Shin limits restored")

	# Reach IK with valid, unreachable and invalid inputs on both skeletons.
	rig.ResetPose()
	await _guard_frames(2)
	var hand_l_idx := primary.find_bone("Hand.L")
	var upper_l_idx := primary.find_bone("Upper_Arm.L")
	var hand_l_world := primary.global_transform * primary.get_bone_global_pose(hand_l_idx).origin
	var shoulder_l_world := primary.global_transform * primary.get_bone_global_pose(upper_l_idx).origin
	var reachable_target := shoulder_l_world + Vector3(0.10, -0.22, 0.18)
	_expect(rig.Reach(&"middle", reachable_target), CharacterCommandResult.Status.BLOCKED, &"invalid_hand", "Reach rejects invalid hand")
	_expect(rig.Reach(&"left", Vector3(NAN, 0, 0)), CharacterCommandResult.Status.BLOCKED, &"invalid_target", "Reach rejects NaN target")
	_expect(rig.Reach(&"left", reachable_target, Vector3(INF, 0, 0)), CharacterCommandResult.Status.BLOCKED, &"invalid_target", "Reach rejects infinite pole hint")
	_expect(rig.Reach(&"left", reachable_target), CharacterCommandResult.Status.ACCEPTED, &"reach_set", "Reach accepts reachable left-hand target")
	_check(rig.GetDebugChains().has(&"reach_left"), "left reach chain registered")
	_force_guard_eval(1.0)
	var left_info := rig.GetChainInfo(&"reach_left")
	_check(not left_info.is_empty() and is_equal_approx(float(left_info.get("weight", 0.0)), 1.0), "left reach chain reaches full weight")
	_check(left_info.get("clamped", true) == false, "reachable target not reported clamped")
	_check(float(left_info.get("error", 9.0)) < 0.12, "left hand solves toward reachable target (error=%.3f)" % float(left_info.get("error", 9.0)))
	var sec_left_info := secondary_guard.get_chain_info(&"reach_left")
	_check(is_equal_approx(float(sec_left_info.get("weight", 0.0)), 1.0) and float(sec_left_info.get("error", 9.0)) < 0.12, "secondary skeleton also solves left reach chain (error=%.3f)" % float(sec_left_info.get("error", 9.0)))
	# Actual hand after modified solve should be near target if guardrails permit.
	var solved_hand_world := primary.global_transform * primary.get_bone_global_pose(hand_l_idx).origin
	_check(solved_hand_world.distance_to(reachable_target) < 0.18, "primary Hand.L moves near requested world target (dist=%.3f)" % solved_hand_world.distance_to(reachable_target))

	var far_target := hand_l_world + Vector3(10.0, 0.0, 0.0)
	var far_res := rig.Reach(&"right", far_target)
	_expect(far_res, CharacterCommandResult.Status.CLAMPED, &"reach_limit", "Reach clamps unreachable right-hand target")
	_check(far_res.context.has("reachable_distance") and float(far_res.context["reachable_distance"]) > 0.2, "Reach result reports reachable shell distance")
	_force_guard_eval(1.0)
	var right_info := rig.GetChainInfo(&"reach_right")
	_check(right_info.get("clamped", false) == true and is_equal_approx(float(right_info.get("weight", 0.0)), 1.0), "clamped target marked clamped and solved at full weight")
	_check(float(right_info.get("error", 9.0)) < 0.12, "clamped reach still solves to reachable shell (error=%.3f)" % float(right_info.get("error", 9.0)))
	_expect(rig.ReleaseReach(&"bogus"), CharacterCommandResult.Status.BLOCKED, &"invalid_hand", "ReleaseReach rejects invalid hand")
	_expect(rig.ReleaseReach(&"left"), CharacterCommandResult.Status.ACCEPTED, &"reach_released", "ReleaseReach left accepted")
	_check(not rig.GetDebugChains().has(&"reach_left"), "released chain removed from debug snapshot")
	_expect(rig.ReleaseReach(&"right"), CharacterCommandResult.Status.ACCEPTED, &"reach_released", "ReleaseReach right accepted")

	# Foot IK with validation, reach clamp and weight clamp.
	rig.ResetPose()
	await _guard_frames(2)
	_check(not rig.is_foot_placement_enabled(), "foot placement starts disabled")
	_expect(rig.SetFootPlacementEnabled(true), CharacterCommandResult.Status.ACCEPTED, &"foot_placement", "foot placement enabled")
	_check(rig.is_foot_placement_enabled() == true, "foot placement flag true after enable")
	_expect(rig.SetFootTarget(&"middle", Vector3.ZERO), CharacterCommandResult.Status.BLOCKED, &"invalid_side", "SetFootTarget rejects invalid side")
	_expect(rig.SetFootTarget(&"left", Vector3(NAN, 0, 0)), CharacterCommandResult.Status.BLOCKED, &"invalid_target", "SetFootTarget rejects NaN target")
	_expect(rig.SetFootTarget(&"left", Vector3.ZERO, NAN), CharacterCommandResult.Status.BLOCKED, &"invalid_weight", "SetFootTarget rejects NaN weight")
	var foot_l_idx := primary.find_bone("Foot.L")
	var foot_l_world := primary.global_transform * primary.get_bone_global_pose(foot_l_idx).origin
	var foot_target_l := foot_l_world + Vector3(0.0, 0.10, 0.07)
	_expect(rig.SetFootTarget(&"left", foot_target_l), CharacterCommandResult.Status.ACCEPTED, &"foot_target_set", "SetFootTarget accepts reachable left target")
	_force_guard_eval(1.0)
	var foot_info := rig.GetChainInfo(&"foot_left")
	_check(is_equal_approx(float(foot_info.get("weight", 0.0)), 1.0) and float(foot_info.get("error", 9.0)) < 0.12, "left foot IK solves at full weight (error=%.3f)" % float(foot_info.get("error", 9.0)))
	var sec_foot_info := secondary_guard.get_chain_info(&"foot_left")
	_check(is_equal_approx(float(sec_foot_info.get("weight", 0.0)), 1.0) and float(sec_foot_info.get("error", 9.0)) < 0.12, "secondary skeleton solves foot IK too")
	_expect(rig.SetFootTarget(&"right", foot_target_l, 2.0), CharacterCommandResult.Status.CLAMPED, &"weight_clamped", "SetFootTarget clamps weight above 1")
	var far_foot := foot_target_l + Vector3(8.0, 0.0, 0.0)
	_expect(rig.SetFootTarget(&"right", far_foot, 1.0), CharacterCommandResult.Status.CLAMPED, &"reach_limit", "SetFootTarget clamps unreachable target")
	_expect(rig.ReleaseFootTarget(&"bad"), CharacterCommandResult.Status.BLOCKED, &"invalid_side", "ReleaseFootTarget rejects invalid side")
	_expect(rig.ReleaseFootTarget(&"left"), CharacterCommandResult.Status.ACCEPTED, &"foot_target_released", "ReleaseFootTarget left accepted")
	_check(not rig.GetDebugChains().has(&"foot_left"), "released foot chain removed")
	_expect(rig.SetFootPlacementEnabled(false), CharacterCommandResult.Status.ACCEPTED, &"foot_placement", "foot placement disabled")
	_check(not rig.is_foot_placement_enabled() and rig.GetDebugChains().is_empty(), "disabling foot placement clears foot chains")

	# Look-at API routes both LOD skeletons and restores auto scanning.
	_expect(rig.LookAt(Vector3(INF, 0, 0)), CharacterCommandResult.Status.BLOCKED, &"invalid_target", "LookAt rejects non-finite target")
	_expect(rig.AimHead(Vector3(0, 1, 0), NAN), CharacterCommandResult.Status.BLOCKED, &"invalid_weight", "AimHead rejects NaN weight")
	var look_target := Vector3(1.4, 1.45, 2.4)
	_expect(rig.LookAt(look_target, true), CharacterCommandResult.Status.ACCEPTED, &"look_at_set", "LookAt accepted")
	var look_paths := rig.GetLookTargetPaths()
	_check(look_paths.get("manual") == true, "LookAt marks manual mode")
	_check(String(look_paths.get("head", "")).contains("ManualLookTarget") and String(look_paths.get("eyes", "")).contains("ManualLookTarget"), "LookAt routes head and eyes to manual world helper")
	var helper := rig.get_node_or_null("ManualLookTarget") as Node3D
	_check(helper != null and helper.global_position.distance_to(look_target) < 0.001, "manual look helper positioned at target")
	_expect(rig.AimHead(look_target, 1.0), CharacterCommandResult.Status.ACCEPTED, &"look_at_set", "AimHead accepted")
	look_paths = rig.GetLookTargetPaths()
	_check(String(look_paths.get("head", "")).contains("ManualLookTarget"), "AimHead keeps head target")
	_check(String(look_paths.get("eyes", "")) != String(look_paths.get("head", "")), "AimHead routes eyes to point-view instead of head helper")
	var aim_clamp := rig.AimHead(look_target, 2.0)
	_expect(aim_clamp, CharacterCommandResult.Status.CLAMPED, &"weight_clamped", "AimHead clamps weight")
	_check(is_equal_approx(float(aim_clamp.context.get("weight", -1.0)), 1.0), "AimHead clamp context reports weight 1")
	_expect(rig.ClearLookAt(), CharacterCommandResult.Status.ACCEPTED, &"look_at_cleared", "ClearLookAt accepted")
	_check(rig.GetLookTargetPaths().get("manual") == false, "ClearLookAt returns to auto look target scanning")

	# Body parameters drive both guards/skeleton LODs and capsule/camera height.
	app.ResetAppearance()
	await _guard_frames(2)
	_expect(app.SetBodyParameter(&"height", 1.10), CharacterCommandResult.Status.ACCEPTED, &"parameter_set", "height 1.10 accepted")
	_expect(app.SetBodyParameter(&"limb_length", 1.10), CharacterCommandResult.Status.ACCEPTED, &"parameter_set", "limb_length 1.10 accepted")
	_expect(app.SetBodyParameter(&"body_width", 0.95), CharacterCommandResult.Status.ACCEPTED, &"parameter_set", "body_width 0.95 accepted")
	_expect(app.SetBodyParameter(&"head_size", 1.05), CharacterCommandResult.Status.ACCEPTED, &"parameter_set", "head_size 1.05 accepted")
	await _guard_frames(2)
	var sec := rig.get_secondary_skeleton()
	var p_root_idx := primary.find_bone("Root")
	var p_head_idx := primary.find_bone("Head")
	var p_arm_idx := primary.find_bone("Upper_Arm.L")
	var p_leg_idx := primary.find_bone("Tigh.L")
	var s_root_idx := sec.find_bone("Root")
	var s_head_idx := sec.find_bone("Head")
	var s_arm_idx := sec.find_bone("Upper_Arm.L")
	var s_leg_idx := sec.find_bone("Tigh.L")
	await rig.get_guards()[0].modification_processed
	var p_root_scale := primary.get_bone_pose_scale(p_root_idx)
	var p_head_scale := primary.get_bone_pose_scale(p_head_idx)
	var p_arm_scale := primary.get_bone_pose_scale(p_arm_idx)
	var p_leg_scale := primary.get_bone_pose_scale(p_leg_idx)
	_check_vec(p_root_scale, Vector3(0.95, 1.10, 0.95), 0.001, "primary Root scale carries width/height/width")
	_check_vec(p_head_scale, Vector3(1.05, 1.05, 1.05), 0.001, "primary Head scale carries head_size")
	_check_vec(p_arm_scale, Vector3(1.0, 1.10, 1.0), 0.001, "primary Upper_Arm scale carries limb_length along Y")
	_check_vec(p_leg_scale, Vector3(1.0, 1.10, 1.0), 0.001, "primary Tigh scale carries limb_length along Y")
	await rig.get_guards()[1].modification_processed
	var s_root_scale := sec.get_bone_pose_scale(s_root_idx)
	var s_head_scale := sec.get_bone_pose_scale(s_head_idx)
	var s_arm_scale := sec.get_bone_pose_scale(s_arm_idx)
	var s_leg_scale := sec.get_bone_pose_scale(s_leg_idx)
	_check_vec(s_root_scale, Vector3(0.95, 1.10, 0.95), 0.001, "secondary Root scale committed in its modifier pass")
	_check_vec(s_head_scale, Vector3(1.05, 1.05, 1.05), 0.001, "secondary Head scale committed in its modifier pass")
	_check_vec(s_arm_scale, Vector3(1.0, 1.10, 1.0), 0.001, "secondary Upper_Arm scale committed")
	_check_vec(s_leg_scale, Vector3(1.0, 1.10, 1.0), 0.001, "secondary Tigh scale committed")
	var leg_ext := app.get_last_leg_extension()
	_check(leg_ext > 0.005 and leg_ext <= 0.2, "leg extension offset computed (%.4f m)" % leg_ext)
	_check_close(rig.position.y, leg_ext, 0.0001, "ModelPivot visual offset follows leg extension")
	var capsule := (player.get_node("CollisionShape3D") as CollisionShape3D).shape as CapsuleShape3D
	_check(capsule != null and capsule.height > 1.85 and capsule.radius < 0.30, "collision capsule height/radius follow body parameters")
	_check(cam.follow_target_height > 1.35, "camera follow target height follows taller body")
	# Stabilize: guard frames must not compound scales tick after tick.
	await _guard_frames(3)
	await rig.get_guards()[0].modification_processed
	_check_vec(primary.get_bone_pose_scale(p_root_idx), Vector3(0.95, 1.10, 0.95), 0.001, "Root scale remains stable across frames")
	_check_vec(primary.get_bone_pose_scale(p_head_idx), Vector3(1.05, 1.05, 1.05), 0.001, "Head scale remains stable across frames")
	await rig.get_guards()[1].modification_processed
	_check_vec(sec.get_bone_pose_scale(s_head_idx), Vector3(1.05, 1.05, 1.05), 0.001, "secondary Head scale remains stable across frames")
	app.ResetAppearance()
	await _guard_frames(2)
	await rig.get_guards()[0].modification_processed
	_check_vec(primary.get_bone_pose_scale(p_root_idx), Vector3.ONE, 0.001, "reset appearance restores Root scale")
	await rig.get_guards()[1].modification_processed
	_check_vec(sec.get_bone_pose_scale(s_root_idx), Vector3.ONE, 0.001, "reset appearance restores secondary Root scale")

	# Secondary motion toggle touches modifiers on both skeletons.
	_check(rig.is_secondary_enabled(), "secondary motion enabled by default")
	var secondary_nodes := rig.get_secondary_nodes()
	_check(not secondary_nodes.is_empty(), "rig exposes secondary motion modifiers")
	_expect(rig.SetSecondaryEnabled(false), CharacterCommandResult.Status.ACCEPTED, &"secondary_motion", "SetSecondaryEnabled(false) accepted")
	_check(not rig.is_secondary_enabled(), "secondary flag false after disable")
	var all_inactive := true
	for node in secondary_nodes:
		if is_instance_valid(node) and "active" in node and bool(node.get("active")):
			all_inactive = false
	_check(all_inactive, "all secondary modifiers inactive while disabled")
	_expect(rig.SetSecondaryEnabled(true), CharacterCommandResult.Status.ACCEPTED, &"secondary_motion", "SetSecondaryEnabled(true) accepted")
	_check(rig.is_secondary_enabled(), "secondary flag true after enable")
	var all_active := true
	for node in secondary_nodes:
		if is_instance_valid(node) and "active" in node and not bool(node.get("active")):
			all_active = false
	_check(all_active, "all secondary modifiers active again")

	# ResetPose clears manual joints, IK, feet and look-at on both guards.
	rig.SetJointPose(&"Head", Vector3(30, 0, 0))
	rig.Reach(&"left", reachable_target)
	rig.SetFootPlacementEnabled(true)
	rig.SetFootTarget(&"left", foot_target_l)
	rig.LookAt(look_target)
	await _guard_frames(1)
	_expect(rig.ResetPose(), CharacterCommandResult.Status.ACCEPTED, &"pose_reset", "ResetPose accepted")
	_check(primary_guard.manual_rotations.is_empty() and secondary_guard.manual_rotations.is_empty(), "ResetPose clears manual deltas on both guards")
	_check(rig.GetDebugChains().is_empty(), "ResetPose clears all IK chains immediately")
	_check(rig.GetLookTargetPaths().get("manual") == false, "ResetPose restores automatic look-at")
	_check(rig.is_foot_placement_enabled(), "ResetPose keeps the foot placement feature toggle")
	rig.SetFootPlacementEnabled(false)
	_check(rig.GetDebugChains().is_empty(), "disabling foot placement after reset clears automatic chains")
	await _guard_frames(2)
	_check(rig.GetJointState(&"Head").get("within_limit") == true, "joints remain valid after ResetPose")
	_check(rig.GetDebugChains().is_empty(), "no chains re-added after foot placement disabled")
	await _reset_player(true)
	_section_done()


func _test_appearance() -> void:
	_section("Appearance registry, slots, tints, body parameters, morphs, presets and persistence")
	await _reset_player(true)
	await _guard_frames(2)
	app.ResetAppearance()
	await _guard_frames(2)

	# Stable registry and asset provenance validation.
	var slots := app.get_slots()
	_check(Array(slots) == AppearanceManager.SLOTS, "appearance exposes the seven required slots in order")
	var defaults := {&"body": &"rosalie_body", &"face": &"rosalie_face", &"hair": &"rosalie_hair", &"upper_clothing": &"rosalie_upper_outfit", &"lower_clothing": &"rosalie_lower_outfit", &"footwear": &"rosalie_boots", &"accessory": &"none"}
	for slot_name in AppearanceManager.SLOTS:
		var slot := StringName(slot_name)
		var ids := app.get_asset_ids(slot)
		_check(ids.size() >= 1, "slot '%s' has at least one stable asset id" % slot_name)
		_check(app.get_equipped(slot) == defaults[slot], "slot '%s' default equipped id is stable" % slot_name)
		var default_asset := app.get_asset(slot, defaults[slot])
		_check(default_asset != null and default_asset.id == defaults[slot] and default_asset.slot == slot, "default asset#pragma metadata resolves for '%s'" % slot_name)
		if default_asset != null:
			_check(not default_asset.license.is_empty() and not default_asset.provenance.is_empty(), "asset '%s' documents license/provenance" % String(default_asset.id))
			if slot != &"accessory":
				_check(default_asset.kind == &"authored" and default_asset.replaceable == false and default_asset.required_slot == true, "authored slot '%s' is required/non-replaceable" % slot_name)
	var accessory_ids := app.get_asset_ids(&"accessory")
	_check(accessory_ids.has(&"none") and accessory_ids.has(&"test_ribbon_crimson") and accessory_ids.has(&"test_ribbon_azure"), "accessory slot exposes empty and two original test ribbons")
	for ribbon_id in [&"test_ribbon_crimson", &"test_ribbon_azure"]:
		var ribbon := app.get_asset(&"accessory", ribbon_id)
		_check(ribbon != null and ribbon.kind == &"test_original" and ribbon.replaceable and ribbon.generator == &"ribbon", "test ribbon '%s' is procedural and replaceable" % String(ribbon_id))
		_check(ribbon != null and ribbon.license.contains("MIT") and ribbon.provenance.contains("primitive"), "test ribbon '%s' has honest MIT/primitive provenance" % String(ribbon_id))
	_expect(app.ValidateAsset(&"rosalie_body"), CharacterCommandResult.Status.ACCEPTED, &"asset_valid", "ValidateAsset accepts authored body id")
	_expect(app.ValidateAsset(&"test_ribbon_crimson"), CharacterCommandResult.Status.ACCEPTED, &"asset_valid", "ValidateAsset finds accessory by id")
	_expect(app.ValidateAsset(&"none", &"accessory"), CharacterCommandResult.Status.ACCEPTED, &"asset_valid", "ValidateAsset accepts empty accessory")
	_expect(app.ValidateAsset(&"rosalie_body", &"accessory"), CharacterCommandResult.Status.BLOCKED, &"asset_not_found", "ValidateAsset rejects wrong slot")
	_expect(app.ValidateAsset(&"not_an_asset"), CharacterCommandResult.Status.BLOCKED, &"asset_not_found", "ValidateAsset rejects unknown asset")
	var contract := app.get_contract()
	_check(contract != null and contract.bone_count == 141 and contract.version == SkeletonContract.CURRENT_VERSION and contract.fingerprint.length() == 64, "skeleton contract records shared bone count/version and SHA-256 rest fingerprint")
	_check(app.get_primary_skeleton() != null and app.get_primary_skeleton().get_bone_count() == 141, "appearance binds primary skeleton contract")

	# Authored slots reject replacement/removal honestly; accessory swaps for real.
	_expect(app.Equip(&"body", &"rosalie_body"), CharacterCommandResult.Status.ACCEPTED, &"already_equipped", "equipping current authored asset is idempotent")
	_expect(app.Equip(&"body", &"test_ribbon_crimson"), CharacterCommandResult.Status.BLOCKED, &"asset_not_found", "authored slot has no ribbon asset")
	_expect(app.Unequip(&"body"), CharacterCommandResult.Status.UNSUPPORTED, &"required_slot", "Unequip rejects required authored slot")
	_expect(app.Equip(&"unknown_slot", &"none"), CharacterCommandResult.Status.UNSUPPORTED, &"unknown_slot", "Equip rejects unknown slot")
	_expect(app.Unequip(&"unknown_slot"), CharacterCommandResult.Status.UNSUPPORTED, &"unknown_slot", "Unequip rejects unknown slot")
	_expect(app.Equip(&"accessory", &"none"), CharacterCommandResult.Status.ACCEPTED, &"already_unequipped", "empty accessory unequip is idempotent")
	_check(app.get_accessory_meshes().is_empty(), "no accessory meshes before equip")
	_expect(app.Equip(&"accessory", &"test_ribbon_crimson"), CharacterCommandResult.Status.ACCEPTED, &"equipped", "equip crimson ribbon accepted")
	_check(app.get_equipped(&"accessory") == &"test_ribbon_crimson", "crimson ribbon equipped id recorded")
	var crimson_meshes := app.get_accessory_meshes()
	_check(crimson_meshes.size() == 10, "crimson ribbon creates five pieces on both LOD skeletons (got %d)" % crimson_meshes.size())
	var attachments_by_parent := {}
	for mesh_node in crimson_meshes:
		_check(is_instance_valid(mesh_node) and mesh_node.is_in_group(&"character_accessory"), "ribbon piece is valid and in character_accessory group")
		var parent := mesh_node.get_parent()
		if parent is BoneAttachment3D:
			attachments_by_parent[parent.get_parent()] = parent.bone_name
		if mesh_node.material_override is StandardMaterial3D:
			_check((mesh_node.material_override as StandardMaterial3D).albedo_color.is_equal_approx(Color(0.78, 0.12, 0.16, 1.0)), "crimson ribbon material uses asset color")
	var crimson_attachments := 0
	for skey in attachments_by_parent:
		if attachments_by_parent[skey] == &"Head":
			crimson_attachments += 1
	_check(crimson_attachments == 2 and attachments_by_parent.has(rig.get_primary_skeleton()) and attachments_by_parent.has(rig.get_secondary_skeleton()), "ribbon attaches to Head on both LOD skeletons")
	# LOD partition: first five high-only, next five low-only at MEDIUM ranges.
	var high_ribbon := 0
	var low_ribbon := 0
	for mesh_node in crimson_meshes:
		if mesh_node.visibility_range_end > 0.0 and is_zero_approx(mesh_node.visibility_range_begin):
			high_ribbon += 1
		elif mesh_node.visibility_range_begin > 0.0 and is_zero_approx(mesh_node.visibility_range_end):
			low_ribbon += 1
	_check(high_ribbon == 5 and low_ribbon == 5, "ribbon pieces split 5 high / 5 low LOD ranges")
	_expect(app.Equip(&"accessory", &"test_ribbon_crimson"), CharacterCommandResult.Status.ACCEPTED, &"already_equipped", "re-equipping same ribbon is idempotent")
	_check(app.get_accessory_meshes().size() == 10, "idempotent ribbon equip keeps 10 pieces")
	_expect(app.Equip(&"accessory", &"test_ribbon_azure"), CharacterCommandResult.Status.ACCEPTED, &"equipped", "swap to azure ribbon accepted")
	await _wait_process(2)
	_check(app.get_equipped(&"accessory") == &"test_ribbon_azure" and app.get_accessory_meshes().size() == 10, "azure ribbon swapped with 10 pieces")
	var azure_color_ok := true
	for mesh_node in app.get_accessory_meshes():
		if not (mesh_node.material_override is StandardMaterial3D) or not (mesh_node.material_override as StandardMaterial3D).albedo_color.is_equal_approx(Color(0.12, 0.40, 0.82, 1.0)):
			azure_color_ok = false
	_check(azure_color_ok, "azure ribbon uses azure material color")
	_check(root.get_tree().get_nodes_in_group(&"character_accessory").size() == 10, "old crimson nodes left the character_accessory group after swap")
	_expect(app.Equip(&"accessory", &"none"), CharacterCommandResult.Status.ACCEPTED, &"unequipped", "empty accessory slot accepted")
	await _wait_process(2)
	_check(app.get_equipped(&"accessory") == &"none" and app.get_accessory_meshes().is_empty() and root.get_tree().get_nodes_in_group(&"character_accessory").is_empty(), "removing accessory clears generated nodes and group")
	_expect(app.Unequip(&"accessory"), CharacterCommandResult.Status.ACCEPTED, &"already_unequipped", "removing already empty accessory idempotent")

	# Colors override authored shader materials without editing originals.
	_check(app.get_color(&"hair").is_equal_approx(Color.WHITE) and app.get_material_override_count(&"hair") == 0, "tints default to neutral white with no overrides")
	var hair_color := Color(1.0, 0.55, 0.72, 1.0)
	_expect(app.SetColor(&"hair", hair_color), CharacterCommandResult.Status.ACCEPTED, &"color_set", "SetColor hair accepted")
	_check(app.get_color(&"hair").is_equal_approx(hair_color) and app.get_material_override_count(&"hair") > 0, "hair tint recorded and overrides material")
	var hair_high := rig.get_visuals().find_child("Hair_Highpoly", true, false) as MeshInstance3D
	var hair_override := hair_high.get_surface_override_material(0) as ShaderMaterial if hair_high != null else null
	_check(hair_override != null and hair_override.shader != null and hair_override.shader.resource_path == AppearanceManager.TINT_SHADER_PATH, "hair override uses tint-capable cell shader copy")
	_check(hair_override != null and (hair_override.get_shader_parameter("albedo_color") as Color).is_equal_approx(hair_color), "hair override carries albedo_color tint parameter")
	var original_hair_material := hair_high.mesh.surface_get_material(0) if hair_high != null and hair_high.mesh != null else null
	_check(original_hair_material != null and original_hair_material.resource_path.ends_with("Hair_Material.tres"), "original authored hair material resource remains the mesh source")
	_expect(app.SetColor(&"eyes", Color(1.0, 0.85, 0.45, 1.0)), CharacterCommandResult.Status.ACCEPTED, &"color_set", "SetColor eyes accepted")
	_expect(app.SetColor(&"skin", Color(1.0, 0.9, 0.82, 1.0)), CharacterCommandResult.Status.ACCEPTED, &"color_set", "SetColor skin accepted")
	_check(app.get_material_override_count(&"eyes") > 0 and app.get_material_override_count(&"skin") > 0, "eye and skin tints override matching surfaces")
	_expect(app.SetColor(&"hat", Color.WHITE), CharacterCommandResult.Status.UNSUPPORTED, &"unknown_color_channel", "unknown tint channel rejected")
	_expect(app.SetColor(&"hair", Color(NAN, 0.5, 0.5, 1.0)), CharacterCommandResult.Status.BLOCKED, &"invalid_color", "non-finite tint rejected")
	var clamped_tint := app.SetColor(&"hair", Color(2.5, -1.0, 0.5, 0.2))
	_expect(clamped_tint, CharacterCommandResult.Status.CLAMPED, &"color_clamped", "out-of-range tint clamped")
	_check(app.get_color(&"hair").is_equal_approx(Color(2.0, 0.0, 0.5, 1.0)) and is_equal_approx(float(clamped_tint.context.get("color", Color.BLACK).a), 1.0), "clamped tint applied [0,2] with alpha 1")
	_expect(app.SetColor(&"hair", Color.WHITE), CharacterCommandResult.Status.ACCEPTED, &"color_set", "neutral hair tint accepted")
	_check(app.get_material_override_count(&"hair") == 0, "neutral tint clears hair override count")
	var neutral_hair_override := hair_high.get_surface_override_material(0) as ShaderMaterial if hair_high != null else null
	_check(neutral_hair_override != null and neutral_hair_override.get_meta(&"render_fix", &"") == &"opaque_cell" and neutral_hair_override.get_shader_parameter("albedo_color") != null and (neutral_hair_override.get_shader_parameter("albedo_color") as Color).is_equal_approx(Color.WHITE), "neutral tint keeps no-ALPHA render variant and resets tint to white")
	_check(hair_high != null and hair_high.mesh != null and hair_high.mesh.surface_get_material(0).resource_path == "res://assets/Rosalie_Blackwood/materials/Hair_Material.tres", "neutral tint leaves authored hair material untouched")
	_expect(app.SetColor(&"eyes", Color.WHITE), CharacterCommandResult.Status.ACCEPTED, &"color_set", "eyes tint reset")
	_expect(app.SetColor(&"skin", Color.WHITE), CharacterCommandResult.Status.ACCEPTED, &"color_set", "skin tint reset")
	_check(app.get_material_override_count(&"eyes") == 0 and app.get_material_override_count(&"skin") == 0, "all neutral tints clear override counts")

	# Bounded body parameters synchronize both guards, model pivot and capsule.
	_check(app.get_body_parameters().values().all(func(v: Variant) -> bool: return is_equal_approx(float(v), 1.0)), "body parameters default to 1")
	_expect(app.SetBodyParameter(&"height", NAN), CharacterCommandResult.Status.BLOCKED, &"invalid_parameter_value", "SetBodyParameter rejects NaN")
	_expect(app.SetBodyParameter(&"tail_length", 1.0), CharacterCommandResult.Status.UNSUPPORTED, &"unknown_body_parameter", "SetBodyParameter rejects unknown parameter")
	var height_clamped := app.SetBodyParameter(&"height", 9.0)
	_expect(height_clamped, CharacterCommandResult.Status.CLAMPED, &"parameter_clamped", "height clamps high")
	_check(is_equal_approx(float(app.get_body_parameters().get("height", 0.0)), 1.15) and is_equal_approx(float(height_clamped.context.get("applied", 0.0)), 1.15), "height clamped to upper bound 1.15")
	_expect(app.SetBodyParameter(&"limb_length", 0.1), CharacterCommandResult.Status.CLAMPED, &"parameter_clamped", "limb_length clamps low")
	_expect(app.SetBodyParameter(&"body_width", 3.0), CharacterCommandResult.Status.CLAMPED, &"parameter_clamped", "body_width clamps high")
	_expect(app.SetBodyParameter(&"head_size", 0.1), CharacterCommandResult.Status.CLAMPED, &"parameter_clamped", "head_size clamps low")
	var current_params := app.get_body_parameters()
	_check(is_equal_approx(float(current_params["height"]), 1.15) and is_equal_approx(float(current_params["limb_length"]), 0.85) and is_equal_approx(float(current_params["body_width"]), 1.15) and is_equal_approx(float(current_params["head_size"]), 0.80), "all four body parameters hold clamped bounds")
	_check(app.get_last_leg_extension() < 0.0 and app.get_last_leg_extension() >= -0.12, "shorter limbs offset root negatively within clamp")
	var capsule_shape := (player.get_node("CollisionShape3D") as CollisionShape3D).shape as CapsuleShape3D
	_check(capsule_shape != null and is_equal_approx(capsule_shape.height, 1.72 * 1.15 + app.get_last_leg_extension()) and is_equal_approx(capsule_shape.radius, 0.30 * 1.15), "capsule synchronized with clamped body parameters (height=%.3f radius=%.3f)" % [capsule_shape.height if capsule_shape != null else -1.0, capsule_shape.radius if capsule_shape != null else -1.0])
	_expect(app.ResetAppearance(), CharacterCommandResult.Status.ACCEPTED, &"state_valid", "ResetAppearance restores built-in defaults")
	await _guard_frames(2)
	_check(is_equal_approx(app.get_last_leg_extension(), 0.0) and is_zero_approx(rig.position.y), "reset body state clears leg extension and pivot offset")
	_check(app.get_body_parameters().values().all(func(v: Variant) -> bool: return is_equal_approx(float(v), 1.0)), "reset restores all body parameters to 1")

	# Facial morphs map only to actual imported blend shapes; Basis is reserved.
	var face := rig.get_face_animator()
	_check(face != null, "FaceAnimator exists on rig")
	var morph_names := face.get_morph_shapes() if face != null else PackedStringArray()
	_check(morph_names.size() == 34, "exactly 34 imported morph shapes exposed (got %d)" % morph_names.size())
	_check(morph_names.has("Mounth_Smile") and not morph_names.has("Basis") and not face.has_morph_shape(&"Basis"), "Mounth_Smile exposed; Basis excluded")
	var high_body := rig.get_visuals().find_child("Body_Highpoly", true, false) as MeshInstance3D
	var low_body := rig.get_visuals().find_child("Body_Lowpoly", true, false) as MeshInstance3D
	_check(high_body != null and high_body.mesh != null and high_body.mesh.get_blend_shape_count() == 34, "high-poly body contains the 34 imported blend shapes")
	_check(low_body != null and low_body.mesh != null and low_body.mesh.get_blend_shape_count() == 0, "low-poly body has no blend shapes")
	var old_fade := face.fade_speed if face != null else 6.0
	if face != null:
		face.fade_speed = 10000.0
	_expect(app.SetBodyParameter(&"morph:Basis", 0.5), CharacterCommandResult.Status.BLOCKED, &"reserved_morph", "morph:Basis rejected as reserved")
	_expect(app.SetBodyParameter(&"morph:NotARealShape", 0.5), CharacterCommandResult.Status.BLOCKED, &"unknown_morph", "unknown facial morph rejected")
	_expect(app.SetBodyParameter(&"morph:Mounth_Smile", 0.65), CharacterCommandResult.Status.ACCEPTED, &"morph_set", "Mounth_Smile 0.65 accepted")
	_check(is_equal_approx(float(app.get_morphs().get("Mounth_Smile", 0.0)), 0.65), "morph weight recorded in state")
	await _wait_process(3)
	var smile_idx: int = -1
	if high_body != null and high_body.mesh != null:
		for shape_i in high_body.mesh.get_blend_shape_count():
			if high_body.mesh.get_blend_shape_name(shape_i) == "Mounth_Smile":
				smile_idx = shape_i
				break
	var smile_value: float = -1.0
	if high_body != null and smile_idx >= 0:
		smile_value = high_body.get_blend_shape_value(smile_idx)
	_check(smile_idx >= 0 and smile_value >= 0.64, "manual morph reaches high-poly blend shape (value=%.2f)" % smile_value)
	var smile_clamped := app.SetBodyParameter(&"morph:Mounth_Smile", 2.0)
	_expect(smile_clamped, CharacterCommandResult.Status.CLAMPED, &"morph_clamped", "morph weight above 1 clamps")
	_check(is_equal_approx(float(app.get_morphs().get("Mounth_Smile", 0.0)), 1.0), "clamped morph weight stored as 1")
	_expect(app.SetBodyParameter(&"morph:Mounth_Smile", 0.0), CharacterCommandResult.Status.ACCEPTED, &"morph_set", "morph zero accepted")
	_check(not app.get_morphs().has("Mounth_Smile"), "zero morph removes active morph entry")
	if face != null:
		face.fade_speed = old_fade

	# Versioned presets, migration, transactional rejection and data-only save/load.
	var preset_ids := app.get_preset_ids()
	_check(preset_ids.has("default") and preset_ids.has("test_styled"), "versioned presets default/test_styled are discoverable")
	_expect(app.LoadPreset(&"missing_preset"), CharacterCommandResult.Status.BLOCKED, &"preset_not_found", "unknown preset rejected")
	_expect(app.LoadPreset(&"../escape"), CharacterCommandResult.Status.BLOCKED, &"invalid_preset_id", "unsafe preset id rejected")
	var styled := app.LoadPreset(&"test_styled")
	_expect(styled, CharacterCommandResult.Status.ACCEPTED, &"preset_loaded", "test_styled preset loads cleanly")
	_check(app.get_active_preset_id() == &"test_styled" and String(app.get_state().get("id")) == "test_styled", "active preset id tracks loaded preset")
	var styled_params := app.get_body_parameters()
	_check(is_equal_approx(float(styled_params["height"]), 1.05) and is_equal_approx(float(styled_params["limb_length"]), 1.04) and is_equal_approx(float(styled_params["head_size"]), 1.06), "styled preset body parameters applied")
	_check(is_equal_approx(float(app.get_morphs().get("Mounth_Smile", 0.0)), 0.65), "styled preset facial morph applied")
	_check(app.get_color(&"hair").is_equal_approx(Color(1.0, 0.78, 0.86, 1.0)) and app.get_color(&"eyes").is_equal_approx(Color(1.0, 0.86, 0.55, 1.0)), "styled preset tints applied")
	_check(app.get_equipped(&"accessory") == &"test_ribbon_crimson" and app.get_accessory_meshes().size() == 10, "styled preset equips crimson ribbon on both LODs")
	_check(app.get_material_override_count(&"hair") > 0 and app.get_material_override_count(&"eyes") > 0, "styled preset material overrides active")
	var before_bad := app.get_state()
	var bad_equipment := app.get_state()
	(bad_equipment["equipment"] as Dictionary)["accessory"] = "missing_ribbon"
	_expect(app.SetAppearance(bad_equipment), CharacterCommandResult.Status.BLOCKED, &"asset_not_found", "invalid equipment state rejected")
	_check(JSON.stringify(app.get_state()) == JSON.stringify(before_bad), "failed SetAppearance leaves previous appearance untouched")
	for bad_version in [1.5, "abc", null]:
		var bad_schema := app.get_state()
		bad_schema["schema_version"] = bad_version
		_expect(app.SetAppearance(bad_schema), CharacterCommandResult.Status.BLOCKED, &"unsupported_schema", "schema_version '%s' rejected" % str(bad_version))
		_check(JSON.stringify(app.get_state()) == JSON.stringify(before_bad), "rejected schema leaves appearance untouched")
	var bad_morph := app.get_state()
	(bad_morph["parameters"] as Dictionary)["morphs"] = {"Mounth_Smile": 0.2, "NoMorphHere": 0.4}
	_expect(app.SetAppearance(bad_morph), CharacterCommandResult.Status.BLOCKED, &"unknown_morph", "state with unknown morph rejected transactionally")
	_check(JSON.stringify(app.get_state()) == JSON.stringify(before_bad), "unknown morph rejection preserves state")
	# Legacy pre-versioned state migrates with CLAMPED; numeric version 0 too.
	var legacy := app.get_state()
	legacy.erase("schema_version")
	legacy["id"] = "legacy_state"
	var legacy_result := app.SetAppearance(legacy)
	_expect(legacy_result, CharacterCommandResult.Status.CLAMPED, &"state_migrated", "missing schema_version migrates as clamped outcome")
	_check(int(app.get_state().get("schema_version", -1)) == 1 and app.get_active_preset_id() == &"legacy_state", "migrated legacy state applied as v1")
	var v0 := app.get_state()
	v0["schema_version"] = 0
	v0["id"] = "v0_state"
	_expect(app.SetAppearance(v0), CharacterCommandResult.Status.CLAMPED, &"state_migrated", "schema version 0 migrates as clamped outcome")
	_expect(app.LoadPreset(&"default"), CharacterCommandResult.Status.ACCEPTED, &"preset_loaded", "default preset reloads cleanly")
	_check(app.get_equipped(&"accessory") == &"none" and app.get_accessory_meshes().is_empty(), "default preset clears accessory")
	_check(app.get_color(&"hair").is_equal_approx(Color.WHITE) and app.get_material_override_count(&"hair") == 0, "default preset clears tint overrides")
	_check(app.get_morphs().is_empty() and app.get_active_preset_id() == &"default", "default preset clears morphs and sets active id")

	# Custom state saved to data-only JSON and loaded back.
	var temp_save := "user://test_foundation_appearance.json"
	var bad_json_path := "user://test_foundation_bad.json"
	var bad_schema_path := "user://test_foundation_bad_schema.json"
	for path_to_remove in [temp_save, bad_json_path, bad_schema_path]:
		if FileAccess.file_exists(path_to_remove):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path_to_remove))
	_expect(app.Save(""), CharacterCommandResult.Status.BLOCKED, &"invalid_path", "Save rejects empty path")
	_expect(app.Save("relative.json"), CharacterCommandResult.Status.BLOCKED, &"invalid_path", "Save rejects relative non-user path")
	var custom_state := app.get_state()
	(custom_state["parameters"] as Dictionary)["height"] = 1.10
	(custom_state["parameters"] as Dictionary)["limb_length"] = 1.05
	(custom_state["parameters"] as Dictionary)["body_width"] = 0.92
	(custom_state["parameters"] as Dictionary)["head_size"] = 1.08
	custom_state["parameters"]["morphs"] = {"Mounth_Smile": 0.4}
	custom_state["colors"]["skin"] = [1.0, 0.9, 0.82, 1.0]
	custom_state["equipment"]["accessory"] = "test_ribbon_azure"
	_expect(app.SetAppearance(custom_state, &"custom_test"), CharacterCommandResult.Status.ACCEPTED, &"state_valid", "custom appearance state applied")
	var saved := app.Save(temp_save)
	_expect(saved, CharacterCommandResult.Status.ACCEPTED, &"saved", "custom appearance saved as JSON")
	_check(FileAccess.file_exists(temp_save), "custom save file exists")
	var saved_text := FileAccess.get_file_as_string(temp_save)
	var parsed_save: Variant = JSON.parse_string(saved_text)
	_check(parsed_save is Dictionary and int((parsed_save as Dictionary).get("schema_version", -1)) == 1, "saved JSON is schema v1 object")
	_check(parsed_save is Dictionary and (parsed_save as Dictionary).get("equipment", {}).get("accessory", "") == "test_ribbon_azure", "saved JSON records accessory id")
	_check(parsed_save is Dictionary and is_equal_approx(float((parsed_save as Dictionary).get("parameters", {}).get("height", 0.0)), 1.10), "saved JSON records body parameter values")
	_check(not saved_text.contains("\"script\"") and not saved_text.contains("Object"), "saved JSON is data-only with no scripts/resources")
	_expect(app.ResetAppearance(), CharacterCommandResult.Status.ACCEPTED, &"state_valid", "appearance reset before load")
	_check(JSON.stringify(app.get_state()) != JSON.stringify(custom_state), "reset changed state before loading save")
	var loaded := app.Load(temp_save)
	_expect(loaded, CharacterCommandResult.Status.ACCEPTED, &"loaded", "custom save loads cleanly")
	_check(app.get_active_preset_id() == &"custom_test" and String(app.get_state().get("id")) == "custom_test", "loaded save restores custom preset id")
	_check(is_equal_approx(float(app.get_body_parameters()["height"]), 1.10) and app.get_equipped(&"accessory") == &"test_ribbon_azure", "loaded save restores parameters and accessory")
	_check(app.get_color(&"skin").is_equal_approx(Color(1.0, 0.9, 0.82, 1.0)) and is_equal_approx(float(app.get_morphs().get("Mounth_Smile", 0.0)), 0.4), "loaded save restores colors and morphs")
	_check(app.get_accessory_meshes().size() == 10, "loaded save rebuilds azure ribbon on both LODs")
	_expect(app.SetColor(&"hair", Color(0.5, 0.5, 0.5, 1.0)), CharacterCommandResult.Status.ACCEPTED, &"color_set", "state mutated before failed loads")
	var state_before_failures := app.get_state()
	_expect(app.Load("user://does_not_exist_foundation.json"), CharacterCommandResult.Status.BLOCKED, &"save_not_found", "missing save rejected")
	var bad_file := FileAccess.open(bad_json_path, FileAccess.WRITE)
	bad_file.store_string("{ this is not valid json")
	bad_file.close()
	_expect(app.Load(bad_json_path), CharacterCommandResult.Status.BLOCKED, &"invalid_save", "malformed JSON save rejected")
	var bad_schema_save := app.get_state()
	bad_schema_save["schema_version"] = 1.5
	var bad_schema_file := FileAccess.open(bad_schema_path, FileAccess.WRITE)
	bad_schema_file.store_string(JSON.stringify(bad_schema_save))
	bad_schema_file.close()
	_expect(app.Load(bad_schema_path), CharacterCommandResult.Status.BLOCKED, &"invalid_save", "unsupported schema save rejected")
	_check(JSON.stringify(app.get_state()) == JSON.stringify(state_before_failures), "rejected loads/saves leave current appearance untouched")
	# Clamped load preserves clamped outcome and reason.
	var clamped_state := app.get_state()
	clamped_state["parameters"]["height"] = 99.0
	clamped_state["parameters"]["morphs"] = {"Mounth_Smile": 5.0}
	var clamped_file := FileAccess.open(temp_save, FileAccess.WRITE)
	clamped_file.store_string(JSON.stringify(clamped_state))
	clamped_file.close()
	var clamped_load := app.Load(temp_save)
	_expect(clamped_load, CharacterCommandResult.Status.CLAMPED, &"loaded_clamped", "load clamps out-of-range values with loaded_clamped")
	_check(is_equal_approx(float(app.get_body_parameters()["height"]), 1.15) and is_equal_approx(float(app.get_morphs().get("Mounth_Smile", 0.0)), 1.0), "clamped load applies bounded values")
	for path_to_remove in [temp_save, bad_json_path, bad_schema_path]:
		if FileAccess.file_exists(path_to_remove):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path_to_remove))
	app.ResetAppearance()
	await _guard_frames(2)
	_section_done()


func _test_visibility_controls() -> void:
	_section("Model & Clothing visibility, surface concealment, accessories and persistence")
	await _reset_player(true)
	perf.SetAccessoriesVisible(true)
	await _wait_process(1)
	var visuals := rig.get_visuals()
	var manager := rig.get_material_manager()
	var vis := app.get_visibility_manager()
	var body_hi := visuals.find_child("Body_Highpoly", true, false) as MeshInstance3D
	var body_lo := visuals.find_child("Body_Lowpoly", true, false) as MeshInstance3D
	var hair_hi := visuals.find_child("Hair_Highpoly", true, false) as MeshInstance3D
	var hair_lo := visuals.find_child("Hair_Lowpoly", true, false) as MeshInstance3D
	var cape_hi := visuals.find_child("Cloth_Highpoly_005", true, false) as MeshInstance3D
	var cape_lo := visuals.find_child("Cloth_Lowpoly_012", true, false) as MeshInstance3D
	if not _check(vis != null and manager != null and body_hi != null and body_lo != null and hair_hi != null and hair_lo != null and cape_hi != null and cape_lo != null, "visibility managers and authored target nodes resolve"):
		_section_done()
		return
	var primary := rig.get_primary_skeleton()
	var face := rig.get_face_animator()
	var loco := player.get_locomotion()
	var initial_ids := _capture_character_material_ids(visuals)
	_check(initial_ids.size() == 41, "41 managed material overrides cached before visibility tests")
	var all_ids := vis.get_ordered_ids()
	var leaf_ids := vis.get_leaf_ids()
	_check(all_ids.size() == 30 and leaf_ids.size() == 21, "visibility model exposes 30 hierarchy rows and 21 leaf parts")
	_check(vis.is_group(&"character") and vis.is_group(&"body") and vis.is_group(&"face") and vis.is_group(&"eyes") and vis.is_group(&"clothing") and vis.is_group(&"upper_clothing") and vis.is_group(&"lower_clothing") and vis.is_group(&"footwear") and vis.is_group(&"accessories"), "all 9 human-readable visibility groups exist")
	var labels_ok := true
	var hierarchy_issues: Array[String] = []
	for id in all_ids:
		var label := vis.get_label(id)
		if label.is_empty() or label.begins_with("Cloth_") or label.begins_with("Body_"):
			labels_ok = false
		var def := vis.get_item_definition(id)
		if String(def.get("description", "")).is_empty():
			hierarchy_issues.append("%s missing description" % String(id))
		if vis.is_group(id) and vis.get_descendant_leaves(id).is_empty():
			hierarchy_issues.append("%s has no leaves" % String(id))
		if vis.is_leaf(id):
			var kind := String(def.get("kind", ""))
			if kind == "surface":
				var targets: Dictionary = def.get("targets", {})
				for mesh_name in targets:
					var target := visuals.find_child(String(mesh_name), true, false) as MeshInstance3D
					if target == null or target.mesh == null:
						hierarchy_issues.append("%s missing surface mesh %s" % [String(id), String(mesh_name)])
						continue
					for surface_index in targets[mesh_name]:
						if int(surface_index) < 0 or int(surface_index) >= target.mesh.get_surface_count():
							hierarchy_issues.append("%s invalid surface %s[%s]" % [String(id), String(mesh_name), str(surface_index)])
			elif kind == "mesh":
				for node_name in (def.get("target_nodes", []) as Array):
					if visuals.find_child(String(node_name), true, false) == null:
						hierarchy_issues.append("%s missing mesh %s" % [String(id), String(node_name)])
	_check(labels_ok, "all visibility labels are human-readable (no raw Cloth_/Body_ names)")
	_check(hierarchy_issues.is_empty(), "every visibility leaf resolves to real authored targets (%s)" % ", ".join(hierarchy_issues.slice(0, 4)))
	_check(vis.get_summary().get("clothing_items", 0) == 13 and vis.get_summary().get("leaves", 0) == 21, "visibility summary reports 13 clothing pieces and 21 parts")
	var default_equipped_upper := app.get_equipped(&"upper_clothing")
	var default_bones := primary.get_bone_count()

	# Individual clothing visibility (paired high/low meshes) is separate from equipment.
	var cape_wrap_before := visuals.find_child("Cloth_Highpoly_001", true, false) as MeshInstance3D
	var cape_result := app.SetItemVisible(&"upper_cape", false)
	_expect(cape_result, CharacterCommandResult.Status.ACCEPTED, &"visibility_changed", "hiding Back cape accepts and emits visibility_changed")
	_check(int(cape_result.context.get("leaves_changed", 0)) == 1, "individual cape toggle changes exactly one leaf")
	_check(not cape_hi.visible and not cape_lo.visible, "hiding Back cape hides both paired high/low clothing meshes")
	_check(cape_hi.is_inside_tree() and cape_lo.is_inside_tree() and cape_hi.get_parent() != null, "hidden clothing nodes stay in the scene tree with rig bindings")
	_check(cape_wrap_before != null and cape_wrap_before.visible, "other clothing pieces remain visible")
	_check(app.get_equipped(&"upper_clothing") == default_equipped_upper, "hiding clothing does not unequip or alter equipment state")
	_check(app.get_visibility_group_state(&"upper_clothing") == "mixed" and app.get_visibility_group_state(&"clothing") == "mixed" and app.get_visibility_group_state(&"character") == "mixed", "ancestor groups report mixed state after hiding one garment")
	_check(int(app.get_visibility_summary().get("hidden_leaves", -1)) == 1 and int(app.get_visibility_summary().get("mixed_groups", -1)) == 3, "visibility summary counts one hidden leaf and three mixed groups")
	var cape_material := cape_hi.get_active_material(0) as ShaderMaterial
	_check(cape_material != null and cape_material.get_meta(&"render_fix", &"") == &"double_sided_cloth", "hidden cape keeps its culled-fixed opaque cloth material intact")
	_expect(app.SetItemVisible(&"upper_cape", false), CharacterCommandResult.Status.ACCEPTED, &"visibility_unchanged", "repeating hidden state reports visibility_unchanged")
	_expect(app.SetItemVisible(&"upper_clothing", false), CharacterCommandResult.Status.ACCEPTED, &"visibility_changed", "hiding Upper clothing group applies to its leaves")
	_check(vis.get_group_state_name(&"upper_clothing") == "off" and not vis.is_item_visible(&"upper_jacket") and not vis.is_item_visible(&"upper_cape"), "group hide turns off every upper garment")
	_check(vis.is_item_visible(&"lower_front_skirt") and vis.is_item_visible(&"footwear_boots"), "hiding upper clothing leaves lower garments visible")
	_expect(app.RestoreVisibilityDefaults(), CharacterCommandResult.Status.ACCEPTED, &"visibility_restored", "Restore Visibility resets all hidden pieces")
	_check(app.is_item_visible(&"upper_cape") and cape_hi.visible and cape_lo.visible, "restored cape is visible on both LODs")
	_expect(app.RestoreVisibilityDefaults(), CharacterCommandResult.Status.ACCEPTED, &"visibility_unchanged", "restoring defaults again reports visibility_unchanged")

	# Shared-mesh body/eye surfaces use reversible discard overrides and keep morphology.
	var eye_refs: Array[Material] = []
	for surface_index in [3, 4, 5]:
		eye_refs.append(body_hi.get_surface_override_material(surface_index))
	var skin_ref := body_hi.get_surface_override_material(0)
	_expect(app.SetItemVisible(&"eyes", false), CharacterCommandResult.Status.ACCEPTED, &"visibility_changed", "hiding Eyes group accepts")
	var eyes_hidden_ok := true
	for surface_index in [3, 4, 5]:
		var hi_mat := body_hi.get_surface_override_material(surface_index) as ShaderMaterial
		var lo_mat := body_lo.get_surface_override_material(surface_index) as ShaderMaterial
		if hi_mat == null or hi_mat.get_meta(&"render_fix", &"") != &"surface_discard" or not manager.is_surface_hidden(body_hi, surface_index):
			eyes_hidden_ok = false
		if lo_mat == null or lo_mat.get_meta(&"render_fix", &"") != &"surface_discard" or not manager.is_surface_hidden(body_lo, surface_index):
			eyes_hidden_ok = false
		if hi_mat != null and (hi_mat.shader == null or _shader_has_alpha_write(hi_mat.shader) or not hi_mat.shader.code.contains("discard")):
			eyes_hidden_ok = false
	_check(eyes_hidden_ok, "hiding Eyes discards eye shadow, iris and highlight surfaces on both body LODs")
	_check(int(manager.get_hidden_surface_count()) == 6 and int(manager.get_render_audit().get("concealed_surfaces", 0)) == 6, "hidden surface count reports 6 concealed surfaces")
	_check(not manager.is_surface_hidden(body_hi, 0) and body_hi.get_surface_override_material(0) == skin_ref, "other body surfaces remain drawn with cached overrides")
	_check(body_hi.mesh.get_surface_count() == 7 and body_hi.mesh.get_blend_shape_count() == 34 and primary.get_bone_count() == default_bones, "hiding eyes does not delete surfaces, blend shapes or skeleton bones")
	_check(loco != null and loco.get_current_animation() != &"", "animation keeps running while shared body surfaces are concealed")
	var audit_eyes_hidden := manager.get_render_audit()
	_check(int(audit_eyes_hidden.get("surfaces", 0)) == 41 and int(audit_eyes_hidden.get("opaque_alpha_writers", -1)) == 0 and int(audit_eyes_hidden.get("transparent_alpha_writers", -1)) == 4 and int(audit_eyes_hidden.get("outline_next_passes", 0)) == 31, "render audit classification and outlines unchanged while concealing surfaces")
	_check(app.get_visibility_group_state(&"eyes") == "off" and app.get_visibility_group_state(&"body") == "mixed" and app.get_visibility_group_state(&"character") == "mixed", "eyes off makes body and character groups mixed")
	_expect(app.SetItemVisible(&"eyes", true), CharacterCommandResult.Status.ACCEPTED, &"visibility_changed", "showing Eyes restores surfaces")
	var eyes_restored_ok := true
	for surface_index in [3, 4, 5]:
		if body_hi.get_surface_override_material(surface_index) != eye_refs[surface_index - 3]:
			eyes_restored_ok = false
		if manager.is_surface_hidden(body_hi, surface_index) or manager.is_surface_hidden(body_lo, surface_index):
			eyes_restored_ok = false
	_check(eyes_restored_ok and int(manager.get_hidden_surface_count()) == 0, "showing Eyes restores original cached transparent/opaque overrides exactly")
	var transparent_restored := body_hi.get_surface_override_material(3) as ShaderMaterial
	var glare_restored := body_hi.get_surface_override_material(5) as ShaderMaterial
	_check(transparent_restored != null and transparent_restored.get_meta(&"render_fix", &"") == &"transparent_eye" and transparent_restored.shader != null and transparent_restored.shader.resource_path == CharacterMaterialManager.TRANSPARENT_CELL_SHADER_PATH and _shader_has_alpha_write(transparent_restored.shader), "restored eye shadow still uses the transparent ALPHA-writing variant")
	_check(glare_restored != null and glare_restored.get_meta(&"render_fix", &"") == &"transparent_eye" and _shader_has_alpha_write(glare_restored.shader), "restored eye highlights still use the transparent ALPHA-writing variant")

	# Hair mesh visibility.
	_expect(app.SetItemVisible(&"hair", false), CharacterCommandResult.Status.ACCEPTED, &"visibility_changed", "hiding Hair accepts")
	_check(not hair_hi.visible and not hair_lo.visible and hair_hi.is_inside_tree() and hair_lo.is_inside_tree(), "Hair hides both LOD meshes without deleting nodes")
	_check(primary.get_bone_count() == default_bones and primary.get_node_or_null("Hair_Highpoly") == hair_hi, "skeleton and hair node bindings stay intact while hair is hidden")
	_expect(app.SetItemVisible(&"hair", true), CharacterCommandResult.Status.ACCEPTED, &"visibility_changed", "showing Hair accepts")
	_check(hair_hi.visible and hair_lo.visible, "both hair meshes show again")

	# Show All / Hide All covers every leaf, cloth node, hair, body surface and accessory state.
	_expect(app.SetAllVisible(false), CharacterCommandResult.Status.ACCEPTED, &"visibility_changed", "Hide All accepts")
	_check(int(app.get_visibility_summary().get("hidden_leaves", -1)) == 21 and int(app.get_visibility_summary().get("visible_leaves", -1)) == 0, "Hide All hides all 21 leaves")
	var all_cloth_hidden := true
	for clothing_def in vis.get_ordered_ids():
		if String(vis.get_item_definition(clothing_def).get("kind", "")) != "mesh" or String(clothing_def) == "hair":
			continue
		for node_name in (vis.get_item_definition(clothing_def).get("target_nodes", []) as Array):
			var mesh_node := visuals.find_child(String(node_name), true, false) as MeshInstance3D
			if mesh_node == null or mesh_node.visible:
				all_cloth_hidden = false
	_check(all_cloth_hidden, "Hide All hides all 26 paired clothing meshes")
	_check(not hair_hi.visible and not hair_lo.visible and int(manager.get_hidden_surface_count()) == 13, "Hide All hides hair and all 13 body/face/eye surfaces (7 high, 6 low)")
	_check(int(app.get_visibility_summary().get("mixed_groups", -1)) == 0 and vis.get_group_state_name(&"character") == "off", "Hide All leaves no mixed groups")
	_check(primary.get_bone_count() == default_bones and face != null and face.get_morph_shapes().size() == 34 and loco != null and loco.get_current_animation() != &"", "Hide All preserves skeleton, morphs and animation")
	_expect(app.SetAllVisible(true), CharacterCommandResult.Status.ACCEPTED, &"visibility_changed", "Show All accepts")
	_check(int(app.get_visibility_summary().get("hidden_leaves", -1)) == 0 and int(manager.get_hidden_surface_count()) == 0 and hair_hi.visible and cape_hi.visible, "Show All restores all meshes and concealed surfaces")
	_check(_material_ids_equal(initial_ids, _capture_character_material_ids(visuals)), "Show All restores all original cached material overrides")
	# Accessories: appearance visibility AND PerformanceManager global gate.
	app.ResetAppearance()
	perf.SetAccessoriesVisible(true)
	_expect(app.SetItemVisible(&"accessory_ribbon", false), CharacterCommandResult.Status.ACCEPTED, &"visibility_changed", "hiding equipped-ribbon choice accepts even before equipping")
	_expect(app.Equip(&"accessory", &"test_ribbon_crimson"), CharacterCommandResult.Status.ACCEPTED, &"equipped", "equipping crimson ribbon while its visibility is hidden succeeds")
	_check(app.get_accessory_meshes().size() == 10 and app.get_equipped(&"accessory") == &"test_ribbon_crimson", "equipped ribbon is still built (equipment separate from visibility)")
	var accessory_all_hidden := true
	for mesh in app.get_accessory_meshes():
		if mesh.visible:
			accessory_all_hidden = false
	_check(accessory_all_hidden, "newly equipped ribbon obeys saved appearance visibility")
	perf.SetAccessoriesVisible(true)
	_check(not (app.get_accessory_meshes()[0] as MeshInstance3D).visible, "PerformanceManager show-accessories cannot override appearance-hidden ribbon")
	_expect(app.SetItemVisible(&"accessory_ribbon", true), CharacterCommandResult.Status.ACCEPTED, &"visibility_changed", "showing ribbon visibility accepts")
	_check(app.get_accessory_meshes().size() == 10 and (app.get_accessory_meshes()[0] as MeshInstance3D).visible and app.get_equipped(&"accessory") == &"test_ribbon_crimson", "showing ribbon makes all 10 meshes visible without changing equipment")
	perf.SetAccessoriesVisible(false)
	var perf_hidden_ok := true
	for mesh in app.get_accessory_meshes():
		if mesh.visible:
			perf_hidden_ok = false
	_check(perf_hidden_ok, "PerformanceManager global accessory gate hides appearance-visible ribbon")
	perf.SetAccessoriesVisible(true)
	_check((app.get_accessory_meshes()[0] as MeshInstance3D).visible, "PerformanceManager gate restores appearance-visible ribbon")

	# Transactional validation and backward-compatible optional visibility schema.
	app.ResetAppearance()
	await _guard_frames(1)
	var before_state := JSON.stringify(app.get_state())
	_expect(app.SetAppearance({"schema_version": 1, "visibility": ["bad"]}), CharacterCommandResult.Status.BLOCKED, &"invalid_visibility", "non-dictionary visibility rejected")
	_expect(app.SetAppearance({"schema_version": 1, "visibility": {"not_a_real_part": false}}), CharacterCommandResult.Status.BLOCKED, &"unknown_visibility_item", "unknown visibility item rejected")
	_expect(app.SetAppearance({"schema_version": 1, "visibility": {"upper_clothing": false}}), CharacterCommandResult.Status.BLOCKED, &"unknown_visibility_item", "group key in saved visibility rejected (only leaf booleans persist)")
	_expect(app.SetAppearance({"schema_version": 1, "visibility": {"upper_cape": "no"}}), CharacterCommandResult.Status.BLOCKED, &"invalid_visibility", "non-boolean visibility value rejected")
	_check(JSON.stringify(app.get_state()) == before_state and app.is_item_visible(&"upper_cape"), "rejected visibility states are transactional and leave current state untouched")
	var minimal_visibility := app.SetAppearance({"schema_version": 1, "visibility": {"upper_cape": false}})
	_expect(minimal_visibility, CharacterCommandResult.Status.ACCEPTED, &"state_valid", "schema v1 state with only optional visibility fields loads")
	_check(not app.is_item_visible(&"upper_cape") and cape_hi.visible == false and app.is_item_visible(&"upper_chest_wrap"), "partial visibility dictionary hides named leaf and defaults other leaves to visible")
	app.ResetAppearance()

	# Data-only save/load including visibility, colours, equipment and accessory visibility.
	var temp_vis_path := "user://test_foundation_visibility.json"
	if FileAccess.file_exists(temp_vis_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(temp_vis_path))
	app.ResetAppearance()
	perf.SetAccessoriesVisible(true)
	_expect(app.SetItemVisible(&"upper_cape", false), CharacterCommandResult.Status.ACCEPTED, &"visibility_changed", "hide cape before save")
	_expect(app.SetItemVisible(&"eye_highlights", false), CharacterCommandResult.Status.ACCEPTED, &"visibility_changed", "hide eye highlights before save")
	_expect(app.SetItemVisible(&"hair", false), CharacterCommandResult.Status.ACCEPTED, &"visibility_changed", "hide hair before save")
	_expect(app.SetItemVisible(&"accessory_ribbon", false), CharacterCommandResult.Status.ACCEPTED, &"visibility_changed", "hide accessory visibility before save")
	_expect(app.Equip(&"accessory", &"test_ribbon_azure"), CharacterCommandResult.Status.ACCEPTED, &"equipped", "equip azure ribbon before save")
	_expect(app.SetColor(&"hair", Color(0.70, 0.45, 0.90)), CharacterCommandResult.Status.ACCEPTED, &"color_set", "tint hair before save")
	_expect(app.Save(temp_vis_path), CharacterCommandResult.Status.ACCEPTED, &"saved", "Save writes appearance including visibility to temp data-only JSON")
	var saved_text := FileAccess.get_file_as_string(temp_vis_path)
	var parsed: Variant = JSON.parse_string(saved_text)
	_check(parsed is Dictionary and int((parsed as Dictionary).get("schema_version", 0)) == 1, "saved visibility JSON stays schema version 1")
	var saved_vis: Dictionary = (parsed as Dictionary).get("visibility", {}) if parsed is Dictionary else {}
	_check(saved_vis.get("upper_cape", true) == false and saved_vis.get("eye_highlights", true) == false and saved_vis.get("hair", true) == false and saved_vis.get("accessory_ribbon", true) == false and saved_vis.get("upper_jacket", false) == true, "saved visibility records individual booleans and visible defaults")
	app.ResetAppearance()
	_check(app.is_item_visible(&"upper_cape") and app.is_item_visible(&"eye_highlights") and app.is_item_visible(&"hair") and cape_hi.visible and hair_hi.visible and body_hi.get_surface_override_material(5) == eye_refs[2], "reset restores appearance and all visibility after saving")
	_expect(app.Load(temp_vis_path), CharacterCommandResult.Status.ACCEPTED, &"loaded", "Load restores saved appearance with visibility")
	_check(not app.is_item_visible(&"upper_cape") and not cape_hi.visible and not cape_lo.visible, "load restores hidden clothing mesh")
	_check(not app.is_item_visible(&"eye_highlights") and manager.is_surface_hidden(body_hi, 5) and not manager.is_surface_hidden(body_hi, 3), "load restores individual surface concealment only for eye highlights")
	_check(not app.is_item_visible(&"hair") and not hair_hi.visible, "load restores hidden hair mesh")
	_check(app.get_equipped(&"accessory") == &"test_ribbon_azure" and app.get_accessory_meshes().size() == 10, "load restores equipped accessory")
	var loaded_accessory_hidden := true
	for mesh in app.get_accessory_meshes():
		if mesh.visible:
			loaded_accessory_hidden = false
	_check(loaded_accessory_hidden and not app.is_item_visible(&"accessory_ribbon"), "load applies saved accessory visibility on rebuild")
	_check(app.get_color(&"hair").is_equal_approx(Color(0.70, 0.45, 0.90)) and primary.get_bone_count() == default_bones and face.get_morph_shapes().size() == 34, "load preserves colour, skeleton and facial morphs alongside visibility")
	app.ResetAppearance()
	await _guard_frames(1)
	if FileAccess.file_exists(temp_vis_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(temp_vis_path))

	# Startup/restart restore from the default save, invalid-save fallback and missing-save defaults.
	_restore_default_save()
	app.ResetAppearance()
	_expect(app.SetItemVisible(&"upper_cape", false), CharacterCommandResult.Status.ACCEPTED, &"visibility_changed", "hide cape before default-save restart check")
	_expect(app.Save(), CharacterCommandResult.Status.ACCEPTED, &"saved", "default save writes visibility for restart")
	app.ResetAppearance()
	_check(app.is_item_visible(&"upper_cape"), "memory reset before simulated restart shows cape again")
	var startup_loaded := app.LoadStartupSave()
	_expect(startup_loaded, CharacterCommandResult.Status.ACCEPTED, &"loaded", "boot-time LoadStartupSave restores default save")
	_check(app.get_startup_save_status() == "loaded" and not app.is_item_visible(&"upper_cape") and not cape_hi.visible, "startup restore recovers hidden visibility from default save")
	app.ResetAppearance()
	var bad_default := FileAccess.open(AppearanceManager.DEFAULT_SAVE_PATH, FileAccess.WRITE)
	if bad_default != null:
		bad_default.store_string("{ this is not valid json")
		bad_default.close()
	var invalid_startup := app.LoadStartupSave()
	_expect(invalid_startup, CharacterCommandResult.Status.BLOCKED, &"invalid_save", "malformed default save rejected safely on startup")
	_check(app.get_startup_save_status() == "invalid_save" and app.is_item_visible(&"character") and app.get_visibility_summary().get("hidden_leaves", -1) == 0, "invalid startup save leaves current/default appearance intact")
	_restore_default_save()
	if FileAccess.file_exists(AppearanceManager.DEFAULT_SAVE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(AppearanceManager.DEFAULT_SAVE_PATH))
	var missing_startup := app.LoadStartupSave()
	_expect(missing_startup, CharacterCommandResult.Status.ACCEPTED, &"no_save", "missing default save reports no_save instead of failing")
	_check(app.get_startup_save_status() == "defaults" and app.is_item_visible(&"character"), "missing startup save falls back to default visibility")
	_restore_default_save()
	app.ResetAppearance()
	perf.SetAccessoriesVisible(true)
	await _guard_frames(1)
	_section_done()


func _test_performance() -> void:
	_section("Performance tiers, LOD/shadow/scale/clip control, accessories visibility and telemetry")
	await _reset_player(true)
	rig.SetFootPlacementEnabled(false)
	rig.ResetPose()
	app.ResetAppearance()
	perf.SetAccessoriesVisible(true)
	_expect(perf.SetTier(PerformanceManager.QualityTier.MEDIUM), CharacterCommandResult.Status.ACCEPTED, &"tier_applied", "SetTier(MEDIUM) accepted")
	app.Equip(&"accessory", &"test_ribbon_crimson")
	await _wait_process(2)
	await _guard_frames(2)

	var visuals := rig.get_visuals()
	var body_high := visuals.find_child("Body_Highpoly", true, false) as MeshInstance3D
	var body_low := visuals.find_child("Body_Lowpoly", true, false) as MeshInstance3D
	_check(body_high != null and body_low != null, "authored high/low body meshes exist for LOD checks")
	var camera := cam.GetCamera()
	var sun := world.get_sun()
	var viewport := player.get_viewport()
	_check(camera != null and sun != null and viewport != null, "camera, sun and viewport available for tier checks")

	# Invalid tiers keep current tier.
	var invalid_neg := perf.SetTier(-1)
	_expect(invalid_neg, CharacterCommandResult.Status.BLOCKED, &"invalid_tier", "SetTier(-1) blocked")
	var invalid_high := perf.SetTier(99)
	_expect(invalid_high, CharacterCommandResult.Status.BLOCKED, &"invalid_tier", "SetTier(99) blocked")
	_check(perf.get_tier() == PerformanceManager.QualityTier.MEDIUM and perf.get_tier_name() == &"medium", "invalid tier requests keep MEDIUM active")

	# MEDIUM authored defaults.
	_check(is_equal_approx(viewport.scaling_3d_scale, 1.0), "MEDIUM render scale is 1.0x")
	_check(camera != null and is_equal_approx(camera.far, 150.0), "MEDIUM camera far clip 150 m")
	_check(sun != null and sun.shadow_enabled and is_equal_approx(sun.directional_shadow_max_distance, 25.0), "MEDIUM sun shadows 25 m")
	_check(rig.is_secondary_enabled() and not rig.is_foot_placement_enabled(), "MEDIUM secondary on, foot IK off")
	_check(body_high != null and is_zero_approx(body_high.visibility_range_begin) and is_equal_approx(body_high.visibility_range_end, 4.5), "MEDIUM high-poly LOD ends at 4.5 m")
	_check(is_zero_approx(body_high.visibility_range_end_margin) if body_high != null else false, "MEDIUM high-poly LOD has zero end margin")
	_check(body_low != null and is_equal_approx(body_low.visibility_range_begin, 4.5) and is_zero_approx(body_low.visibility_range_end), "MEDIUM low-poly LOD begins at 4.5 m")
	_check(is_zero_approx(body_low.visibility_range_begin_margin) if body_low != null else false, "MEDIUM low-poly LOD has zero begin margin")
	var accessory_meshes := app.get_accessory_meshes()
	_check(accessory_meshes.size() == 10, "accessory meshes exist for tier LOD checks")
	var medium_lod := perf.get_lod_scheme()
	_check(is_equal_approx(float(medium_lod.get("high_end", 0.0)), 4.5) and is_equal_approx(float(medium_lod.get("low_begin", 0.0)), 4.5) and is_zero_approx(float(medium_lod.get("overlap", 1.0))), "MEDIUM LOD handoff has zero overlap")
	for piece in accessory_meshes:
		if piece.visibility_range_end > 0.0 and is_zero_approx(piece.visibility_range_begin):
			_check_close(piece.visibility_range_end, 4.5, 0.001, "MEDIUM accessory high LOD ends at 4.5 m")
			_check(is_zero_approx(piece.visibility_range_end_margin), "MEDIUM accessory high LOD end margin zero")
		else:
			_check_close(piece.visibility_range_begin, 4.5, 0.001, "MEDIUM accessory low LOD begins at 4.5 m")
			_check(is_zero_approx(piece.visibility_range_begin_margin), "MEDIUM accessory low LOD begin margin zero")
	var medium_desc := perf.get_tier_description()
	_check(medium_desc.contains("4.5") and medium_desc.contains("no overlap") and medium_desc.contains("25") and medium_desc.contains("150"), "MEDIUM description documents handoff/no-overlap/shadows/far clip")

	# LOW battery-oriented tier.
	var low_res := perf.SetTier(PerformanceManager.QualityTier.LOW)
	_expect(low_res, CharacterCommandResult.Status.ACCEPTED, &"tier_applied", "SetTier(LOW) accepted")
	_check(perf.get_tier() == PerformanceManager.QualityTier.LOW and perf.get_tier_name() == &"low", "LOW tier becomes active")
	_check(is_equal_approx(viewport.scaling_3d_scale, 0.75), "LOW render scale is 0.75x")
	_check(camera != null and is_equal_approx(camera.far, 80.0), "LOW camera far clip 80 m")
	_check(sun != null and not sun.shadow_enabled, "LOW sun shadows disabled")
	_check(not rig.is_secondary_enabled() and not rig.is_foot_placement_enabled(), "LOW disables secondary motion and foot IK")
	_check(rig.GetDebugChains().is_empty(), "LOW clears procedural chains")
	_check(body_high != null and is_equal_approx(body_high.visibility_range_end, 2.2), "LOW high-poly LOD ends at 2.2 m")
	_check(body_low != null and is_equal_approx(body_low.visibility_range_begin, 2.2), "LOW low-poly LOD begins at 2.2 m")
	var low_lod := perf.get_lod_scheme()
	_check(is_equal_approx(float(low_lod.get("high_end", 0.0)), 2.2) and is_equal_approx(float(low_lod.get("low_begin", 0.0)), 2.2) and is_zero_approx(float(low_lod.get("overlap", 1.0))), "LOW LOD handoff has zero overlap")
	for piece in app.get_accessory_meshes():
		if piece.visibility_range_end > 0.0 and is_zero_approx(piece.visibility_range_begin):
			_check_close(piece.visibility_range_end, 2.2, 0.001, "LOW accessory high LOD ends at 2.2 m")
		else:
			_check_close(piece.visibility_range_begin, 2.2, 0.001, "LOW accessory low LOD begins at 2.2 m")
	var low_desc := perf.get_tier_description()
	_check(low_desc.contains("0.75x") and low_desc.contains("2.2") and low_desc.contains("no overlap") and low_desc.contains("shadows off") and low_desc.contains("80"), "LOW description documents render scale/handoff/shadow/clip")
	# Secondary nodes really deactivated in LOW.
	var any_secondary_active := false
	for node in rig.get_secondary_nodes():
		if is_instance_valid(node) and "active" in node and bool(node.get("active")):
			any_secondary_active = true
	_check(not any_secondary_active, "LOW deactivates all secondary modifiers")

	# HIGH desktop/quality tier.
	var high_res := perf.SetTier(PerformanceManager.QualityTier.HIGH)
	_expect(high_res, CharacterCommandResult.Status.ACCEPTED, &"tier_applied", "SetTier(HIGH) accepted")
	_check(perf.get_tier() == PerformanceManager.QualityTier.HIGH and perf.get_tier_name() == &"high", "HIGH tier becomes active")
	_check(is_equal_approx(viewport.scaling_3d_scale, 1.0), "HIGH render scale is 1.0x")
	_check(camera != null and is_equal_approx(camera.far, 200.0), "HIGH camera far clip 200 m")
	_check(sun != null and sun.shadow_enabled and is_equal_approx(sun.directional_shadow_max_distance, 45.0), "HIGH sun shadows 45 m")
	_check(rig.is_secondary_enabled() and rig.is_foot_placement_enabled(), "HIGH enables secondary motion and foot IK")
	_check(body_high != null and is_equal_approx(body_high.visibility_range_end, 7.0), "HIGH high-poly LOD ends at 7.0 m")
	_check(body_low != null and is_equal_approx(body_low.visibility_range_begin, 7.0), "HIGH low-poly LOD begins at 7.0 m")
	var high_lod := perf.get_lod_scheme()
	_check(is_equal_approx(float(high_lod.get("high_end", 0.0)), 7.0) and is_equal_approx(float(high_lod.get("low_begin", 0.0)), 7.0) and is_zero_approx(float(high_lod.get("overlap", 1.0))), "HIGH LOD handoff has zero overlap")
	for piece in app.get_accessory_meshes():
		if piece.visibility_range_end > 0.0 and is_zero_approx(piece.visibility_range_begin):
			_check_close(piece.visibility_range_end, 7.0, 0.001, "HIGH accessory high LOD ends at 7.0 m")
		else:
			_check_close(piece.visibility_range_begin, 7.0, 0.001, "HIGH accessory low LOD begins at 7.0 m")
	var high_desc := perf.get_tier_description()
	_check(high_desc.contains("7.0") and high_desc.contains("no overlap") and high_desc.contains("200") and high_desc.contains("foot placement on"), "HIGH description documents extended handoff/shadows/far clip")
	# Auto foot placement may create foot chains while high tier runs on floor.
	await _wait_physics(4)
	if rig.is_foot_placement_enabled() and player.is_on_floor():
		var auto_chains := rig.GetDebugChains()
		_check(auto_chains.has(&"foot_left") or auto_chains.has(&"foot_right"), "HIGH automatic foot placement registers raycast chains on the floor")
	# Return to MEDIUM and verify flags restore.
	_expect(perf.SetTier(PerformanceManager.QualityTier.MEDIUM), CharacterCommandResult.Status.ACCEPTED, &"tier_applied", "SetTier(MEDIUM) restores authored tier")
	_check(rig.is_secondary_enabled() and not rig.is_foot_placement_enabled() and is_equal_approx(viewport.scaling_3d_scale, 1.0), "MEDIUM restores secondary/foot/render scale")
	_check(rig.GetDebugChains().is_empty(), "MEDIUM clears HIGH automatic foot chains")

	# Accessories visibility independent from equipped ids and tier LOD.
	_expect(perf.SetAccessoriesVisible(false), CharacterCommandResult.Status.ACCEPTED, &"accessories_visibility", "hide accessories accepted")
	_check(not perf.are_accessories_visible(), "accessories visibility flag false")
	for piece in app.get_accessory_meshes():
		_check(not piece.visible and piece.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "hidden accessory mesh disables rendering/shadows")
	_check(app.get_equipped(&"accessory") == &"test_ribbon_crimson" and app.get_accessory_meshes().size() == 10, "hiding accessories keeps them equipped")
	var hidden_stats := perf.sample_now()
	_check(hidden_stats.get("accessories_visible") == false and int(hidden_stats.get("accessory_mesh_count", -1)) == 10, "telemetry reports hidden equipped accessories")
	_expect(perf.SetTier(PerformanceManager.QualityTier.LOW), CharacterCommandResult.Status.ACCEPTED, &"tier_applied", "change tier while accessories hidden")
	for piece in app.get_accessory_meshes():
		_check(not piece.visible, "accessory stays hidden across tier change")
	_expect(perf.SetTier(PerformanceManager.QualityTier.MEDIUM), CharacterCommandResult.Status.ACCEPTED, &"tier_applied", "restore MEDIUM with accessories hidden")
	# New accessory spawned while hidden must also be hidden.
	_expect(app.Equip(&"accessory", &"test_ribbon_azure"), CharacterCommandResult.Status.ACCEPTED, &"equipped", "swap accessory while hidden")
	await _wait_process(2)
	var hidden_azure := app.get_accessory_meshes()
	_check(hidden_azure.size() == 10, "hidden accessory swap still builds both LODs")
	for piece in hidden_azure:
		_check(not piece.visible and piece.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "newly spawned accessory inherits hidden visibility")
		_check(piece.visibility_range_end > 0.0 or piece.visibility_range_begin > 0.0, "newly spawned accessory receives tier LOD ranges")
	_expect(perf.SetAccessoriesVisible(true), CharacterCommandResult.Status.ACCEPTED, &"accessories_visibility", "show accessories accepted")
	_check(perf.are_accessories_visible(), "accessories visibility flag true")
	for piece in app.get_accessory_meshes():
		_check(piece.visible and piece.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON, "shown accessory meshes are visible with shadows")

	# Host telemetry dictionary is complete and honest (not device claims).
	var stats := perf.sample_now()
	for key in ["time_ms", "fps", "draw_calls", "primitives", "static_memory_mb", "tier", "tier_name", "secondary_enabled", "foot_placement_enabled", "accessories_visible", "accessory_mesh_count", "render_scale", "viewport_size", "video_adapter"]:
		_check(stats.has(key), "telemetry exposes '%s'" % key)
	_check(int(stats.get("time_ms", -1)) > 0 and is_finite(float(stats.get("fps", -1.0))) and float(stats.get("fps", -1.0)) >= 0.0, "telemetry timing/FPS values are finite host readings")
	_check(int(stats.get("draw_calls", -1)) >= 0 and int(stats.get("primitives", -1)) >= 0, "telemetry draw call/primitive counters non-negative")
	_check(float(stats.get("static_memory_mb", 0.0)) > 0.0, "telemetry static memory reading positive host value")
	_check(String(stats.get("tier_name", "")).length() > 0 and int(stats.get("tier", -1)) == perf.get_tier(), "telemetry reports active tier")
	_check(is_equal_approx(float(stats.get("render_scale", -1.0)), viewport.scaling_3d_scale), "telemetry render scale matches active tier")
	_check(bool(stats.get("secondary_enabled", false)) == rig.is_secondary_enabled() and bool(stats.get("foot_placement_enabled", true)) == rig.is_foot_placement_enabled(), "telemetry motion feature flags match rig")
	_check(bool(stats.get("accessories_visible", false)) and int(stats.get("accessory_mesh_count", -1)) == 10, "telemetry accessory visibility/count matches")
	_check(stats.get("viewport_size", Vector2.ZERO) is Vector2 and (stats.get("viewport_size", Vector2.ZERO) as Vector2).x > 0.0, "telemetry viewport size is reported")
	_check(stats.has("video_adapter") and stats.get("video_adapter") is String, "telemetry adapter string present (may be empty headless)")
	var cached_stats := perf.GetStats()
	_check(cached_stats.has("tier_name") and int(cached_stats.get("tier", -1)) == perf.get_tier(), "GetStats exposes last sampled telemetry")
	# Clean up runtime state for UI tests.
	app.ResetAppearance()
	perf.SetAccessoriesVisible(true)
	perf.SetTier(PerformanceManager.QualityTier.MEDIUM)
	await _wait_process(2)
	await _guard_frames(2)
	_section_done()


func _test_ui_and_debug() -> void:
	_section("Playground UI tabs, panels, actions, debug overlay and touch isolation")
	_track_user_save_once()
	await _reset_player(true)
	perf.SetAccessoriesVisible(true)
	_expect(perf.SetTier(PerformanceManager.QualityTier.MEDIUM), CharacterCommandResult.Status.ACCEPTED, &"tier_applied", "UI test starts on MEDIUM tier")
	playground.set_debug_overlay_enabled(false)
	rig.ResetPose()
	rig.ClearLookAt()
	ui.call("_set_ui_visible", true)
	perf.sample_now()
	await _wait_process(2)
	await _guard_frames(2)

	var ui_root := ui.get_root()
	var top_bar := _ui_find("TopBar") as Control
	var panel := ui.get_panel()
	var show_button := _ui_find("ButtonShowUI") as Button
	_check(ui_root != null and top_bar != null and panel != null and show_button != null, "UI root, top bar, main panel and show button exist")
	var expected_tabs: Array[StringName] = [&"movement", &"actions", &"camera", &"body_pose", &"customize", &"model", &"graphics", &"diagnostics"]
	_check(Array(CharacterPlaygroundUI.TAB_IDS) == Array(expected_tabs), "UI exposes the eight mobile-first categories including Actions and Model & Clothing in order")
	for expected_pair in [[&"movement", "Movement"], [&"actions", "Actions"], [&"camera", "Camera"], [&"body_pose", "Body & Pose"], [&"customize", "Customize"], [&"model", "Model"], [&"graphics", "Graphics"], [&"diagnostics", "Diagnostics"]]:
		var category_button := _ui_find("Tab_%s" % String(expected_pair[0])) as Button
		_check(category_button != null and category_button.text == String(expected_pair[1]), "category tab '%s' uses understandable label '%s'" % [String(expected_pair[0]), String(expected_pair[1])])
	var safe_de_reset := _ui_find("ButtonSafeReset") as Button
	_check(safe_de_reset != null and safe_de_reset.text == "Reset Character", "top bar reset uses 'Reset Character' label")
	_check(ui_root != null and ui_root.get_global_rect().size.x >= 100.0 and ui_root.get_global_rect().size.y >= 100.0, "UI root fills a usable layout rect")
	_check(panel != null and panel.get_global_rect().size.x >= 300.0 and panel.get_global_rect().size.y >= 150.0, "main panel has touch-friendly dimensions")
	_check(top_bar != null and top_bar.get_global_rect().size.x > 600.0, "top bar spans available width")
	_check(ui.get_active_tab() == &"movement", "UI starts on the Movement tab")
	_check(ui.is_ui_visible(), "UI starts visible")

	# Every tab button switches content and refreshes a populated status label.
	var tab_status_labels := {
		&"movement": "MovementStatus",
		&"actions": "ActionStatus",
		&"camera": "CameraStatus",
		&"body_pose": "PoseSummary",
		&"customize": "CustomizeSummary",
		&"model": "VisibilitySummary",
		&"graphics": "PerformanceDesc",
		&"diagnostics": "DebugStatus",
	}
	for tab in CharacterPlaygroundUI.TAB_IDS:
		var tab_name := String(tab)
		var tab_button := _ui_find("Tab_%s" % tab_name) as Button
		if _check(tab_button != null, "tab button '%s' exists" % tab_name):
			tab_button.emit_signal("pressed")
			_check(ui.get_active_tab() == tab, "pressing tab '%s' activates it" % tab_name)
			var content := _ui_find("TabContent_%s" % tab_name) as Control
			_check(content != null and content.visible, "tab content '%s' is visible after selection" % tab_name)
			var label_name: String = tab_status_labels.get(tab, "")
			var status_label := _ui_find(label_name) as Label
			_check(status_label != null and not status_label.text.is_empty(), "tab '%s' refreshes populated label '%s'" % [tab_name, label_name])

	# Movement tab commands, banner, capability toggles and rejected feedback.
	_press_ui("Tab_movement", "movement tab")
	await _reset_player()
	await _guard_frames(1)
	_press_ui("Tab_movement", "refresh movement tab")
	var movement_status := _ui_find("MovementStatus") as Label
	_check(movement_status != null and movement_status.text.contains("State:") and movement_status.text.contains("Permissions:") and movement_status.text.contains("Speed:"), "Movement status label reports live state and walking permissions")
	for capability in ["can_move", "can_jump", "can_dash", "can_move_to", "can_follow"]:
		var cap_check := _ui_find("Cap_%s" % capability) as CheckButton
		_check(cap_check != null and cap_check.button_pressed, "capability checkbox '%s' exists and defaults on" % capability)
	for movement_button in ["ButtonJump", "ButtonDash", "ButtonStop", "ButtonMoveToForward", "ButtonMoveToOrb", "ButtonFaceCamera", "ButtonFaceOpposite", "ButtonSafeReset"]:
		_check(_ui_find(movement_button) is Button, "movement control '%s' exists" % movement_button)

	_press_ui("ButtonSafeReset", "top bar safe reset")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"safe_reset", "top bar Safe reset reports safe_reset")
	_check(ui.get_banner_text().begins_with("Last: accepted:safe_reset"), "result banner shows accepted safe_reset text")
	await _wait_physics(8)
	_press_ui("ButtonJump", "Jump")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"jumped", "Jump button invokes controller Jump")
	_check(ui.get_banner_text().contains("accepted:jumped"), "banner updates from controller command signal")
	await _wait_physics(2)
	_check(not player.is_on_floor(), "Jump button lifts the character")
	_press_ui("ButtonStop", "Stop")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"stopped", "Stop button stops movement")
	_press_ui("ButtonSafeReset", "reset after jump")
	await _wait_physics(8)
	_check(player.global_position.distance_to(world.get_spawn_position()) < 0.3, "Safe reset returns to spawn after jump")

	_press_ui("ButtonDash", "Dash")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"dash_started", "Dash button starts a dash")
	_check(player.is_dashing() or player.get_dash_cooldown_remaining() > 0.0, "Dash button updates player dash state")
	_press_ui("ButtonSafeReset", "reset after dash")
	await _wait_physics(8)

	_press_ui("ButtonFaceCamera", "Face cam fwd")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"facing_set", "Face camera button sets facing")
	_press_ui("ButtonFaceOpposite", "Face opposite")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"facing_set", "Face opposite button sets facing")
	_press_ui("ButtonMoveToForward", "MoveTo forward")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"moving_to", "MoveTo forward button starts local MoveTo")
	_check(player.is_move_to_active(), "MoveTo forward activates controller MoveTo")
	_press_ui("ButtonStop", "cancel MoveTo")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"stopped", "Stop cancels forward MoveTo")
	_check(not player.is_move_to_active(), "MoveTo forward cancelled by Stop")
	_press_ui("ButtonMoveToOrb", "MoveTo orb")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"moving_to", "MoveTo orb button starts bounded MoveTo")
	_check(player.is_move_to_active(), "MoveTo orb active")
	_press_ui("ButtonStop", "cancel orb MoveTo")
	_check(not player.is_move_to_active(), "MoveTo orb cancelled by Stop")
	_press_ui("ButtonSafeReset", "reset after MoveTo UI checks")
	await _wait_physics(8)

	_set_ui_check("Cap_can_dash", false, "disable dash capability")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"config_applied", "capability checkbox applies movement config")
	_check(not player.movement_config.can_dash, "Cap_can_dash checkbox mutates movement config")
	_press_ui("ButtonDash", "Dash while disabled")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.UNSUPPORTED, &"dash_disabled", "Dash button reports UNSUPPORTED while capability disabled")
	_check(ui.get_banner_text().contains("unsupported:dash_disabled"), "banner preserves unsupported reason code")
	_set_ui_check("Cap_can_dash", true, "re-enable dash capability")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"config_applied", "re-enabling dash applies config")
	_press_ui("ButtonDash", "Dash re-enabled")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"dash_started", "Dash works again after capability re-enabled")
	_press_ui("ButtonSafeReset", "reset after capability tests")
	await _wait_physics(8)

	# Camera tab controls.
	_press_ui("Tab_camera", "camera tab")
	cam.ResetCamera()
	var base_yaw := cam.GetYawDegrees()
	var base_pitch := cam.GetPitchDegrees()
	var base_distance := cam.GetTargetDistance()
	var camera_status := _ui_find("CameraStatus") as Label
	_check(camera_status != null and camera_status.text.contains("Orbit angle") and camera_status.text.contains("Tilt limits"), "Camera status label reports yaw/pitch/distance and limits")
	_press_ui("ButtonCameraPreset_front", "front camera preset")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"camera_preset", "camera preset button applies preset")
	_check_close(cam.GetYawDegrees(), 180.0, 0.01, "front preset sets camera yaw 180")
	_press_ui("ButtonZoomIn", "Zoom in")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"distance_set", "Zoom in button sets closer target distance")
	_check(cam.GetTargetDistance() < base_distance, "Zoom in reduces target distance")
	_press_ui("ButtonZoomOut", "Zoom out")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"distance_set", "Zoom out button increases target distance")
	_check_close(cam.GetTargetDistance(), base_distance, 0.001, "Zoom out returns to baseline target distance")
	_set_ui_slider("CameraSliderYaw", 135.0, "yaw slider")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"yaw_set", "yaw slider updates camera yaw")
	_check_close(cam.GetYawDegrees(), 135.0, 0.01, "yaw slider value applied to camera")
	_set_ui_slider("CameraSliderPitch", 20.0, "pitch slider")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"pitch_set", "pitch slider updates camera pitch")
	_check_close(cam.GetPitchDegrees(), 20.0, 0.01, "pitch slider value applied to camera")
	_set_ui_slider("CameraSliderDistance", 2.5, "distance slider")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"distance_set", "distance slider updates camera distance")
	_check_close(cam.GetTargetDistance(), 2.5, 0.001, "distance slider value applied to camera")
	_press_ui("ButtonCameraReset", "Reset camera")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"camera_reset", "Reset camera button restores defaults")
	_check_close(cam.GetYawDegrees(), base_yaw, 0.01, "camera reset restores baseline yaw")
	_check_close(cam.GetPitchDegrees(), base_pitch, 0.01, "camera reset restores baseline pitch")
	_check_close(cam.GetTargetDistance(), base_distance, 0.001, "camera reset restores baseline distance")
	_set_ui_slider("CameraSliderYaw", 77.0, "yaw slider for per-control reset")
	_set_ui_slider("CameraSliderPitch", -10.0, "pitch slider for per-control reset")
	_set_ui_slider("CameraSliderDistance", 5.0, "distance slider for per-control reset")
	_check(_ui_find("ButtonCameraResetYaw") is Button and _ui_find("ButtonCameraResetPitch") is Button and _ui_find("ButtonCameraResetDistance") is Button, "camera sliders have visible reset buttons")
	_press_ui("ButtonCameraResetYaw", "reset camera yaw slider")
	_check_close(cam.GetYawDegrees(), base_yaw, 0.01, "yaw reset button restores default yaw")
	_press_ui("ButtonCameraResetPitch", "reset camera pitch slider")
	_check_close(cam.GetPitchDegrees(), base_pitch, 0.01, "pitch reset button restores default pitch")
	_press_ui("ButtonCameraResetDistance", "reset camera distance slider")
	_check_close(cam.GetTargetDistance(), base_distance, 0.001, "distance reset button restores default distance")

	# Pose tab controls.
	await _reset_player()
	rig.ResetPose()
	await _guard_frames(1)
	_press_ui("Tab_body_pose", "body and pose tab")
	var pose_summary := _ui_find("PoseSummary") as Label
	_check(pose_summary != null and pose_summary.text.contains("Selected joint") and pose_summary.text.contains("Automatic Foot Placement") and pose_summary.text.contains("Hair & Body Physics"), "Body & Pose summary uses understandable labels")
	var pose_status := _ui_find("PoseStatus") as Label
	_check(pose_status != null and pose_status.text.contains("Joint 'Head'") and pose_status.text.contains("Final guards: 2"), "Raw pose diagnostics report selected joint, IK, guards and clamps")
	_check((_ui_find("JointOption") as OptionButton) != null, "joint selector exists")
	for axis_slider in ["JointAxisX", "JointAxisY", "JointAxisZ"]:
		_check(_ui_find(axis_slider) is HSlider, "joint axis slider '%s' exists" % axis_slider)
	for pose_button in ["ButtonApplyJointPose", "ButtonClearJointPose", "ButtonQuickHead", "ButtonQuickKnee", "ButtonQuickElbow", "ButtonLookAtOrb", "ButtonAimHeadOrb", "ButtonAutoLook", "ButtonReachLeft", "ButtonReachRightFar", "ButtonReleaseArms", "ButtonFootTargetLeft", "ButtonReleaseFeet", "ButtonResetPose"]:
		_check(_ui_find(pose_button) is Button, "pose/IK control '%s' exists" % pose_button)
	_check(_ui_find("PoseSecondaryCheck") is CheckButton and _ui_find("PoseFootPlacementCheck") is CheckButton, "pose secondary and foot-placement checkboxes exist")
	_check((_ui_find("ButtonFootTargetLeft") as Button).text == "Raise Left Foot" and (_ui_find("ButtonReleaseFeet") as Button).text == "Reset Feet", "foot IK buttons use plain-language labels")
	_check((_ui_find("PoseFootPlacementCheck") as CheckButton).text == "Automatic Foot Placement" and (_ui_find("PoseSecondaryCheck") as CheckButton).text == "Hair & Body Physics", "foot placement and secondary motion use plain-language labels")
	for joint_reset in ["ButtonJointResetX", "ButtonJointResetY", "ButtonJointResetZ"]:
		_check(_ui_find(joint_reset) is Button, "joint axis reset button '%s' exists" % joint_reset)

	_press_ui("ButtonQuickHead", "Head 120 deg quick pose")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.CLAMPED, &"joint_limit", "Quick head pose clamps beyond limits")
	_check(ui.get_banner_text().contains("clamped:joint_limit"), "banner reports clamped joint request")
	var head_state := rig.GetJointState(&"Head")
	_check(bool(head_state.get("within_limit", false)) and float(head_state.get("delta_degrees", 0.0)) > 5.0, "Head pose state reflects clamped delta within profile")
	_press_ui("ButtonClearJointPose", "Clear joint")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"joint_pose_cleared", "Clear joint button clears manual pose")
	_set_ui_slider("JointAxisX", 15.0, "joint X slider")
	_set_ui_slider("JointAxisY", 5.0, "joint Y slider")
	_set_ui_slider("JointAxisZ", 0.0, "joint Z slider")
	_press_ui("ButtonApplyJointPose", "Apply pose")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"joint_pose_set", "Apply pose uses joint sliders")
	var applied_head := rig.GetJointState(&"Head")
	_check(float(applied_head.get("delta_degrees", 0.0)) > 5.0, "applied joint pose updates Head guard state")
	_press_ui("ButtonClearJointPose", "Clear applied joint")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"joint_pose_cleared", "Clear joint clears applied sliders pose")

	_press_ui("ButtonLookAtOrb", "Look at orb")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"look_at_set", "Look-at button targets orb")
	_check(bool(rig.GetLookTargetPaths().get("manual", false)), "Look-at button enables manual look layer")
	_press_ui("ButtonAimHeadOrb", "Aim head orb")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"look_at_set", "Aim head button targets head look-at")
	_press_ui("ButtonAutoLook", "Auto look")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"look_at_cleared", "Auto look restores automatic targets")
	_check(not bool(rig.GetLookTargetPaths().get("manual", true)), "Auto look disables manual look layer")

	_press_ui("ButtonReachLeft", "Reach L side")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"reach_set", "Reach left button applies reachable arm IK target")
	_check(rig.GetDebugChains().has(&"reach_left"), "Reach left chain registered")
	_press_ui("ButtonReachRightFar", "Reach R far")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.CLAMPED, &"reach_limit", "Reach far button clamps beyond shell")
	_check(rig.GetDebugChains().has(&"reach_right"), "Reach far chain registered clamped")
	_press_ui("ButtonReleaseArms", "Release arms")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"reach_released", "Release arms button clears arm chains")
	_check(not rig.GetDebugChains().has(&"reach_left") and not rig.GetDebugChains().has(&"reach_right"), "arm chains removed after release")

	_press_ui("ButtonFootTargetLeft", "Lift foot L target")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"foot_target_set", "Foot target button applies reachable left foot IK")
	_check(rig.GetDebugChains().has(&"foot_left"), "Foot left chain registered")
	_press_ui("ButtonReleaseFeet", "Release feet")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"foot_target_released", "Release feet button clears foot chains")
	_check(not rig.GetDebugChains().has(&"foot_left"), "foot chain removed after release")

	_set_ui_check("PoseSecondaryCheck", false, "disable secondary")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"secondary_motion", "Pose secondary checkbox disables secondary motion")
	_check(not rig.is_secondary_enabled(), "secondary motion disabled by pose checkbox")
	_set_ui_check("PoseSecondaryCheck", true, "enable secondary")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"secondary_motion", "Pose secondary checkbox re-enables secondary motion")
	_check(rig.is_secondary_enabled(), "secondary motion re-enabled")
	_set_ui_check("PoseFootPlacementCheck", true, "enable foot placement")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"foot_placement", "Pose foot checkbox enables raycast placement")
	_check(rig.is_foot_placement_enabled(), "foot placement enabled by pose checkbox")
	_set_ui_check("PoseFootPlacementCheck", false, "disable foot placement")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"foot_placement", "Pose foot checkbox disables raycast placement")
	_check(not rig.is_foot_placement_enabled() and rig.GetDebugChains().is_empty(), "foot placement disabled and chains cleared")
	rig.ResetPose()
	await _guard_frames(1)

	# Appearance tab controls: presets, slots, validation, tints, body params, morphs, JSON save/load.
	await _reset_player(true)
	app.ResetAppearance()
	await _guard_frames(1)
	_press_ui("Tab_customize", "customize tab")
	var customize_summary := _ui_find("CustomizeSummary") as Label
	_check(customize_summary != null and customize_summary.text.contains("Look:") and customize_summary.text.contains("Accessory:"), "Customize summary reports look and accessory in plain language")
	var appearance_status := _ui_find("AppearanceStatus") as Label
	var asset_info := _ui_find("AppearanceAssetInfo") as Label
	_check(appearance_status != null and appearance_status.text.contains("Preset:") and appearance_status.text.contains("state schema v1"), "Appearance status reports preset/params/tints/schema")
	_check(asset_info != null and not asset_info.text.is_empty(), "Appearance asset info explains authored slots/accessory state")
	_check(_ui_find("ButtonPreset_test_styled") is Button and _ui_find("ButtonPreset_default") is Button and _ui_find("ButtonAppearanceReset") is Button, "appearance preset/reset buttons exist")
	_check(_ui_find("ButtonPreset_default") is Button and (_ui_find("ButtonPreset_default") as Button).text == "Default Look" and (_ui_find("ButtonPreset_test_styled") as Button).text == "Styled Test Look", "preset buttons use understandable names")
	var body_slot_option := _ui_find("SlotOption_body") as OptionButton
	_check(body_slot_option != null and body_slot_option.disabled and body_slot_option.tooltip_text.contains("fixed"), "authored fixed outfit slot is shown as unavailable with explanation")
	for body_reset_name in ["ButtonBodyReset_height", "ButtonBodyReset_limb_length", "ButtonBodyReset_body_width", "ButtonBodyReset_head_size", "ButtonMorphReset"]:
		_check(_ui_find(body_reset_name) is Button, "body slider reset control '%s' exists" % body_reset_name)
	for slot_name in app.get_slots():
		var option := _ui_find("SlotOption_%s" % String(slot_name)) as OptionButton
		_check(option != null and option.item_count >= 1, "equipment slot option '%s' populated" % String(slot_name))
	var accessory_option := _ui_find("SlotOption_accessory") as OptionButton
	_check(accessory_option != null and accessory_option.item_count == 3, "accessory option exposes none and two test ribbons")
	for appearance_button in ["ButtonUnequipAccessory", "ButtonValidateAccessory", "ButtonResetTints", "ButtonSaveAppearance", "ButtonLoadAppearance"]:
		_check(_ui_find(appearance_button) is Button, "appearance control '%s' exists" % appearance_button)
	for row in CharacterPlaygroundUI.COLOR_ROWS:
		_check(_ui_find("Color_%s" % String(row[0])) is ColorPickerButton, "color picker '%s' exists" % String(row[0]))
	for row in CharacterPlaygroundUI.BODY_PARAMETER_ROWS:
		_check(_ui_find("BodyParam_%s" % String(row[0])) is HSlider, "body slider '%s' exists" % String(row[0]))
	_check(_ui_find("MorphOption") is OptionButton and _ui_find("MorphSlider") is HSlider, "morph selector and weight slider exist")

	_press_ui("ButtonPreset_test_styled", "load styled preset")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"preset_loaded", "preset button loads test_styled")
	_check(app.get_active_preset_id() == &"test_styled" and app.get_accessory_meshes().size() == 10, "styled preset updates appearance and accessory meshes")
	_check(appearance_status.text.contains("Preset: test_styled"), "Appearance status reflects loaded preset")
	_press_ui("ButtonAppearanceReset", "reset appearance")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"state_valid", "appearance reset returns to defaults")
	_check(app.get_equipped(&"accessory") == &"none" and app.get_accessory_meshes().is_empty(), "appearance reset removes accessory")

	_select_ui_option_metadata("SlotOption_accessory", &"test_ribbon_azure", "equip azure accessory")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"equipped", "accessory slot option equips azure ribbon")
	_check(app.get_equipped(&"accessory") == &"test_ribbon_azure" and app.get_accessory_meshes().size() == 10, "azure accessory built on both LODs from UI")
	_check(asset_info.text.contains("test_ribbon_azure") or asset_info.text.contains("Azure"), "Appearance asset info shows equipped accessory license/provenance")
	_press_ui("ButtonValidateAccessory", "Validate accessory")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"asset_valid", "Validate accessory reports asset_valid")
	_press_ui("ButtonUnequipAccessory", "Remove accessory")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"unequipped", "Remove accessory empties slot")
	_check(app.get_accessory_meshes().is_empty(), "Remove accessory frees generated nodes")

	var hair_picker := _ui_find("Color_hair") as ColorPickerButton
	var test_hair := Color(0.70, 0.45, 0.90, 1.0)
	if _check(hair_picker != null, "hair color picker available"):
		hair_picker.color = test_hair
		hair_picker.color_changed.emit(test_hair)
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"color_set", "color picker applies hair tint")
	_check(app.get_color(&"hair").is_equal_approx(test_hair) and app.get_material_override_count(&"hair") > 0, "hair picker color applied via tint overrides")
	_press_ui("ButtonResetTints", "Reset tints to white")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"color_set", "Reset tints applies white color result")
	_check(app.get_color(&"hair").is_equal_approx(Color.WHITE) and app.get_material_override_count(&"hair") == 0, "Reset tints clears override materials")

	_set_ui_slider("BodyParam_height", 1.10, "height body slider")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"parameter_set", "body slider updates height parameter")
	_check(is_equal_approx(float(app.get_body_parameters()["height"]), 1.10), "height slider value stored")
	_press_ui("ButtonBodyReset_height", "reset height body slider")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"parameter_set", "height slider reset restores default")
	_check(is_equal_approx(float(app.get_body_parameters()["height"]), 1.0), "height parameter restored by reset button")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"parameter_set", "height slider restores default")
	_check(is_equal_approx(float(app.get_body_parameters()["height"]), 1.0), "height parameter restored to 1.0")

	_set_ui_slider("MorphSlider", 0.5, "morph weight slider")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"morph_set", "morph slider sets manual facial morph")
	_check(is_equal_approx(float(app.get_morphs().get("Mounth_Smile", 0.0)), 0.5), "morph slider weight stored for selected morph")
	_check(appearance_status.text.contains("active morphs 1 / 34"), "Appearance status reports active/total morphs")
	_press_ui("ButtonMorphReset", "reset morph strength")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"morph_set", "morph reset button clears manual morph")
	_check(app.get_morphs().is_empty(), "morph reset button removed active morph")

	# Save/load through UI using the default save path, with backup/restore around the test.
	_restore_default_save()
	_select_ui_option_metadata("SlotOption_accessory", &"test_ribbon_azure", "save-state accessory")
	_set_ui_slider("BodyParam_height", 1.10, "save-state height")
	if hair_picker != null:
		hair_picker.color = test_hair
		hair_picker.color_changed.emit(test_hair)
	_expect(app.SetItemVisible(&"lower_hip_pouch", false), CharacterCommandResult.Status.ACCEPTED, &"visibility_changed", "hide a clothing item before UI save")
	_press_ui("ButtonSaveAppearance", "Save JSON")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"saved", "Save JSON writes data-only appearance save")
	var default_save_exists := FileAccess.file_exists(AppearanceManager.DEFAULT_SAVE_PATH)
	_check(default_save_exists, "UI Save JSON creates default save file")
	if default_save_exists:
		var saved_text := FileAccess.get_file_as_string(AppearanceManager.DEFAULT_SAVE_PATH)
		var parsed: Variant = JSON.parse_string(saved_text)
		_check(parsed is Dictionary and (parsed as Dictionary).get("equipment", {}).get("accessory", "") == "test_ribbon_azure", "UI save file records equipped accessory")
		_check(parsed is Dictionary and is_equal_approx(float((parsed as Dictionary).get("parameters", {}).get("height", 0.0)), 1.10), "UI save file records body height")
		_check(parsed is Dictionary and (parsed as Dictionary).get("visibility", {}).get("lower_hip_pouch", true) == false, "UI save file records individual visibility booleans")
	_press_ui("ButtonAppearanceReset", "reset before UI load")
	_check(app.get_equipped(&"accessory") == &"none" and is_equal_approx(float(app.get_body_parameters()["height"]), 1.0) and app.is_item_visible(&"lower_hip_pouch"), "appearance reset before UI load restores visibility")
	_press_ui("ButtonLoadAppearance", "Load JSON")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"loaded", "Load JSON restores saved appearance")
	_check(app.get_equipped(&"accessory") == &"test_ribbon_azure" and app.get_accessory_meshes().size() == 10, "UI load restores accessory and rebuilds meshes")
	_check(is_equal_approx(float(app.get_body_parameters()["height"]), 1.10), "UI load restores height")
	_check(app.get_color(&"hair").is_equal_approx(test_hair) and app.get_material_override_count(&"hair") > 0, "UI load restores hair tint")
	_check(not app.is_item_visible(&"lower_hip_pouch"), "UI load restores hidden clothing visibility")
	var pouch_node := rig.get_visuals().find_child("Cloth_Highpoly_009", true, false) as MeshInstance3D
	_check(pouch_node != null and not pouch_node.visible, "UI load applies saved visibility to clothing meshes")
	_restore_default_save()
	app.ResetAppearance()
	await _guard_frames(1)

	# Performance tab controls.
	perf.SetTier(PerformanceManager.QualityTier.MEDIUM)
	perf.SetAccessoriesVisible(true)
	app.Equip(&"accessory", &"test_ribbon_crimson")
	await _wait_process(2)
	perf.sample_now()
	_press_ui("Tab_graphics", "graphics tab")
	var perf_desc := _ui_find("PerformanceDesc") as Label
	var perf_stats := _ui_find("PerformanceStats") as Label
	var graphics_summary := _ui_find("GraphicsSummary") as Label
	_check(perf_desc != null and perf_desc.text.contains("Detail level: Balanced") and perf_desc.text.contains("1.0x") and perf_desc.text.contains("4.5 m") and perf_desc.text.contains("no overlap"), "Graphics tab describes active detail level and non-overlapping handoff")
	_check(graphics_summary != null and graphics_summary.text.contains("Balanced") and graphics_summary.text.contains("Accessories shown"), "Graphics summary reports current detail level and feature state")
	_check(perf_stats != null and perf_stats.text.contains("Tier:") and perf_stats.text.contains("FPS (host)"), "Raw performance stats label renders host telemetry")
	for perf_button in ["ButtonTierLow", "ButtonTierMedium", "ButtonTierHigh", "ButtonSampleStats"]:
		_check(_ui_find(perf_button) is Button, "graphics control '%s' exists" % perf_button)
	_check(_ui_find("PerfShowAccessoriesCheck") is CheckButton and _ui_find("PerfSecondaryCheck") is CheckButton and _ui_find("PerfFootCheck") is CheckButton, "graphics checkboxes exist")
	_check(_ui_find("TabContent_diagnostics").is_ancestor_of(perf_stats), "raw performance stats live inside Diagnostics tab")

	_press_ui("ButtonTierLow", "Low tier")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"tier_applied", "Low tier button applies LOW tier")
	_check(perf.get_tier() == PerformanceManager.QualityTier.LOW, "LOW tier active from UI")
	_check((_ui_find("PerfSecondaryCheck") as CheckButton).button_pressed == false and (_ui_find("PerfFootCheck") as CheckButton).button_pressed == false, "tier button refreshes motion checkboxes for LOW")
	_press_ui("ButtonTierHigh", "High tier")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"tier_applied", "High tier button applies HIGH tier")
	_check(perf.get_tier() == PerformanceManager.QualityTier.HIGH, "HIGH tier active from UI")
	_check((_ui_find("PerfSecondaryCheck") as CheckButton).button_pressed == true and (_ui_find("PerfFootCheck") as CheckButton).button_pressed == true, "tier button refreshes motion checkboxes for HIGH")
	_press_ui("ButtonTierMedium", "Medium tier")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"tier_applied", "Medium tier button applies MEDIUM tier")
	_check(perf.get_tier() == PerformanceManager.QualityTier.MEDIUM, "MEDIUM tier active from UI")
	_press_ui("ButtonSampleStats", "Sample now")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"stats_sampled", "Sample now refreshes host telemetry")
	_check(perf_stats.text.contains("Tier: medium") and perf_stats.text.contains("Accessories visible: true (10 meshes)"), "sampled stats label reflects MEDIUM tier and accessory meshes")

	_set_ui_check("PerfShowAccessoriesCheck", false, "hide accessories")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"accessories_visibility", "Show accessories checkbox hides accessories")
	_check(not perf.are_accessories_visible(), "performance visibility flag false from UI")
	for piece in app.get_accessory_meshes():
		_check(not piece.visible and piece.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "UI-hidden accessory pieces disable rendering/shadows")
	_set_ui_check("PerfShowAccessoriesCheck", true, "show accessories")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"accessories_visibility", "Show accessories checkbox shows accessories")
	_check(perf.are_accessories_visible(), "performance visibility flag true from UI")
	for piece in app.get_accessory_meshes():
		_check(piece.visible, "UI-shown accessory pieces are visible")
	_set_ui_check("PerfSecondaryCheck", false, "disable secondary from performance tab")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"secondary_motion", "Performance secondary checkbox disables secondary motion")
	_check(not rig.is_secondary_enabled(), "secondary motion disabled from performance tab")
	_set_ui_check("PerfSecondaryCheck", true, "enable secondary from performance tab")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"secondary_motion", "Performance secondary checkbox re-enables secondary motion")
	_check(rig.is_secondary_enabled(), "secondary motion re-enabled from performance tab")
	_set_ui_check("PerfFootCheck", true, "enable foot IK from performance tab")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"foot_placement", "Performance foot checkbox enables foot IK")
	_check(rig.is_foot_placement_enabled(), "foot IK enabled from performance tab")
	_set_ui_check("PerfFootCheck", false, "disable foot IK from performance tab")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"foot_placement", "Performance foot checkbox disables foot IK")
	_check(not rig.is_foot_placement_enabled() and rig.GetDebugChains().is_empty(), "foot IK disabled from performance tab clears chains")
	app.ResetAppearance()
	perf.SetAccessoriesVisible(true)
	perf.SetTier(PerformanceManager.QualityTier.MEDIUM)
	await _wait_process(2)
	await _guard_frames(1)

	# Debug tab: overlay snapshot, rejected command log, resets.
	playground.set_debug_overlay_enabled(false)
	await _reset_player()
	rig.ResetPose()
	rig.ClearLookAt()
	await _guard_frames(1)
	_press_ui("Tab_diagnostics", "diagnostics tab")
	var debug_status := _ui_find("DebugStatus") as Label
	var debug_rejected := _ui_find("DebugRejected") as Label
	var render_status := _ui_find("RenderStatus") as Label
	_check(render_status != null and render_status.text.contains("Cloth double-sided override: true") and render_status.text.contains("overlap 0.0 m"), "Diagnostics reports cloth override and zero LOD overlap")
	for raw_name in ["PoseStatus", "AppearanceStatus", "PerformanceStats", "DebugStatus", "DebugRejected", "RenderStatus"]:
		var raw_label := _ui_find(raw_name) as Label
		_check(raw_label != null and _ui_find("TabContent_diagnostics").is_ancestor_of(raw_label), "raw label '%s' is isolated inside Diagnostics" % raw_name)
	_check(_ui_find("TechnicalNotes") is Label and _ui_find("TabContent_diagnostics").is_ancestor_of(_ui_find("TechnicalNotes")), "technical root-cause explanations live under Diagnostics")
	_check(not _ui_find("TabContent_movement").is_ancestor_of(pose_status) and not _ui_find("TabContent_camera").is_ancestor_of(perf_stats), "raw technical output is not shown on frequent gameplay tabs")
	_check(debug_status != null and debug_status.text.contains("State:") and debug_status.text.contains("Rig: guards 2"), "Debug status reports state, rig guards and fallbacks")
	_check(debug_status.text.contains("Climb: unsupported"), "Debug status explicitly documents unsupported Climb")
	_check(debug_rejected != null and not debug_rejected.text.is_empty(), "Debug rejected log label is populated")
	for debug_button in ["ButtonResetPose", "ButtonResetCamera", "ButtonDebugSafeReset"]:
		_check(_ui_find(debug_button) is Button, "debug control '%s' exists" % debug_button)
	_check(_ui_find("DebugOverlayCheck") is CheckButton, "debug overlay checkbox exists")
	_check(not overlay.is_debug_enabled(), "debug overlay starts disabled in UI test")
	var off_snapshot := overlay.get_overlay_snapshot()
	_check(off_snapshot.get("enabled") == false and int(off_snapshot.get("skeleton_points", -1)) == 0 and int(off_snapshot.get("chain_lines", -1)) == 0, "disabled overlay snapshot reports no drawing")

	var rejected_result := player.Move(Vector3.ZERO)
	_expect(rejected_result, CharacterCommandResult.Status.BLOCKED, &"invalid_direction", "UI rejected-command setup command returns blocked")
	_check(ui.get_banner_text().contains("blocked:invalid_direction"), "command signal updates banner with rejected reason")
	_press_ui("Tab_diagnostics", "refresh diagnostics tab")
	_check(debug_rejected.text.contains("blocked:invalid_direction"), "Diagnostics rejected label records blocked command with stable reason code")

	_set_ui_check("DebugOverlayCheck", true, "toggle overlay on")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"debug_overlay", "Debug overlay checkbox enables overlay")
	_check(overlay.is_debug_enabled() and playground.is_debug_overlay_enabled(), "overlay enabled on overlay and playground")
	_check((_ui_find("DebugOverlayCheck") as CheckButton).button_pressed, "overlay checkbox remains checked")
	var skeleton := rig.get_primary_skeleton()
	_check(skeleton != null, "primary skeleton available for overlay targets")
	var reach_setup_ok := false
	var foot_setup_ok := false
	if skeleton != null:
		var shoulder_i := skeleton.find_bone("Upper_Arm.L")
		var shoulder_world := skeleton.global_transform * skeleton.get_bone_global_pose(shoulder_i).origin
		var reach_setup := rig.Reach(&"left", shoulder_world + rig.global_transform.basis * Vector3(0.12, -0.04, 0.18))
		reach_setup_ok = reach_setup.is_ok()
		var foot_i := skeleton.find_bone("Foot.L")
		var foot_world := skeleton.global_transform * skeleton.get_bone_global_pose(foot_i).origin
		var foot_setup := rig.SetFootTarget(&"left", foot_world + Vector3.UP * 0.15, 1.0)
		foot_setup_ok = foot_setup.is_ok()
	_check(reach_setup_ok and foot_setup_ok, "overlay test IK targets accepted for projection")
	_check(rig.GetDebugChains().has(&"reach_left") and rig.GetDebugChains().has(&"foot_left"), "overlay test chains active before snapshot")
	overlay.queue_redraw()
	await _wait_process(2)
	var on_snapshot := overlay.get_overlay_snapshot()
	_check(on_snapshot.get("enabled") == true and on_snapshot.get("camera_found") == true, "enabled overlay snapshot finds active camera")
	_check(int(on_snapshot.get("guards", -1)) == 2, "overlay snapshot reports two pose guards")
	_check(int(on_snapshot.get("skeleton_points", 0)) > 0, "overlay projects skeleton bone points in front of camera")
	_check(int(on_snapshot.get("chain_lines", 0)) >= 2, "overlay snapshot includes arm and foot chain targets")
	var last_draw: Dictionary = on_snapshot.get("last_draw", {})
	_check(bool(last_draw.get("drawn", false)), "overlay _draw executed while enabled")
	_check(int(last_draw.get("skeleton_points", 0)) > 0 and int(last_draw.get("skeleton_lines", 0)) > 0, "overlay drew skeleton points and connecting lines")
	_check(int(last_draw.get("chain_lines", 0)) >= 2, "overlay drew active IK chain markers")
	_check(int(last_draw.get("capsule_lines", 0)) > 0, "overlay drew capsule wireframe lines")

	_press_ui("ButtonResetPose", "Reset pose in debug tab")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"pose_reset", "Debug Reset pose clears procedural overrides")
	_check(rig.GetDebugChains().is_empty(), "Debug Reset pose clears reach/foot chains")
	cam.SetYawDegrees(120.0)
	_press_ui("ButtonResetCamera", "Reset camera in debug tab")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"camera_reset", "Debug Reset camera restores default camera")
	_check_close(cam.GetYawDegrees(), 0.0, 0.01, "Debug Reset camera restores default yaw")
	_press_ui("ButtonDebugSafeReset", "Safe reset in debug tab")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"safe_reset", "Debug Safe reset reports safe_reset")
	await _wait_physics(6)
	_check(player.global_position.distance_to(world.get_spawn_position()) < 0.3, "Debug Safe reset returns character to spawn")
	_press_ui("Tab_diagnostics", "refresh diagnostics tab after resets")
	_check(debug_rejected.text.contains("blocked:invalid_direction"), "Diagnostics rejected history persists across safe reset")
	_set_ui_check("DebugOverlayCheck", false, "toggle overlay off")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"debug_overlay", "Debug overlay checkbox disables overlay")
	_check(not overlay.is_debug_enabled(), "overlay disabled again")
	var disabled_again := overlay.get_overlay_snapshot()
	_check(disabled_again.get("enabled") == false and int(disabled_again.get("chain_lines", -1)) == 0, "overlay snapshot clears after disable")

	# Phase 2: collapsible sections, panel collapse and 48dp touch targets.
	_press_ui("Tab_body_pose", "body pose tab before section tests")
	var required_sections := ["movement_actions", "movement_permissions", "movement_stations", "camera_presets", "camera_orbit", "pose_quick", "pose_joint", "pose_gaze", "pose_arms", "pose_feet", "customize_presets", "customize_outfit", "customize_colors", "customize_body", "customize_face", "customize_save", "customize_details", "visibility_actions", "visibility_tree", "visibility_notes", "graphics_detail", "graphics_options", "diagnostics_tools", "diagnostics_raw", "diagnostics_rejected", "diagnostics_notes"]
	for section_id in required_sections:
		_check(ui.get_section_ids().has(section_id), "UI has grouped section '%s'" % section_id)
	_check(ui.is_section_expanded("pose_joint"), "pose joint section starts expanded")
	var joint_section_header := _ui_find("Section_pose_joint") as Button
	var joint_section_content := _ui_find("SectionContent_pose_joint") as Control
	_check(joint_section_header != null and joint_section_header.custom_minimum_size.y >= 48.0 and joint_section_header.text.begins_with("▾"), "section header is a 48px touch target with expanded indicator")
	joint_section_header.button_pressed = false
	joint_section_header.toggled.emit(false)
	_check(not ui.is_section_expanded("pose_joint") and joint_section_content != null and not joint_section_content.visible and joint_section_header.text.begins_with("▸"), "pressing section header collapses its content and updates indicator")
	joint_section_header.button_pressed = true
	joint_section_header.toggled.emit(true)
	_check(ui.is_section_expanded("pose_joint") and joint_section_content != null and joint_section_content.visible, "pressing section header expands its content again")
	ui.call("set_section_expanded", "diagnostics_raw", false)
	_check(not ui.is_section_expanded("diagnostics_raw") and not (_ui_find("SectionContent_diagnostics_raw") as Control).visible, "long raw diagnostics can be collapsed completely")
	ui.call("set_section_expanded", "diagnostics_raw", true)

	ui.call("_set_ui_visible", true)
	await _wait_process(2)
	var collapse_panel_rect := ui.get_panel().get_global_rect()
	_press_ui("ButtonCollapsePanel", "collapse controls panel")
	await _wait_process(1)
	var expand_panel_button := _ui_find("ButtonExpandPanel") as Button
	_check(ui.is_panel_collapsed() and not ui.get_panel().visible and expand_panel_button != null and expand_panel_button.visible, "Close collapses the whole controls panel while keeping top bar available")
	_check(top_bar.visible and _ui_find("ButtonSafeReset") != null and ui.is_ui_visible(), "top bar and Reset Character stay reachable when panel is collapsed")
	_check(not ui.is_screen_point_blocked(collapse_panel_rect.get_center()), "collapsed panel no longer blocks touches over gameplay area")
	_check(not ui.is_screen_point_blocked(touch.get_joystick_center()) and not ui.is_screen_point_blocked(touch.get_button_center(&"jump")), "gameplay touch controls remain accessible with panel collapsed")
	_press_ui("ButtonExpandPanel", "reopen controls panel")
	await _wait_process(1)
	_check(not ui.is_panel_collapsed() and ui.get_panel().visible and expand_panel_button != null and not expand_panel_button.visible, "Open Controls restores panel and hides expand button")

	ui.call("_set_ui_visible", true)
	await _wait_process(2)
	var interactive_controls: Array = []
	_collect_ui_controls(ui.get_root(), interactive_controls)
	var small_targets: Array[String] = []
	var target_count := 0
	for control in interactive_controls:
		var ctrl := control as Control
		if ctrl == null:
			continue
		target_count += 1
		if ctrl.custom_minimum_size.y < 48.0:
			small_targets.append("%s(%.0f)" % [String(ctrl.name), ctrl.custom_minimum_size.y])
	_check(target_count >= 60, "interactive controls across all tabs inspected for touch target sizing (%d)" % target_count)
	_check(small_targets.is_empty(), "all buttons/checks/sliders/selectors across all tabs have >=48px touch targets (%s)" % ", ".join(small_targets))
	_check((_ui_find("ButtonMoveToForward") as Button).text == "Walk Forward 2.5 m" and (_ui_find("ButtonMoveToOrb") as Button).text == "Walk to Marker" and (_ui_find("ButtonLookAtOrb") as Button).text == "Look at Marker" and (_ui_find("ButtonFaceCamera") as Button).text == "Face Camera Direction", "frequent commands use plain-language labels")

	# Phase 2: clean inspection mode, station hiding, background/lighting and zoom.
	ui.call("_set_ui_visible", true)
	if ui.is_panel_collapsed():
		_press_ui("ButtonExpandPanel", "expand before inspection")
	await _reset_player()
	cam.SetYawDegrees(45.0)
	cam.SetDistance(5.2)
	var stage_node := world.get_node_or_null("InspectionStage") as MeshInstance3D
	var stage_ring_node := world.get_node_or_null("InspectionStageRing") as MeshInstance3D
	_check(stage_node != null and stage_ring_node != null and not stage_node.visible and not stage_ring_node.visible, "inspection stage hidden during normal arena play")
	var arena_bg := world.get_environment().background_color
	var arena_sun := world.get_sun().light_energy
	var arena_fill := world.get_fill_light().light_energy
	var stations_before := world.get_station_nodes()
	_push_touch(touch.get_joystick_center() + Vector2(70, 0), 19, true)
	await _wait_physics(4)
	_check(touch.is_joystick_active(), "joystick active before entering inspection")
	_press_ui("ButtonInspect", "enter inspection")
	await _wait_process(2)
	await _wait_physics(4)
	_check(playground.is_inspection_mode() and world.is_inspection_mode(), "Inspect activates clean inspection mode")
	_check(not touch.is_joystick_active() and touch.get_camera_touch_indices().is_empty() and touch.get_button_touch_indices().is_empty(), "entering inspection cancels tracked touch state")
	_check(player.get_horizontal_speed() < 0.1, "entering inspection stops movement")
	_check(player.global_position.distance_to(world.get_spawn_position()) < 0.3, "inspection teleports character to clean spawn point")
	_check_close(cam.GetTargetDistance(), 2.8, 0.01, "inspection camera resets to 2.8 m")
	_check_close(cam.GetPitchDegrees(), 8.0, 0.01, "inspection camera resets to 8 deg pitch")
	_check(stage_node.visible and stage_ring_node.visible, "clean studio stage and ring visible in inspection mode")
	var stations_hidden := true
	for station_node in stations_before:
		if station_node.visible:
			stations_hidden = false
	_check(stations_hidden, "arena station pads and signs hidden in inspection mode")
	_check(world.get_environment().background_color != arena_bg and world.get_sun().light_energy != arena_sun and world.get_fill_light().light_energy != arena_fill, "inspection changes studio background and lighting contrast")
	_check((_ui_find("ButtonInspect") as Button).text == "Exit Inspect" and ui.is_panel_collapsed(), "inspection collapses panel and updates Inspect button")
	var inspection_bar := _ui_find("InspectionBar") as Control
	_check(inspection_bar != null and inspection_bar.visible, "inspection zoom/exit bar is visible")
	var top_rect_after_inspect := top_bar.get_global_rect()
	_check(inspection_bar.get_global_rect().position.y >= top_rect_after_inspect.end.y, "inspection bar does not overlap top bar")
	_check(ui.is_screen_point_blocked(inspection_bar.get_global_rect().get_center()), "inspection bar reports blocked touch region")
	var yaw_before_inspect_ui := cam.GetYawDegrees()
	var inspect_bar_center := inspection_bar.get_global_rect().get_center()
	_push_touch(inspect_bar_center, 20, true)
	_push_drag(inspect_bar_center + Vector2(20, 0), 20, Vector2(20, 0))
	_push_touch(inspect_bar_center + Vector2(20, 0), 20, false)
	await _wait_physics(2)
	_check(touch.get_camera_touch_indices().is_empty() and not touch.is_joystick_active() and cam.GetYawDegrees() == yaw_before_inspect_ui, "touching inspection bar never starts camera or joystick gestures")
	var inspect_dist_before := cam.GetTargetDistance()
	_press_ui("ButtonInspectZoomIn", "inspection zoom in")
	_check(cam.GetTargetDistance() < inspect_dist_before, "inspection Zoom + brings orbit camera closer")
	var zoom_label := _ui_find("InspectionZoomLabel") as Label
	_check(zoom_label != null and zoom_label.text.contains("%.2f" % cam.GetTargetDistance()), "inspection zoom label shows current view distance")
	_press_ui("ButtonInspectZoomOut", "inspection zoom out")
	_check_close(cam.GetTargetDistance(), inspect_dist_before, 0.02, "inspection Zoom - restores view distance")
	_press_ui("ButtonInspectExit", "exit inspection")
	await _wait_process(2)
	await _wait_physics(2)
	_check(not playground.is_inspection_mode() and not world.is_inspection_mode(), "Exit Inspect leaves clean inspection mode")
	_check(not ui.is_panel_collapsed() and ui.get_panel().visible and not inspection_bar.visible, "exiting inspection restores controls panel and hides inspection bar")
	_check(world.get_environment().background_color == arena_bg and is_equal_approx(world.get_sun().light_energy, arena_sun) and is_equal_approx(world.get_fill_light().light_energy, arena_fill), "exiting inspection restores arena background and lighting")
	_check(not stage_node.visible and not stage_ring_node.visible, "inspection stage hidden again after exit")
	var stations_restored := true
	for station_node in stations_before:
		if not station_node.visible:
			stations_restored = false
	_check(stations_restored, "arena stations restored after exiting inspection")
	_push_touch(touch.get_joystick_center(), 19, false)
	ui.call("_show_tab", &"movement")
	ui.call("_set_ui_visible", true)
	await _reset_player()
	await _wait_process(2)

	# Phase 2: responsive layout math across landscape resolutions, aspect ratios and safe-area insets.
	var layout_sizes: Array[Vector2] = [Vector2(800, 480), Vector2(1024, 600), Vector2(1152, 648), Vector2(1280, 720), Vector2(1600, 720), Vector2(1680, 720), Vector2(2048, 1536)]
	var layout_failures := 0
	for screen_size in layout_sizes:
		var safe_rects: Array[Rect2] = [Rect2(Vector2.ZERO, screen_size), Rect2(Vector2(36, 0), Vector2(screen_size.x - 72, screen_size.y))]
		for safe_rect in safe_rects:
			var touch_layout := CharacterTouchControls.compute_layout(screen_size, safe_rect)
			var computed := CharacterPlaygroundUI.compute_layout(screen_size, safe_rect, touch_layout)
			var top_r: Rect2 = computed.get("top_bar", Rect2())
			var panel_r: Rect2 = computed.get("panel", Rect2())
			var show_r: Rect2 = computed.get("show_button", Rect2())
			var inspect_r: Rect2 = computed.get("inspection_bar", Rect2())
			var jump_c: Vector2 = touch_layout.get("jump_center", Vector2.ZERO)
			var joy_c: Vector2 = touch_layout.get("joystick_center", Vector2.ZERO)
			var btn_r := float(touch_layout.get("button_radius", 0.0))
			var joy_hit := float(touch_layout.get("joystick_hit_radius", 0.0))
			var joy_left := joy_c.x - joy_hit
			var joy_right := joy_c.x + joy_hit
			var joy_bottom := joy_c.y + joy_hit
			var safe_ok := top_r.position.x >= safe_rect.position.x and top_r.position.y >= safe_rect.position.y and top_r.end.x <= safe_rect.end.x and panel_r.position.x >= safe_rect.position.x and panel_r.end.x <= safe_rect.end.x and panel_r.position.y >= top_r.end.y and panel_r.end.y <= safe_rect.end.y and show_r.end.x <= safe_rect.end.x and show_r.position.y >= safe_rect.position.y and inspect_r.position.y >= top_r.end.y and inspect_r.end.x <= safe_rect.end.x
			var touch_ok := panel_r.end.y <= jump_c.y - btn_r - 12.0 and panel_r.position.x > joy_right + 8.0 and joy_left >= safe_rect.position.x and joy_bottom <= safe_rect.end.y and jump_c.x + btn_r <= safe_rect.end.x and jump_c.x - btn_r > joy_right
			var size_ok := panel_r.size.x >= 300.0 and panel_r.size.y >= 150.0 and top_r.size.y >= 60.0 and show_r.size.y >= 48.0 and inspect_r.size.y >= 60.0
			if not (safe_ok and touch_ok and size_ok):
				layout_failures += 1
				print("  LAYOUT FAIL %s safe=%s top=%s panel=%s jump=%s joy=%s" % [str(screen_size), str(safe_rect), str(top_r), str(panel_r), str(jump_c), str(joy_c)])
	_check(layout_failures == 0, "responsive layout stays inside safe area, avoids gameplay controls and keeps readable panel across 7 resolutions/aspects x 2 insets (%d failures)" % layout_failures)
	var layout_1680: Dictionary = CharacterPlaygroundUI.compute_layout(Vector2(1680, 720), Rect2(0, 0, 1680, 720), CharacterTouchControls.compute_layout(Vector2(1680, 720), Rect2(0, 0, 1680, 720)))
	_check(bool(layout_1680.get("top_title_visible", false)), "wide landscape top bar shows title")
	var layout_800: Dictionary = CharacterPlaygroundUI.compute_layout(Vector2(800, 480), Rect2(0, 0, 800, 480), CharacterTouchControls.compute_layout(Vector2(800, 480), Rect2(0, 0, 800, 480)))
	_check(not bool(layout_800.get("top_title_visible", true)), "compact landscape hides wide title to keep controls roomy")
	var converted_safe := MobileLayout.normalize_safe_rect(Vector2(1152, 648), Vector2(2304, 1296), Rect2i(72, 0, 2160, 1296), Vector2i(0, 0))
	_check(is_equal_approx(converted_safe.position.x, 36.0) and converted_safe.end.x <= 1152.0 and converted_safe.size.x > 1000.0, "physical notch safe-area pixels convert to logical UI coordinates")
	var fallback_safe := MobileLayout.normalize_safe_rect(Vector2(1280, 720), Vector2.ZERO, Rect2i(), Vector2i.ZERO)
	_check(fallback_safe == Rect2(0, 0, 1280, 720), "invalid safe-area data falls back to full viewport")

	# Hide UI / show UI and touch blocker behavior.
	ui.call("_set_ui_visible", true)
	await _reset_player()
	cam.ResetCamera()
	await _wait_process(2)
	var panel_rect := ui.get_panel().get_global_rect()
	var top_rect := top_bar.get_global_rect()
	var show_rect := show_button.get_global_rect()
	_check(ui.is_screen_point_blocked(panel_rect.get_center()), "visible panel blocks touches in its center")
	_check(ui.is_screen_point_blocked(top_rect.get_center()), "visible top bar blocks touches in its center")
	_press_ui("ButtonHideUI", "Hide UI")
	_check(not ui.is_ui_visible() and not top_bar.visible and not panel.visible and show_button.visible, "Hide UI hides top bar/panel and shows Show UI button")
	_check(ui.is_screen_point_blocked(show_button.get_global_rect().get_center()), "hidden-UI Show UI button reports blocked touch region")
	_check(not ui.is_screen_point_blocked(panel_rect.get_center()), "hidden panel area no longer blocks touches")
	_check(not ui.is_screen_point_blocked(top_rect.get_center()), "hidden top bar area no longer blocks touches")
	var yaw_before_hidden_drag := cam.GetYawDegrees()
	var panel_center := panel_rect.get_center()
	_push_touch(panel_center, 9, true)
	await _wait_physics(1)
	_check(touch.get_camera_touch_indices().has(9), "touch on former panel area starts camera drag when UI hidden")
	_push_drag(panel_center + Vector2(40, 0), 9, Vector2(40, 0))
	await _wait_physics(1)
	_check_close(wrapf(cam.GetYawDegrees(), -180.0, 180.0), wrapf(yaw_before_hidden_drag, -180.0, 180.0) - 40.0 * touch.touch_yaw_sensitivity, 0.15, "hidden-UI panel-area drag orbits camera rightward")
	_push_touch(panel_center + Vector2(40, 0), 9, false)
	await _wait_physics(1)
	_check(touch.get_camera_touch_indices().is_empty(), "hidden-UI panel-area drag releases cleanly")
	_press_ui("ButtonShowUI", "Show UI")
	_check(ui.is_ui_visible() and top_bar.visible and panel.visible and not show_button.visible, "Show UI restores top bar and panel")
	_check(ui.is_screen_point_blocked(panel_rect.get_center()) and ui.is_screen_point_blocked(top_rect.get_center()), "restored UI blocks panel/top bar touches again")
	_check(ui.is_screen_point_blocked(show_rect.get_center()), "restored top bar covers the former Show UI button region")

	_restore_default_save()
	app.ResetAppearance()
	await _guard_frames(1)
	_section_done()


func _push_touch_canceled(position: Vector2, index: int) -> void:
	var ev := InputEventScreenTouch.new()
	ev.position = position
	ev.index = index
	ev.pressed = false
	ev.canceled = true
	root.push_input(ev, true)


func _ui_scroll_to(scroll: ScrollContainer, control: Control) -> void:
	if scroll != null and control != null:
		scroll.ensure_control_visible(control)
	for i in 2:
		await process_frame


func _ui_tap_touch(position: Vector2, index: int) -> void:
	_push_touch(position, index, true)
	await _wait_process(1)
	_push_touch(position, index, false)
	await _wait_process(2)


func _ui_drag_touch(from: Vector2, index: int, step: Vector2, count: int) -> void:
	_push_touch(from, index, true)
	await _wait_process(1)
	var p := from
	for i in count:
		p += step
		_push_drag(p, index, step)
		await _wait_process(1)
	_push_touch(p, index, false)
	await _wait_process(1)


func _test_mobile_panel_gestures() -> void:
	_section("Mobile panel native scrolling, Model tab UI and multitouch gesture ownership")
	await _reset_player(true)
	perf.SetAccessoriesVisible(true)
	playground.set_debug_overlay_enabled(false)
	ui.call("_set_ui_visible", true)
	ui.call("_set_panel_collapsed", false)
	ui.call("_show_tab", &"model")
	await _wait_process(3)
	await _guard_frames(1)
	var scroll := _ui_find("PanelScroll") as ScrollContainer
	var content := _ui_find("PanelContent") as Control
	var panel := ui.get_panel()
	if not _check(scroll != null and content != null and panel != null, "panel ScrollContainer, content and panel resolve"):
		_section_done()
		return
	_check(scroll.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED and not scroll.get_h_scroll_bar().visible, "panel disables horizontal scrolling")
	_check(ui.get_active_tab() == &"model" and scroll.mouse_filter == Control.MOUSE_FILTER_STOP, "Model & Clothing tab is active and scroll viewport owns touches")

	# Audit all tabs for horizontal overflow, cramped minimum widths and clipped labels.
	var min_width_issues: Array[String] = []
	var horizontal_issues: Array[String] = []
	var clipped_buttons: Array[String] = []
	var reset_issues: Array[String] = []
	for tab in CharacterPlaygroundUI.TAB_IDS:
		ui.call("_show_tab", tab)
		await _wait_process(2)
		var min_width := content.get_combined_minimum_size().x
		if min_width > 320.0:
			min_width_issues.append("%s=%.0fpx" % [String(tab), min_width])
		var scroll_rect := scroll.get_global_rect()
		if content.get_global_rect().end.x > scroll_rect.end.x + 1.5:
			horizontal_issues.append("%s content %.0f>%.0f" % [String(tab), content.get_global_rect().end.x, scroll_rect.end.x])
		for node in content.find_children("*", "Control", true, false):
			var ctrl := node as Control
			if ctrl == null or not ctrl.is_visible_in_tree() or ctrl.size.x <= 1.0:
				continue
			if ctrl.get_global_rect().end.x > scroll_rect.end.x + 1.5:
				horizontal_issues.append("%s %s" % [String(tab), String(ctrl.name)])
		for node in content.find_children("*", "Button", true, false):
			var button := node as Button
			if button == null or not button.is_visible_in_tree() or button.text.is_empty() or button is OptionButton or button is ColorPickerButton:
				continue
			var font := button.get_theme_font("font")
			var font_size := button.get_theme_font_size("font_size")
			var text_w := font.get_string_size(button.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
			var style_min := button.get_theme_stylebox("normal").get_minimum_size().x
			var need := text_w + style_min
			if need > button.size.x + 1.0:
				clipped_buttons.append("%s/%s '%s' %.0f>%.0f" % [String(tab), String(button.name), button.text, need, button.size.x])
			if button.text == "Reset" and (button.size.x < need + 2.0 or button.custom_minimum_size.y < 48.0):
				reset_issues.append("%s/%s %.0f>%.0f" % [String(tab), String(button.name), need, button.size.x])
	_check(min_width_issues.is_empty(), "every tab content fits a 360px-wide phone drawer (min widths <=320px) (%s)" % ", ".join(min_width_issues))
	_check(horizontal_issues.is_empty(), "no visible tab controls extend past the panel scroll viewport (%s)" % ", ".join(horizontal_issues.slice(0, 5)))
	_check(clipped_buttons.is_empty(), "no button or checkbox labels are truncated across all eight tabs (%s)" % ", ".join(clipped_buttons.slice(0, 6)))
	_check(reset_issues.is_empty(), "all Reset buttons fit their full label with 48px targets (%s)" % ", ".join(reset_issues))

	var tab_flow := _ui_find("TabButtons") as GridContainer
	var panel_width := panel.get_global_rect().size.x
	var narrow_screen := Vector2(360.0, 640.0)
	var narrow_layout := CharacterPlaygroundUI.compute_layout(narrow_screen, Rect2(Vector2.ZERO, narrow_screen), CharacterTouchControls.compute_layout(narrow_screen, Rect2(Vector2.ZERO, narrow_screen)))
	var narrow_panel := narrow_layout.get("panel", Rect2()) as Rect2
	var narrow_fits := narrow_panel.position.x >= 10.0 and narrow_panel.end.x <= narrow_screen.x - 10.0 and narrow_panel.size.x >= 300.0
	_check(tab_flow != null and tab_flow.columns == (4 if panel_width >= 352.0 else 3) and narrow_fits, "tab grid uses 4 columns at panel width >=352px and 3 on narrower drawers, and a 360px computed drawer fits the safe width")
	var tab_label_issues: Array[String] = []
	for tab in CharacterPlaygroundUI.TAB_IDS:
		var tab_button := _ui_find("Tab_%s" % String(tab)) as Button
		if tab_button == null:
			tab_label_issues.append("%s missing" % String(tab))
			continue
		var font := tab_button.get_theme_font("font")
		var font_size := tab_button.get_theme_font_size("font_size")
		var text_w := font.get_string_size(tab_button.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		var compact_cell_width := (360.0 - 24.0 - 12.0) / 4.0
		var horizontal_padding := tab_button.get_theme_stylebox("normal").get_minimum_size().x
		if tab_button.custom_minimum_size.y < 48.0 or text_w + horizontal_padding > compact_cell_width:
			tab_label_issues.append("%s w=%.0f" % [String(tab), text_w])
	_check(tab_label_issues.is_empty(), "all eight tab labels (including Actions/Body & Pose/Diagnostics) fit a 360px drawer without clipping (%s)" % ", ".join(tab_label_issues))
	var compact_counter := 0
	ui.call("_set_compact_top_bar", true)
	ui.call("_sync_inspection_ui")
	await _wait_process(1)
	var compact_buttons: Array[Button] = [_ui_find("ButtonInspect") as Button, _ui_find("ButtonSafeReset") as Button, _ui_find("ButtonHideUI") as Button, _ui_find("ButtonExpandPanel") as Button]
	var compact_width_sum := 0.0
	for compact_button in compact_buttons:
		if compact_button == null:
			continue
		compact_counter += 1
		var font := compact_button.get_theme_font("font")
		var font_size := compact_button.get_theme_font_size("font_size")
		var text_w := font.get_string_size(compact_button.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		var style_min := compact_button.get_theme_stylebox("normal").get_minimum_size().x
		_check(text_w + style_min <= compact_button.custom_minimum_size.x + 0.5, "compact top-bar button '%s' fits its label" % compact_button.text)
		compact_width_sum += compact_button.custom_minimum_size.x
	_check(compact_counter == 4 and compact_width_sum + 12.0 <= 280.0, "compact top bar fits 320px-wide screens including collapsed panel Menu button")
	_check((_ui_find("ButtonSafeReset") as Button).text == "Reset" and (_ui_find("ButtonInspect") as Button).text == "Inspect", "compact top bar uses short untruncated Reset/Inspect labels")
	ui.call("_set_compact_top_bar", false)
	ui.call("_sync_inspection_ui")
	await _wait_process(1)
	_check((_ui_find("ButtonSafeReset") as Button).text == "Reset Character" and (_ui_find("ButtonInspect") as Button).text == "Inspect", "regular-width top bar restores Reset Character wording")

	# Model & Clothing panel content, hierarchy checkboxes, mixed tri-state and actions.
	ui.call("_show_tab", &"model")
	await _wait_process(2)
	scroll.scroll_vertical = 0
	await _wait_process(1)
	var vis_manager := app.get_visibility_manager()
	var vis_summary := _ui_find("VisibilitySummary") as Label
	_check(vis_summary != null and vis_summary.text.contains("Model & Clothing") and vis_summary.text.contains("21 of 21 parts shown") and vis_summary.text.contains("13 clothing pieces") and vis_summary.text.contains("Mixed groups: 0"), "Model & Clothing summary reports human-readable part and clothing counts")
	var model_control_issues: Array[String] = []
	for id in vis_manager.get_ordered_ids():
		var check := _ui_find("Visibility_%s" % String(id)) as CheckBox
		if check == null or check.text != vis_manager.get_label(String(id)) or check.custom_minimum_size.y < 48.0 or check.tooltip_text.is_empty() or not check.button_pressed:
			model_control_issues.append(String(id))
	_check(model_control_issues.is_empty(), "all 30 group/leaf visibility checkboxes exist, are labeled, checked, tooltipped and 48px tall (%s)" % ", ".join(model_control_issues))
	for action_name in ["ButtonVisibilityShowAll", "ButtonVisibilityHideAll", "ButtonVisibilityRestoreDefaults"]:
		_check(_ui_find(action_name) is Button, "Model & Clothing action '%s' exists" % action_name)
	_check(ui.get_section_ids().has("visibility_actions") and ui.get_section_ids().has("visibility_tree") and ui.get_section_ids().has("visibility_notes"), "Model & Clothing panel has grouped action, tree and concealment-limitations sections")
	_check(not ui.is_section_expanded("visibility_notes"), "concealment-limitations notes are available but collapsed by default")

	# Tap on a visibility checkbox through synthetic ScreenTouch (custom panel input path).
	var chk_character := _ui_find("Visibility_character") as CheckBox
	await _ui_scroll_to(scroll, chk_character)
	_check(scroll.get_global_rect().has_point(chk_character.get_global_rect().get_center()), "character visibility row is visible in the scroll viewport")
	var player_pos_before := player.global_position
	var yaw_before := cam.GetYawDegrees()
	var dist_before := cam.GetTargetDistance()
	await _ui_tap_touch(chk_character.get_global_rect().get_center(), 11)
	_check(int(app.get_visibility_summary().get("hidden_leaves", -1)) == 21 and not app.is_item_visible(&"character") and not app.is_item_visible(&"upper_cape"), "custom touch tap on Character checkbox hides all 21 leaves")
	_check(vis_summary.text.contains("0 of 21 parts shown") and vis_summary.text.contains("21 hidden"), "summary refreshes immediately after hiding all")
	_check(player.global_position.distance_to(player_pos_before) < 0.02 and is_equal_approx(cam.GetYawDegrees(), yaw_before) and is_equal_approx(cam.GetTargetDistance(), dist_before), "tapping panel controls does not move character or rotate/zoom camera")
	_check(touch.get_camera_touch_indices().is_empty() and not touch.is_joystick_active(), "panel touch never starts gameplay camera or joystick gestures")
	var show_all_button := _ui_find("ButtonVisibilityShowAll") as Button
	await _ui_scroll_to(scroll, show_all_button)
	await _ui_tap_touch(show_all_button.get_global_rect().get_center(), 12)
	_check(int(app.get_visibility_summary().get("hidden_leaves", -1)) == 0 and app.is_item_visible(&"upper_cape") and vis_summary.text.contains("21 of 21 parts shown"), "custom touch tap on Show All restores every part")
	_check((chk_character.get_theme_icon(&"checked")) != null, "tri-state checkbox icons are generated")

	# Mixed group state and checkbox tri-state icon behavior.
	_expect(app.SetItemVisible(&"upper_cape", false), CharacterCommandResult.Status.ACCEPTED, &"visibility_changed", "hide cape for mixed tri-state UI check")
	ui.call("_show_tab", &"model")
	await _wait_process(2)
	_check(ui.is_visibility_group_mixed(&"upper_clothing") and ui.is_visibility_control_mixed(&"upper_clothing") and vis_summary.text.contains("Mixed groups: 3"), "Upper clothing group shows mixed checkbox icon when Back cape is hidden")
	var group_check := _ui_find("Visibility_upper_clothing") as CheckBox
	await _ui_scroll_to(scroll, group_check)
	var group_parts := vis_manager.get_descendant_leaves(&"upper_clothing")
	await _ui_tap_touch(group_check.get_global_rect().get_center(), 13)
	_check(app.get_visibility_group_state(&"upper_clothing") == "on" and app.is_item_visible(&"upper_cape") and not ui.is_visibility_control_mixed(&"upper_clothing"), "tapping a mixed group reveals the whole group and clears mixed icon")
	await _ui_tap_touch(group_check.get_global_rect().get_center(), 14)
	var all_upper_hidden := app.get_visibility_group_state(&"upper_clothing") == "off"
	for part in group_parts:
		if app.is_item_visible(part):
			all_upper_hidden = false
	_check(all_upper_hidden and app.is_item_visible(&"lower_front_skirt"), "tapping an on group hides only its descendants")
	app.SetAllVisible(true)
	ui.call("_show_tab", &"model")
	await _wait_process(2)

	# Tap versus drag threshold and drag-anywhere scrolling.
	scroll.scroll_vertical = 0
	await _wait_process(1)
	await _ui_scroll_to(scroll, chk_character)
	var chk_state_before := app.is_item_visible(&"character")
	var tap_scroll_before := scroll.scroll_vertical
	var chk_pos := chk_character.get_global_rect().get_center()
	_push_touch(chk_pos, 15, true)
	await _wait_process(1)
	_push_drag(chk_pos + Vector2(0, -3), 15, Vector2(0, -3))
	await _wait_process(1)
	_push_touch(chk_pos + Vector2(0, -3), 15, false)
	await _wait_process(2)
	_check(app.is_item_visible(&"character") != chk_state_before and scroll.scroll_vertical == tap_scroll_before, "sub-threshold 3px movement remains a tap and preserves scroll offset (%d -> %d)" % [tap_scroll_before, scroll.scroll_vertical])
	app.SetAllVisible(true)
	ui.call("_show_tab", &"model")
	await _wait_process(2)
	scroll.scroll_vertical = 0
	await _wait_process(1)
	await _ui_scroll_to(scroll, chk_character)
	var scroll_before_drag := scroll.scroll_vertical
	var hidden_before_drag := int(app.get_visibility_summary().get("hidden_leaves", -1))
	await _ui_drag_touch(chk_character.get_global_rect().get_center(), 16, Vector2(0, -14), 8)
	await _wait_process(2)
	_check(scroll.scroll_vertical > scroll_before_drag, "swiping upward starting on a checkbox scrolls panel content")
	_check(int(app.get_visibility_summary().get("hidden_leaves", -1)) == hidden_before_drag and hidden_before_drag == 0, "drag beyond threshold scrolls without toggling checkbox under finger")
	ui.cancel_panel_gestures()

	# Inertia/fling, clamping and cancellation.
	ui.call("_show_tab", &"model")
	await _wait_process(2)
	scroll.scroll_vertical = 0
	await _wait_process(1)
	await _ui_scroll_to(scroll, chk_character)
	var flick_start := chk_character.get_global_rect().get_center()
	await _ui_drag_touch(flick_start, 17, Vector2(0, -14), 7)
	var at_release := scroll.scroll_vertical
	var release_velocity := ui.get_panel_scroll_velocity()
	await _wait_process(10)
	var after_inertia := scroll.scroll_vertical
	_check(at_release > 0 and after_inertia > at_release, "releasing a flick continues scrolling with inertia (%d -> %d)" % [at_release, after_inertia])
	_check(absf(release_velocity) >= CharacterPlaygroundUI.PANEL_FLING_MIN_SPEED, "flick release velocity exceeds inertia threshold")
	ui.cancel_panel_gestures()
	_check(not ui.is_panel_scroll_dragging() and is_zero_approx(ui.get_panel_scroll_velocity()), "cancel_panel_gestures clears drag state and inertia")
	scroll.scroll_vertical = 0
	await _wait_process(1)
	await _ui_scroll_to(scroll, chk_character)
	await _ui_drag_touch(chk_character.get_global_rect().get_center(), 18, Vector2(0, 18), 5)
	_check(scroll.scroll_vertical == 0, "downward pull at top clamps without negative scroll")
	ui.cancel_panel_gestures()
	var max_scroll := int(ui.call("_max_panel_scroll"))
	scroll.scroll_vertical = max_scroll
	await _wait_process(1)
	var bottom_row := _ui_find("Visibility_accessory_ribbon") as CheckBox
	await _ui_drag_touch(bottom_row.get_global_rect().get_center(), 18, Vector2(0, -18), 5)
	_check(scroll.scroll_vertical == max_scroll, "upward pull at bottom stays clamped to max scroll")
	ui.cancel_panel_gestures()

	# Horizontal swipes and interrupted gestures must never become checkbox taps.
	ui.call("_show_tab", &"model")
	await _wait_process(2)
	await _ui_scroll_to(scroll, chk_character)
	var horizontal_scroll_before := scroll.scroll_vertical
	await _ui_drag_touch(chk_character.get_global_rect().get_center(), 26, Vector2(15, 0), 3)
	_check(app.is_item_visible(&"character") and scroll.scroll_vertical == horizontal_scroll_before, "horizontal swipe across checkbox neither toggles nor scrolls")
	app.SetAllVisible(true)
	for interruption in ["focus", "resize"]:
		await _ui_scroll_to(scroll, chk_character)
		var interrupted_start := chk_character.get_global_rect().get_center()
		_push_touch(interrupted_start, 27, true)
		_push_drag(interrupted_start + Vector2(0, -24), 27, Vector2(0, -24))
		if interruption == "focus":
			ui.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
		else:
			root.size_changed.emit()
		_check(not ui.is_panel_scroll_dragging() and is_zero_approx(ui.get_panel_scroll_velocity()), "%s interruption cancels panel touch ownership" % interruption)
		_push_touch(interrupted_start + Vector2(0, -24), 27, false)
		ui.cancel_panel_gestures()

	# Tab switch cancels an active panel gesture; canceled Touch event stops without inertia or tap.
	ui.call("_show_tab", &"model")
	await _wait_process(2)
	scroll.scroll_vertical = 0
	await _wait_process(1)
	await _ui_scroll_to(scroll, chk_character)
	var cancel_pos := chk_character.get_global_rect().get_center()
	_push_touch(cancel_pos, 19, true)
	await _wait_process(1)
	for i in 4:
		_push_drag(cancel_pos + Vector2(0, -14.0 * float(i + 1)), 19, Vector2(0, -14))
		await _wait_process(1)
	_check(ui.is_panel_scroll_dragging() and scroll.scroll_vertical > 0, "drag is active before cancellation")
	ui.call("_show_tab", &"camera")
	await _wait_process(2)
	_check(not ui.is_panel_scroll_dragging() and is_zero_approx(ui.get_panel_scroll_velocity()) and scroll.scroll_vertical == 0, "tab switch cancels active panel drag, inertia and resets scroll")
	var yaw_cancel := cam.GetYawDegrees()
	_push_touch(Vector2(100, 100), 19, false)
	await _wait_process(2)
	_check(is_equal_approx(cam.GetYawDegrees(), yaw_cancel), "stale release after panel cancellation is ignored and does not orbit camera")
	ui.call("_show_tab", &"model")
	await _wait_process(2)
	scroll.scroll_vertical = 0
	await _wait_process(1)
	await _ui_scroll_to(scroll, chk_character)
	var canceled_start := chk_character.get_global_rect().get_center()
	_push_touch(canceled_start, 20, true)
	await _wait_process(1)
	for i in 4:
		_push_drag(canceled_start + Vector2(0, -14.0 * float(i + 1)), 20, Vector2(0, -14))
		await _wait_process(1)
	var before_canceled_release := scroll.scroll_vertical
	_check(ui.is_panel_scroll_dragging() and before_canceled_release > 0, "drag active before OS canceled touch")
	_push_touch_canceled(canceled_start + Vector2(0, -56), 20)
	await _wait_process(1)
	var after_canceled_release := scroll.scroll_vertical
	await _wait_process(6)
	_check(not ui.is_panel_scroll_dragging() and is_zero_approx(ui.get_panel_scroll_velocity()) and scroll.scroll_vertical == after_canceled_release, "OS-canceled touch cancels scroll without inertia or further movement")
	_check(int(app.get_visibility_summary().get("hidden_leaves", -1)) == 0, "canceled or dragged panel touches never toggle controls")
	# Collapse cancels active drag and hides panel.
	await _ui_scroll_to(scroll, chk_character)
	var collapse_start := chk_character.get_global_rect().get_center()
	_push_touch(collapse_start, 21, true)
	await _wait_process(1)
	for i in 4:
		_push_drag(collapse_start + Vector2(0, -14.0 * float(i + 1)), 21, Vector2(0, -14))
		await _wait_process(1)
	_check(ui.is_panel_scroll_dragging(), "drag active before panel collapse")
	ui.call("_set_panel_collapsed", true)
	await _wait_process(2)
	_check(ui.is_panel_collapsed() and not panel.visible and not ui.is_panel_scroll_dragging() and is_zero_approx(ui.get_panel_scroll_velocity()), "collapsing panel cancels active drag and inertia")
	_push_touch(collapse_start + Vector2(0, -56), 21, false)
	await _wait_process(1)
	ui.call("_set_panel_collapsed", false)
	await _wait_process(2)
	_check(not ui.is_panel_collapsed() and panel.visible, "panel expands again after collapse cancellation test")

	# Slider drag isolation: touch/mouse drags on HSlider never scroll panel; mouse drag changes value.
	app.ResetAppearance()
	ui.call("_show_tab", &"customize")
	await _wait_process(2)
	var height_slider := _ui_find("BodyParam_height") as HSlider
	if not _check(height_slider != null, "height slider exists for isolation test"):
		_section_done()
		return
	await _ui_scroll_to(scroll, height_slider)
	var slider_rect := height_slider.get_global_rect()
	var track_point := slider_rect.position + Vector2(slider_rect.size.x * 0.65, slider_rect.size.y * 0.5)
	_check(scroll.get_global_rect().has_point(track_point) and bool(ui.call("_is_pointer_over_exclusive_control", track_point)), "height slider point is visible and classified as exclusive")
	var slider_scroll_before := scroll.scroll_vertical
	var height_before := float(app.get_body_parameters().get("height", 1.0))
	var player_before_slider := player.global_position
	var cam_yaw_before := cam.GetYawDegrees()
	var cam_dist_before := cam.GetTargetDistance()
	await _ui_drag_touch(track_point, 22, Vector2(-10, -4), 6)
	await _wait_process(2)
	_check(scroll.scroll_vertical == slider_scroll_before and not ui.is_panel_scroll_dragging(), "touch drag starting on a slider never scrolls the panel")
	_check(player.global_position.distance_to(player_before_slider) < 0.02 and is_equal_approx(cam.GetYawDegrees(), cam_yaw_before) and is_equal_approx(cam.GetTargetDistance(), cam_dist_before), "slider-area touch never moves character or orbits/zooms camera")
	ui.cancel_panel_gestures()
	await create_timer(0.2).timeout
	scroll.scroll_vertical = slider_scroll_before
	await _wait_process(1)
	height_before = float(app.get_body_parameters().get("height", 1.0))
	_push_mouse_button(track_point, MOUSE_BUTTON_LEFT, true)
	await _wait_process(1)
	for i in 5:
		_push_mouse_motion(track_point + Vector2(-10.0 * float(i + 1), 0), Vector2(-10, 0), MOUSE_BUTTON_MASK_LEFT)
		await _wait_process(1)
	_push_mouse_button(track_point + Vector2(-50, 0), MOUSE_BUTTON_LEFT, false)
	await _wait_process(2)
	_check(not is_equal_approx(float(app.get_body_parameters().get("height", 1.0)), height_before), "dragging the height slider changes its body value")
	_check(scroll.scroll_vertical == slider_scroll_before and is_zero_approx(ui.get_panel_scroll_velocity()), "slider value drag does not scroll the panel")
	_check(player.global_position.distance_to(player_before_slider) < 0.02 and is_equal_approx(cam.GetYawDegrees(), cam_yaw_before) and is_equal_approx(cam.GetTargetDistance(), cam_dist_before), "slider value drag moves neither character nor camera")
	app.SetBodyParameter(&"height", 1.0)
	await _guard_frames(1)

	# Swiping over buttons/labels changes only scroll, never customization/camera/player state.
	app.ResetAppearance()
	_expect(app.SetBodyParameter(&"height", 1.05), CharacterCommandResult.Status.ACCEPTED, &"parameter_set", "height deviates before Customize swipe test")
	ui.call("_show_tab", &"customize")
	await _wait_process(2)
	var preset_button := _ui_find("ButtonPreset_default") as Button
	await _ui_scroll_to(scroll, preset_button)
	var preset_scroll_before := scroll.scroll_vertical
	var preset_id_before := app.get_active_preset_id()
	var morphs_before := JSON.stringify(app.get_morphs())
	var height_swipe_before := float(app.get_body_parameters().get("height", 1.0))
	var yaw_swipe := cam.GetYawDegrees()
	var pos_swipe := player.global_position
	await _ui_drag_touch(preset_button.get_global_rect().get_center(), 23, Vector2(0, -12), 7)
	await _wait_process(2)
	_check(scroll.scroll_vertical > preset_scroll_before, "swipe starting on a Customize button scrolls panel content")
	_check(is_equal_approx(float(app.get_body_parameters().get("height", 1.0)), height_swipe_before) and app.get_active_preset_id() == preset_id_before and JSON.stringify(app.get_morphs()) == morphs_before, "panel swipe does not activate preset or change body/morph customization values")
	_check(player.global_position.distance_to(pos_swipe) < 0.02 and is_equal_approx(cam.GetYawDegrees(), yaw_swipe), "panel swipe does not move character or rotate camera")
	ui.cancel_panel_gestures()
	app.ResetAppearance()
	await _guard_frames(1)

	# Simultaneous joystick + panel scroll multitouch ownership.
	await _reset_player(true)
	ui.call("_show_tab", &"movement")
	await _wait_process(2)
	scroll.scroll_vertical = 0
	await _wait_process(1)
	var actions_header := _ui_find("Section_movement_actions") as Button
	await _ui_scroll_to(scroll, actions_header)
	var panel_touch_start := actions_header.get_global_rect().get_center()
	_check(scroll.get_global_rect().has_point(panel_touch_start), "movement section header is inside scroll viewport for multitouch test")
	var joy_center := touch.get_joystick_center()
	var multi_pos_before := player.global_position
	var multi_yaw_before := cam.GetYawDegrees()
	_push_touch(joy_center + Vector2(70, 0), 24, true)
	await _wait_physics(3)
	_check(touch.is_joystick_active(), "joystick finger owns movement gesture before panel multitouch")
	_push_touch(panel_touch_start, 25, true)
	await _wait_process(1)
	var multi_point := panel_touch_start
	for i in 6:
		multi_point += Vector2(0, -12)
		_push_drag(multi_point, 25, Vector2(0, -12))
		await _wait_process(1)
	_check(scroll.scroll_vertical > 0 and touch.is_joystick_active(), "panel scroll with a second finger keeps joystick movement active simultaneously")
	_check(touch.get_camera_touch_indices().is_empty() and is_equal_approx(cam.GetYawDegrees(), multi_yaw_before), "second finger scrolling panel never joins camera orbit")
	await _wait_physics(3)
	_check(player.global_position.distance_to(multi_pos_before) > 0.03, "character keeps moving while panel scrolls on another finger")
	_push_touch(multi_point, 25, false)
	await _wait_process(1)
	ui.cancel_panel_gestures()
	_push_touch(joy_center + Vector2(70, 0), 24, false)
	await _wait_physics(2)
	_check(not touch.is_joystick_active() and touch.get_camera_touch_indices().is_empty(), "joystick release ends movement independently of panel finger release")
	_check(int(app.get_visibility_summary().get("hidden_leaves", -1)) == 0 and app.get_equipped(&"upper_clothing") != &"", "panel scroll/gesture isolation leaves visibility and equipment unchanged")

	await _reset_player(true)
	ui.call("_set_compact_top_bar", false)
	ui.call("_sync_inspection_ui")
	ui.call("_show_tab", &"movement")
	ui.call("_set_ui_visible", true)
	ui.call("_set_panel_collapsed", false)
	await _wait_process(2)
	_section_done()


func _test_universal_definitions() -> void:
	_section("Universal definitions, Scout mannequin, mapping, switching and diagnostics")
	await _reset_player()
	var rosalie_def: CharacterDefinition = player.get_character_definition()
	if _check(rosalie_def != null, "Rosalie controller resolves a CharacterDefinition"):
		_expect(rosalie_def.validate(), CharacterCommandResult.Status.ACCEPTED, &"definition_valid", "Rosalie definition validates")
		_check(rosalie_def.character_id == &"rosalie_blackwood" and rosalie_def.supports_appearance and rosalie_def.apply_authored_material_fix, "Rosalie definition preserves identity and appearance capabilities")
		_check(rosalie_def.get_visual_scene_path() == "res://scenes/rosalie_blackwood.tscn" and rosalie_def.load_visual_scene() != null, "Rosalie definition references the authored visual scene")
		_check(is_equal_approx(rosalie_def.height_m, 1.72) and is_equal_approx(rosalie_def.capsule_height, 1.72) and is_equal_approx(rosalie_def.capsule_radius, 0.3), "Rosalie definition carries body/collision dimensions")
		_check(rosalie_def.movement_config != null and is_equal_approx(rosalie_def.movement_config.run_speed, default_config.run_speed), "Rosalie definition carries movement configuration")
		_check(rosalie_def.get_bone_name(&"thigh_left") == &"Tigh.L" and rosalie_def.get_bone_name(&"upper_arm_left") == &"Upper_Arm.L" and rosalie_def.get_bone_name(&"foot_right") == &"Foot.R", "Rosalie semantic bone roles map to authored bones")
		_check(rosalie_def.get_animation_clip(&"idle") == &"Idle" and rosalie_def.get_animation_clip(&"walk") == &"Walk" and rosalie_def.get_animation_clip(&"run", &"") == &"", "Rosalie definition maps authored clips and leaves optional clips absent")
		var rdiag := rig.get_definition_diagnostics()
		_check((rdiag.get("missing_roles", []) as Array).is_empty(), "Rosalie mapping has no missing required roles")
		_check((rdiag.get("mapping_errors", []) as Array).is_empty(), "Rosalie rig reports no definition mapping errors")
		var rcounts: Array = rdiag.get("skeleton_bone_counts", []) as Array
		_check(rcounts.size() == 2 and int(rcounts[0]) == 141 and int(rcounts[1]) == 141, "Rosalie definition maps both 141-bone skeletons")
		var rclips: Dictionary = rdiag.get("clips", {}) as Dictionary
		_check(bool((rclips.get("idle", {}) as Dictionary).get("available", false)) and bool((rclips.get("walk", {}) as Dictionary).get("available", false)), "Rosalie mapped clips resolve in its AnimationPlayer")
		var profiles := rig.get_joint_profiles()
		var head_profile := profiles.get(&"Head") as JointProfile
		var elbow_profile := profiles.get(&"Lower_Arm.L") as JointProfile
		_check(head_profile != null and is_equal_approx(head_profile.swing_limit_degrees, 45.0) and is_equal_approx(head_profile.twist_limit_degrees, 55.0) and not head_profile.auto_twist_axis, "Rosalie Head profile keeps fixed axis with mode5-preserving twist margin")
		_check(elbow_profile != null and elbow_profile.mode == JointProfile.Mode.HINGE and is_equal_approx(elbow_profile.hinge_min_degrees, -10.0) and is_equal_approx(elbow_profile.hinge_max_degrees, 135.0), "Rosalie elbow hinge profile matches legacy limits")
		_check(head_profile != null and head_profile.role == &"head", "Rosalie joint profiles use semantic roles")
		_check(not player.get_locomotion().has_authored_run_clip() and not player.get_locomotion().has_authored_jump_clip(), "Rosalie authored-clip absence remains reported honestly")

		# Definition validation catches structural errors; sanitization bounds values.
		var bad_roles := rosalie_def.sanitized_copy()
		bad_roles.bone_roles.erase(&"head")
		_expect(bad_roles.validate(), CharacterCommandResult.Status.BLOCKED, &"missing_bone_role", "definition validation rejects a missing required role")
		var bad_clips := rosalie_def.sanitized_copy()
		bad_clips.animation_clips.erase(&"idle")
		_expect(bad_clips.validate(), CharacterCommandResult.Status.BLOCKED, &"missing_animation_mapping", "definition validation rejects missing idle/walk mapping")
		var bad_schema := rosalie_def.sanitized_copy()
		bad_schema.schema_version = 99
		_expect(bad_schema.validate(), CharacterCommandResult.Status.BLOCKED, &"unsupported_schema", "definition validation rejects unknown schema versions")
		var dup_roles := rosalie_def.sanitized_copy()
		dup_roles.bone_roles[&"neck"] = dup_roles.bone_roles[&"head"]
		_expect(dup_roles.validate(), CharacterCommandResult.Status.BLOCKED, &"duplicate_bone_mapping", "definition validation rejects duplicate role-to-bone mappings")
		var cleaned := rosalie_def.sanitized_copy()
		cleaned.height_m = NAN
		cleaned.capsule_radius = -3.0
		cleaned.run_cycle_speed_scale = INF
		cleaned.bone_roles[&"head"] = "   "
		cleaned = cleaned.sanitized_copy()
		_check(is_finite(cleaned.height_m) and is_equal_approx(cleaned.height_m, 1.72), "definition sanitizer restores non-finite height")
		_check(cleaned.capsule_radius >= 0.15 and is_finite(cleaned.run_cycle_speed_scale), "definition sanitizer bounds dimensions and cycle scales")
		_check(not cleaned.has_bone_role(&"head"), "definition sanitizer drops blank role mappings")

	var scout_def := load("res://data/characters/scout_mannequin.tres") as CharacterDefinition
	if not _check(scout_def != null, "Scout CharacterDefinition resource loads"):
		_section_done()
		return
	_expect(scout_def.validate(), CharacterCommandResult.Status.ACCEPTED, &"definition_valid", "Scout definition validates")
	_check(scout_def.character_id == &"scout_mannequin" and not scout_def.supports_appearance and not scout_def.apply_authored_material_fix, "Scout definition selects its own capabilities")
	_check(scout_def.get_visual_scene_path() == "res://scenes/scout_mannequin.tscn" and scout_def.load_visual_scene() != null, "Scout definition references the generated mannequin scene")
	_check(is_equal_approx(scout_def.height_m, 1.40) and is_equal_approx(scout_def.capsule_height, 1.38) and is_equal_approx(scout_def.capsule_radius, 0.22), "Scout has different proportions from Rosalie")
	_check(scout_def.movement_config != null and is_equal_approx(scout_def.movement_config.walk_speed, 1.15) and is_equal_approx(scout_def.movement_config.run_speed, 2.6) and is_equal_approx(scout_def.movement_config.sprint_speed, 3.8), "Scout movement speeds come from its definition data")
	_check(scout_def.get_bone_name(&"thigh_left") == &"Thigh_L" and scout_def.get_bone_name(&"lower_arm_left") == &"Forearm_L" and scout_def.get_bone_name(&"foot_left") == &"Ankle_L", "Scout semantic roles map to differently named bones")
	_check(scout_def.get_animation_clip(&"run") == &"Scout_Run" and scout_def.get_animation_clip(&"sprint") == &"Scout_Sprint" and scout_def.get_animation_clip(&"air") == &"Scout_Jump" and scout_def.get_animation_clip(&"landing") == &"Scout_Land", "Scout maps authored run, sprint, air and landing clips")
	_check(scout_def.joint_profiles.size() == 20, "Scout definition carries full anatomical profile set")

	var switcher := CharacterSwitcher.new()
	switcher.name = &"TestCharacterSwitcher"
	playground.add_child(switcher)
	var switch_events: Array = []
	switcher.active_character_changed.connect(func(character: CharacterController, previous: CharacterController) -> void:
		switch_events.append([character, previous]))
	_expect(switcher.register_character(player), CharacterCommandResult.Status.ACCEPTED, &"character_activated", "Rosalie registers as initial active character")
	_check(switcher.get_active_character() == player and switcher.get_character_ids() == ["rosalie_blackwood"], "Rosalie is the sole active registered character")
	var scout_scene := load("res://scenes/player_character.tscn") as PackedScene
	var scout_player := switcher.spawn_character(playground, scout_scene, scout_def, player.global_position, 0.0)
	if not _check(scout_player != null, "CharacterSwitcher spawns a Scout player from the definition"):
		switcher.free()
		_section_done()
		return
	_expect(switcher.activate(scout_player, true), CharacterCommandResult.Status.ACCEPTED, &"character_activated", "Switcher activates Scout while preserving logical transform")
	await _wait_physics(4)
	_check(switcher.get_active_character() == scout_player and switcher.get_character_ids() == ["rosalie_blackwood", "scout_mannequin"], "Switcher tracks both active and inactive humanoids")
	_check(switch_events.size() == 2 and switch_events[1][0] == scout_player and switch_events[1][1] == player, "Switcher emits active_character_changed with previous character")
	_check(scout_player.global_position.distance_to(player.global_position) < 1.2, "Scout activation transfers logical position")
	_check(player.process_mode == Node.PROCESS_MODE_DISABLED and not player.visible and player.collision_layer == 0 and player.collision_mask == 0, "Inactive Rosalie stack is hidden and physics/input disabled")
	_check(not driver.enabled and not touch.enabled and not touch.visible, "Inactive Rosalie input and touch controls are disabled")
	_check(scout_player.process_mode != Node.PROCESS_MODE_DISABLED and scout_player.visible and scout_player.collision_layer == 1 and _check(scout_player.get_node_or_null("InputDriver") != null, "Scout has its own input driver") and (scout_player.get_node("InputDriver") as CharacterInputDriver).enabled, "Active Scout stack is enabled with its own input driver")
	_check(scout_player.get_node_or_null("Appearance") == null, "Scout spawn safely omits Rosalie-only Appearance module")
	var scout_def_now := scout_player.get_character_definition()
	_check(scout_def_now != null and scout_def_now.character_id == &"scout_mannequin", "Scout player reports its active definition")
	var scout_rig := scout_player.get_model_pivot()
	var scout_cam := scout_player.get_camera_rig()
	var scout_loco := scout_player.get_locomotion()
	_check(scout_rig != null and scout_cam != null and scout_loco != null, "Scout player composes rig, camera and locomotion")
	if scout_rig == null or scout_cam == null or scout_loco == null:
		switcher.free()
		playground.remove_child(scout_player)
		scout_player.free()
		_section_done()
		return
	_check(scout_rig.get_visuals() != null and scout_rig.get_visuals().scene_file_path == "res://scenes/scout_mannequin.tscn", "CharacterDefinition pre-ready swap instantiated the Scout visuals scene")
	_check(scout_rig.get_skeletons().size() == 1 and scout_rig.get_primary_skeleton() != null and scout_rig.get_primary_skeleton().get_bone_count() == 25, "Scout exposes its own 25-bone Skeleton3D")
	_check(scout_rig.get_guards().size() == 1, "Scout rig installs one guard for its single skeleton")
	var sdiag := scout_rig.get_definition_diagnostics()
	_check((sdiag.get("missing_roles", []) as Array).is_empty(), "Scout mapping resolves every required semantic role")
	_check((sdiag.get("mapping_errors", []) as Array).is_empty(), "Scout rig reports no definition mapping errors")
	var sprofiles: Array = sdiag.get("profile_bones", []) as Array
	_check(sprofiles.has("Thigh_L") and sprofiles.has("UpperArm_L") and not sprofiles.has("Tigh.L"), "Scout joint profiles are bound to mapped Scout bones, not Rosalie names")
	var sclips: Dictionary = sdiag.get("clips", {}) as Dictionary
	for clip_key in ["idle", "walk", "start", "stop_left", "stop_right", "run", "sprint", "air", "landing"]:
		_check(bool((sclips.get(clip_key, {}) as Dictionary).get("available", false)), "Scout mapped clip '%s' exists in its AnimationPlayer" % clip_key)
	var scout_capsule := (scout_player.get_node("CollisionShape3D") as CollisionShape3D).shape as CapsuleShape3D
	_check(scout_capsule != null and is_equal_approx(scout_capsule.height, 1.38) and is_equal_approx(scout_capsule.radius, 0.22), "Scout collision capsule uses definition dimensions")
	_check(scout_player.get_node("CollisionShape3D").position.y > 0.68 and scout_player.get_node("CollisionShape3D").position.y < 0.70, "Scout capsule center follows its height")
	_check_close(scout_cam.follow_target_height, 1.10, 0.01, "Scout camera follow height comes from its definition")
	var scout_camera := scout_cam.GetCamera()
	_check(scout_camera != null and scout_camera.current, "Active Scout camera becomes current after switching")
	_check(scout_player.collect_timing_diagnostics == false, "Scout timing diagnostics default to off")
	_check(scout_loco.get_current_animation() == &"Scout_Idle", "Scout starts in authored Scout_Idle clip")
	_check(scout_loco.has_authored_run_clip() and scout_loco.has_authored_sprint_clip() and scout_loco.has_authored_jump_clip(), "Scout authored run/sprint/air clips are detected")
	var scout_perf := scout_player.get_node_or_null("Performance") as PerformanceManager
	_check(scout_perf != null and scout_perf.GetStats().has("tier_name"), "PerformanceManager initializes without Rosalie Appearance")
	var scout_touch := scout_player.get_node("TouchLayer/TouchControls") as CharacterTouchControls
	_check(scout_touch != null and scout_touch.enabled and scout_touch.visible, "Active Scout touch controls are enabled")

	var fallback_events: Array[StringName] = []
	scout_loco.fallback_used.connect(func(kind: StringName) -> void: fallback_events.append(kind))
	_expect(scout_player.MoveWithGait(Vector3(1, 0, 0), &"walk", 1.0), CharacterCommandResult.Status.ACCEPTED, &"move", "Scout accepts walk intent")
	var walk_seen := await _wait_until(func() -> bool: return scout_loco.get_current_animation() == &"Scout_Walk" and scout_player.get_horizontal_speed() > 0.85, 130)
	_check(walk_seen and scout_loco.get_current_animation() == &"Scout_Walk", "Scout transitions from Walk_Start to Scout_Walk")
	await _wait_physics(8)
	_check_close(scout_player.get_horizontal_speed(), 1.15, 0.15, "Scout walk reaches definition walk speed")
	_expect(scout_player.MoveWithGait(Vector3(0, 0, 1), &"run", 1.0), CharacterCommandResult.Status.ACCEPTED, &"move", "Scout accepts run intent")
	var run_seen := await _wait_until(func() -> bool: return scout_loco.get_current_animation() == &"Scout_Run" and scout_player.get_horizontal_speed() > 2.1, 130)
	_check(run_seen and scout_loco.get_current_animation() == &"Scout_Run", "Scout plays authored Scout_Run clip while running")
	await _wait_physics(8)
	_check(scout_player.get_horizontal_speed() > 2.3 and scout_player.get_horizontal_speed() < 2.9, "Scout run speed is configurable and distinct from Rosalie")
	_check(scout_loco.get_cycle_speed_scale() > 0.75 and scout_loco.get_cycle_speed_scale() < 1.25, "Scout authored run cadence tracks nominal reference speed")
	_expect(scout_player.MoveWithGait(Vector3(-1, 0, 0), &"sprint", 1.0), CharacterCommandResult.Status.ACCEPTED, &"move", "Scout accepts sprint intent")
	var sprint_seen := await _wait_until(func() -> bool: return scout_loco.get_current_animation() == &"Scout_Sprint" and scout_player.get_horizontal_speed() > 3.3, 130)
	_check(sprint_seen and scout_loco.get_current_animation() == &"Scout_Sprint", "Scout plays authored Scout_Sprint clip while sprinting")
	_check(scout_player.get_horizontal_speed() > scout_player.movement_config.run_speed and scout_player.get_horizontal_speed() <= scout_player.movement_config.sprint_speed + 0.2, "Scout sprint exceeds run speed within definition limits")
	_expect(scout_player.Stop(), CharacterCommandResult.Status.ACCEPTED, &"stopped", "Scout stops cleanly")
	var stopped_scout := await _wait_until(func() -> bool: return scout_player.get_horizontal_speed() < 0.05 and scout_loco.get_current_animation() == &"Scout_Idle", 120)
	_check(stopped_scout, "Scout returns to Scout_Idle after stopping")
	_expect(scout_player.Jump(), CharacterCommandResult.Status.ACCEPTED, &"jumped", "Scout accepts jump")
	var air_clip_seen := await _wait_until(func() -> bool: return scout_loco.get_current_animation() == &"Scout_Jump", 25)
	_check(air_clip_seen, "Scout uses authored Scout_Jump clip while airborne")
	var landed_scout := await _wait_until(func() -> bool: return scout_player.is_on_floor() and scout_loco.get_current_animation() == &"Scout_Idle", 150)
	_check(landed_scout, "Normal Scout jump lands back into Scout_Idle")
	_check(not fallback_events.has(&"run_walk_speed_scale") and not fallback_events.has(&"sprint_walk_speed_scale"), "Scout authored run/sprint clips bypass Rosalie Walk speed fallbacks")
	_check(not fallback_events.has(&"airborne_idle_fallback") and not fallback_events.has(&"landing_no_clip"), "Scout authored air and landing mappings avoid fallback events")

	# A real hard fall should exercise the mapped landing clip and recovery state.
	scout_player.TeleportTo(scout_player.global_position + Vector3(0.0, 3.8, 0.0), scout_player.get_facing_yaw_degrees())
	var landing_clip_seen := await _wait_until(func() -> bool: return scout_loco.get_current_animation() == &"Scout_Land", 110)
	_check(landing_clip_seen, "Scout hard landing plays authored Scout_Land recovery clip")
	var scout_landing := scout_player.get_last_landing()
	_check(StringName(String(scout_landing.get("kind", ""))) == &"hard" or StringName(String(scout_landing.get("kind", ""))) == &"unstable", "Scout hard fall is classified as hard or unstable (kind=%s impact=%.2f)" % [String(scout_landing.get("kind", "")), float(scout_landing.get("impact_speed", 0.0))])
	var scout_resumed := await _wait_until(func() -> bool: return scout_player.is_on_floor() and scout_loco.get_current_animation() == &"Scout_Idle", 100)
	_check(scout_resumed, "Scout returns to Idle after authored landing clip")
	_check(scout_player.get_balance_controller().get_state_name() == &"stable", "Scout balance returns stable after recovery window")
	_check(scout_rig.GetJointViolations().is_empty(), "Scout authored locomotion/jump/landing clips stay inside its auto-axis guardrails")

	# Auto-resolved local twist axes, guardrail clamping, discontinuity recovery and real-chain foot IK.
	var scout_guard := scout_rig.get_guards()[0]
	var scout_skel := scout_rig.get_primary_skeleton()
	await scout_guard.modification_processed
	var thigh_state := scout_rig.GetJointState(&"Thigh_L")
	var rib_state := scout_rig.GetJointState(&"Ribcage")
	var head_joint := scout_rig.GetJointState(&"Head")
	_check(thigh_state.get("profiled") == true and thigh_state.get("twist_axis_auto") == true and thigh_state.get("resolved_twist_axis") is Vector3, "Scout thigh reports an auto-resolved twist axis")
	if thigh_state.get("resolved_twist_axis") is Vector3:
		_check_vec(thigh_state["resolved_twist_axis"] as Vector3, Vector3(0, -1, 0), 0.03, "Scout thigh auto twist axis follows rest direction to Calf_L")
	if rib_state.get("resolved_twist_axis") is Vector3:
		_check_vec(rib_state["resolved_twist_axis"] as Vector3, Vector3(0, 1, 0), 0.03, "Scout ribcage auto twist axis follows rest direction to Neck")
	if head_joint.get("resolved_twist_axis") is Vector3:
		_check_vec(head_joint["resolved_twist_axis"] as Vector3, Vector3(0, -1, 0), 0.03, "Scout head auto twist axis follows rest direction to Neck")
	_expect(scout_rig.SetJointPose(&"Thigh_L", Vector3(0, 80, 0)), CharacterCommandResult.Status.CLAMPED, &"joint_limit", "Scout auto-axis profile clamps 80 degree thigh twist")
	await scout_guard.modification_processed
	var clamped_twist := scout_rig.GetJointState(&"Thigh_L")
	var evaluated_delta: Quaternion = scout_guard.get_evaluated_delta(&"Thigh_L")
	var evaluated_axis: Vector3 = clamped_twist.get("resolved_twist_axis", Vector3.DOWN) as Vector3
	var evaluated_twist_degrees := absf(rad_to_deg(JointProfile.signed_angle_about(evaluated_delta, evaluated_axis)))
	_check(evaluated_twist_degrees <= 30.1 and clamped_twist.get("within_limit") == true, "Scout thigh evaluated pose remains inside 30 degree twist limit (evaluated twist=%.2f)" % evaluated_twist_degrees)
	scout_rig.ResetPose()
	await _wait_physics(1)
	await scout_guard.modification_processed
	var thigh_idx := scout_skel.find_bone("Thigh_L")
	var thigh_rest := scout_skel.get_bone_rest(thigh_idx).basis.get_rotation_quaternion()
	scout_skel.set_bone_pose_rotation(thigh_idx, (thigh_rest * Quaternion(Vector3.RIGHT, deg_to_rad(150.0))).normalized())
	scout_guard._process_modification_with_delta(1.0 / 60.0)
	var guarded_thigh := scout_rig.GetJointState(&"Thigh_L")
	_check(guarded_thigh.get("within_limit") == true and int(scout_rig.GetJointViolations().get("Thigh_L", 0)) > 0, "Oversized direct pose is clamped and recorded as a joint violation")
	var violations_before := int(scout_rig.GetJointViolations().get("Thigh_L", 0))
	scout_skel.set_bone_pose_rotation(thigh_idx, Quaternion(NAN, NAN, NAN, NAN))
	scout_guard._process_modification_with_delta(1.0 / 60.0)
	var repaired_q := scout_skel.get_bone_pose_rotation(thigh_idx)
	_check(repaired_q.is_finite(), "Guardrail replaces non-finite bone rotation instead of propagating discontinuity")
	_check(int(scout_rig.GetJointViolations().get("Thigh_L", 0)) > violations_before, "Non-finite rotation increments the violation diagnostic")
	scout_rig.ResetPose()
	await _wait_physics(1)
	var left_foot_idx := scout_skel.find_bone("Ankle_L")
	var foot_world := scout_skel.global_transform * scout_skel.get_bone_global_pose(left_foot_idx).origin
	var foot_target := foot_world + scout_player.global_transform.basis * Vector3(0.0, 0.12, 0.06)
	_expect(scout_rig.SetFootTarget(&"left", foot_target), CharacterCommandResult.Status.ACCEPTED, &"foot_target_set", "Scout real-chain foot IK accepts reachable target")
	scout_guard._process_modification_with_delta(1.0)
	var scout_foot_info := scout_rig.GetChainInfo(&"foot_left")
	_check(is_equal_approx(float(scout_foot_info.get("weight", 0.0)), 1.0) and float(scout_foot_info.get("error", 9.0)) < 0.12, "Scout foot IK solves mapped real shin/ankle chain (error=%.3f)" % float(scout_foot_info.get("error", 9.0)))
	_expect(scout_rig.ReleaseFootTarget(&"left"), CharacterCommandResult.Status.ACCEPTED, &"foot_target_released", "Scout foot IK target releases cleanly")
	scout_rig.ResetPose()

	# Optional motion/contact/orientation/foot/joint/timing diagnostics.
	_expect(scout_rig.SetFootPlacementEnabled(true), CharacterCommandResult.Status.ACCEPTED, &"foot_placement", "Scout enables auto foot placement")
	await _wait_physics(3)
	var scout_feet_diag := scout_rig.get_foot_contact_diagnostics()
	var scout_left_foot: Dictionary = scout_feet_diag.get("left", {}) as Dictionary
	var scout_right_foot: Dictionary = scout_feet_diag.get("right", {}) as Dictionary
	_check(bool(scout_left_foot.get("ground_probe_hit", false)) and bool(scout_right_foot.get("ground_probe_hit", false)), "Scout foot contact diagnostics report ground probes hitting floor")
	scout_rig.SetFootPlacementEnabled(false)
	scout_player.collect_timing_diagnostics = true
	scout_player.reset_timing_diagnostics()
	await _wait_physics(10)
	var timing := scout_player.get_timing_diagnostics()
	_check(bool(timing.get("enabled", false)) and int(timing.get("samples", 0)) >= 8, "Opt-in timing diagnostics sample physics ticks")
	_check(float(timing.get("avg_physics_usec", 0.0)) >= 0.0 and float(timing.get("max_physics_usec", 0.0)) >= float(timing.get("avg_physics_usec", 0.0)) - 0.01, "Timing diagnostics report bounded average/max physics cost")
	var scout_snapshot := scout_player.get_physical_snapshot()
	_check(scout_snapshot.get("character_id") == "scout_mannequin" and scout_snapshot.has("floor_normal") and scout_snapshot.has("horizontal_speed") and scout_snapshot.has("balance_state"), "Physical snapshot exposes movement, contact, velocity and balance diagnostics")
	var shape_diag: Dictionary = scout_snapshot.get("collision_shape", {}) as Dictionary
	_check(shape_diag.get("type") == "capsule" and is_equal_approx(float(shape_diag.get("height", 0.0)), 1.38), "Physical snapshot exposes collision shape dimensions")
	var orientation_diag: Dictionary = scout_snapshot.get("orientation", {}) as Dictionary
	_check(orientation_diag.get("up_axis") is Vector3 and (orientation_diag["up_axis"] as Vector3).is_equal_approx(Vector3.UP), "Physical snapshot exposes skeleton orientation axes")
	_check(scout_snapshot.get("feet") is Dictionary and scout_snapshot.get("joint_violations") is Dictionary and scout_snapshot.get("timing") is Dictionary, "Physical snapshot includes feet, joint violations and timing dictionaries")
	var controller_diag := scout_player.get_definition_diagnostics()
	_check(controller_diag.has("controller_definition") and controller_diag.has("rig") and controller_diag.has("animation"), "Controller definition diagnostics aggregate definition, rig and animation data")
	var scout_anim_diag: Dictionary = (controller_diag.get("animation", {}) as Dictionary)
	_check(scout_anim_diag.get("definition_id") == "scout_mannequin" and bool(scout_anim_diag.get("authored_run", false)) and bool(scout_anim_diag.get("authored_landing", false)), "Animation diagnostics report mapped authored clips")

	# Switch back to Rosalie and verify restoration/cleanup.
	var scout_yaw_before_switch := scout_player.get_facing_yaw_degrees()
	_expect(switcher.activate(player, true), CharacterCommandResult.Status.ACCEPTED, &"character_activated", "Switcher reactivates Rosalie")
	await _wait_physics(6)
	_check(switcher.get_active_character() == player, "Rosalie is active again")
	_check(player.process_mode != Node.PROCESS_MODE_DISABLED and player.visible and player.collision_layer == 1 and player.collision_mask == 1, "Rosalie physics stack restored after switch back")
	_check(driver.enabled and touch.enabled and touch.visible, "Rosalie input and touch controls restored after switch back")
	_check(cam.GetCamera().current, "Rosalie camera is current again after switch back")
	_check(scout_player.process_mode == Node.PROCESS_MODE_DISABLED and not scout_player.visible and not scout_camera.current, "Inactive Scout stack and camera are disabled and hidden")
	_check(scout_player.global_position.distance_to(player.global_position) < 1.2, "Switch back transfers logical position to Rosalie")
	_check(player.is_on_floor() and player.get_horizontal_speed() < 0.1, "Reactivated Rosalie settles grounded and idle")
	_check(absf(wrapf(player.get_facing_yaw_degrees() - scout_yaw_before_switch, -180.0, 180.0)) < 1.0, "Switch back transfers logical facing yaw to Rosalie")
	overlay.set_debug_enabled(true)
	await _wait_process(2)
	overlay.queue_redraw()
	await _wait_process(2)
	var diag_overlay_snapshot := overlay.get_overlay_snapshot()
	var overlay_diag: Dictionary = diag_overlay_snapshot.get("diagnostics", {}) as Dictionary
	_check(diag_overlay_snapshot.get("enabled") == true and overlay_diag.get("character_id") == "rosalie_blackwood", "Debug overlay snapshot includes active character diagnostics")
	_check(overlay_diag.has("floor_normal") and overlay_diag.has("collision_shape") and overlay_diag.has("orientation") and overlay_diag.has("feet") and overlay_diag.has("joint_violations") and overlay_diag.has("timing"), "Overlay diagnostics include contact, collision, orientation, feet, violations and timing")
	var hud_draw: Dictionary = diag_overlay_snapshot.get("last_draw", {}) as Dictionary
	_check(int(hud_draw.get("hud_lines", 0)) >= 4, "Enabled overlay draws motion/contact/definition HUD lines")
	overlay.set_debug_enabled(false)
	await _wait_process(1)
	_check(not overlay.is_debug_enabled(), "Temporary diagnostics overlay disabled after test")

	switcher.free()
	playground.remove_child(scout_player)
	scout_player.free()
	player.TeleportTo(player.global_position, 0.0)
	await _reset_player()
	_check(player.is_on_floor() and player.get_horizontal_speed() < 0.1 and not rig.is_foot_placement_enabled(), "Main player reset after universal definition test")
	_section_done()


func _instance_has_transition(inst: CharacterActionInstance, state_name: String, reason: StringName = &"") -> bool:
	if inst == null:
		return false
	for entry in inst.transitions:
		if String(entry.get("state", "")) == state_name and (reason == &"" or StringName(String(entry.get("reason", ""))) == reason):
			return true
	return false


func _test_action_sdk() -> void:
	_section("Action SDK: definitions, validation, execution, poses, interruption and UI")
	await _reset_player()
	_track_user_save_once()
	var library := load("res://data/actions/universal_actions.tres") as CharacterActionLibrary
	if not _check(library != null and player != null, "universal action library resource resolves"):
		_section_done()
		return
	var expected_ids: Array[StringName] = [&"jump", &"dash", &"walk_forward", &"wave", &"nod", &"bow", &"present_pose"]
	_expect(library.validate(), CharacterCommandResult.Status.ACCEPTED, &"action_library_valid", "universal action library validates")
	_check(library.library_id == &"universal_actions" and library.get_action_ids() == expected_ids, "universal library exposes the seven data-authored actions in order")
	_check(library.has_action(&"wave") and not library.has_action(&"missing") and library.get_action(&"missing") == null, "library lookup distinguishes known and unknown action ids")
	var library_desc := library.describe()
	_check(String(library_desc.get("library_id", "")) == "universal_actions" and (library_desc.get("actions", []) as Array).size() == 7 and library_desc.get("action_ids") == expected_ids, "library describe exposes identity and ordered action descriptors")

	var jump_def := library.get_action(&"jump")
	var dash_def := library.get_action(&"dash")
	var walk_def := library.get_action(&"walk_forward")
	var wave_def := library.get_action(&"wave")
	var nod_def := library.get_action(&"nod")
	var bow_def := library.get_action(&"bow")
	var present_def := library.get_action(&"present_pose")
	for def in [jump_def, dash_def, walk_def, wave_def, nod_def, bow_def, present_def]:
		if not _check(def != null, "universal action definition exists"):
			_section_done()
			return
		_expect(def.validate(), CharacterCommandResult.Status.ACCEPTED, &"action_valid", "action '%s' validates structurally" % String(def.action_id))
	_check(jump_def.priority == 20 and jump_def.requires_capability == &"can_jump" and jump_def.requires_grounded and not jump_def.requires_idle, "jump declares priority, can_jump capability and grounded precondition")
	_check(dash_def.priority == 25 and dash_def.requires_capability == &"can_dash" and not dash_def.interruptible and not dash_def.cancelable, "dash declares committed, non-cancelable policy")
	_check(walk_def.priority == 15 and walk_def.requires_capability == &"can_move_to" and walk_def.requires_grounded, "walk_forward declares bounded local MoveTo requirements")
	var walk_defaults := walk_def.get_default_parameters()
	_check(walk_def.parameters.size() == 2 and is_equal_approx(float(walk_defaults.get(&"distance", 0.0)), 2.0) and is_equal_approx(float(walk_defaults.get(&"speed", 0.0)), 1.4), "walk_forward declares distance and speed parameter defaults")
	_check(wave_def.priority == 10 and nod_def.priority == 5 and bow_def.priority == 8 and present_def.priority == 12, "gesture/emote priorities are authored in data")
	_check(bow_def.requires_grounded and bow_def.requires_idle and not wave_def.requires_grounded and not wave_def.requires_idle, "bow requires grounded idle stance; wave is an upper-body gesture")
	var nod_desc := nod_def.describe()
	_check(String(nod_desc.get("action_id", "")) == "nod" and String(nod_desc.get("category", "")) == "gesture" and int(nod_desc.get("steps", 0)) == 1 and (nod_desc.get("parameter_names", []) as Array).is_empty(), "action describe reports identity, category, step count and parameter names")

	# Parameter schemas: typed defaults, normalization, clamping and structured errors.
	var probe := CharacterActionDefinition.new()
	probe.action_id = &"probe"
	probe.display_name = "Probe"
	probe.parameters = {
		"ratio": {"type": "float", "default": 0.5, "min": 0.0, "max": 1.0},
		"count": {"type": "int", "default": 3, "min": 1, "max": 5},
		"enabled": {"type": "bool", "default": true},
		"dir": {"type": "vector3", "default": Vector3(3, 4, 0), "max_length": 2.0},
		"label": {"type": "string", "default": "  longvalue  ", "max_length": 4},
	}
	probe.steps = [{"kind": "wait", "duration": 0.05}]
	_expect(probe.validate(), CharacterCommandResult.Status.ACCEPTED, &"action_valid", "probe action with all parameter types validates")
	var probe_defaults := probe.get_default_parameters()
	var default_dir := probe_defaults.get(&"dir", Vector3.ZERO) as Vector3
	_check(is_equal_approx(float(probe_defaults.get(&"ratio", -1.0)), 0.5) and int(probe_defaults.get(&"count", 0)) == 3 and bool(probe_defaults.get(&"enabled", false)), "parameter defaults expose float/int/bool values")
	_check_vec(default_dir, Vector3(1.2, 1.6, 0.0), 0.001, "vector3 default is clamped to its max_length")
	_check(String(probe_defaults.get(&"label", "")) == "long", "string default is trimmed and length-limited")
	var clean_probe := probe.sanitized_copy()
	_check(clean_probe.parameters[&"label"].get("default") == "long" and clean_probe.parameters[&"ratio"].get("type") == "float", "sanitized action copy stores cleaned parameter schemas")
	var empty_norm := probe.normalize_parameters({})
	_expect(empty_norm.get("result") as CharacterCommandResult, CharacterCommandResult.Status.ACCEPTED, &"parameters_valid", "empty parameters use schema defaults")
	var empty_params := empty_norm.get("parameters", {}) as Dictionary
	_check(is_equal_approx(float(empty_params.get(&"ratio", -1.0)), 0.5) and int(empty_params.get(&"count", 0)) == 3 and bool(empty_params.get(&"enabled", false)) and String(empty_params.get(&"label", "")) == "long", "normalized defaults match cleaned schema values")
	var clamped_norm := probe.normalize_parameters({" ratio ": 2.0, "count": 0, "dir": Vector3(0, 0, 5), "label": "  abcdefgh "})
	_expect(clamped_norm.get("result") as CharacterCommandResult, CharacterCommandResult.Status.CLAMPED, &"parameters_clamped", "out-of-range parameters clamp deterministically")
	var clamped_params := clamped_norm.get("parameters", {}) as Dictionary
	var clamped_dir := clamped_params.get(&"dir", Vector3.ZERO) as Vector3
	var clamped_result := clamped_norm.get("result") as CharacterCommandResult
	_check(is_equal_approx(float(clamped_params.get(&"ratio", -1.0)), 1.0) and int(clamped_params.get(&"count", 0)) == 1 and bool(clamped_params.get(&"enabled", false)), "clamped float/int parameters apply min/max and keep defaults")
	_check_vec(clamped_dir, Vector3(0, 0, 2), 0.001, "clamped vector3 parameter is limited by max_length")
	_check(String(clamped_params.get(&"label", "")) == "abcd", "string parameter is trimmed then truncated")
	_check((clamped_result.context.get("clamped", []) as Array).size() == 4, "clamp report lists each changed supplied parameter")
	var rounded_norm := probe.normalize_parameters({"count": 2.6})
	_expect(rounded_norm.get("result") as CharacterCommandResult, CharacterCommandResult.Status.ACCEPTED, &"parameters_valid", "in-range integral float rounds to int parameter")
	_check(int((rounded_norm.get("parameters", {}) as Dictionary).get(&"count", 0)) == 3, "int parameter rounds to nearest integer")
	var unknown_norm := probe.normalize_parameters({"bogus": 1})
	var unknown_norm_result := unknown_norm.get("result") as CharacterCommandResult
	_expect(unknown_norm_result, CharacterCommandResult.Status.BLOCKED, &"unknown_parameter", "unknown parameter is rejected")
	_check(unknown_norm_result != null and unknown_norm_result.message.contains("Allowed parameters") and (unknown_norm_result.context.get("allowed", []) as Array).size() == 5, "unknown parameter error lists allowed names")
	_expect(probe.normalize_parameters({"ratio": "high"}).get("result") as CharacterCommandResult, CharacterCommandResult.Status.BLOCKED, &"invalid_parameter", "float parameter rejects wrong type")
	_expect(probe.normalize_parameters({"count": true}).get("result") as CharacterCommandResult, CharacterCommandResult.Status.BLOCKED, &"invalid_parameter", "int parameter rejects bool")
	_expect(probe.normalize_parameters({"enabled": 1}).get("result") as CharacterCommandResult, CharacterCommandResult.Status.BLOCKED, &"invalid_parameter", "bool parameter rejects int")
	_expect(probe.normalize_parameters({"dir": 1.0}).get("result") as CharacterCommandResult, CharacterCommandResult.Status.BLOCKED, &"invalid_parameter", "vector3 parameter rejects scalar")
	_expect(probe.normalize_parameters({"label": 5}).get("result") as CharacterCommandResult, CharacterCommandResult.Status.BLOCKED, &"invalid_parameter", "string parameter rejects int")
	_expect(probe.normalize_parameters({"ratio": NAN}).get("result") as CharacterCommandResult, CharacterCommandResult.Status.BLOCKED, &"invalid_parameter", "float parameter rejects non-finite NAN")
	_expect(probe.normalize_parameters({"dir": Vector3(INF, 0, 0)}).get("result") as CharacterCommandResult, CharacterCommandResult.Status.BLOCKED, &"invalid_parameter", "vector3 parameter rejects non-finite INF")

	# Structural validation of definitions and libraries.
	var invalid := CharacterActionDefinition.new()
	_expect(invalid.validate(), CharacterCommandResult.Status.BLOCKED, &"missing_action_id", "definition without action_id is rejected")
	invalid.action_id = &"bad"
	_expect(invalid.validate(), CharacterCommandResult.Status.BLOCKED, &"missing_steps", "definition without steps is rejected")
	invalid.steps = [{"kind": "dance"}]
	_expect(invalid.validate(), CharacterCommandResult.Status.BLOCKED, &"invalid_step_kind", "unsupported step kind is rejected")
	invalid.steps = [{"kind": "controller", "command": "fly"}]
	_expect(invalid.validate(), CharacterCommandResult.Status.BLOCKED, &"invalid_step_command", "unsupported controller step command is rejected")
	invalid.steps = [{"kind": "controller", "command": "move_to", "await": "immediate"}]
	_expect(invalid.validate(), CharacterCommandResult.Status.BLOCKED, &"invalid_await_mode", "move_to requires await move_to_complete")
	invalid.steps = [{"kind": "controller", "command": "jump", "await": "dash_complete"}]
	_expect(invalid.validate(), CharacterCommandResult.Status.BLOCKED, &"invalid_await_mode", "dash_complete only applies to dash")
	invalid.steps = [{"kind": "pose", "roles": {}}]
	_expect(invalid.validate(), CharacterCommandResult.Status.BLOCKED, &"invalid_step_pose", "pose step without roles is rejected")
	invalid.steps = [{"kind": "pose", "roles": {"head": Vector3(INF, 0, 0)}}]
	_expect(invalid.validate(), CharacterCommandResult.Status.BLOCKED, &"invalid_step_pose", "pose step rejects non-finite role rotation")
	invalid.steps = [{"kind": "pose", "roles": {"head": Vector3.ZERO}, "duration": NAN}]
	_expect(invalid.validate(), CharacterCommandResult.Status.BLOCKED, &"invalid_step_duration", "pose step rejects non-finite duration")
	invalid.steps = [{"kind": "pose", "roles": {"head": Vector3.ZERO}, "duration": 1.0, "blend_in": -0.1}]
	_expect(invalid.validate(), CharacterCommandResult.Status.BLOCKED, &"invalid_step_blend", "pose step rejects negative blend")
	invalid.steps = [{"kind": "wait", "duration": 0.0}]
	_expect(invalid.validate(), CharacterCommandResult.Status.BLOCKED, &"invalid_step_duration", "wait step requires positive duration")
	invalid.steps = [{"kind": "wait", "duration": 31.0}]
	_expect(invalid.validate(), CharacterCommandResult.Status.BLOCKED, &"invalid_step_duration", "wait step duration is capped at 30 seconds")
	invalid.steps = [{"kind": "wait", "duration": 0.05}]
	invalid.parameters = {"bad": {"type": "color"}}
	_expect(invalid.validate(), CharacterCommandResult.Status.BLOCKED, &"invalid_parameter_schema", "unsupported parameter schema type is rejected")
	invalid.parameters = {"range": {"type": "float", "min": 5.0, "max": 1.0}}
	_expect(invalid.validate(), CharacterCommandResult.Status.BLOCKED, &"invalid_parameter_schema", "inverted parameter min/max is rejected")
	invalid.parameters = {}
	invalid.steps = [
		{"kind": "wait", "duration": 0.05},
		{"kind": "pose", "roles": {"head": Vector3(5, 0, 0)}, "duration": 0.1, "blend_in": 0.02, "blend_out": 0.02},
		{"kind": "controller", "command": "face", "direction": Vector3(0, 0, 1), "await": "immediate"},
		{"kind": "controller", "command": "stop", "await": "immediate"},
	]
	_expect(invalid.validate(), CharacterCommandResult.Status.ACCEPTED, &"action_valid", "multi-step wait/pose/face/stop action validates")

	var empty_lib := CharacterActionLibrary.new()
	empty_lib.library_id = &""
	_expect(empty_lib.validate(), CharacterCommandResult.Status.BLOCKED, &"missing_library_id", "empty library without id is rejected")
	empty_lib.library_id = &"test_empty"
	_expect(empty_lib.validate(), CharacterCommandResult.Status.BLOCKED, &"empty_action_library", "library without actions is rejected")
	var bad_lib := CharacterActionLibrary.new()
	bad_lib.library_id = &"test_bad"
	bad_lib.actions = [probe.sanitized_copy() as CharacterActionDefinition, probe.sanitized_copy() as CharacterActionDefinition]
	_expect(bad_lib.validate(), CharacterCommandResult.Status.BLOCKED, &"duplicate_action_id", "library rejects duplicate action ids")
	bad_lib.actions = [null]
	_expect(bad_lib.validate(), CharacterCommandResult.Status.BLOCKED, &"null_action", "library rejects null action entries")

	# Data-driven declarations on both characters.
	var ros_def: CharacterDefinition = player.get_character_definition()
	_check(ros_def != null and ros_def.get_action_library_path() == CharacterDefinition.DEFAULT_ACTION_LIBRARY_PATH and ros_def.resolve_action_library() != null, "Rosalie definition resolves the universal action library path")
	_check(ros_def != null and ros_def.action_library != null and ros_def.has_supported_action(&"present_pose") and ros_def.has_supported_action(&"wave") and ros_def.has_supported_action(&"bow"), "Rosalie declares support for jump/dash/walk/gestures/emote including present_pose")
	var ros_sanitized := ros_def.sanitized_copy()
	ros_sanitized.supported_actions = [&" wave ", &"wave", &"", &" jump "]
	var ros_clean := ros_sanitized.sanitized_copy()
	_check(ros_clean.supported_actions == [&"wave", &"jump"] and ros_clean.resolve_action_library() == ros_clean.action_library, "definition sanitizer trims/dedupes declared actions and keeps embedded library precedence")
	var scout_controller: CharacterController = playground.get_scout_character()
	var scout_def: CharacterDefinition = scout_controller.get_character_definition() if scout_controller != null else null
	_check(scout_def != null and not scout_def.has_supported_action(&"present_pose") and scout_def.has_supported_action(&"wave") and scout_def.has_supported_action(&"bow"), "Scout declaration opts out of present_pose while sharing universal actions")
	var declared_map := ros_def.describe()
	_check(declared_map.has("action_library_path") and declared_map.has("action_library_embedded") and bool(declared_map.get("action_library_embedded", false)) and (declared_map.get("supported_actions", []) as Array).has(&"present_pose"), "definition description reports action library and supported actions")
	_check(ros_def.validate().is_ok() and scout_def != null and scout_def.validate().is_ok(), "character definitions remain structurally valid with Action SDK declarations")

	# Runtime configuration, validation stages and event signals.
	var runtime := player.get_action_runtime()
	var events := {"requested": 0, "started": 0, "state": 0, "completed": 0, "cancelled": 0, "interrupted": 0, "failed": 0}
	var completed_ids: Array[StringName] = []
	runtime.action_requested.connect(func(_inst: CharacterActionInstance) -> void: events["requested"] = int(events["requested"]) + 1)
	runtime.action_started.connect(func(_inst: CharacterActionInstance) -> void: events["started"] = int(events["started"]) + 1)
	runtime.action_state_changed.connect(func(_inst: CharacterActionInstance) -> void: events["state"] = int(events["state"]) + 1)
	runtime.action_completed.connect(func(inst: CharacterActionInstance) -> void:
		events["completed"] = int(events["completed"]) + 1
		completed_ids.append(inst.request.action_id))
	runtime.action_cancelled.connect(func(_inst: CharacterActionInstance) -> void: events["cancelled"] = int(events["cancelled"]) + 1)
	runtime.action_interrupted.connect(func(_inst: CharacterActionInstance) -> void: events["interrupted"] = int(events["interrupted"]) + 1)
	runtime.action_failed.connect(func(_inst: CharacterActionInstance) -> void: events["failed"] = int(events["failed"]) + 1)
	_check(runtime.is_configured() and runtime.get_controller() == player and runtime.get_library_id() == &"universal_actions", "Rosalie runtime configures from its character definition")
	_check(runtime.get_available_action_ids() == expected_ids and runtime.get_available_actions().size() == 7 and runtime.has_action(&"present_pose") and not runtime.has_action(&"missing"), "runtime exposes the declared Rosalie action set")
	var runtime_desc := runtime.describe()
	_check(String(runtime_desc.get("character_id", "")) == "rosalie_blackwood" and bool(runtime_desc.get("library_valid", false)) and String(runtime_desc.get("library_path", "")) == CharacterDefinition.DEFAULT_ACTION_LIBRARY_PATH and (runtime_desc.get("available_actions", []) as Array).size() == 7, "runtime describe reports character, library path and available actions")
	_check(runtime.get_action_definition(&"wave") != null and runtime.get_action_definition(&"wave").action_id == &"wave" and runtime.get_action_definition(&"missing") == null, "runtime resolves action definitions through its sanitized library copy")

	var standalone := CharacterActionRuntime.new()
	_check(not standalone.is_configured() and standalone.get_available_action_ids().is_empty() and bool((standalone.get_status_snapshot() as Dictionary).get("configured", true)) == false, "unconfigured runtime reports no configured library or actions")
	_expect(standalone.submit(&"jump"), CharacterCommandResult.Status.UNSUPPORTED, &"runtime_not_configured", "unconfigured runtime rejects action requests gracefully")
	standalone.free()

	var unknown_result := runtime.submit(&"teleport_dance", {}, &"test")
	_expect(unknown_result, CharacterCommandResult.Status.UNSUPPORTED, &"unknown_action", "unknown action id is unsupported")
	var unknown_inst := unknown_result.context.get("instance") as CharacterActionInstance
	_check(unknown_inst != null and unknown_inst.get_state_name() == "failed" and not bool(unknown_inst.outcome.get("success", true)) and String(unknown_inst.outcome.get("reason", "")) == "unknown_action", "unknown action records a failed instance and outcome")
	_check(unknown_inst != null and unknown_inst.validation_result != null and unknown_inst.validation_result != unknown_result and unknown_inst.validation_result.reason == &"unknown_action" and not unknown_inst.validation_result.context.has("instance"), "recorded validation result stays free of instance reference cycles")
	_check(unknown_inst != null and int(unknown_result.context.get("request_id", 0)) == unknown_inst.request.request_id and unknown_inst.request.request_id > 0 and unknown_inst.request.requested_by == &"test", "runtime assigns request id and preserves requester")
	_check(unknown_inst != null and runtime.get_last_instance() == unknown_inst and runtime.get_instance(unknown_inst.request.request_id) == unknown_inst and not runtime.is_active() and runtime.get_active_instance() == null, "failed validation leaves runtime inactive and is retrievable")
	_check(unknown_inst != null and _instance_has_transition(unknown_inst, "requested", &"submitted") and _instance_has_transition(unknown_inst, "failed", &"unknown_action") and not _instance_has_transition(unknown_inst, "executing"), "failed validation follows requested->failed without executing")
	_check(unknown_inst != null and (unknown_inst.execution.get("controller_results", []) as Array).is_empty() and not bool(unknown_inst.animation.get("pose_active", true)) and bool(unknown_inst.animation.get("cleared", false)), "validation failure has empty execution and cleared presentation stages")
	_check(unknown_result.message.contains("teleport_dance") and unknown_result.message.contains("universal_actions"), "unknown action explanation names the action and library")
	_check(int(events["requested"]) == 1 and int(events["failed"]) == 1 and int(events["started"]) == 0 and int(events["completed"]) == 0, "requested/failed signals fire for a rejected action without started")

	var disabled_cfg := default_config.duplicate(true) as CharacterMovementConfig
	disabled_cfg.can_jump = false
	_expect(player.ApplyMovementConfig(disabled_cfg), CharacterCommandResult.Status.ACCEPTED, &"config_applied", "disable jump capability for action capability check")
	var no_jump := runtime.submit(&"jump", {}, &"test")
	_expect(no_jump, CharacterCommandResult.Status.UNSUPPORTED, &"capability_disabled", "jump action fails when can_jump capability is disabled")
	var no_jump_inst := no_jump.context.get("instance") as CharacterActionInstance
	_check(no_jump_inst != null and no_jump_inst.get_state_name() == "failed" and String(no_jump_inst.outcome.get("reason", "")) == "capability_disabled" and not runtime.is_active() and player.is_on_floor(), "disabled capability rejects jump without moving the character")
	_expect(player.ApplyMovementConfig(default_config.duplicate(true) as CharacterMovementConfig), CharacterCommandResult.Status.ACCEPTED, &"config_applied", "restore default movement capabilities")
	await _wait_physics(2)

	# Jump: immediate physical execution, completion outcome, then airborne precondition.
	var jump_result := runtime.submit(&"jump", {}, &"test")
	_expect(jump_result, CharacterCommandResult.Status.ACCEPTED, &"action_started", "jump action starts")
	var jump_inst := jump_result.context.get("instance") as CharacterActionInstance
	_check(jump_inst != null and jump_inst.get_state_name() == "completed" and bool(jump_inst.outcome.get("success", false)) and int(jump_inst.outcome.get("steps_completed", 0)) == 1, "jump action completes its one execution step with observed success")
	_check(jump_inst != null and _instance_has_transition(jump_inst, "completing", &"steps_finished") and _instance_has_transition(jump_inst, "completed", &"action_completed") and int(events["completed"]) == 1 and completed_ids == [&"jump"], "jump lifecycle records completing/completed and emits completion")
	var jump_controller_results: Array = []
	if jump_inst != null:
		jump_controller_results = jump_inst.execution.get("controller_results", []) as Array
	_check(jump_controller_results.size() == 1 and String((jump_controller_results[0] as Dictionary).get("command", "")) == "jump" and String(((jump_controller_results[0] as Dictionary).get("result", {}) as Dictionary).get("reason", "")) == "jumped", "jump execution stage records the controller jump result")
	_check(jump_inst != null and String(jump_inst.animation.get("presentation", "")) == "locomotion_jump" and bool(jump_inst.animation.get("cleared", false)) and rig.GetProceduralActionPoseBones().is_empty(), "jump presentation hands off to locomotion and leaves no action pose layer")
	await _wait_physics(2)
	_check(not player.is_on_floor(), "jump action launches the physical controller")
	var airborne_jump := runtime.submit(&"jump", {}, &"test")
	_expect(airborne_jump, CharacterCommandResult.Status.BLOCKED, &"not_grounded", "grounded precondition blocks jump while airborne")
	var airborne_inst := airborne_jump.context.get("instance") as CharacterActionInstance
	_check(airborne_inst != null and airborne_inst.get_state_name() == "failed" and String((airborne_inst.outcome.get("context", {}) as Dictionary).get("precondition", "")) == "grounded" and not runtime.is_active(), "airborne jump failure reports grounded precondition")
	_check(await _wait_until(func() -> bool: return player.is_on_floor(), 180), "character lands after action jump test")
	await _guard_frames(1)

	# Dash: committed execution, busy rejection, cancel rejection, natural completion, cooldown failure.
	await _reset_player()
	await _guard_frames(1)
	var dash_result := runtime.submit(&"dash", {}, &"test")
	_expect(dash_result, CharacterCommandResult.Status.ACCEPTED, &"action_started", "dash action starts")
	var dash_inst := dash_result.context.get("instance") as CharacterActionInstance
	_check(dash_inst != null and runtime.is_active() and dash_inst.get_state_name() == "executing" and player.is_dashing() and int(dash_inst.execution.get("steps_completed", 0)) == 0, "dash action remains executing while the controller dash runs")
	_check(dash_inst != null and String(dash_inst.animation.get("presentation", "")) == "locomotion_dash" and int(dash_inst.execution.get("steps_total", 0)) == 1, "dash records its controller execution and presentation stage")
	var dash_busy := runtime.submit(&"wave", {}, &"test")
	_expect(dash_busy, CharacterCommandResult.Status.BLOCKED, &"action_busy", "committed dash blocks a conflicting gesture")
	var dash_busy_inst := dash_busy.context.get("instance") as CharacterActionInstance
	_check(dash_busy_inst != null and dash_busy_inst.get_state_name() == "failed" and runtime.get_active_instance() == dash_inst and dash_inst.get_state_name() == "executing", "busy rejection leaves the committed dash active")
	var cancel_dash := player.CancelAction()
	_expect(cancel_dash, CharacterCommandResult.Status.BLOCKED, &"not_cancelable", "committed dash rejects cancellation")
	_check(cancel_dash.context.get("instance") == dash_inst and runtime.get_active_instance() == dash_inst, "cancel rejection exposes the still-active committed instance")
	_check(await _wait_until(func() -> bool: return not runtime.is_active(), 90), "dash action completes when its dash duration elapses")
	_check(dash_inst != null and dash_inst.get_state_name() == "completed" and bool(dash_inst.outcome.get("success", false)) and String(dash_inst.outcome.get("reason", "")) == "action_completed", "dash completion is reported as observed success")
	_check(dash_inst != null and int(dash_inst.execution.get("steps_completed", 0)) == 1 and (dash_inst.outcome.get("displacement", Vector3.ZERO) as Vector3).length() > 0.2 and bool(dash_inst.animation.get("cleared", false)), "dash outcome records displacement and clears presentation")
	var dash_again := runtime.submit(&"dash", {}, &"test")
	_expect(dash_again, CharacterCommandResult.Status.BLOCKED, &"dash_cooldown", "runtime dash fails with controller dash_cooldown during cooldown")
	var dash_fail_inst := dash_again.context.get("instance") as CharacterActionInstance
	var dash_fail_results: Array = []
	if dash_fail_inst != null:
		dash_fail_results = dash_fail_inst.execution.get("controller_results", []) as Array
	_check(dash_fail_inst != null and dash_fail_inst.get_state_name() == "failed" and _instance_has_transition(dash_fail_inst, "failed", &"dash_cooldown") and dash_fail_results.size() == 1 and String(((dash_fail_results[0] as Dictionary).get("result", {}) as Dictionary).get("reason", "")) == "dash_cooldown", "controller failure propagates into action outcome and execution results")
	_check(dash_fail_inst != null and not runtime.is_active() and not bool(dash_fail_inst.outcome.get("success", true)), "dash cooldown failure leaves runtime inactive")

	# Walk Forward: bounded local MoveTo, parameter clamping, cancellation and real obstruction failure.
	await _reset_player()
	await _guard_frames(1)
	var walk_start := player.global_position
	var walk_result := runtime.submit(&"walk_forward", {"distance": 0.7, "speed": 1.4}, &"test")
	_expect(walk_result, CharacterCommandResult.Status.ACCEPTED, &"action_started", "walk_forward starts with bounded parameters")
	var walk_inst := walk_result.context.get("instance") as CharacterActionInstance
	_check(walk_inst != null and runtime.is_active() and player.is_move_to_active() and walk_inst.get_state_name() == "executing" and is_equal_approx(float(walk_inst.normalized_parameters.get("distance", 0.0)), 0.7) and is_equal_approx(float(walk_inst.normalized_parameters.get("speed", 0.0)), 1.4), "walk_forward normalizes parameters and starts local MoveTo")
	_check(walk_inst != null and String(walk_inst.animation.get("presentation", "")) == "locomotion_move_to", "walk_forward presentation uses locomotion_move_to")
	_check(await _wait_until(func() -> bool: return not runtime.is_active(), 180), "walk_forward finishes when MoveTo arrives")
	_check(walk_inst != null and walk_inst.get_state_name() == "completed" and bool(walk_inst.outcome.get("success", false)) and int(walk_inst.outcome.get("steps_completed", 0)) == 1 and completed_ids.has(&"walk_forward"), "walk_forward records completion after MoveTo arrival")
	var walk_disp := Vector3.ZERO
	if walk_inst != null:
		walk_disp = walk_inst.outcome.get("displacement", Vector3.ZERO) as Vector3
	var walk_end := player.global_position - walk_start
	_check(absf(walk_disp.z - 0.7) <= 0.16 and absf(walk_disp.x) <= 0.05 and walk_end.distance_to(Vector3(0, walk_end.y, 0.7)) <= 0.2, "walk_forward observed displacement matches the requested 0.7 m forward distance")
	var walk_controller: Array = []
	if walk_inst != null:
		walk_controller = walk_inst.execution.get("controller_results", []) as Array
	_check(walk_controller.size() == 1 and String((walk_controller[0] as Dictionary).get("command", "")) == "move_to" and String(((walk_controller[0] as Dictionary).get("result", {}) as Dictionary).get("reason", "")) == "moving_to", "walk_forward execution stage records the accepted MoveTo command")

	await _reset_player()
	await _guard_frames(1)
	var clamped_walk := runtime.submit(&"walk_forward", {"distance": 99.0, "speed": 0.01}, &"test")
	_expect(clamped_walk, CharacterCommandResult.Status.CLAMPED, &"parameters_clamped", "walk_forward clamps out-of-range parameters")
	var clamped_walk_inst := clamped_walk.context.get("instance") as CharacterActionInstance
	_check(clamped_walk_inst != null and clamped_walk_inst.get_state_name() == "executing" and is_equal_approx(float(clamped_walk_inst.normalized_parameters.get("distance", 0.0)), 5.0) and is_equal_approx(float(clamped_walk_inst.normalized_parameters.get("speed", 0.0)), 0.4), "clamped action uses schema bounds 5.0 m and 0.4 m/s")
	_check((clamped_walk.context.get("clamped", []) as Array).size() == 2 and runtime.is_active(), "clamped response lists both adjusted parameters and still executes")
	var cancel_walk := player.CancelAction()
	_expect(cancel_walk, CharacterCommandResult.Status.ACCEPTED, &"action_cancelled", "cancelable walk_forward can be cancelled")
	_check(clamped_walk_inst != null and clamped_walk_inst.get_state_name() == "cancelled" and not bool(clamped_walk_inst.outcome.get("success", true)) and String(clamped_walk_inst.outcome.get("reason", "")) == "cancelled" and not runtime.is_active() and not player.is_move_to_active(), "cancel clears action-owned MoveTo and reports cancelled outcome")
	_check(clamped_walk_inst != null and _instance_has_transition(clamped_walk_inst, "cancelled", &"cancelled") and bool(clamped_walk_inst.animation.get("cleared", false)) and rig.GetProceduralActionPoseBones().is_empty(), "cancel records transition and clears pose stage")
	_expect(player.CancelAction(), CharacterCommandResult.Status.BLOCKED, &"no_active_action", "cancelling with no active action explains there is nothing to cancel")
	_expect(runtime.force_interrupt_active(&"none", ""), CharacterCommandResult.Status.ACCEPTED, &"no_active_action", "force interrupt with no active action is a safe no-op")

	var bad_param_res := runtime.submit(&"walk_forward", {"distance": "far"}, &"test")
	_expect(bad_param_res, CharacterCommandResult.Status.BLOCKED, &"invalid_parameter", "invalid parameter is blocked before execution")
	var bad_param_inst := bad_param_res.context.get("instance") as CharacterActionInstance
	_check(bad_param_inst != null and bad_param_inst.get_state_name() == "failed" and not runtime.is_active() and (bad_param_inst.execution.get("controller_results", []) as Array).is_empty() and not player.is_move_to_active(), "invalid parameter leaves controller untouched")
	var unknown_param_res := runtime.submit(&"nod", {"speed": 2.0}, &"test")
	_expect(unknown_param_res, CharacterCommandResult.Status.BLOCKED, &"unknown_parameter", "parameters unsupported by nod are blocked")
	_check(unknown_param_res.message.contains("Allowed parameters"), "unsupported parameter explanation lists allowed parameters")

	await _reset_player()
	await _wait_physics(4)
	var blocked_yaw := rad_to_deg(atan2(2.75, 4.0))
	player.TeleportTo(world.get_spawn_position(), blocked_yaw)
	await _wait_physics(6)
	var blocked_walk := runtime.submit(&"walk_forward", {"distance": 5.0, "speed": 1.4}, &"test")
	_expect(blocked_walk, CharacterCommandResult.Status.BLOCKED, &"path_obstructed", "walk_forward propagates controller obstruction as action failure")
	var blocked_inst := blocked_walk.context.get("instance") as CharacterActionInstance
	var blocked_results: Array = []
	if blocked_inst != null:
		blocked_results = blocked_inst.execution.get("controller_results", []) as Array
	_check(blocked_inst != null and blocked_inst.get_state_name() == "failed" and not bool(blocked_inst.outcome.get("success", true)) and String(blocked_inst.outcome.get("reason", "")) == "path_obstructed" and _instance_has_transition(blocked_inst, "failed", &"path_obstructed"), "obstruction failure is explicit in lifecycle and outcome")
	_check(blocked_results.size() == 1 and String(((blocked_results[0] as Dictionary).get("result", {}) as Dictionary).get("reason", "")) == "path_obstructed" and not runtime.is_active() and not player.is_move_to_active(), "obstruction failure records blocked controller result and leaves no active motion")

	# Wave: procedural pose stage, semantic bone mapping, guardrail authority and cancellation.
	await _reset_player()
	_check(await _wait_until(func() -> bool: return rig.GetProceduralJumpPoseBones().is_empty(), 45), "teleport landing overlay clears before clean wave pose isolation check")
	await _guard_frames(1)
	var wave_result := runtime.submit(&"wave", {}, &"test")
	_expect(wave_result, CharacterCommandResult.Status.ACCEPTED, &"action_started", "wave action starts")
	var wave_inst := wave_result.context.get("instance") as CharacterActionInstance
	_check(wave_inst != null and runtime.is_active() and wave_inst.get_state_name() == "executing" and String(wave_inst.animation.get("presentation", "")) == "procedural_pose" and int(wave_inst.execution.get("steps_total", 0)) == 1, "wave runs its procedural pose timeline")
	_check(await _wait_until(func() -> bool: return wave_inst != null and float(wave_inst.animation.get("pose_weight", 0.0)) > 0.35, 60), "wave pose weight ramps in during blend-in")
	await _guard_frames(1)
	var wave_bones := rig.GetProceduralActionPoseBones()
	var map_head := ros_def.get_bone_name(&"head")
	var map_upper_right := ros_def.get_bone_name(&"upper_arm_right")
	var map_lower_right := ros_def.get_bone_name(&"lower_arm_right")
	_check(wave_bones.size() == 3 and wave_bones.has(String(map_head)) and wave_bones.has(String(map_upper_right)) and wave_bones.has(String(map_lower_right)), "wave maps semantic roles to Rosalie bones (%s)" % ", ".join(wave_bones))
	var wave_applied: Array = []
	if wave_inst != null:
		wave_applied = wave_inst.animation.get("applied_roles", []) as Array
	_check(wave_applied.has("head") and wave_applied.has("upper_arm_right") and wave_applied.has("lower_arm_right") and int(wave_inst.animation.get("mapped_role_count", 0)) == 3, "wave animation stage reports applied semantic roles and mapped bones")
	var rosalie_guard := rig.get_guards()[0] as PoseGuardModifier
	var wave_head_state := rig.GetJointState(map_head)
	_check(not rosalie_guard.get_action_rotations().is_empty() and rosalie_guard.get_procedural_rotations().is_empty(), "action pose occupies its own guard layer, separate from jump procedural rotations")
	_check(bool(wave_head_state.get("within_limit", false)) and float(wave_head_state.get("delta_degrees", 0.0)) > 2.0 and bool(wave_head_state.get("from_evaluated_pass", false)), "guardrail-evaluated head delta is non-zero and within anatomical limits")
	_check(bool(rig.GetJointState(map_lower_right).get("within_limit", false)) and bool(rig.GetJointState(map_upper_right).get("within_limit", false)), "wave arm pose remains within elbow hinge and shoulder limits")
	var cancel_wave := player.CancelAction()
	_expect(cancel_wave, CharacterCommandResult.Status.ACCEPTED, &"action_cancelled", "wave can be cancelled mid-pose")
	_check(wave_inst != null and wave_inst.get_state_name() == "cancelled" and _instance_has_transition(wave_inst, "cancelled", &"cancelled") and bool(wave_inst.animation.get("cleared", false)) and (wave_inst.animation.get("applied_roles", []) as Array).is_empty() and rig.GetProceduralActionPoseBones().is_empty(), "wave cancellation clears action pose presentation")
	await _guard_frames(1)
	_check(rosalie_guard.get_action_rotations().is_empty(), "guard layer is cleared after action cancellation")

	# Nod: natural pose completion.
	var nod_result := runtime.submit(&"nod", {}, &"test")
	_expect(nod_result, CharacterCommandResult.Status.ACCEPTED, &"action_started", "nod action starts")
	var nod_inst := nod_result.context.get("instance") as CharacterActionInstance
	_check(await _wait_until(func() -> bool: return not runtime.is_active(), 100), "nod finishes naturally after its duration")
	_check(nod_inst != null and nod_inst.get_state_name() == "completed" and bool(nod_inst.outcome.get("success", false)) and String(nod_inst.outcome.get("reason", "")) == "action_completed" and int(nod_inst.animation.get("pose_steps_completed", 0)) == 1 and bool(nod_inst.animation.get("cleared", false)), "nod records completed pose steps and cleared presentation")
	_check(nod_inst != null and _instance_has_transition(nod_inst, "completing", &"steps_finished") and _instance_has_transition(nod_inst, "completed", &"action_completed") and float(nod_inst.outcome.get("elapsed_seconds", 0.0)) >= 0.5 and rig.GetProceduralActionPoseBones().is_empty(), "nod outcome reports elapsed time and no leftover action pose")

	# Priority and interruption policy: higher priority interrupts; lower priority is rejected.
	var first_wave := runtime.submit(&"wave", {}, &"test")
	_expect(first_wave, CharacterCommandResult.Status.ACCEPTED, &"action_started", "lower-priority wave starts")
	var first_wave_inst := first_wave.context.get("instance") as CharacterActionInstance
	await _wait_physics(4)
	var present_result := runtime.submit(&"present_pose", {}, &"test")
	_expect(present_result, CharacterCommandResult.Status.ACCEPTED, &"action_started", "higher-priority present_pose interrupts wave")
	var present_inst := present_result.context.get("instance") as CharacterActionInstance
	_check(first_wave_inst != null and first_wave_inst.get_state_name() == "interrupted" and _instance_has_transition(first_wave_inst, "interrupted", &"interrupted_by_action") and not bool(first_wave_inst.outcome.get("success", true)) and String((first_wave_inst.outcome.get("context", {}) as Dictionary).get("next_action_id", "")) == "present_pose", "interrupted wave records interrupted_by_action and next action context")
	_check(present_inst != null and runtime.get_active_instance() == present_inst and present_inst.get_state_name() == "executing" and String(present_inst.animation.get("presentation", "")) == "procedural_pose", "new action takes ownership of runtime and pose layer")
	var busy_bow := runtime.submit(&"bow", {}, &"test")
	_expect(busy_bow, CharacterCommandResult.Status.BLOCKED, &"action_busy", "lower-priority bow is blocked by active present_pose")
	_check(busy_bow.message.contains("priority") and runtime.get_active_instance() == present_inst and present_inst.get_state_name() == "executing", "busy explanation mentions priority conflict and preserves active action")
	_expect(player.CancelAction(), CharacterCommandResult.Status.ACCEPTED, &"action_cancelled", "present_pose can be cancelled")
	_check(present_inst.get_state_name() == "cancelled" and not runtime.is_active() and rig.GetProceduralActionPoseBones().is_empty(), "cancelling interrupted gesture leaves runtime and pose layer empty")

	# Grounded + idle preconditions and accepted bow pose on the real rig.
	await _reset_player()
	await _guard_frames(1)
	_expect(player.MoveWithGait(Vector3(0, 0, 1), &"walk", 1.0), CharacterCommandResult.Status.ACCEPTED, &"move", "start walking to test idle precondition")
	_check(await _wait_until(func() -> bool: return player.get_horizontal_speed() > 0.35, 100), "walking builds horizontal speed")
	var busy_bow_moving := runtime.submit(&"bow", {}, &"test")
	_expect(busy_bow_moving, CharacterCommandResult.Status.BLOCKED, &"not_idle", "bow is blocked while moving")
	var bow_moving_inst := busy_bow_moving.context.get("instance") as CharacterActionInstance
	_check(bow_moving_inst != null and bow_moving_inst.get_state_name() == "failed" and String((bow_moving_inst.outcome.get("context", {}) as Dictionary).get("precondition", "")) == "idle" and not runtime.is_active(), "moving bow failure reports idle precondition")
	player.Stop()
	_check(await _wait_until(func() -> bool: return player.is_on_floor() and player.get_horizontal_speed() <= 0.05 and player.get_state_name() == CharacterController.STATE_IDLE, 140), "character settles grounded and idle for bow")
	var bow_result := runtime.submit(&"bow", {}, &"test")
	_expect(bow_result, CharacterCommandResult.Status.ACCEPTED, &"action_started", "bow starts from grounded idle stance")
	var bow_inst := bow_result.context.get("instance") as CharacterActionInstance
	_check(await _wait_until(func() -> bool: return bow_inst != null and float(bow_inst.animation.get("pose_weight", 0.0)) > 0.3, 70), "bow pose ramps in")
	await _guard_frames(1)
	var bow_bones := rig.GetProceduralActionPoseBones()
	var map_ribcage := ros_def.get_bone_name(&"ribcage")
	var map_waist := ros_def.get_bone_name(&"waist")
	_check(bow_bones.has(String(map_ribcage)) and bow_bones.has(String(map_waist)) and bow_bones.has(String(map_head)), "bow maps ribcage/waist/head semantic roles to Rosalie bones")
	var rib_state := rig.GetJointState(map_ribcage)
	_check(bool(rib_state.get("within_limit", false)) and float(rib_state.get("delta_degrees", 0.0)) > 3.0 and bool(rig.GetJointState(map_waist).get("within_limit", false)), "bow spine pose is applied within guardrail limits")
	_expect(player.CancelAction(), CharacterCommandResult.Status.ACCEPTED, &"action_cancelled", "bow pose can be cancelled")
	_check(not runtime.is_active() and rig.GetProceduralActionPoseBones().is_empty(), "bow cancellation clears pose layer")

	# Jump procedural presentation and action pose layers compose independently.
	await _reset_player()
	await _guard_frames(1)
	_expect(runtime.submit(&"jump", {}, &"test"), CharacterCommandResult.Status.ACCEPTED, &"action_started", "jump launches for layer-composition check")
	var layered_nod := runtime.submit(&"nod", {}, &"test")
	_expect(layered_nod, CharacterCommandResult.Status.ACCEPTED, &"action_started", "nod starts while the jump presentation is active")
	var layered_inst := layered_nod.context.get("instance") as CharacterActionInstance
	_check(await _wait_until(func() -> bool: return layered_inst != null and float(layered_inst.animation.get("pose_weight", 0.0)) > 0.25, 35), "nod pose activates during airborne jump")
	await _guard_frames(1)
	_check(not player.is_on_floor() and not rosalie_guard.get_procedural_rotations().is_empty() and not rosalie_guard.get_action_rotations().is_empty(), "jump procedural rotations and action rotations coexist on the guard")
	_check(rosalie_guard.get_procedural_rotations() != rosalie_guard.get_action_rotations(), "action rotations are stored in an independent guard layer")
	_expect(player.CancelAction(), CharacterCommandResult.Status.ACCEPTED, &"action_cancelled", "cancel airborne nod while jump presentation continues")
	_check(rosalie_guard.get_action_rotations().is_empty() and not rosalie_guard.get_procedural_rotations().is_empty(), "cancelling gesture preserves independent jump procedural layer")
	await _reset_player()

	# Administrative interruptions: Teleport and safe reset bypass cancel/interrupt policy.
	await _guard_frames(1)
	_expect(runtime.submit(&"wave", {}, &"test"), CharacterCommandResult.Status.ACCEPTED, &"action_started", "wave starts before teleport")
	var wave_port_inst := runtime.get_active_instance()
	await _wait_physics(5)
	_expect(player.TeleportTo(world.get_spawn_position(), 0.0), CharacterCommandResult.Status.ACCEPTED, &"teleported", "TeleportTo succeeds during active wave")
	_check(wave_port_inst != null and wave_port_inst.get_state_name() == "interrupted" and String(wave_port_inst.outcome.get("reason", "")) == "teleported" and _instance_has_transition(wave_port_inst, "interrupted", &"teleported") and not bool(wave_port_inst.outcome.get("success", true)), "TeleportTo force-interrupts wave with teleported reason")
	_check(wave_port_inst != null and (wave_port_inst.outcome.get("context", {}) as Dictionary).has("target") and not runtime.is_active() and rig.GetProceduralActionPoseBones().is_empty(), "teleport interruption carries context and clears action pose")
	await _wait_physics(4)
	await _guard_frames(1)
	_expect(runtime.submit(&"dash", {}, &"test"), CharacterCommandResult.Status.ACCEPTED, &"action_started", "committed dash starts before safe reset")
	var dash_reset_inst := runtime.get_active_instance()
	_expect(playground.safe_reset(), CharacterCommandResult.Status.ACCEPTED, &"safe_reset", "safe_reset succeeds during committed dash")
	_check(dash_reset_inst != null and dash_reset_inst.get_state_name() == "interrupted" and String(dash_reset_inst.outcome.get("reason", "")) == "teleported" and not runtime.is_active() and not player.is_dashing() and player.global_position.distance_to(world.get_spawn_position()) < 0.05, "safe reset force-interrupts non-cancelable dash and clears motion")
	await _wait_physics(8)
	await _guard_frames(1)

	# Actions tab in the playground UI.
	ui.call("_set_ui_visible", true)
	if ui.is_panel_collapsed():
		ui.call("_set_panel_collapsed", false)
	await _wait_process(2)
	_press_ui("Tab_actions", "actions tab")
	await _wait_process(2)
	await _guard_frames(1)
	var actions_tab := _ui_find("TabContent_actions") as Control
	var actions_status := _ui_find("ActionStatus") as Label
	_check(actions_tab != null and actions_tab.visible and ui.get_active_tab() == &"actions", "Actions tab exists and activates")
	_check(actions_status != null and actions_status.text.contains("Action library: universal_actions") and actions_status.text.contains("7 available") and actions_status.text.contains("Active: none") and actions_status.text.contains("Last: dash -> interrupted (teleported)"), "Actions status reports library, available count and last outcome (%s)" % (actions_status.text if actions_status != null else "missing"))
	for action_id in expected_ids:
		var action_button := _ui_find("ButtonAction_%s" % String(action_id)) as Button
		var expected_action := library.get_action(action_id)
		_check(action_button != null and action_button.text == expected_action.display_name and action_button.custom_minimum_size.y >= 48.0 and action_button.tooltip_text == expected_action.description, "Actions tab exposes 48dp button for '%s' with data label and tooltip" % String(action_id))
	_check(_ui_find("ButtonCancelAction") is Button and (_ui_find("ButtonCancelAction") as Button).text == "Cancel Active Action" and (_ui_find("ButtonCancelAction") as Button).custom_minimum_size.y >= 48.0, "Actions tab exposes Cancel Active Action button")
	_check(_ui_find("Section_actions_library") is Button and (_ui_find("Section_actions_library") as Button).text.contains("Character actions") and _ui_find("Section_actions_guide") is Button and (_ui_find("Section_actions_guide") as Button).text.contains("About actions"), "Actions tab groups action buttons and explanation in collapsible sections")

	_press_ui("ButtonAction_nod", "Actions tab nod")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"action_started", "Actions tab button requests the action through the runtime")
	_check(ui.get_banner_text().contains("accepted:action_started") and runtime.is_active(), "action button reports started result and activates the runtime")
	actions_status = _ui_find("ActionStatus") as Label
	_check(actions_status != null and actions_status.text.contains("Active: Nod (executing)") and actions_status.text.contains("step 1/1") and actions_status.text.contains("cancelable"), "Actions status shows the active nod step and cancel policy")
	_press_ui("ButtonCancelAction", "Actions tab cancel")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"action_cancelled", "Cancel Active Action button cancels through controller API")
	actions_status = _ui_find("ActionStatus") as Label
	_check(not runtime.is_active() and actions_status != null and actions_status.text.contains("Active: none") and actions_status.text.contains("Last: nod -> cancelled (cancelled)"), "Actions status updates after cancellation")
	_press_ui("ButtonAction_nod", "Actions tab natural nod")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"action_started", "nod starts from Actions tab")
	_check(await _wait_until(func() -> bool: return not runtime.is_active(), 100), "nod completes naturally from Actions tab")
	_press_ui("Tab_actions", "refresh Actions tab after natural completion")
	actions_status = _ui_find("ActionStatus") as Label
	_check(actions_status != null and actions_status.text.contains("Active: none") and actions_status.text.contains("Last: nod -> completed (action_completed)"), "Actions tab refreshes naturally completed outcome")
	_press_ui("ButtonAction_wave", "Actions tab wave")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"action_started", "wave starts from Actions tab")
	_press_ui("ButtonCancelAction", "Actions tab cancel wave")
	_expect(ui.get_last_banner_result(), CharacterCommandResult.Status.ACCEPTED, &"action_cancelled", "wave cancels from Actions tab")
	actions_status = _ui_find("ActionStatus") as Label
	_check(actions_status != null and actions_status.text.contains("Last: wave -> cancelled (cancelled)"), "Actions tab reports cancelled wave outcome")

	# Scout shares the SDK but has different semantics, bones and declared capabilities.
	var switcher := playground.get_character_switcher()
	var scout := playground.get_scout_character()
	if _check(switcher != null and scout != null and scout_def != null, "built-in switcher and Scout are available for Action SDK checks"):
		await _reset_player()
		await _guard_frames(1)
		_expect(runtime.submit(&"wave", {}, &"test"), CharacterCommandResult.Status.ACCEPTED, &"action_started", "Rosalie wave starts before switching to Scout")
		var rosalie_switch_wave := runtime.get_active_instance()
		await _wait_physics(4)
		_expect(switcher.activate(scout, true), CharacterCommandResult.Status.ACCEPTED, &"character_activated", "switching to Scout deactivates Rosalie")
		_check(rosalie_switch_wave != null and rosalie_switch_wave.get_state_name() == "interrupted" and String(rosalie_switch_wave.outcome.get("reason", "")) == "character_deactivated" and _instance_has_transition(rosalie_switch_wave, "interrupted", &"character_deactivated") and not runtime.is_active(), "deactivating Rosalie interrupts its active action with character_deactivated")
		await _wait_physics(8)
		await _wait_process(4)
		_check(playground.get_player() == scout and rig.GetProceduralActionPoseBones().is_empty(), "inactive Rosalie carries no leftover action pose")
		var scout_runtime := scout.get_action_runtime()
		var scout_expected: Array[StringName] = [&"jump", &"dash", &"walk_forward", &"wave", &"nod", &"bow"]
		_check(scout_runtime.is_configured() and scout_runtime.get_available_action_ids() == scout_expected and not scout_runtime.has_action(&"present_pose") and scout_runtime.get_library_id() == &"universal_actions", "Scout runtime shares the library but exposes only its six declared actions")
		_check(ui.get_active_tab() == &"actions", "Actions tab selection survives switching to Scout")
		var scout_status := _ui_find("ActionStatus") as Label
		_check(scout_status != null and scout_status.text.contains("6 available") and not scout_status.text.contains("present_pose"), "Actions status rebuilt for Scout reports 6 available actions")
		_check(_ui_find("ButtonAction_wave") is Button and _ui_find("ButtonAction_bow") is Button and _ui_find("ButtonAction_present_pose") == null, "Actions tab rebuilds without Rosalie-only present_pose for Scout")
		var scout_present := scout_runtime.submit(&"present_pose", {}, &"test")
		_expect(scout_present, CharacterCommandResult.Status.UNSUPPORTED, &"action_not_supported", "Scout rejects undeclared present_pose action")
		var scout_present_inst := scout_present.context.get("instance") as CharacterActionInstance
		_check(scout_present_inst != null and scout_present_inst.get_state_name() == "failed" and _instance_has_transition(scout_present_inst, "failed", &"action_not_supported") and scout_present.message.contains("scout_mannequin") and not scout_runtime.is_active(), "unsupported action explains character declaration and leaves Scout unchanged")
		var scout_rig := scout.get_model_pivot()
		_check(scout_rig != null and scout_rig.GetProceduralActionPoseBones().is_empty(), "rejected Scout action does not touch its rig")

		_expect(playground.safe_reset(), CharacterCommandResult.Status.ACCEPTED, &"safe_reset", "Scout safe reset before pose test")
		await _wait_physics(8)
		await _guard_frames_for(scout_rig, 1)
		var scout_wave := scout_runtime.submit(&"wave", {}, &"test")
		_expect(scout_wave, CharacterCommandResult.Status.ACCEPTED, &"action_started", "Scout performs wave through the shared Action SDK")
		var scout_wave_inst := scout_wave.context.get("instance") as CharacterActionInstance
		_check(await _wait_until(func() -> bool: return scout_wave_inst != null and float(scout_wave_inst.animation.get("pose_weight", 0.0)) > 0.35, 60), "Scout wave pose ramps in")
		await _guard_frames_for(scout_rig, 1)
		var scout_wave_bones := scout_rig.GetProceduralActionPoseBones()
		_check(scout_wave_bones.size() == 3 and scout_wave_bones.has(String(scout_def.get_bone_name(&"head"))) and scout_wave_bones.has(String(scout_def.get_bone_name(&"upper_arm_right"))) and scout_wave_bones.has(String(scout_def.get_bone_name(&"lower_arm_right"))), "Scout wave maps semantic roles to Scout-specific bone names (%s)" % ", ".join(scout_wave_bones))
		_check(bool(scout_rig.GetJointState(scout_def.get_bone_name(&"head")).get("within_limit", false)) and bool(scout_rig.GetJointState(scout_def.get_bone_name(&"upper_arm_right")).get("within_limit", false)) and bool(scout_rig.GetJointState(scout_def.get_bone_name(&"lower_arm_right")).get("within_limit", false)), "Scout wave pose respects Scout joint profiles")
		_expect(scout.CancelAction(), CharacterCommandResult.Status.ACCEPTED, &"action_cancelled", "Scout wave cancels")
		_check(not scout_runtime.is_active() and scout_rig.GetProceduralActionPoseBones().is_empty(), "Scout wave cancellation clears Scout action pose")

		_expect(playground.safe_reset(), CharacterCommandResult.Status.ACCEPTED, &"safe_reset", "Scout safe reset before bow")
		await _wait_physics(8)
		await _guard_frames_for(scout_rig, 1)
		var scout_bow := scout_runtime.submit(&"bow", {}, &"test")
		_expect(scout_bow, CharacterCommandResult.Status.ACCEPTED, &"action_started", "Scout performs bow through the shared Action SDK")
		var scout_bow_inst := scout_bow.context.get("instance") as CharacterActionInstance
		_check(await _wait_until(func() -> bool: return scout_bow_inst != null and float(scout_bow_inst.animation.get("pose_weight", 0.0)) > 0.3, 70), "Scout bow pose ramps in")
		await _guard_frames_for(scout_rig, 1)
		var scout_bow_bones := scout_rig.GetProceduralActionPoseBones()
		_check(scout_bow_bones.has(String(scout_def.get_bone_name(&"ribcage"))) and scout_bow_bones.has(String(scout_def.get_bone_name(&"waist"))) and scout_bow_bones.has(String(scout_def.get_bone_name(&"head"))), "Scout bow maps spine roles to its own skeleton")
		_check(bool(scout_rig.GetJointState(scout_def.get_bone_name(&"ribcage")).get("within_limit", false)) and bool(scout_rig.GetJointState(scout_def.get_bone_name(&"waist")).get("within_limit", false)), "Scout bow stays within anatomical guardrails")
		_expect(scout.CancelAction(), CharacterCommandResult.Status.ACCEPTED, &"action_cancelled", "Scout bow cancels")

		_expect(playground.safe_reset(), CharacterCommandResult.Status.ACCEPTED, &"safe_reset", "Scout safe reset before switch back")
		await _wait_physics(8)
		_expect(scout_runtime.submit(&"nod", {}, &"test"), CharacterCommandResult.Status.ACCEPTED, &"action_started", "Scout nod starts before switching back")
		var scout_nod_inst := scout_runtime.get_active_instance()
		await _wait_physics(4)
		_expect(switcher.activate(player, true), CharacterCommandResult.Status.ACCEPTED, &"character_activated", "switching back to Rosalie deactivates Scout")
		_check(scout_nod_inst != null and scout_nod_inst.get_state_name() == "interrupted" and String(scout_nod_inst.outcome.get("reason", "")) == "character_deactivated" and not scout_runtime.is_active() and scout_rig.GetProceduralActionPoseBones().is_empty(), "deactivating Scout interrupts its active action and clears Scout pose")
		await _wait_physics(8)
		await _wait_process(4)
		_check(playground.get_player() == player and ui.get_active_tab() == &"actions", "Rosalie is reactivated with Actions tab preserved")
		var restored_status := _ui_find("ActionStatus") as Label
		_check(restored_status != null and restored_status.text.contains("7 available") and _ui_find("ButtonAction_present_pose") is Button, "Actions tab restores Rosalie's seven available actions")
	else:
		_section_done()
		return

	# Custom in-memory library/definition: inherit-all, declared subset, missing library,
	# multi-step timeline (wait -> pose -> controller stop), every parameter type, unknown
	# capability and extreme-pose guardrail clamping on a temporary Scout-based character.
	var custom_lib := CharacterActionLibrary.new()
	custom_lib.library_id = &"test_custom_actions"
	custom_lib.display_name = "Custom Test Actions"
	var combo_def := CharacterActionDefinition.new()
	combo_def.action_id = &"combo_test"
	combo_def.display_name = "Combo Test"
	combo_def.priority = 11
	combo_def.steps = [
		{"kind": "wait", "duration": 0.06},
		{"kind": "pose", "roles": {&"head": Vector3(10, 0, 0)}, "duration": 0.18, "blend_in": 0.04, "blend_out": 0.06},
		{"kind": "controller", "command": "stop", "await": "immediate"},
	]
	var extreme_def := CharacterActionDefinition.new()
	extreme_def.action_id = &"extreme_pose"
	extreme_def.display_name = "Extreme Pose"
	extreme_def.priority = 11
	extreme_def.steps = [
		{"kind": "pose", "roles": {&"upper_arm_left": Vector3(0, 0, 175), &"lower_arm_left": Vector3(-170, 0, 0), &"head": Vector3(90, 0, 0)}, "duration": 0.4, "blend_in": 0.02, "blend_out": 0.04},
	]
	var param_def := CharacterActionDefinition.new()
	param_def.action_id = &"param_probe"
	param_def.display_name = "Param Probe"
	param_def.priority = 5
	param_def.parameters = {
		"ratio": {"type": "float", "default": 0.5, "min": 0.0, "max": 1.0},
		"count": {"type": "int", "default": 2, "min": 1, "max": 3},
		"enabled": {"type": "bool", "default": true},
		"offset": {"type": "vector3", "default": Vector3(1, 0, 0), "max_length": 2.0},
		"label": {"type": "string", "default": "ok", "max_length": 4},
	}
	param_def.steps = [{"kind": "wait", "duration": 0.06}]
	var unknown_cap_def := CharacterActionDefinition.new()
	unknown_cap_def.action_id = &"unknown_capability"
	unknown_cap_def.display_name = "Unknown Capability"
	unknown_cap_def.requires_capability = &"can_fly"
	unknown_cap_def.steps = [{"kind": "wait", "duration": 0.05}]
	custom_lib.actions = [combo_def, extreme_def, param_def, unknown_cap_def]
	_expect(custom_lib.validate(), CharacterCommandResult.Status.ACCEPTED, &"action_library_valid", "custom in-memory action library validates")
	var custom_expected: Array[StringName] = [&"combo_test", &"extreme_pose", &"param_probe", &"unknown_capability"]
	var custom_def := scout_def.sanitized_copy()
	custom_def.character_id = &"custom_action_tester"
	custom_def.action_library = custom_lib
	custom_def.action_library_path = "res://data/actions/custom_test_actions.tres"
	custom_def.supported_actions = []
	var player_scene := load("res://scenes/player_character.tscn") as PackedScene
	var temp_controller: CharacterController = null
	if player_scene != null:
		temp_controller = player_scene.instantiate() as CharacterController
	if _check(temp_controller != null, "temporary character scene instantiates for custom Action SDK tests"):
		temp_controller.character_definition = custom_def
		playground.add_child(temp_controller)
		var temp_driver := temp_controller.get_node_or_null("InputDriver") as CharacterInputDriver
		if temp_driver != null:
			temp_driver.set_enabled(false)
		var temp_touch := temp_controller.get_node_or_null("TouchLayer/TouchControls") as CharacterTouchControls
		if temp_touch != null:
			temp_touch.set_enabled(false)
			temp_touch.visible = false
		temp_controller.TeleportTo(world.get_spawn_position() + Vector3(0.0, 0.02, -2.2), 0.0)
		await _wait_physics(6)
		var temp_runtime := temp_controller.get_action_runtime()
		var temp_rig := temp_controller.get_model_pivot()
		var temp_def := temp_controller.get_character_definition()
		_check(temp_runtime.is_configured() and temp_runtime.get_library_id() == &"test_custom_actions" and temp_runtime.get_available_action_ids() == custom_expected, "custom definition with empty supported_actions inherits every library action")
		var cap_unknown := temp_runtime.submit(&"unknown_capability", {}, &"test")
		_expect(cap_unknown, CharacterCommandResult.Status.UNSUPPORTED, &"capability_unknown", "unknown capability requirement is reported as unsupported")
		var cap_unknown_inst := cap_unknown.context.get("instance") as CharacterActionInstance
		_check(cap_unknown_inst != null and cap_unknown_inst.get_state_name() == "failed" and String((cap_unknown_inst.outcome.get("context", {}) as Dictionary).get("capability", "")) == "can_fly" and not temp_runtime.is_active(), "unknown capability failure is explicit and non-executing")
		var param_result := temp_runtime.submit(&"param_probe", {"ratio": 2.0, "count": 9.0, "offset": Vector3(5, 0, 0), "label": "  abcdef "}, &"test")
		_expect(param_result, CharacterCommandResult.Status.CLAMPED, &"parameters_clamped", "runtime accepts and clamps all custom parameter types")
		var param_inst := param_result.context.get("instance") as CharacterActionInstance
		var param_norm: Dictionary = {}
		if param_inst != null:
			param_norm = param_inst.normalized_parameters
		_check(param_inst != null and is_equal_approx(float(param_norm.get(&"ratio", -1.0)), 1.0) and int(param_norm.get(&"count", 0)) == 3 and bool(param_norm.get(&"enabled", false)) and String(param_norm.get(&"label", "")) == "abcd", "runtime normalized custom float/int/bool/string parameters")
		_check_vec(param_norm.get(&"offset", Vector3.ZERO) as Vector3, Vector3(2, 0, 0), 0.001, "runtime normalized custom vector3 parameter by max_length")
		_check(await _wait_until(func() -> bool: return not temp_runtime.is_active(), 60), "custom wait-step action completes")
		_check(param_inst != null and param_inst.get_state_name() == "completed" and bool(param_inst.outcome.get("success", false)) and param_inst.normalized_parameters.get(&"label") == "abcd", "custom parameter values flow into execution and completion outcome")

		var extreme_result := temp_runtime.submit(&"extreme_pose", {}, &"test")
		_expect(extreme_result, CharacterCommandResult.Status.ACCEPTED, &"action_started", "custom extreme-pose action starts")
		var extreme_inst := extreme_result.context.get("instance") as CharacterActionInstance
		_check(await _wait_until(func() -> bool: return extreme_inst != null and float(extreme_inst.animation.get("pose_weight", 0.0)) > 0.3, 40), "extreme pose ramps in")
		await _guard_frames_for(temp_rig, 1)
		var temp_guard := temp_rig.get_guards()[0] as PoseGuardModifier
		var extreme_head := temp_rig.GetJointState(temp_def.get_bone_name(&"head"))
		var extreme_arm := temp_rig.GetJointState(temp_def.get_bone_name(&"upper_arm_left"))
		var extreme_elbow := temp_rig.GetJointState(temp_def.get_bone_name(&"lower_arm_left"))
		_check(not temp_guard.get_action_rotations().is_empty() and bool(extreme_head.get("within_limit", false)) and bool(extreme_arm.get("within_limit", false)) and bool(extreme_elbow.get("within_limit", false)), "extreme action pose bypasses no anatomical limits")
		_check(temp_guard.get_clamp_count() > 0 and float(extreme_head.get("swing_limit_degrees", 0.0)) < 90.0, "guardrails actively clamp extreme action rotations beyond profile limits")
		_expect(temp_controller.CancelAction(), CharacterCommandResult.Status.ACCEPTED, &"action_cancelled", "extreme pose can be cancelled")
		_check(not temp_runtime.is_active() and temp_rig.GetProceduralActionPoseBones().is_empty(), "cancelling extreme pose clears action layer")

		var combo_result := temp_runtime.submit(&"combo_test", {}, &"test")
		_expect(combo_result, CharacterCommandResult.Status.ACCEPTED, &"action_started", "custom multi-step action starts")
		var combo_inst := combo_result.context.get("instance") as CharacterActionInstance
		var combo_saw_pose := false
		var combo_saw_guard_pose := false
		for i in 100:
			if not temp_runtime.is_active():
				break
			if combo_inst != null and float(combo_inst.animation.get("pose_weight", 0.0)) > 0.3:
				combo_saw_pose = true
				if not temp_rig.GetProceduralActionPoseBones().is_empty():
					combo_saw_guard_pose = true
			await physics_frame
		_check(not temp_runtime.is_active() and combo_saw_pose and combo_saw_guard_pose, "custom combo runs wait -> pose presentation with mapped guard pose before completion")
		var combo_controller: Array = []
		if combo_inst != null:
			combo_controller = combo_inst.execution.get("controller_results", []) as Array
		_check(combo_inst != null and combo_inst.get_state_name() == "completed" and bool(combo_inst.outcome.get("success", false)) and int(combo_inst.outcome.get("steps_completed", 0)) == 3 and int(combo_inst.execution.get("steps_total", 0)) == 3, "custom combo completes all three timeline steps")
		_check(combo_controller.size() == 1 and String((combo_controller[0] as Dictionary).get("command", "")) == "stop" and String(((combo_controller[0] as Dictionary).get("result", {}) as Dictionary).get("reason", "")) == "stopped", "custom combo records its stop controller step")
		_check(combo_inst != null and int(combo_inst.animation.get("pose_steps_completed", 0)) == 1 and bool(combo_inst.animation.get("cleared", false)) and float(combo_inst.outcome.get("elapsed_seconds", 0.0)) >= 0.2 and temp_rig.GetProceduralActionPoseBones().is_empty(), "custom combo outcome records elapsed time and cleared pose")

		temp_def.supported_actions = [&"combo_test"]
		temp_runtime.configure(temp_controller)
		_check(temp_runtime.get_available_action_ids() == [&"combo_test"] and not temp_runtime.has_action(&"extreme_pose"), "explicit supported_actions subset limits available actions")
		_expect(temp_runtime.submit(&"extreme_pose", {}, &"test"), CharacterCommandResult.Status.UNSUPPORTED, &"action_not_supported", "undeclared action is unsupported after explicit subset declaration")
		temp_def.action_library = null
		temp_def.action_library_path = "res://data/actions/missing_actions.tres"
		temp_runtime.configure(temp_controller)
		var missing_snapshot := temp_runtime.get_status_snapshot()
		_check(not bool(missing_snapshot.get("library_valid", true)) and not String(missing_snapshot.get("library_error", "")).is_empty() and temp_runtime.get_available_action_ids().is_empty(), "missing library marks runtime invalid with an explanation")
		var missing_result := temp_runtime.submit(&"combo_test", {}, &"test")
		_expect(missing_result, CharacterCommandResult.Status.UNSUPPORTED, &"action_library_unavailable", "missing action library rejects requests as unsupported")
		_check(missing_result.message.contains("custom_action_tester") and String(missing_result.context.get("path", "")) == "res://data/actions/missing_actions.tres" and String((temp_runtime.describe() as Dictionary).get("library_path", "")) == "res://data/actions/missing_actions.tres", "missing library explanation names character and path")
		playground.remove_child(temp_controller)
		temp_controller.free()

	# History is bounded and old instances are evicted deterministically.
	await _reset_player()
	await _wait_physics(4)
	var batch := CharacterActionRuntime.MAX_HISTORY + 6
	for i in batch:
		_expect(runtime.submit(StringName("not_an_action_%d" % i), {}, &"test"), CharacterCommandResult.Status.UNSUPPORTED, &"unknown_action", "history probe %d rejects unknown action" % i)
	var history := runtime.get_history()
	var last_probe := runtime.get_last_instance()
	_check(history.size() == CharacterActionRuntime.MAX_HISTORY and CharacterActionRuntime.MAX_HISTORY == 24, "runtime history caps at 24 instances")
	_check(last_probe != null and last_probe.request.action_id == StringName("not_an_action_%d" % (batch - 1)) and history[history.size() - 1] == last_probe, "most recent instance remains at history tail")
	_check(history[0].request.action_id == StringName("not_an_action_%d" % (batch - CharacterActionRuntime.MAX_HISTORY)), "oldest retained instance matches sliding window")
	_check(runtime.get_instance(history[0].request.request_id) == history[0] and runtime.get_instance(last_probe.request.request_id) == last_probe and runtime.get_instance(last_probe.request.request_id - CharacterActionRuntime.MAX_HISTORY) == null, "evicted request ids are no longer retrievable")
	await _reset_player()
	ui.call("_show_tab", &"movement")
	await _wait_process(3)
	_section_done()

func _test_jump_animation() -> void:
	_section("Jump anticipation, airborne progression, landing absorption and gait coordination")
	# --- Pure deterministic pose layer ---
	var anim := CharacterJumpAnimator.new()
	_check(not anim.is_active() and anim.get_phase_name() == "inactive", "Jump animator starts inactive")
	var empty_frame := anim.build_pose_frame()
	_check((empty_frame.get("rotations", {}) as Dictionary).is_empty(), "Inactive jump animator emits no procedural rotations")

	var launch_speed := sqrt(2.0 * 20.0 * 0.72)
	var jump_height := 0.72
	var dt := 1.0 / 60.0
	anim.notify_jump(launch_speed, jump_height, 0.0, &"stationary", true)
	_check(anim.is_active() and anim.get_phase() == CharacterJumpAnimator.Phase.ANTICIPATION and anim.get_jump_gait() == &"stationary", "notify_jump enters anticipation immediately for a stationary jump")
	var anticipation_frame := anim.build_pose_frame()
	var anticipation_channels: Dictionary = anticipation_frame.get("channels", {}) as Dictionary
	_check(float(anticipation_channels.get("l_knee", 0.0)) >= 25.0 and float(anticipation_channels.get("r_knee", 0.0)) >= 25.0 and float(anticipation_channels.get("l_thigh", 0.0)) <= -10.0, "Anticipation flexes both knees and hips in a readable preparation crouch")
	_check(float(anticipation_channels.get("l_arm", 0.0)) > 5.0 and float(anticipation_channels.get("r_arm", 0.0)) > 5.0 and float(anticipation_channels.get("torso_pitch", 0.0)) > 2.0, "Anticipation coordinates arm swing-back and gentle torso lean")
	_check(anim.get_flight_estimate() > 0.45 and anim.get_apex_estimate() > 0.20 and anim.get_lead_is_left(), "Jump timing estimate derives from launch speed/height and preserves lead leg")

	var phase_order: Array[String] = []
	var frames_by_phase: Dictionary = {}
	var vy := launch_speed
	for i in 30:
		vy -= 20.0 * dt
		anim.update(dt, false, vy, &"stationary")
		var phase_name := anim.get_phase_name()
		if not phase_order.has(phase_name):
			phase_order.append(phase_name)
		# Keep the last frame of each phase: phase transitions are blended across
		# neighboring pose tables, so the last sample shows the settled pose.
		frames_by_phase[phase_name] = anim.build_pose_frame()
	_check(phase_order == ["anticipation", "takeoff", "ascent", "apex", "descent"], "Stationary jump progresses anticipation -> takeoff -> ascent -> apex -> descent (observed %s)" % str(phase_order))
	var takeoff_channels: Dictionary = (frames_by_phase.get("takeoff", {}) as Dictionary).get("channels", {}) as Dictionary
	var apex_channels: Dictionary = (frames_by_phase.get("apex", {}) as Dictionary).get("channels", {}) as Dictionary
	var descent_channels: Dictionary = (frames_by_phase.get("descent", {}) as Dictionary).get("channels", {}) as Dictionary
	_check(float(takeoff_channels.get("l_knee", 99.0)) <= 15.0 and float(takeoff_channels.get("r_knee", 99.0)) <= 15.0, "Takeoff extends the legs after anticipation")
	_check(float(takeoff_channels.get("l_arm", 0.0)) <= -70.0 and float(takeoff_channels.get("r_arm", 0.0)) <= -70.0 and float(takeoff_channels.get("l_foot", 0.0)) > 8.0, "Takeoff swings both arms upward and pushes through the ankles")
	_check(float(apex_channels.get("l_knee", 0.0)) >= 45.0 and float(apex_channels.get("l_thigh", 0.0)) <= -25.0 and float(apex_channels.get("l_arm_out", 0.0)) >= 20.0, "Apex tucks the lead leg with arms out for balance")
	_check(float(descent_channels.get("l_knee", 0.0)) < float(apex_channels.get("l_knee", 0.0)) and float(descent_channels.get("l_knee", 0.0)) >= 15.0 and float(descent_channels.get("l_foot", 0.0)) < 0.0, "Descent closes the tuck and dorsiflexes feet to prepare for landing")
	_check(float(descent_channels.get("torso_pitch", 0.0)) > float(takeoff_channels.get("torso_pitch", 0.0)), "Descent adds more forward torso preparation than takeoff")
	for phase_key in ["takeoff", "ascent", "apex", "descent"]:
		var frame: Dictionary = frames_by_phase.get(phase_key, {}) as Dictionary
		var rotations: Dictionary = frame.get("rotations", {}) as Dictionary
		_check(rotations.has(&"thigh_left") and rotations.has(&"shin_left") and rotations.has(&"upper_arm_left") and rotations.has(&"ribcage") and float(frame.get("weight", 0.0)) > 0.2, "Phase '%s' emits mapped procedural rotations with blended weight" % phase_key)

	# Landing: continuous contact, flexion/absorption peak, then recovery to neutral.
	var pre_landing := anim.build_pose_frame()
	anim.notify_landed(8.5, &"hard")
	_check(anim.is_active() and anim.is_landing() and anim.get_phase() == CharacterJumpAnimator.Phase.LANDING and anim.get_landing_kind() == &"hard" and anim.get_landing_intensity() >= 0.8, "Hard landing enters landing state with amplified intensity")
	var landing_start := anim.build_pose_frame()
	var landing_start_channels: Dictionary = landing_start.get("channels", {}) as Dictionary
	var pre_channels: Dictionary = pre_landing.get("channels", {}) as Dictionary
	_check_close(float(landing_start_channels.get("l_knee", 0.0)), float(pre_channels.get("l_knee", 0.0)), 2.5, "Landing entry preserves continuous knee pose from descent (no snap)")
	var start_knee := float(landing_start_channels.get("l_knee", 0.0))
	var max_knee := start_knee
	var max_torso := float(landing_start_channels.get("torso_pitch", 0.0))
	var landing_elbow_at_contact := float(landing_start_channels.get("l_elbow", 0.0))
	var max_landing_elbow := landing_elbow_at_contact
	var landing_phase_order: Array[String] = []
	var last_landing_channels: Dictionary = {}
	for i in 80:
		anim.update(dt, true, 0.0, &"stationary")
		if not anim.is_active():
			break
		var phase_name := anim.get_phase_name()
		if not landing_phase_order.has(phase_name):
			landing_phase_order.append(phase_name)
		var frame := anim.build_pose_frame()
		var channels: Dictionary = frame.get("channels", {}) as Dictionary
		last_landing_channels = channels
		max_knee = maxf(max_knee, float(channels.get("l_knee", 0.0)))
		max_torso = maxf(max_torso, float(channels.get("torso_pitch", 0.0)))
		max_landing_elbow = minf(max_landing_elbow, float(channels.get("l_elbow", 0.0)))
	_check(landing_phase_order == ["landing", "recovery"], "Landing plays flexion/absorption then recovery before finishing (observed %s)" % str(landing_phase_order))
	_check(max_knee >= start_knee + 18.0 and max_torso >= 8.0, "Landing deepens knee flexion and torso lean to absorb hard impact")
	_check(max_landing_elbow <= landing_elbow_at_contact - 8.0, "Landing coordinates elbow flexion with leg absorption")
	_check(not last_landing_channels.is_empty() and float(last_landing_channels.get("l_knee", 99.0)) < start_knee * 0.5 and float(last_landing_channels.get("torso_pitch", 99.0)) < max_torso * 0.5, "Landing recovery blends back toward neutral before ending")
	_check(not anim.is_active() and anim.get_phase_name() == "inactive" and (anim.build_pose_frame().get("rotations", {}) as Dictionary).is_empty(), "Jump animator returns to inactive neutral after recovery")

	var soft_anim := CharacterJumpAnimator.new()
	soft_anim.notify_landed(1.0, &"soft")
	var hard_anim := CharacterJumpAnimator.new()
	hard_anim.notify_landed(8.5, &"hard")
	_check(soft_anim.get_landing_intensity() < hard_anim.get_landing_intensity() and float(soft_anim.get_diagnostics().get("landing_total", 0.0)) < float(hard_anim.get_diagnostics().get("landing_total", 0.0)), "Soft landings use lighter, shorter recovery than hard landings")
	var capped_anim := CharacterJumpAnimator.new()
	capped_anim.notify_landed(8.5, &"hard", -1.0, &"", 0.15)
	_check(float(capped_anim.get_diagnostics().get("landing_total", 1.0)) <= 0.1501, "Authored landing clip length caps procedural landing recovery")

	# Gait-specific jump poses: stationary, walk, run and sprint stay distinct.
	var gait_expectations: Array[Dictionary] = [
		{"gait": &"stationary", "speed": 0.0, "min_r_knee": 25.0, "max_r_knee": 35.0},
		{"gait": &"walk", "speed": 1.2, "min_r_knee": 38.0, "max_r_knee": 48.0},
		{"gait": &"run", "speed": 3.2, "min_r_knee": 80.0, "max_r_knee": 95.0},
		{"gait": &"sprint", "speed": 4.8, "min_r_knee": 94.0, "max_r_knee": 110.0},
	]
	var apex_r_knees: Array[float] = []
	var apex_torso_pitches: Array[float] = []
	var gait_animator := CharacterJumpAnimator.new()
	for spec in gait_expectations:
		var gait: StringName = spec["gait"] as StringName
		var speed := float(spec["speed"])
		gait_animator.notify_jump(launch_speed, jump_height, speed, gait, true)
		_check(gait_animator.get_jump_gait() == gait, "Jump gait '%s' is classified and stored" % String(gait))
		var gait_vy := launch_speed
		for i in 16:
			gait_vy -= 20.0 * dt
			gait_animator.update(dt, false, gait_vy, gait)
		var gait_frame := gait_animator.build_pose_frame()
		var gait_channels: Dictionary = gait_frame.get("channels", {}) as Dictionary
		var r_knee := float(gait_channels.get("r_knee", 0.0))
		apex_r_knees.append(r_knee)
		apex_torso_pitches.append(float(gait_channels.get("torso_pitch", 0.0)))
		_check(r_knee >= float(spec["min_r_knee"]) and r_knee <= float(spec["max_r_knee"]), "Gait '%s' apex pose matches its authored trailing-leg flexion" % String(gait))
	_check(apex_r_knees[0] < apex_r_knees[1] and apex_r_knees[1] < apex_r_knees[2] and apex_r_knees[2] < apex_r_knees[3], "Stationary/walk/run/sprint jumps intensify leg tuck progressively")
	_check(apex_torso_pitches[0] < apex_torso_pitches[1] and apex_torso_pitches[1] < apex_torso_pitches[2] and apex_torso_pitches[2] < apex_torso_pitches[3], "Stationary/walk/run/sprint jumps lean progressively with speed")
	_check(CharacterJumpAnimator.normalize_gait(&"walk", 0.0) == &"stationary" and CharacterJumpAnimator.normalize_gait(&"run", 0.1) == &"stationary", "Near-zero-speed locomotion normalizes to a stationary jump")
	var left_lead := CharacterJumpAnimator.new()
	left_lead.notify_jump(launch_speed, jump_height, 3.2, &"run", true)
	var right_lead := CharacterJumpAnimator.new()
	right_lead.notify_jump(launch_speed, jump_height, 3.2, &"run", false)
	var mirror_vy := launch_speed
	for i in 16:
		mirror_vy -= 20.0 * dt
		left_lead.update(dt, false, mirror_vy, &"run")
		right_lead.update(dt, false, mirror_vy, &"run")
	var left_channels: Dictionary = left_lead.build_pose_frame().get("channels", {}) as Dictionary
	var right_channels: Dictionary = right_lead.build_pose_frame().get("channels", {}) as Dictionary
	_check_close(float(left_channels.get("l_thigh", 0.0)), float(right_channels.get("r_thigh", 0.0)), 0.01, "Right-lead jump mirrors left-lead thigh angles")
	_check_close(float(left_channels.get("l_knee", 0.0)), float(right_channels.get("r_knee", 0.0)), 0.01, "Right-lead jump mirrors left-lead knee angles")
	_check(not right_lead.get_lead_is_left() and float(left_channels.get("l_thigh", 0.0)) != float(left_channels.get("r_thigh", 0.0)), "Lead-leg selection visibly swaps asymmetry")
	var fall_animator := CharacterJumpAnimator.new()
	fall_animator.notify_fall(-7.0, 1.5, &"walk", true)
	fall_animator.update(dt, false, -7.0, &"walk")
	var fall_frame := fall_animator.build_pose_frame()
	var fall_channels: Dictionary = fall_frame.get("channels", {}) as Dictionary
	_check(bool(fall_frame.get("fall_only", false)) and fall_animator.get_phase_name() == "descent" and float(fall_channels.get("l_foot", 1.0)) < 0.0, "Ledge/fall entry starts directly in descent preparation with feet ready")

	# --- Live Rosalie jump: procedural fallback drives the real rig ---
	await _reset_player()
	player.Stop()
	rig.ResetPose()
	await _wait_physics(4)
	var live_loco := player.get_locomotion()
	var live_rig := player.get_model_pivot()
	_check(live_loco != null and live_rig != null and player.is_on_floor(), "Rosalie is grounded and ready for live jump validation")
	_expect(player.Jump(), CharacterCommandResult.Status.ACCEPTED, &"jumped", "Rosalie accepts a stationary jump")
	var immediate_diag := live_loco.get_jump_diagnostics()
	_check(bool(immediate_diag.get("active", false)) and String(immediate_diag.get("phase", "")) == "anticipation" and String(immediate_diag.get("jump_gait", "")) == "stationary", "Jump command starts anticipation immediately on the same tick")
	_check(is_equal_approx(float(immediate_diag.get("overlay_scale", 0.0)), 1.0), "Rosalie procedural jump overlay uses full amplitude without authored air clips")
	var live_phases: Array[String] = []
	var saw_idle_airborne := false
	var saw_live_overlay := false
	var saw_air_clip := false
	for i in 150:
		await physics_frame
		var diag := live_loco.get_jump_diagnostics()
		var phase_name := String(diag.get("phase", ""))
		if not live_phases.has(phase_name):
			live_phases.append(phase_name)
		if live_loco.get_state_name() == "AIR":
			if live_loco.get_current_animation() == &"Idle":
				saw_idle_airborne = true
			if live_loco.get_current_animation() == &"Jump":
				saw_air_clip = true
			var bones := live_rig.GetProceduralJumpPoseBones()
			if not bones.is_empty():
				saw_live_overlay = true
		if phase_name == "inactive" and i > 4:
			break
	_check(live_phases == ["anticipation", "takeoff", "ascent", "apex", "descent", "landing", "recovery", "inactive"], "Rosalie live jump traverses every lifecycle phase (observed %s)" % str(live_phases))
	_check(saw_idle_airborne and not saw_air_clip, "Rosalie keeps its Idle fallback clip while airborne and adds procedural jump pose")
	_check(saw_live_overlay and live_rig.GetProceduralJumpPoseBones().is_empty(), "Procedural jump rotations are applied during flight and cleared after recovery")
	await _wait_physics(4)
	_check(player.is_on_floor() and live_loco.get_state_name() == "IDLE" and live_loco.get_current_animation() == &"Idle", "Rosalie recovers to grounded Idle after jumping")
	_check(live_rig.GetJointViolations().is_empty() and live_rig.GetTotalClampCount() == 0, "Stationary procedural jump stays clean under Rosalie anatomical guardrails")

	# --- Live running jump: gait classification, continuation and detached-foot safety ---
	await _reset_player()
	rig.ResetPose()
	await _wait_physics(4)
	_expect(player.MoveWithGait(Vector3(1, 0, 0), &"run", 1.0), CharacterCommandResult.Status.ACCEPTED, &"move", "Rosalie starts a run before jumping")
	var reached_run_speed := await _wait_until(func() -> bool: return player.get_horizontal_speed() > default_config.walk_speed * 1.5 and live_loco.get_state_name() == "MOVE", 100)
	_check(reached_run_speed, "Rosalie reaches running speed and MOVE state")
	await _wait_physics(4)
	_expect(player.Jump(), CharacterCommandResult.Status.ACCEPTED, &"jumped", "Rosalie accepts a running jump")
	var run_diag := live_loco.get_jump_diagnostics()
	_check(String(run_diag.get("jump_gait", "")) == "run", "Live running jump classifies as run gait")
	var run_phases: Array[String] = []
	for i in 160:
		await physics_frame
		var diag := live_loco.get_jump_diagnostics()
		var phase_name := String(diag.get("phase", ""))
		if not run_phases.has(phase_name):
			run_phases.append(phase_name)
		if phase_name == "inactive" and i > 4:
			break
	_check(run_phases.has("takeoff") and run_phases.has("apex") and run_phases.has("landing") and run_phases.has("recovery"), "Running jump uses coordinated takeoff/apex/landing/recovery poses")
	_check(live_loco.get_state_name() == "MOVE" and live_loco.get_current_animation() == &"Walk", "Rosalie running jump resumes the Walk-based run cycle after landing")
	_check(live_rig.GetJointViolations().is_empty() and live_rig.GetTotalClampCount() == 0, "Running/landing procedural jump passes Rosalie guardrails including detached IK foot controls (violations=%s clamps=%d)" % [str(live_rig.GetJointViolations()), live_rig.GetTotalClampCount()])
	player.Stop()
	await _wait_physics(8)
	rig.ResetPose()
	await _wait_physics(4)
	_section_done()


func _test_selector_and_mobile_ux() -> void:
	_section("Mobile character selector, live switching, customization refresh and compact landscape UX")
	await _reset_player()
	app.ResetAppearance()
	ui.call("_set_ui_visible", true)
	if ui.is_panel_collapsed():
		_press_ui("ButtonExpandPanel", "expand panel before selector tests")
	await _wait_process(3)
	var builtin_switcher := playground.get_character_switcher()
	var builtin_scout := playground.get_scout_character()
	_check(builtin_switcher != null, "Playground owns a built-in character switcher")
	if builtin_switcher == null or builtin_scout == null:
		_section_done()
		return
	_check(builtin_switcher.get_character_ids() == ["rosalie_blackwood", "scout_mannequin"], "Built-in switcher registers Rosalie and Scout")
	_check(builtin_switcher.get_active_character() == player and playground.get_player() == player, "Rosalie is the initial active character")
	_check(builtin_scout.name == &"ScoutCharacter" and not builtin_scout.visible and builtin_scout.process_mode == Node.PROCESS_MODE_DISABLED and builtin_scout.collision_layer == 0, "Built-in Scout starts hidden, disabled and non-colliding")

	var selector := ui.get_root().get_node_or_null("CharacterSelectorBar") as CharacterSelectorBar
	_check(selector != null and selector.get_bound_switcher() == builtin_switcher, "Visible CharacterSelectorBar binds to the built-in switcher")
	if selector == null:
		_section_done()
		return
	var selector_buttons := selector.get_selector_buttons()
	var rosalie_button := selector.get_character_button("rosalie_blackwood")
	var scout_button := selector.get_character_button("scout_mannequin")
	_check(selector_buttons.size() == 2 and rosalie_button != null and scout_button != null, "Selector exposes Rosalie and Scout buttons by character id")
	_check(rosalie_button != null and rosalie_button.tooltip_text.contains("Rosalie") and scout_button != null and scout_button.tooltip_text.contains("Scout"), "Selector buttons carry character names and tooltips")
	_check(rosalie_button != null and rosalie_button.icon != null and scout_button != null and scout_button.icon != null, "Selector buttons include generated portrait preview badges")
	_check(rosalie_button != null and rosalie_button.text.begins_with("●") and rosalie_button.button_pressed and scout_button != null and not scout_button.button_pressed, "Selector clearly marks the active Rosalie button")
	_check(rosalie_button != null and rosalie_button.custom_minimum_size.y >= 48.0 and scout_button != null and scout_button.custom_minimum_size.y >= 48.0, "Selector buttons keep at least 48dp touch height")
	_check(rosalie_button != null and rosalie_button.text.contains("Rosalie") and scout_button != null and scout_button.text.contains("Scout"), "Selector buttons show readable character names")

	var selector_rect := selector.get_global_rect()
	var panel_rect := ui.get_panel().get_global_rect()
	var top_bar_control := _ui_find("TopBar") as Control
	var top_bar_rect := top_bar_control.get_global_rect() if top_bar_control != null else Rect2()
	var viewport_rect := root.get_visible_rect()
	_check(viewport_rect.encloses(selector_rect) and selector_rect.position.y >= top_bar_rect.end.y - 0.5, "Selector sits inside the viewport directly below the top bar")
	_check(not selector_rect.intersects(panel_rect), "Selector and controls panel do not overlap")
	_check(ui.is_screen_point_blocked(selector_rect.get_center()), "Visible selector blocks gameplay touches over its area")
	_check(not ui.is_screen_point_blocked(touch.get_joystick_center()) and not ui.is_screen_point_blocked(touch.get_button_center(&"jump")), "Selector layout leaves joystick and jump controls accessible")

	# Static responsive/compact layout matrix, including a 640x360 landscape phone.
	var portrait_screen := Vector2(360.0, 640.0)
	var portrait_layout := CharacterPlaygroundUI.compute_layout(portrait_screen, Rect2(Vector2.ZERO, portrait_screen), CharacterTouchControls.compute_layout(portrait_screen, Rect2(Vector2.ZERO, portrait_screen)))
	var portrait_top: Rect2 = portrait_layout.get("top_bar", Rect2()) as Rect2
	var portrait_selector: Rect2 = portrait_layout.get("selector", Rect2()) as Rect2
	var portrait_panel: Rect2 = portrait_layout.get("panel", Rect2()) as Rect2
	_check(portrait_selector.size.x >= 300.0 and portrait_selector.position.y >= portrait_top.end.y and portrait_selector.end.x <= portrait_screen.x - 8.0, "Portrait selector spans a safe-area row below the top bar")
	_check(portrait_panel.position.y >= portrait_selector.end.y + 4.0 and portrait_panel.size.x >= 300.0 and portrait_panel.end.x <= portrait_screen.x - 8.0, "Portrait controls panel moves below the selector without losing usable width")
	var small_screen := Vector2(640.0, 360.0)
	var small_touch := CharacterTouchControls.compute_layout(small_screen, Rect2(Vector2.ZERO, small_screen))
	var small_layout := CharacterPlaygroundUI.compute_layout(small_screen, Rect2(Vector2.ZERO, small_screen), small_touch)
	var small_top: Rect2 = small_layout.get("top_bar", Rect2()) as Rect2
	var small_selector: Rect2 = small_layout.get("selector", Rect2()) as Rect2
	var small_panel: Rect2 = small_layout.get("panel", Rect2()) as Rect2
	var small_inspect: Rect2 = small_layout.get("inspection_bar", Rect2()) as Rect2
	var small_jump_center: Vector2 = small_touch.get("jump_center", Vector2.ZERO) as Vector2
	var small_button_radius := float(small_touch.get("button_radius", 0.0))
	_check(bool(small_layout.get("compact_landscape", false)) and small_top.size.y <= 54.0, "640x360 landscape activates compact mode with a slimmer top bar")
	_check(small_selector.size.x >= 260.0 and small_selector.end.x <= small_panel.position.x - 4.0 and small_selector.size.y >= 60.0, "Small-landscape selector sits beside, not over, the controls panel")
	_check(not small_selector.intersects(small_panel) and not small_panel.intersects(small_top) and Rect2(Vector2.ZERO, small_screen).encloses(small_top) and Rect2(Vector2.ZERO, small_screen).encloses(small_selector) and Rect2(Vector2.ZERO, small_screen).encloses(small_panel), "Small-landscape HUD rects stay inside the screen and non-overlapping")
	_check(small_panel.size.x <= small_screen.x * 0.45 + 0.1 and small_panel.size.x >= 250.0, "Small-landscape panel is capped near 44% width so the character stays visible")
	_check(small_panel.end.y <= small_jump_center.y - small_button_radius - 8.0 and small_panel.size.y >= 120.0, "Small-landscape panel height avoids the jump touch button while keeping a usable drawer")
	var compact_scroll_estimate := small_panel.size.y - 12.0 - 48.0 - 6.0
	_check(compact_scroll_estimate >= 60.0, "Small-landscape panel reserves at least 60px of scrollable content after compact category navigation")
	_check(small_inspect.size.x <= 320.0 and small_inspect.size.y <= 56.0, "Small-landscape inspection bar uses compact dimensions")
	_check(not bool(small_layout.get("top_title_visible", true)), "Small-landscape hides the wide title to preserve room")
	var safe_small := Rect2(24.0, 0.0, 592.0, 360.0)
	var safe_small_layout := CharacterPlaygroundUI.compute_layout(small_screen, safe_small, CharacterTouchControls.compute_layout(small_screen, safe_small))
	var safe_small_selector: Rect2 = safe_small_layout.get("selector", Rect2()) as Rect2
	var safe_small_panel: Rect2 = safe_small_layout.get("panel", Rect2()) as Rect2
	_check(safe_small.encloses(safe_small_selector) and safe_small.encloses(safe_small_panel) and not safe_small_selector.intersects(safe_small_panel), "Small-landscape selector/panel remain inside notched safe area without overlap")
	var wide_screen := Vector2(1280.0, 720.0)
	var wide_layout := CharacterPlaygroundUI.compute_layout(wide_screen, Rect2(Vector2.ZERO, wide_screen), CharacterTouchControls.compute_layout(wide_screen, Rect2(Vector2.ZERO, wide_screen)))
	var wide_selector: Rect2 = wide_layout.get("selector", Rect2()) as Rect2
	var wide_panel: Rect2 = wide_layout.get("panel", Rect2()) as Rect2
	_check(not bool(wide_layout.get("compact_landscape", true)) and not wide_selector.intersects(wide_panel) and wide_selector.position.x < wide_panel.position.x, "Wide landscape places selector to the left of the drawer")

	# Compact UI mode: category navigation and compact close/expand controls.
	ui.call("_set_compact_landscape", true)
	await _wait_process(1)
	var compact_row := _ui_find("CompactCategoryRow") as HBoxContainer
	var category_option := _ui_find("CategoryOption") as OptionButton
	var compact_close := _ui_find("ButtonCollapsePanelCompact") as Button
	var tab_flow := _ui_find("TabButtons") as GridContainer
	var result_banner := _ui_find("ResultBanner") as Label
	_check(compact_row != null and compact_row.visible and category_option != null and category_option.item_count == CharacterPlaygroundUI.TAB_IDS.size(), "Compact mode shows a category dropdown containing all eight tabs")
	_check(category_option != null and category_option.custom_minimum_size.y >= 48.0 and compact_close != null and compact_close.custom_minimum_size.y >= 48.0, "Compact category and close controls meet 48dp touch targets")
	_check(tab_flow != null and not tab_flow.visible and result_banner != null and not result_banner.visible, "Compact mode hides the tab grid and result banner to preserve scroll room")
	_check(ui.get_panel().get_theme_stylebox("panel").content_margin_top <= 8.0 and (_ui_find("TopBar") as Control).get_theme_stylebox("panel").content_margin_top <= 4.0, "Compact mode tightens panel/top-bar padding")
	_check(selector.get_character_button("rosalie_blackwood").custom_minimum_size.y >= 48.0 and selector.get_character_button("rosalie_blackwood").custom_minimum_size.x <= 148.0, "Compact selector buttons stay 48dp tall with slimmer width")
	if category_option != null:
		var camera_tab_index := CharacterPlaygroundUI.TAB_IDS.find(&"camera")
		category_option.select(camera_tab_index)
		category_option.item_selected.emit(camera_tab_index)
		await _wait_process(2)
		_check(ui.get_active_tab() == &"camera", "Selecting a compact category activates its tab content")
	if compact_close != null:
		compact_close.emit_signal("pressed")
		await _wait_process(1)
		_check(ui.is_panel_collapsed() and selector.visible, "Compact close button collapses the panel while keeping the selector available")
		_press_ui("ButtonExpandPanel", "reopen panel after compact close")
		await _wait_process(1)
		_check(not ui.is_panel_collapsed() and ui.get_panel().visible, "Compact panel reopens from Open Controls")
	ui.call("_set_compact_landscape", false)
	ui.call("_show_tab", &"customize")
	await _wait_process(2)
	var restored_tabs := _ui_find("TabButtons") as GridContainer
	var restored_banner := _ui_find("ResultBanner") as Label
	var restored_compact_row := _ui_find("CompactCategoryRow") as HBoxContainer
	_check(restored_tabs != null and restored_tabs.visible and restored_banner != null and restored_banner.visible, "Leaving compact mode restores tab grid and result banner")
	_check(restored_compact_row != null and not restored_compact_row.visible, "Leaving compact mode hides the compact category row")

	# Swipe across the selector must scroll/ignore, never switch or orbit.
	var pre_swipe_active := builtin_switcher.get_active_character()
	var pre_swipe_pos := player.global_position
	var pre_swipe_yaw := cam.GetYawDegrees()
	var swipe_start := selector_rect.position + Vector2(selector_rect.size.x * 0.72, selector_rect.size.y * 0.5)
	await _ui_drag_touch(swipe_start, 31, Vector2(-16, 0), 5)
	_check(builtin_switcher.get_active_character() == pre_swipe_active and selector.get_active_character_id() == "rosalie_blackwood", "Horizontal swipe across selector does not trigger character switching")
	_check(player.global_position.distance_to(pre_swipe_pos) < 0.02 and is_equal_approx(cam.GetYawDegrees(), pre_swipe_yaw) and not touch.get_camera_touch_indices().has(31), "Selector swipe does not leak into camera orbit or player motion")
	_check(is_instance_valid(selector) and ui.get_root().get_node_or_null("CharacterSelectorBar") == selector, "Ignored selector swipe does not rebuild the UI")

	# Modify Rosalie customization, remember transform, then switch via button.
	_set_ui_slider("BodyParam_height", 1.08, "height before switch")
	await _guard_frames(1)
	var custom_slider := _ui_find("BodyParam_height") as HSlider
	_check(custom_slider != null and is_equal_approx(float(custom_slider.value), 1.08) and is_equal_approx(float(app.get_body_parameters().get("height", 1.0)), 1.08), "Customization slider reflects modified Rosalie body height before switching")
	player.TeleportTo(Vector3(1.25, 0.05, -2.5), 37.0)
	player.Stop()
	await _wait_physics(8)
	var switch_pos := player.global_position
	var switch_yaw := player.get_facing_yaw_degrees()
	_check(player.is_on_floor() and absf(wrapf(switch_yaw, -180.0, 180.0) - 37.0) < 1.0, "Rosalie settles at the chosen pre-switch transform")
	var old_root := ui.get_root()
	var old_root_id := old_root.get_instance_id()
	var rosalie_camera := player.get_camera_rig().GetCamera()
	_check(rosalie_button != null, "Rosalie selector button exists before switching")
	if rosalie_button == null or scout_button == null:
		_section_done()
		return
	scout_button.emit_signal("pressed")
	await _wait_process(3)
	await _wait_physics(5)
	_check(builtin_switcher.get_active_character() == builtin_scout and playground.get_player() == builtin_scout, "Pressing Scout button switches the active stack without restart")
	_check(ui.get_root() != old_root and ui.get_root().get_instance_id() != old_root_id and is_instance_valid(ui.get_root()), "Switching rebuilds the UI root in place without reloading the scene")
	_check(not player.visible and player.process_mode == Node.PROCESS_MODE_DISABLED and player.collision_layer == 0 and not driver.enabled and not touch.enabled, "Inactive Rosalie stack is hidden, disabled and non-colliding after switching")
	var scout_driver := builtin_scout.get_node_or_null("InputDriver") as CharacterInputDriver
	var scout_touch := builtin_scout.get_node_or_null("TouchLayer/TouchControls") as CharacterTouchControls
	var scout_camera := builtin_scout.get_camera_rig().GetCamera()
	_check(builtin_scout.visible and builtin_scout.process_mode != Node.PROCESS_MODE_DISABLED and builtin_scout.collision_layer != 0 and scout_driver != null and scout_driver.enabled, "Active Scout stack is visible, colliding and receives input")
	_check(scout_touch != null and scout_touch.enabled and scout_touch.visible and scout_camera != null and scout_camera.current and rosalie_camera != null and not rosalie_camera.current, "Active Scout touch layer and camera take over cleanly from Rosalie")
	var scout_pos := builtin_scout.global_position
	var scout_yaw := builtin_scout.get_facing_yaw_degrees()
	_check(absf(scout_pos.x - switch_pos.x) < 0.08 and absf(scout_pos.z - switch_pos.z) < 0.08, "Switching preserves horizontal world position")
	_check(absf(wrapf(scout_yaw - switch_yaw, -180.0, 180.0)) < 1.0, "Switching preserves logical facing yaw")
	_check(builtin_scout.is_on_floor(), "Switched Scout settles onto the floor at the preserved location")

	var rebuilt_selector := ui.get_root().get_node_or_null("CharacterSelectorBar") as CharacterSelectorBar
	var rebuilt_rosalie_button := rebuilt_selector.get_character_button("rosalie_blackwood") if rebuilt_selector != null else null
	var rebuilt_scout_button := rebuilt_selector.get_character_button("scout_mannequin") if rebuilt_selector != null else null
	_check(rebuilt_selector != null and rebuilt_selector.get_active_character_id() == "scout_mannequin", "Rebuilt selector reports Scout as active")
	_check(rebuilt_scout_button != null and rebuilt_scout_button.button_pressed and rebuilt_scout_button.text.begins_with("●") and rebuilt_rosalie_button != null and not rebuilt_rosalie_button.button_pressed, "Rebuilt selector button highlights Scout and clears Rosalie highlight")
	_check(ui.get_active_tab() == &"customize", "Active customization tab survives character switching")
	var scout_summary := ui.get_root().find_child("CustomizeSummary", true, false) as Label
	_check(scout_summary != null and scout_summary.text.contains("Scout") and ui.get_root().find_child("CustomizeUnavailable", true, false) != null, "Customization panel refreshes to explain Scout has no authored appearance controls")
	_check(ui.get_root().find_child("ButtonPreset_default", true, false) == null and ui.get_root().find_child("BodyParam_height", true, false) == null, "Stale Rosalie appearance controls are removed while Scout is active")
	_check(ui.is_screen_point_blocked(rebuilt_selector.get_global_rect().get_center()) if rebuilt_selector != null else false, "Rebuilt selector blocks gameplay touches in its new layout")

	# Scout authored-clip jump through the built-in switched stack.
	var scout_loco := builtin_scout.get_locomotion()
	var scout_rig := builtin_scout.get_model_pivot()
	scout_rig.ResetPose()
	builtin_scout.Stop()
	await _wait_physics(4)
	_check(scout_loco.has_authored_jump_clip(), "Switched Scout exposes its authored jump clip")
	_expect(builtin_scout.Jump(), CharacterCommandResult.Status.ACCEPTED, &"jumped", "Switched Scout accepts a jump")
	var scout_jump_start := scout_loco.get_jump_diagnostics()
	_check(is_equal_approx(float(scout_jump_start.get("overlay_scale", 0.0)), 0.65), "Authored Scout jump reduces procedural overlay amplitude to 0.65")
	var scout_phases: Array[String] = []
	var scout_authored_air := false
	var scout_overlay_seen := false
	for i in 150:
		await physics_frame
		var diag := scout_loco.get_jump_diagnostics()
		var phase_name := String(diag.get("phase", ""))
		if not scout_phases.has(phase_name):
			scout_phases.append(phase_name)
		if scout_loco.get_state_name() == "AIR" and scout_loco.get_current_animation() == &"Scout_Jump":
			scout_authored_air = true
			if not scout_rig.GetProceduralJumpPoseBones().is_empty():
				scout_overlay_seen = true
		if phase_name == "inactive" and i > 4:
			break
	_check(scout_authored_air and scout_overlay_seen, "Scout airborne phase uses authored Scout_Jump plus scaled procedural overlay")
	_check(scout_phases.has("takeoff") and scout_phases.has("apex") and scout_phases.has("landing") and scout_phases.has("recovery") and scout_phases.has("inactive"), "Switched Scout jump follows full procedural lifecycle around authored clips")
	await _wait_physics(3)
	_check(scout_loco.get_current_animation() == &"Scout_Idle" and scout_rig.GetJointViolations().is_empty() and scout_rig.GetTotalClampCount() == 0, "Scout authored jump and landing transition return cleanly inside auto-axis guardrails")

	# Switch back to Rosalie: customization state and controls refresh.
	if rebuilt_selector != null:
		_expect(rebuilt_selector.select_character(player), CharacterCommandResult.Status.ACCEPTED, &"character_activated", "Selector switches back to Rosalie")
	await _wait_process(3)
	await _wait_physics(5)
	_check(builtin_switcher.get_active_character() == player and playground.get_player() == player, "Rosalie becomes active again without restarting")
	_check(player.visible and player.process_mode != Node.PROCESS_MODE_DISABLED and driver.enabled and touch.enabled and player.collision_layer != 0, "Reactivated Rosalie stack restores visibility, collision and input")
	_check(not builtin_scout.visible and builtin_scout.process_mode == Node.PROCESS_MODE_DISABLED and scout_driver != null and not scout_driver.enabled and not builtin_scout.get_camera_rig().GetCamera().current, "Scout stack deactivates again after switching back")
	_check(player.get_camera_rig().GetCamera().current and player.is_on_floor(), "Rosalie camera and grounded state restore on switch back")
	var back_pos := player.global_position
	var back_yaw := player.get_facing_yaw_degrees()
	_check(absf(back_pos.x - scout_pos.x) < 0.08 and absf(back_pos.z - scout_pos.z) < 0.08 and absf(wrapf(back_yaw - scout_yaw, -180.0, 180.0)) < 1.0, "Switching back preserves Scout's transferred position and facing")
	var final_selector := ui.get_root().get_node_or_null("CharacterSelectorBar") as CharacterSelectorBar
	_check(final_selector != null and final_selector.get_active_character_id() == "rosalie_blackwood" and final_selector.get_character_button("rosalie_blackwood") != null and final_selector.get_character_button("rosalie_blackwood").button_pressed, "Selector marks Rosalie active after switching back")
	var refreshed_summary := ui.get_root().find_child("CustomizeSummary", true, false) as Label
	var refreshed_slider := ui.get_root().find_child("BodyParam_height", true, false) as HSlider
	_check(refreshed_summary != null and refreshed_summary.text.contains("Look:") and refreshed_summary.text.contains("1.08") and ui.get_root().find_child("CustomizeUnavailable", true, false) == null, "Customization panel refreshes back to Rosalie appearance controls")
	_check(refreshed_slider != null and is_equal_approx(float(refreshed_slider.value), 1.08), "Rebuilt Rosalie customization control preserves the modified height value")
	_check(ui.get_root().find_child("ButtonPreset_default", true, false) != null and refreshed_slider.custom_minimum_size.y >= 48.0, "Rosalie presets and 48dp customization sliders return after switching back")
	_check(ui.get_active_tab() == &"customize", "Customization tab remains selected across round-trip switching")

	# Extensible registration: a new imported character appears automatically and unregisters cleanly.
	var scout_def := load("res://data/characters/scout_mannequin.tres") as CharacterDefinition
	var imported_def := scout_def.sanitized_copy()
	imported_def.character_id = &"imported_test"
	imported_def.display_name = "Imported Test"
	var imported := builtin_switcher.spawn_character(playground, load("res://scenes/player_character.tscn") as PackedScene, imported_def, world.get_spawn_position(), 0.0)
	_check(imported != null and builtin_switcher.get_character_ids().has("imported_test"), "Built-in switcher accepts a dynamically imported character definition")
	await _wait_process(2)
	var imported_button := final_selector.get_character_button("imported_test") if final_selector != null else null
	_check(imported_button != null and imported_button.icon != null and imported_button.text.contains("Imported") and not imported_button.button_pressed and imported_button.custom_minimum_size.y >= 48.0, "Selector automatically adds an inactive button with portrait badge for an imported character")
	_expect(builtin_switcher.unregister_character(imported), CharacterCommandResult.Status.ACCEPTED, &"character_unregistered", "Imported character unregisters from switcher")
	await _wait_process(1)
	_check(final_selector != null and final_selector.get_character_button("imported_test") == null and final_selector.get_selector_buttons().size() == 2, "Unregistered imported character disappears from selector")
	playground.remove_child(imported)
	imported.free()
	_check(builtin_switcher.get_active_character() == player, "Unregistering an inactive imported character leaves Rosalie active")

	app.ResetAppearance()
	await _guard_frames(1)
	ui.call("_show_tab", &"movement")
	await _reset_player()
	await _wait_process(2)
	_section_done()


func _test_cleanup_checks() -> void:
	_section("Cleanup, authored asset preservation and default state restoration")
	_restore_default_save()
	if _user_save_tracked:
		if _user_save_had_backup:
			_check(FileAccess.file_exists(AppearanceManager.DEFAULT_SAVE_PATH) and FileAccess.get_file_as_string(AppearanceManager.DEFAULT_SAVE_PATH) == _user_save_backup, "pre-existing default appearance save restored exactly")
		else:
			_check(not FileAccess.file_exists(AppearanceManager.DEFAULT_SAVE_PATH), "test-created default appearance save removed")
	for temp_path in ["user://test_foundation_appearance.json", "user://test_foundation_bad.json", "user://test_foundation_bad_schema.json", "user://test_foundation_visibility.json"]:
		_check(not FileAccess.file_exists(temp_path), "temporary save removed: %s" % temp_path)

	app.ResetAppearance()
	rig.SetFootPlacementEnabled(false)
	rig.SetSecondaryEnabled(true)
	rig.ResetPose()
	rig.ClearLookAt()
	perf.SetAccessoriesVisible(true)
	perf.SetTier(PerformanceManager.QualityTier.MEDIUM)
	playground.set_debug_overlay_enabled(false)
	ui.call("_set_ui_visible", true)
	touch.set_enabled(true)
	await _reset_player()
	await _guard_frames(2)

	_check(app.get_active_preset_id() == &"default" and String(app.get_state().get("id")) == "default", "appearance restored to default preset")
	_check(app.get_equipped(&"accessory") == &"none" and app.get_accessory_meshes().is_empty(), "accessory slot empty and generated accessory nodes cleared")
	_check(app.get_material_override_count(&"skin") == 0 and app.get_material_override_count(&"eyes") == 0 and app.get_material_override_count(&"hair") == 0, "all tint override material counts cleared")
	var reset_params := app.get_body_parameters()
	var params_default := true
	for pname in ["height", "limb_length", "body_width", "head_size"]:
		if not is_equal_approx(float(reset_params.get(pname, 0.0)), 1.0):
			params_default = false
	_check(params_default and app.get_morphs().is_empty() and is_equal_approx(app.get_last_leg_extension(), 0.0), "body parameters, morphs and leg offset restored to defaults")
	_check(rig.get_guards().size() == 2 and rig.GetDebugChains().is_empty() and rig.GetTotalClampCount() == 0, "pose chains cleared, guards restored, clamp counters reset")
	_check(rig.is_secondary_enabled() and not rig.is_foot_placement_enabled(), "secondary motion on and foot placement off after cleanup")
	_check(perf.get_tier() == PerformanceManager.QualityTier.MEDIUM and perf.are_accessories_visible(), "performance tier and visibility defaults restored")
	_check(not overlay.is_debug_enabled() and not playground.is_debug_overlay_enabled(), "debug overlay disabled after cleanup")
	_check(ui.is_ui_visible(), "UI visible after cleanup")
	_check(touch.enabled and not touch.is_joystick_active() and touch.get_camera_touch_indices().is_empty() and touch.get_button_touch_indices().is_empty(), "touch controls enabled and idle after cleanup")

	var cfg := player.movement_config
	_check(cfg != null and cfg.can_move and cfg.can_jump and cfg.can_dash and cfg.can_move_to and cfg.can_follow, "movement capability flags restored to defaults")
	_check(cfg != null and is_equal_approx(cfg.walk_speed, default_config.walk_speed) and is_equal_approx(cfg.run_speed, default_config.run_speed) and is_equal_approx(cfg.jump_height, default_config.jump_height) and is_equal_approx(cfg.dash_speed, default_config.dash_speed), "movement configuration restored to default instance")
	_check(player.global_position.is_finite() and player.global_position.distance_to(world.get_spawn_position()) < 0.35, "player respawned at finite default spawn")
	_check(player.is_on_floor() and player.get_horizontal_speed() < 0.1, "player settled idle on floor after cleanup")
	_check_close(cam.GetYawDegrees(), 0.0, 0.01, "camera reset to default yaw after cleanup")
	_check_close(cam.GetPitchDegrees(), 12.0, 0.01, "camera reset to default pitch after cleanup")
	_check_close(cam.GetTargetDistance(), 3.6, 0.01, "camera reset to default distance after cleanup")

	var visuals := rig.get_visuals()
	_check(visuals != null and visuals.scene_file_path == "res://scenes/rosalie_blackwood.tscn", "authored Rosalie scene still instanced intact")
	for skeleton_instance in rig.get_skeletons():
		_check(skeleton_instance.get_bone_count() == 141, "authored skeleton bone count preserved after cleanup")
	var hair_mesh := rig.get_primary_skeleton().get_node_or_null("Hair_Highpoly") as MeshInstance3D
	if _check(hair_mesh != null, "authored Hair_Highpoly node still present"):
		var hair_material := hair_mesh.mesh.surface_get_material(0) if hair_mesh.mesh != null else null
		_check(hair_material != null and hair_material.resource_path == "res://assets/Rosalie_Blackwood/materials/Hair_Material.tres", "authored hair material resource untouched by tints")
		var hair_active := hair_mesh.get_active_material(0) as ShaderMaterial
		_check(hair_active != null and hair_active.get_meta(&"render_fix", &"") == &"opaque_cell" and hair_active.get_shader_parameter("albedo_color") != null and (hair_active.get_shader_parameter("albedo_color") as Color).is_equal_approx(Color.WHITE), "cleanup keeps opaque no-ALPHA hair variant with neutral tint")
	var leftover_attachment := rig.get_primary_skeleton().find_child("AccessoryAttachment", true, false)
	if leftover_attachment == null:
		leftover_attachment = rig.get_secondary_skeleton().find_child("AccessoryAttachment", true, false) if rig.get_secondary_skeleton() != null else null
	_check(leftover_attachment == null, "no leftover generated accessory attachments on either skeleton")
	for action in [&"jump", &"dash", &"run", &"camera_reset", &"camera_preset_next", &"toggle_debug"]:
		_check(InputMap.has_action(action), "runtime InputMap action '%s' still available after cleanup" % String(action))
	_section_done()
