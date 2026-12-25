class_name CharacterPlaygroundWorld
extends Node3D

## Procedural test arena for the character playground. Pure primitives and
## physics shapes built at runtime, so no new binary art assets are required
## and the authored legacy scenes remain untouched.
##
## Layout (world metres, floor top y = 0, spawn faces +Z):
##  - Open spawn area around (0, 0, 0) with identifiable station pads/labels.
##  - Obstacle wall panel around (2.75, 0.9, 4.0) for collision/MoveTo tests.
##  - 8.3-degree ramp at x = -4.5 from z = -4.2 to z = 0.2, platform top y = 0.643.
##  - Restricted Area3D on physics layer 2 at (4.2, 0.65, -2.0), size 2 x 1.6 x 2.
##  - Look target orb at (1.4, 1.45, 2.4), group "look_target".
##  - Perimeter walls keep the character inside the arena.
##  - Inspection mode hides arena stations/clutter and shows a clean studio
##    stage while keeping the floor collider and independent orbit camera.

const SPAWN_POSITION := Vector3(0.0, 0.02, 0.0)
const SPAWN_YAW_DEGREES := 0.0
const LOOK_TARGET_POSITION := Vector3(1.4, 1.45, 2.4)
const RESTRICTED_ZONE_CENTER := Vector3(4.2, 0.8, -2.0)
const RESTRICTED_ZONE_SIZE := Vector3(2.0, 1.6, 2.0)
const OBSTACLE_CENTER := Vector3(2.75, 0.9, 4.0)
const OBSTACLE_SIZE := Vector3(3.5, 1.8, 0.36)
const RAMP_CENTER := Vector3(-4.5, 0.2013, -2.0)
const RAMP_SIZE := Vector3(3.0, 0.25, 4.4)
const RAMP_ANGLE_DEGREES := -8.3
const PLATFORM_CENTER := Vector3(-4.5, 0.3215, 2.0)
const PLATFORM_SIZE := Vector3(3.0, 0.643, 3.6)
const ARENA_HALF_EXTENT := 9.0
const ARENA_BACKGROUND := Color(0.17, 0.225, 0.31)
const INSPECTION_BACKGROUND := Color(0.075, 0.095, 0.13)

var _built: bool = false
var _look_target: Node3D
var _restricted_area: Area3D
var _sun: DirectionalLight3D
var _fill_light: DirectionalLight3D
var _environment: Environment
var _inspection_stage: MeshInstance3D
var _inspection_stage_ring: MeshInstance3D
var _inspection_hidden: Array[Node3D] = []
var _stations: Array[Dictionary] = []
var _inspection_mode: bool = false


func _ready() -> void:
	build_world()


func build_world() -> void:
	if _built:
		return
	_built = true
	_build_environment()
	_build_floor_and_perimeter()
	_build_obstacle()
	_build_ramp_and_platform()
	_build_restricted_zone()
	_build_look_target()
	_build_decor()
	_build_stations()
	_build_inspection_stage()


func _build_environment() -> void:
	_environment = Environment.new()
	_environment.background_mode = Environment.BG_COLOR
	_environment.background_color = ARENA_BACKGROUND
	_environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_environment.ambient_light_color = Color(0.72, 0.78, 0.9)
	_environment.ambient_light_energy = 0.82
	_environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	_environment.tonemap_exposure = 1.12
	_environment.glow_enabled = false
	var world_env := WorldEnvironment.new()
	world_env.name = &"WorldEnvironment"
	world_env.environment = _environment
	add_child(world_env)
	_sun = DirectionalLight3D.new()
	_sun.name = &"Sun"
	_sun.rotation_degrees = Vector3(-50.0, -32.0, 0.0)
	_sun.light_color = Color(1.0, 0.95, 0.88)
	_sun.light_energy = 1.3
	_sun.shadow_enabled = true
	_sun.directional_shadow_max_distance = 30.0
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	_sun.shadow_blur = 1.35
	_sun.add_to_group(&"sun_light")
	add_child(_sun)
	# Cool opposite-side fill keeps the dark outfit readable from every angle.
	_fill_light = DirectionalLight3D.new()
	_fill_light.name = &"FillLight"
	_fill_light.rotation_degrees = Vector3(-24.0, 142.0, 0.0)
	_fill_light.light_color = Color(0.64, 0.78, 1.0)
	_fill_light.light_energy = 0.48
	_fill_light.shadow_enabled = false
	add_child(_fill_light)


func _standard_material(color: Color, roughness: float = 0.85, metallic: float = 0.0, emission: Color = Color(0, 0, 0, 1), emission_energy: float = 0.0) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = roughness
	mat.metallic = metallic
	if emission_energy > 0.0:
		mat.emission_enabled = true
		mat.emission = emission
		mat.emission_energy_multiplier = emission_energy
	return mat


func _unshaded_material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	return mat


func _add_box(name: String, center: Vector3, size: Vector3, material: Material,
		rotation_euler: Vector3 = Vector3.ZERO, collide: bool = true, parent: Node = null,
		track_for_inspection: bool = true) -> Node3D:
	var parent_node := parent if parent != null else self
	var result: Node3D
	if collide:
		var body := StaticBody3D.new()
		body.name = StringName(name)
		body.position = center
		body.rotation = rotation_euler
		body.collision_layer = 1
		body.collision_mask = 0
		parent_node.add_child(body)
		var mesh_instance := MeshInstance3D.new()
		mesh_instance.name = &"Mesh"
		var mesh := BoxMesh.new()
		mesh.size = size
		mesh_instance.mesh = mesh
		mesh_instance.material_override = material
		mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		body.add_child(mesh_instance)
		var collision := CollisionShape3D.new()
		collision.name = &"CollisionShape3D"
		var shape := BoxShape3D.new()
		shape.size = size
		collision.shape = shape
		body.add_child(collision)
		result = body
	else:
		var node := MeshInstance3D.new()
		node.name = StringName(name)
		node.position = center
		node.rotation = rotation_euler
		var visual_mesh := BoxMesh.new()
		visual_mesh.size = size
		node.mesh = visual_mesh
		node.material_override = material
		parent_node.add_child(node)
		result = node
	if track_for_inspection and parent_node == self:
		_inspection_hidden.append(result)
	return result


func _build_floor_and_perimeter() -> void:
	var floor_mat := _standard_material(Color(0.34, 0.40, 0.48), 0.9)
	# The floor collider/visual stays visible in inspection mode.
	_add_box("Floor", Vector3(0.0, -0.2, 0.0), Vector3(20.0, 0.4, 20.0), floor_mat, Vector3.ZERO, true, self, false)
	# Subtle lane tiles for depth cues without extra collision.
	var tile_mat := _standard_material(Color(0.44, 0.50, 0.59), 0.86)
	_add_box("FloorInsetA", Vector3(0.0, 0.006, 1.8), Vector3(0.14, 0.012, 10.0), tile_mat, Vector3.ZERO, false)
	for x in [-6.0, 0.0, 6.0]:
		_add_box("FloorLine_%s" % str(int(x)), Vector3(x, 0.004, 0.0), Vector3(0.06, 0.008, 17.0), tile_mat, Vector3.ZERO, false)
	var wall_mat := _standard_material(Color(0.25, 0.31, 0.41), 0.88)
	var wall_height := 1.9
	var edge := ARENA_HALF_EXTENT + 0.45
	_add_box("PerimeterBack", Vector3(0.0, wall_height * 0.5, edge), Vector3(edge * 2.0 + 0.35, wall_height, 0.42), wall_mat, Vector3.ZERO, true)
	_add_box("PerimeterLeft", Vector3(-edge, wall_height * 0.5, 0.0), Vector3(0.42, wall_height, edge * 2.0), wall_mat, Vector3.ZERO, true)
	_add_box("PerimeterRight", Vector3(edge, wall_height * 0.5, 0.0), Vector3(0.42, wall_height, edge * 2.0), wall_mat, Vector3.ZERO, true)
	_add_box("PerimeterFront", Vector3(0.0, wall_height * 0.5, -edge), Vector3(edge * 2.0 + 0.35, wall_height, 0.42), wall_mat, Vector3.ZERO, true)


func _build_obstacle() -> void:
	var panel_mat := _standard_material(Color(0.47, 0.38, 0.68), 0.76)
	_add_box("ObstacleWall", OBSTACLE_CENTER, OBSTACLE_SIZE, panel_mat, Vector3.ZERO, true)
	# A bright cap stripe makes the obstruction easy to read from the camera.
	var stripe_mat := _standard_material(Color(1.0, 0.62, 0.72), 0.5, 0.0, Color(1.0, 0.55, 0.68), 0.5)
	_add_box("ObstacleStripe", OBSTACLE_CENTER + Vector3(0.0, OBSTACLE_SIZE.y * 0.5 + 0.02, 0.0), Vector3(OBSTACLE_SIZE.x, 0.06, OBSTACLE_SIZE.z + 0.04), stripe_mat, Vector3.ZERO, false)


func _build_ramp_and_platform() -> void:
	var ramp_mat := _standard_material(Color(0.76, 0.63, 0.46), 0.84)
	var platform_mat := _standard_material(Color(0.68, 0.56, 0.42), 0.82)
	_add_box("Ramp", RAMP_CENTER, RAMP_SIZE, ramp_mat, Vector3(deg_to_rad(RAMP_ANGLE_DEGREES), 0.0, 0.0), true)
	_add_box("Platform", PLATFORM_CENTER, PLATFORM_SIZE, platform_mat, Vector3.ZERO, true)
	var edge_mat := _standard_material(Color(1.0, 0.78, 0.46), 0.5, 0.0, Color(1.0, 0.7, 0.35), 0.45)
	_add_box("PlatformEdge", Vector3(PLATFORM_CENTER.x, PLATFORM_CENTER.y + PLATFORM_SIZE.y * 0.5 + 0.012, PLATFORM_CENTER.z + PLATFORM_SIZE.z * 0.5 - 0.08), Vector3(PLATFORM_SIZE.x, 0.024, 0.12), edge_mat, Vector3.ZERO, false)


func _build_restricted_zone() -> void:
	_restricted_area = Area3D.new()
	_restricted_area.name = &"RestrictedZone"
	_restricted_area.position = RESTRICTED_ZONE_CENTER
	_restricted_area.collision_layer = 2
	_restricted_area.collision_mask = 0
	_restricted_area.monitoring = false
	_restricted_area.monitorable = true
	_restricted_area.add_to_group(&"restricted_zone")
	add_child(_restricted_area)
	_inspection_hidden.append(_restricted_area)
	var shape_node := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = RESTRICTED_ZONE_SIZE
	shape_node.shape = shape
	_restricted_area.add_child(shape_node)
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.24, 0.34, 0.22)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var visual := MeshInstance3D.new()
	visual.name = &"RestrictedVisual"
	var mesh := BoxMesh.new()
	mesh.size = RESTRICTED_ZONE_SIZE
	visual.mesh = mesh
	visual.material_override = mat
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_restricted_area.add_child(visual)
	var border_mat := _unshaded_material(Color(1.0, 0.42, 0.52, 1.0))
	for side in [-1.0, 1.0]:
		var corner := MeshInstance3D.new()
		corner.name = &"RestrictedPost"
		var post_mesh := BoxMesh.new()
		post_mesh.size = Vector3(0.06, RESTRICTED_ZONE_SIZE.y, 0.06)
		corner.mesh = post_mesh
		corner.material_override = border_mat
		corner.position = Vector3(side * RESTRICTED_ZONE_SIZE.x * 0.5, 0.0, side * RESTRICTED_ZONE_SIZE.z * 0.5)
		corner.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_restricted_area.add_child(corner)


func _build_look_target() -> void:
	_look_target = Node3D.new()
	_look_target.name = &"LookTarget"
	_look_target.position = LOOK_TARGET_POSITION
	_look_target.add_to_group(&"look_target")
	add_child(_look_target)
	_inspection_hidden.append(_look_target)
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = &"Orb"
	var mesh := SphereMesh.new()
	mesh.radius = 0.11
	mesh.height = 0.22
	mesh.radial_segments = 20
	mesh.rings = 10
	mesh_instance.mesh = mesh
	mesh_instance.material_override = _standard_material(Color(1.0, 0.86, 0.5), 0.35, 0.0, Color(1.0, 0.76, 0.36), 1.6)
	_look_target.add_child(mesh_instance)
	var halo := MeshInstance3D.new()
	halo.name = &"Halo"
	var halo_mesh := TorusMesh.new()
	halo_mesh.inner_radius = 0.17
	halo_mesh.outer_radius = 0.2
	halo_mesh.rings = 24
	halo_mesh.ring_segments = 8
	halo.mesh = halo_mesh
	halo.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	var halo_mat := _unshaded_material(Color(1.0, 0.82, 0.55, 0.9))
	halo_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	halo.material_override = halo_mat
	halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_look_target.add_child(halo)
	# A little post grounds the orb visually without adding collision.
	_add_box("LookTargetPost", Vector3(LOOK_TARGET_POSITION.x, LOOK_TARGET_POSITION.y * 0.5, LOOK_TARGET_POSITION.z), Vector3(0.045, LOOK_TARGET_POSITION.y, 0.045), _standard_material(Color(0.42, 0.44, 0.5), 0.7), Vector3.ZERO, false)


func _build_decor() -> void:
	var ring_mat := _unshaded_material(Color(1.0, 0.7, 0.82, 0.85))
	ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	for radius in [0.62, 0.74]:
		var ring := MeshInstance3D.new()
		ring.name = &"SpawnRing"
		var ring_mesh := TorusMesh.new()
		ring_mesh.inner_radius = radius
		ring_mesh.outer_radius = radius + 0.024
		ring_mesh.rings = 48
		ring_mesh.ring_segments = 6
		ring.mesh = ring_mesh
		ring.material_override = ring_mat
		ring.position = Vector3(SPAWN_POSITION.x, 0.014, SPAWN_POSITION.z)
		ring.scale = Vector3(1.0, 0.15, 1.0)
		ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(ring)
		_inspection_hidden.append(ring)
	var accent_mat := _standard_material(Color(0.22, 0.55, 0.6), 0.65, 0.0, Color(0.25, 0.7, 0.76), 0.5)
	for corner in [Vector3(-8.0, 0.7, -8.0), Vector3(8.0, 0.7, -8.0), Vector3(-8.0, 0.7, 8.0), Vector3(8.0, 0.7, 8.0)]:
		_add_box("CornerMarker", corner, Vector3(0.32, 1.4, 0.32), accent_mat, Vector3.ZERO, false)


func _build_stations() -> void:
	_add_station(&"Station_Movement", "MOVEMENT", "Left stick / WASD to walk", Vector3(-1.9, 0.02, 0.8), Color(0.45, 0.9, 0.78), 0.95)
	_add_station(&"Station_Slopes", "SLOPES", "Walk up the ramp & platform", Vector3(-4.5, 0.66, 2.0), Color(1.0, 0.78, 0.46), 1.25)
	_add_station(&"Station_Obstacles", "OBSTACLES", "Solid wall blocks movement", Vector3(2.75, 0.02, 3.1), Color(0.95, 0.58, 0.76), 1.35)
	_add_station(&"Station_Camera", "CAMERA", "Drag empty space to look around", Vector3(-2.5, 0.02, 2.7), Color(0.55, 0.8, 1.0), 1.0)
	_add_station(&"Station_Posing", "POSING", "Look target & pose tests", Vector3(1.4, 0.02, 2.4), Color(1.0, 0.84, 0.5), 1.0)
	_add_station(&"Station_Appearance", "APPEARANCE", "Colors, outfit & shape", Vector3(2.25, 0.02, -1.55), Color(0.86, 0.68, 1.0), 1.0)
	# The look-target orb sits above its posing station; lift its label clear.
	for entry in _stations:
		if String(entry.get("name", "")) == "Station_Posing":
			(entry.get("label") as Label3D).position = Vector3(LOOK_TARGET_POSITION.x, 2.02, LOOK_TARGET_POSITION.z)


func _add_station(station_name: StringName, title: String, subtitle: String, position_world: Vector3, accent: Color, label_height: float) -> void:
	var station := Node3D.new()
	station.name = station_name
	station.position = position_world
	station.add_to_group(&"playground_station")
	add_child(station)
	_inspection_hidden.append(station)
	var pad := MeshInstance3D.new()
	pad.name = &"Pad"
	var pad_mesh := CylinderMesh.new()
	pad_mesh.top_radius = 0.52
	pad_mesh.bottom_radius = 0.52
	pad_mesh.height = 0.018
	pad_mesh.radial_segments = 40
	pad.mesh = pad_mesh
	pad.position = Vector3(0.0, 0.012, 0.0)
	var pad_mat := StandardMaterial3D.new()
	pad_mat.albedo_color = Color(accent.r * 0.34, accent.g * 0.34, accent.b * 0.34, 1.0)
	pad_mat.roughness = 0.7
	pad_mat.emission_enabled = true
	pad_mat.emission = accent
	pad_mat.emission_energy_multiplier = 0.28
	pad.material_override = pad_mat
	pad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	station.add_child(pad)
	var ring := MeshInstance3D.new()
	ring.name = &"Ring"
	var ring_mesh := TorusMesh.new()
	ring_mesh.inner_radius = 0.52
	ring_mesh.outer_radius = 0.57
	ring_mesh.rings = 48
	ring_mesh.ring_segments = 6
	ring.mesh = ring_mesh
	ring.position = Vector3(0.0, 0.03, 0.0)
	ring.material_override = _unshaded_material(accent)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	station.add_child(ring)
	var label := Label3D.new()
	label.name = &"Label"
	label.text = "%s\n%s" % [title, subtitle]
	label.font_size = 44
	label.pixel_size = 0.0052
	label.outline_size = 14
	label.outline_modulate = Color(0.04, 0.06, 0.09, 0.96)
	label.modulate = accent.lightened(0.18)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.shaded = false
	label.position = Vector3(0.0, label_height, 0.0)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	station.add_child(label)
	_stations.append({"name": String(station_name), "title": title, "node": station, "label": label})


func _build_inspection_stage() -> void:
	_inspection_stage = MeshInstance3D.new()
	_inspection_stage.name = &"InspectionStage"
	var disc := CylinderMesh.new()
	disc.top_radius = 1.65
	disc.bottom_radius = 1.72
	disc.height = 0.03
	disc.radial_segments = 64
	_inspection_stage.mesh = disc
	_inspection_stage.position = Vector3(SPAWN_POSITION.x, 0.02, SPAWN_POSITION.z)
	var disc_mat := _standard_material(Color(0.52, 0.58, 0.66), 0.72)
	_inspection_stage.material_override = disc_mat
	_inspection_stage.visible = false
	_inspection_stage.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_inspection_stage)
	_inspection_stage_ring = MeshInstance3D.new()
	_inspection_stage_ring.name = &"InspectionStageRing"
	var ring_mesh := TorusMesh.new()
	ring_mesh.inner_radius = 1.66
	ring_mesh.outer_radius = 1.72
	ring_mesh.rings = 64
	ring_mesh.ring_segments = 8
	_inspection_stage_ring.mesh = ring_mesh
	_inspection_stage_ring.position = Vector3(SPAWN_POSITION.x, 0.045, SPAWN_POSITION.z)
	_inspection_stage_ring.material_override = _unshaded_material(Color(0.95, 0.80, 0.62))
	_inspection_stage_ring.visible = false
	_inspection_stage_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_inspection_stage_ring)


# ---------------------------------------------------------------------------
# Inspection mode
# ---------------------------------------------------------------------------

func set_inspection_mode(enabled: bool) -> void:
	_inspection_mode = enabled
	for node in _inspection_hidden:
		if is_instance_valid(node):
			node.visible = not enabled
	if _inspection_stage != null:
		_inspection_stage.visible = enabled
	if _inspection_stage_ring != null:
		_inspection_stage_ring.visible = enabled
	if _environment != null:
		_environment.background_color = INSPECTION_BACKGROUND if enabled else ARENA_BACKGROUND
		_environment.ambient_light_energy = 0.92 if enabled else 0.82
	if _sun != null:
		_sun.light_energy = 1.12 if enabled else 1.3
	if _fill_light != null:
		_fill_light.light_energy = 0.72 if enabled else 0.48


func is_inspection_mode() -> bool:
	return _inspection_mode


# ---------------------------------------------------------------------------
# Queries
# ---------------------------------------------------------------------------

func get_spawn_position() -> Vector3:
	return SPAWN_POSITION


func get_spawn_yaw_degrees() -> float:
	return SPAWN_YAW_DEGREES


func get_look_target_node() -> Node3D:
	return _look_target


func get_restricted_zone_area() -> Area3D:
	return _restricted_area


func get_sun() -> DirectionalLight3D:
	return _sun


func get_fill_light() -> DirectionalLight3D:
	return _fill_light


func get_environment() -> Environment:
	return _environment


func get_station_nodes() -> Array[Node3D]:
	var result: Array[Node3D] = []
	for entry in _stations:
		result.append(entry.get("node") as Node3D)
	return result


func get_station_summary() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for entry in _stations:
		var label := entry.get("label") as Label3D
		result.append({"name": entry.get("name", ""), "title": entry.get("title", ""), "label_text": label.text if label != null else ""})
	return result
