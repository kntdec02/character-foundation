extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	print("SMOKE: loading playground scene")
	var packed: PackedScene = load("res://scenes/character_playground.tscn")
	if packed == null:
		print("SMOKE: failed to load scene")
		quit(1)
		return
	var playground = packed.instantiate()
	root.add_child(playground)
	for i in 12:
		await process_frame
	var player = playground.get_player()
	var ui = playground.get_ui()
	var overlay = playground.get_debug_overlay()
	print("SMOKE: player=", player != null, " ui=", ui != null, " overlay=", overlay != null)
	print("SMOKE: player pos=", player.global_position, " state=", player.get_state_name(), " anim=", player.get_locomotion().get_current_animation())
	print("SMOKE: world built=", playground.get_world().get_child_count(), " children")
	print("SMOKE: ui root children=", ui.get_root().get_child_count() if ui != null else -1)
	print("SMOKE: tab=", ui.get_active_tab(), " banner=", ui.get_banner_text())
	print("SMOKE: panel rect=", ui.get_panel().get_global_rect() if ui != null else Rect2())
	print("SMOKE: overlay snap=", overlay.get_overlay_snapshot() if overlay != null else {})
	print("SMOKE: appearance=", player.get_node("Appearance").get_state())
	print("SMOKE: stats=", player.get_node("Performance").sample_now())
	print("SMOKE: PASS playground")
	quit(0)
