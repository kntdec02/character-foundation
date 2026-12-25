extends SceneTree

## Developer helper. Prints members of engine classes that the character
## foundation integrates with. Run:
##   godot --headless --path . --script res://tools/api_probe.gd -- ClassName ...

func _initialize() -> void:
	var classes := OS.get_cmdline_user_args()
	if classes.is_empty():
		classes = PackedStringArray([
			"SkeletonModifier3D", "Skeleton3D", "LookAtModifier3D",
			"SpringBoneSimulator3D", "IKModifier3D", "ChainIK3D"
		])
	for cls in classes:
		if not ClassDB.class_exists(cls):
			print("== %s : MISSING" % cls)
			continue
		print("== %s extends %s" % [cls, ClassDB.get_parent_class(cls)])
		var names: Array[String] = []
		for m in ClassDB.class_get_method_list(cls, true):
			names.append(m["name"])
		names.sort()
		print("  methods: %s" % ", ".join(names))
		names.clear()
		for p in ClassDB.class_get_property_list(cls, true):
			names.append(p["name"])
		names.sort()
		print("  props: %s" % ", ".join(names))
		names.clear()
		for s in ClassDB.class_get_signal_list(cls, true):
			names.append(s["name"])
		names.sort()
		print("  signals: %s" % ", ".join(names))
		names.clear()
		for e in ClassDB.class_get_enum_list(cls, true):
			names.append(e)
		names.sort()
		print("  enums: %s" % ", ".join(names))
	quit(0)
