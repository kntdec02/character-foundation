class_name CharacterDefinition
extends Resource

## Universal, data-authored description of one humanoid character.
##
## A definition owns identity, movement configuration, collision dimensions,
## skeleton/visual mapping, semantic bone roles, joint guardrail profiles and
## animation clip mapping. CharacterController, CharacterRig, PoseGuardModifier
## and LocomotionAnimator consume this resource instead of hard-coding one
## authored character's bone and clip names.

const SCHEMA_VERSION: int = 1
const DEFAULT_MOVEMENT_SPEED_FALLBACK: float = 4.8
const DEFAULT_ACTION_LIBRARY_PATH: String = "res://data/actions/universal_actions.tres"

const REQUIRED_BONE_ROLES: Array[StringName] = [
	&"root", &"torso", &"pelvis", &"waist", &"ribcage", &"neck", &"head",
	&"shoulder_left", &"shoulder_right",
	&"upper_arm_left", &"upper_arm_right",
	&"lower_arm_left", &"lower_arm_right",
	&"hand_left", &"hand_right",
	&"thigh_left", &"thigh_right",
	&"shin_left", &"shin_right",
	&"foot_left", &"foot_right",
]

@export_category("Identity")
@export var schema_version: int = SCHEMA_VERSION
@export var character_id: StringName = &"rosalie_blackwood"
@export var display_name: String = "Rosalie Blackwood"
## Packed visual scene instantiated when this definition is selected. The
## controller replaces the scene-provided Visuals node only when it differs.
@export_file("*.tscn") var visual_scene_path: String = ""
## Rosalie-specific appearance/outfit system availability. Characters without
## it disable AppearanceManager rather than partially binding to foreign bones.
@export var supports_appearance: bool = true
## Rosalie Mode 5 authored-material compatibility pass (opaque cloth/outline).
@export var apply_authored_material_fix: bool = true

@export_category("Physical Dimensions & Presentation")
@export var height_m: float = 1.72
@export var capsule_radius: float = 0.3
@export var capsule_height: float = 1.72
## Camera follow/anchor height in metres for this body.
@export var camera_follow_height: float = 1.35
## Foot IK probe distance and maximum vertical correction in metres.
@export var foot_ray_length: float = 1.1
@export var foot_max_adjustment: float = 0.28
## Added to the logical facing yaw when driving the visual model (degrees).
@export var visual_yaw_offset_degrees: float = 0.0
## Optional scale reference for look-at distance; <= 0 keeps rig default.
@export var look_max_distance: float = 10.0

@export_category("Movement")
@export var movement_config: CharacterMovementConfig

@export_category("Visual & Skeleton Mapping")
@export var visuals_node_path: NodePath = ^"Visuals"
## First path must be the primary deform skeleton. Extra paths are secondary
## LOD/helper skeletons driven by the same rig layer.
@export var skeleton_paths: Array[NodePath] = []
@export var animation_player_path: NodePath = ^"AnimationPlayer"
@export var point_view_path: NodePath = ^"PointView"

@export_category("Semantic Bone Roles")
## StringName role -> StringName bone name. See REQUIRED_BONE_ROLES; optional
## roles include toe_left/toe_right, eye_left/eye_right.
@export var bone_roles: Dictionary = {}

@export_category("Joint Guardrails")
## Profiles may target a semantic role through JointProfile.role. Profiles are
## duplicated per rig instance so runtime limit edits never leak between players.
@export var joint_profiles: Array[JointProfile] = []

@export_category("Animation Mapping")
## Logical clips: idle, walk, start, stop_left, stop_right, run, sprint, air,
## landing, landing_hard. Missing optional keys select the documented fallbacks.
@export var animation_clips: Dictionary = {}
## Nominal speed (m/s) for walk fallback playback scaling and cadence matching.
@export var walk_reference_speed: float = 1.0
## Nominal speeds (m/s) authored for run/sprint clips when those clips exist.
@export var run_clip_reference_speed: float = 2.6
@export var sprint_clip_reference_speed: float = 3.8
## Bounded fallback cycle caps used when no authored run/sprint clip exists.
@export var run_cycle_speed_scale: float = 2.15
@export var sprint_cycle_speed_scale: float = 2.6
@export var min_cycle_speed_scale: float = 0.65

@export_category("Action SDK")
## Resource path for the reusable CharacterActionLibrary. If empty the default
## universal library path is used; an embedded `action_library` reference takes
## precedence so custom/imported definitions can ship an inline library.
@export var action_library_path: String = DEFAULT_ACTION_LIBRARY_PATH
## Optional direct library reference (for example an embedded custom library).
@export var action_library: CharacterActionLibrary
## Action ids this character declares support for. Empty inherits every action
## in the resolved library. Unsupported ids fail with an explanation.
@export var supported_actions: Array[StringName] = []


func get_action_library_path() -> String:
	var trimmed := action_library_path.strip_edges()
	return trimmed if trimmed != "" else DEFAULT_ACTION_LIBRARY_PATH


func resolve_action_library() -> CharacterActionLibrary:
	## Prefer the direct resource reference when present, otherwise load the
	## authored library path on demand (like the visual scene).
	if action_library != null:
		return action_library
	var path := get_action_library_path()
	if path == "" or not ResourceLoader.exists(path):
		return null
	return load(path) as CharacterActionLibrary


func has_supported_action(action_id: StringName) -> bool:
	return action_id != &"" and (supported_actions.is_empty() or supported_actions.has(action_id))


func get_bone_name(role: StringName, fallback: StringName = &"") -> StringName:
	var value: Variant = bone_roles.get(role, bone_roles.get(String(role), &""))
	if value is StringName:
		return value as StringName
	if value is String:
		return StringName(value as String)
	return fallback


func has_bone_role(role: StringName) -> bool:
	return get_bone_name(role) != &""


func get_animation_clip(logical_name: StringName, fallback: StringName = &"") -> StringName:
	var value: Variant = animation_clips.get(logical_name, animation_clips.get(String(logical_name), &""))
	if value is StringName:
		var clip_name := value as StringName
		return clip_name if clip_name != &"" else fallback
	if value is String:
		var clip_text := (value as String).strip_edges()
		return StringName(clip_text) if clip_text != "" else fallback
	return fallback


func get_visual_scene_path() -> String:
	return visual_scene_path.strip_edges()


func load_visual_scene() -> PackedScene:
	var path := get_visual_scene_path()
	if path == "" or not ResourceLoader.exists(path):
		return null
	return load(path) as PackedScene


func get_visual_yaw_offset_radians() -> float:
	return deg_to_rad(visual_yaw_offset_degrees)


func sanitized_copy() -> CharacterDefinition:
	# Shallow-copy the resource, then explicitly duplicate only per-instance
	# mutable data (movement config and joint profiles). The visual scene is
	# referenced by path string and loaded on demand by the controller.
	var copy := duplicate(false) as CharacterDefinition
	if copy == null:
		copy = CharacterDefinition.new()
	var copied_profiles: Array[JointProfile] = []
	for profile in joint_profiles:
		copied_profiles.append(profile.duplicate(true) as JointProfile if profile != null else null)
	copy.joint_profiles = copied_profiles
	copy.skeleton_paths = skeleton_paths.duplicate()
	copy.visual_scene_path = get_visual_scene_path()
	copy.schema_version = SCHEMA_VERSION
	if copy.character_id == &"":
		copy.character_id = &"unnamed_character"
	if copy.display_name.strip_edges() == "":
		copy.display_name = String(copy.character_id)
	copy.height_m = _finite_or(copy.height_m, 1.72, 0.6, 2.4)
	copy.capsule_height = _finite_or(copy.capsule_height, copy.height_m, 0.8, 2.4)
	copy.capsule_radius = _finite_or(copy.capsule_radius, 0.3, 0.15, 0.6)
	if copy.capsule_radius * 2.0 >= copy.capsule_height:
		copy.capsule_radius = minf(0.15, copy.capsule_height * 0.45)
	copy.camera_follow_height = _finite_or(copy.camera_follow_height, copy.height_m * 0.78, 0.2, 2.2)
	copy.foot_ray_length = _finite_or(copy.foot_ray_length, 1.1, 0.2, 3.0)
	copy.foot_max_adjustment = _finite_or(copy.foot_max_adjustment, 0.28, 0.0, 0.8)
	copy.visual_yaw_offset_degrees = _finite_or(copy.visual_yaw_offset_degrees, 0.0, -180.0, 180.0)
	copy.look_max_distance = _finite_or(copy.look_max_distance, 10.0, 0.1, 50.0)
	copy.walk_reference_speed = _finite_or(copy.walk_reference_speed, 1.0, 0.1, 6.0)
	copy.run_clip_reference_speed = _finite_or(copy.run_clip_reference_speed, 2.6, 0.1, 10.0)
	copy.sprint_clip_reference_speed = _finite_or(copy.sprint_clip_reference_speed, 3.8, 0.1, 12.0)
	copy.run_cycle_speed_scale = _finite_or(copy.run_cycle_speed_scale, 2.15, 0.5, 5.0)
	copy.sprint_cycle_speed_scale = _finite_or(copy.sprint_cycle_speed_scale, 2.6, 0.5, 6.0)
	copy.min_cycle_speed_scale = _finite_or(copy.min_cycle_speed_scale, 0.65, 0.2, 2.0)
	if copy.movement_config == null:
		copy.movement_config = CharacterMovementConfig.new()
	copy.movement_config = copy.movement_config.sanitized_copy()
	if copy.skeleton_paths.is_empty():
		copy.skeleton_paths.append(NodePath("Armature/Skeleton3D"))
	if copy.animation_player_path.is_empty():
		copy.animation_player_path = NodePath("AnimationPlayer")
	var cleaned_roles: Dictionary = {}
	for role_key in copy.bone_roles:
		var role_name: StringName = StringName(String(role_key))
		var value: Variant = copy.bone_roles[role_key]
		var bone_name: String = ""
		if value is StringName:
			bone_name = String(value as StringName)
		elif value is String:
			bone_name = value as String
		bone_name = bone_name.strip_edges()
		if role_name != &"" and bone_name != "":
			cleaned_roles[role_name] = StringName(bone_name)
	copy.bone_roles = cleaned_roles
	var cleaned_clips: Dictionary = {}
	for clip_key in copy.animation_clips:
		var logical: StringName = StringName(String(clip_key))
		var clip_value: Variant = copy.animation_clips[clip_key]
		var clip_name: String = ""
		if clip_value is StringName:
			clip_name = String(clip_value as StringName)
		elif clip_value is String:
			clip_name = clip_value as String
		clip_name = clip_name.strip_edges()
		if logical != &"" and clip_name != "":
			cleaned_clips[logical] = StringName(clip_name)
	copy.animation_clips = cleaned_clips
	copy.action_library_path = copy.get_action_library_path()
	if copy.action_library != null:
		copy.action_library = copy.action_library.sanitized_copy()
	var cleaned_supported: Array[StringName] = []
	for action_key in copy.supported_actions:
		var action_name := StringName(String(action_key).strip_edges())
		if action_name != &"" and not cleaned_supported.has(action_name):
			cleaned_supported.append(action_name)
	copy.supported_actions = cleaned_supported
	return copy


func validate() -> CharacterCommandResult:
	if schema_version != SCHEMA_VERSION:
		return CharacterCommandResult.blocked(&"unsupported_schema", "CharacterDefinition schema %d is not supported (expected %d)." % [schema_version, SCHEMA_VERSION], {"schema_version": schema_version, "expected": SCHEMA_VERSION})
	if character_id == &"":
		return CharacterCommandResult.blocked(&"missing_character_id", "CharacterDefinition needs a character_id.")
	if movement_config == null:
		return CharacterCommandResult.blocked(&"missing_movement_config", "Character '%s' has no movement configuration." % String(character_id), {"character_id": String(character_id)})
	if skeleton_paths.is_empty():
		return CharacterCommandResult.blocked(&"missing_skeleton_mapping", "Character '%s' has no skeleton paths." % String(character_id))
	var missing_roles: Array[String] = []
	for role in REQUIRED_BONE_ROLES:
		if get_bone_name(role) == &"":
			missing_roles.append(String(role))
	if not missing_roles.is_empty():
		return CharacterCommandResult.blocked(&"missing_bone_role", "Character '%s' is missing required bone roles: %s." % [String(character_id), ", ".join(missing_roles)], {"missing_roles": missing_roles})
	var role_names: Dictionary = {}
	var duplicate_bones: Array[String] = []
	for role in bone_roles:
		var bone_name := String(get_bone_name(StringName(String(role))))
		if role_names.has(bone_name):
			duplicate_bones.append(bone_name)
		role_names[bone_name] = true
	if not duplicate_bones.is_empty():
		return CharacterCommandResult.blocked(&"duplicate_bone_mapping", "Bone mapping reuses bones for different roles: %s." % ", ".join(duplicate_bones), {"duplicate_bones": duplicate_bones})
	for clip_key in [&"idle", &"walk"]:
		if get_animation_clip(clip_key) == &"":
			return CharacterCommandResult.blocked(&"missing_animation_mapping", "Character '%s' needs at least idle and walk animation mappings." % String(character_id), {"missing_clip": String(clip_key)})
	if height_m <= 0.0 or capsule_height <= capsule_radius * 2.0:
		return CharacterCommandResult.blocked(&"invalid_dimensions", "Character '%s' has invalid body/capsule dimensions." % String(character_id))
	return CharacterCommandResult.accepted(&"definition_valid", "Character definition '%s' is structurally valid." % String(character_id), {"character_id": String(character_id), "roles": bone_roles.size(), "joint_profiles": joint_profiles.size(), "clips": animation_clips.size()})


func describe() -> Dictionary:
	return {
		"character_id": String(character_id),
		"display_name": display_name,
		"schema_version": schema_version,
		"height_m": height_m,
		"capsule_radius": capsule_radius,
		"capsule_height": capsule_height,
		"supports_appearance": supports_appearance,
		"apply_authored_material_fix": apply_authored_material_fix,
		"skeleton_paths": _node_paths_to_strings(skeleton_paths),
		"bone_roles": bone_roles.duplicate(true),
		"joint_profiles": joint_profiles.size(),
		"animation_clips": animation_clips.duplicate(true),
		"visual_scene": get_visual_scene_path(),
		"action_library_path": get_action_library_path(),
		"action_library_embedded": action_library != null,
		"supported_actions": supported_actions.duplicate(),
	}


func _node_paths_to_strings(paths: Array[NodePath]) -> Array[String]:
	var result: Array[String] = []
	for path in paths:
		result.append(String(path))
	return result


static func _finite_or(value: float, fallback: float, minimum: float, maximum: float) -> float:
	if not is_finite(value):
		return fallback
	return clampf(value, minimum, maximum)
