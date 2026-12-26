extends SceneTree

## Regenerates the authored character definition resources from structured
## data. Run after adding new script classes:
##   godot --headless --path . --script res://tools/generate_character_definitions.gd

const OUTPUT_DIR: String = "res://data/characters/"


func _init() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUTPUT_DIR))
	var rosalie := _build_rosalie_definition()
	var scout := _build_scout_definition()
	var rosalie_result := _save_definition(rosalie, "rosalie_blackwood.tres")
	var scout_result := _save_definition(scout, "scout_mannequin.tres")
	print("DEFINITIONS rosalie=%s scout=%s" % [rosalie_result, scout_result])
	quit(0 if rosalie_result == OK and scout_result == OK else 1)


func _save_definition(definition: CharacterDefinition, file_name: String) -> Error:
	var validation := definition.validate()
	print("VALIDATE %s: %s - %s" % [String(definition.character_id), validation.reason, validation.message])
	if not validation.is_ok():
		return ERR_INVALID_DATA
	return ResourceSaver.save(definition, OUTPUT_DIR + file_name)


func _swing(role: StringName, swing_deg: float, twist_deg: float, auto_axis: bool = false,
		reference_bone: StringName = &"", max_speed: float = 0.0) -> JointProfile:
	var profile := JointProfile.new()
	profile.role = role
	profile.display_name = String(role)
	profile.mode = JointProfile.Mode.SWING_TWIST
	profile.swing_limit_degrees = swing_deg
	profile.twist_limit_degrees = twist_deg
	profile.twist_axis = Vector3.UP
	profile.auto_twist_axis = auto_axis
	profile.twist_reference_bone = reference_bone
	profile.max_speed_degrees = max_speed
	return profile


func _hinge(role: StringName, axis: Vector3, min_deg: float, max_deg: float, max_speed: float = 0.0) -> JointProfile:
	var profile := JointProfile.new()
	profile.role = role
	profile.display_name = String(role)
	profile.mode = JointProfile.Mode.HINGE
	profile.hinge_axis = axis.normalized()
	profile.hinge_min_degrees = min_deg
	profile.hinge_max_degrees = max_deg
	profile.max_speed_degrees = max_speed
	return profile


func _build_rosalie_definition() -> CharacterDefinition:
	var definition := CharacterDefinition.new()
	definition.schema_version = CharacterDefinition.SCHEMA_VERSION
	definition.character_id = &"rosalie_blackwood"
	definition.display_name = "Rosalie Blackwood"
	definition.visual_scene = load("res://scenes/rosalie_blackwood.tscn") as PackedScene
	definition.supports_appearance = true
	definition.apply_authored_material_fix = true
	definition.height_m = 1.72
	definition.capsule_radius = 0.3
	definition.capsule_height = 1.72
	definition.camera_follow_height = 1.35
	definition.foot_ray_length = 1.1
	definition.foot_max_adjustment = 0.28
	definition.visual_yaw_offset_degrees = 0.0
	definition.look_max_distance = 10.0
	definition.movement_config = CharacterMovementConfig.new()
	definition.visuals_node_path = ^"Visuals"
	var skeleton_paths: Array[NodePath] = [^"Armature/Skeleton3D", ^"Armature_001/Skeleton3D"]
	definition.skeleton_paths = skeleton_paths
	definition.animation_player_path = ^"AnimationPlayer"
	definition.point_view_path = ^"PointView"
	definition.bone_roles = {
		&"root": &"Root", &"torso": &"Torso", &"pelvis": &"Pelvis",
		&"waist": &"Waist", &"ribcage": &"Ribcage", &"neck": &"Neck", &"head": &"Head",
		&"shoulder_left": &"Shoulder.L", &"shoulder_right": &"Shoulder.R",
		&"upper_arm_left": &"Upper_Arm.L", &"upper_arm_right": &"Upper_Arm.R",
		&"lower_arm_left": &"Lower_Arm.L", &"lower_arm_right": &"Lower_Arm.R",
		&"hand_left": &"Hand.L", &"hand_right": &"Hand.R",
		&"thigh_left": &"Tigh.L", &"thigh_right": &"Tigh.R",
		&"shin_left": &"Shin.L", &"shin_right": &"Shin.R",
		&"foot_left": &"Foot.L", &"foot_right": &"Foot.R",
		&"toe_left": &"Toe.L", &"toe_right": &"Toe.R",
		&"eye_left": &"Mch_Eye.L", &"eye_right": &"Mch_Eye.R",
	}
	var profiles: Array[JointProfile] = [
		# Authored auto look-at composes with Idle to ~47 deg of local Y twist at
		# the authored lookout; keep a margin so the corrected twist guardrail does
		# not clip the preserved Mode 5 look pose every frame.
		_swing(&"head", 45.0, 55.0),
		_swing(&"neck", 30.0, 25.0),
		_swing(&"ribcage", 30.0, 25.0),
		_swing(&"waist", 22.0, 20.0),
		_swing(&"shoulder_left", 25.0, 15.0),
		_swing(&"shoulder_right", 25.0, 15.0),
		# Walk swings/drives the authored upper arms to ~87 deg and hands to ~75 deg
		# of local twist. The limits keep a safety margin without clipping that clip.
		_swing(&"upper_arm_left", 140.0, 95.0),
		_swing(&"upper_arm_right", 140.0, 95.0),
		_hinge(&"lower_arm_left", Vector3(0.548068, 0.0, 0.836434), -10.0, 135.0),
		_hinge(&"lower_arm_right", Vector3(0.548068, 0.0, -0.836434), -10.0, 135.0),
		_swing(&"hand_left", 85.0, 85.0),
		_swing(&"hand_right", 85.0, 85.0),
		_swing(&"thigh_left", 110.0, 30.0),
		_swing(&"thigh_right", 110.0, 30.0),
		_hinge(&"shin_left", Vector3(-0.99269, 0.0, -0.12069), -15.0, 140.0),
		_hinge(&"shin_right", Vector3(-0.99269, 0.0, 0.12069), -15.0, 140.0),
		_swing(&"foot_left", 55.0, 25.0),
		_swing(&"foot_right", 55.0, 25.0),
		_swing(&"eye_left", 35.0, 15.0),
		_swing(&"eye_right", 35.0, 15.0),
	]
	definition.joint_profiles = profiles
	definition.animation_clips = {
		&"idle": &"Idle", &"walk": &"Walk", &"start": &"Walk_Start",
		&"stop_left": &"Walk_Stop_Left", &"stop_right": &"Walk_Stop_Right",
	}
	definition.walk_reference_speed = 1.0
	definition.run_clip_reference_speed = 2.6
	definition.sprint_clip_reference_speed = 3.8
	definition.run_cycle_speed_scale = 2.15
	definition.sprint_cycle_speed_scale = 2.6
	definition.min_cycle_speed_scale = 0.65
	return definition


func _build_scout_definition() -> CharacterDefinition:
	var definition := CharacterDefinition.new()
	definition.schema_version = CharacterDefinition.SCHEMA_VERSION
	definition.character_id = &"scout_mannequin"
	definition.display_name = "Scout Mannequin"
	definition.visual_scene = load("res://scenes/scout_mannequin.tscn") as PackedScene
	definition.supports_appearance = false
	definition.apply_authored_material_fix = false
	definition.height_m = 1.40
	definition.capsule_radius = 0.22
	definition.capsule_height = 1.38
	definition.camera_follow_height = 1.10
	definition.foot_ray_length = 0.85
	definition.foot_max_adjustment = 0.20
	definition.visual_yaw_offset_degrees = 0.0
	definition.look_max_distance = 7.0
	var movement := CharacterMovementConfig.new()
	movement.walk_speed = 1.15
	movement.run_speed = 2.6
	movement.sprint_speed = 3.8
	movement.dash_speed = 6.0
	movement.acceleration = 12.0
	movement.deceleration = 16.0
	movement.rotation_speed_degrees = 820.0
	movement.jump_height = 0.82
	movement.step_height = 0.22
	movement.landing_soft_impact = 2.8
	movement.landing_normal_impact = 8.0
	movement.landing_hard_impact = 11.5
	movement.unstable_landing_impact = 13.5
	definition.movement_config = movement
	definition.visuals_node_path = ^"Visuals"
	var skeleton_paths: Array[NodePath] = [^"ScoutSkeleton"]
	definition.skeleton_paths = skeleton_paths
	definition.animation_player_path = ^"AnimationPlayer"
	definition.point_view_path = ^"PointView"
	definition.bone_roles = {
		&"root": &"Root", &"torso": &"Torso", &"pelvis": &"Pelvis",
		&"waist": &"Waist", &"ribcage": &"Ribcage", &"neck": &"Neck", &"head": &"Head",
		&"shoulder_left": &"Shoulder_L", &"shoulder_right": &"Shoulder_R",
		&"upper_arm_left": &"UpperArm_L", &"upper_arm_right": &"UpperArm_R",
		&"lower_arm_left": &"Forearm_L", &"lower_arm_right": &"Forearm_R",
		&"hand_left": &"Palm_L", &"hand_right": &"Palm_R",
		&"thigh_left": &"Thigh_L", &"thigh_right": &"Thigh_R",
		&"shin_left": &"Calf_L", &"shin_right": &"Calf_R",
		&"foot_left": &"Ankle_L", &"foot_right": &"Ankle_R",
		&"toe_left": &"Toe_L", &"toe_right": &"Toe_R",
		&"eye_left": &"Eye_L", &"eye_right": &"Eye_R",
	}
	# 2000 deg/s still rejects teleports/spikes but allows authored clip crossfades.
	var speed_cap := 2000.0
	var profiles: Array[JointProfile] = [
		_swing(&"head", 40.0, 30.0, true, &"Neck", speed_cap),
		_swing(&"neck", 30.0, 25.0, true, &"Head", speed_cap),
		_swing(&"ribcage", 28.0, 20.0, true, &"Neck", speed_cap),
		_swing(&"waist", 22.0, 20.0, true, &"Ribcage", speed_cap),
		_swing(&"shoulder_left", 25.0, 15.0, true, &"UpperArm_L", speed_cap),
		_swing(&"shoulder_right", 25.0, 15.0, true, &"UpperArm_R", speed_cap),
		_swing(&"upper_arm_left", 140.0, 50.0, true, &"Forearm_L", speed_cap),
		_swing(&"upper_arm_right", 140.0, 50.0, true, &"Forearm_R", speed_cap),
		_hinge(&"lower_arm_left", Vector3(-1.0, 0.0, 0.0), -5.0, 135.0, speed_cap),
		_hinge(&"lower_arm_right", Vector3(-1.0, 0.0, 0.0), -5.0, 135.0, speed_cap),
		_swing(&"hand_left", 70.0, 40.0, true, &"Forearm_L", speed_cap),
		_swing(&"hand_right", 70.0, 40.0, true, &"Forearm_R", speed_cap),
		_swing(&"thigh_left", 100.0, 30.0, true, &"Calf_L", speed_cap),
		_swing(&"thigh_right", 100.0, 30.0, true, &"Calf_R", speed_cap),
		_hinge(&"shin_left", Vector3(1.0, 0.0, 0.0), -5.0, 140.0, speed_cap),
		_hinge(&"shin_right", Vector3(1.0, 0.0, 0.0), -5.0, 140.0, speed_cap),
		_swing(&"foot_left", 50.0, 25.0, true, &"Toe_L", speed_cap),
		_swing(&"foot_right", 50.0, 25.0, true, &"Toe_R", speed_cap),
		_swing(&"eye_left", 35.0, 15.0, false, &"", speed_cap),
		_swing(&"eye_right", 35.0, 15.0, false, &"", speed_cap),
	]
	definition.joint_profiles = profiles
	definition.animation_clips = {
		&"idle": &"Scout_Idle", &"walk": &"Scout_Walk", &"start": &"Scout_Walk_Start",
		&"stop_left": &"Scout_Walk_Stop_L", &"stop_right": &"Scout_Walk_Stop_R",
		&"run": &"Scout_Run", &"sprint": &"Scout_Sprint", &"air": &"Scout_Jump",
		&"landing": &"Scout_Land",
	}
	definition.walk_reference_speed = 1.25
	definition.run_clip_reference_speed = 2.6
	definition.sprint_clip_reference_speed = 3.8
	definition.run_cycle_speed_scale = 2.15
	definition.sprint_cycle_speed_scale = 2.6
	definition.min_cycle_speed_scale = 0.65
	return definition
