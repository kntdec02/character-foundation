class_name CharacterPlaygroundDebugOverlay
extends Control

## In-world debug overlay drawn over the 3D view but below the playground UI.
## Shows the primary skeleton, collision capsule wireframe, active IK targets
## and look-at state. Mouse input is ignored; F3 or the Debug tab toggles it.

@export var debug_enabled: bool = false
@export var playground_path: NodePath = ^"../.."
@export var show_skeleton: bool = true
@export var show_capsule: bool = true
@export var show_ik_targets: bool = true
@export var show_hud_text: bool = true

var _playground: CharacterPlayground
var _player: CharacterController
var _rig: CharacterRig
var _last_counts: Dictionary = {}
var _refresh_timer: float = 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_playground = get_node_or_null(playground_path) as CharacterPlayground
	if _playground == null and get_parent() != null and get_parent().get_parent() is CharacterPlayground:
		_playground = get_parent().get_parent() as CharacterPlayground
	if _playground != null:
		_player = _playground.get_player()
		if _player != null:
			_rig = _player.get_model_pivot()
		if not _playground.debug_overlay_toggled.is_connected(_on_toggle_requested):
			_playground.debug_overlay_toggled.connect(_on_toggle_requested)
	queue_redraw()


func _on_toggle_requested(enabled: bool) -> void:
	debug_enabled = enabled
	queue_redraw()


func _process(delta: float) -> void:
	if not debug_enabled:
		return
	_refresh_timer += delta
	if _refresh_timer >= 0.05:
		_refresh_timer = 0.0
		queue_redraw()


func set_debug_enabled(enabled: bool) -> CharacterCommandResult:
	debug_enabled = enabled
	_last_counts = {}
	queue_redraw()
	return CharacterCommandResult.accepted(&"debug_overlay", "Debug overlay %s." % ("enabled" if enabled else "disabled"), {"enabled": enabled})


func is_debug_enabled() -> bool:
	return debug_enabled


func _draw() -> void:
	_last_counts = {"drawn": false}
	if not debug_enabled or not is_inside_tree():
		return
	_player = _playground.get_player() if _playground != null else _player
	if _player == null:
		return
	_rig = _player.get_model_pivot()
	var camera := get_viewport().get_camera_3d()
	if camera == null or _rig == null:
		return
	var skeleton_lines := 0
	var skeleton_points := 0
	var chain_lines := 0
	var capsule_lines := 0
	if show_skeleton:
		var skeleton := _rig.get_primary_skeleton()
		if skeleton != null:
			for i in skeleton.get_bone_count():
				var node_3d := skeleton.global_transform * skeleton.get_bone_global_pose(i).origin
				if camera.is_position_behind(node_3d):
					continue
				var p := camera.unproject_position(node_3d)
				draw_circle(p, 2.2, Color(0.52, 0.94, 0.98, 0.9))
				skeleton_points += 1
				var parent := skeleton.get_bone_parent(i)
				if parent >= 0:
					var parent_world := skeleton.global_transform * skeleton.get_bone_global_pose(parent).origin
					if not camera.is_position_behind(parent_world):
						var pp := camera.unproject_position(parent_world)
						draw_line(pp, p, Color(0.36, 0.86, 0.96, 0.62), 1.5, true)
						skeleton_lines += 1
	if show_ik_targets:
		var chains := _rig.GetDebugChains()
		for chain_id in chains:
			var chain: Dictionary = chains[chain_id]
			var target: Vector3 = chain.get("target_world", Vector3.ZERO)
			if not target.is_finite() or camera.is_position_behind(target):
				continue
			var screen := camera.unproject_position(target)
			var color := Color(1.0, 0.72, 0.36, 0.95)
			if String(chain_id).begins_with("foot"):
				color = Color(0.5, 1.0, 0.62, 0.95)
			draw_arc(screen, 10.0, 0.0, TAU, 20, color, 2.0, true)
			draw_line(screen - Vector2(14, 0), screen + Vector2(14, 0), color, 2.0, true)
			draw_line(screen - Vector2(0, 14), screen + Vector2(0, 14), color, 2.0, true)
			var end_bone := String(chain.get("end", ""))
			var skeleton2 := _rig.get_primary_skeleton()
			if skeleton2 != null:
				var end_i := skeleton2.find_bone(end_bone)
				if end_i >= 0:
					var end_world := skeleton2.global_transform * skeleton2.get_bone_global_pose(end_i).origin
					if not camera.is_position_behind(end_world):
						draw_line(camera.unproject_position(end_world), screen, color, 1.6, true)
			chain_lines += 1
	if show_capsule:
		var collision := _player.get_node_or_null("CollisionShape3D") as CollisionShape3D
		if collision != null and collision.shape is CapsuleShape3D:
			var capsule := collision.shape as CapsuleShape3D
			var radius := capsule.radius
			var half_segment := maxf(capsule.height * 0.5 - radius, 0.0)
			var center_world := collision.global_position
			var segments := 20
			for ring: float in [-1.0, 0.0, 1.0]:
				var y: float = half_segment * ring
				var prev_world := Vector3.INF
				var prev_ok := false
				var prev_screen := Vector2.ZERO
				for s in segments + 1:
					var angle := TAU * float(s) / float(segments)
					var point_local := Vector3(cos(angle) * radius, y, sin(angle) * radius)
					var world := center_world + point_local
					var behind := camera.is_position_behind(world)
					var screen := Vector2.ZERO
					var visible_point := false
					if not behind:
						screen = camera.unproject_position(world)
						visible_point = true
					if visible_point and prev_ok:
						draw_line(prev_screen, screen, Color(1.0, 0.48, 0.62, 0.72), 1.4, true)
						capsule_lines += 1
					prev_world = world
					prev_ok = visible_point
					prev_screen = screen
			for s in 4:
				var angle := PI * 0.5 * float(s)
				var bottom := center_world + Vector3(cos(angle) * radius, -half_segment, sin(angle) * radius)
				var top := center_world + Vector3(cos(angle) * radius, half_segment, sin(angle) * radius)
				if not camera.is_position_behind(bottom) and not camera.is_position_behind(top):
					draw_line(camera.unproject_position(bottom), camera.unproject_position(top), Color(1.0, 0.48, 0.62, 0.72), 1.4, true)
					capsule_lines += 1
	if show_hud_text:
		var font := ThemeDB.fallback_font
		if font != null:
			var lines := PackedStringArray()
			lines.append("DEBUG  [F3]  %s  |  tier: %s" % [String(_player.get_state_name()), str(_rig.GetLookTargetPaths().get("manual", false))])
			lines.append("bones: %d/%d   lines: %d   IK chains: %d" % [skeleton_points, _rig.get_primary_skeleton().get_bone_count() if _rig.get_primary_skeleton() != null else 0, skeleton_lines, chain_lines])
			lines.append("capsule lines: %d   guards: %d   clamps: %d" % [capsule_lines, _rig.get_guards().size(), _rig.GetTotalClampCount()])
			var origin := Vector2(16.0, 96.0)
			draw_rect(Rect2(origin - Vector2(8.0, 20.0), Vector2(480.0, 22.0 * lines.size() + 16.0)), Color(0.04, 0.05, 0.08, 0.72), true)
			for i in lines.size():
				draw_string(font, origin + Vector2(0.0, 22.0 * i), lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(0.9, 0.97, 1.0, 0.95))
	_last_counts = {
		"drawn": true,
		"skeleton_points": skeleton_points,
		"skeleton_lines": skeleton_lines,
		"chain_lines": chain_lines,
		"capsule_lines": capsule_lines,
	}


func get_overlay_snapshot() -> Dictionary:
	## Projection counts for tests/debug; works without requiring a rendered frame.
	if not debug_enabled:
		return {"enabled": false, "skeleton_points": 0, "chain_lines": 0}
	_player = _playground.get_player() if _playground != null else _player
	if _player == null:
		return {"enabled": true, "skeleton_points": 0, "chain_lines": 0}
	_rig = _player.get_model_pivot()
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	var skeleton_points := 0
	var chain_lines := 0
	if camera != null and _rig != null:
		var skeleton := _rig.get_primary_skeleton()
		if skeleton != null:
			for i in skeleton.get_bone_count():
				var pos := skeleton.global_transform * skeleton.get_bone_global_pose(i).origin
				if not camera.is_position_behind(pos):
					skeleton_points += 1
		chain_lines = _rig.GetDebugChains().size()
	return {
		"enabled": true,
		"camera_found": camera != null,
		"skeleton_points": skeleton_points,
		"chain_lines": chain_lines,
		"guards": _rig.get_guards().size() if _rig != null else 0,
		"last_draw": _last_counts.duplicate(true),
	}
