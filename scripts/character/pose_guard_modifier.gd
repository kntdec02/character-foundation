class_name PoseGuardModifier
extends SkeletonModifier3D

## Final-pass anatomical guardrail, body-scale commit, two-bone IK and manual
## rest-local joint pose layer for one Skeleton3D.
##
## Intended placement: last child modifier on the skeleton, after WiggleBone /
## SpringBone / LookAt / EyeJitter modifiers. Evaluation order per frame:
##   animation -> earlier secondary/look-at modifiers -> body scale commit
##   -> IK chains -> manual joint deltas -> final joint limit guardrails.
##
## This modifier relies on an AnimationPlayer (or reset) supplying the base pose
## every frame, which the foundation's LocomotionAnimator always does.

var profiles: Dictionary = {}  # StringName bone_name -> JointProfile
var manual_rotations: Dictionary = {}  # StringName bone_name -> Quaternion delta
## Skeleton-space procedural rotations (jump/landing lifecycle) applied after
## manual deltas and before guardrails. Weighted by the producer already.
var procedural_rotations: Dictionary = {}  # StringName bone_name -> Quaternion
## Skeleton-space high-level Action SDK pose rotations applied after jump
## procedural rotations and before guardrails. Pre-clamped by the same joint
## profiles, final guardrails remain authoritative. Independent of the jump
## layer so locomotion/jump presentation and action gestures can compose.
var action_rotations: Dictionary = {}  # StringName bone_name -> Quaternion
## Detached IK foot controls (Rosalie Foot.* parented under Root, not Shin):
## foot bone -> {"root": thigh bone, "mid": shin bone}. The foot control is
## carried rigidly by the procedural leg rotation so its mesh follows the shin.
var procedural_attachments: Dictionary = {}  # StringName foot_bone -> {root, mid}

var _root_scale: Vector3 = Vector3.ONE
var _head_scale: float = 1.0
var _limb_length: float = 1.0

var _chains: Dictionary = {}  # StringName chain_id -> target data
var _chain_runtime: Dictionary = {}  # chain_id -> {weight, distance, clamped, error}
var _resolved_profiles: Dictionary = {}  # int bone index -> JointProfile
var _resolved_twist_axes: Dictionary = {}  # int bone index -> rest-local Vector3
var _scale_bone_names: Dictionary = {}
var _root_bone_idx: int = -1
var _head_bone_idx: int = -1
var _limb_bone_indices: Array[int] = []
var _last_clamped_delta: Dictionary = {}  # int -> Quaternion
var _violation_counts: Dictionary = {}  # int -> int clamp frames
var _clamp_count: int = 0
var _cache_valid: bool = false


func _invalidate_cache() -> void:
	_cache_valid = false


func _ensure_cache(skeleton: Skeleton3D) -> void:
	if _cache_valid and skeleton != null:
		return
	_resolved_profiles.clear()
	_resolved_twist_axes.clear()
	_limb_bone_indices.clear()
	_root_bone_idx = -1
	_head_bone_idx = -1
	if skeleton == null:
		return
	for bone_name in profiles:
		var idx := skeleton.find_bone(String(bone_name))
		if idx >= 0 and profiles[bone_name] is JointProfile:
			var profile := profiles[bone_name] as JointProfile
			_resolved_profiles[idx] = profile
			if profile.mode == JointProfile.Mode.SWING_TWIST:
				_resolved_twist_axes[idx] = profile.resolve_twist_axis(skeleton, idx)
	# Body-scale commit bones come from the character definition roles when
	# supplied, with Rosalie names retained as the legacy fallback.
	var root_name := String(_scale_bone_names.get("root", "Root"))
	var head_name := String(_scale_bone_names.get("head", "Head"))
	var arm_l_name := String(_scale_bone_names.get("upper_arm_left", "Upper_Arm.L"))
	var arm_r_name := String(_scale_bone_names.get("upper_arm_right", "Upper_Arm.R"))
	var leg_l_name := String(_scale_bone_names.get("thigh_left", "Tigh.L"))
	var leg_r_name := String(_scale_bone_names.get("thigh_right", "Tigh.R"))
	_root_bone_idx = skeleton.find_bone(root_name)
	_head_bone_idx = skeleton.find_bone(head_name)
	for limb_name in [arm_l_name, arm_r_name, leg_l_name, leg_r_name]:
		var limb_idx := skeleton.find_bone(String(limb_name))
		if limb_idx >= 0:
			_limb_bone_indices.append(limb_idx)
	_cache_valid = true


func set_profiles(new_profiles: Dictionary) -> void:
	profiles = new_profiles.duplicate()
	_invalidate_cache()


func set_scale_bone_names(root_bone: String, head_bone: String, upper_arm_left: String,
		upper_arm_right: String, thigh_left: String, thigh_right: String) -> void:
	_scale_bone_names = {
		"root": root_bone,
		"head": head_bone,
		"upper_arm_left": upper_arm_left,
		"upper_arm_right": upper_arm_right,
		"thigh_left": thigh_left,
		"thigh_right": thigh_right,
	}
	_invalidate_cache()


func get_scale_bone_names() -> Dictionary:
	return _scale_bone_names.duplicate()


func get_resolved_twist_axis(bone_name: StringName) -> Vector3:
	var skeleton := get_skeleton()
	if skeleton == null:
		return Vector3.UP
	var idx := skeleton.find_bone(String(bone_name))
	if idx < 0:
		return Vector3.UP
	return _resolved_twist_axes.get(idx, Vector3.UP) as Vector3


func set_body_scales(root_scale: Vector3, head_scale: float, limb_length: float) -> void:
	_root_scale = root_scale if root_scale.is_finite() else Vector3.ONE
	_head_scale = head_scale if is_finite(head_scale) else 1.0
	_limb_length = limb_length if is_finite(limb_length) else 1.0


func set_manual_delta(bone_name: StringName, delta: Quaternion) -> void:
	manual_rotations[bone_name] = delta.normalized()


func clear_manual_delta(bone_name: StringName) -> void:
	manual_rotations.erase(bone_name)


func clear_manual_deltas() -> void:
	manual_rotations.clear()


func set_chain(chain_id: StringName, root_bone: String, mid_bone: String, end_bone: String,
		target_world: Vector3, pole_world: Vector3, weight: float = 1.0) -> void:
	_chains[chain_id] = {
		"root": root_bone,
		"mid": mid_bone,
		"end": end_bone,
		"target_world": target_world,
		"pole_world": pole_world,
		"weight": clampf(weight, 0.0, 1.0),
	}
	if not _chain_runtime.has(chain_id):
		_chain_runtime[chain_id] = {"weight": 0.0, "distance": 0.0, "clamped": false, "error": 0.0, "reachable": 0.0}


func clear_chain(chain_id: StringName) -> void:
	_chains.erase(chain_id)
	_chain_runtime.erase(chain_id)


func clear_chains() -> void:
	_chains.clear()
	_chain_runtime.clear()


func get_chain_info(chain_id: StringName) -> Dictionary:
	return (_chain_runtime.get(chain_id, {}) as Dictionary).duplicate()


func get_chains_snapshot() -> Dictionary:
	return _chains.duplicate(true)


func get_clamp_count() -> int:
	return _clamp_count


func get_violation_counts() -> Dictionary:
	## Per-bone count of guardrail-clamped frames since last runtime reset.
	var result: Dictionary = {}
	var skeleton := get_skeleton()
	for idx in _violation_counts:
		var bone_name := String(skeleton.get_bone_name(int(idx))) if skeleton != null else str(idx)
		result[bone_name] = int(_violation_counts[idx])
	return result


func has_evaluated_delta(bone_name: StringName) -> bool:
	var skeleton := get_skeleton()
	if skeleton == null:
		return false
	var idx := skeleton.find_bone(String(bone_name))
	return idx >= 0 and _last_clamped_delta.has(idx)


func get_evaluated_delta(bone_name: StringName, fallback: Quaternion = Quaternion.IDENTITY) -> Quaternion:
	## Final rest-local pose delta produced by the last modifier pass. Reading
	## Skeleton3D bone poses outside the skeleton update can return the rolled
	## back animation base pose, so queries should prefer this value.
	var skeleton := get_skeleton()
	if skeleton == null:
		return fallback
	var idx := skeleton.find_bone(String(bone_name))
	if idx < 0 or not _last_clamped_delta.has(idx):
		return fallback
	return _last_clamped_delta[idx] as Quaternion


func reset_runtime_state() -> void:
	_last_clamped_delta.clear()
	_violation_counts.clear()
	_clamp_count = 0
	_chain_runtime.clear()
	_chain_runtime.clear()
	for chain_id in _chains:
		_chain_runtime[chain_id] = {"weight": 0.0, "distance": 0.0, "clamped": false, "error": 0.0, "reachable": 0.0}


func _process_modification_with_delta(delta: float) -> void:
	# Godot 4.7 calls this virtual with the evaluation delta. (The older
	# _process_modification() hook is no longer the engine entry point.)
	var skeleton := get_skeleton()
	if skeleton == null or skeleton.get_bone_count() == 0:
		return
	_ensure_cache(skeleton)
	_apply_body_scales(skeleton)
	_apply_chains(skeleton, delta)
	_apply_manual_deltas(skeleton)
	_apply_procedural_rotations(skeleton)
	_apply_action_rotations(skeleton)
	_apply_guardrails(skeleton, delta)


func _process_modification() -> void:
	# Compatibility helper for direct calls/tools; the engine uses the delta form.
	_process_modification_with_delta(get_process_delta_time())


func _apply_body_scales(skeleton: Skeleton3D) -> void:
	# Root, arms and thighs have no authored scale tracks in the shipped clips;
	# animation does not reset those pose scales each tick. Write them
	# absolutely (rest scale * requested factor) so modifiers never compound.
	# Head DOES have an authored scale track (value 1), so multiply the current
	# animation/base scale for it instead. Bone names are mapped by the rig.
	if _root_bone_idx >= 0:
		var root_base := skeleton.get_bone_rest(_root_bone_idx).basis.get_scale()
		if not root_base.is_finite():
			root_base = Vector3.ONE
		skeleton.set_bone_pose_scale(_root_bone_idx, root_base * _root_scale)
	if _head_bone_idx >= 0:
		var head_current := skeleton.get_bone_pose_scale(_head_bone_idx)
		if not head_current.is_finite():
			head_current = skeleton.get_bone_rest(_head_bone_idx).basis.get_scale()
			if not head_current.is_finite():
				head_current = Vector3.ONE
		skeleton.set_bone_pose_scale(_head_bone_idx, head_current * Vector3.ONE * _head_scale)
	var limb_scale := Vector3(1.0, _limb_length, 1.0)
	for idx in _limb_bone_indices:
		var limb_rest := skeleton.get_bone_rest(idx).basis.get_scale()
		if not limb_rest.is_finite():
			limb_rest = Vector3.ONE
		skeleton.set_bone_pose_scale(idx, limb_rest * limb_scale)
	skeleton.force_update_all_bone_transforms()


func _apply_chains(skeleton: Skeleton3D, dt: float) -> void:
	for chain_id in _chains.keys():
		var chain: Dictionary = _chains[chain_id]
		var root_i := skeleton.find_bone(String(chain["root"]))
		var mid_i := skeleton.find_bone(String(chain["mid"]))
		var end_i := skeleton.find_bone(String(chain["end"]))
		if root_i < 0 or mid_i < 0 or end_i < 0:
			_chain_runtime[chain_id] = {"weight": 0.0, "distance": 0.0, "clamped": true, "error": 0.0, "reachable": 0.0, "missing_bone": true}
			continue
		var state: Dictionary = _chain_runtime.get(chain_id, {"weight": 0.0})
		var current_weight := float(state.get("weight", 0.0))
		var target_weight := float(chain.get("weight", 1.0))
		current_weight = move_toward(current_weight, target_weight, maxf(dt, 0.0) * 6.0)
		var target_world: Vector3 = chain["target_world"]
		var pole_world: Vector3 = chain["pole_world"]
		if not target_world.is_finite() or not pole_world.is_finite():
			state["weight"] = 0.0
			_chain_runtime[chain_id] = state
			continue
		# Rosalie's foot/toe bones sit under Root -> Ankle_Pivot -> ... rather
		# than as children of Shin.L. For such chains solve the thigh/shin leg
		# against a virtual shin-tip at the authored foot rest offset, then
		# translate the foot control chain so Foot.L reaches the solved target.
		var virtual_end := not _is_descendant_of(skeleton, end_i, mid_i)
		var end_offset_local := Vector3.ZERO
		if virtual_end:
			var rest_mid := skeleton.get_bone_global_rest(mid_i)
			var rest_end := skeleton.get_bone_global_rest(end_i)
			end_offset_local = rest_mid.affine_inverse() * rest_end.origin
		var info := _solve_two_bone(skeleton, root_i, mid_i, end_i, target_world, pole_world, current_weight, virtual_end, end_offset_local)
		info["weight"] = current_weight
		_chain_runtime[chain_id] = info


func _is_descendant_of(skeleton: Skeleton3D, bone_i: int, ancestor_i: int) -> bool:
	var cur := skeleton.get_bone_parent(bone_i)
	while cur >= 0:
		if cur == ancestor_i:
			return true
		cur = skeleton.get_bone_parent(cur)
	return false


func _translate_foot_control(skeleton: Skeleton3D, foot_i: int, delta_skeleton: Vector3) -> void:
	## Translate the top-level foot control bone (Ankle_Pivot.L/R) so its
	## descendant Foot bone moves by delta_skeleton without changing foot
	## rotation or breaking the Root branch layout.
	var root_i := skeleton.find_bone("Root")
	var ctrl_i := foot_i
	var parent_i := skeleton.get_bone_parent(ctrl_i)
	while parent_i >= 0 and parent_i != root_i:
		ctrl_i = parent_i
		parent_i = skeleton.get_bone_parent(ctrl_i)
	if parent_i < 0:
		return
	var parent_global := skeleton.get_bone_global_pose(parent_i)
	var local_delta := parent_global.basis.inverse() * delta_skeleton
	var pose_pos := skeleton.get_bone_pose_position(ctrl_i)
	skeleton.set_bone_pose_position(ctrl_i, pose_pos + local_delta)


func _solve_two_bone(skeleton: Skeleton3D, root_i: int, mid_i: int, end_i: int,
		target_world: Vector3, pole_world: Vector3, weight: float,
		virtual_end: bool = false, end_offset_local: Vector3 = Vector3.ZERO) -> Dictionary:
	var to_local := skeleton.global_transform.affine_inverse()
	var target := to_local * target_world
	var pole := to_local * pole_world

	var a_pos := skeleton.get_bone_global_pose(root_i).origin
	var mid_pose_start := skeleton.get_bone_global_pose(mid_i)
	var b_pos := mid_pose_start.origin
	var c_pos := skeleton.get_bone_global_pose(end_i).origin
	var c_effective := c_pos
	if virtual_end:
		c_effective = mid_pose_start * end_offset_local
	var l1 := a_pos.distance_to(b_pos)
	var l2 := b_pos.distance_to(c_effective)
	var max_reach := maxf(l1 + l2 - 0.002, 0.0)
	var min_reach := absf(l1 - l2) + 0.002
	if max_reach < 0.002:
		return {"weight": weight, "distance": 0.0, "clamped": true, "error": 0.0, "reachable": 0.0}
	var requested_distance := a_pos.distance_to(target)
	var clamped_distance := clampf(requested_distance, min_reach, max_reach)
	var clamped := absf(clamped_distance - requested_distance) > 0.001
	var direction := target - a_pos
	if direction.length_squared() < 0.00000001:
		direction = Vector3(0.0, max_reach, 0.0)
	direction = direction.normalized()
	var effective_target := a_pos + direction * clamped_distance
	if weight < 0.999:
		effective_target = c_effective.lerp(effective_target, clampf(weight, 0.0, 1.0))
	var solve_target := a_pos + direction * clampf(a_pos.distance_to(effective_target), min_reach, max_reach)

	var pole_vec := pole - a_pos
	pole_vec -= direction * pole_vec.dot(direction)
	if pole_vec.length_squared() < 0.000001:
		# Stable bend: use skeleton local +Z projected perpendicular to the aim.
		pole_vec = Vector3(0.0, 0.0, 1.0)
		pole_vec -= direction * pole_vec.dot(direction)
		if pole_vec.length_squared() < 0.000001:
			pole_vec = direction.cross(Vector3.RIGHT)
	var bend_dir := pole_vec.normalized()
	var d := a_pos.distance_to(solve_target)
	var along := (l1 * l1 - l2 * l2 + d * d) / (2.0 * maxf(d, 0.0001))
	var height_sq := maxf(l1 * l1 - along * along, 0.0)
	var height := sqrt(height_sq)
	var new_mid_pos := a_pos + direction * along + bend_dir * height

	# Hinge-constrained two-bone solve: rotate the upper bone so the hinge axis
	# lies in the bend plane (no out-of-plane twist on the elbow/knee), then
	# swing the lower bone only around its authored hinge axis. The previous
	# shortest-arc lower rotation produced arbitrary-axis deltas that the final
	# joint guardrail clamped, pulling the end effector off the target.
	var mid_profile := _resolved_profiles.get(mid_i) as JointProfile
	var use_hinge := mid_profile != null and mid_profile.mode == JointProfile.Mode.HINGE \
		and skeleton.get_bone_parent(mid_i) == root_i
	var hinge_local := Vector3.RIGHT
	var rest_mid_q := Quaternion.IDENTITY
	if use_hinge:
		hinge_local = mid_profile.hinge_axis
		if not hinge_local.is_finite() or hinge_local.length_squared() < 0.000001:
			hinge_local = Vector3.RIGHT
		hinge_local = hinge_local.normalized()
		rest_mid_q = skeleton.get_bone_rest(mid_i).basis.get_rotation_quaternion().normalized()

	# Rotate upper bone so its child points at the solved elbow/knee.
	var root_global := skeleton.get_bone_global_pose(root_i)
	var old_upper := (b_pos - a_pos)
	var upper_target_dir := (new_mid_pos - a_pos).normalized()
	if old_upper.length_squared() > 0.00000001:
		var q_root := Quaternion(old_upper.normalized(), upper_target_dir)
		if use_hinge:
			var lower_goal_dir := (solve_target - new_mid_pos)
			if lower_goal_dir.length_squared() > 0.00000001:
				lower_goal_dir = lower_goal_dir.normalized()
				var hinge_pre := (root_global.basis * (rest_mid_q * hinge_local)).normalized()
				var hinge_after := (Basis(q_root) * hinge_pre)
				var hinge_proj := hinge_after - upper_target_dir * hinge_after.dot(upper_target_dir)
				var bend_normal := upper_target_dir.cross(lower_goal_dir)
				if hinge_proj.length_squared() > 0.0000001 and bend_normal.length_squared() > 0.0000001:
					hinge_proj = hinge_proj.normalized()
					bend_normal = bend_normal.normalized()
					# Choose the bend-plane normal closest to the current hinge so
					# the upper bone only twists the minimum needed.
					if hinge_proj.dot(bend_normal) < 0.0:
						bend_normal = -bend_normal
					var twist_angle := atan2(upper_target_dir.dot(hinge_proj.cross(bend_normal)), hinge_proj.dot(bend_normal))
					q_root = Quaternion(upper_target_dir, twist_angle) * q_root
		var root_basis_new := Basis(q_root) * root_global.basis.orthonormalized()
		_set_bone_rotation_from_basis(skeleton, root_i, root_basis_new, root_global.origin)
	skeleton.force_update_all_bone_transforms()

	# Rotate lower bone around its hinge axis so the end bone reaches the target.
	var mid_global := skeleton.get_bone_global_pose(mid_i)
	var b_now := mid_global.origin
	var c_now := skeleton.get_bone_global_pose(end_i).origin
	if virtual_end:
		c_now = mid_global * end_offset_local
	var old_lower := c_now - b_now
	var new_lower := solve_target - b_now
	if old_lower.length_squared() > 0.00000001 and new_lower.length_squared() > 0.00000001:
		if use_hinge:
			var root_basis_after := skeleton.get_bone_global_pose(root_i).basis.orthonormalized()
			var hinge_axis := (root_basis_after * (rest_mid_q * hinge_local)).normalized()
			var old_proj := old_lower - hinge_axis * old_lower.dot(hinge_axis)
			var new_proj := new_lower - hinge_axis * new_lower.dot(hinge_axis)
			if old_proj.length_squared() > 0.00000001 and new_proj.length_squared() > 0.00000001:
				old_proj = old_proj.normalized()
				new_proj = new_proj.normalized()
				var hinge_angle := atan2(hinge_axis.dot(old_proj.cross(new_proj)), old_proj.dot(new_proj))
				var q_mid_hinge := Quaternion(hinge_axis, hinge_angle)
				var mid_basis_hinge := Basis(q_mid_hinge) * mid_global.basis.orthonormalized()
				_set_bone_rotation_from_basis(skeleton, mid_i, mid_basis_hinge, b_now)
			else:
				var q_mid_fb := Quaternion(old_lower.normalized(), new_lower.normalized())
				var mid_basis_fb := Basis(q_mid_fb) * mid_global.basis.orthonormalized()
				_set_bone_rotation_from_basis(skeleton, mid_i, mid_basis_fb, b_now)
		else:
			var q_mid := Quaternion(old_lower.normalized(), new_lower.normalized())
			var mid_basis_new := Basis(q_mid) * mid_global.basis.orthonormalized()
			_set_bone_rotation_from_basis(skeleton, mid_i, mid_basis_new, b_now)
	skeleton.force_update_all_bone_transforms()

	var actual := skeleton.get_bone_global_pose(end_i).origin
	if virtual_end:
		# virtual tip follows the shin pose, then the root-level foot control
		# branch is translated to the requested/clamped world target.
		actual = skeleton.get_bone_global_pose(mid_i) * end_offset_local
		var w := clampf(weight, 0.0, 1.0)
		if w > 0.0001:
			var foot_origin_now := skeleton.get_bone_global_pose(end_i).origin
			var unweighted_goal := a_pos + direction * clamped_distance
			var foot_goal := foot_origin_now.lerp(unweighted_goal, w)
			_translate_foot_control(skeleton, end_i, foot_goal - foot_origin_now)
			skeleton.force_update_all_bone_transforms()
			actual = skeleton.get_bone_global_pose(mid_i) * end_offset_local
	var error := actual.distance_to(solve_target)
	return {
		"weight": weight,
		"distance": requested_distance,
		"clamped": clamped,
		"error": error,
		"reachable": max_reach,
		"min_reach": min_reach,
		"lengths": Vector2(l1, l2),
	}


func _set_bone_rotation_from_basis(skeleton: Skeleton3D, bone_i: int, global_basis: Basis, global_origin: Vector3) -> void:
	var parent_i := skeleton.get_bone_parent(bone_i)
	var parent_global := skeleton.get_bone_global_pose(parent_i) if parent_i >= 0 else Transform3D.IDENTITY
	var global_new := Transform3D(global_basis, global_origin)
	var local_new := parent_global.affine_inverse() * global_new
	var q := local_new.basis.orthonormalized().get_rotation_quaternion()
	if not q.is_finite():
		return
	skeleton.set_bone_pose_rotation(bone_i, q.normalized())


func _apply_manual_deltas(skeleton: Skeleton3D) -> void:
	for bone_name in manual_rotations:
		var idx := skeleton.find_bone(String(bone_name))
		if idx < 0:
			continue
		var delta: Quaternion = manual_rotations[bone_name]
		if not delta.is_finite():
			continue
		var current := skeleton.get_bone_pose_rotation(idx)
		var next := (current * delta.normalized()).normalized()
		skeleton.set_bone_pose_rotation(idx, next)


func set_procedural_rotations(rotations: Dictionary) -> void:
	procedural_rotations = {}
	for key in rotations:
		var q: Variant = rotations[key]
		if not (q is Quaternion):
			continue
		var quat := q as Quaternion
		if not quat.is_finite():
			continue
		var normalized := quat.normalized()
		if absf(normalized.dot(Quaternion.IDENTITY)) < 0.999999:
			procedural_rotations[StringName(String(key))] = normalized


func clear_procedural_rotations() -> void:
	procedural_rotations.clear()


func reset_guard_speed_history() -> void:
	## Called on teleport/forced pose clears so the speed limiter does not compare
	## a fresh base clip pose against a removed procedural jump overlay.
	_last_clamped_delta.clear()


func get_procedural_rotations() -> Dictionary:
	return procedural_rotations.duplicate()


func set_action_rotations(rotations: Dictionary) -> void:
	action_rotations = _sanitized_rotation_layer(rotations)


func clear_action_rotations() -> void:
	action_rotations.clear()


func get_action_rotations() -> Dictionary:
	return action_rotations.duplicate()


static func _sanitized_rotation_layer(rotations: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	for key in rotations:
		var q: Variant = rotations[key]
		if not (q is Quaternion):
			continue
		var quat := q as Quaternion
		if not quat.is_finite():
			continue
		var normalized := quat.normalized()
		if absf(normalized.dot(Quaternion.IDENTITY)) < 0.999999:
			result[StringName(String(key))] = normalized
	return result


func set_procedural_attachments(attachments: Dictionary) -> void:
	procedural_attachments = {}
	for key in attachments:
		var data: Variant = attachments[key]
		if data is Dictionary and data.has("root") and data.has("mid"):
			procedural_attachments[StringName(String(key))] = {
				"root": StringName(String(data["root"])),
				"mid": StringName(String(data["mid"])),
			}


func get_procedural_attachments() -> Dictionary:
	return procedural_attachments.duplicate(true)


static func _procedural_bone_depth(skeleton: Skeleton3D, idx: int) -> int:
	var depth := 0
	var cur := skeleton.get_bone_parent(idx)
	while cur >= 0 and depth < 256:
		depth += 1
		cur = skeleton.get_bone_parent(cur)
	return depth


func _effective_global_rotation(skeleton: Skeleton3D, idx: int, cache: Dictionary) -> Quaternion:
	if cache.has(idx):
		return cache[idx] as Quaternion
	var local_q := skeleton.get_bone_pose_rotation(idx)
	if not local_q.is_finite():
		local_q = Quaternion.IDENTITY
	local_q = local_q.normalized()
	var parent_i := skeleton.get_bone_parent(idx)
	if parent_i < 0:
		return local_q
	var parent_q := _effective_global_rotation(skeleton, parent_i, cache)
	return (parent_q * local_q).normalized()


func _apply_procedural_rotations(skeleton: Skeleton3D) -> void:
	_apply_rotation_layer(skeleton, _resolve_rotation_indices(skeleton, procedural_rotations))


func _apply_action_rotations(skeleton: Skeleton3D) -> void:
	_apply_rotation_layer(skeleton, _resolve_rotation_indices(skeleton, action_rotations))


static func _resolve_rotation_indices(skeleton: Skeleton3D, source: Dictionary) -> Dictionary:
	# Resolve requested skeleton-space (character rest frame) rotations into bone
	# indices. These are converted to rest-local joint deltas below, matching
	# manual SetJointPose semantics and hinge guardrail axes.
	var rotations: Dictionary = {}
	for bone_name in source:
		var idx := skeleton.find_bone(String(bone_name))
		if idx < 0:
			continue
		var q: Variant = source[bone_name]
		if not (q is Quaternion):
			continue
		var quat := q as Quaternion
		if not quat.is_finite():
			continue
		quat = quat.normalized()
		if absf(quat.dot(Quaternion.IDENTITY)) >= 0.999999:
			continue
		rotations[idx] = quat
	return rotations


func _apply_rotation_layer(skeleton: Skeleton3D, rotations: Dictionary) -> void:
	if rotations.is_empty():
		return
	# Resolve point-attached IK foot controls whose bones are not descendants of
	# the shin. Only rigs with a procedural leg rotation engage them.
	var attach_by_foot: Dictionary = {}  # foot idx -> {thigh, shin}
	for foot_name in procedural_attachments:
		var data: Variant = procedural_attachments[foot_name]
		if not (data is Dictionary):
			continue
		var foot_idx := skeleton.find_bone(String(foot_name))
		var thigh_idx := skeleton.find_bone(String(data.get("root", "")))
		var shin_idx := skeleton.find_bone(String(data.get("mid", "")))
		if foot_idx < 0 or thigh_idx < 0 or shin_idx < 0:
			continue
		if rotations.has(thigh_idx) or rotations.has(shin_idx) or rotations.has(foot_idx):
			attach_by_foot[foot_idx] = {"thigh": thigh_idx, "shin": shin_idx}
	# Capture base global transforms before our rotations for attached feet.
	var base_globals: Dictionary = {}
	if not attach_by_foot.is_empty():
		skeleton.force_update_all_bone_transforms()
		for foot_idx in attach_by_foot:
			var pair: Dictionary = attach_by_foot[foot_idx]
			var thigh_idx: int = int(pair["thigh"])
			var shin_idx: int = int(pair["shin"])
			var parent_idx := skeleton.get_bone_parent(foot_idx)
			for idx in [thigh_idx, shin_idx, foot_idx, parent_idx]:
				var item_idx := int(idx)
				if item_idx >= 0 and not base_globals.has(item_idx):
					base_globals[item_idx] = skeleton.get_bone_global_pose(item_idx)
	# Apply ordinary rest-local joint deltas. Multiplying on the right keeps the
	# existing animation pose intact and lets hinge profiles see pure hinge
	# rotations in their authored rest-local axes.
	for idx in rotations:
		if attach_by_foot.has(idx):
			continue
		var q_world: Quaternion = rotations[idx]
		var rest_global := skeleton.get_bone_global_rest(idx).basis.orthonormalized()
		var rest_q := rest_global.get_rotation_quaternion()
		if not rest_q.is_finite():
			continue
		var delta_local := (rest_q.inverse() * q_world * rest_q).normalized()
		var current := skeleton.get_bone_pose_rotation(idx)
		if not current.is_finite():
			current = Quaternion.IDENTITY
		var next_local := (current * delta_local).normalized()
		if next_local.is_finite():
			# Author the procedural target inside the same anatomical profile the
			# final guardrail enforces. Base animation may already use much of a
			# limb's twist range (running walk arms on Rosalie), so clipping here
			# keeps guardrail telemetry clean while the guard remains authoritative.
			next_local = _clamp_local_pose_to_profile(skeleton, idx, next_local)
			skeleton.set_bone_pose_rotation(idx, next_local)
	# Carry detached foot IK controls with the procedural thigh/shin delta so the
	# foot mesh follows the folded knee instead of staying at the root control.
	for foot_idx in attach_by_foot:
		var pair: Dictionary = attach_by_foot[foot_idx]
		var thigh_idx: int = int(pair["thigh"])
		var shin_idx: int = int(pair["shin"])
		if not base_globals.has(foot_idx) or not base_globals.has(thigh_idx) or not base_globals.has(shin_idx):
			continue
		var q_thigh: Quaternion = rotations.get(thigh_idx, Quaternion.IDENTITY)
		var q_shin: Quaternion = rotations.get(shin_idx, Quaternion.IDENTITY)
		var q_extra: Quaternion = rotations.get(foot_idx, Quaternion.IDENTITY)
		var thigh_base: Transform3D = base_globals[thigh_idx]
		var shin_base: Transform3D = base_globals[shin_idx]
		var foot_base: Transform3D = base_globals[foot_idx]
		var hip0 := thigh_base.origin
		var knee0 := shin_base.origin
		var foot0 := foot_base.origin
		var knee1 := hip0 + q_thigh * (knee0 - hip0)
		var q_leg := (q_thigh * q_shin).normalized()
		var foot1 := knee1 + q_leg * (foot0 - knee0)
		var foot_global_q0 := foot_base.basis.orthonormalized().get_rotation_quaternion()
		var foot_global_q1 := (q_leg * q_extra * foot_global_q0).normalized()
		var parent_idx := skeleton.get_bone_parent(foot_idx)
		var parent_base: Transform3D = base_globals.get(parent_idx, Transform3D.IDENTITY)
		var parent_q := parent_base.basis.orthonormalized().get_rotation_quaternion()
		var local_q := (parent_q.inverse() * foot_global_q1).normalized()
		var local_pos := parent_base.affine_inverse() * foot1
		# Rigid leg carry plus base animation can approach or exceed the foot
		# control's anatomical swing profile (Rosalie's run/sprint jump apex).
		if local_q.is_finite():
			local_q = _clamp_local_pose_to_profile(skeleton, foot_idx, local_q)
		if local_q.is_finite() and local_pos.is_finite():
			skeleton.set_bone_pose_rotation(foot_idx, local_q)
			skeleton.set_bone_pose_position(foot_idx, local_pos)
	skeleton.force_update_all_bone_transforms()


func _clamp_local_pose_to_profile(skeleton: Skeleton3D, idx: int, local_q: Quaternion) -> Quaternion:
	var profile := _resolved_profiles.get(idx) as JointProfile
	if profile == null or not local_q.is_finite():
		return local_q
	var rest_local_q := skeleton.get_bone_rest(idx).basis.orthonormalized().get_rotation_quaternion()
	if not rest_local_q.is_finite():
		return local_q
	rest_local_q = rest_local_q.normalized()
	var delta_local := (rest_local_q.inverse() * local_q).normalized()
	if not delta_local.is_finite():
		return local_q
	var twist_axis := _resolved_twist_axes.get(idx, Vector3.UP) as Vector3
	var clamped_delta := profile.clamp_delta_with_axis(delta_local, twist_axis)
	if not clamped_delta.is_finite():
		return local_q
	if absf(delta_local.dot(clamped_delta)) < 0.9999:
		return (rest_local_q * clamped_delta).normalized()
	return local_q


func _apply_guardrails(skeleton: Skeleton3D, dt: float) -> void:
	for idx in _resolved_profiles:
		var profile: JointProfile = _resolved_profiles[idx]
		if profile == null:
			continue
		var rest_q := skeleton.get_bone_rest(idx).basis.get_rotation_quaternion()
		if not rest_q.is_finite():
			rest_q = Quaternion.IDENTITY
		else:
			rest_q = rest_q.normalized()
		var pose_q := skeleton.get_bone_pose_rotation(idx)
		if not pose_q.is_finite():
			# Discontinuity safeguard: never propagate non-finite animation data
			# into descendant bone transforms.
			pose_q = rest_q
			skeleton.set_bone_pose_rotation(idx, rest_q)
			_clamp_count += 1
			_violation_counts[idx] = int(_violation_counts.get(idx, 0)) + 1
		var delta := (rest_q.inverse() * pose_q).normalized()
		var twist_axis := _resolved_twist_axes.get(idx, Vector3.UP) as Vector3
		var clamped := profile.clamp_delta_with_axis(delta, twist_axis)
		if not clamped.is_finite():
			clamped = Quaternion.IDENTITY
		if profile.max_speed_degrees > 0.0 and dt > 0.0 and _last_clamped_delta.has(idx):
			var prev: Quaternion = _last_clamped_delta[idx]
			if prev.is_finite():
				var diff := prev.angle_to(clamped)
				# Process ticks can run far faster than the fixed animation/physics
				# step (notably headless CI). Floor the integration step to one 60 Hz
				# frame so normal blend progress is not misclassified as a teleport,
				# while real single-frame spikes still exceed the per-frame cap.
				var speed_dt := maxf(dt, 1.0 / 60.0)
				var max_step := deg_to_rad(profile.max_speed_degrees) * speed_dt
				if diff > max_step and diff > 0.000001:
					clamped = prev.slerp(clamped, max_step / diff).normalized()
		_last_clamped_delta[idx] = clamped
		if absf(delta.dot(clamped)) < 0.9999 or not pose_q.is_finite():
			_clamp_count += 1
			_violation_counts[idx] = int(_violation_counts.get(idx, 0)) + 1
			var next_pose := (rest_q * clamped).normalized()
			if next_pose.is_finite():
				skeleton.set_bone_pose_rotation(idx, next_pose)
