class_name CharacterActionRuntime
extends Node

## Per-character high-level Action SDK runtime.
##
## Separates the request pipeline into explicit, inspectable stages:
##   intent/request       CharacterActionRequest (id + parameters + requester)
##   validation           capability declaration, parameter schema, preconditions
##   physical execution   controller API calls (Jump/Dash/MoveTo/Face/Stop)
##   animation presentation  procedural pose timeline via the rig action layer
##   observed outcome     terminal state, displacement, controller results
##
## The runtime never writes the body transform or overrides anatomical limits:
## controller physics stays authoritative and PoseGuardModifier remains the
## final joint authority after action rotations are applied.

signal action_requested(instance: CharacterActionInstance)
signal action_started(instance: CharacterActionInstance)
signal action_state_changed(instance: CharacterActionInstance)
signal action_completed(instance: CharacterActionInstance)
signal action_cancelled(instance: CharacterActionInstance)
signal action_interrupted(instance: CharacterActionInstance)
signal action_failed(instance: CharacterActionInstance)

const MAX_HISTORY: int = 24
const POSE_EPSILON: float = 0.0001
const PRECONDITION_IDLE_SPEED: float = 0.12
const MOVE_TO_GRACE_SECONDS: float = 0.5

var _controller: CharacterController
var _definition: CharacterDefinition
var _library: CharacterActionLibrary
var _library_validation: CharacterCommandResult
var _declared_actions: Array[StringName] = []
var _active: CharacterActionInstance
var _last_instance: CharacterActionInstance
var _history: Array[CharacterActionInstance] = []
var _next_request_id: int = 1
var _configured: bool = false


func configure(controller: CharacterController) -> void:
	_controller = controller
	_definition = controller.get_character_definition() if controller != null else null
	_declared_actions = []
	_library = null
	_library_validation = null
	if _definition != null:
		_declared_actions = _definition.supported_actions.duplicate()
		_library = _definition.resolve_action_library()
		if _library != null:
			_library = _library.sanitized_copy()
			_library_validation = _library.validate()
		else:
			_library_validation = CharacterCommandResult.unsupported(&"action_library_missing", "Character '%s' has no action library resource." % String(_definition.character_id), {"character_id": String(_definition.character_id), "path": _definition.get_action_library_path()})
	_configured = true


func is_configured() -> bool:
	return _configured


func get_controller() -> CharacterController:
	return _controller


func get_action_library() -> CharacterActionLibrary:
	return _library


func get_library_id() -> StringName:
	return _library.library_id if _library != null else &""


func get_declared_action_ids() -> Array[StringName]:
	return _declared_actions.duplicate()


func get_available_actions() -> Array[CharacterActionDefinition]:
	## Actions in the character's library that the character declares support
	## for. An empty declaration inherits every action in the library.
	var result: Array[CharacterActionDefinition] = []
	if _library == null or _library_validation == null or not _library_validation.is_ok():
		return result
	for action in _library.actions:
		if action != null and _is_action_declared(action.action_id):
			result.append(action)
	return result


func get_available_action_ids() -> Array[StringName]:
	var ids: Array[StringName] = []
	for action in get_available_actions():
		ids.append(action.action_id)
	return ids


func has_action(action_id: StringName) -> bool:
	if _library == null or _library_validation == null or not _library_validation.is_ok():
		return false
	return _is_action_declared(action_id) and _library.has_action(action_id)


func get_action_definition(action_id: StringName) -> CharacterActionDefinition:
	if not has_action(action_id):
		return null
	return _library.get_action(action_id)


func is_active() -> bool:
	return _active != null and _active.is_active_state()


func get_active_instance() -> CharacterActionInstance:
	return _active if is_active() else null


func get_last_instance() -> CharacterActionInstance:
	return _last_instance


func get_history() -> Array[CharacterActionInstance]:
	return _history.duplicate()


func get_instance(request_id: int) -> CharacterActionInstance:
	if _active != null and _active.request != null and _active.request.request_id == request_id:
		return _active
	if _last_instance != null and _last_instance.request != null and _last_instance.request.request_id == request_id:
		return _last_instance
	for inst in _history:
		if inst.request != null and inst.request.request_id == request_id:
			return inst
	return null


func get_status_snapshot() -> Dictionary:
	var active_info := {}
	if _active != null:
		active_info = {
			"action_id": String(_active.request.action_id),
			"display_name": _active.definition.display_name if _active.definition != null else String(_active.request.action_id),
			"state": _active.get_state_name(),
			"step_index": _active.step_index,
			"steps_total": int(_active.execution.get("steps_total", 0)),
			"elapsed_seconds": _active.elapsed_seconds,
			"pose_weight": _active.pose_weight,
		}
	var last_info := {}
	if _last_instance != null:
		last_info = {
			"action_id": String(_last_instance.request.action_id) if _last_instance.request != null else "",
			"state": _last_instance.get_state_name(),
			"reason": String(_last_instance.outcome.get("reason", "")),
			"message": String(_last_instance.outcome.get("message", "")),
		}
	var library_ids: Array[String] = []
	for id in get_available_action_ids():
		library_ids.append(String(id))
	return {
		"configured": _configured,
		"library_id": String(get_library_id()),
		"library_valid": _library_validation != null and _library_validation.is_ok(),
		"library_error": _library_validation.message if _library_validation != null and not _library_validation.is_ok() else "",
		"declared_actions": _declared_actions.duplicate(),
		"available_actions": library_ids,
		"active": active_info,
		"last": last_info,
		"active_request_id": _active.request.request_id if _active != null and _active.request != null else 0,
		"history_count": _history.size(),
	}


func describe() -> Dictionary:
	var available: Array[Dictionary] = []
	for action in get_available_actions():
		available.append(action.describe())
	return {
		"configured": _configured,
		"character_id": String(_definition.character_id) if _definition != null else "",
		"library_id": String(get_library_id()),
		"library_path": _definition.get_action_library_path() if _definition != null else "",
		"library_valid": _library_validation != null and _library_validation.is_ok(),
		"library_message": _library_validation.message if _library_validation != null else "",
		"declared_actions": _declared_actions.duplicate(),
		"available_actions": get_available_action_ids(),
		"available": available,
		"active": _active.to_dict() if _active != null else {},
		"last": _last_instance.to_dict() if _last_instance != null else {},
		"history_count": _history.size(),
	}


# ---------------------------------------------------------------------------
# Validation (pure; never mutates controller, rig or active action)
# ---------------------------------------------------------------------------

func validate_request(request: CharacterActionRequest) -> CharacterCommandResult:
	if request == null:
		return CharacterCommandResult.blocked(&"invalid_request", "Action request cannot be null.")
	if request.action_id == &"":
		return CharacterCommandResult.blocked(&"invalid_request", "Action request needs an action_id.")
	if not _configured or _controller == null or _definition == null:
		return CharacterCommandResult.unsupported(&"runtime_not_configured", "Action runtime is not attached to a character.", {"action_id": String(request.action_id)})
	var raw_definition := _lookup_library_action(request.action_id)
	if _library == null or _library_validation == null or not _library_validation.is_ok():
		var missing_message := _library_validation.message if _library_validation != null else "Character has no action library."
		return CharacterCommandResult.unsupported(&"action_library_unavailable", missing_message, {"action_id": String(request.action_id), "character_id": String(_definition.character_id), "path": _definition.get_action_library_path()})
	if raw_definition == null:
		var known: Array[String] = []
		for id in _library.get_action_ids():
			known.append(String(id))
		return CharacterCommandResult.unsupported(&"unknown_action", "Unknown action '%s'. Actions in library '%s': %s." % [String(request.action_id), String(_library.library_id), ", ".join(known) if not known.is_empty() else "(none)"], {"action_id": String(request.action_id), "library_id": String(_library.library_id), "library_actions": known, "available_actions": _string_ids(get_available_action_ids())})
	if not _is_action_declared(request.action_id):
		return CharacterCommandResult.unsupported(&"action_not_supported", "Character '%s' does not declare support for action '%s'. Supported actions: %s." % [String(_definition.character_id), String(request.action_id), ", ".join(_string_ids(_declared_actions)) if not _declared_actions.is_empty() else "(none)"], {"action_id": String(request.action_id), "character_id": String(_definition.character_id), "declared_actions": _declared_actions.duplicate(), "available_actions": _string_ids(get_available_action_ids())})
	var action_validation := raw_definition.validate()
	if not action_validation.is_ok():
		return CharacterCommandResult.blocked(&"invalid_action_definition", "Action '%s' definition is invalid: %s" % [String(request.action_id), action_validation.message], {"action_id": String(request.action_id), "definition_result": action_validation.to_dict()})
	# Character capability requirement.
	if raw_definition.requires_capability != &"":
		var capability := String(raw_definition.requires_capability)
		var cfg := _controller.movement_config
		var capabilities := _movement_capabilities(cfg)
		if not capabilities.has(capability):
			return CharacterCommandResult.unsupported(&"capability_unknown", "Action '%s' requires unknown movement capability '%s'." % [String(request.action_id), capability], {"action_id": String(request.action_id), "capability": capability})
		if not bool(capabilities[capability]):
			return CharacterCommandResult.unsupported(&"capability_disabled", "Action '%s' requires capability '%s', which is disabled for character '%s'." % [String(request.action_id), capability, String(_definition.character_id)], {"action_id": String(request.action_id), "capability": capability, "character_id": String(_definition.character_id), "available_actions": _string_ids(get_available_action_ids())})
	# Parameters.
	var normalization: Dictionary = raw_definition.normalize_parameters(request.parameters)
	var params_result: CharacterCommandResult = normalization.get("result") as CharacterCommandResult
	if params_result == null or not params_result.is_ok():
		var blocked_result := params_result if params_result != null else CharacterCommandResult.blocked(&"invalid_parameters", "Action parameters are invalid.")
		blocked_result.context["action_id"] = String(request.action_id)
		return blocked_result
	var normalized: Dictionary = (normalization.get("parameters", {}) as Dictionary).duplicate(true)
	# State preconditions.
	if raw_definition.requires_grounded and not _controller.is_on_floor():
		return CharacterCommandResult.blocked(&"not_grounded", "Action '%s' requires the character to be grounded (state %s, vertical speed %.2f m/s)." % [String(request.action_id), String(_controller.get_state_name()), _controller.velocity.y], {"action_id": String(request.action_id), "precondition": "grounded", "state": String(_controller.get_state_name()), "vertical_speed": _controller.velocity.y})
	if raw_definition.requires_idle and not _controller_is_idle():
		return CharacterCommandResult.blocked(&"not_idle", "Action '%s' requires an idle grounded stance (state %s, speed %.2f m/s)." % [String(request.action_id), String(_controller.get_state_name()), _controller.get_horizontal_speed()], {"action_id": String(request.action_id), "precondition": "idle", "state": String(_controller.get_state_name()), "horizontal_speed": _controller.get_horizontal_speed()})
	# Active-action conflict policy.
	if is_active():
		if not _can_interrupt(_active, raw_definition):
			var active_label := _active.definition.display_name if _active.definition != null else String(_active.request.action_id)
			var reason_text := ""
			if not _active.definition.interruptible:
				reason_text = "it cannot be interrupted"
			else:
				reason_text = "its priority %d is higher than requested priority %d" % [_active.definition.priority, raw_definition.priority]
			return CharacterCommandResult.blocked(&"action_busy", "Action '%s' is busy with '%s' (%s); %s." % [String(_definition.character_id), active_label, _active.get_state_name(), reason_text], {"action_id": String(request.action_id), "active_action_id": String(_active.request.action_id), "active_priority": _active.definition.priority, "requested_priority": raw_definition.priority, "active_interruptible": _active.definition.interruptible})
	var context := {"action_id": String(request.action_id), "character_id": String(_definition.character_id), "parameters": normalized}
	if params_result.status == CharacterCommandResult.Status.CLAMPED:
		context["clamped"] = params_result.context.get("clamped", [])
		return CharacterCommandResult.clamped(&"parameters_clamped", params_result.message, context)
	return CharacterCommandResult.accepted(&"action_validated", "Action '%s' is valid for character '%s'." % [String(request.action_id), String(_definition.character_id)], context)


# ---------------------------------------------------------------------------
# Submission
# ---------------------------------------------------------------------------

func submit(action_id: StringName, parameters: Dictionary = {}, requester: StringName = &"api") -> CharacterCommandResult:
	return submit_request(CharacterActionRequest.make(action_id, parameters, requester))


func submit_request(request: CharacterActionRequest) -> CharacterCommandResult:
	if request == null:
		return CharacterCommandResult.blocked(&"invalid_request", "Action request cannot be null.")
	if request.request_id <= 0:
		request.request_id = _next_request_id
		_next_request_id += 1
	var inst := CharacterActionInstance.new()
	inst.request = request
	inst.definition = _lookup_library_action(request.action_id) if _is_action_declared(request.action_id) else null
	inst.execution = {
		"controller_results": [],
		"steps_total": int(_raw_steps(request.action_id).size()),
		"steps_completed": 0,
		"start_state": String(_controller.get_state_name()) if _controller != null else "",
		"start_position": _controller.global_position if _controller != null else Vector3.ZERO,
	}
	inst.animation = {
		"presentation": "none",
		"pose_active": false,
		"pose_weight": 0.0,
		"pose_steps_total": 0,
		"pose_steps_completed": 0,
		"applied_roles": [],
		"applied_bones": [],
		"cleared": true,
	}
	inst.transition_to(CharacterActionInstance.State.REQUESTED, &"submitted")
	action_requested.emit(inst)
	var validation := validate_request(request)
	inst.validation_result = validation
	if not validation.is_ok():
		inst.transition_to(CharacterActionInstance.State.FAILED, validation.reason, {"validation_status": validation.status_name(), "validation_reason": String(validation.reason)})
		inst.finalize_outcome(CharacterActionInstance.State.FAILED, validation.reason, validation.message, validation.context)
		_store_terminal(inst)
		action_state_changed.emit(inst)
		action_failed.emit(inst)
		# Return a copy carrying the rejected instance so callers can inspect the
		# failure without creating a reference cycle in the recorded validation.
		var rejected := CharacterCommandResult.new()
		rejected.status = validation.status
		rejected.reason = validation.reason
		rejected.message = validation.message
		rejected.context = validation.context.duplicate(true)
		rejected.context["instance"] = inst
		rejected.context["request_id"] = request.request_id
		return rejected
	inst.definition = _lookup_library_action(request.action_id)
	inst.normalized_parameters = (validation.context.get("parameters", {}) as Dictionary).duplicate(true)
	inst.execution["parameters"] = inst.normalized_parameters.duplicate(true)
	inst.transition_to(CharacterActionInstance.State.VALIDATED, validation.reason, {"validation_status": validation.status_name()})
	action_state_changed.emit(inst)
	# Interrupt a lower-priority or interruptible active action.
	if is_active():
		var previous := _active
		var previous_label := previous.definition.display_name if previous.definition != null else String(previous.request.action_id)
		_stop_instance(previous, CharacterActionInstance.State.INTERRUPTED, &"interrupted_by_action", "Action '%s' was interrupted by '%s'." % [previous_label, inst.definition.display_name], {"next_action_id": String(request.action_id), "next_request_id": request.request_id})
	_active = inst
	_last_instance = inst
	inst.transition_to(CharacterActionInstance.State.EXECUTING, &"execution_started")
	action_started.emit(inst)
	action_state_changed.emit(inst)
	_advance_instance(inst)
	if inst.state == CharacterActionInstance.State.FAILED:
		return CharacterCommandResult.blocked(inst.outcome.get("reason", &"action_failed"), String(inst.outcome.get("message", "Action failed.")), {"action_id": String(request.action_id), "request_id": request.request_id, "instance": inst, "outcome": inst.outcome.duplicate(true)})
	if validation.status == CharacterCommandResult.Status.CLAMPED:
		return CharacterCommandResult.clamped(&"parameters_clamped", validation.message, {"action_id": String(request.action_id), "request_id": request.request_id, "instance": inst, "parameters": inst.normalized_parameters.duplicate(true), "clamped": validation.context.get("clamped", [])})
	return CharacterCommandResult.accepted(&"action_started", "Action '%s' started." % inst.definition.display_name, {"action_id": String(request.action_id), "request_id": request.request_id, "instance": inst, "parameters": inst.normalized_parameters.duplicate(true)})


func cancel_active_action(reason: StringName = &"cancelled", message: String = "") -> CharacterCommandResult:
	if not is_active():
		return CharacterCommandResult.blocked(&"no_active_action", "No action is currently active.")
	var inst := _active
	if inst.definition != null and not inst.definition.cancelable:
		var label := inst.definition.display_name if inst.definition != null else String(inst.request.action_id)
		return CharacterCommandResult.blocked(&"not_cancelable", "Action '%s' is committed (%s) and cannot be cancelled." % [label, inst.get_state_name()], {"action_id": String(inst.request.action_id), "request_id": inst.request.request_id, "state": inst.get_state_name(), "instance": inst})
	var cancel_reason := reason if reason != &"" else &"cancelled"
	var cancel_message := message.strip_edges()
	if cancel_message == "":
		cancel_message = "Action '%s' was cancelled." % (inst.definition.display_name if inst.definition != null else String(inst.request.action_id))
	_stop_instance(inst, CharacterActionInstance.State.CANCELLED, cancel_reason, cancel_message, {"cancelled": true})
	return CharacterCommandResult.accepted(&"action_cancelled", cancel_message, {"action_id": String(inst.request.action_id), "request_id": inst.request.request_id, "instance": inst, "reason": String(cancel_reason)})


func force_interrupt_active(reason: StringName, message: String, context: Dictionary = {}) -> CharacterCommandResult:
	## Administrative interruption (teleport, safe reset, character
	## deactivation). Ignores cancelable/interruptible policy and guarantees
	## the action pose layer and action-owned movement are cleared.
	if not is_active():
		return CharacterCommandResult.accepted(&"no_active_action", "No action was active to interrupt.")
	var inst := _active
	var interrupt_reason := reason if reason != &"" else &"interrupted"
	var interrupt_message := message.strip_edges()
	if interrupt_message == "":
		interrupt_message = "Action '%s' was interrupted." % (inst.definition.display_name if inst.definition != null else String(inst.request.action_id))
	_stop_instance(inst, CharacterActionInstance.State.INTERRUPTED, interrupt_reason, interrupt_message, context)
	return CharacterCommandResult.accepted(&"action_interrupted", interrupt_message, {"action_id": String(inst.request.action_id), "request_id": inst.request.request_id, "instance": inst, "reason": String(interrupt_reason)})


# ---------------------------------------------------------------------------
# Runtime loop
# ---------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if not _configured or _active == null or not _active.is_active_state():
		return
	var inst := _active
	if inst.state != CharacterActionInstance.State.EXECUTING:
		return
	inst.elapsed_seconds += delta
	if not inst.step_active:
		_advance_instance(inst)
		return
	inst.step_elapsed += delta
	var step: Dictionary = _step_at(inst, inst.step_index)
	var kind := StringName(String(step.get("kind", "")).strip_edges())
	match kind:
		&"pose":
			_process_pose_step(inst, delta)
		&"wait":
			if inst.step_elapsed >= inst.pose_duration - 0.000001:
				_finish_current_step(inst)
				_advance_instance(inst)
		&"controller":
			_process_controller_step(inst, delta)


func _advance_instance(inst: CharacterActionInstance) -> void:
	var guard := 0
	while inst.state == CharacterActionInstance.State.EXECUTING and guard < 64:
		guard += 1
		var steps := _steps_for(inst)
		if inst.step_index >= steps.size():
			_complete_instance(inst)
			return
		if not inst.step_active:
			_begin_step(inst, steps[inst.step_index])
			if inst.state != CharacterActionInstance.State.EXECUTING:
				return
			if inst.step_active and inst.step_waiting:
				return
		if inst.step_active and inst.step_waiting:
			return
		if inst.step_active:
			# A step that remains active must be awaited by physics ticks.
			return
	if guard >= 64 and inst.state == CharacterActionInstance.State.EXECUTING:
		_fail_instance(inst, &"step_loop_limit", "Action '%s' exceeded the synchronous step limit." % _instance_label(inst), {"step": inst.step_index})


func _begin_step(inst: CharacterActionInstance, step: Dictionary) -> void:
	inst.step_active = true
	inst.step_waiting = false
	inst.step_elapsed = 0.0
	inst.step_started_msec = Time.get_ticks_msec()
	inst.step_await_mode = &"immediate"
	var kind := StringName(String(step.get("kind", "")).strip_edges())
	match kind:
		&"pose":
			var roles_variant: Variant = step.get("roles", {})
			inst.pose_roles_degrees = (roles_variant as Dictionary).duplicate(true) if roles_variant is Dictionary else {}
			inst.pose_duration = maxf(_resolve_number(step, "duration", "duration_param", inst.normalized_parameters, 0.5), 0.01)
			var default_blend := minf(0.15, inst.pose_duration * 0.25)
			inst.pose_blend_in = clampf(_resolve_number(step, "blend_in", "", inst.normalized_parameters, default_blend), 0.0, inst.pose_duration * 0.5)
			inst.pose_blend_out = clampf(_resolve_number(step, "blend_out", "", inst.normalized_parameters, default_blend), 0.0, inst.pose_duration * 0.5)
			inst.pose_steps_total += 1
			inst.animation["presentation"] = "procedural_pose"
			inst.animation["pose_active"] = true
			inst.animation["pose_weight"] = 0.0
			inst.animation["applied_roles"] = []
			inst.animation["applied_bones"] = []
			inst.animation["pose_steps_total"] = inst.pose_steps_total
			inst.animation["cleared"] = false
			inst.step_waiting = true
			# Apply the first frame immediately (weight 0 until the physics tick).
		&"wait":
			inst.pose_duration = maxf(_resolve_number(step, "duration", "duration_param", inst.normalized_parameters, 0.1), 0.01)
			inst.step_waiting = true
		&"controller":
			_execute_controller_step(inst, step)


func _finish_current_step(inst: CharacterActionInstance) -> void:
	inst.step_active = false
	inst.step_waiting = false
	inst.step_await_mode = &"immediate"
	inst.step_elapsed = 0.0
	inst.step_index += 1
	inst.execution["steps_completed"] = inst.step_index


func _complete_instance(inst: CharacterActionInstance) -> void:
	if inst.state != CharacterActionInstance.State.EXECUTING:
		return
	_clear_action_pose(inst, false)
	inst.execution["steps_completed"] = inst.step_index
	inst.execution["end_position"] = _controller.global_position if _controller != null else Vector3.ZERO
	inst.execution["end_state"] = String(_controller.get_state_name()) if _controller != null else ""
	inst.animation["pose_active"] = false
	inst.animation["pose_weight"] = 0.0
	inst.animation["pose_steps_completed"] = inst.pose_steps_completed
	inst.animation["cleared"] = true
	inst.transition_to(CharacterActionInstance.State.COMPLETING, &"steps_finished")
	action_state_changed.emit(inst)
	inst.transition_to(CharacterActionInstance.State.COMPLETED, &"action_completed")
	var label := _instance_label(inst)
	inst.finalize_outcome(CharacterActionInstance.State.COMPLETED, &"action_completed", "Action '%s' completed in %d step(s)." % [label, int(inst.execution.get("steps_total", 0))], {"request_id": inst.request.request_id})
	_store_terminal(inst)
	action_state_changed.emit(inst)
	action_completed.emit(inst)


func _fail_instance(inst: CharacterActionInstance, reason: StringName, message: String, context: Dictionary = {}) -> void:
	if inst.state != CharacterActionInstance.State.EXECUTING:
		return
	_cleanup_running_state(inst, false)
	inst.transition_to(CharacterActionInstance.State.FAILED, reason, context)
	inst.finalize_outcome(CharacterActionInstance.State.FAILED, reason, message, context)
	_store_terminal(inst)
	action_state_changed.emit(inst)
	action_failed.emit(inst)


func _stop_instance(inst: CharacterActionInstance, terminal_state: CharacterActionInstance.State, reason: StringName, message: String, context: Dictionary = {}) -> void:
	if inst == null or not inst.is_active_state():
		return
	_cleanup_running_state(inst, true)
	inst.transition_to(terminal_state, reason, context)
	inst.finalize_outcome(terminal_state, reason, message, context)
	_store_terminal(inst)
	action_state_changed.emit(inst)
	match terminal_state:
		CharacterActionInstance.State.CANCELLED:
			action_cancelled.emit(inst)
		CharacterActionInstance.State.INTERRUPTED:
			action_interrupted.emit(inst)
		CharacterActionInstance.State.FAILED:
			action_failed.emit(inst)


func _cleanup_running_state(inst: CharacterActionInstance, stop_owned_motion: bool) -> void:
	## Clears action presentation and any motion this action started. Forced
	## stops (cancel/interrupt/teleport/deactivation) also clear owned MoveTo
	## intent; execution failures leave any newer user motion alone.
	if _controller == null:
		return
	if stop_owned_motion and inst.motion_owned and _controller.is_move_to_active():
		_controller.Stop()
	inst.motion_owned = false
	_clear_action_pose(inst, stop_owned_motion)
	inst.animation["pose_active"] = false
	inst.animation["pose_weight"] = 0.0
	inst.animation["pose_steps_completed"] = inst.pose_steps_completed
	inst.animation["cleared"] = true
	inst.execution["steps_completed"] = inst.step_index
	inst.execution["end_position"] = _controller.global_position
	inst.execution["end_state"] = String(_controller.get_state_name())


func _store_terminal(inst: CharacterActionInstance) -> void:
	if _active == inst:
		_active = null
	_last_instance = inst
	_history.append(inst)
	while _history.size() > MAX_HISTORY:
		_history.pop_front()


# ---------------------------------------------------------------------------
# Controller step execution (physical execution stage)
# ---------------------------------------------------------------------------

func _execute_controller_step(inst: CharacterActionInstance, step: Dictionary) -> void:
	var command := StringName(String(step.get("command", "")).strip_edges())
	var await_mode := StringName(String(step.get("await", "immediate")).strip_edges())
	inst.step_await_mode = await_mode
	var params := inst.normalized_parameters
	var result: CharacterCommandResult
	var request_info: Dictionary = {"command": String(command), "await": String(await_mode)}
	match command:
		&"jump":
			result = _controller.Jump()
		&"stop":
			result = _controller.Stop()
		&"face":
			var face_dir := _resolve_world_direction(step, params)
			if not face_dir.is_finite() or face_dir.length() < 0.000001:
				_fail_instance(inst, &"invalid_direction", "Action '%s' step %d (face) needs a non-zero horizontal direction." % [_instance_label(inst), inst.step_index], {"step": inst.step_index, "command": String(command)})
				return
			request_info["direction"] = face_dir
			result = _controller.Face(face_dir)
		&"dash":
			var dash_dir := _resolve_world_direction(step, params)
			if dash_dir.length() < 0.000001:
				_fail_instance(inst, &"invalid_direction", "Action '%s' step %d (dash) needs a non-zero horizontal direction." % [_instance_label(inst), inst.step_index], {"step": inst.step_index, "command": String(command)})
				return
			request_info["direction"] = dash_dir
			result = _controller.Dash(dash_dir)
		&"move_to":
			var move_dir := _resolve_world_direction(step, params)
			if move_dir.length() < 0.000001:
				_fail_instance(inst, &"invalid_direction", "Action '%s' step %d (move_to) needs a non-zero horizontal direction." % [_instance_label(inst), inst.step_index], {"step": inst.step_index, "command": String(command)})
				return
			var distance := _resolve_number(step, "distance", "distance_param", params, 1.0)
			var speed := _resolve_number(step, "speed", "speed_param", params, -1.0)
			var target := _controller.global_position + move_dir * distance
			target.y = _controller.global_position.y
			request_info["direction"] = move_dir
			request_info["distance"] = distance
			request_info["speed"] = speed
			request_info["target"] = target
			result = _controller.MoveTo(target, speed)
		_:
			_fail_instance(inst, &"invalid_step_command", "Action '%s' step %d uses unsupported controller command '%s'." % [_instance_label(inst), inst.step_index, String(command)], {"step": inst.step_index, "command": String(command)})
			return
	if result == null:
		result = CharacterCommandResult.blocked(&"controller_no_result", "Controller returned no result for '%s'." % String(command))
	var results: Array = inst.execution.get("controller_results", [])
	results.append({"step": inst.step_index, "command": String(command), "request": request_info.duplicate(true), "result": result.to_dict()})
	inst.execution["controller_results"] = results
	match command:
		&"jump":
			inst.animation["presentation"] = "locomotion_jump"
		&"dash":
			inst.animation["presentation"] = "locomotion_dash"
		&"move_to":
			inst.animation["presentation"] = "locomotion_move_to"
		&"face":
			inst.animation["presentation"] = "facing"
		&"stop":
			inst.animation["presentation"] = "none"
	if not result.is_ok():
		_fail_instance(inst, result.reason, "Action '%s' failed at step %d (%s): %s" % [_instance_label(inst), inst.step_index, String(command), result.message], {"step": inst.step_index, "command": String(command), "controller_result": result.to_dict()})
		return
	if command == &"dash" and await_mode == &"dash_complete":
		var dash_duration := 0.18
		if _controller.movement_config != null:
			dash_duration = maxf(_controller.movement_config.dash_duration, 0.02)
		inst.pose_duration = dash_duration
		inst.step_waiting = true
		return
	if command == &"move_to" and await_mode == &"move_to_complete":
		if _controller.is_move_to_active():
			inst.motion_owned = true
			var timeout := 12.0
			if _controller.movement_config != null:
				timeout = maxf(_controller.movement_config.move_to_timeout, 0.5)
			inst.pose_duration = timeout + MOVE_TO_GRACE_SECONDS
			inst.step_waiting = true
			return
		inst.motion_owned = false
		_finish_current_step(inst)
		return
	_finish_current_step(inst)


func _process_controller_step(inst: CharacterActionInstance, delta: float) -> void:
	match inst.step_await_mode:
		&"dash_complete":
			if inst.step_elapsed >= inst.pose_duration - 0.000001:
				_finish_current_step(inst)
				_advance_instance(inst)
		&"move_to_complete":
			if _controller == null:
				_fail_instance(inst, &"controller_missing", "Controller became unavailable during MoveTo.")
				return
			if _controller.is_move_to_active():
				if inst.step_elapsed > inst.pose_duration:
					inst.motion_owned = false
					_fail_instance(inst, &"move_to_timeout", "Action '%s' MoveTo did not finish within its timeout." % _instance_label(inst), {"step": inst.step_index})
				return
			inst.motion_owned = false
			var result := _controller.get_last_move_to_result()
			if result == null:
				_fail_instance(inst, &"move_to_result_missing", "MoveTo ended without reporting a result.", {"step": inst.step_index})
				return
			if result.is_ok():
				_finish_current_step(inst)
				_advance_instance(inst)
				return
			_fail_instance(inst, result.reason, "Action '%s' MoveTo ended without arriving: %s" % [_instance_label(inst), result.message], {"step": inst.step_index, "controller_result": result.to_dict()})
		_:
			_finish_current_step(inst)
			_advance_instance(inst)


# ---------------------------------------------------------------------------
# Pose presentation stage (procedural action layer)
# ---------------------------------------------------------------------------

func _process_pose_step(inst: CharacterActionInstance, _delta: float) -> void:
	var duration := inst.pose_duration
	var t := clampf(inst.step_elapsed, 0.0, duration)
	var weight := _pose_envelope(t, duration, inst.pose_blend_in, inst.pose_blend_out)
	inst.pose_weight = weight
	_apply_pose_weight(inst, weight)
	inst.animation["pose_active"] = true
	inst.animation["pose_weight"] = weight
	inst.animation["pose_steps_total"] = inst.pose_steps_total
	inst.animation["pose_steps_completed"] = inst.pose_steps_completed
	inst.animation["step_elapsed"] = inst.step_elapsed
	inst.animation["step_duration"] = duration
	if inst.step_elapsed >= duration - 0.000001:
		inst.pose_steps_completed += 1
		inst.pose_weight = 0.0
		_clear_action_pose(inst, false)
		inst.animation["pose_steps_completed"] = inst.pose_steps_completed
		_finish_current_step(inst)
		_advance_instance(inst)


static func _pose_envelope(t: float, duration: float, blend_in: float, blend_out: float) -> float:
	if duration <= 0.0:
		return 0.0
	if t <= 0.0 or t >= duration:
		return 0.0
	if blend_in > 0.0 and t < blend_in:
		return smoothstep(0.0, 1.0, t / blend_in)
	var out_start := duration - blend_out
	if blend_out > 0.0 and t > out_start:
		return 1.0 - smoothstep(0.0, 1.0, (t - out_start) / blend_out)
	return 1.0


func _apply_pose_weight(inst: CharacterActionInstance, weight: float) -> void:
	if _controller == null:
		return
	var rig := _controller.get_model_pivot()
	if rig == null:
		return
	if weight <= POSE_EPSILON:
		return
	var rotations: Dictionary = {}
	var applied_roles: Array[String] = []
	for role_key in inst.pose_roles_degrees:
		var degrees: Variant = inst.pose_roles_degrees[role_key]
		if not (degrees is Vector3):
			continue
		var euler_radians: Vector3 = (degrees as Vector3) * (PI / 180.0)
		var target := Quaternion.from_euler(euler_radians)
		if not target.is_finite():
			continue
		var weighted := Quaternion.IDENTITY.slerp(target.normalized(), clampf(weight, 0.0, 1.0)).normalized()
		if absf(weighted.dot(Quaternion.IDENTITY)) >= 0.999999:
			continue
		rotations[StringName(String(role_key))] = weighted
		applied_roles.append(String(role_key))
	if rotations.is_empty():
		return
	rig.SetProceduralActionPose(rotations)
	inst.action_pose_applied = true
	applied_roles.sort()
	inst.animation["applied_roles"] = applied_roles
	var bones: Array[String] = []
	for bone_name in rig.GetProceduralActionPoseBones():
		bones.append(String(bone_name))
	inst.animation["applied_bones"] = bones
	inst.animation["mapped_role_count"] = bones.size()


func _clear_action_pose(inst: CharacterActionInstance, reset_guard_speed_history: bool) -> void:
	if _controller != null:
		var rig := _controller.get_model_pivot()
		if rig != null:
			rig.ClearProceduralActionPose(reset_guard_speed_history)
	inst.action_pose_applied = false
	inst.pose_weight = 0.0
	inst.animation["pose_active"] = false
	inst.animation["pose_weight"] = 0.0
	inst.animation["applied_roles"] = []
	inst.animation["applied_bones"] = []
	inst.animation["cleared"] = true


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _lookup_library_action(action_id: StringName) -> CharacterActionDefinition:
	if _library == null:
		return null
	return _library.get_action(action_id)


func _is_action_declared(action_id: StringName) -> bool:
	if action_id == &"":
		return false
	return _declared_actions.is_empty() or _declared_actions.has(action_id)


func _can_interrupt(active: CharacterActionInstance, candidate: CharacterActionDefinition) -> bool:
	if active == null or active.definition == null or candidate == null:
		return false
	return active.definition.interruptible and candidate.priority >= active.definition.priority


func _controller_is_idle() -> bool:
	if _controller == null:
		return false
	return _controller.get_state_name() == CharacterController.STATE_IDLE and _controller.get_horizontal_speed() <= PRECONDITION_IDLE_SPEED and not _controller.is_move_to_active() and not _controller.is_dashing()


static func _movement_capabilities(cfg: CharacterMovementConfig) -> Dictionary:
	if cfg == null:
		return {}
	return {
		"can_move": cfg.can_move,
		"can_jump": cfg.can_jump,
		"can_dash": cfg.can_dash,
		"can_move_to": cfg.can_move_to,
		"can_follow": cfg.can_follow,
		"can_climb": cfg.can_climb,
	}


func _raw_steps(action_id: StringName) -> Array[Dictionary]:
	var definition := _lookup_library_action(action_id)
	if definition == null:
		return []
	return definition.steps


func _steps_for(inst: CharacterActionInstance) -> Array[Dictionary]:
	if inst.definition != null:
		return inst.definition.steps
	return []


func _step_at(inst: CharacterActionInstance, index: int) -> Dictionary:
	if inst.definition == null or index < 0 or index >= inst.definition.steps.size():
		return {}
	return inst.definition.steps[index]


func _instance_label(inst: CharacterActionInstance) -> String:
	if inst == null:
		return ""
	if inst.definition != null and inst.definition.display_name != "":
		return inst.definition.display_name
	if inst.request != null:
		return String(inst.request.action_id)
	return ""


func _resolve_number(step: Dictionary, field: String, param_field: String, params: Dictionary, fallback: float) -> float:
	if step.has(field):
		var direct: Variant = step.get(field)
		if direct is float or direct is int:
			return float(direct)
	if param_field != "" and step.has(param_field):
		var param_name := StringName(String(step.get(param_field)).strip_edges())
		if params.has(param_name):
			var value: Variant = params[param_name]
			if value is float or value is int:
				return float(value)
	return fallback


func _resolve_world_direction(step: Dictionary, params: Dictionary) -> Vector3:
	var local := Vector3(0.0, 0.0, 1.0)
	if step.has("direction"):
		var direct: Variant = step.get("direction")
		if direct is Vector3 and (direct as Vector3).is_finite():
			local = direct as Vector3
	elif step.has("direction_param"):
		var param_name := StringName(String(step.get("direction_param")).strip_edges())
		if params.has(param_name):
			var value: Variant = params[param_name]
			if value is Vector3 and (value as Vector3).is_finite():
				local = value as Vector3
	local.y = 0.0
	if local.length_squared() < 0.000001:
		return Vector3.ZERO
	local = local.normalized()
	var basis := Basis.IDENTITY
	if _controller != null:
		var rig := _controller.get_model_pivot()
		if rig != null:
			var rig_basis := rig.global_transform.basis.orthonormalized()
			basis = Basis(Vector3.UP, rig_basis.get_euler().y)
		else:
			basis = Basis(Vector3.UP, _controller.rotation.y)
	var world := basis * local
	world.y = 0.0
	if world.length_squared() < 0.000001:
		return Vector3.ZERO
	return world.normalized()


static func _string_ids(ids: Array) -> Array[String]:
	var result: Array[String] = []
	for id in ids:
		result.append(String(id))
	return result
