extends SceneTree

## Headless verification for the additive Android baseline wrapper:
## - original upstream v1.0.1 scene, scripts, materials and shaders are loaded
## - cloth surfaces still use the authored Cloth_Material.tres (cull_back +
##   outline cull_front next_pass) with no runtime material overrides
## - the minimal touch overlay drives the original input actions/events

var _checks: int = 0
var _failures: Array[String] = []


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if condition:
		print("  [PASS] ", label)
	else:
		_failures.append(label)
		print("  [FAIL] ", label)


func _touch(overlay: Control, index: int, position: Vector2, pressed: bool) -> void:
	var event := InputEventScreenTouch.new()
	event.index = index
	event.position = position
	event.pressed = pressed
	overlay.call("_handle_screen_touch", event)


func _drag(overlay: Control, index: int, position: Vector2, relative: Vector2) -> void:
	var event := InputEventScreenDrag.new()
	event.index = index
	event.position = position
	event.relative = relative
	overlay.call("_handle_screen_drag", event)


func _wait_physics(frames: int) -> void:
	for _i in frames:
		await physics_frame


func _initialize() -> void:
	print("Android baseline smoke verification")
	_check(
		str(ProjectSettings.get_setting("application/run/main_scene")) == "res://scenes/android_baseline.tscn",
		"main scene is the additive Android baseline wrapper"
	)
	_check(
		str(ProjectSettings.get_setting("rendering/renderer/rendering_method.mobile")) == "mobile",
		"Android platform renderer override is Mobile/Vulkan in repository defaults"
	)
	_check(
		ProjectSettings.get_setting("input_devices/pointing/emulate_mouse_from_touch") == false,
		"touch is not double-delivered as emulated mouse input"
	)
	_check(
		str(ProjectSettings.get_setting("rendering/renderer/rendering_method", "forward_plus")) == "forward_plus",
		"desktop Forward Plus default is preserved"
	)
	_check(ResourceLoader.exists("res://scenes/demo.tscn"), "original demo scene remains available")
	_check(ResourceLoader.exists("res://scripts/player_controller.gd"), "original player controller remains available")

	var packed: PackedScene = load("res://scenes/android_baseline.tscn") as PackedScene
	_check(packed != null, "baseline wrapper scene loads")
	if packed == null:
		_finish()
		return
	var baseline: Node = packed.instantiate()
	get_root().add_child(baseline)
	await process_frame

	var demo := baseline.get_node_or_null("Demo")
	var player := demo.get_node_or_null("player") as CharacterBody3D if demo != null else null
	var camera_mount := player.get_node_or_null("camera_mount") as SpringArm3D if player != null else null
	var overlay := baseline.get_node_or_null("TouchLayer/TouchOverlay") as Control
	_check(demo != null, "original demo scene is instanced as a child")
	_check(player != null, "original player CharacterBody3D is present")
	_check(camera_mount != null, "original SpringArm3D camera mount is present")
	_check(overlay != null, "additive touch overlay Control is present")
	if player == null or camera_mount == null or overlay == null:
		_finish()
		return

	var script_path := str(player.get_script().resource_path)
	_check(script_path.ends_with("scripts/player_controller.gd"), "player uses the original unmodified controller script")

	# Diagnostic branch: the additive diagnostic overlay starts in its own test
	# mode; restore the untouched authored materials before baseline checks.
	var diagnostic := baseline.get_node_or_null("DiagnosticLayer/DiagnosticOverlay")
	if diagnostic != null:
		diagnostic.call("set_mode", 6)

	# Verify the original authoring/runtime material state without overrides.
	var total_meshes := 0
	var cloth_surfaces := 0
	var cloth_with_outline := 0
	var cloth_backface_cull := 0
	var overrides := 0
	var stack: Array[Node] = [baseline]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		for child in node.get_children():
			stack.append(child)
		if node is not MeshInstance3D:
			continue
		total_meshes += 1
		var mesh_instance := node as MeshInstance3D
		if mesh_instance.material_override != null:
			overrides += 1
		for surface_index in mesh_instance.get_surface_override_material_count():
			if mesh_instance.get_surface_override_material(surface_index) != null:
				overrides += 1
		if mesh_instance.mesh == null:
			continue
		for surface_index in mesh_instance.mesh.get_surface_count():
			var material := mesh_instance.get_active_material(surface_index)
			if not (material is ShaderMaterial):
				continue
			var shader_material := material as ShaderMaterial
			if shader_material.resource_path != "res://assets/Rosalie_Blackwood/materials/Cloth_Material.tres":
				continue
			cloth_surfaces += 1
			if shader_material.shader != null:
				if shader_material.shader.resource_path == "res://assets/Rosalie_Blackwood/shaders/cell_shader.gdshader" \
						and shader_material.shader.code.contains("cull_back"):
					cloth_backface_cull += 1
			var next_pass := shader_material.next_pass
			if next_pass is ShaderMaterial:
				var outline := next_pass as ShaderMaterial
				if outline.shader != null \
						and outline.shader.resource_path == "res://assets/Rosalie_Blackwood/shaders/outline_shader.gdshader" \
						and outline.shader.code.contains("cull_front"):
					cloth_with_outline += 1

	_check(overrides == 0, "no MeshInstance3D material overrides are applied at runtime")
	_check(cloth_surfaces == 26, "26 cloth surfaces resolve to the authored Cloth_Material.tres (got %d)" % cloth_surfaces)
	_check(cloth_backface_cull == 26, "all cloth surfaces use the original cell_shader cull_back")
	_check(cloth_with_outline == 26, "all cloth surfaces keep the original outline cull_front next_pass")
	print("SMOKE: baseline meshes=%d cloth_surfaces=%d cull_back=%d outline_next_pass=%d overrides=%d" % [
		total_meshes, cloth_surfaces, cloth_backface_cull, cloth_with_outline, overrides
	])

	var screen: Vector2 = overlay.call("_screen_size")
	var center: Vector2 = overlay.call("get_joystick_center")
	var radius: float = float(overlay.get("joystick_radius"))
	print("SMOKE: overlay screen=%s joystick_center=%s" % [screen, center])

	# Camera tests run first while the untouched player is Idle: the original
	# controller defers zoom updates during its Walk_Start early-return branch.

	# Orbit drag -> synthetic relative mouse motion consumed by original _input.
	var orbit_position := Vector2(screen.x * 0.62, screen.y * 0.35)
	var initial_yaw := camera_mount.rotation.y
	_touch(overlay, 1, orbit_position, true)
	_drag(overlay, 1, orbit_position + Vector2(80.0, 0.0), Vector2(80.0, 0.0))
	await process_frame
	await _wait_physics(3)
	var yaw_delta := camera_mount.rotation.y - initial_yaw
	_check(absf(yaw_delta) > 0.1, "orbit drag changes the original camera mount yaw (delta=%.4f)" % yaw_delta)
	_touch(overlay, 1, orbit_position + Vector2(80.0, 0.0), false)
	_check(not bool(overlay.call("is_gesture_active")), "orbit release clears camera touch ownership")

	# On-screen zoom button -> synthetic wheel event -> original zoom logic.
	var rects: Dictionary = overlay.call("get_zoom_button_rects")
	var zoom_in_center := (rects[&"in"] as Rect2).get_center()
	var zoom_out_center := (rects[&"out"] as Rect2).get_center()
	var initial_zoom := camera_mount.spring_length
	_touch(overlay, 2, zoom_in_center, true)
	_touch(overlay, 2, zoom_in_center, false)
	await process_frame
	await _wait_physics(24)
	var zoomed_in := camera_mount.spring_length
	_check(zoomed_in < initial_zoom - 0.05, "zoom-in button shortens the original spring arm (%.3f -> %.3f)" % [initial_zoom, zoomed_in])
	_touch(overlay, 2, zoom_out_center, true)
	_touch(overlay, 2, zoom_out_center, false)
	await process_frame
	await _wait_physics(24)
	var zoomed_out := camera_mount.spring_length
	_check(zoomed_out > zoomed_in + 0.05, "zoom-out button lengthens the original spring arm (%.3f -> %.3f)" % [zoomed_in, zoomed_out])

	# Pinch gesture -> synthetic wheel events -> original zoom logic.
	var pinch_left := Vector2(screen.x * 0.55, screen.y * 0.45)
	var pinch_right := pinch_left + Vector2(60.0, 0.0)
	var before_pinch := camera_mount.spring_length
	_touch(overlay, 3, pinch_left, true)
	_touch(overlay, 4, pinch_right, true)
	_drag(overlay, 3, pinch_left - Vector2(48.0, 0.0), Vector2(-48.0, 0.0))
	await process_frame
	await _wait_physics(24)
	var after_pinch := camera_mount.spring_length
	_check(after_pinch < before_pinch - 0.03, "pinch-out zooms in via the original spring arm (%.3f -> %.3f)" % [before_pinch, after_pinch])
	_touch(overlay, 3, pinch_left - Vector2(48.0, 0.0), false)
	_touch(overlay, 4, pinch_right, false)
	_check(not bool(overlay.call("is_gesture_active")), "pinch release clears all camera touch ownership")

	# Joystick forward -> original input action -> original player movement.
	var start_position := player.global_position
	_touch(overlay, 0, center + Vector2(0.0, -radius * 0.85), true)
	_check(Input.is_action_pressed("forward"), "left stick up presses the original forward action")
	_check(not Input.is_action_pressed("backward"), "left stick up does not press backward")
	_check(not Input.is_action_pressed("right"), "left stick up does not press right")
	await _wait_physics(30)
	var moved := Vector2(player.global_position.x - start_position.x, player.global_position.z - start_position.z).length()
	_check(moved > 0.005, "original player controller moves in response to stick forward (delta=%.4f)" % moved)

	# Joystick diagonal + right and release cleanup.
	_drag(overlay, 0, center + Vector2(radius * 0.6, -radius * 0.6), Vector2(radius * 0.6, -radius * 0.6))
	_check(Input.is_action_pressed("forward") and Input.is_action_pressed("right"), "diagonal stick drives forward+right")
	_check(not Input.is_action_pressed("left") and not Input.is_action_pressed("backward"), "diagonal stick does not press opposite actions")
	_drag(overlay, 0, center + Vector2(radius * 0.85, 0.0), Vector2(radius * 0.25, radius * 0.6))
	_check(Input.is_action_pressed("right") and not Input.is_action_pressed("forward"), "stick drag to the right switches movement axes")
	_touch(overlay, 0, center + Vector2(radius * 0.85, 0.0), false)
	var any_move_pressed := false
	for action in [&"forward", &"backward", &"left", &"right"]:
		if Input.is_action_pressed(action):
			any_move_pressed = true
	_check(not any_move_pressed, "releasing the stick clears all original movement actions")
	_check(not bool(overlay.call("is_gesture_active")), "releasing the stick leaves no active touch ownership")

	# Simultaneous movement + camera orbit.
	var before_simultaneous_yaw := camera_mount.rotation.y
	_touch(overlay, 0, center + Vector2(0.0, -radius * 0.85), true)
	_touch(overlay, 1, orbit_position, true)
	_drag(overlay, 1, orbit_position + Vector2(-50.0, 0.0), Vector2(-50.0, 0.0))
	await process_frame
	await _wait_physics(3)
	_check(Input.is_action_pressed("forward"), "simultaneous orbit keeps stick movement pressed")
	_check(absf(camera_mount.rotation.y - before_simultaneous_yaw) > 0.05, "simultaneous stick+orbit still orbits the camera")
	_touch(overlay, 1, orbit_position + Vector2(-50.0, 0.0), false)
	_touch(overlay, 0, center + Vector2(0.0, -radius * 0.85), false)

	# Focus loss / interruption cancellation.
	_touch(overlay, 0, center + Vector2(0.0, -radius * 0.85), true)
	_check(Input.is_action_pressed("forward"), "stick engaged before focus-loss cancellation test")
	overlay.notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
	var stuck_after_focus_loss := false
	for action in [&"forward", &"backward", &"left", &"right"]:
		if Input.is_action_pressed(action):
			stuck_after_focus_loss = true
	_check(not stuck_after_focus_loss, "focus loss releases stuck movement actions")
	_check(not bool(overlay.call("is_gesture_active")), "focus loss clears active touch ownership")

	baseline.queue_free()
	await process_frame
	print("SMOKE: touches joystick=ok orbit=ok simultaneous=ok zoom_buttons=ok pinch=ok cancel=ok")
	_finish()


func _finish() -> void:
	print("SMOKE: %d checks, %d failures" % [_checks, _failures.size()])
	if _failures.is_empty():
		print("SMOKE: PASS android_baseline")
		quit(0)
	else:
		for failure in _failures:
			print("FAIL: ", failure)
		quit(1)
