class_name CharacterRig
extends Node3D

## Visual rig layer for Rosalie. Lives on the character's ModelPivot node and
## owns procedural pose targets, IK, guardrails, look-at routing, optional
## secondary motion and the shared-joint profiles. It never writes physics
## positions; CharacterController remains authoritative.
##
## Priority per evaluated frame:
##   animation -> WiggleBone/SpringBone -> LookAt -> EyeJitter -> PoseGuard
##   (body scale -> IK reach/foot placement -> manual joint deltas -> limits).

const CHAIN_REACH_LEFT: StringName = &"reach_left"
const CHAIN_REACH_RIGHT: StringName = &"reach_right"
const CHAIN_FOOT_LEFT: StringName = &"foot_left"
const CHAIN_FOOT_RIGHT: StringName = &"foot_right"

const ARM_CHAINS := {
	&"left": [CHAIN_REACH_LEFT, "Upper_Arm.L", "Lower_Arm.L", "Hand.L"],
	&"right": [CHAIN_REACH_RIGHT, "Upper_Arm.R", "Lower_Arm.R", "Hand.R"],
}
const FOOT_CHAINS := {
	&"left": [CHAIN_FOOT_LEFT, "Tigh.L", "Shin.L", "Foot.L"],
	&"right": [CHAIN_FOOT_RIGHT, "Tigh.R", "Shin.R", "Foot.R"],
}
const DOUBLE_SIDED_CLOTH_SHADER_PATH: String = "res://scripts/character/shaders/character_double_sided_cell.gdshader"
const CLOTH_MATERIAL_FILES: Array[String] = ["Cloth_Material.tres", "Jacket_Material.tres", "Raincoat_Material.tres"]

@export var visuals_path: NodePath = ^"Visuals"
@export var auto_look_targets: bool = true
@export var look_target_group: StringName = &"look_target"
@export var look_max_distance: float = 10.0
@export var look_min_distance: float = 1.2
@export var look_max_angle_degrees: float = 60.0
@export var foot_ray_length: float = 1.1
@export var foot_max_adjustment: float = 0.28

var _visuals: Node3D
var _primary: Skeleton3D
var _secondary_skeleton: Skeleton3D
var _skeletons: Array[Skeleton3D] = []
var _guards: Array[PoseGuardModifier] = []
var _profiles: Dictionary = {}
var _animation_player: AnimationPlayer
var _face_animator: FaceAnimator
var _look_heads: Array[LookAtModifier3D] = []
var _look_eyes: Array[LookAtModifier3D] = []
var _point_view: ModifierBoneTarget3D
var _look_helper: Node3D
var _manual_look_active: bool = false
var _secondary_nodes: Array[Node] = []
var _secondary_enabled: bool = true
var _foot_placement_enabled: bool = false
var _manual_foot_targets: Dictionary = {}
var _owner_body: CharacterBody3D
var _ground_collision_mask: int = 1
var _setup_done: bool = false
var _joint_profiles: Dictionary = {}
var _double_sided_cloth_surfaces: int = 0
var _camera_occlusion_hidden: bool = false


func _ready() -> void:
	_ensure_setup()


func _ensure_setup() -> void:
	if _setup_done:
		return
	_setup_done = true
	_visuals = get_node_or_null(visuals_path) as Node3D
	if _visuals == null:
		push_error("CharacterRig: visuals node not found at '%s'" % visuals_path)
		return
	_primary = _visuals.get_node_or_null("Armature/Skeleton3D") as Skeleton3D
	_secondary_skeleton = _visuals.get_node_or_null("Armature_001/Skeleton3D") as Skeleton3D
	if _primary == null:
		push_error("CharacterRig: Armature/Skeleton3D is missing")
		return
	_skeletons.clear()
	_skeletons.append(_primary)
	if _secondary_skeleton != null:
		_skeletons.append(_secondary_skeleton)
	_animation_player = _visuals.get_node_or_null("AnimationPlayer") as AnimationPlayer
	_face_animator = _visuals.find_child("FaceAnimator", true, false) as FaceAnimator
	_point_view = _visuals.find_child("PointView", true, false) as ModifierBoneTarget3D
	_look_helper = Node3D.new()
	_look_helper.name = "ManualLookTarget"
	_look_helper.top_level = true
	add_child(_look_helper)
	_joint_profiles = build_default_profiles()
	_profiles = _joint_profiles
	_collect_modifiers()
	_install_guards()
	_apply_authored_double_sided_cloth()
	_owner_body = get_parent() as CharacterBody3D


func _collect_modifiers() -> void:
	_look_heads.clear()
	_look_eyes.clear()
	_secondary_nodes.clear()
	for skeleton in _skeletons:
		for child in skeleton.get_children():
			if child is LookAtModifier3D:
				var look := child as LookAtModifier3D
				if look.bone_name == &"Head":
					_look_heads.append(look)
				else:
					_look_eyes.append(look)
			elif child is SkeletonModifier3D:
				if child.get_class() == "SpringBoneSimulator3D" or child.name == &"EyeJitterModifier":
					_secondary_nodes.append(child)
				else:
					var script := child.get_script() as Script
					if script != null and script.resource_path.contains("wigglebone"):
						_secondary_nodes.append(child)
	if not _secondary_nodes.is_empty():
		# One representative is enough to prove the toggle in debug UI.
		pass


func _install_guards() -> void:
	for skeleton in _skeletons:
		var guard := PoseGuardModifier.new()
		guard.name = &"PoseGuardModifier"
		skeleton.add_child(guard)
		guard.set_profiles(_profiles)
		guard.set_active(true)
		_guards.append(guard)


func _physics_process(_delta: float) -> void:
	if not _setup_done or _primary == null:
		return
	_update_foot_placement()


# ---------------------------------------------------------------------------
# Factory for default guardrail profiles (degrees unless noted).
# Measured animation ranges behind these defaults are in docs/character-audit.md.
# ---------------------------------------------------------------------------

static func build_default_profiles() -> Dictionary:
	var result: Dictionary = {}
	result[&"Head"] = _swing_profile(45.0, 35.0)
	result[&"Neck"] = _swing_profile(30.0, 25.0)
	result[&"Ribcage"] = _swing_profile(30.0, 25.0)
	result[&"Waist"] = _swing_profile(22.0, 20.0)
	result[&"Shoulder.L"] = _swing_profile(25.0, 15.0)
	result[&"Shoulder.R"] = _swing_profile(25.0, 15.0)
	result[&"Upper_Arm.L"] = _swing_profile(140.0, 50.0)
	result[&"Upper_Arm.R"] = _swing_profile(140.0, 50.0)
	result[&"Lower_Arm.L"] = _hinge_profile(Vector3(0.548068, 0.0, 0.836434), -10.0, 135.0)
	result[&"Lower_Arm.R"] = _hinge_profile(Vector3(0.548068, 0.0, -0.836434), -10.0, 135.0)
	result[&"Hand.L"] = _swing_profile(85.0, 45.0)
	result[&"Hand.R"] = _swing_profile(85.0, 45.0)
	result[&"Tigh.L"] = _swing_profile(110.0, 30.0)
	result[&"Tigh.R"] = _swing_profile(110.0, 30.0)
	result[&"Shin.L"] = _hinge_profile(Vector3(-0.99269, 0.0, -0.12069), -15.0, 140.0)
	result[&"Shin.R"] = _hinge_profile(Vector3(-0.99269, 0.0, 0.12069), -15.0, 140.0)
	result[&"Foot.L"] = _swing_profile(55.0, 25.0)
	result[&"Foot.R"] = _swing_profile(55.0, 25.0)
	result[&"Mch_Eye.L"] = _swing_profile(35.0, 15.0)
	result[&"Mch_Eye.R"] = _swing_profile(35.0, 15.0)
	return result


static func _swing_profile(swing_deg: float, twist_deg: float) -> JointProfile:
	var profile := JointProfile.new()
	profile.mode = JointProfile.Mode.SWING_TWIST
	profile.swing_limit_degrees = swing_deg
	profile.twist_limit_degrees = twist_deg
	profile.twist_axis = Vector3.UP
	return profile


static func _hinge_profile(axis: Vector3, min_deg: float, max_deg: float) -> JointProfile:
	var profile := JointProfile.new()
	profile.mode = JointProfile.Mode.HINGE
	profile.hinge_axis = axis.normalized()
	profile.hinge_min_degrees = min_deg
	profile.hinge_max_degrees = max_deg
	return profile


# ---------------------------------------------------------------------------
# Rendering compatibility fixes (runtime only; authored files untouched)
# ---------------------------------------------------------------------------

func _apply_authored_double_sided_cloth() -> void:
	## The authored GLB declares its materials doubleSided, while the extracted
	## upstream Cloth_Material overrides with cell_shader cull_back + an outline
	## next_pass using cull_front. Open coat/cape/skirt shells therefore expose
	## the dark outline pass instead of their textured inside when viewed from
	## certain angles. Honour the authored two-sided intent for cloth surfaces
	## only via a runtime override material derived from the upstream shader.
	_double_sided_cloth_surfaces = 0
	if _visuals == null:
		return
	var shader := load(DOUBLE_SIDED_CLOTH_SHADER_PATH) as Shader
	if shader == null:
		push_warning("CharacterRig: double-sided cloth shader is unavailable.")
		return
	for node in _visuals.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for si in mi.mesh.get_surface_count():
			var source := mi.mesh.surface_get_material(si) as ShaderMaterial
			if source == null or not _is_cloth_material(source):
				continue
			if mi.get_surface_override_material(si) != null:
				var existing := mi.get_surface_override_material(si) as ShaderMaterial
				if existing != null and existing.get_meta(&"render_fix", &"") == &"double_sided_cloth":
					continue
			var override_material := ShaderMaterial.new()
			override_material.resource_name = "%s_DoubleSided_%d" % [String(mi.name), si]
			override_material.shader = shader
			override_material.render_priority = source.render_priority
			override_material.next_pass = source.next_pass
			for prop in source.get_property_list():
				var prop_name := String(prop.get("name", ""))
				if not prop_name.begins_with("shader_parameter/"):
					continue
				var param_name := prop_name.trim_prefix("shader_parameter/")
				var value: Variant = source.get_shader_parameter(param_name)
				if value != null:
					override_material.set_shader_parameter(param_name, value)
			override_material.set_meta(&"render_fix", &"double_sided_cloth")
			override_material.set_meta(&"authored_material", source.resource_path)
			mi.set_surface_override_material(si, override_material)
			_double_sided_cloth_surfaces += 1


func _is_cloth_material(material: ShaderMaterial) -> bool:
	if material == null:
		return false
	var file := material.resource_path.get_file()
	return CLOTH_MATERIAL_FILES.has(file)


func get_double_sided_cloth_surface_count() -> int:
	return _double_sided_cloth_surfaces


func get_cloth_material_state() -> Dictionary:
	return {
		"surfaces": _double_sided_cloth_surfaces,
		"double_sided": _double_sided_cloth_surfaces > 0,
		"shader_path": DOUBLE_SIDED_CLOTH_SHADER_PATH,
		"authored_materials_untouched": true,
	}


func SetCameraTooCloseHidden(hidden: bool) -> void:
	## Hide the body when SpringArm collision compresses the camera inside the
	## character to avoid showing clipped inner geometry. Restores visibility
	## as soon as the camera has clearance again.
	_camera_occlusion_hidden = hidden
	if _visuals != null:
		_visuals.visible = not hidden


func is_hidden_for_camera() -> bool:
	return _camera_occlusion_hidden


# ---------------------------------------------------------------------------
# Accessors
# ---------------------------------------------------------------------------

func get_primary_skeleton() -> Skeleton3D:
	return _primary


func get_secondary_skeleton() -> Skeleton3D:
	return _secondary_skeleton


func get_skeletons() -> Array[Skeleton3D]:
	return _skeletons.duplicate()


func get_visuals() -> Node3D:
	return _visuals


func get_animation_player() -> AnimationPlayer:
	return _animation_player


func get_face_animator() -> FaceAnimator:
	return _face_animator


func get_guards() -> Array[PoseGuardModifier]:
	return _guards


func get_joint_profiles() -> Dictionary:
	return _joint_profiles


func get_secondary_nodes() -> Array[Node]:
	return _secondary_nodes


func is_secondary_enabled() -> bool:
	return _secondary_enabled


func is_foot_placement_enabled() -> bool:
	return _foot_placement_enabled


func set_ground_collision_mask(mask: int) -> void:
	_ground_collision_mask = mask


# ---------------------------------------------------------------------------
# Public pose API
# ---------------------------------------------------------------------------

func LookAt(target_world: Vector3, include_eyes: bool = true) -> CharacterCommandResult:
	if not target_world.is_finite():
		return CharacterCommandResult.blocked(&"invalid_target", "LookAt target must be finite.")
	_ensure_setup()
	if _primary == null:
		return CharacterCommandResult.blocked(&"rig_not_ready", "Character rig is not available.")
	_manual_look_active = true
	_look_helper.global_position = target_world
	var helper_path := _look_helper.get_path()
	for look in _look_heads:
		look.target_node = helper_path
		look.influence = 1.0
	for look in _look_eyes:
		look.target_node = helper_path if include_eyes else (_point_view.get_path() if _point_view != null else NodePath())
		look.influence = 1.0
	return CharacterCommandResult.accepted(&"look_at_set", "Head%s look-at now targets the requested world position." % (" and eyes" if include_eyes else ""))


func AimHead(target_world: Vector3, weight: float = 1.0) -> CharacterCommandResult:
	if not target_world.is_finite():
		return CharacterCommandResult.blocked(&"invalid_target", "AimHead target must be finite.")
	if not is_finite(weight):
		return CharacterCommandResult.blocked(&"invalid_weight", "AimHead weight must be finite.")
	var clamped_weight := clampf(weight, 0.0, 1.0)
	var result := LookAt(target_world, false)
	if not result.is_ok():
		return result
	for look in _look_heads:
		look.influence = clamped_weight
	if clamped_weight != weight:
		result.status = CharacterCommandResult.Status.CLAMPED
		result.reason = &"weight_clamped"
		result.message = "AimHead weight was clamped to [0, 1]."
		result.context["weight"] = clamped_weight
	return result


func SetJointPose(bone_name: StringName, rotation_degrees: Vector3) -> CharacterCommandResult:
	## Add an additive local rotation (degrees, Godot YXZ Euler) in the bone's
	## rest-local frame. The profile clamps the result; blinks/secondary motion
	## still run before this layer.
	if not rotation_degrees.is_finite():
		return CharacterCommandResult.blocked(&"invalid_rotation", "Joint rotation degrees must be finite.")
	_ensure_setup()
	if _primary == null:
		return CharacterCommandResult.blocked(&"rig_not_ready", "Character rig is not available.")
	var name_str := String(bone_name)
	if _primary.find_bone(name_str) < 0:
		return CharacterCommandResult.blocked(&"bone_not_found", "Bone '%s' does not exist." % name_str, {"bone": name_str})
	var profile := _joint_profiles.get(StringName(name_str)) as JointProfile
	if profile == null:
		return CharacterCommandResult.unsupported(&"joint_not_profiled", "Bone '%s' has no configured guardrail profile." % name_str, {"bone": name_str})
	var requested := Quaternion.from_euler(rotation_degrees * (PI / 180.0)).normalized()
	var clamped := profile.clamp_delta(requested)
	var was_clamped := absf(requested.dot(clamped)) < 0.9999
	for guard in _guards:
		guard.set_manual_delta(StringName(name_str), clamped)
	if was_clamped:
		return CharacterCommandResult.clamped(&"joint_limit", "Joint request exceeded '%s' limits and was clamped." % name_str, {
			"bone": name_str,
			"requested_degrees": rotation_degrees,
			"requested_angle_degrees": rad_to_deg(requested.get_angle()),
			"applied_angle_degrees": rad_to_deg(clamped.get_angle()),
		})
	return CharacterCommandResult.accepted(&"joint_pose_set", "Joint pose applied within limits.", {"bone": name_str, "applied_angle_degrees": rad_to_deg(clamped.get_angle())})


func ClearJointPose(bone_name: StringName) -> CharacterCommandResult:
	for guard in _guards:
		guard.clear_manual_delta(bone_name)
	return CharacterCommandResult.accepted(&"joint_pose_cleared", "Manual pose for '%s' cleared." % String(bone_name))


func SetJointLimit(bone_name: StringName, swing_deg: float = NAN, twist_deg: float = NAN,
		hinge_min_deg: float = NAN, hinge_max_deg: float = NAN) -> CharacterCommandResult:
	## Runtime adjustment of one existing profile. Any supplied limit outside
	## its valid range is clamped and reported. Pass NAN to leave a limit alone.
	var profile := _joint_profiles.get(bone_name) as JointProfile
	if profile == null:
		return CharacterCommandResult.unsupported(&"joint_not_profiled", "Bone '%s' has no configured profile." % String(bone_name), {"bone": String(bone_name)})
	var status := CharacterCommandResult.accepted(&"joint_limit_set", "Joint limit updated.")
	if not is_nan(swing_deg):
		if not is_finite(swing_deg):
			return CharacterCommandResult.blocked(&"invalid_limit", "Swing limit must be finite or NAN.")
		var s := clampf(swing_deg, 0.0, 180.0)
		if s != swing_deg:
			status = CharacterCommandResult.clamped(&"limit_clamped", "Swing limit clamped to [0, 180] degrees.")
		profile.swing_limit_degrees = s
	if not is_nan(twist_deg):
		if not is_finite(twist_deg):
			return CharacterCommandResult.blocked(&"invalid_limit", "Twist limit must be finite or NAN.")
		var t := clampf(twist_deg, 0.0, 180.0)
		if t != twist_deg:
			status = CharacterCommandResult.clamped(&"limit_clamped", "Twist limit clamped to [0, 180] degrees.")
		profile.twist_limit_degrees = t
	if not is_nan(hinge_min_deg) or not is_nan(hinge_max_deg):
		if not is_nan(hinge_min_deg) and not is_finite(hinge_min_deg):
			return CharacterCommandResult.blocked(&"invalid_limit", "Hinge minimum must be finite or NAN.")
		if not is_nan(hinge_max_deg) and not is_finite(hinge_max_deg):
			return CharacterCommandResult.blocked(&"invalid_limit", "Hinge maximum must be finite or NAN.")
		var lo := profile.hinge_min_degrees if is_nan(hinge_min_deg) else clampf(hinge_min_deg, -180.0, 180.0)
		var hi := profile.hinge_max_degrees if is_nan(hinge_max_deg) else clampf(hinge_max_deg, -180.0, 180.0)
		if hi < lo:
			return CharacterCommandResult.blocked(&"invalid_limit", "Hinge maximum must not be below minimum.")
		if (not is_nan(hinge_min_deg) and lo != hinge_min_deg) or (not is_nan(hinge_max_deg) and hi != hinge_max_deg):
			status = CharacterCommandResult.clamped(&"limit_clamped", "Hinge limit clamped to [-180, 180] degrees.")
		profile.hinge_min_degrees = lo
		profile.hinge_max_degrees = hi
	status.context = {"bone": String(bone_name), "swing_degrees": profile.swing_limit_degrees, "twist_degrees": profile.twist_limit_degrees, "hinge_min_degrees": profile.hinge_min_degrees, "hinge_max_degrees": profile.hinge_max_degrees}
	return status


func GetJointState(bone_name: StringName) -> Dictionary:
	if _primary == null:
		return {"found": false}
	var idx := _primary.find_bone(String(bone_name))
	if idx < 0:
		return {"found": false, "bone": String(bone_name)}
	var profile := _joint_profiles.get(bone_name) as JointProfile
	var rest_q := _primary.get_bone_rest(idx).basis.get_rotation_quaternion()
	var pose_q := _primary.get_bone_pose_rotation(idx)
	var delta := (rest_q.inverse() * pose_q).normalized()
	var has_evaluated := false
	if not _guards.is_empty() and _guards[0].has_evaluated_delta(bone_name):
		# Prefer the last guard pass result: the raw Skeleton3D pose may be the
		# rolled-back animation base between skeleton updates.
		delta = _guards[0].get_evaluated_delta(bone_name, delta).normalized()
		has_evaluated = true
	var state := {
		"found": true,
		"bone": String(bone_name),
		"delta_degrees": rad_to_deg(delta.get_angle()),
		"clamped_delta_degrees": rad_to_deg(profile.clamp_delta(delta).get_angle()) if profile != null else rad_to_deg(delta.get_angle()),
		"within_limit": profile.fits(delta) if profile != null else true,
		"profiled": profile != null,
		"from_evaluated_pass": has_evaluated,
	}
	if profile != null:
		state["mode"] = "hinge" if profile.mode == JointProfile.Mode.HINGE else "swing_twist"
		state["swing_limit_degrees"] = profile.swing_limit_degrees
		state["twist_limit_degrees"] = profile.twist_limit_degrees
		state["hinge_min_degrees"] = profile.hinge_min_degrees
		state["hinge_max_degrees"] = profile.hinge_max_degrees
	return state


func Reach(hand: StringName, target_world: Vector3, pole_hint_world: Vector3 = Vector3.ZERO) -> CharacterCommandResult:
	## Two-bone arm IK in world space. Unreachable targets are clamped to the
	## reachable shell and return CLAMPED. `pole_hint_world` controls bend side;
	## Vector3.ZERO selects a stable default for left/right arms.
	if not target_world.is_finite() or not pole_hint_world.is_finite():
		return CharacterCommandResult.blocked(&"invalid_target", "Reach target and pole hint must be finite.")
	var key := _normalize_hand(hand)
	if key == &"":
		return CharacterCommandResult.blocked(&"invalid_hand", "Hand must be 'left' or 'right'.", {"hand": String(hand)})
	_ensure_setup()
	if _primary == null:
		return CharacterCommandResult.blocked(&"rig_not_ready", "Character rig is not available.")
	var chain_def: Array = ARM_CHAINS[key]
	var root_name: String = chain_def[1]
	var mid_name: String = chain_def[2]
	var end_name: String = chain_def[3]
	var root_i := _primary.find_bone(root_name)
	var mid_i := _primary.find_bone(mid_name)
	var end_i := _primary.find_bone(end_name)
	if root_i < 0 or mid_i < 0 or end_i < 0:
		return CharacterCommandResult.unsupported(&"ik_chain_missing", "Required arm bones are missing from the rig.")
	var root_world := _primary.global_transform * _primary.get_bone_global_pose(root_i).origin
	var mid_world := _primary.global_transform * _primary.get_bone_global_pose(mid_i).origin
	var end_world := _primary.global_transform * _primary.get_bone_global_pose(end_i).origin
	var l1 := root_world.distance_to(mid_world)
	var l2 := mid_world.distance_to(end_world)
	var max_reach := maxf(l1 + l2 - 0.002, 0.0)
	var min_reach := absf(l1 - l2) + 0.002
	var requested_distance := root_world.distance_to(target_world)
	var clamped := requested_distance > max_reach or requested_distance < min_reach
	var pole := pole_hint_world
	if pole.length_squared() < 0.000001:
		var basis := global_transform.basis
		var side_sign := 1.0 if key == &"left" else -1.0
		pole = root_world + basis.x * side_sign * 0.7 - basis.z * 0.45 + Vector3.DOWN * 0.25
	var chain_id: StringName = chain_def[0]
	for guard in _guards:
		guard.set_chain(chain_id, root_name, mid_name, end_name, target_world, pole, 1.0)
	var info := {
		"hand": String(key),
		"chain": String(chain_id),
		"requested_distance": requested_distance,
		"reachable_distance": max_reach,
		"applied_distance": clampf(requested_distance, min_reach, max_reach),
		"target_world": target_world,
	}
	if clamped:
		return CharacterCommandResult.clamped(&"reach_limit", "Target is outside the arm's reachable shell; the hand reaches toward it.", info)
	return CharacterCommandResult.accepted(&"reach_set", "Arm IK target accepted.", info)


func ReleaseReach(hand: StringName) -> CharacterCommandResult:
	var key := _normalize_hand(hand)
	if key == &"":
		return CharacterCommandResult.blocked(&"invalid_hand", "Hand must be 'left' or 'right'.")
	var chain_id: StringName = ARM_CHAINS[key][0]
	for guard in _guards:
		guard.clear_chain(chain_id)
	return CharacterCommandResult.accepted(&"reach_released", "Arm IK target released.")


func GetChainInfo(chain_id: StringName) -> Dictionary:
	if _guards.is_empty():
		return {}
	return _guards[0].get_chain_info(chain_id)


func GetDebugChains() -> Dictionary:
	if _guards.is_empty():
		return {}
	return _guards[0].get_chains_snapshot()


func GetTotalClampCount() -> int:
	var total := 0
	for guard in _guards:
		total += guard.get_clamp_count()
	return total


func GetLookTargetPaths() -> Dictionary:
	var result := {}
	if not _look_heads.is_empty():
		result["head"] = String(_look_heads[0].target_node)
	if not _look_eyes.is_empty():
		result["eyes"] = String(_look_eyes[0].target_node)
	result["manual"] = _manual_look_active
	return result


func ClearLookAt() -> CharacterCommandResult:
	## Return to automatic group-based look-at scanning and release manual target.
	_ensure_setup()
	_manual_look_active = false
	_restore_default_look_targets()
	return CharacterCommandResult.accepted(&"look_at_cleared", "Look-at returned to automatic target scanning.")


func SetFootPlacementEnabled(enabled: bool) -> CharacterCommandResult:
	_foot_placement_enabled = enabled
	if not enabled:
		for side in FOOT_CHAINS:
			for guard in _guards:
				guard.clear_chain(FOOT_CHAINS[side][0])
		_manual_foot_targets.clear()
	return CharacterCommandResult.accepted(&"foot_placement", "Foot placement %s." % ("enabled" if enabled else "disabled"))


func SetFootTarget(side: StringName, target_world: Vector3, weight: float = 1.0) -> CharacterCommandResult:
	## Manual foot IK target (world position of the Foot bone / ankle). While
	## set, automatic ground probing for that side is skipped. Release with
	## ReleaseFootTarget or ResetPose.
	if not target_world.is_finite():
		return CharacterCommandResult.blocked(&"invalid_target", "Foot target must be finite.")
	if not is_finite(weight):
		return CharacterCommandResult.blocked(&"invalid_weight", "Foot weight must be finite.")
	var key := _normalize_hand(side)
	if key == &"":
		return CharacterCommandResult.blocked(&"invalid_side", "Foot side must be 'left' or 'right'.")
	_ensure_setup()
	if _primary == null:
		return CharacterCommandResult.blocked(&"rig_not_ready", "Character rig is not available.")
	var chain_def: Array = FOOT_CHAINS[key]
	var root_name: String = chain_def[1]
	var mid_name: String = chain_def[2]
	var end_name: String = chain_def[3]
	var root_i := _primary.find_bone(root_name)
	var mid_i := _primary.find_bone(mid_name)
	var end_i := _primary.find_bone(end_name)
	if root_i < 0 or mid_i < 0 or end_i < 0:
		return CharacterCommandResult.unsupported(&"ik_chain_missing", "Required leg bones are missing from the rig.")
	var root_world := _primary.global_transform * _primary.get_bone_global_pose(root_i).origin
	var mid_world := _primary.global_transform * _primary.get_bone_global_pose(mid_i).origin
	var end_world := _primary.global_transform * _primary.get_bone_global_pose(end_i).origin
	var l1 := root_world.distance_to(mid_world)
	var l2 := mid_world.distance_to(end_world)
	var max_reach := maxf(l1 + l2 - 0.002, 0.0)
	var min_reach := absf(l1 - l2) + 0.002
	var requested_distance := root_world.distance_to(target_world)
	var clamped := requested_distance > max_reach or requested_distance < min_reach
	var w := clampf(weight, 0.0, 1.0)
	var basis := global_transform.basis
	var side_sign := 1.0 if key == &"left" else -1.0
	var pole := root_world + basis.z * 1.0 + basis.x * side_sign * 0.25
	for guard in _guards:
		guard.set_chain(chain_def[0], root_name, mid_name, end_name, target_world, pole, w)
	_manual_foot_targets[key] = {"target": target_world, "weight": w}
	var info := {"side": String(key), "chain": String(chain_def[0]), "requested_distance": requested_distance, "reachable_distance": max_reach}
	if clamped:
		return CharacterCommandResult.clamped(&"reach_limit", "Foot target is outside leg reach; it was clamped.", info)
	if w != weight:
		return CharacterCommandResult.clamped(&"weight_clamped", "Foot weight clamped to [0, 1].", info)
	return CharacterCommandResult.accepted(&"foot_target_set", "Foot IK target accepted.", info)


func ReleaseFootTarget(side: StringName) -> CharacterCommandResult:
	var key := _normalize_hand(side)
	if key == &"":
		return CharacterCommandResult.blocked(&"invalid_side", "Foot side must be 'left' or 'right'.")
	_manual_foot_targets.erase(key)
	for guard in _guards:
		guard.clear_chain(FOOT_CHAINS[key][0])
	return CharacterCommandResult.accepted(&"foot_target_released", "Foot IK target released.")


func ResetPose() -> CharacterCommandResult:
	## Clears manual joints, arm/foot IK targets and manual look-at, returns
	## look-at to automatic group scanning, and resets both skeletons to rest.
	## The active animation/base pose layer continues from the next tick.
	for guard in _guards:
		guard.clear_manual_deltas()
		guard.clear_chains()
		guard.reset_runtime_state()
	_manual_foot_targets.clear()
	_manual_look_active = false
	_restore_default_look_targets()
	for skeleton in _skeletons:
		skeleton.reset_bone_poses()
		skeleton.force_update_all_bone_transforms()
	return CharacterCommandResult.accepted(&"pose_reset", "Procedural pose overrides cleared.")


func SetSecondaryEnabled(enabled: bool) -> CharacterCommandResult:
	_secondary_enabled = enabled
	for node in _secondary_nodes:
		if is_instance_valid(node) and "active" in node:
			node.set("active", enabled)
	return CharacterCommandResult.accepted(&"secondary_motion", "Secondary motion %s on %d modifiers." % ["enabled" if enabled else "disabled", _secondary_nodes.size()])


# ---------------------------------------------------------------------------
# Automatic look targets (ported and tightened from legacy player_controller)
# ---------------------------------------------------------------------------

func UpdateAutoLookTargets() -> void:
	if _manual_look_active or not auto_look_targets or _primary == null or not is_inside_tree():
		return
	var best_body: Node3D = null
	var best_head: Node3D = null
	var best_distance := look_max_distance
	var rig_pos := global_position
	var head_idx := _primary.find_bone("Head")
	var head_pos := _primary.global_transform * _primary.get_bone_global_pose(head_idx).origin if head_idx >= 0 else rig_pos
	var forward := global_transform.basis.z.normalized()
	var limit := cos(deg_to_rad(look_max_angle_degrees))
	for node in get_tree().get_nodes_in_group(look_target_group):
		if not (node is Node3D):
			continue
		var target := node as Node3D
		var to_body := target.global_position - rig_pos
		var dist := to_body.length()
		if dist > look_max_distance or dist < 0.0001:
			continue
		var dir_body := to_body / dist
		if dir_body.dot(forward) > limit and dist > look_min_distance and dist < best_distance:
			best_body = target
			best_distance = dist
		var to_head := target.global_position - head_pos
		if to_head.length() > 0.0001 and to_head.normalized().dot(forward) > limit:
			best_head = target
	_apply_auto_targets(best_body, best_head)


func _apply_auto_targets(body_target: Node3D, head_target: Node3D) -> void:
	var body_path := body_target.get_path() if body_target != null else NodePath()
	var eye_path := head_target.get_path() if head_target != null else (_point_view.get_path() if _point_view != null else NodePath())
	for look in _look_heads:
		look.target_node = body_path
	for look in _look_eyes:
		look.target_node = eye_path


func _restore_default_look_targets() -> void:
	for look in _look_heads:
		look.target_node = NodePath()
		look.influence = 1.0
	for look in _look_eyes:
		look.target_node = _point_view.get_path() if _point_view != null else NodePath()
		look.influence = 1.0


# ---------------------------------------------------------------------------
# Internal foot placement / IK helpers
# ---------------------------------------------------------------------------

func _normalize_hand(value: StringName) -> StringName:
	var s := String(value).to_lower().trim_prefix("hand.").trim_prefix("foot.")
	match s:
		"left", "l":
			return &"left"
		"right", "r":
			return &"right"
		_:
			return &""


func _update_foot_placement() -> void:
	var any_auto := _foot_placement_enabled and _owner_body != null and _owner_body.is_on_floor()
	if not any_auto and _manual_foot_targets.is_empty():
		return
	for side in FOOT_CHAINS:
		if _manual_foot_targets.has(side):
			continue
		var chain_def: Array = FOOT_CHAINS[side]
		if not any_auto:
			for guard in _guards:
				guard.clear_chain(chain_def[0])
			continue
		_auto_foot_chain(side, chain_def)


func _auto_foot_chain(side: StringName, chain_def: Array) -> void:
	var end_i := _primary.find_bone(String(chain_def[3]))
	if end_i < 0:
		return
	var foot_world := _primary.global_transform * _primary.get_bone_global_pose(end_i).origin
	var owner_pos := _owner_body.global_position
	var current_offset := foot_world.y - owner_pos.y
	var space := get_world_3d().direct_space_state
	if space == null:
		return
	var from := foot_world + Vector3.UP * (foot_ray_length * 0.5)
	var to := foot_world - Vector3.UP * (foot_ray_length * 0.5)
	var query := PhysicsRayQueryParameters3D.create(from, to, _ground_collision_mask)
	query.exclude = [_owner_body.get_rid()]
	query.collide_with_areas = false
	var hit := space.intersect_ray(query)
	for guard in _guards:
		if hit.is_empty():
			guard.clear_chain(chain_def[0])
			continue
		var hit_pos: Vector3 = hit["position"]
		var target := Vector3(foot_world.x, hit_pos.y + current_offset, foot_world.z)
		var delta := target - foot_world
		delta.y = clampf(delta.y, -foot_max_adjustment, foot_max_adjustment)
		target = foot_world + delta
		var weight := 1.0 if absf(delta.y) > 0.002 else 0.15
		var root_i := _primary.find_bone(String(chain_def[1]))
		var root_world := _primary.global_transform * _primary.get_bone_global_pose(root_i).origin
		var basis := global_transform.basis
		var side_sign := 1.0 if side == &"left" else -1.0
		var pole := root_world + basis.z + basis.x * side_sign * 0.25
		guard.set_chain(chain_def[0], chain_def[1], chain_def[2], chain_def[3], target, pole, weight)
