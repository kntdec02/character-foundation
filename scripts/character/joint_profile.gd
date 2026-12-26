class_name JointProfile
extends Resource

## A conservative, configurable joint guardrail for one bone.
## Angles are stored in degrees for designers and converted to radians by the
## modifier. Axes are expressed in the bone's rest-local coordinate frame.
##
## These are game-rig heuristics, not medical claims or universal anatomy.

enum Mode { SWING_TWIST, HINGE }

@export var mode: Mode = Mode.SWING_TWIST
## Semantic bone role this profile targets (resolved through CharacterDefinition).
## Leave empty to key the profile directly by bone name.
@export var role: StringName = &""
## When true, the twist axis is derived from the rest-pose longitudinal bone
## direction instead of the fixed twist_axis value.
@export var auto_twist_axis: bool = false
## Optional descendant bone used to derive the longitudinal rest direction.
@export var twist_reference_bone: StringName = &""
## Maximum cone angle away from rest (SWING_TWIST).
@export_range(0.0, 180.0, 0.5) var swing_limit_degrees: float = 45.0
## Maximum twist around twist_axis, applied symmetrically (SWING_TWIST).
@export_range(0.0, 180.0, 0.5) var twist_limit_degrees: float = 25.0
@export var twist_axis: Vector3 = Vector3.UP
## Rotation axis for a HINGE joint.
@export var hinge_axis: Vector3 = Vector3.RIGHT
## Allowed signed hinge angle range around hinge_axis.
@export_range(-180.0, 180.0, 0.5) var hinge_min_degrees: float = -10.0
@export_range(-180.0, 180.0, 0.5) var hinge_max_degrees: float = 135.0
## 0 disables angular velocity limiting. Positive values are degrees/second.
@export_range(0.0, 2000.0, 1.0) var max_speed_degrees: float = 0.0
## Optional label for debug UI.
@export var display_name: String = ""


func _init() -> void:
	twist_axis = Vector3.UP
	hinge_axis = Vector3.RIGHT


func resolve_twist_axis(skeleton: Skeleton3D, bone_idx: int) -> Vector3:
	## Resolve the swing-twist axis in the bone's rest-local frame. Static axis
	## profiles keep their authored vector; automatic profiles derive the
	## longitudinal direction from the actual skeleton hierarchy.
	if not auto_twist_axis:
		return _safe_axis(twist_axis, Vector3.UP)
	if skeleton == null or bone_idx < 0 or bone_idx >= skeleton.get_bone_count():
		return _safe_axis(twist_axis, Vector3.UP)
	var reference_idx := -1
	if twist_reference_bone != &"":
		reference_idx = skeleton.find_bone(String(twist_reference_bone))
	else:
		var best_distance := 0.0
		for idx in skeleton.get_bone_count():
			if skeleton.get_bone_parent(idx) != bone_idx:
				continue
			var child_origin := skeleton.get_bone_rest(idx).origin
			var distance := child_origin.length()
			if distance > best_distance:
				best_distance = distance
				reference_idx = idx
	if reference_idx < 0:
		var parent_idx := skeleton.get_bone_parent(bone_idx)
		if parent_idx >= 0:
			reference_idx = parent_idx
	if reference_idx >= 0 and reference_idx != bone_idx:
		var bone_global := skeleton.get_bone_global_rest(bone_idx)
		var ref_global := skeleton.get_bone_global_rest(reference_idx)
		var direction := bone_global.basis.inverse() * (ref_global.origin - bone_global.origin)
		if direction.is_finite() and direction.length_squared() > 0.000001:
			return direction.normalized()
	return _safe_axis(twist_axis, Vector3.UP)


func clamp_delta(delta: Quaternion) -> Quaternion:
	## Clamp a rest-relative rotation delta against the authored twist axis.
	return clamp_delta_with_axis(delta, _safe_axis(twist_axis, Vector3.UP))


func clamp_delta_with_axis(delta: Quaternion, twist_axis_local: Vector3) -> Quaternion:
	## Clamp a rest-relative rotation delta using a resolved local twist axis.
	var q := _normalized(delta)
	if mode == Mode.HINGE:
		var axis := _safe_axis(hinge_axis, Vector3.RIGHT)
		var angle := signed_angle_about(q, axis)
		angle = clampf(angle, deg_to_rad(hinge_min_degrees), deg_to_rad(hinge_max_degrees))
		return Quaternion(axis, angle)
	# Swing-twist decomposition around the resolved longitudinal axis.
	var t_axis := _safe_axis(twist_axis_local, Vector3.UP)
	var twist_angle := signed_angle_about(q, t_axis)
	var original_twist := Quaternion(t_axis, twist_angle)
	var lim_twist := deg_to_rad(clampf(twist_limit_degrees, 0.0, 180.0))
	twist_angle = clampf(twist_angle, -lim_twist, lim_twist)
	var clamped_twist := Quaternion(t_axis, twist_angle)
	# Left swing-twist decomposition q = twist * swing. Remove the ORIGINAL
	# twist before clamping the swing; using the clamped twist here would leave
	# the excess twist inside the swing term for pure-twist rotations.
	var swing := (original_twist.inverse() * q).normalized()
	if swing.w < 0.0:
		swing = -swing
	var swing_angle := 2.0 * acos(clampf(swing.w, -1.0, 1.0))
	var lim_swing := deg_to_rad(clampf(swing_limit_degrees, 0.0, 180.0))
	if swing_angle > lim_swing:
		var swing_vec := Vector3(swing.x, swing.y, swing.z)
		if swing_vec.length_squared() > 0.0000001:
			swing = Quaternion(swing_vec.normalized(), lim_swing)
		else:
			swing = Quaternion.IDENTITY
	return (clamped_twist * swing).normalized()


func fits(delta: Quaternion) -> bool:
	var q := _normalized(delta)
	var clamped := clamp_delta(q)
	return absf(q.dot(clamped)) > 0.9999


func fits_with_axis(delta: Quaternion, twist_axis_local: Vector3) -> bool:
	var q := _normalized(delta)
	var clamped := clamp_delta_with_axis(q, twist_axis_local)
	return absf(q.dot(clamped)) > 0.9999


static func signed_angle_about(q: Quaternion, axis: Vector3) -> float:
	## Signed rotation angle around `axis`, wrapped to (-PI, PI].
	var n := q.normalized()
	if n.w < 0.0:
		n = -n
	return 2.0 * atan2(Vector3(n.x, n.y, n.z).dot(axis), n.w)


static func _extract_twist(q: Quaternion, axis: Vector3) -> Quaternion:
	var projection := Vector3(q.x, q.y, q.z).dot(axis)
	return Quaternion(axis.x * projection, axis.y * projection, axis.z * projection, q.w).normalized()


static func _normalized(q: Quaternion) -> Quaternion:
	if q.length_squared() < 0.000001:
		return Quaternion.IDENTITY
	var n := q.normalized()
	if n.w < 0.0:
		n = -n
	return n


static func _safe_axis(axis: Vector3, fallback: Vector3) -> Vector3:
	if not axis.is_finite() or axis.length_squared() < 0.000001:
		return fallback
	return axis.normalized()
