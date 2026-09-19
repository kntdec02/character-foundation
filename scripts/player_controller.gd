extends CharacterBody3D

## Third-person character controller.
## Handles movement, camera (mouse + gamepad), zoom, footstep audio,
## head/eye look-at targeting and animation state driving.

@onready var camera_mount = $camera_mount
@onready var model_pivot: Node3D = $model_pivot
@onready var animation_sm: AnimationStateMachine = $model_pivot/visuals/AnimationStateMachine
@onready var animation_player: AnimationPlayer = $model_pivot/visuals/AnimationPlayer

@onready var skeleton: Skeleton3D = $model_pivot/visuals/Armature/Skeleton3D
@onready var look_at_head_highpoly: LookAtModifier3D = $model_pivot/visuals/Armature/Skeleton3D/LookAtHead
@onready var look_at_head_lowpoly: LookAtModifier3D = $model_pivot/visuals/Armature_001/Skeleton3D/LookAtHead

@onready var look_at_left_eye: LookAtModifier3D = $model_pivot/visuals/Armature/Skeleton3D/LookAtLeftEye
@onready var look_at_right_eye: LookAtModifier3D = $model_pivot/visuals/Armature/Skeleton3D/LookAtRightEye

@onready var point_View: ModifierBoneTarget3D = $model_pivot/visuals/Armature/Skeleton3D/PointView

@onready var spring_arm: SpringArm3D = $camera_mount

@onready var footstep_player: AudioStreamPlayer3D = $model_pivot/visuals/FootstepPlayer

const SPEED = 1.0

@export var body_bone: StringName = &""
@export var head_bone: StringName = &""
@export var look_target_group: StringName = &"look_target"
@export var view_length: float = 10.0
@export var view_length_min: float = 1.2
@export var eye_view_angle: float = 60
@export var view_angle: float = 60.0

@export var sens_horisontal = 0.5
@export var sens_vertical = 0.5

# --- Camera zoom ---
@export var zoom_min: float = 0.5          # Closest distance (zoom in).
@export var zoom_max: float = 6.0          # Farthest distance (zoom out).
@export var zoom_step: float = 0.5         # Wheel zoom step.
@export var zoom_speed: float = 4.0        # Gamepad zoom speed.
@export var zoom_smooth: float = 12.0      # Zoom smoothing speed.

# --- Gamepad ---
@export var gamepad_sens_horizontal: float = 2.0
@export var gamepad_sens_vertical: float = 1.5
@export var gamepad_deadzone: float = 0.15

@export var rotation_speed = 10.0

@export var step_interval: float = 2.0

var target_rotation = 0.0
var last_move_direction: Vector3 = Vector3.ZERO

var walk_start_duration: float
var walk_end_duration: float
var speed_multiplier: float = 0.0

var _zoom_input: float = 0.0               # Accumulated zoom input (wheel / gamepad).
var _target_spring_length: float = 0.0

var _look_delta: Vector2 = Vector2.ZERO

var gamepad_zoom: bool = false


# --- Lifecycle ---

func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	walk_start_duration = animation_player.get_animation("Walk_Start").length
	walk_end_duration = animation_player.get_animation("Walk_Stop_Right").length
	_target_spring_length = spring_arm.spring_length


func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		_look_delta.y = -event.relative.y * sens_vertical * 0.01
		_look_delta.x = -event.relative.x * sens_horisontal * 0.01

	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom_input -= zoom_step
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom_input += zoom_step


# --- Physics ---

func _physics_process(delta: float) -> void:
	# Gravity.
	if not is_on_floor():
		velocity += get_gravity() * delta

	_apply_look(_look_delta)
	_look_delta = Vector2.ZERO

	# Input.
	if Input.is_action_just_pressed("gamepad_zoom"):
		gamepad_zoom = !gamepad_zoom
		if gamepad_zoom:
			print("Zoom mode")
		else:
			print("Movement mode")

	var look_input := Input.get_vector("look_left", "look_right", "look_up", "look_down")
	var zoom_input_gamepad := Input.get_axis("gamepad_zoom_in", "gamepad_zoom_out")
	if look_input.length() > gamepad_deadzone:
		_look_delta.x -= look_input.x * gamepad_sens_horizontal * delta
		_look_delta.y -= look_input.y * gamepad_sens_vertical * delta
	if gamepad_zoom && abs(zoom_input_gamepad) > gamepad_deadzone:
		_zoom_input += zoom_input_gamepad * zoom_speed * delta

	var input_dir := Input.get_vector("left", "right", "forward", "backward")

	var camera_basis = camera_mount.global_transform.basis
	var forward = -camera_basis.z
	var right = camera_basis.x

	forward.y = 0
	right.y = 0
	forward = forward.normalized()
	right = right.normalized()

	var move_direction = (-forward * input_dir.y + right * input_dir.x).normalized()
	var is_moving = move_direction.length() > 0

	var current_state := animation_sm.get_current_state()

	# --- Movement ---
	if is_moving:
		last_move_direction = move_direction

		if current_state == &"Idle" or current_state.begins_with(&"Walk_Stop"):
			speed_multiplier = 0.0
			animation_player.speed_scale = SPEED
			animation_sm.travel(&"Walk_Start")
		elif current_state == &"Walk_Start":
			speed_multiplier = move_toward(speed_multiplier, SPEED, delta / walk_start_duration)
		else:
			speed_multiplier = SPEED

		target_rotation = atan2(move_direction.x, move_direction.z)
		model_pivot.rotation.y = lerp_angle(model_pivot.rotation.y, target_rotation, rotation_speed * delta)

		velocity.x = move_direction.x * speed_multiplier
		velocity.z = move_direction.z * speed_multiplier
	else:
		if current_state == &"Walk_Start":
			# Keep moving forward while the start animation plays.
			velocity.x = last_move_direction.x * speed_multiplier
			velocity.z = last_move_direction.z * speed_multiplier
			speed_multiplier = move_toward(speed_multiplier, SPEED, delta / walk_start_duration)
			move_and_slide()
			return

		if current_state == &"Walk":
			animation_player.speed_scale = 1.0

			var animation_position = animation_player.current_animation_position / animation_player.current_animation_length
			var walk_stop_name: StringName

			# Pick the stop animation that matches the current foot.
			if animation_position >= 0.2 && animation_position <= 0.75:
				walk_stop_name = &"Walk_Stop_Right"
			else:
				walk_stop_name = &"Walk_Stop_Left"

			animation_sm.travel(walk_stop_name)
			#speed_multiplier = 1.0
		elif current_state == &"Walk_Stop_Right":
			speed_multiplier = move_toward(speed_multiplier, 0.0, delta / walk_end_duration)
		elif current_state == &"Walk_Stop_Left":
			speed_multiplier = move_toward(speed_multiplier, 0.0, delta / walk_end_duration * 2)
		else:
			speed_multiplier = 0.0

		if last_move_direction != Vector3.ZERO:
			target_rotation = atan2(last_move_direction.x, last_move_direction.z)
			model_pivot.rotation.y = lerp_angle(model_pivot.rotation.y, target_rotation, rotation_speed * delta)

		velocity.x = last_move_direction.x * speed_multiplier
		velocity.z = last_move_direction.z * speed_multiplier

	_apply_zoom(delta)
	_upgrade_look_target()
	move_and_slide()


# --- Look-at targeting ---

func _upgrade_look_target() -> void:
	var best_target: Node3D = null
	var best_target_head: Node3D = null
	var best_distance: float = view_length

	var forward = model_pivot.global_transform.basis.z

	var position_body
	if body_bone:
		var body_idx = skeleton.find_bone(body_bone)
		position_body = skeleton.global_transform * skeleton.get_bone_global_pose(body_idx).origin
	else:
		position_body = model_pivot.global_position

	var head_position
	if head_bone:
		var head_idx = skeleton.find_bone(head_bone)
		head_position = skeleton.global_transform * skeleton.get_bone_global_pose(head_idx).origin
	else:
		head_position = model_pivot.global_position

	var head_limit = cos(deg_to_rad(eye_view_angle))
	var limit = cos(deg_to_rad(view_angle))

	for node in get_tree().get_nodes_in_group(look_target_group):
		if node is not Node3D:
			continue

		# Head target is evaluated relative to the body.
		var to_target_body = (node.global_position - position_body)
		var distance = to_target_body.length()

		if distance > best_distance:
			continue

		var direction_to_target_body = to_target_body / distance
		var dot_body = forward.dot(direction_to_target_body)
		if dot_body > limit && distance > view_length_min:
			best_distance = distance
			best_target = node

		# Eye target is evaluated relative to the head.
		var to_target_head = (node.global_position - head_position)
		var direction_to_target_head = to_target_head.normalized()
		var dot_head = forward.dot(direction_to_target_head)
		if dot_head > head_limit:
			best_target_head = node

	if best_target && best_target.get_path() != look_at_head_highpoly.target_node:
		look_at_head_highpoly.target_node = best_target.get_path()
		look_at_head_lowpoly.target_node = best_target.get_path()
	elif not best_target and look_at_head_highpoly.target_node != NodePath():
		look_at_head_highpoly.target_node = NodePath()
		look_at_head_lowpoly.target_node = NodePath()

	if best_target_head && best_target_head.get_path() != look_at_left_eye.target_node:
		look_at_left_eye.target_node = best_target_head.get_path()
		look_at_right_eye.target_node = best_target_head.get_path()
	elif not best_target_head and look_at_left_eye.target_node != point_View.get_path():
		look_at_left_eye.target_node = point_View.get_path()
		look_at_right_eye.target_node = point_View.get_path()


# --- Camera helpers ---

func _apply_look(delta_look: Vector2) -> void:
	camera_mount.rotation.y += delta_look.x
	camera_mount.rotation.x += delta_look.y
	camera_mount.rotation.x = clamp(
		camera_mount.rotation.x,
		deg_to_rad(-60),
		deg_to_rad(60)
	)


func _apply_zoom(delta: float) -> void:
	# Apply the accumulated input.
	_target_spring_length += _zoom_input
	_target_spring_length = clamp(_target_spring_length, zoom_min, zoom_max)
	_zoom_input = 0.0

	# Smoothly interpolate the spring arm length.
	spring_arm.spring_length = lerp(
		spring_arm.spring_length,
		_target_spring_length,
		zoom_smooth * delta
	)
