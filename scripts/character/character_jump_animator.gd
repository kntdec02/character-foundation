class_name CharacterJumpAnimator
extends RefCounted

## Deterministic procedural jump/landing pose source used when a character has
## no authored phase-aware jump clips (and as a coordination layer on top of
## authored air/landing clips). It turns the controller's physical jump state
## into skeleton-space anatomical rotations for the final PoseGuard pass.
##
## Lifecycle: anticipation -> takeoff -> ascent -> apex -> descent -> landing
## flexion/absorption -> recovery. Anticipation is a fast visual compression
## applied after the controller has already launched, so jump responsiveness is
## never delayed. Stationary, walking, running and sprinting jumps use distinct
## leg/arm/torso amplitudes and lead-leg coordination.
##
## All angles are expressed in degrees relative to the character's skeleton
## frame (forward +Z, up +Y, left +X) and converted to skeleton-space
## quaternions, so differently oriented rest skeletons (Rosalie vs Scout vs
## imported packs) receive the same anatomical motion.

enum Phase { INACTIVE, ANTICIPATION, TAKEOFF, ASCENT, APEX, DESCENT, LANDING, RECOVERY }

const GAIT_STATIONARY: StringName = &"stationary"
const GAIT_WALK: StringName = &"walk"
const GAIT_RUN: StringName = &"run"
const GAIT_SPRINT: StringName = &"sprint"
const GAIT_IDS: Array[StringName] = [GAIT_STATIONARY, GAIT_WALK, GAIT_RUN, GAIT_SPRINT]

const PHASE_NAMES: Array[String] = ["inactive", "anticipation", "takeoff", "ascent", "apex", "descent", "landing", "recovery"]
const CHANNEL_KEYS: Array[String] = [
	"torso_pitch", "torso_yaw", "torso_roll", "head_pitch", "head_yaw",
	"l_thigh", "l_knee", "l_foot", "r_thigh", "r_knee", "r_foot",
	"l_arm", "l_elbow", "l_arm_out", "r_arm", "r_elbow", "r_arm_out",
]

const AIR_BLEND_IN_SECONDS: float = 0.06
const FALL_BLEND_IN_SECONDS: float = 0.08
const APEX_BAND_RATIO: float = 0.22
const MIN_APEX_BAND: float = 0.65

# Channel conventions (degrees, skeleton frame):
#   thigh: negative = hip flexion forward, positive = extension backward
#   knee:  positive = flexion (heel toward hip)
#   foot:  positive = toe down (plantarflexion), negative = toe up
#   arm:   negative = shoulder flexion forward/up, positive = swing backward
#   elbow: negative = elbow flexion (forearm forward/up)
#   arm_out: positive = abduction outward from the torso
#   torso_pitch: positive = lean forward; head_pitch negative keeps gaze level
# Poses are authored for a left-leg lead; the animator mirrors them for right.
const LEAD_POSES := {
	&"stationary": {
		&"anticipation": {"torso_pitch": 6.0, "head_pitch": -3.0, "l_thigh": -18.0, "l_knee": 34.0, "l_foot": -5.0, "r_thigh": -18.0, "r_knee": 34.0, "r_foot": -5.0, "l_arm": 18.0, "l_elbow": -10.0, "l_arm_out": 6.0, "r_arm": 18.0, "r_elbow": -10.0, "r_arm_out": 6.0},
		&"takeoff": {"torso_pitch": 3.0, "head_pitch": -1.0, "l_thigh": -3.0, "l_knee": 5.0, "l_foot": 18.0, "r_thigh": -1.0, "r_knee": 4.0, "r_foot": 18.0, "l_arm": -102.0, "l_elbow": -8.0, "l_arm_out": 10.0, "r_arm": -98.0, "r_elbow": -8.0, "r_arm_out": 10.0},
		&"apex": {"torso_pitch": 4.0, "head_pitch": -2.0, "l_thigh": -36.0, "l_knee": 58.0, "l_foot": 8.0, "r_thigh": -10.0, "r_knee": 30.0, "r_foot": 10.0, "l_arm": -34.0, "l_elbow": -26.0, "l_arm_out": 32.0, "r_arm": -38.0, "r_elbow": -28.0, "r_arm_out": 32.0},
		&"descent": {"torso_pitch": 5.0, "head_pitch": -3.0, "l_thigh": -14.0, "l_knee": 20.0, "l_foot": -8.0, "r_thigh": -8.0, "r_knee": 22.0, "r_foot": -6.0, "l_arm": -20.0, "l_elbow": -14.0, "l_arm_out": 36.0, "r_arm": -20.0, "r_elbow": -14.0, "r_arm_out": 36.0},
		&"landing": {"torso_pitch": 14.0, "head_pitch": -7.0, "l_thigh": -36.0, "l_knee": 66.0, "l_foot": -4.0, "r_thigh": -30.0, "r_knee": 60.0, "r_foot": -4.0, "l_arm": -28.0, "l_elbow": -30.0, "l_arm_out": 32.0, "r_arm": -28.0, "r_elbow": -30.0, "r_arm_out": 32.0},
	},
	&"walk": {
		&"anticipation": {"torso_pitch": 8.0, "head_pitch": -4.0, "l_thigh": -24.0, "l_knee": 30.0, "l_foot": -6.0, "r_thigh": 6.0, "r_knee": 32.0, "r_foot": 10.0, "l_arm": 18.0, "l_elbow": -18.0, "l_arm_out": 8.0, "r_arm": -26.0, "r_elbow": -24.0, "r_arm_out": 8.0},
		&"takeoff": {"torso_pitch": 5.0, "head_pitch": -2.0, "l_thigh": -12.0, "l_knee": 16.0, "l_foot": 8.0, "r_thigh": -20.0, "r_knee": 28.0, "r_foot": 22.0, "l_arm": -38.0, "l_elbow": -30.0, "l_arm_out": 12.0, "r_arm": -58.0, "r_elbow": -24.0, "r_arm_out": 12.0},
		&"apex": {"torso_pitch": 5.0, "head_pitch": -2.0, "l_thigh": -34.0, "l_knee": 48.0, "l_foot": 10.0, "r_thigh": 8.0, "r_knee": 42.0, "r_foot": 14.0, "l_arm": -22.0, "l_elbow": -30.0, "l_arm_out": 22.0, "r_arm": -38.0, "r_elbow": -36.0, "r_arm_out": 24.0},
		&"descent": {"torso_pitch": 6.0, "head_pitch": -3.0, "l_thigh": -18.0, "l_knee": 22.0, "l_foot": -8.0, "r_thigh": 0.0, "r_knee": 30.0, "r_foot": 4.0, "l_arm": -26.0, "l_elbow": -25.0, "l_arm_out": 26.0, "r_arm": -24.0, "r_elbow": -25.0, "r_arm_out": 26.0},
		&"landing": {"torso_pitch": 13.0, "head_pitch": -6.0, "l_thigh": -36.0, "l_knee": 62.0, "l_foot": -4.0, "r_thigh": -24.0, "r_knee": 50.0, "r_foot": 2.0, "l_arm": -26.0, "l_elbow": -30.0, "l_arm_out": 32.0, "r_arm": -28.0, "r_elbow": -34.0, "r_arm_out": 32.0},
	},
	&"run": {
		&"anticipation": {"torso_pitch": 10.0, "head_pitch": -5.0, "l_thigh": -30.0, "l_knee": 46.0, "l_foot": -2.0, "r_thigh": 18.0, "r_knee": 65.0, "r_foot": 14.0, "l_arm": 30.0, "l_elbow": -70.0, "l_arm_out": 8.0, "r_arm": -42.0, "r_elbow": -78.0, "r_arm_out": 8.0},
		&"takeoff": {"torso_pitch": 8.0, "head_pitch": -4.0, "l_thigh": -24.0, "l_knee": 36.0, "l_foot": 10.0, "r_thigh": 10.0, "r_knee": 72.0, "r_foot": 22.0, "l_arm": -25.0, "l_elbow": -72.0, "l_arm_out": 10.0, "r_arm": -78.0, "r_elbow": -62.0, "r_arm_out": 10.0},
		&"apex": {"torso_pitch": 7.0, "head_pitch": -3.0, "l_thigh": -46.0, "l_knee": 66.0, "l_foot": 12.0, "r_thigh": 18.0, "r_knee": 88.0, "r_foot": 18.0, "l_arm": -30.0, "l_elbow": -78.0, "l_arm_out": 18.0, "r_arm": -52.0, "r_elbow": -88.0, "r_arm_out": 20.0},
		&"descent": {"torso_pitch": 8.0, "head_pitch": -4.0, "l_thigh": -28.0, "l_knee": 34.0, "l_foot": -8.0, "r_thigh": 2.0, "r_knee": 58.0, "r_foot": 12.0, "l_arm": -26.0, "l_elbow": -55.0, "l_arm_out": 24.0, "r_arm": -34.0, "r_elbow": -62.0, "r_arm_out": 24.0},
		&"landing": {"torso_pitch": 15.0, "head_pitch": -7.0, "l_thigh": -40.0, "l_knee": 66.0, "l_foot": -4.0, "r_thigh": -22.0, "r_knee": 52.0, "r_foot": 4.0, "l_arm": -28.0, "l_elbow": -45.0, "l_arm_out": 30.0, "r_arm": -34.0, "r_elbow": -48.0, "r_arm_out": 30.0},
	},
	&"sprint": {
		&"anticipation": {"torso_pitch": 13.0, "head_pitch": -6.0, "l_thigh": -38.0, "l_knee": 55.0, "l_foot": -2.0, "r_thigh": 26.0, "r_knee": 82.0, "r_foot": 16.0, "l_arm": 40.0, "l_elbow": -86.0, "l_arm_out": 10.0, "r_arm": -54.0, "r_elbow": -92.0, "r_arm_out": 10.0},
		&"takeoff": {"torso_pitch": 10.0, "head_pitch": -4.0, "l_thigh": -34.0, "l_knee": 48.0, "l_foot": 12.0, "r_thigh": 18.0, "r_knee": 92.0, "r_foot": 26.0, "l_arm": -28.0, "l_elbow": -82.0, "l_arm_out": 10.0, "r_arm": -88.0, "r_elbow": -74.0, "r_arm_out": 12.0},
		&"apex": {"torso_pitch": 8.0, "head_pitch": -4.0, "l_thigh": -56.0, "l_knee": 78.0, "l_foot": 14.0, "r_thigh": 28.0, "r_knee": 102.0, "r_foot": 20.0, "l_arm": -32.0, "l_elbow": -88.0, "l_arm_out": 18.0, "r_arm": -62.0, "r_elbow": -96.0, "r_arm_out": 22.0},
		&"descent": {"torso_pitch": 10.0, "head_pitch": -5.0, "l_thigh": -34.0, "l_knee": 40.0, "l_foot": -8.0, "r_thigh": 4.0, "r_knee": 68.0, "r_foot": 14.0, "l_arm": -30.0, "l_elbow": -62.0, "l_arm_out": 24.0, "r_arm": -40.0, "r_elbow": -70.0, "r_arm_out": 24.0},
		&"landing": {"torso_pitch": 17.0, "head_pitch": -8.0, "l_thigh": -46.0, "l_knee": 74.0, "l_foot": -4.0, "r_thigh": -26.0, "r_knee": 60.0, "r_foot": 4.0, "l_arm": -32.0, "l_elbow": -55.0, "l_arm_out": 30.0, "r_arm": -38.0, "r_elbow": -58.0, "r_arm_out": 30.0},
	},
}

var _active: bool = false
var _fall_only: bool = false
var _phase: Phase = Phase.INACTIVE
var _phase_elapsed: float = 0.0
var _air_elapsed: float = 0.0

var _jump_gait: StringName = GAIT_STATIONARY
var _last_gait: StringName = GAIT_STATIONARY
var _landing_gait: StringName = GAIT_STATIONARY
var _lead_is_left: bool = true
var _horizontal_speed: float = 0.0
var _launch_speed: float = 0.0
var _jump_height: float = 0.0
var _gravity: float = 20.0
var _flight_estimate: float = 0.62
var _apex_estimate: float = 0.31
var _descent_duration: float = 0.31
var _anticipation_end: float = 0.068
var _takeoff_end: float = 0.154

var _landing_active: bool = false
var _landing_from_air: bool = false
var _landing_elapsed: float = 0.0
var _landing_total: float = 0.34
var _landing_absorb_end: float = 0.075
var _landing_hold_end: float = 0.135
var _landing_kind: StringName = &"none"
var _landing_intensity: float = 0.58
var _fall_intensity: float = 0.8
var _last_vertical_velocity: float = 0.0


func notify_jump(launch_speed: float, jump_height: float, horizontal_speed: float,
		gait: StringName = &"", lead_is_left: bool = true) -> void:
	_launch_speed = maxf(0.0, launch_speed) if is_finite(launch_speed) else 0.0
	_jump_height = maxf(0.0, jump_height) if is_finite(jump_height) else 0.0
	_horizontal_speed = maxf(0.0, horizontal_speed) if is_finite(horizontal_speed) else 0.0
	_gravity = 20.0
	if _launch_speed > 0.01 and _jump_height > 0.01:
		_gravity = clampf(_launch_speed * _launch_speed / (2.0 * _jump_height), 1.0, 60.0)
	_flight_estimate = clampf(2.0 * _launch_speed / _gravity, 0.20, 2.0) if _launch_speed > 0.0 else 0.55
	_apex_estimate = _flight_estimate * 0.5
	_descent_duration = maxf(_flight_estimate - _apex_estimate, 0.08)
	_anticipation_end = clampf(_flight_estimate * 0.11, 0.045, 0.085)
	_takeoff_end = maxf(_anticipation_end + 0.04, clampf(_flight_estimate * 0.25, 0.11, 0.20))
	_jump_gait = normalize_gait(gait, _horizontal_speed)
	_last_gait = _jump_gait
	_lead_is_left = lead_is_left
	_active = true
	_fall_only = false
	_phase = Phase.ANTICIPATION
	_phase_elapsed = 0.0
	_air_elapsed = 0.0
	_last_vertical_velocity = _launch_speed
	_clear_landing_state()


func notify_fall(vertical_velocity: float, horizontal_speed: float, gait: StringName = &"",
		lead_is_left: bool = true) -> void:
	var speed := absf(vertical_velocity) if is_finite(vertical_velocity) else 1.0
	_launch_speed = maxf(speed, 0.1)
	_jump_height = 0.0
	_horizontal_speed = maxf(0.0, horizontal_speed) if is_finite(horizontal_speed) else 0.0
	_jump_gait = normalize_gait(gait, _horizontal_speed)
	_last_gait = _jump_gait
	_lead_is_left = lead_is_left
	_fall_only = true
	_active = true
	_phase = Phase.DESCENT
	_phase_elapsed = 0.0
	_air_elapsed = 0.0
	_last_vertical_velocity = vertical_velocity if is_finite(vertical_velocity) else 0.0
	_fall_intensity = clampf(0.62 + _launch_speed / 24.0, 0.68, 1.12)
	_clear_landing_state()


func update(delta: float, grounded: bool, vertical_velocity: float = 0.0,
		current_gait: StringName = &"") -> void:
	if not is_finite(delta) or delta < 0.0:
		delta = 0.0
	if current_gait != &"":
		_last_gait = normalize_gait(current_gait, _horizontal_speed)
	if _landing_active:
		if grounded:
			_advance_landing(delta)
		_last_vertical_velocity = vertical_velocity if is_finite(vertical_velocity) else 0.0
		return
	if not _active:
		return
	_last_vertical_velocity = vertical_velocity if is_finite(vertical_velocity) else 0.0
	if grounded:
		# External callers may report grounded without notify_landed; end cleanly
		# rather than leaving an airborne pose frozen on the ground.
		force_idle()
		return
	_air_elapsed += delta
	_phase_elapsed += delta
	if _fall_only:
		_set_phase(Phase.DESCENT)
		return
	if _air_elapsed < _anticipation_end:
		_set_phase(Phase.ANTICIPATION)
	elif _air_elapsed < _takeoff_end:
		_set_phase(Phase.TAKEOFF)
	else:
		var band := maxf(MIN_APEX_BAND, _launch_speed * APEX_BAND_RATIO)
		var vy := _last_vertical_velocity
		if vy > band:
			_set_phase(Phase.ASCENT)
		elif vy >= -band:
			_set_phase(Phase.APEX)
		else:
			_set_phase(Phase.DESCENT)


func notify_landed(impact_speed: float, landing_kind: StringName = &"",
		horizontal_speed: float = -1.0, gait: StringName = &"", max_landing_duration: float = -1.0) -> void:
	var kind := landing_kind
	if kind == &"" or kind == &"none":
		kind = _kind_from_impact(impact_speed)
	_landing_kind = kind
	_landing_intensity = _intensity_for_kind(kind, impact_speed)
	_landing_from_air = _active and not _landing_active
	_landing_active = true
	_landing_elapsed = 0.0
	_landing_total = clampf(0.26 + 0.18 * _landing_intensity, 0.30, 0.48)
	if is_finite(max_landing_duration) and max_landing_duration > 0.14:
		_landing_total = minf(_landing_total, max_landing_duration)
	_landing_absorb_end = minf(clampf(0.055 + 0.05 * _landing_intensity, 0.055, 0.105), _landing_total * 0.34)
	_landing_hold_end = minf(_landing_total * 0.48, _landing_absorb_end + clampf(0.05 + 0.03 * _landing_intensity, 0.05, 0.08))
	if gait != &"":
		_landing_gait = normalize_gait(gait, maxf(0.0, horizontal_speed))
	elif _landing_from_air:
		_landing_gait = _jump_gait
	else:
		_landing_gait = _last_gait
	if horizontal_speed >= 0.0 and is_finite(horizontal_speed):
		_horizontal_speed = horizontal_speed
	_phase = Phase.LANDING
	_phase_elapsed = 0.0
	_active = true
	_fall_only = false


func force_idle() -> void:
	_active = false
	_fall_only = false
	_phase = Phase.INACTIVE
	_phase_elapsed = 0.0
	_air_elapsed = 0.0
	_last_vertical_velocity = 0.0
	_clear_landing_state()


func _clear_landing_state() -> void:
	_landing_active = false
	_landing_from_air = false
	_landing_elapsed = 0.0
	_landing_kind = &"none"
	_landing_intensity = 0.0


func _advance_landing(delta: float) -> void:
	_landing_elapsed += delta
	_phase_elapsed += delta
	if _landing_elapsed >= _landing_total:
		force_idle()
		return
	if _landing_elapsed < _landing_hold_end:
		_set_phase(Phase.LANDING)
	else:
		_set_phase(Phase.RECOVERY)


func _set_phase(new_phase: Phase) -> void:
	if new_phase == _phase:
		return
	_phase = new_phase
	_phase_elapsed = 0.0


static func normalize_gait(gait: StringName, horizontal_speed: float = 0.0) -> StringName:
	var g := StringName(String(gait).to_lower())
	if g == GAIT_SPRINT or g == GAIT_RUN or g == GAIT_WALK or g == GAIT_STATIONARY:
		if g == GAIT_WALK and horizontal_speed < 0.12:
			return GAIT_STATIONARY
		if g == GAIT_RUN and horizontal_speed < 0.35:
			return GAIT_STATIONARY
		if g == GAIT_SPRINT and horizontal_speed < 0.50:
			return GAIT_STATIONARY
		return g
	if horizontal_speed < 0.15:
		return GAIT_STATIONARY
	if horizontal_speed < 1.9:
		return GAIT_WALK
	if horizontal_speed < 3.2:
		return GAIT_RUN
	return GAIT_SPRINT


static func _kind_from_impact(impact_speed: float) -> StringName:
	if not is_finite(impact_speed):
		return &"normal"
	if impact_speed >= 14.0:
		return &"unstable"
	if impact_speed >= 12.0:
		return &"hard"
	if impact_speed > 3.0:
		return &"normal"
	return &"soft"


static func _intensity_for_kind(kind: StringName, impact_speed: float) -> float:
	var intensity := 0.58
	match kind:
		&"unstable":
			intensity = 1.0
		&"hard":
			intensity = 0.82
		&"normal":
			intensity = 0.58
		&"soft":
			intensity = 0.42
		_:
			intensity = 0.5
	if is_finite(impact_speed) and impact_speed < 1.5 and kind == &"soft":
		intensity = 0.28
	return clampf(intensity, 0.2, 1.0)


func build_pose_frame(authored_air_scale: float = 1.0, authored_landing_scale: float = 1.0) -> Dictionary:
	if not _active:
		return _make_frame({}, 0.0, 1.0, 1.0)
	if _landing_active:
		return _build_landing_frame(authored_landing_scale)
	if _fall_only:
		var fall_pose := _scaled_pose(_gait_pose(Phase.DESCENT, _jump_gait, _lead_is_left), _fall_intensity)
		var fall_weight := smoothstep(0.0, FALL_BLEND_IN_SECONDS, _air_elapsed)
		return _make_frame(fall_pose, fall_weight, fall_weight * clampf(authored_air_scale, 0.0, 1.5), clampf(authored_air_scale, 0.0, 1.5))
	# Normal jump timeline.
	var channels: Dictionary
	if _air_elapsed < _anticipation_end:
		channels = _gait_pose(Phase.ANTICIPATION, _jump_gait, _lead_is_left)
	elif _air_elapsed < _takeoff_end:
		var takeoff_u := smoothstep(0.0, 1.0, clampf((_air_elapsed - _anticipation_end) / maxf(_takeoff_end - _anticipation_end, 0.001), 0.0, 1.0))
		channels = _lerp_pose(
			_gait_pose(Phase.ANTICIPATION, _jump_gait, _lead_is_left),
			_gait_pose(Phase.TAKEOFF, _jump_gait, _lead_is_left), takeoff_u)
	elif _air_elapsed <= _apex_estimate:
		var ascent_u := smoothstep(0.0, 1.0, clampf((_air_elapsed - _takeoff_end) / maxf(_apex_estimate - _takeoff_end, 0.04), 0.0, 1.0))
		channels = _lerp_pose(
			_gait_pose(Phase.TAKEOFF, _jump_gait, _lead_is_left),
			_gait_pose(Phase.APEX, _jump_gait, _lead_is_left), ascent_u)
	else:
		var descent_u := smoothstep(0.0, 1.0, clampf((_air_elapsed - _apex_estimate) / maxf(_descent_duration, 0.08), 0.0, 1.0))
		channels = _lerp_pose(
			_gait_pose(Phase.APEX, _jump_gait, _lead_is_left),
			_gait_pose(Phase.DESCENT, _jump_gait, _lead_is_left), descent_u)
	var weight := smoothstep(0.0, AIR_BLEND_IN_SECONDS, _air_elapsed)
	var air_scale := clampf(authored_air_scale, 0.0, 1.5)
	return _make_frame(channels, weight, weight * air_scale, air_scale)


func _build_landing_frame(authored_landing_scale: float) -> Dictionary:
	var zero := _zero_pose()
	var absorb_target := _scaled_pose(_gait_pose(Phase.LANDING, _landing_gait, _lead_is_left), _landing_intensity)
	var start_pose := zero
	var weight := smoothstep(0.0, 0.06, _landing_elapsed)
	if _landing_from_air:
		start_pose = _gait_pose(Phase.DESCENT, _landing_gait, _lead_is_left)
		weight = 1.0
	var channels: Dictionary
	if _landing_elapsed < _landing_absorb_end:
		var absorb_u := smoothstep(0.0, 1.0, clampf(_landing_elapsed / maxf(_landing_absorb_end, 0.001), 0.0, 1.0))
		channels = _lerp_pose(start_pose, absorb_target, absorb_u)
	elif _landing_elapsed < _landing_hold_end:
		channels = absorb_target
	else:
		var recovery_u := smoothstep(0.0, 1.0, clampf((_landing_elapsed - _landing_hold_end) / maxf(_landing_total - _landing_hold_end, 0.01), 0.0, 1.0))
		channels = _lerp_pose(absorb_target, zero, recovery_u)
	var land_scale := clampf(authored_landing_scale, 0.0, 1.5)
	return _make_frame(channels, weight, weight * land_scale, land_scale)


func _make_frame(channels: Dictionary, weight: float, rotation_weight: float, authored_scale: float) -> Dictionary:
	var rotations := _channels_to_rotations(channels, clampf(rotation_weight, 0.0, 1.5))
	return {
		"active": _active,
		"phase": get_phase_name(),
		"phase_enum": int(_phase),
		"phase_elapsed": _phase_elapsed,
		"air_elapsed": _air_elapsed,
		"jump_gait": String(_jump_gait),
		"landing_gait": String(_landing_gait),
		"landing_kind": String(_landing_kind),
		"landing_intensity": _landing_intensity,
		"fall_only": _fall_only,
		"lead_is_left": _lead_is_left,
		"weight": clampf(weight, 0.0, 1.0),
		"authored_scale": authored_scale,
		"rotation_weight": clampf(rotation_weight, 0.0, 1.5),
		"channels": channels.duplicate(),
		"rotations": rotations,
	}


static func _zero_pose() -> Dictionary:
	var pose: Dictionary = {}
	for key in CHANNEL_KEYS:
		pose[key] = 0.0
	return pose


func _gait_pose(phase: Phase, gait: StringName, lead_is_left: bool) -> Dictionary:
	var pose := _zero_pose()
	var gait_key: StringName = normalize_gait(gait, 1.0)
	# normalize_gait demotes low-speed walk/run for physical classification; pose
	# tables always need the explicit gait table requested by the caller.
	if gait in GAIT_IDS:
		gait_key = gait
	var phase_key: StringName = &"descent"
	match phase:
		Phase.ANTICIPATION:
			phase_key = &"anticipation"
		Phase.TAKEOFF:
			phase_key = &"takeoff"
		Phase.APEX:
			phase_key = &"apex"
		Phase.ASCENT:
			phase_key = &"apex"
		Phase.LANDING:
			phase_key = &"landing"
		Phase.RECOVERY:
			phase_key = &"landing"
		_:
			phase_key = &"descent"
	var table: Dictionary = LEAD_POSES.get(gait_key, LEAD_POSES[GAIT_STATIONARY]) as Dictionary
	var overrides: Dictionary = table.get(phase_key, table.get(&"descent", {})) as Dictionary
	for key in overrides:
		if pose.has(key):
			pose[key] = float(overrides[key])
	if not lead_is_left:
		pose = _swap_left_right(pose)
	return pose


static func _swap_left_right(pose: Dictionary) -> Dictionary:
	var swapped := pose.duplicate()
	for suffix: String in ["thigh", "knee", "foot", "arm", "elbow", "arm_out"]:
		var l_key: String = "l_" + suffix
		var r_key: String = "r_" + suffix
		swapped[l_key] = float(pose.get(r_key, 0.0))
		swapped[r_key] = float(pose.get(l_key, 0.0))
	swapped["torso_yaw"] = -float(pose.get("torso_yaw", 0.0))
	swapped["torso_roll"] = -float(pose.get("torso_roll", 0.0))
	swapped["head_yaw"] = -float(pose.get("head_yaw", 0.0))
	return swapped


static func _lerp_pose(a: Dictionary, b: Dictionary, weight: float) -> Dictionary:
	var t := clampf(weight, 0.0, 1.0)
	var out: Dictionary = {}
	for key in CHANNEL_KEYS:
		out[key] = lerpf(float(a.get(key, 0.0)), float(b.get(key, 0.0)), t)
	return out


static func _scaled_pose(pose: Dictionary, scale: float) -> Dictionary:
	var out: Dictionary = {}
	for key in CHANNEL_KEYS:
		out[key] = float(pose.get(key, 0.0)) * scale
	return out


static func _channels_to_rotations(channels: Dictionary, rotation_weight: float) -> Dictionary:
	var result: Dictionary = {}
	if rotation_weight <= 0.0001:
		return result
	var torso := _qx(float(channels.get("torso_pitch", 0.0))) * _qy(float(channels.get("torso_yaw", 0.0))) * _qz(float(channels.get("torso_roll", 0.0)))
	_add_weighted_rotation(result, &"ribcage", torso, rotation_weight)
	_add_weighted_rotation(result, &"head", _qx(float(channels.get("head_pitch", 0.0))) * _qy(float(channels.get("head_yaw", 0.0))), rotation_weight)
	_add_weighted_rotation(result, &"thigh_left", _qx(float(channels.get("l_thigh", 0.0))), rotation_weight)
	_add_weighted_rotation(result, &"shin_left", _qx(float(channels.get("l_knee", 0.0))), rotation_weight)
	_add_weighted_rotation(result, &"foot_left", _qx(float(channels.get("l_foot", 0.0))), rotation_weight)
	_add_weighted_rotation(result, &"thigh_right", _qx(float(channels.get("r_thigh", 0.0))), rotation_weight)
	_add_weighted_rotation(result, &"shin_right", _qx(float(channels.get("r_knee", 0.0))), rotation_weight)
	_add_weighted_rotation(result, &"foot_right", _qx(float(channels.get("r_foot", 0.0))), rotation_weight)
	# Left side is +X: outward abduction is +Z; right side mirrors with -Z.
	var arm_left := _qz(float(channels.get("l_arm_out", 0.0))) * _qx(float(channels.get("l_arm", 0.0)))
	var arm_right := _qz(-float(channels.get("r_arm_out", 0.0))) * _qx(float(channels.get("r_arm", 0.0)))
	_add_weighted_rotation(result, &"upper_arm_left", arm_left, rotation_weight)
	_add_weighted_rotation(result, &"lower_arm_left", _qx(float(channels.get("l_elbow", 0.0))), rotation_weight)
	_add_weighted_rotation(result, &"upper_arm_right", arm_right, rotation_weight)
	_add_weighted_rotation(result, &"lower_arm_right", _qx(float(channels.get("r_elbow", 0.0))), rotation_weight)
	return result


static func _add_weighted_rotation(out: Dictionary, role: StringName, rotation: Quaternion, weight: float) -> void:
	var q := rotation.normalized()
	if weight < 0.9999:
		q = Quaternion.IDENTITY.slerp(q, weight).normalized()
	if q.is_finite() and absf(q.dot(Quaternion.IDENTITY)) < 0.999999:
		out[role] = q


static func _qx(degrees: float) -> Quaternion:
	return Quaternion(Vector3.RIGHT, deg_to_rad(degrees))


static func _qy(degrees: float) -> Quaternion:
	return Quaternion(Vector3.UP, deg_to_rad(degrees))


static func _qz(degrees: float) -> Quaternion:
	return Quaternion(Vector3.BACK, deg_to_rad(degrees))


func get_phase() -> Phase:
	return _phase


func get_phase_name() -> String:
	return PHASE_NAMES[int(_phase)]


func get_jump_gait() -> StringName:
	return _jump_gait


func is_active() -> bool:
	return _active


func is_landing() -> bool:
	return _landing_active


func get_air_elapsed() -> float:
	return _air_elapsed


func get_landing_elapsed() -> float:
	return _landing_elapsed


func get_landing_kind() -> StringName:
	return _landing_kind


func get_landing_intensity() -> float:
	return _landing_intensity


func get_flight_estimate() -> float:
	return _flight_estimate


func get_apex_estimate() -> float:
	return _apex_estimate


func get_lead_is_left() -> bool:
	return _lead_is_left


func get_last_gait() -> StringName:
	return _last_gait


func get_diagnostics() -> Dictionary:
	return {
		"active": _active,
		"phase": get_phase_name(),
		"phase_elapsed": _phase_elapsed,
		"air_elapsed": _air_elapsed,
		"jump_gait": String(_jump_gait),
		"landing_gait": String(_landing_gait),
		"last_gait": String(_last_gait),
		"lead_is_left": _lead_is_left,
		"fall_only": _fall_only,
		"flight_estimate": _flight_estimate,
		"apex_estimate": _apex_estimate,
		"landing_active": _landing_active,
		"landing_kind": String(_landing_kind),
		"landing_intensity": _landing_intensity,
		"landing_elapsed": _landing_elapsed,
		"landing_total": _landing_total,
	}
