extends SceneTree

## Reproducible landing diagnostic for the real playground player. Run:
##   godot --headless --path . --script res://tools/inspect_landing.gd
## Each scenario starts from the playground safe reset, uses public movement/
## jump APIs, and logs contact, velocity, normal, balance, animation, guardrail
## and optional timing data. Headless host timing is not Android frame pacing.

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
	_player.collect_timing_diagnostics = true
	print("HOST_DIAGNOSTICS character=%s definition=%s" % [
		String(_player.get_character_definition().character_id),
		JSON.stringify(_player.get_definition_diagnostics().get("controller_definition", {}))])
	var scenarios := [
		"idle_jump",
		"walk_jump_hold",
		"run_jump_hold",
		"run_jump_release_air",
		"run_hard_drop_hold",
	]
	for scenario in scenarios:
		await _run_scenario(scenario)
	print("\nSUMMARY: completed %d controlled landing scenarios." % scenarios.size())
	quit(0)


func _settle() -> void:
	_player.Stop()
	for i in 6:
		await physics_frame


func _wait_for_ground_speed(gait: StringName, target_speed: float) -> void:
	for i in 90:
		await physics_frame
		if _player.get_horizontal_speed() >= target_speed - 0.08:
			return


func _run_scenario(scenario: String) -> void:
	_playground.safe_reset()
	await _settle()
	_player.reset_timing_diagnostics()
	var cfg := _player.movement_config
	var direction := Vector3(1, 0, 0)
	var run := scenario in ["run_jump_hold", "run_jump_release_air", "run_hard_drop_hold"]
	var moving := scenario != "idle_jump"
	var gait: StringName = &"run" if run else &"walk"
	if moving:
		_player.MoveWithGait(direction, gait, 1.0)
		await _wait_for_ground_speed(gait, cfg.run_speed if run else cfg.walk_speed)
	var pre_speed := _player.get_horizontal_speed()
	var pre_anim := _loco.get_current_animation()
	var jump_res := CharacterCommandResult.accepted(&"not_jumped")
	if scenario == "run_hard_drop_hold":
		# TeleportTo clears velocity/intent by design; re-issue run intent in the
		# air so this measures a moving hard impact (~3.6 m fall to flat floor).
		_player.TeleportTo(_player.global_position + Vector3(0.0, 3.6, 0.0), 0.0)
		_player.MoveWithGait(direction, gait, 1.0)
		await physics_frame
		jump_res = CharacterCommandResult.accepted(&"airborne_drop", "Dropped without a jump impulse.")
	else:
		jump_res = _player.Jump()
	print("\nSCENARIO %s setup_speed=%.2f setup_anim=%s launch=%s result=%s" % [
		scenario, pre_speed, String(pre_anim), String(jump_res.reason), String(jump_res.message)])
	var released_air := false
	var post_stop_issued := false
	var airborne := not _player.is_on_floor()
	var land_tick := -1
	var prev_anim := String(_loco.get_current_animation())
	var prev_state := String(_player.get_state_name())
	var prev_balance := String(_player.get_balance_controller().get_state_name())
	var peak_impact := 0.0
	var landing_logged := false
	for tick in 240:
		await physics_frame
		if scenario == "run_jump_release_air" and not released_air and not _player.is_on_floor() and _player.velocity.y < 0.5:
			_player.Stop()
			released_air = true
			print("  t=%3d release_air: Stop() requested while vy=%.2f hspd=%.2f" % [
				tick, _player.velocity.y, _player.get_horizontal_speed()])
		if not _player.is_on_floor():
			airborne = true
		elif airborne and landing_logged == false:
			airborne = false
			land_tick = tick
			landing_logged = true
		var snapshot := _player.get_physical_snapshot()
		var state := String(_player.get_state_name())
		var anim := String(_loco.get_current_animation())
		var balance := String(_player.get_balance_controller().get_state_name())
		peak_impact = maxf(peak_impact, float(snapshot.get("impact_speed", 0.0)))
		if landing_logged and land_tick == tick:
			var landing: Dictionary = _player.get_last_landing()
			print("  LAND t=%3d kind=%s impact=%.2f balance=%s scale=%.2f compression=%.2f recovery=%.2fs reason=%s" % [
				tick, String(landing.get("kind", &"none")), float(landing.get("impact_speed", 0.0)),
				balance, float(snapshot.get("balance_control_scale", 1.0)),
				float(snapshot.get("balance_compression", 0.0)),
				float(snapshot.get("recovery_remaining", 0.0)), String(landing.get("reason", ""))])
		var changed := anim != prev_anim or state != prev_state or balance != prev_balance
		var near_landing := land_tick >= 0 and tick - land_tick <= 34
		var interesting := tick < 2 or changed or near_landing or (tick % 15 == 0 and land_tick < 0)
		if interesting:
			var normal: Vector3 = snapshot.get("floor_normal", Vector3.UP) as Vector3
			var feet: Dictionary = snapshot.get("feet", {}) as Dictionary
			var shape: Dictionary = snapshot.get("collision_shape", {}) as Dictionary
			var foot_left: Dictionary = feet.get("left", {}) as Dictionary
			var foot_right: Dictionary = feet.get("right", {}) as Dictionary
			var pose := _pose_sample()
			print("  t=%3d contact=%s normal=(%.2f,%.2f,%.2f) slope=%.1f vel=(h%.2f,v%.2f) state=%s anim=%s pos=%.2f scale=%.2f bal=%s x%.2f land=%s clamps=%d capsule=%.2fx%.2f feet=%s/%s pelvisY=%.3f footY=%s" % [
				tick, "ground" if bool(snapshot.get("grounded", false)) else "air",
				normal.x, normal.y, normal.z, float(snapshot.get("slope_degrees", 0.0)),
				float(snapshot.get("horizontal_speed", 0.0)), float(snapshot.get("vertical_speed", 0.0)),
				state, anim, _loco._animation_player.current_animation_position if _loco._animation_player != null else 0.0,
				_loco.get_cycle_speed_scale(), balance, float(snapshot.get("balance_control_scale", 1.0)),
				String(snapshot.get("landing_kind", &"none")), int(snapshot.get("total_joint_clamps", 0)),
				float(shape.get("radius", 0.0)), float(shape.get("height", 0.0)),
				"hit" if bool(foot_left.get("ground_probe_hit", false)) else "off",
				"hit" if bool(foot_right.get("ground_probe_hit", false)) else "off",
				float(pose.get("pelvis_y", 0.0)), str(pose.get("foot_y", []))])
		if land_tick >= 0 and tick == land_tick + 24 and not post_stop_issued and moving and scenario != "run_jump_release_air":
			_player.Stop()
			post_stop_issued = true
			print("  t=%3d post_landing_stop: Stop() requested after 24 held landing frames" % tick)
		prev_anim = anim
		prev_state = state
		prev_balance = balance
		if land_tick >= 0 and tick >= land_tick + 65 and _player.get_horizontal_speed() < 0.05 and state == "idle" and balance == "stable":
			break
	var final_snapshot := _player.get_physical_snapshot()
	var timing: Dictionary = _player.get_timing_diagnostics()
	var orientation: Dictionary = final_snapshot.get("orientation", {}) as Dictionary
	var violations: Dictionary = final_snapshot.get("joint_violations", {}) as Dictionary
	print("  END contact=%s pos=(%.2f,%.3f,%.2f) speed=%.2f anim=%s state=%s balance=%s peak_impact=%.2f up_axis=%s violations=%s timing_avg=%.1fus timing_max=%.1fus samples=%d" % [
		"ground" if bool(final_snapshot.get("grounded", false)) else "air",
		_player.global_position.x, _player.global_position.y, _player.global_position.z,
		_player.get_horizontal_speed(), String(_loco.get_current_animation()), String(_player.get_state_name()),
		String(_player.get_balance_controller().get_state_name()), peak_impact,
		str(orientation.get("up_axis", Vector3.ZERO)), JSON.stringify(violations),
		float(timing.get("avg_physics_usec", 0.0)), float(timing.get("max_physics_usec", 0.0)),
		int(timing.get("samples", 0))])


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
