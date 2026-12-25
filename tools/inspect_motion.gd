extends SceneTree

## Headless motion audit. Samples the existing clips and reports the largest
## local-pose deviations from rest for anatomy-relevant bones so guardrail
## defaults can be chosen from evidence instead of guesses.
##   godot --headless --path . --script res://tools/inspect_motion.gd

const WATCH := [
	"Neck", "Head", "Ribcage", "Waist",
	"Shoulder.L", "Upper_Arm.L", "Lower_Arm.L", "Hand.L",
	"Shoulder.R", "Upper_Arm.R", "Lower_Arm.R", "Hand.R",
	"Tigh.L", "Shin.L", "Foot.L", "Tigh.R", "Shin.R", "Foot.R",
	"Mch_Eye.L", "Mch_Eye.R",
]

# Rotation axes observed in the clips for the hinge joints, in bone rest-local space.
const AXES := {
	"Lower_Arm.L": Vector3(0.548068, 0.0, 0.836434),
	"Lower_Arm.R": Vector3(0.548068, 0.0, -0.836434),
	"Shin.L": Vector3(-0.99269, 0.0, -0.12069),
	"Shin.R": Vector3(-0.99269, 0.0, 0.12069),
}

func _initialize() -> void:
	var scene := (load("res://scenes/rosalie_blackwood.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	await process_frame
	var ap := scene.get_node("AnimationPlayer") as AnimationPlayer
	var skel := scene.get_node("Armature/Skeleton3D") as Skeleton3D

	for anim_name in ["Idle", "Walk", "Walk_Start", "Walk_Stop_Left", "Walk_Stop_Right"]:
		var anim := ap.get_animation(anim_name)
		var max_angle := {}
		var signed_min := {}
		var signed_max := {}
		for ti in anim.get_track_count():
			var path := str(anim.track_get_path(ti))
			if not path.begins_with("Armature/Skeleton3D:"):
				continue
			var bone := path.get_slice(":", 1)
			if not WATCH.has(bone):
				continue
			var rest_q := skel.get_bone_rest(skel.find_bone(bone)).basis.get_rotation_quaternion()
			var keys := anim.track_get_key_count(ti)
			for ki in keys:
				var key: Variant = anim.track_get_key_value(ti, ki)
				if not (key is Quaternion):
					continue
				var delta: Quaternion = rest_q.inverse() * (key as Quaternion)
				delta = delta.normalized()
				if delta.w < 0.0:
					delta = -delta
				var ang := delta.get_angle()
				if ang > float(max_angle.get(bone, 0.0)):
					max_angle[bone] = ang
				if AXES.has(bone):
					var v := Vector3(delta.x, delta.y, delta.z)
					var axis: Vector3 = AXES[bone]
					var signed := 2.0 * atan2(v.dot(axis), delta.w)
					signed_min[bone] = minf(float(signed_min.get(bone, 0.0)), signed)
					signed_max[bone] = maxf(float(signed_max.get(bone, 0.0)), signed)
		print("== CLIP %s" % anim_name)
		for bone in WATCH:
			if max_angle.has(bone):
				var extra := ""
				if signed_min.has(bone):
					extra = " hinge_range_deg=[%.1f, %.1f]" % [rad_to_deg(signed_min[bone]), rad_to_deg(signed_max[bone])]
				print("  %s max_delta_deg=%.1f%s" % [bone, rad_to_deg(max_angle[bone]), extra])

	scene.queue_free()
	await process_frame
	quit(0)
