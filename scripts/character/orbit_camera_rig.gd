class_name OrbitCameraRig
extends Node3D

## Independent third-person orbit camera with full 360-degree yaw, clamped
## pitch, smooth clamped zoom and SpringArm3D sphere-cast collision.
## Attach below the character at target height. Camera yaw/pitch/zoom never
## write the character's facing. Movement adapters use GetPlanarBasis() to make
## input camera-relative.

const DEFAULT_YAW_DEGREES := 0.0
const DEFAULT_PITCH_DEGREES := 12.0
const DEFAULT_DISTANCE := 3.6
const MIN_YAW_DEGREES := 0.0
const MAX_YAW_DEGREES := 360.0

@export_group("Rig")
@export var follow_target_height: float = 1.35
@export var default_distance: float = DEFAULT_DISTANCE
@export_range(0.5, 6.0, 0.05) var min_distance: float = 1.2
@export_range(1.0, 15.0, 0.05) var max_distance: float = 8.0
@export var default_yaw_degrees: float = DEFAULT_YAW_DEGREES
@export var default_pitch_degrees: float = DEFAULT_PITCH_DEGREES
@export var min_pitch_degrees: float = -20.0
@export var max_pitch_degrees: float = 65.0
@export_range(0.0, 1.0, 0.01) var zoom_step: float = 0.5
@export_range(0.0, 30.0, 0.1) var zoom_smooth: float = 10.0

@export_group("Collision")
@export_flags_3d_physics var collision_mask: int = 1
@export_range(0.0, 0.5, 0.01) var collision_margin: float = 0.16
@export_range(0.05, 1.0, 0.01) var collision_radius: float = 0.26

@export_group("Camera")
@export var field_of_view: float = 60.0
@export var near_clip: float = 0.08
@export var far_clip: float = 200.0
## When SpringArm collision pushes the camera closer than this distance the
## playground hides the character rig to prevent seeing clipped geometry.
@export_range(0.3, 1.5, 0.05) var occlusion_hide_distance: float = 0.8

var _yaw_degrees: float = DEFAULT_YAW_DEGREES
var _pitch_degrees: float = DEFAULT_PITCH_DEGREES
var _target_distance: float = DEFAULT_DISTANCE
var _current_distance: float = DEFAULT_DISTANCE
var _spring_arm: SpringArm3D
var _camera: Camera3D
var _character_rid: RID
var _ready_done: bool = false


func _ready() -> void:
	_ensure_rig()
	_apply_immediate()


func _ensure_rig() -> void:
	if _ready_done:
		return
	_ready_done = true
	position.y = follow_target_height
	_spring_arm = get_node_or_null("SpringArm3D") as SpringArm3D
	if _spring_arm == null:
		_spring_arm = SpringArm3D.new()
		_spring_arm.name = &"SpringArm3D"
		add_child(_spring_arm)
	_camera = _spring_arm.get_node_or_null("Camera3D") as Camera3D
	if _camera == null:
		_camera = Camera3D.new()
		_camera.name = &"Camera3D"
		_spring_arm.add_child(_camera)
	_spring_arm.spring_length = _current_distance
	_spring_arm.margin = collision_margin
	_spring_arm.collision_mask = collision_mask
	var sphere := SphereShape3D.new()
	sphere.radius = collision_radius
	_spring_arm.shape = sphere
	var parent_collision := get_parent() as CollisionObject3D
	if parent_collision != null:
		_character_rid = parent_collision.get_rid()
		_spring_arm.add_excluded_object(_character_rid)
	_camera.position = Vector3.ZERO
	_camera.fov = field_of_view
	_camera.near = near_clip
	_camera.far = far_clip
	_camera.current = true


func _process(delta: float) -> void:
	if not _ready_done:
		return
	var smoothing := clampf(zoom_smooth * delta, 0.0, 1.0)
	_current_distance = lerpf(_current_distance, _target_distance, smoothing)
	if absf(_current_distance - _target_distance) < 0.0005:
		_current_distance = _target_distance
	_spring_arm.spring_length = _current_distance


func _apply_immediate() -> void:
	if _spring_arm == null:
		return
	position.y = follow_target_height
	_spring_arm.spring_length = _current_distance
	rotation.y = 0.0
	_spring_arm.rotation = Vector3(-deg_to_rad(_pitch_degrees), deg_to_rad(_yaw_degrees) + PI, 0.0)


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

func Orbit(relative_degrees: Vector2) -> CharacterCommandResult:
	## x: yaw delta in degrees (positive increases the orbit angle; look
	##    input adapters negate horizontal screen-right input so pushing or
	##    dragging right turns the view right).
	## y: pitch delta (degrees, positive raises the camera / looks down).
	if not relative_degrees.is_finite():
		return CharacterCommandResult.blocked(&"invalid_orbit", "Orbit delta must be finite.")
	_yaw_degrees = wrapf(_yaw_degrees + relative_degrees.x, MIN_YAW_DEGREES, MAX_YAW_DEGREES)
	var requested_pitch := _pitch_degrees + relative_degrees.y
	var clamped_pitch := clampf(requested_pitch, min_pitch_degrees, max_pitch_degrees)
	var pitch_was_clamped := not is_equal_approx(requested_pitch, clamped_pitch)
	_pitch_degrees = clamped_pitch
	_apply_immediate()
	if pitch_was_clamped:
		return CharacterCommandResult.clamped(&"pitch_limited", "Camera pitch clamped to [%.1f, %.1f] degrees." % [min_pitch_degrees, max_pitch_degrees], {"yaw_degrees": _yaw_degrees, "pitch_degrees": _pitch_degrees})
	return CharacterCommandResult.accepted(&"orbited", "", {"yaw_degrees": _yaw_degrees, "pitch_degrees": _pitch_degrees})


func SetYawDegrees(yaw_degrees: float) -> CharacterCommandResult:
	if not is_finite(yaw_degrees):
		return CharacterCommandResult.blocked(&"invalid_yaw", "Yaw must be finite.")
	_yaw_degrees = wrapf(yaw_degrees, MIN_YAW_DEGREES, MAX_YAW_DEGREES)
	_apply_immediate()
	return CharacterCommandResult.accepted(&"yaw_set", "", {"yaw_degrees": _yaw_degrees})


func SetPitchDegrees(pitch_degrees: float) -> CharacterCommandResult:
	if not is_finite(pitch_degrees):
		return CharacterCommandResult.blocked(&"invalid_pitch", "Pitch must be finite.")
	var clamped_pitch := clampf(pitch_degrees, min_pitch_degrees, max_pitch_degrees)
	_pitch_degrees = clamped_pitch
	_apply_immediate()
	if not is_equal_approx(pitch_degrees, clamped_pitch):
		return CharacterCommandResult.clamped(&"pitch_limited", "Camera pitch clamped to [%.1f, %.1f] degrees." % [min_pitch_degrees, max_pitch_degrees], {"pitch_degrees": _pitch_degrees})
	return CharacterCommandResult.accepted(&"pitch_set", "", {"pitch_degrees": _pitch_degrees})


func SetDistance(distance: float, smooth: bool = false) -> CharacterCommandResult:
	if not is_finite(distance):
		return CharacterCommandResult.blocked(&"invalid_distance", "Camera distance must be finite.")
	var clamped_distance := clampf(distance, min_distance, max_distance)
	_target_distance = clamped_distance
	if not smooth:
		_current_distance = clamped_distance
		if _spring_arm != null:
			_spring_arm.spring_length = _current_distance
	if not is_equal_approx(distance, clamped_distance):
		return CharacterCommandResult.clamped(&"distance_limited", "Camera distance clamped to [%.2f, %.2f] m." % [min_distance, max_distance], {"distance": _target_distance})
	return CharacterCommandResult.accepted(&"distance_set", "", {"distance": _target_distance})


func Zoom(delta: float) -> CharacterCommandResult:
	if not is_finite(delta):
		return CharacterCommandResult.blocked(&"invalid_zoom", "Zoom delta must be finite.")
	var requested := _target_distance + delta
	var result := SetDistance(requested, true)
	if result.reason == &"distance_limited":
		result.reason = &"zoom_limited"
		result.message = "Zoom clamped to [%.2f, %.2f] m." % [min_distance, max_distance]
	return result


func SetPreset(preset: StringName) -> CharacterCommandResult:
	match preset:
		&"back", &"back_view":
			_yaw_degrees = 0.0
		&"front", &"front_view":
			_yaw_degrees = 180.0
		&"right", &"right_view":
			# Camera on the character's -X/right side looking across to +X.
			_yaw_degrees = 90.0
		&"left", &"left_view":
			# Camera on the character's +X/left side looking across to -X.
			_yaw_degrees = 270.0
		_:
			return CharacterCommandResult.blocked(&"unknown_preset", "Unknown camera preset '%s'." % String(preset), {"preset": String(preset)})
	_pitch_degrees = clampf(default_pitch_degrees, min_pitch_degrees, max_pitch_degrees)
	_target_distance = clampf(default_distance, min_distance, max_distance)
	_current_distance = _target_distance
	_apply_immediate()
	return CharacterCommandResult.accepted(&"camera_preset", "", {"preset": String(preset), "yaw_degrees": _yaw_degrees, "pitch_degrees": _pitch_degrees, "distance": _target_distance})


func ResetCamera() -> CharacterCommandResult:
	_yaw_degrees = wrapf(default_yaw_degrees, MIN_YAW_DEGREES, MAX_YAW_DEGREES)
	_pitch_degrees = clampf(default_pitch_degrees, min_pitch_degrees, max_pitch_degrees)
	_target_distance = clampf(default_distance, min_distance, max_distance)
	_current_distance = _target_distance
	_apply_immediate()
	return CharacterCommandResult.accepted(&"camera_reset")


func SetFollowTargetHeight(height: float) -> CharacterCommandResult:
	if not is_finite(height):
		return CharacterCommandResult.blocked(&"invalid_height", "Camera target height must be finite.")
	var clamped := clampf(height, 0.4, 4.0)
	follow_target_height = clamped
	if _ready_done:
		position.y = follow_target_height
	if not is_equal_approx(height, clamped):
		return CharacterCommandResult.clamped(&"height_limited", "Camera target height clamped to [0.4, 4.0] m.", {"height": clamped})
	return CharacterCommandResult.accepted(&"height_set", "", {"height": clamped})


# ---------------------------------------------------------------------------
# Queries
# ---------------------------------------------------------------------------

func GetYawDegrees() -> float:
	return _yaw_degrees


func GetPitchDegrees() -> float:
	return _pitch_degrees


func GetTargetDistance() -> float:
	return _target_distance


func GetActualDistance() -> float:
	## Effective distance after SpringArm collision for the last physics step.
	if _spring_arm == null:
		return _current_distance
	return clampf(_spring_arm.get_hit_length(), 0.0, _current_distance)


func GetForward() -> Vector3:
	## Planar camera forward direction on +Z baseline (yaw 0 looks along +Z).
	var yaw := deg_to_rad(_yaw_degrees)
	return Vector3(sin(yaw), 0.0, cos(yaw)).normalized()


func GetRight() -> Vector3:
	## Screen-right on the ground plane: forward x world-up. At yaw 0 the
	## camera sits behind on -Z looking along +Z, so screen-right is -X.
	var yaw := deg_to_rad(_yaw_degrees)
	return Vector3(-cos(yaw), 0.0, sin(yaw)).normalized()


func GetPlanarBasis() -> Basis:
	## Orthonormal world columns: x = screen-right, y = world-up,
	## z = planar camera forward. Adapters should use GetRight()/GetForward()
	## directly for movement so screen-relative left/right stays explicit.
	return Basis(GetRight(), Vector3.UP, GetForward())


func GetCamera() -> Camera3D:
	return _camera


func GetSpringArm() -> SpringArm3D:
	return _spring_arm


func is_occluded_too_close() -> bool:
	## True when collision shortened the arm enough that rendering the body
	## would expose the inside of the character to the camera.
	return _ready_done and GetActualDistance() < occlusion_hide_distance
