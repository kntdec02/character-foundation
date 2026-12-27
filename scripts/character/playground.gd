class_name CharacterPlayground
extends Node3D

## Touch-friendly test playground for the character foundation. Owns only
## composition and safe reset; movement/camera/rig/appearance/performance APIs
## remain reusable outside this scene.

signal debug_overlay_toggled(enabled: bool)
signal inspection_mode_changed(enabled: bool)
signal active_player_changed(character: CharacterController, previous: CharacterController)

@export var player_path: NodePath = ^"PlayerCharacter"
@export var world_path: NodePath = ^"World"
@export var ui_path: NodePath = ^"PlaygroundUI"
@export var overlay_path: NodePath = ^"DebugLayer/DebugOverlay"
@export var auto_respawn_below_y: float = -4.0
@export var player_scene_path: String = "res://scenes/player_character.tscn"
@export var scout_definition_path: String = "res://data/characters/scout_mannequin.tres"

var _player: CharacterController
var _world: CharacterPlaygroundWorld
var _ui: CharacterPlaygroundUI
var _overlay: CharacterPlaygroundDebugOverlay
var _switcher: CharacterSwitcher
var _scout: CharacterController
var _debug_enabled: bool = false
var _result_banner: CharacterCommandResult
var _inspection_mode: bool = false

const INSPECTION_DISTANCE: float = 2.8
const INSPECTION_PITCH: float = 8.0


func _enter_tree() -> void:
	# Resolve before child _ready callbacks so UI/debug overlay can query us.
	_resolve_nodes()


func _resolve_nodes() -> void:
	_player = get_node_or_null(player_path) as CharacterController
	_world = get_node_or_null(world_path) as CharacterPlaygroundWorld
	_ui = get_node_or_null(ui_path) as CharacterPlaygroundUI
	_overlay = get_node_or_null(overlay_path) as CharacterPlaygroundDebugOverlay


func _ready() -> void:
	_resolve_nodes()
	CharacterInputDriver.ensure_input_actions()
	if _player != null and _world != null:
		_player.TeleportTo(_world.get_spawn_position(), _world.get_spawn_yaw_degrees())
		_player.Stop()
		var rig := _player.get_model_pivot()
		if rig != null:
			rig.ResetPose()
			rig.ClearLookAt()
		var camera := _player.get_camera_rig()
		if camera != null:
			camera.ResetCamera()
	var driver := _player.get_node_or_null("InputDriver") as CharacterInputDriver if _player != null else null
	if driver != null and not driver.debug_toggle_requested.is_connected(_on_debug_toggle_requested):
		driver.debug_toggle_requested.connect(_on_debug_toggle_requested)
	if _overlay != null:
		_debug_enabled = _overlay.is_debug_enabled()
		if not _overlay.visible:
			_overlay.visible = true
	_setup_builtin_switching()


func _setup_builtin_switching() -> void:
	if _player == null or _switcher != null:
		return
	_switcher = CharacterSwitcher.new()
	_switcher.name = &"CharacterSwitcher"
	add_child(_switcher)
	_switcher.active_character_changed.connect(_on_active_character_changed)
	_switcher.register_character(_player)
	_bind_debug_toggle_driver(_player)
	var player_scene := load(player_scene_path) as PackedScene
	var scout_def := load(scout_definition_path) as CharacterDefinition
	if player_scene != null and scout_def != null and _world != null:
		_scout = _switcher.spawn_character(self, player_scene, scout_def, _world.get_spawn_position(), _world.get_spawn_yaw_degrees())
		if _scout != null:
			_scout.name = &"ScoutCharacter"
			var scout_touch := _scout.get_node_or_null("TouchLayer/TouchControls") as CharacterTouchControls
			if scout_touch != null:
				scout_touch.set_ui_blocker(Callable(_ui, "is_screen_point_blocked") if _ui != null else Callable())


func _bind_debug_toggle_driver(target: CharacterController) -> void:
	if target == null:
		return
	var driver := target.get_node_or_null("InputDriver") as CharacterInputDriver
	if driver != null and not driver.debug_toggle_requested.is_connected(_on_debug_toggle_requested):
		driver.debug_toggle_requested.connect(_on_debug_toggle_requested)


func _on_active_character_changed(character: CharacterController, previous: CharacterController) -> void:
	if character == null:
		return
	_player = character
	_bind_debug_toggle_driver(character)
	active_player_changed.emit(character, previous)


func get_character_switcher() -> CharacterSwitcher:
	return _switcher


func get_scout_character() -> CharacterController:
	return _scout


func _process(_delta: float) -> void:
	_update_camera_occlusion_feedback()


func _update_camera_occlusion_feedback() -> void:
	if _player == null:
		return
	var rig := _player.get_model_pivot()
	var camera := _player.get_camera_rig()
	if rig == null or camera == null:
		return
	var hide_body := camera.is_occluded_too_close()
	if rig.is_hidden_for_camera() != hide_body:
		rig.SetCameraTooCloseHidden(hide_body)


func _physics_process(_delta: float) -> void:
	if _player == null or _world == null:
		return
	var p := _player.global_position
	if not p.is_finite() or p.y < auto_respawn_below_y:
		safe_reset()


func safe_reset() -> CharacterCommandResult:
	## Deterministic safe state: stop motion, teleport to spawn, clear pose/IK/
	## look overrides, reset camera. Appearance and performance tier are kept.
	if _player == null or _world == null:
		return CharacterCommandResult.blocked(&"playground_not_ready", "Playground world/player is not ready.")
	var teleport_result := _player.TeleportTo(_world.get_spawn_position(), _world.get_spawn_yaw_degrees())
	if not teleport_result.is_ok():
		return teleport_result
	_player.Stop()
	var rig := _player.get_model_pivot()
	if rig != null:
		rig.ResetPose()
		rig.ClearLookAt()
	var camera := _player.get_camera_rig()
	if camera != null:
		camera.ResetCamera()
	return CharacterCommandResult.accepted(&"safe_reset", "Character returned to the spawn point; motion, pose and camera reset.", {"spawn": _world.get_spawn_position()})


func set_inspection_mode(enabled: bool) -> CharacterCommandResult:
	## Clean inspection mode: uncluttered studio stage, independent orbit
	## camera and convenient zoom. Movement/camera/touch controls remain live.
	if _player == null or _world == null:
		return CharacterCommandResult.blocked(&"playground_not_ready", "Playground world/player is not ready.")
	if _inspection_mode == enabled:
		return CharacterCommandResult.accepted(&"inspection_mode", "Inspection mode already %s." % ("on" if enabled else "off"), {"enabled": enabled})
	_inspection_mode = enabled
	_world.set_inspection_mode(enabled)
	_player.Stop()
	var touch := _player.get_node_or_null("TouchLayer/TouchControls") as CharacterTouchControls
	if touch != null:
		touch.cancel_active_touches()
	_player.TeleportTo(_world.get_spawn_position(), _world.get_spawn_yaw_degrees())
	var camera := _player.get_camera_rig()
	if camera != null:
		camera.ResetCamera()
		if enabled:
			camera.SetDistance(INSPECTION_DISTANCE)
			camera.SetPitchDegrees(INSPECTION_PITCH)
	var rig := _player.get_model_pivot()
	if rig != null:
		rig.SetCameraTooCloseHidden(false)
	inspection_mode_changed.emit(enabled)
	return CharacterCommandResult.accepted(&"inspection_mode", "Inspection mode %s." % ("on" if enabled else "off"), {"enabled": enabled})


func is_inspection_mode() -> bool:
	return _inspection_mode


func toggle_debug_overlay() -> CharacterCommandResult:
	return set_debug_overlay_enabled(not _debug_enabled)


func set_debug_overlay_enabled(enabled: bool) -> CharacterCommandResult:
	_debug_enabled = enabled
	if _overlay != null:
		var result := _overlay.set_debug_enabled(enabled)
		debug_overlay_toggled.emit(enabled)
		return result
	debug_overlay_toggled.emit(enabled)
	return CharacterCommandResult.unsupported(&"debug_overlay_missing", "Debug overlay node is not present.")


func is_debug_overlay_enabled() -> bool:
	return _debug_enabled


func _on_debug_toggle_requested() -> void:
	toggle_debug_overlay()


func get_player() -> CharacterController:
	return _player


func get_world() -> CharacterPlaygroundWorld:
	return _world


func get_ui() -> CharacterPlaygroundUI:
	return _ui


func get_debug_overlay() -> CharacterPlaygroundDebugOverlay:
	return _overlay
