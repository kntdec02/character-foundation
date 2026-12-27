class_name CharacterSwitcher
extends Node

## Minimal active-character switcher for universal humanoid packs. Each
## registered CharacterController keeps its own complete stack (rig, visuals,
## camera, input driver, touch controls, locomotion, optional appearance) so
## switching only activates one stack, carries over logical position/facing and
## disables the previous stack's physics and input. Presentation/UI layers can
## observe active_character_changed to rebind their own views.

signal active_character_changed(character: CharacterController, previous: CharacterController)
signal character_registered(character: CharacterController)
signal character_unregistered(character: CharacterController)

var _characters: Array[CharacterController] = []
var _saved_states: Dictionary = {}  # instance id -> {layer, mask, driver_enabled, touch_enabled}
var _active: CharacterController


func register_character(character: CharacterController, activate_now: bool = false) -> CharacterCommandResult:
	if character == null:
		return CharacterCommandResult.blocked(&"invalid_character", "CharacterSwitcher requires a non-null CharacterController.")
	if _characters.has(character):
		return CharacterCommandResult.blocked(&"already_registered", "Character is already registered with this switcher.", {"character_id": String(character.get_character_definition().character_id)})
	_characters.append(character)
	var driver := character.get_node_or_null("InputDriver") as CharacterInputDriver
	var touch := character.get_node_or_null("TouchLayer/TouchControls") as CharacterTouchControls
	_saved_states[character.get_instance_id()] = {
		"layer": character.collision_layer,
		"mask": character.collision_mask,
		"driver_enabled": driver.enabled if driver != null else true,
		"touch_enabled": touch.enabled if touch != null else true,
	}
	var result: CharacterCommandResult
	if activate_now or _active == null:
		result = activate(character, false)
	else:
		_set_stack_active(character, false)
		_ensure_active_camera()
		result = CharacterCommandResult.accepted(&"character_registered", "Character registered in inactive state.", {"character_id": String(character.get_character_definition().character_id)})
	character_registered.emit(character)
	return result


func unregister_character(character: CharacterController) -> CharacterCommandResult:
	if character == null or not _characters.has(character):
		return CharacterCommandResult.blocked(&"character_not_registered", "Character is not registered with this switcher.")
	var was_active := character == _active
	_characters.erase(character)
	_saved_states.erase(character.get_instance_id())
	if was_active:
		var replacement: CharacterController = _characters[_characters.size() - 1] if not _characters.is_empty() else null
		_active = null
		if replacement != null:
			activate(replacement, false)
	character_unregistered.emit(character)
	return CharacterCommandResult.accepted(&"character_unregistered", "Character removed from switcher.", {"character_id": String(character.get_character_definition().character_id)})


func spawn_character(parent: Node, player_scene: PackedScene, definition: CharacterDefinition,
		spawn_position: Vector3 = Vector3.ZERO, spawn_yaw_degrees: float = 0.0) -> CharacterController:
	## Convenience factory: instantiate a player scene with a definition selected
	## before _enter_tree, place it and register it inactive.
	if parent == null or player_scene == null:
		return null
	var instance := player_scene.instantiate()
	var character := instance as CharacterController
	if character == null:
		instance.free()
		return null
	if definition != null:
		character.character_definition = definition
	parent.add_child(character)
	character.TeleportTo(spawn_position, spawn_yaw_degrees)
	register_character(character, false)
	return character


func activate(character: CharacterController, transfer_transform: bool = true) -> CharacterCommandResult:
	if character == null or not _characters.has(character):
		return CharacterCommandResult.blocked(&"character_not_registered", "Character is not registered with this switcher.")
	if character == _active:
		return CharacterCommandResult.accepted(&"character_already_active", "Character is already active.", {"character_id": String(character.get_character_definition().character_id)})
	var previous := _active
	var transfer_position := Vector3.ZERO
	var transfer_yaw := 0.0
	if previous != null:
		transfer_position = previous.global_position
		transfer_yaw = previous.get_facing_yaw_degrees()
		previous.Stop()
		previous.velocity = Vector3.ZERO
		var previous_runtime := previous.get_action_runtime()
		if previous_runtime != null and previous_runtime.is_active():
			previous_runtime.force_interrupt_active(&"character_deactivated", "Action interrupted because the character was deactivated.", {"character_id": String(previous.get_character_definition().character_id)})
		_set_stack_active(previous, false)
	_set_stack_active(character, true)
	if previous != null and transfer_transform:
		character.TeleportTo(transfer_position, transfer_yaw)
	_active = character
	_ensure_active_camera()
	active_character_changed.emit(character, previous)
	return CharacterCommandResult.accepted(&"character_activated", "Active character switched.", {
		"character_id": String(character.get_character_definition().character_id),
		"previous_character_id": String(previous.get_character_definition().character_id) if previous != null else "",
		"transferred_position": character.global_position,
		"transferred_yaw_degrees": transfer_yaw,
	})


func _set_stack_active(character: CharacterController, active: bool) -> void:
	var saved: Dictionary = _saved_states.get(character.get_instance_id(), {})
	if active:
		character.process_mode = Node.PROCESS_MODE_INHERIT
		character.collision_layer = int(saved.get("layer", 1))
		character.collision_mask = int(saved.get("mask", 1))
		character.visible = true
		var driver := character.get_node_or_null("InputDriver") as CharacterInputDriver
		if driver != null:
			driver.set_enabled(bool(saved.get("driver_enabled", true)))
		var touch := character.get_node_or_null("TouchLayer/TouchControls") as CharacterTouchControls
		if touch != null:
			touch.visible = true
			touch.set_enabled(bool(saved.get("touch_enabled", true)))
	else:
		var driver := character.get_node_or_null("InputDriver") as CharacterInputDriver
		if driver != null:
			driver.set_enabled(false)
		var touch := character.get_node_or_null("TouchLayer/TouchControls") as CharacterTouchControls
		if touch != null:
			touch.set_enabled(false)
			touch.visible = false
		var camera := character.get_camera_rig()
		if camera != null and camera.GetCamera() != null:
			camera.GetCamera().current = false
		character.collision_layer = 0
		character.collision_mask = 0
		character.visible = false
		character.process_mode = Node.PROCESS_MODE_DISABLED


func _ensure_active_camera() -> void:
	if _active == null:
		return
	var current_camera := _active.get_camera_rig()
	if current_camera != null and current_camera.GetCamera() != null:
		current_camera.GetCamera().current = true


func get_active_character() -> CharacterController:
	return _active


func get_registered_characters() -> Array[CharacterController]:
	return _characters.duplicate()


func get_character_ids() -> Array[String]:
	var ids: Array[String] = []
	for character in _characters:
		ids.append(String(character.get_character_definition().character_id))
	return ids
