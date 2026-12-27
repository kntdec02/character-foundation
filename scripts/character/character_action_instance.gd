class_name CharacterActionInstance
extends RefCounted

## One submitted action request and its lifecycle. Stages are explicit and
## separately observable so callers can inspect intent/validation, physical
## execution, animation presentation and the observed outcome without parsing
## prose:
##   validation_result -> request validity, capability/precondition status
##   execution         -> controller command results and physical displacement
##   animation         -> procedural pose presentation/weight/cleanup
##   outcome           -> terminal state, reason, message and observed facts
##
## Lifecycle states: requested -> validated -> executing -> completing ->
## completed, or cancelled / interrupted / failed at the appropriate stage.
## A candidate that fails validation transitions requested -> failed and never
## enters execution or touches the rig/controller.

enum State { REQUESTED, VALIDATED, EXECUTING, COMPLETING, COMPLETED, CANCELLED, INTERRUPTED, FAILED }
const STATE_NAMES: Array[String] = ["requested", "validated", "executing", "completing", "completed", "cancelled", "interrupted", "failed"]

var request: CharacterActionRequest
var definition: CharacterActionDefinition
var state: State = State.REQUESTED
var validation_result: CharacterCommandResult
var normalized_parameters: Dictionary = {}
var execution: Dictionary = {}
var animation: Dictionary = {}
var outcome: Dictionary = {}
var transitions: Array[Dictionary] = []
var elapsed_seconds: float = 0.0

# Runtime bookkeeping (owned by CharacterActionRuntime while active).
var step_index: int = 0
var step_elapsed: float = 0.0
var step_active: bool = false
var step_await_mode: StringName = &"immediate"
var step_waiting: bool = false
var step_started_msec: int = 0
var pose_roles_degrees: Dictionary = {}
var pose_duration: float = 0.0
var pose_blend_in: float = 0.0
var pose_blend_out: float = 0.0
var pose_weight: float = 0.0
var pose_steps_completed: int = 0
var pose_steps_total: int = 0
var motion_owned: bool = false
var action_pose_applied: bool = false
var terminal_recorded: bool = false


func get_state_name() -> String:
	return STATE_NAMES[state]


func is_active_state() -> bool:
	return state == State.REQUESTED or state == State.VALIDATED or state == State.EXECUTING or state == State.COMPLETING


func is_terminal() -> bool:
	return state == State.COMPLETED or state == State.CANCELLED or state == State.INTERRUPTED or state == State.FAILED


func transition_to(new_state: State, reason: StringName = &"", detail: Dictionary = {}) -> void:
	state = new_state
	if validation_result == null and new_state == State.FAILED and detail.has("result"):
		var result: Variant = detail.get("result")
		if result is CharacterCommandResult:
			validation_result = result as CharacterCommandResult
	var entry := {
		"state": get_state_name(),
		"reason": String(reason),
		"elapsed_seconds": elapsed_seconds,
		"msec": Time.get_ticks_msec(),
	}
	if not detail.is_empty():
		entry["detail"] = detail.duplicate(true)
	transitions.append(entry)


func finalize_outcome(terminal_state: State, reason: StringName, message: String, context: Dictionary = {}) -> void:
	if terminal_recorded:
		return
	terminal_recorded = true
	state = terminal_state
	outcome = {
		"state": get_state_name(),
		"reason": String(reason),
		"message": message,
		"success": terminal_state == State.COMPLETED,
		"elapsed_seconds": elapsed_seconds,
		"steps_completed": int(execution.get("steps_completed", 0)),
		"steps_total": int(execution.get("steps_total", 0)),
		"displacement": Vector3.ZERO,
		"context": context.duplicate(true),
	}
	if execution.has("start_position") and execution.has("end_position"):
		outcome["displacement"] = (execution["end_position"] as Vector3) - (execution["start_position"] as Vector3)
	if execution.has("end_state"):
		outcome["controller_state"] = String(execution["end_state"])


func get_stage_summary() -> Dictionary:
	return {
		"action_id": String(request.action_id) if request != null else "",
		"state": get_state_name(),
		"validation": validation_result.to_dict() if validation_result != null else {},
		"parameters": normalized_parameters.duplicate(true),
		"execution": execution.duplicate(true),
		"animation": animation.duplicate(true),
		"outcome": outcome.duplicate(true),
	}


func to_dict() -> Dictionary:
	return {
		"request": request.to_dict() if request != null else {},
		"action_id": String(request.action_id) if request != null else "",
		"display_name": definition.display_name if definition != null else "",
		"state": get_state_name(),
		"terminal": is_terminal(),
		"validation": validation_result.to_dict() if validation_result != null else {},
		"parameters": normalized_parameters.duplicate(true),
		"execution": execution.duplicate(true),
		"animation": animation.duplicate(true),
		"outcome": outcome.duplicate(true),
		"transitions": transitions.duplicate(true),
		"elapsed_seconds": elapsed_seconds,
	}
