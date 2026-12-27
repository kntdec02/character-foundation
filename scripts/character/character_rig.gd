class_name CharacterRig
extends Node3D

## Universal visual rig layer for humanoid characters. Lives on the character's
## ModelPivot node and owns procedural pose targets, IK, guardrails, look-at
## routing, optional secondary motion and shared-joint profiles. Bone names,
## chains, skeleton paths and profiles come from the active CharacterDefinition;
## the Rosalie constants below remain only as legacy fallback defaults. It never
## writes physics positions; CharacterController remains authoritative.
##
## Priority per evaluated frame:
##   animation -> WiggleBone/SpringBone -> LookAt -> EyeJitter -> PoseGuard
##   (body scale -> IK reach/foot placement -> manual joint deltas -> limits).

const DEFAULT_DEFINITION_PATH: String = "res://data/characters/rosalie_blackwood.tres"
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
const DOUBLE_SIDED_CLOTH_SHADER_PATH: String = CharacterMaterialManager.DOUBLE_SIDED_CLOTH_SHADER_PATH
const CLOTH_MATERIAL_FILES: Array[String] = CharacterMaterialManager.CLOTH_MATERIAL_FILES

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
var _material_manager: CharacterMaterialManager
var _camera_occlusion_hidden: bool = false
var _definition: CharacterDefinition
var _arm_chains: Dictionary = ARM_CHAINS
var _foot_chains: Dictionary = FOOT_CHAINS
var _mapping_errors: Array[String] = []
var _resolved_skeleton_paths: Array[String] = []
var _foot_contact_hit: Dictionary = {&"left": false, &"right": false}
var _foot_contact_correction: Dictionary = {&"left": 0.0, &"right": 0.0}


func _ready() -> void:
	_ensure_setup()


func set_definition(definition: CharacterDefinition) -> CharacterCommandResult:
	## Assign the character definition before rig setup. Bone/skeleton mapping is
	## resolved once; runtime limit edits then operate on per-rig duplicates.
	if _setup_done:
		return CharacterCommandResult.blocked(&"rig_already_setup", "CharacterRig definition must be assigned before setup.")
	if definition == null:
		return CharacterCommandResult.blocked(&"invalid_definition", "CharacterRig definition cannot be null.")
	_definition = definition
	return CharacterCommandResult.accepted(&"definition_assigned", "Character definition assigned to rig.")


func get_definition() -> CharacterDefinition:
	if _definition == null:
		_resolve_default_definition()
	return _definition


func supports_appearance() -> bool:
	var definition := get_definition()
	return definition == null or definition.supports_appearance


func _resolve_default_definition() -> void:
	if _definition != null:
		return
	if ResourceLoader.exists(DEFAULT_DEFINITION_PATH):
		_definition = load(DEFAULT_DEFINITION_PATH) as CharacterDefinition
	if _definition == null:
		_definition = _build_fallback_definition()


static func _build_fallback_definition() -> CharacterDefinition:
	var definition := CharacterDefinition.new()
	definition.character_id = &"fallback_humanoid"
	definition.display_name = "Fallback Humanoid"
	definition.visuals_node_path = ^"Visuals"
	definition.skeleton_paths = [NodePath("Armature/Skeleton3D"), NodePath("Armature_001/Skeleton3D")]
	definition.animation_player_path = ^"AnimationPlayer"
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
	definition.animation_clips = {
		&"idle": &"Idle", &"walk": &"Walk", &"start": &"Walk_Start",
		&"stop_left": &"Walk_Stop_Left", &"stop_right": &"Walk_Stop_Right",
	}
	return definition


func _ensure_setup() -> void:
	if _setup_done:
		return
	_setup_done = true
	_resolve_default_definition()
	_definition = _definition.sanitized_copy()
	if String(_definition.visuals_node_path) != "":
		visuals_path = _definition.visuals_node_path
	_visuals = get_node_or_null(visuals_path) as Node3D
	if _visuals == null:
		_mapping_errors.append("visuals node missing at '%s'" % String(visuals_path))
		push_error("CharacterRig: visuals node not found at '%s'" % String(visuals_path))
		return
	_build_chain_tables()
	_skeletons.clear()
	_resolved_skeleton_paths.clear()
	for path in _definition.skeleton_paths:
		var skeleton_node := _visuals.get_node_or_null(path) as Skeleton3D
		if skeleton_node == null:
			_mapping_errors.append("skeleton path missing: '%s'" % String(path))
			continue
		_skeletons.append(skeleton_node)
		_resolved_skeleton_paths.append(String(path))
	if _skeletons.is_empty():
		push_error("CharacterRig: no mapped Skeleton3D found for '%s'" % String(_definition.character_id))
		return
	_primary = _skeletons[0]
	_secondary_skeleton = _skeletons[1] if _skeletons.size() > 1 else null
	_animation_player = _visuals.get_node_or_null(_definition.animation_player_path) as AnimationPlayer
	_face_animator = _visuals.find_child("FaceAnimator", true, false) as FaceAnimator
	_point_view = _visuals.get_node_or_null(_definition.point_view_path) as ModifierBoneTarget3D
	if _point_view == null:
		_point_view = _visuals.find_child("PointView", true, false) as ModifierBoneTarget3D
	_look_helper = Node3D.new()
	_look_helper.name = "ManualLookTarget"
	_look_helper.top_level = true
	add_child(_look_helper)
	foot_ray_length = _definition.foot_ray_length
	foot_max_adjustment = _definition.foot_max_adjustment
	look_max_distance = _definition.look_max_distance
	_joint_profiles = _build_profiles_from_definition(_definition)
	_profiles = _joint_profiles
	_collect_modifiers()
	_install_guards()
	if _definition.apply_authored_material_fix:
		_apply_authored_double_sided_cloth()
	_owner_body = get_parent() as CharacterBody3D
	_validate_mapping_against_skeletons()


func _build_chain_tables() -> void:
	_arm_chains = {
		&"left": [CHAIN_REACH_LEFT,
			String(_definition.get_bone_name(&"upper_arm_left", &"Upper_Arm.L")),
			String(_definition.get_bone_name(&"lower_arm_left", &"Lower_Arm.L")),
			String(_definition.get_bone_name(&"hand_left", &"Hand.L"))],
		&"right": [CHAIN_REACH_RIGHT,
			String(_definition.get_bone_name(&"upper_arm_right", &"Upper_Arm.R")),
			String(_definition.get_bone_name(&"lower_arm_right", &"Lower_Arm.R")),
			String(_definition.get_bone_name(&"hand_right", &"Hand.R"))],
	}
	_foot_chains = {
		&"left": [CHAIN_FOOT_LEFT,
			String(_definition.get_bone_name(&"thigh_left", &"Tigh.L")),
			String(_definition.get_bone_name(&"shin_left", &"Shin.L")),
			String(_definition.get_bone_name(&"foot_left", &"Foot.L"))],
		&"right": [CHAIN_FOOT_RIGHT,
			String(_definition.get_bone_name(&"thigh_right", &"Tigh.R")),
			String(_definition.get_bone_name(&"shin_right", &"Shin.R")),
			String(_definition.get_bone_name(&"foot_right", &"Foot.R"))],
	}


func _build_profiles_from_definition(definition: CharacterDefinition) -> Dictionary:
	var result: Dictionary = {}
	if definition == null:
		return build_default_profiles()
	for profile in definition.joint_profiles:
		if profile == null:
			continue
		var bone_name: StringName = &""
		if profile.role != &"":
			bone_name = definition.get_bone_name(profile.role)
			if bone_name == &"":
				_mapping_errors.append("joint profile role missing: '%s'" % String(profile.role))
				continue
		else:
			_mapping_errors.append("joint profile has no semantic role")
			continue
		var copy := profile.duplicate(true) as JointProfile
		if copy != null:
			result[bone_name] = copy
	if result.is_empty():
		return build_default_profiles()
	return result


func _validate_mapping_against_skeletons() -> void:
	if _primary == null:
		return
	for required_role in CharacterDefinition.REQUIRED_BONE_ROLES:
		var bone_name := _definition.get_bone_name(required_role)
		if bone_name == &"" or _primary.find_bone(String(bone_name)) < 0:
			_mapping_errors.append("missing bone for role '%s': '%s'" % [String(required_role), String(bone_name)])
	for bone_name in _joint_profiles:
		if _primary.find_bone(String(bone_name)) < 0:
			_mapping_errors.append("profile bone missing from primary skeleton: '%s'" % String(bone_name))


func get_definition_diagnostics() -> Dictionary:
	var resolved_roles: Dictionary = {}
	var missing_roles: Array[String] = []
	for role in CharacterDefinition.REQUIRED_BONE_ROLES:
		var bone_name := _definition.get_bone_name(role) if _definition != null else &""
		resolved_roles[String(role)] = String(bone_name)
		if _primary == null or bone_name == &"" or _primary.find_bone(String(bone_name)) < 0:
			missing_roles.append(String(role))
	var clips: Dictionary = {}
	if _animation_player != null and _definition != null:
		for key in _definition.animation_clips:
			var clip_name := _definition.get_animation_clip(StringName(String(key)))
			clips[String(key)] = {"clip": String(clip_name), "available": _animation_player.has_animation(clip_name)}
	return {
		"definition": _definition.describe() if _definition != null else {},
		"skeleton_paths_declared": _definition.skeleton_paths.size() if _definition != null else 0,
		"skeleton_paths_resolved": _resolved_skeleton_paths.duplicate(),
		"skeleton_bone_counts": _skeletons.map(func(skeleton: Skeleton3D) -> int: return skeleton.get_bone_count()),
		"resolved_roles": resolved_roles,
		"missing_roles": missing_roles,
		"mapping_errors": _mapping_errors.duplicate(),
		"profile_bones": _joint_profiles.keys().map(func(key: Variant) -> String: return String(key)),
		"clips": clips,
		"appearance_supported": supports_appearance(),
	}


func _collect_modifiers() -> void:
	_look_heads.clear()
	_look_eyes.clear()
	_secondary_nodes.clear()
	var head_bone := String(_definition.get_bone_name(&"head", &"Head")) if _definition != null else "Head"
	for skeleton in _skeletons:
		for child in skeleton.get_children():
			if child is LookAtModifier3D:
				var look := child as LookAtModifier3D
				if String(look.bone_name) == head_bone:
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
	var root_bone := String(_definition.get_bone_name(&"root", &"Root"))
	var head_bone := String(_definition.get_bone_name(&"head", &"Head"))
	var arm_left := String(_definition.get_bone_name(&"upper_arm_left", &"Upper_Arm.L"))
	var arm_right := String(_definition.get_bone_name(&"upper_arm_right", &"Upper_Arm.R"))
	var leg_left := String(_definition.get_bone_name(&"thigh_left", &"Tigh.L"))
	var leg_right := String(_definition.get_bone_name(&"thigh_right", &"Tigh.R"))
	for skeleton in _skeletons:
		var guard := PoseGuardModifier.new()
		guard.name = &"PoseGuardModifier"
		skeleton.add_child(guard)
		guard.set_scale_bone_names(root_bone, head_bone, arm_left, arm_right, leg_left, leg_right)
		guard.set_profiles(_profiles)
		guard.set_procedural_attachments(_build_procedural_attachments())
		guard.set_active(true)
		_guards.append(guard)


func _build_procedural_attachments() -> Dictionary:
	## Some authored rigs (Rosalie) parent their foot IK controls under Root
	## instead of the shin. The procedural jump layer then has to carry those
	## foot controls with the rotating leg; Scout/imported rigs with true child
	## feet need no attachment.
	var attachments: Dictionary = {}
	if _primary == null or _definition == null:
		return attachments
	for side in ["left", "right"]:
		var thigh_role := StringName("thigh_" + side)
		var shin_role := StringName("shin_" + side)
		var foot_role := StringName("foot_" + side)
		var thigh_name := String(_definition.get_bone_name(thigh_role))
		var shin_name := String(_definition.get_bone_name(shin_role))
		var foot_name := String(_definition.get_bone_name(foot_role))
		if thigh_name == "" or shin_name == "" or foot_name == "":
			continue
		var foot_idx := _primary.find_bone(foot_name)
		var shin_idx := _primary.find_bone(shin_name)
		if foot_idx < 0 or shin_idx < 0:
			continue
		if not _bone_is_descendant_of(_primary, foot_idx, shin_idx):
			attachments[StringName(foot_name)] = {"root": StringName(thigh_name), "mid": StringName(shin_name)}
	return attachments


static func _bone_is_descendant_of(skeleton: Skeleton3D, bone_idx: int, ancestor_idx: int) -> bool:
	var current := skeleton.get_bone_parent(bone_idx)
	var depth := 0
	while current >= 0 and depth < 256:
		if current == ancestor_idx:
			return true
		current = skeleton.get_bone_parent(current)
		depth += 1
	return false


func SetProceduralJumpPose(role_rotations: Dictionary) -> void:
	## Skeleton-space rotations keyed by CharacterDefinition semantic role.
	## The jump animator supplies deterministic procedural poses; this maps
	## them to each active skeleton's guard so Rosalie and Scout share one path.
	var mapped := _resolve_procedural_role_rotations(role_rotations)
	for guard in _guards:
		guard.set_procedural_rotations(mapped)


func SetProceduralActionPose(role_rotations: Dictionary) -> void:
	## High-level Action SDK pose layer. Same semantic-role mapping as the
	## jump overlay but stored in a separate guard layer, so jump/landing
	## presentation and action gestures can coexist and final guardrails clamp
	## the composed pose.
	var mapped := _resolve_procedural_role_rotations(role_rotations)
	for guard in _guards:
		guard.set_action_rotations(mapped)


func _resolve_procedural_role_rotations(role_rotations: Dictionary) -> Dictionary:
	_ensure_setup()
	var mapped: Dictionary = {}
	if _definition != null:
		for role in role_rotations:
			var value: Variant = role_rotations[role]
			if not (value is Quaternion):
				continue
			var role_name := StringName(String(role))
			var bone_name := _definition.get_bone_name(role_name)
			if bone_name == &"":
				continue
			var q := value as Quaternion
			if not q.is_finite():
				continue
			q = q.normalized()
			var profile := _joint_profiles.get(bone_name) as JointProfile
			if profile != null and profile.mode == JointProfile.Mode.HINGE and _primary != null:
				# Hinge joints must rotate around their authored rest-local hinge
				# axis (Rosalie's arm/leg rest frames are not axis-aligned). The
				# producers supply signed rotations around skeleton +X; elbows
				# use negative X for flexion while hinge limits are positive.
				var angle_x := JointProfile.signed_angle_about(q, Vector3.RIGHT)
				var hinge_angle := -angle_x if (role_name == &"lower_arm_left" or role_name == &"lower_arm_right") else angle_x
				var bone_idx := _primary.find_bone(String(bone_name))
				if bone_idx >= 0:
					var rest_global_q := _primary.get_bone_global_rest(bone_idx).basis.orthonormalized().get_rotation_quaternion()
					var axis := profile.hinge_axis.normalized() if profile.hinge_axis.length_squared() > 0.000001 else Vector3.RIGHT
					var local_hinge := Quaternion(axis, hinge_angle).normalized()
					if rest_global_q.is_finite() and local_hinge.is_finite():
						q = (rest_global_q * local_hinge * rest_global_q.inverse()).normalized()
			mapped[StringName(String(bone_name))] = q
	return mapped


func ClearProceduralJumpPose(reset_guard_speed_history: bool = false) -> void:
	for guard in _guards:
		guard.clear_procedural_rotations()
		if reset_guard_speed_history:
			guard.reset_guard_speed_history()


func ClearProceduralActionPose(reset_guard_speed_history: bool = false) -> void:
	for guard in _guards:
		guard.clear_action_rotations()
		if reset_guard_speed_history:
			guard.reset_guard_speed_history()


func GetProceduralJumpPoseBones() -> Array[String]:
	var names: Array[String] = []
	if _guards.is_empty():
		return names
	for key in _guards[0].get_procedural_rotations():
		names.append(String(key))
	names.sort()
	return names


func GetProceduralActionPoseBones() -> Array[String]:
	var names: Array[String] = []
	if _guards.is_empty():
		return names
	for key in _guards[0].get_action_rotations():
		names.append(String(key))
	names.sort()
	return names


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
	## Installs the complete Mode 5 material set through CharacterMaterialManager:
	## no-ALPHA opaque variants for cloth/body/face/hair/iris/dot with original
	## outline next-pass, double-sided culling for authored cloth shells, and the
	## original ALPHA-writing shader only for genuinely transparent eye surfaces.
	_double_sided_cloth_surfaces = 0
	if _visuals == null or (_definition != null and not _definition.apply_authored_material_fix):
		return
	if _material_manager == null:
		_material_manager = CharacterMaterialManager.new()
		_material_manager.name = &"Materials"
		add_child(_material_manager)
	_material_manager.setup(_visuals)
	var audit := _material_manager.get_render_audit()
	_double_sided_cloth_surfaces = int(audit.get("cloth_surfaces", 0))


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


func get_material_manager() -> CharacterMaterialManager:
	return _material_manager


func get_render_audit() -> Dictionary:
	if _material_manager == null:
		return {}
	return _material_manager.get_render_audit()


func get_surface_audit() -> Array[Dictionary]:
	if _material_manager == null:
		return []
	return _material_manager.get_surface_audit()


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
	var resolved_axis := profile.resolve_twist_axis(_primary, _primary.find_bone(name_str))
	if not _guards.is_empty():
		resolved_axis = _guards[0].get_resolved_twist_axis(StringName(name_str))
	var clamped := profile.clamp_delta_with_axis(requested, resolved_axis)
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
	var resolved_axis := Vector3.UP
	if profile != null:
		resolved_axis = profile.resolve_twist_axis(_primary, idx)
		if not _guards.is_empty():
			resolved_axis = _guards[0].get_resolved_twist_axis(bone_name)
	var clamped_delta := profile.clamp_delta_with_axis(delta, resolved_axis) if profile != null else delta
	var state := {
		"found": true,
		"bone": String(bone_name),
		"delta_degrees": rad_to_deg(delta.get_angle()),
		"clamped_delta_degrees": rad_to_deg(clamped_delta.get_angle()),
		"within_limit": profile.fits_with_axis(delta, resolved_axis) if profile != null else true,
		"profiled": profile != null,
		"from_evaluated_pass": has_evaluated,
	}
	if profile != null:
		state["mode"] = "hinge" if profile.mode == JointProfile.Mode.HINGE else "swing_twist"
		state["swing_limit_degrees"] = profile.swing_limit_degrees
		state["twist_limit_degrees"] = profile.twist_limit_degrees
		state["hinge_min_degrees"] = profile.hinge_min_degrees
		state["hinge_max_degrees"] = profile.hinge_max_degrees
		state["twist_axis_auto"] = profile.auto_twist_axis
		state["resolved_twist_axis"] = resolved_axis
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
	var chain_def: Array = _arm_chains[key]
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
	var chain_id: StringName = _arm_chains[key][0]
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


func GetJointViolations() -> Dictionary:
	## Aggregated per-bone guardrail clamp counts from all skeleton modifiers.
	var result: Dictionary = {}
	for guard in _guards:
		var counts := guard.get_violation_counts()
		for bone_name in counts:
			result[bone_name] = int(result.get(bone_name, 0)) + int(counts[bone_name])
	return result


func get_foot_contact_diagnostics() -> Dictionary:
	## Last automatic foot-ground probe result and manual IK target presence.
	return {
		"placement_enabled": _foot_placement_enabled,
		"left": {
			"ground_probe_hit": bool(_foot_contact_hit.get(&"left", false)),
			"correction_y": float(_foot_contact_correction.get(&"left", 0.0)),
			"manual_target": _manual_foot_targets.has(&"left"),
		},
		"right": {
			"ground_probe_hit": bool(_foot_contact_hit.get(&"right", false)),
			"correction_y": float(_foot_contact_correction.get(&"right", 0.0)),
			"manual_target": _manual_foot_targets.has(&"right"),
		},
	}


func get_skeleton_orientation_diagnostics() -> Dictionary:
	if _primary == null:
		return {}
	var skeleton_basis := _primary.global_transform.basis.orthonormalized()
	return {
		"up_axis": skeleton_basis.y.normalized(),
		"forward_axis": skeleton_basis.z.normalized(),
		"right_axis": skeleton_basis.x.normalized(),
		"skeleton_origin": _primary.global_transform.origin,
		"visual_yaw_degrees": rad_to_deg(wrapf(global_transform.basis.get_euler().y, -PI, PI)),
		"skeleton_count": _skeletons.size(),
	}


func get_diagnostics_snapshot() -> Dictionary:
	return {
		"orientation": get_skeleton_orientation_diagnostics(),
		"feet": get_foot_contact_diagnostics(),
		"joint_violations": GetJointViolations(),
		"total_joint_clamps": GetTotalClampCount(),
		"definition": get_definition_diagnostics(),
	}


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
		for side in _foot_chains:
			for guard in _guards:
				guard.clear_chain(_foot_chains[side][0])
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
	var chain_def: Array = _foot_chains[key]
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
		guard.clear_chain(_foot_chains[key][0])
	return CharacterCommandResult.accepted(&"foot_target_released", "Foot IK target released.")


func ResetPose() -> CharacterCommandResult:
	## Clears manual joints, arm/foot IK targets and manual look-at, returns
	## look-at to automatic group scanning, and resets both skeletons to rest.
	## The active animation/base pose layer continues from the next tick.
	for guard in _guards:
		guard.clear_manual_deltas()
		guard.clear_procedural_rotations()
		guard.clear_action_rotations()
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
	var head_bone := String(_definition.get_bone_name(&"head", &"Head")) if _definition != null else "Head"
	var head_idx := _primary.find_bone(head_bone)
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
		_foot_contact_hit[&"left"] = false
		_foot_contact_hit[&"right"] = false
		_foot_contact_correction[&"left"] = 0.0
		_foot_contact_correction[&"right"] = 0.0
		return
	for side in _foot_chains:
		if _manual_foot_targets.has(side):
			_foot_contact_hit[side] = false
			_foot_contact_correction[side] = 0.0
			continue
		var chain_def: Array = _foot_chains[side]
		if not any_auto:
			for guard in _guards:
				guard.clear_chain(chain_def[0])
			continue
		_auto_foot_chain(side, chain_def)


func _auto_foot_chain(side: StringName, chain_def: Array) -> void:
	var end_i := _primary.find_bone(String(chain_def[3]))
	if end_i < 0:
		_foot_contact_hit[side] = false
		_foot_contact_correction[side] = 0.0
		return
	var foot_world := _primary.global_transform * _primary.get_bone_global_pose(end_i).origin
	var owner_pos := _owner_body.global_position
	var current_offset := foot_world.y - owner_pos.y
	var space := get_world_3d().direct_space_state
	if space == null:
		_foot_contact_hit[side] = false
		_foot_contact_correction[side] = 0.0
		return
	var from := foot_world + Vector3.UP * (foot_ray_length * 0.5)
	var to := foot_world - Vector3.UP * (foot_ray_length * 0.5)
	var query := PhysicsRayQueryParameters3D.create(from, to, _ground_collision_mask)
	query.exclude = [_owner_body.get_rid()]
	query.collide_with_areas = false
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		_foot_contact_hit[side] = false
		_foot_contact_correction[side] = 0.0
	else:
		_foot_contact_hit[side] = true
	for guard in _guards:
		if hit.is_empty():
			guard.clear_chain(chain_def[0])
			continue
		var hit_pos: Vector3 = hit["position"]
		var target := Vector3(foot_world.x, hit_pos.y + current_offset, foot_world.z)
		var delta := target - foot_world
		delta.y = clampf(delta.y, -foot_max_adjustment, foot_max_adjustment)
		_foot_contact_correction[side] = delta.y
		target = foot_world + delta
		var weight := 1.0 if absf(delta.y) > 0.002 else 0.15
		var root_i := _primary.find_bone(String(chain_def[1]))
		var root_world := _primary.global_transform * _primary.get_bone_global_pose(root_i).origin
		var basis := global_transform.basis
		var side_sign := 1.0 if side == &"left" else -1.0
		var pole := root_world + basis.z + basis.x * side_sign * 0.25
		guard.set_chain(chain_def[0], chain_def[1], chain_def[2], chain_def[3], target, pole, weight)
