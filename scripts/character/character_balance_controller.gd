class_name CharacterBalanceController
extends RefCounted

## Landing assessment and short balance-recovery coordinator. It consumes
## measured contact data (pre-move impact along the floor normal, horizontal
## speed, floor slope) and produces a landing class plus a bounded recovery
## window. A normal jump is deliberately stable: recovery is reserved for
## measured hard impacts or hard/fast landings on genuinely steep slopes.
## This is a gameplay-grounded balance model, not a full-body physics solver.

enum BalanceState { STABLE, ABSORBING, RECOVERING, UNSTABLE }
const STATE_NAMES: Array[StringName] = [&"stable", &"absorbing", &"recovering", &"unstable"]
const KIND_NONE: StringName = &"none"
const KIND_SOFT: StringName = &"soft"
const KIND_NORMAL: StringName = &"normal"
const KIND_RUNNING: StringName = &"running"
const KIND_HARD: StringName = &"hard"
const KIND_UNSTABLE: StringName = &"unstable"

var state: BalanceState = BalanceState.STABLE
var recovery_remaining: float = 0.0
var recovery_total: float = 0.0
var control_scale: float = 1.0
var compression: float = 0.0
var last_kind: StringName = KIND_NONE
var transition_count: int = 0
var _base_control_scale: float = 1.0
var _base_compression: float = 0.0
var _config: CharacterMovementConfig


func _init(config: CharacterMovementConfig = null) -> void:
	configure(config)


func configure(config: CharacterMovementConfig) -> void:
	_config = config if config != null else CharacterMovementConfig.new()
	# Keep an active recovery but clamp its scale to the new configuration.
	if state != BalanceState.STABLE:
		_base_control_scale = clampf(_base_control_scale, 0.0, 1.0)
		control_scale = clampf(control_scale, 0.0, 1.0)


func reset() -> void:
	if state != BalanceState.STABLE or recovery_remaining > 0.0:
		transition_count += 1
	state = BalanceState.STABLE
	recovery_remaining = 0.0
	recovery_total = 0.0
	control_scale = 1.0
	compression = 0.0
	last_kind = KIND_NONE
	_base_control_scale = 1.0
	_base_compression = 0.0


func begin_airborne() -> void:
	## Starting a jump cancels a previous landing recovery: recovery restricts
	## ground control, not the voluntary jump that leaves the ground.
	if state != BalanceState.STABLE:
		transition_count += 1
	state = BalanceState.STABLE
	recovery_remaining = 0.0
	recovery_total = 0.0
	control_scale = 1.0
	compression = 0.0
	last_kind = KIND_NONE
	_base_control_scale = 1.0
	_base_compression = 0.0


func evaluate_landing(impact_speed: float, horizontal_speed: float, slope_degrees: float) -> Dictionary:
	## Returns a compact classification dictionary for diagnostics/events and
	## updates recovery state. Only scalar work; no allocations on non-landings.
	var cfg := _config
	var impact := maxf(0.0, impact_speed) if is_finite(impact_speed) else 0.0
	var hspd := maxf(0.0, horizontal_speed) if is_finite(horizontal_speed) else 0.0
	var slope := clampf(slope_degrees, 0.0, 180.0) if is_finite(slope_degrees) else 0.0
	var soft_impact := cfg.landing_soft_impact
	var normal_impact := cfg.landing_normal_impact
	var hard_impact := cfg.landing_hard_impact
	var extreme_impact := cfg.unstable_landing_impact
	var steep := slope >= cfg.unstable_slope_degrees
	var extreme := impact >= extreme_impact
	var steep_hard := steep and impact >= cfg.unstable_slope_impact
	var steep_fast := steep and impact >= soft_impact and hspd >= cfg.unstable_slope_speed * 1.5
	var running_speed := cfg.walk_speed * 1.15

	var kind: StringName
	var new_state: BalanceState
	var recovery := 0.0
	var base_control := 1.0
	var base_compression := 0.0
	var reason: String
	if extreme or steep_hard or steep_fast:
		kind = KIND_UNSTABLE
		new_state = BalanceState.UNSTABLE
		recovery = cfg.unstable_recovery_time
		base_control = cfg.unstable_control_scale
		base_compression = 0.14
		if extreme:
			reason = "impact %.2f m/s exceeded the unstable threshold" % impact
		elif steep_hard:
			reason = "hard %.2f m/s impact on a %.1f degree slope" % [impact, slope]
		else:
			reason = "fast %.2f m/s landing on a %.1f degree slope" % [hspd, slope]
	elif impact > normal_impact:
		kind = KIND_HARD
		new_state = BalanceState.RECOVERING
		recovery = cfg.hard_recovery_time
		base_control = cfg.hard_control_scale
		base_compression = 0.08
		reason = "hard impact %.2f m/s exceeded %.2f m/s" % [impact, normal_impact]
	elif impact <= soft_impact and hspd < cfg.walk_speed * 0.9:
		kind = KIND_SOFT
		new_state = BalanceState.STABLE
		reason = "soft impact %.2f m/s" % impact
	elif hspd >= running_speed and impact <= normal_impact:
		kind = KIND_RUNNING
		new_state = BalanceState.ABSORBING
		recovery = cfg.normal_recovery_time
		base_control = 1.0
		base_compression = 0.015
		reason = "moving landing at %.2f m/s with %.2f m/s normal impact" % [hspd, impact]
	elif impact <= normal_impact:
		kind = KIND_NORMAL
		new_state = BalanceState.ABSORBING
		recovery = cfg.normal_recovery_time
		base_control = 1.0
		base_compression = 0.025
		reason = "normal impact %.2f m/s within the stable jump range" % impact
	else:
		# Between hard and extreme thresholds: bounded recovery, never a stumble.
		kind = KIND_HARD
		new_state = BalanceState.RECOVERING
		recovery = cfg.hard_recovery_time
		base_control = cfg.hard_control_scale
		base_compression = 0.08
		reason = "hard impact %.2f m/s" % impact

	state = new_state
	transition_count += 1
	last_kind = kind
	_base_control_scale = clampf(base_control, 0.0, 1.0)
	_base_compression = clampf(base_compression, 0.0, 0.25)
	recovery_total = maxf(0.0, recovery)
	recovery_remaining = recovery_total
	control_scale = _base_control_scale if recovery_total > 0.0 else 1.0
	compression = _base_compression if recovery_total > 0.0 else 0.0
	if recovery_total <= 0.0 and state == BalanceState.ABSORBING:
		state = BalanceState.STABLE
		transition_count += 1

	return {
		"kind": kind,
		"balance_state": get_state_name(),
		"impact_speed": impact,
		"horizontal_speed": hspd,
		"slope_degrees": slope,
		"recovery_duration": recovery_total,
		"control_scale": control_scale,
		"compression": compression,
		"reason": reason,
	}


func update(delta: float, grounded: bool) -> void:
	if state == BalanceState.STABLE or recovery_remaining <= 0.0:
		control_scale = 1.0
		compression = 0.0
		if state != BalanceState.STABLE:
			state = BalanceState.STABLE
			transition_count += 1
		return
	if not grounded:
		# No ground support means no ground recovery torque/control penalty.
		control_scale = 1.0
		compression = 0.0
		return
	recovery_remaining = maxf(0.0, recovery_remaining - maxf(delta, 0.0))
	var fraction := recovery_remaining / maxf(recovery_total, 0.0001)
	control_scale = lerpf(1.0, _base_control_scale, fraction)
	compression = _base_compression * fraction
	if recovery_remaining <= 0.0:
		control_scale = 1.0
		compression = 0.0
		state = BalanceState.STABLE
		transition_count += 1


func is_recovering() -> bool:
	return state == BalanceState.RECOVERING or state == BalanceState.UNSTABLE


func get_state_name() -> StringName:
	return STATE_NAMES[state]


func get_landing_kind_name() -> StringName:
	return last_kind


func get_control_scale() -> float:
	return control_scale


func get_compression() -> float:
	return compression


func get_recovery_remaining() -> float:
	return recovery_remaining
