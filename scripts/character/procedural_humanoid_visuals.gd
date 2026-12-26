class_name ProceduralHumanoidVisuals
extends Node3D

## Self-contained, legitimately generated humanoid mannequin used as the
## second character configuration for universal-foundation validation. It is a
## real Skeleton3D (25 bones, names and proportions deliberately different from
## Rosalie), bone-attached primitive meshes and a code-authored AnimationPlayer
## library with idle/walk/start/stop/run/sprint/air/landing clips.
##
## Built at runtime so the repository carries only a tiny scene and this script;
## no external/ripped assets are involved.

const SKELETON_NAME: StringName = &"ScoutSkeleton"
const ANIMATION_PLAYER_NAME: StringName = &"AnimationPlayer"

const BONE_DEFS: Array[Dictionary] = [
	{"name": "Root", "parent": "", "origin": Vector3(0.0, 0.0, 0.0)},
	{"name": "Torso", "parent": "Root", "origin": Vector3(0.0, 0.70, 0.0)},
	{"name": "Pelvis", "parent": "Torso", "origin": Vector3(0.0, -0.04, 0.0)},
	{"name": "Waist", "parent": "Torso", "origin": Vector3(0.0, 0.09, 0.0)},
	{"name": "Ribcage", "parent": "Waist", "origin": Vector3(0.0, 0.14, 0.0)},
	{"name": "Neck", "parent": "Ribcage", "origin": Vector3(0.0, 0.16, 0.0)},
	{"name": "Head", "parent": "Neck", "origin": Vector3(0.0, 0.10, 0.0)},
	{"name": "Eye_L", "parent": "Head", "origin": Vector3(0.04, 0.09, 0.095)},
	{"name": "Eye_R", "parent": "Head", "origin": Vector3(-0.04, 0.09, 0.095)},
	{"name": "Shoulder_L", "parent": "Ribcage", "origin": Vector3(0.10, 0.12, 0.0)},
	{"name": "UpperArm_L", "parent": "Shoulder_L", "origin": Vector3(0.11, 0.0, 0.0)},
	{"name": "Forearm_L", "parent": "UpperArm_L", "origin": Vector3(0.0, -0.24, 0.0)},
	{"name": "Palm_L", "parent": "Forearm_L", "origin": Vector3(0.0, -0.22, 0.0)},
	{"name": "Shoulder_R", "parent": "Ribcage", "origin": Vector3(-0.10, 0.12, 0.0)},
	{"name": "UpperArm_R", "parent": "Shoulder_R", "origin": Vector3(-0.11, 0.0, 0.0)},
	{"name": "Forearm_R", "parent": "UpperArm_R", "origin": Vector3(0.0, -0.24, 0.0)},
	{"name": "Palm_R", "parent": "Forearm_R", "origin": Vector3(0.0, -0.22, 0.0)},
	{"name": "Thigh_L", "parent": "Pelvis", "origin": Vector3(0.11, -0.02, 0.0)},
	{"name": "Calf_L", "parent": "Thigh_L", "origin": Vector3(0.0, -0.30, 0.0)},
	{"name": "Ankle_L", "parent": "Calf_L", "origin": Vector3(0.0, -0.28, 0.0)},
	{"name": "Toe_L", "parent": "Ankle_L", "origin": Vector3(0.0, -0.03, 0.11)},
	{"name": "Thigh_R", "parent": "Pelvis", "origin": Vector3(-0.11, -0.02, 0.0)},
	{"name": "Calf_R", "parent": "Thigh_R", "origin": Vector3(0.0, -0.30, 0.0)},
	{"name": "Ankle_R", "parent": "Calf_R", "origin": Vector3(0.0, -0.28, 0.0)},
	{"name": "Toe_R", "parent": "Ankle_R", "origin": Vector3(0.0, -0.03, 0.11)},
]

const BODY_COLOR := Color(0.25, 0.55, 0.72, 1.0)
const LIMB_COLOR := Color(0.34, 0.68, 0.80, 1.0)
const JOINT_COLOR := Color(0.95, 0.68, 0.26, 1.0)
const HEAD_COLOR := Color(0.92, 0.78, 0.62, 1.0)
const EYE_COLOR := Color(0.08, 0.12, 0.18, 1.0)

var _skeleton: Skeleton3D
var _animation_player: AnimationPlayer
var _materials: Dictionary = {}


func _ready() -> void:
	_build_visuals()


func _build_visuals() -> void:
	if _skeleton != null:
		return
	_materials = {
		"body": _make_material(BODY_COLOR, 0.72, 0.05),
		"limb": _make_material(LIMB_COLOR, 0.68, 0.05),
		"joint": _make_material(JOINT_COLOR, 0.55, 0.15),
		"head": _make_material(HEAD_COLOR, 0.76, 0.02),
		"eye": _make_material(EYE_COLOR, 0.25, 0.1),
	}
	_skeleton = Skeleton3D.new()
	_skeleton.name = SKELETON_NAME
	_skeleton.animate_physical_bones = false
	add_child(_skeleton)
	for bone_def in BONE_DEFS:
		_skeleton.add_bone(String(bone_def["name"]))
	for idx in BONE_DEFS.size():
		var bone_def := BONE_DEFS[idx]
		var parent_name := String(bone_def["parent"])
		var parent_idx := _skeleton.find_bone(parent_name) if parent_name != "" else -1
		_skeleton.set_bone_parent(idx, parent_idx)
		var origin: Vector3 = bone_def["origin"]
		_skeleton.set_bone_rest(idx, Transform3D(Basis.IDENTITY, origin))
	_skeleton.reset_bone_poses()
	_build_meshes()
	_build_animations()


func _build_meshes() -> void:
	_attach_capsule("Torso", "body", Vector3(0.0, 0.02, 0.0), 0.125, 0.27, 0.0)
	_attach_capsule("Pelvis", "joint", Vector3.ZERO, 0.12, 0.18, 0.0)
	_attach_capsule("Waist", "body", Vector3(0.0, 0.055, 0.0), 0.095, 0.18, 0.0)
	_attach_capsule("Ribcage", "body", Vector3(0.0, 0.075, 0.0), 0.14, 0.25, 0.0)
	_attach_capsule("Neck", "head", Vector3(0.0, 0.045, 0.0), 0.045, 0.13, 0.0)
	_attach_sphere("Head", "head", Vector3(0.0, 0.09, 0.0), 0.11)
	_attach_sphere("Eye_L", "eye", Vector3.ZERO, 0.018)
	_attach_sphere("Eye_R", "eye", Vector3.ZERO, 0.018)
	for side in [["L", 1.0], ["R", -1.0]]:
		var suffix := String(side[0])
		var sign_x := float(side[1])
		_attach_capsule("Shoulder_" + suffix, "joint", Vector3(sign_x * 0.055, 0.0, 0.0), 0.05, 0.16, PI * 0.5)
		_attach_capsule("UpperArm_" + suffix, "limb", Vector3(0.0, -0.10, 0.0), 0.048, 0.24, 0.0)
		_attach_capsule("Forearm_" + suffix, "limb", Vector3(0.0, -0.10, 0.0), 0.039, 0.22, 0.0)
		_attach_capsule("Palm_" + suffix, "joint", Vector3(0.0, -0.045, 0.0), 0.042, 0.10, 0.0)
		_attach_capsule("Thigh_" + suffix, "limb", Vector3(0.0, -0.15, 0.0), 0.064, 0.30, 0.0)
		_attach_capsule("Calf_" + suffix, "limb", Vector3(0.0, -0.14, 0.0), 0.052, 0.28, 0.0)
		_attach_box("Ankle_" + suffix, "joint", Vector3(0.0, -0.028, 0.055), Vector3(0.105, 0.07, 0.23))


func _make_material(color: Color, roughness: float, metallic: float) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = roughness
	material.metallic = metallic
	return material


func _make_attachment(bone_name: String) -> BoneAttachment3D:
	var attachment := BoneAttachment3D.new()
	attachment.name = StringName(bone_name + "_Attachment")
	_skeleton.add_child(attachment)
	var bone_idx := _skeleton.find_bone(bone_name)
	attachment.bone_idx = bone_idx
	attachment.bone_name = StringName(bone_name)
	return attachment


func _attach_capsule(bone_name: String, material_key: String, position: Vector3,
		radius: float, height: float, z_rotation: float) -> void:
	var attachment := _make_attachment(bone_name)
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = StringName(bone_name + "_Mesh")
	var capsule := CapsuleMesh.new()
	capsule.radius = radius
	capsule.height = maxf(height, radius * 2.0)
	mesh_instance.mesh = capsule
	mesh_instance.material_override = _materials[material_key] as Material
	mesh_instance.position = position
	mesh_instance.rotation.z = z_rotation
	attachment.add_child(mesh_instance)


func _attach_sphere(bone_name: String, material_key: String, position: Vector3, radius: float) -> void:
	var attachment := _make_attachment(bone_name)
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = StringName(bone_name + "_Mesh")
	var sphere := SphereMesh.new()
	sphere.radius = radius
	sphere.height = radius * 2.0
	sphere.radial_segments = 16
	sphere.rings = 8
	mesh_instance.mesh = sphere
	mesh_instance.material_override = _materials[material_key] as Material
	mesh_instance.position = position
	attachment.add_child(mesh_instance)


func _attach_box(bone_name: String, material_key: String, position: Vector3, size: Vector3) -> void:
	var attachment := _make_attachment(bone_name)
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = StringName(bone_name + "_Mesh")
	var box := BoxMesh.new()
	box.size = size
	mesh_instance.mesh = box
	mesh_instance.material_override = _materials[material_key] as Material
	mesh_instance.position = position
	attachment.add_child(mesh_instance)


func _build_animations() -> void:
	_animation_player = AnimationPlayer.new()
	_animation_player.name = ANIMATION_PLAYER_NAME
	_animation_player.root_node = NodePath("..")
	add_child(_animation_player)
	var library := AnimationLibrary.new()
	library.add_animation(&"Scout_Idle", _make_idle_animation())
	library.add_animation(&"Scout_Walk", _make_cycle_animation(0.90, 0.42, 0.44, 0.30, 0.07))
	library.add_animation(&"Scout_Run", _make_cycle_animation(0.68, 0.64, 0.72, 0.52, 0.13))
	library.add_animation(&"Scout_Sprint", _make_cycle_animation(0.52, 0.82, 0.92, 0.70, 0.20))
	library.add_animation(&"Scout_Walk_Start", _make_transition_animation(0.32, 0.42, Vector3(0.10, 0.0, 0.0)))
	library.add_animation(&"Scout_Walk_Stop_L", _make_stop_animation(0.42, -0.22, 0.28))
	library.add_animation(&"Scout_Walk_Stop_R", _make_stop_animation(0.42, 0.22, -0.28))
	library.add_animation(&"Scout_Jump", _make_air_animation())
	library.add_animation(&"Scout_Land", _make_landing_animation())
	_animation_player.add_animation_library(&"", library)


func _new_animation(length: float, looping: bool) -> Animation:
	var animation := Animation.new()
	animation.length = length
	animation.loop_mode = Animation.LOOP_LINEAR if looping else Animation.LOOP_NONE
	return animation


func _track_rot(animation: Animation, bone_name: String, keys: Array) -> void:
	var track := animation.add_track(Animation.TYPE_ROTATION_3D)
	animation.track_set_path(track, NodePath("%s:%s" % [String(SKELETON_NAME), bone_name]))
	animation.track_set_interpolation_type(track, Animation.INTERPOLATION_LINEAR)
	for key in keys:
		var key_time: float = key[0]
		var key_quat: Quaternion = key[1]
		animation.rotation_track_insert_key(track, key_time, key_quat.normalized())


static func _qx(angle: float) -> Quaternion:
	return Quaternion(Vector3.RIGHT, angle)


static func _qy(angle: float) -> Quaternion:
	return Quaternion(Vector3.UP, angle)


static func _qz(angle: float) -> Quaternion:
	return Quaternion(Vector3.BACK, angle)


func _make_idle_animation() -> Animation:
	var animation := _new_animation(2.4, true)
	_track_rot(animation, "Ribcage", [[0.0, Quaternion.IDENTITY], [0.6, _qx(0.025)], [1.2, Quaternion.IDENTITY], [1.8, _qx(-0.025)], [2.4, Quaternion.IDENTITY]])
	_track_rot(animation, "Head", [[0.0, Quaternion.IDENTITY], [0.6, _qx(-0.02) * _qy(0.03)], [1.2, Quaternion.IDENTITY], [1.8, _qx(0.015) * _qy(-0.03)], [2.4, Quaternion.IDENTITY]])
	_track_rot(animation, "UpperArm_L", [[0.0, Quaternion.IDENTITY], [1.2, _qx(0.02)], [2.4, Quaternion.IDENTITY]])
	_track_rot(animation, "UpperArm_R", [[0.0, Quaternion.IDENTITY], [1.2, _qx(-0.02)], [2.4, Quaternion.IDENTITY]])
	# Explicit rest tracks on every animated bone make crossfades blend from
	# rest instead of snapping when a newly played clip introduces a leg/arm track.
	for bone_name in ["Thigh_L", "Thigh_R", "Calf_L", "Calf_R", "Forearm_L", "Forearm_R"]:
		_track_rot(animation, String(bone_name), [[0.0, Quaternion.IDENTITY], [2.4, Quaternion.IDENTITY]])
	return animation


func _make_cycle_animation(length: float, thigh: float, knee: float, arm: float, lean: float) -> Animation:
	var animation := _new_animation(length, true)
	var keys: Dictionary = {}
	for bone_name in ["Thigh_L", "Thigh_R", "Calf_L", "Calf_R", "UpperArm_L", "UpperArm_R", "Forearm_L", "Forearm_R", "Ribcage", "Head"]:
		keys[bone_name] = []
	var frames := 8
	for frame in range(frames + 1):
		var t := length * float(frame) / float(frames)
		var phase := TAU * float(frame) / float(frames)
		var sin_l := sin(phase)
		var sin_r := sin(phase + PI)
		(keys["Thigh_L"] as Array).append([t, _qx(-thigh * sin_l)])
		(keys["Thigh_R"] as Array).append([t, _qx(-thigh * sin_r)])
		(keys["Calf_L"] as Array).append([t, _qx(0.06 + knee * maxf(0.0, sin(phase + 0.9)))])
		(keys["Calf_R"] as Array).append([t, _qx(0.06 + knee * maxf(0.0, sin(phase + PI + 0.9)))])
		(keys["UpperArm_L"] as Array).append([t, _qx(-arm * sin_l)])
		(keys["UpperArm_R"] as Array).append([t, _qx(-arm * sin_r)])
		(keys["Forearm_L"] as Array).append([t, _qx(-0.18 - 0.30 * maxf(0.0, -sin_l))])
		(keys["Forearm_R"] as Array).append([t, _qx(-0.18 - 0.30 * maxf(0.0, -sin_r))])
		(keys["Ribcage"] as Array).append([t, _qx(lean) * _qy(0.06 * sin_l)])
		(keys["Head"] as Array).append([t, _qx(-lean * 0.6) * _qy(-0.05 * sin_l)])
	for bone_name in keys:
		_track_rot(animation, String(bone_name), keys[bone_name] as Array)
	return animation


func _make_transition_animation(length: float, stride: float, lean_vector: Vector3) -> Animation:
	var animation := _new_animation(length, false)
	# Start close to Idle and end on Walk's unwrapped phase-0 pose so the short
	# start clip accelerates the first step without an unmotivated pose pop and
	# hands off to Scout_Walk without a knee/arm jump. (Scout_Walk is authored
	# with knee=0.44, lean=0.07; phase 0 has Calf_L = 0.06 + 0.44*sin(0.9).)
	var start_pose := {
		"Thigh_L": _qx(-0.05), "Thigh_R": _qx(0.04),
		"Calf_L": _qx(0.12), "Calf_R": _qx(0.06),
		"Forearm_L": _qx(-0.10), "Forearm_R": _qx(-0.10),
		"UpperArm_L": _qx(stride * 0.10), "UpperArm_R": _qx(-stride * 0.10),
		"Ribcage": _qx(0.025), "Head": Quaternion.IDENTITY,
	}
	var end_pose := {
		"Thigh_L": Quaternion.IDENTITY, "Thigh_R": Quaternion.IDENTITY,
		"Calf_L": _qx(0.405), "Calf_R": _qx(0.06),
		"Forearm_L": _qx(-0.18), "Forearm_R": _qx(-0.18),
		"UpperArm_L": Quaternion.IDENTITY, "UpperArm_R": Quaternion.IDENTITY,
		"Ribcage": _qx(0.07), "Head": _qx(-0.042),
	}
	for bone_name in start_pose:
		_track_rot(animation, String(bone_name), [[0.0, start_pose[bone_name]], [length, end_pose[bone_name]]])
	return animation


func _make_stop_animation(length: float, lead_thigh: float, trail_thigh: float) -> Animation:
	var animation := _new_animation(length, false)
	_track_rot(animation, "Thigh_L", [[0.0, _qx(lead_thigh)], [length * 0.7, _qx(0.0)], [length, Quaternion.IDENTITY]])
	_track_rot(animation, "Thigh_R", [[0.0, _qx(trail_thigh)], [length * 0.7, _qx(0.0)], [length, Quaternion.IDENTITY]])
	_track_rot(animation, "Calf_L", [[0.0, _qx(0.20)], [length * 0.7, _qx(0.04)], [length, _qx(0.04)]])
	_track_rot(animation, "Calf_R", [[0.0, _qx(0.20)], [length * 0.7, _qx(0.04)], [length, _qx(0.04)]])
	_track_rot(animation, "UpperArm_L", [[0.0, _qx(-lead_thigh * 0.5)], [length, Quaternion.IDENTITY]])
	_track_rot(animation, "UpperArm_R", [[0.0, _qx(-trail_thigh * 0.5)], [length, Quaternion.IDENTITY]])
	_track_rot(animation, "Forearm_L", [[0.0, _qx(-0.20)], [length, Quaternion.IDENTITY]])
	_track_rot(animation, "Forearm_R", [[0.0, _qx(-0.20)], [length, Quaternion.IDENTITY]])
	_track_rot(animation, "Ribcage", [[0.0, _qx(0.06)], [length, Quaternion.IDENTITY]])
	_track_rot(animation, "Head", [[0.0, _qx(-0.03)], [length, Quaternion.IDENTITY]])
	return animation


func _make_air_animation() -> Animation:
	var animation := _new_animation(0.6, true)
	# First key remains within one guard step of Idle for abrupt air entry; the
	# tuck/arm lift grows over the first 0.3 s and returns for a seamless loop.
	var arm_up_l := _qz(0.50) * _qx(-0.15)
	var arm_up_r := _qz(-0.50) * _qx(-0.15)
	for side in ["L", "R"]:
		_track_rot(animation, "Thigh_" + side, [[0.0, _qx(-0.30)], [0.3, _qx(-0.48)], [0.6, _qx(-0.30)]])
		_track_rot(animation, "Calf_" + side, [[0.0, _qx(0.50)], [0.3, _qx(0.82)], [0.6, _qx(0.50)]])
	_track_rot(animation, "UpperArm_L", [[0.0, arm_up_l], [0.3, _qz(0.75) * _qx(-0.18)], [0.6, arm_up_l]])
	_track_rot(animation, "UpperArm_R", [[0.0, arm_up_r], [0.3, _qz(-0.75) * _qx(-0.18)], [0.6, arm_up_r]])
	for side in ["L", "R"]:
		_track_rot(animation, "Forearm_" + side, [[0.0, _qx(-0.30)], [0.3, _qx(-0.35)], [0.6, _qx(-0.30)]])
	_track_rot(animation, "Ribcage", [[0.0, _qx(0.08)], [0.3, _qx(0.02)], [0.6, _qx(0.08)]])
	_track_rot(animation, "Head", [[0.0, _qx(-0.05)], [0.3, _qx(-0.02)], [0.6, _qx(-0.05)]])
	return animation


func _make_landing_animation() -> Animation:
	var animation := _new_animation(0.38, false)
	var crouch := {
		"Thigh_L": _qx(-0.55), "Thigh_R": _qx(-0.55),
		"Calf_L": _qx(1.0), "Calf_R": _qx(1.0),
		"UpperArm_L": _qz(0.55) * _qx(-0.45), "UpperArm_R": _qz(-0.55) * _qx(-0.45),
		"Forearm_L": _qx(-0.35), "Forearm_R": _qx(-0.35),
		"Ribcage": _qx(0.25), "Head": _qx(-0.12),
	}
	var settle := {
		"Thigh_L": _qx(-0.08), "Thigh_R": _qx(-0.08),
		"Calf_L": _qx(0.16), "Calf_R": _qx(0.16),
		"UpperArm_L": _qx(-0.1), "UpperArm_R": _qx(-0.1),
		"Forearm_L": _qx(-0.15), "Forearm_R": _qx(-0.15),
		"Ribcage": _qx(0.04), "Head": Quaternion.IDENTITY,
	}
	for bone_name in crouch:
		_track_rot(animation, String(bone_name), [[0.0, crouch[bone_name]], [0.16, crouch[bone_name]], [0.38, settle[bone_name]]])
	return animation
