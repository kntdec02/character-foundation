class_name PerformanceManager
extends Node

## Android-oriented performance controls, exposed safely in the playground.
## Tiers apply only runtime values (viewport 3D render scale, LOD switch
## distances, light shadow distance, camera far clip, secondary motion and
## foot IK). Authored .tscn/.tres files are never modified.
##
## Honest scope: these controls can be exercised headlessly for state changes,
## but real FPS/draw calls/memory and mobile GPU shader behavior must be
## measured on an Android device build.

signal tier_changed(tier: int, tier_name: StringName)
signal accessories_visibility_changed(visible: bool)
signal stats_updated(stats: Dictionary)

enum QualityTier { LOW, MEDIUM, HIGH }

const TIER_NAMES: Array[StringName] = [&"low", &"medium", &"high"]
const TIER_LABELS: Array[String] = ["Low", "Medium", "High"]

@export var initial_tier: int = QualityTier.MEDIUM
@export var rig_path: NodePath = ^"../ModelPivot"
@export var camera_rig_path: NodePath = ^"../CameraRig"
@export var appearance_path: NodePath = ^"../Appearance"
@export var stats_sample_interval: float = 0.25
## LOD handoff distances are deliberately equal (zero overlap). Rendering
## high and low meshes at the same time in an overlap window caused co-located
## geometry z-fighting/cloth shimmering; every tier now switches cleanly.
@export var base_high_lod_end: float = 4.5
@export var base_low_lod_begin: float = 4.5
@export var low_tier_high_lod_end: float = 2.2
@export var low_tier_low_lod_begin: float = 2.2
@export var high_tier_high_lod_end: float = 7.0
@export var high_tier_low_lod_begin: float = 7.0

var _tier: int = QualityTier.MEDIUM
var _rig: CharacterRig
var _camera_rig: OrbitCameraRig
var _appearance: AppearanceManager
var _accessories_visible: bool = true
var _original_ranges: Dictionary = {}  # MeshInstance3D -> Vector2(begin,end)
var _ranges_collected: bool = false
var _stats: Dictionary = {}
var _sample_timer: float = 0.0
var _ready_done: bool = false


func _ready() -> void:
	_ensure_ready()
	SetTier(initial_tier)


func _ensure_ready() -> bool:
	if not _ready_done:
		_ready_done = true
		_rig = get_node_or_null(rig_path) as CharacterRig
		_camera_rig = get_node_or_null(camera_rig_path) as OrbitCameraRig
		_appearance = get_node_or_null(appearance_path) as AppearanceManager
		if _appearance != null and not _appearance.appearance_changed.is_connected(_on_appearance_changed):
			_appearance.appearance_changed.connect(_on_appearance_changed)
	return _rig != null


func _process(delta: float) -> void:
	_sample_timer += delta
	if _sample_timer >= stats_sample_interval:
		_sample_timer = 0.0
		sample_now()


func sample_now() -> Dictionary:
	var fps := float(Performance.get_monitor(Performance.TIME_FPS))
	if fps <= 0.0:
		fps = Engine.get_frames_per_second()
	var draw_calls := int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	var primitives := int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
	var static_mb := float(Performance.get_monitor(Performance.MEMORY_STATIC)) / (1024.0 * 1024.0)
	var adapter := ""
	if RenderingServer.has_method("get_video_adapter_name"):
		adapter = String(RenderingServer.get_video_adapter_name())
	var viewport_size := Vector2.ZERO
	if is_inside_tree() and get_viewport() != null:
		viewport_size = get_viewport().get_visible_rect().size
	_stats = {
		"time_ms": Time.get_ticks_msec(),
		"fps": fps,
		"draw_calls": draw_calls,
		"primitives": primitives,
		"static_memory_mb": static_mb,
		"tier": _tier,
		"tier_name": String(get_tier_name()),
		"secondary_enabled": _rig.is_secondary_enabled() if _rig != null else true,
		"foot_placement_enabled": _rig.is_foot_placement_enabled() if _rig != null else false,
		"accessories_visible": _accessories_visible,
		"accessory_mesh_count": _count_accessory_meshes(),
		"render_scale": get_viewport().scaling_3d_scale if is_inside_tree() and get_viewport() != null else 1.0,
		"viewport_size": viewport_size,
		"video_adapter": adapter,
	}
	stats_updated.emit(_stats.duplicate(true))
	return _stats.duplicate(true)


func SetTier(tier: int) -> CharacterCommandResult:
	## tier: 0 = LOW, 1 = MEDIUM, 2 = HIGH. Runtime-only settings. Returns
	## BLOCKED invalid_tier on out-of-range values, keeping the current tier.
	if not _ensure_ready():
		return CharacterCommandResult.blocked(&"rig_not_ready", "Performance rig is not ready.")
	if tier < QualityTier.LOW or tier > QualityTier.HIGH:
		return CharacterCommandResult.blocked(&"invalid_tier", "Quality tier must be 0 (low), 1 (medium) or 2 (high).", {"tier": tier, "valid": [0, 1, 2]})
	_tier = tier
	_collect_original_ranges()
	_apply_render_scale()
	_apply_lod_ranges()
	_apply_shadows()
	_apply_camera_clip()
	_apply_motion_features()
	_apply_accessories_visibility()
	tier_changed.emit(_tier, get_tier_name())
	var description := get_tier_description()
	return CharacterCommandResult.accepted(&"tier_applied", "Performance tier set to %s: %s" % [TIER_LABELS[_tier], description], {"tier": _tier, "tier_name": String(get_tier_name()), "description": description})


func get_tier() -> int:
	return _tier


func get_tier_name() -> StringName:
	return TIER_NAMES[clampi(_tier, 0, 2)]


func get_tier_description() -> String:
	match _tier:
		QualityTier.LOW:
			return "0.75x render scale, detail handoff at 2.2 m (no overlap), sun shadows off, camera far 80 m, hair & body physics and foot placement off."
		QualityTier.HIGH:
			return "1.0x render scale, detail handoff at 7.0 m (no overlap), long sun shadows, camera far 200 m, hair & body physics and foot placement on."
		_:
			return "1.0x render scale, detail handoff at 4.5 m (no overlap), 25 m sun shadows, camera far 150 m, hair & body physics on, foot placement off."


func _collect_original_ranges() -> void:
	if _ranges_collected or _rig == null:
		return
	_ranges_collected = true
	var visuals := _rig.get_visuals()
	if visuals == null:
		return
	for node in visuals.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		var begin := mi.visibility_range_begin
		var end := mi.visibility_range_end
		# Authored LOD meshes: high poly has only an end range, low poly only a begin.
		if (end > 0.0 and is_zero_approx(begin)) or (begin > 0.0 and is_zero_approx(end)):
			_original_ranges[mi] = Vector2(begin, end)


func _apply_render_scale() -> void:
	if not is_inside_tree():
		return
	var viewport := get_viewport()
	if viewport == null:
		return
	match _tier:
		QualityTier.LOW:
			viewport.scaling_3d_scale = 0.75
		QualityTier.HIGH:
			viewport.scaling_3d_scale = 1.0
		_:
			viewport.scaling_3d_scale = 1.0


func _apply_lod_ranges() -> void:
	var high_end := base_high_lod_end
	var low_begin := base_low_lod_begin
	match _tier:
		QualityTier.LOW:
			high_end = low_tier_high_lod_end
			low_begin = low_tier_low_lod_begin
		QualityTier.HIGH:
			high_end = high_tier_high_lod_end
			low_begin = high_tier_low_lod_begin
	for mi in _original_ranges:
		if not is_instance_valid(mi):
			continue
		var orig: Vector2 = _original_ranges[mi]
		if orig.y > 0.0 and is_zero_approx(orig.x):
			mi.visibility_range_end = high_end
			mi.visibility_range_end_margin = 0.0
		elif orig.x > 0.0 and is_zero_approx(orig.y):
			mi.visibility_range_begin = low_begin
			mi.visibility_range_begin_margin = 0.0
	# Accessories are not present at first launch; apply the active LOD scheme
	# to any generated ribbon pieces too (they follow the same high/low scheme).
	if _rig != null and _rig.get_visuals() != null:
		for node in _rig.get_visuals().find_children("*", "MeshInstance3D", true, false):
			if not node.is_in_group(&"character_accessory"):
				continue
			var mi := node as MeshInstance3D
			if mi.visibility_range_end > 0.0 and is_zero_approx(mi.visibility_range_begin):
				mi.visibility_range_end = high_end
				mi.visibility_range_end_margin = 0.0
			elif mi.visibility_range_begin > 0.0 and is_zero_approx(mi.visibility_range_end):
				mi.visibility_range_begin = low_begin
				mi.visibility_range_begin_margin = 0.0


func _apply_shadows() -> void:
	if not is_inside_tree():
		return
	var sun := get_tree().get_first_node_in_group(&"sun_light") as DirectionalLight3D
	if sun == null:
		return
	match _tier:
		QualityTier.LOW:
			sun.shadow_enabled = false
		QualityTier.MEDIUM:
			sun.shadow_enabled = true
			sun.directional_shadow_max_distance = 25.0
		QualityTier.HIGH:
			sun.shadow_enabled = true
			sun.directional_shadow_max_distance = 45.0


func _apply_camera_clip() -> void:
	if _camera_rig == null:
		return
	var cam := _camera_rig.GetCamera()
	if cam == null:
		return
	match _tier:
		QualityTier.LOW:
			cam.far = 80.0
		QualityTier.HIGH:
			cam.far = 200.0
		_:
			cam.far = 150.0


func _apply_motion_features() -> void:
	if _rig == null:
		return
	match _tier:
		QualityTier.LOW:
			_rig.SetSecondaryEnabled(false)
			_rig.SetFootPlacementEnabled(false)
		QualityTier.HIGH:
			_rig.SetSecondaryEnabled(true)
			_rig.SetFootPlacementEnabled(true)
		_:
			_rig.SetSecondaryEnabled(true)
			_rig.SetFootPlacementEnabled(false)


func SetAccessoriesVisible(visible: bool) -> CharacterCommandResult:
	## Visibility toggle independent from equipped IDs; accessories stay
	## equipped and are shown again when this is re-enabled.
	if not _ensure_ready():
		return CharacterCommandResult.blocked(&"rig_not_ready", "Performance rig is not ready.")
	_accessories_visible = visible
	_apply_accessories_visibility()
	accessories_visibility_changed.emit(_accessories_visible)
	return CharacterCommandResult.accepted(&"accessories_visibility", "Accessory meshes %s." % ("shown" if visible else "hidden"), {"visible": visible, "meshes": _count_accessory_meshes()})


func are_accessories_visible() -> bool:
	return _accessories_visible


func get_lod_scheme() -> Dictionary:
	var high_end := base_high_lod_end
	var low_begin := base_low_lod_begin
	match _tier:
		QualityTier.LOW:
			high_end = low_tier_high_lod_end
			low_begin = low_tier_low_lod_begin
		QualityTier.HIGH:
			high_end = high_tier_high_lod_end
			low_begin = high_tier_low_lod_begin
	return {"high_end": high_end, "low_begin": low_begin, "overlap": maxf(0.0, high_end - low_begin)}


func _apply_accessories_visibility() -> void:
	if not is_inside_tree():
		return
	for node in get_tree().get_nodes_in_group(&"character_accessory"):
		if node is MeshInstance3D:
			var mi := node as MeshInstance3D
			# The performance gate combines with the independent Model &
			# Clothing visibility toggle: both must allow the piece to show.
			var appearance_allowed := bool(mi.get_meta(&"appearance_visible", true))
			var shown := _accessories_visible and appearance_allowed
			mi.visible = shown
			# Keep hidden accessories from being rendered at all.
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shown else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _count_accessory_meshes() -> int:
	if _appearance != null:
		return _appearance.get_accessory_meshes().size()
	if not is_inside_tree():
		return 0
	return get_tree().get_nodes_in_group(&"character_accessory").size()


func _on_appearance_changed(_state: Dictionary) -> void:
	# Apply the active tier's LOD scheme and visibility to newly spawned pieces.
	_apply_lod_ranges()
	_apply_accessories_visibility()


func GetStats() -> Dictionary:
	if _stats.is_empty():
		return sample_now()
	return _stats.duplicate(true)
