class_name CharacterActionRequest
extends RefCounted

## A caller's intent to perform one high-level action with optional
## parameters. Pure data: validation and execution happen in the runtime.

var action_id: StringName = &""
var parameters: Dictionary = {}
## Free-form origin tag for diagnostics/UI (for example &"ui", &"ai", &"api").
var requested_by: StringName = &"api"
## Assigned by the runtime when submitted (0 before submission or for custom requests).
var request_id: int = 0


static func make(p_action_id: StringName, p_parameters: Dictionary = {}, p_requested_by: StringName = &"api") -> CharacterActionRequest:
	var request := CharacterActionRequest.new()
	request.action_id = p_action_id
	request.parameters = p_parameters.duplicate(true) if p_parameters != null else {}
	request.requested_by = p_requested_by
	return request


func to_dict() -> Dictionary:
	return {
		"request_id": request_id,
		"action_id": String(action_id),
		"parameters": parameters.duplicate(true),
		"requested_by": String(requested_by),
	}
