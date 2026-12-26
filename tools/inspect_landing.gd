extends SceneTree

## Reproduces landing transitions and prints frame-by-frame physical and animation
## evidence. Run:
##   godot --headless --path . --script res://tools/inspect_landing.gd

var _playground: CharacterPlayground
var _player: CharacterController
var _rig: CharacterRig
var _loco: LocomotionAnimator


func _initialize() -> void:
	var packed := load("res://scenes/character_playground.tscn") as PackedScene
	_playground = packed.instantiate() as CharacterPlayground
	root.add_child(_playground)
	for i in 3:
		await process_frame
	for i in 12:
		await physics_frame
	_player = _playground.get_player()
	_rig = _player.get_model_pivot()
	_loco = _player.get_locomotion()
	await _inspect_clips()
	for scenario in ["idle_jump", "walk_jump_hold", "run_jump_hold", "run_jump_release_air", "walk_land_hard"]:
		await _run_scenario(scenario)
	quit(0)


func _inspect_clips() -> void:
	var ap := _rig.get_animation_player()
	var sk := _rig.get_primary_skeleton()
	for clip_name in [&"Idle", &"Walk", &"Walk_Start", &"Walk_Stop_Left", &"Walk_Stop_Right"]:
		var anim := ap.get_animation(clip_name)
		print("CLIP %s len=%.3f loop=%s tracks=%d" % [String(clip_name), anim.length, str(anim.loop_mode), anim.get_track_count()])
		for ti in anim.get_track_count():
			var path := String(anim.track_get_path(ti))
			if path.contains("Root") and anim.track_get_type(ti) == Animation.TYPE_POSITION_3D:
				var first: Vector3 = anim.track_get_key_value(ti, 0)
				var last: Vector3 = anim.track_get_key_value(ti, anim.track_get_key_count(ti) - 1)
				var max_delta := 0.0
				for ki in anim.track_get_key_count(ti):
					var v: Vector3 = anim.track_get_key_value(ti, ki)
					max_delta = maxf(max_delta, v.distance_to(first))
				if max_delta > 0.002:
					print("  ROOT MOTION %s keys=%d first=%s last=%s max_delta=%.4f" % [path, anim.track_get_key_count(ti), str(first), str(last), max_delta])
		for ti in anim.get_track_count():
			var path2 := String(anim.track_get_path(ti))
			if path2.contains("FootstepPlayer") or path2.contains("method"):
				pass


func _run_scenario(scenario: String) -> void:
	_playground.safe_reset()
	await _settle()
	var cfg := _player.movement_config.duplicate(true) as CharacterMovementConfig
	cfg.can_move = true
	_player.ApplyMovementConfig(cfg)
	var hold_forward := scenario in ["walk_jump_hold", "run_jump_hold", "run_jump_release_air", "walk_land_hard"]
	var run := scenario in ["run_jump_hold", "run_jump_release_air", "walk_land_hard"]
	if scenario == "walk_land_hard":
		_player.TeleportTo(Vector3(-3.0, 0.02, 5.5), 0.0)
		await _settle()
		_player.Move(Vector3(0, 0, 1), _player.movement_config.run_speed)
		for i in 25:
			await physics_frame
		_player.Face(Vector3(0, 0, 1))
		_player._dash_timer = 0.0
		var res_land := _player.TeleportTo(Vector3(_player.global_position.x, 2.2, _player.global_position.z), 0.0)
		if not res_land.is_ok():
			pass
		await physics_frame
		_player.Move(Vector3(0, 0, 1), _player.movement_config.run_speed)
	else:
		_player.Move(Vector3(0, 0, 1), _player.movement_config.run_speed if run else _player.movement_config.walk_speed)
		for i in (30 if run else 24):
			await physics_frame
	var jump_res := _player.Jump()
	print("\nSCENARIO %s jump=%s pos=%s speed=%.2f anim=%s state=%s" % [scenario, jump_res.reason, str(_player.global_position), _player.get_horizontal_speed(), String(_loco.get_current_animation()), String(_player.get_state_name())])
	var jumped_logged := false
	var land_tick := -1
	var prev_anim := String(_loco.get_current_animation())
	var prev_state := String(_player.get_state_name())
	for tick in 180:
		await physics_frame
		if scenario == "run_jump_release_air" and not jumped_logged and not _player.is_on_floor() and _player.global_position.y > 0.5:
			_player.Stop()
			jumped_logged = true
		if hold_forward and scenario != "run_jump_release_air":
			# Input adapters normally re-issue Move every physics tick; public API intent persists.
			pass
		var anim := String(_loco.get_current_animation())
		var state := String(_player.get_state_name())
		var guard := _rig.get_guards()[0] if not _rig.get_guards().is_empty() else null
		var clamps := _rig.GetTotalClampCount()
		if land_tick < 0 and _player.is_on_floor():
			land_tick = tick
		var interesting := tick < 4 or anim != prev_anim or state != prev_state or (land_tick >= 0 and tick - land_tick < 26) or (tick % 12 == 0 and land_tick < 0)
		if interesting:
			var normal := _player.get_floor_normal()
			var pose_info := _pose_sample()
			print("  t=%3d floor=%s normal.y=%.2f pos=(%.2f,%.3f,%.2f) hspd=%.2f vy=%.2f state=%s anim=%s pos=%.2f speed=%.2f clamps=%d root=%s pelvisY=%.3f footY=%s" % [
				tick, str(_player.is_on_floor()), normal.y, _player.global_position.x, _player.global_position.y, _player.global_position.z,
				_player.get_horizontal_speed(), _player.velocity.y, state, anim, _loco._animation_player.current_animation_position,
				_loco.get_cycle_speed_scale(), clamps, str(pose_info.get("root_pos", Vector3.ZERO)), float(pose_info.get("pelvis_y", 0.0)), str(pose_info.get("foot_y", []))])
		prev_anim = anim
		prev_state = state
		if land_tick >= 0 and tick > land_tick + 60 and _player.get_horizontal_speed() < 0.03 and state == "idle":
			break
	print("  END pos=%s hspd=%.2f floor=%s anim=%s" % [str(_player.global_position), _player.get_horizontal_speed(), str(_player.is_on_floor()), String(_loco.get_current_animation())])


func _settle() -> void:
	_player.Stop()
	for i in 6:
		await physics_frame


func _pose_sample() -> Dictionary:
	var sk := _rig.get_primary_skeleton()
	if sk == null:
		return {}
	var root_i := sk.find_bone("Root")
	var pelvis_i := sk.find_bone("Pelvis")
	var fl_i := sk.find_bone("Foot.L")
	var fr_i := sk.find_bone("Foot.R")
	var xf := sk.global_transform
	return {
		"root_pos": sk.get_bone_pose_position(root_i),
		"pelvis_y": (xf * sk.get_bone_global_pose(pelvis_i).origin).y,
		"foot_y": [(xf * sk.get_bone_global_pose(fl_i).origin).y, (xf * sk.get_bone_global_pose(fr_i).origin).y],
	}
