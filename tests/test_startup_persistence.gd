extends SceneTree

## Run write/read/invalid in separate Godot processes with the same isolated
## XDG_DATA_HOME and CHARACTER_STARTUP_TEST_ROOT. Never touches a real user save.
var failed := false


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, label: String) -> void:
	if not condition:
		failed = true
		print("STARTUP FAIL: ", label)


func _run() -> void:
	var sandbox := OS.get_environment("CHARACTER_STARTUP_TEST_ROOT").trim_suffix("/")
	var args := OS.get_cmdline_user_args()
	if sandbox.is_empty() or not OS.get_user_data_dir().begins_with(sandbox + "/") or args.size() != 1:
		print("STARTUP FAIL: requires isolated user directory and write/read/invalid argument")
		quit(1)
		return
	var phase := args[0]
	var scene := (load("res://scenes/character_playground.tscn") as PackedScene).instantiate() as CharacterPlayground
	root.add_child(scene)
	for i in 5:
		await process_frame
	var app := scene.get_player().get_node("Appearance") as AppearanceManager
	var rig := scene.get_player().get_model_pivot()
	match phase:
		"write":
			_check(app.get_startup_save_status() == "defaults", "initial boot uses defaults")
			_check(app.SetItemVisible(&"upper_cape", false).is_ok(), "hide cape")
			_check(app.SetItemVisible(&"eye_highlights", false).is_ok(), "hide eye highlights")
			_check(app.SetItemVisible(&"accessory_ribbon", false).is_ok(), "hide ribbon")
			_check(app.Equip(&"accessory", &"test_ribbon_crimson").is_ok(), "equip ribbon")
			_check(app.SetColor(&"hair", Color(0.7, 0.5, 0.9)).is_ok(), "tint hair")
			_check(app.Save().is_ok(), "save for next process")
		"read":
			_check(app.get_startup_save_status() == "loaded", "fresh process automatically loads save")
			_check(not app.is_item_visible(&"upper_cape") and not app.is_item_visible(&"eye_highlights"), "saved part visibility restored")
			var cape := rig.get_visuals().find_child("Cloth_Highpoly_005", true, false) as MeshInstance3D
			_check(not cape.visible and rig.get_material_manager().get_hidden_surface_count() == 2, "saved visibility applied to actual mesh and surfaces")
			_check(app.get_color(&"hair").is_equal_approx(Color(0.7, 0.5, 0.9)), "hair tint restored")
			_check(app.get_equipped(&"accessory") == &"test_ribbon_crimson" and app.get_accessory_meshes().size() == 10, "equipment restored")
			for mesh in app.get_accessory_meshes():
				_check(not mesh.visible, "restored ribbon remains hidden")
			var invalid_save := FileAccess.open(AppearanceManager.DEFAULT_SAVE_PATH, FileAccess.WRITE)
			_check(invalid_save != null, "open malformed-save fixture")
			if invalid_save != null:
				invalid_save.store_string("{invalid JSON")
				invalid_save.close()
		"invalid":
			_check(app.get_startup_save_status() == "invalid_save", "malformed save reported on boot")
			_check(app.is_item_visible(&"character") and app.get_equipped(&"accessory") == &"none", "malformed save falls back to defaults")
			_check(rig.get_material_manager().get_hidden_surface_count() == 0, "default surfaces restored")
			DirAccess.remove_absolute(ProjectSettings.globalize_path(AppearanceManager.DEFAULT_SAVE_PATH))
		_:
			_check(false, "unknown phase")
	scene.queue_free()
	await process_frame
	if not failed:
		print("STARTUP: PASS ", phase)
	quit(1 if failed else 0)
