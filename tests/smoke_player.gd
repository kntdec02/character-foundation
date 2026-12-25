extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	print("SMOKE: loading player scene")
	var packed: PackedScene = load("res://scenes/player_character.tscn")
	if packed == null:
		print("SMOKE: failed to load scene")
		quit(1)
		return
	var player = packed.instantiate()
	root.add_child(player)
	for i in 8:
		await process_frame
	print("SMOKE: children=", player.get_children())
	var rig = player.get_node("ModelPivot")
	var appearance = player.get_node("Appearance")
	var perf = player.get_node("Performance")
	print("SMOKE: rig guards=", rig.get_guards().size(), " skeletons=", rig.get_skeletons().size() if rig.has_method("get_skeletons") else "n/a")
	print("SMOKE: anim=", player.get_locomotion().get_current_animation())
	print("SMOKE: appearance state=", appearance.get_state())
	print("SMOKE: perf tier=", perf.get_tier(), " stats=", perf.sample_now())
	print("SMOKE: PASS player")
	quit(0)
