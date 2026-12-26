class_name CharacterGroundContact
extends RefCounted

## Per-tick ground-contact record for one CharacterBody3D. CharacterController
## remains authoritative for motion and calls move_and_slide(); this helper only
## classifies the resulting contact, slope and landing impact from the velocity
## that existed immediately before the physics move. Scalar fields are reused
## each tick so normal gameplay performs no per-frame dictionary allocation.

var grounded: bool = false
var was_grounded: bool = false
var just_landed: bool = false
var just_left_ground: bool = false
var floor_normal: Vector3 = Vector3.UP
var slope_degrees: float = 0.0
var last_impact_speed: float = 0.0
var air_time: float = 0.0
var landing_serial: int = 0
var pre_move_velocity: Vector3 = Vector3.ZERO
var contact_position: Vector3 = Vector3.ZERO


func reset(initial_grounded: bool = false, initial_position: Vector3 = Vector3.ZERO) -> void:
	grounded = initial_grounded
	was_grounded = initial_grounded
	just_landed = false
	just_left_ground = false
	floor_normal = Vector3.UP
	slope_degrees = 0.0
	last_impact_speed = 0.0
	air_time = 0.0
	pre_move_velocity = Vector3.ZERO
	contact_position = initial_position


func mark_airborne() -> void:
	## Called when Jump() starts upward motion before the next physics move.
	was_grounded = false
	grounded = false
	just_landed = false
	just_left_ground = true
	floor_normal = Vector3.UP
	slope_degrees = 0.0


func update_contact(body: CharacterBody3D, pre_velocity: Vector3, delta: float) -> void:
	was_grounded = grounded
	var now_grounded := body.is_on_floor()
	just_landed = now_grounded and not grounded
	just_left_ground = not now_grounded and grounded
	grounded = now_grounded
	pre_move_velocity = pre_velocity
	if grounded:
		var normal := body.get_floor_normal()
		if not normal.is_finite() or normal.length_squared() < 0.000001:
			normal = Vector3.UP
		floor_normal = normal.normalized()
		var up := body.up_direction
		if not up.is_finite() or up.length_squared() < 0.000001:
			up = Vector3.UP
		slope_degrees = rad_to_deg(acos(clampf(floor_normal.dot(up.normalized()), -1.0, 1.0)))
		air_time = 0.0
		contact_position = body.global_position
		if just_landed:
			# Impact along the contact normal is the physically relevant landing
			# speed. On flat ground it equals downward velocity.
			last_impact_speed = maxf(0.0, -pre_velocity.dot(floor_normal))
			landing_serial += 1
		else:
			last_impact_speed = 0.0
	else:
		floor_normal = Vector3.UP
		slope_degrees = 0.0
		air_time = maxf(0.0, air_time + maxf(delta, 0.0))
		last_impact_speed = 0.0


static func slope_from_normal(normal: Vector3, up: Vector3 = Vector3.UP) -> float:
	if not normal.is_finite() or normal.length_squared() < 0.000001 or up.length_squared() < 0.000001:
		return 0.0
	return rad_to_deg(acos(clampf(normal.normalized().dot(up.normalized()), -1.0, 1.0)))
