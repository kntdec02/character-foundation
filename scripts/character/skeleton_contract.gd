class_name SkeletonContract
extends Resource

## Compatibility contract between skinned equipment/appearance assets and a
## character rig. The fingerprint is a stable hash of bone names + rest origins
## (not mesh data), so assets authored for another rig are rejected before they
## are attached.

const CURRENT_VERSION: int = 1

@export var version: int = CURRENT_VERSION
@export var rig_id: StringName = &"rosalie_blackwood"
@export var unit_scale: float = 1.0
@export var forward_axis: StringName = &"+Z"
@export var bone_count: int = 141
@export var required_bones: PackedStringArray = PackedStringArray(["Root", "Head", "Torso", "Pelvis", "Ribcage"])
## SHA-256 hex digest of "name|origin.x,origin.y,origin.z" for each bone.
@export var fingerprint: String = ""


func compute_from_skeleton(skeleton: Skeleton3D) -> void:
	bone_count = skeleton.get_bone_count()
	required_bones = PackedStringArray()
	for i in bone_count:
		required_bones.append(skeleton.get_bone_name(i))
	fingerprint = compute_fingerprint(skeleton)


func compute_fingerprint(skeleton: Skeleton3D) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	for i in skeleton.get_bone_count():
		var origin := skeleton.get_bone_rest(i).origin
		var line := "%s|%.5f,%.5f,%.5f\n" % [
			skeleton.get_bone_name(i), origin.x, origin.y, origin.z
		]
		ctx.update(line.to_utf8_buffer())
	return ctx.finish().hex_encode()


func validate_skeleton(skeleton: Skeleton3D, extra_required_bones: PackedStringArray = PackedStringArray()) -> CharacterCommandResult:
	if skeleton == null:
		return CharacterCommandResult.blocked(&"skeleton_missing", "No Skeleton3D is available for compatibility validation.")
	if version != CURRENT_VERSION:
		return CharacterCommandResult.blocked(&"contract_version_mismatch", "Asset contract version %d does not match runtime version %d." % [version, CURRENT_VERSION], {"expected": CURRENT_VERSION, "found": version})
	if skeleton.get_bone_count() != bone_count:
		return CharacterCommandResult.blocked(&"bone_count_mismatch", "Rig has %d bones; contract expects %d." % [skeleton.get_bone_count(), bone_count], {"expected": bone_count, "found": skeleton.get_bone_count()})
	if fingerprint != "" and compute_fingerprint(skeleton) != fingerprint:
		return CharacterCommandResult.blocked(&"rest_pose_mismatch", "Skeleton rest pose does not match the asset compatibility contract.")
	for bone_name in required_bones:
		if skeleton.find_bone(bone_name) == -1:
			return CharacterCommandResult.blocked(&"missing_required_bone", "Required bone '%s' is missing." % bone_name, {"bone": bone_name})
	for bone_name in extra_required_bones:
		if skeleton.find_bone(bone_name) == -1:
			return CharacterCommandResult.blocked(&"missing_required_bone", "Asset requires missing bone '%s'." % bone_name, {"bone": bone_name})
	return CharacterCommandResult.accepted(&"contract_valid", "Skeleton matches contract %s v%d." % [String(rig_id), version])
