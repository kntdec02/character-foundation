class_name CharacterActionDefinition
extends Resource

## Data-authored, character-agnostic high-level action.
##
## An action separates intent (action_id + parameters), capability and
## precondition requirements, priority/interruption policy and a declarative
## step timeline. Controller steps request physical execution through the
## public CharacterController API; pose steps produce skeleton-frame procedural
## rotations keyed by semantic bone roles. Nothing here knows about Rosalie or
## Scout: character definitions declare which actions they support and the
## runtime maps roles/commands onto the active character.
##
## Supported step kinds:
##   controller: command = jump | dash | stop | face | move_to
##               optional direction (local planar Vector3), speed/speed_param,
##               distance/distance_param, await = immediate | dash_complete |
##               move_to_complete
##   pose:       roles = {semantic_role: Vector3 degrees in skeleton frame},
##               duration (seconds), blend_in, blend_out
##   wait:       duration (seconds)
##
## Parameter schemas: {name: {"type": "float"|"int"|"bool"|"vector3"|"string",
## "default": value, "min": ..., "max": ..., "max_length": ...}}.

const SUPPORTED_STEP_KINDS: Array[StringName] = [&"controller", &"pose", &"wait"]
const SUPPORTED_COMMANDS: Array[StringName] = [&"jump", &"dash", &"stop", &"face", &"move_to"]
const SUPPORTED_AWAIT_MODES: Array[StringName] = [&"immediate", &"dash_complete", &"move_to_complete"]
const SUPPORTED_PARAMETER_TYPES: Array[StringName] = [&"float", &"int", &"bool", &"vector3", &"string"]
const MIN_DURATION: float = 0.01
const MAX_DURATION: float = 30.0

@export_category("Identity")
@export var action_id: StringName = &""
@export var display_name: String = ""
@export var category: StringName = &"general"
@export_multiline var description: String = ""
@export var tags: Array[StringName] = []

@export_category("Policy")
## Higher priority actions win conflicts; equal priority may interrupt when
## the active action is interruptible.
@export_range(-100, 100, 1) var priority: int = 0
## Whether a newly validated action may interrupt this one.
@export var interruptible: bool = true
## Whether CancelActiveAction() may stop this action. Teleport/deactivation
## always force an interrupt regardless of this policy.
@export var cancelable: bool = true

@export_category("Requirements")
## CharacterMovementConfig capability property (for example &"can_jump",
## &"can_dash", &"can_move_to", &"can_move", &"can_follow"). Empty = none.
@export var requires_capability: StringName = &""
@export var requires_grounded: bool = false
## Requires controller state idle, near-zero horizontal speed, no MoveTo and
## no active dash.
@export var requires_idle: bool = false

@export_category("Parameters")
## name -> schema dictionary. Unknown supplied parameters are rejected.
@export var parameters: Dictionary = {}

@export_category("Execution Timeline")
@export var steps: Array[Dictionary] = []


func validate() -> CharacterCommandResult:
	if action_id == &"":
		return CharacterCommandResult.blocked(&"missing_action_id", "Action definition needs an action_id.")
	if steps.is_empty():
		return CharacterCommandResult.blocked(&"missing_steps", "Action '%s' has no execution steps." % String(action_id), {"action_id": String(action_id)})
	var parameter_result := _validate_parameter_schemas()
	if not parameter_result.is_ok():
		return parameter_result
	for i in steps.size():
		var step_result := _validate_step(steps[i], i)
		if not step_result.is_ok():
			return step_result
	return CharacterCommandResult.accepted(&"action_valid", "Action '%s' is structurally valid." % String(action_id), {
		"action_id": String(action_id),
		"steps": steps.size(),
		"parameters": parameters.size(),
		"category": String(category),
	})


func describe() -> Dictionary:
	var parameter_names: Array[String] = []
	for key in parameters:
		parameter_names.append(String(key))
	parameter_names.sort()
	return {
		"action_id": String(action_id),
		"display_name": display_name if display_name != "" else String(action_id),
		"category": String(category),
		"description": description,
		"tags": tags.duplicate(),
		"priority": priority,
		"interruptible": interruptible,
		"cancelable": cancelable,
		"requires_capability": String(requires_capability),
		"requires_grounded": requires_grounded,
		"requires_idle": requires_idle,
		"parameters": _clean_parameters().duplicate(true),
		"parameter_names": parameter_names,
		"steps": steps.size(),
	}


func sanitized_copy() -> CharacterActionDefinition:
	var copy := duplicate(true) as CharacterActionDefinition
	if copy == null:
		copy = CharacterActionDefinition.new()
	copy.action_id = StringName(String(action_id).strip_edges())
	copy.display_name = display_name.strip_edges()
	if copy.display_name == "":
		copy.display_name = String(copy.action_id)
	copy.category = StringName(String(category).strip_edges()) if String(category).strip_edges() != "" else &"general"
	copy.description = description.strip_edges()
	var cleaned_tags: Array[StringName] = []
	for tag in tags:
		var tag_text := String(tag).strip_edges()
		if tag_text != "" and not cleaned_tags.has(StringName(tag_text)):
			cleaned_tags.append(StringName(tag_text))
	copy.tags = cleaned_tags
	copy.priority = clampi(priority, -100, 100)
	copy.requires_capability = StringName(String(requires_capability).strip_edges())
	copy.parameters = _clean_parameters()
	var cleaned_steps: Array[Dictionary] = []
	for raw_step in steps:
		if raw_step is Dictionary:
			cleaned_steps.append((raw_step as Dictionary).duplicate(true))
	copy.steps = cleaned_steps
	return copy


func get_default_parameters() -> Dictionary:
	var defaults: Dictionary = {}
	for raw_key in parameters:
		var schema: Variant = parameters[raw_key]
		if not (schema is Dictionary):
			continue
		var clean_schema := _clean_parameter_schema(schema as Dictionary)
		if clean_schema.is_empty():
			continue
		var key := StringName(String(raw_key).strip_edges())
		defaults[key] = clean_schema.get("default")
	return defaults


func normalize_parameters(values: Dictionary) -> Dictionary:
	## Validates and normalizes caller parameters against the schema. Returns
	## {"result": CharacterCommandResult, "parameters": Dictionary}. Out-of-range
	## numbers are clamped deterministically and reported as CLAMPED. Unknown
	## names, wrong types and non-finite values are BLOCKED.
	var clean_schemas: Dictionary = _clean_parameters()
	if values == null:
		return {"result": CharacterCommandResult.blocked(&"invalid_parameters", "Action parameters must be a dictionary."), "parameters": {}}
	var supplied: Dictionary = {}
	for raw_key in values:
		var provided_key := StringName(String(raw_key).strip_edges())
		if not clean_schemas.has(provided_key):
			var allowed: Array[String] = []
			for key in clean_schemas:
				allowed.append(String(key))
			allowed.sort()
			return {
				"result": CharacterCommandResult.blocked(&"unknown_parameter", "Action '%s' does not accept parameter '%s'. Allowed parameters: %s." % [String(action_id), String(raw_key), ", ".join(allowed) if not allowed.is_empty() else "(none)"], {"action_id": String(action_id), "parameter": String(raw_key), "allowed": allowed}),
				"parameters": {},
			}
		supplied[provided_key] = values[raw_key]
	var normalized: Dictionary = {}
	var clamped: Array[Dictionary] = []
	for key in clean_schemas:
		var schema: Dictionary = clean_schemas[key]
		var type_name := String(schema.get("type", "float"))
		var has_value := supplied.has(key)
		var raw: Variant = supplied[key] if has_value else schema.get("default")
		match type_name:
			"float":
				if not (raw is float or raw is int) or raw is bool:
					return _parameter_type_error(String(key), "float", raw)
				var number := float(raw)
				if not is_finite(number):
					return _parameter_invalid_finite(String(key), raw)
				var limited := clampf(number, float(schema.get("min", -1000000.0)), float(schema.get("max", 1000000.0)))
				if has_value and not is_equal_approx(number, limited):
					clamped.append({"parameter": String(key), "requested": number, "applied": limited, "min": schema.get("min"), "max": schema.get("max")})
				normalized[key] = limited
			"int":
				if not (raw is int or raw is float) or raw is bool:
					return _parameter_type_error(String(key), "int", raw)
				var int_number := float(raw)
				if not is_finite(int_number):
					return _parameter_invalid_finite(String(key), raw)
				var int_limited := clampi(int(round(int_number)), int(schema.get("min", -1000000)), int(schema.get("max", 1000000)))
				if has_value and int(round(int_number)) != int_limited:
					clamped.append({"parameter": String(key), "requested": int(round(int_number)), "applied": int_limited, "min": schema.get("min"), "max": schema.get("max")})
				normalized[key] = int_limited
			"bool":
				if not (raw is bool):
					return _parameter_type_error(String(key), "bool", raw)
				normalized[key] = bool(raw)
			"vector3":
				if not (raw is Vector3):
					return _parameter_type_error(String(key), "vector3", raw)
				var vector_value := raw as Vector3
				if not vector_value.is_finite():
					return _parameter_invalid_finite(String(key), raw)
				var max_length := float(schema.get("max_length", 0.0))
				if max_length > 0.0 and vector_value.length() > max_length:
					var clamped_vector := vector_value.normalized() * max_length
					clamped.append({"parameter": String(key), "requested": vector_value, "applied": clamped_vector, "max_length": max_length})
					vector_value = clamped_vector
				normalized[key] = vector_value
			"string":
				if not (raw is String or raw is StringName):
					return _parameter_type_error(String(key), "string", raw)
				var text := String(raw).strip_edges()
				var max_chars := int(schema.get("max_length", 0))
				if max_chars > 0 and text.length() > max_chars:
					text = text.substr(0, max_chars)
					clamped.append({"parameter": String(key), "applied": text, "max_length": max_chars})
				normalized[key] = text
	var context := {"action_id": String(action_id), "parameters": normalized.duplicate(true)}
	if not clamped.is_empty():
		context["clamped"] = clamped.duplicate(true)
		return {"result": CharacterCommandResult.clamped(&"parameters_clamped", "One or more parameters were clamped to the action schema.", context), "parameters": normalized}
	context["provided"] = values.keys()
	return {"result": CharacterCommandResult.accepted(&"parameters_valid", "Action parameters are valid.", context), "parameters": normalized}


func _parameter_type_error(parameter: String, expected: String, raw: Variant) -> Dictionary:
	return {
		"result": CharacterCommandResult.blocked(&"invalid_parameter", "Parameter '%s' for action '%s' expects %s (got %s)." % [parameter, String(action_id), expected, type_string(typeof(raw))], {"action_id": String(action_id), "parameter": parameter, "expected": expected, "received_type": type_string(typeof(raw))}),
		"parameters": {},
	}


func _parameter_invalid_finite(parameter: String, raw: Variant) -> Dictionary:
	return {
		"result": CharacterCommandResult.blocked(&"invalid_parameter", "Parameter '%s' for action '%s' must be finite." % [parameter, String(action_id)], {"action_id": String(action_id), "parameter": parameter, "value": raw}),
		"parameters": {},
	}


func _clean_parameters() -> Dictionary:
	var cleaned: Dictionary = {}
	for raw_key in parameters:
		var schema: Variant = parameters[raw_key]
		if not (schema is Dictionary):
			continue
		var key_text := String(raw_key).strip_edges()
		if key_text == "":
			continue
		var clean_schema := _clean_parameter_schema(schema as Dictionary)
		if clean_schema.is_empty():
			continue
		cleaned[StringName(key_text)] = clean_schema
	return cleaned


static func _clean_parameter_schema(schema: Dictionary) -> Dictionary:
	var type_name := String(schema.get("type", "float")).strip_edges().to_lower()
	if not SUPPORTED_PARAMETER_TYPES.has(StringName(type_name)):
		return {}
	var cleaned := {"type": type_name}
	match type_name:
		"float":
			var default_value := float(schema.get("default", 0.0))
			if not is_finite(default_value):
				default_value = 0.0
			var min_value := float(schema.get("min", -1000000.0))
			var max_value := float(schema.get("max", 1000000.0))
			if not is_finite(min_value):
				min_value = -1000000.0
			if not is_finite(max_value):
				max_value = 1000000.0
			if max_value < min_value:
				var swap := min_value
				min_value = max_value
				max_value = swap
			cleaned["min"] = min_value
			cleaned["max"] = max_value
			cleaned["default"] = clampf(default_value, min_value, max_value)
		"int":
			var int_default := int(schema.get("default", 0))
			var int_min := int(schema.get("min", -1000000))
			var int_max := int(schema.get("max", 1000000))
			if int_max < int_min:
				var int_swap := int_min
				int_min = int_max
				int_max = int_swap
			cleaned["min"] = int_min
			cleaned["max"] = int_max
			cleaned["default"] = clampi(int_default, int_min, int_max)
		"bool":
			cleaned["default"] = bool(schema.get("default", false))
		"vector3":
			var vector_default: Variant = schema.get("default", Vector3.ZERO)
			if not (vector_default is Vector3) or not (vector_default as Vector3).is_finite():
				vector_default = Vector3.ZERO
			var default_vector := vector_default as Vector3
			var max_length := float(schema.get("max_length", 0.0))
			if is_finite(max_length) and max_length > 0.0:
				if default_vector.length() > max_length and default_vector.length_squared() > 0.000001:
					default_vector = default_vector.normalized() * max_length
				cleaned["max_length"] = max_length
			cleaned["default"] = default_vector
		"string":
			var text_default: Variant = schema.get("default", "")
			if not (text_default is String or text_default is StringName):
				text_default = ""
			var default_text := String(text_default).strip_edges()
			var max_chars := int(schema.get("max_length", 0))
			if max_chars > 0:
				if default_text.length() > max_chars:
					default_text = default_text.substr(0, max_chars)
				cleaned["max_length"] = max_chars
			cleaned["default"] = default_text
	return cleaned


func _validate_parameter_schemas() -> CharacterCommandResult:
	for raw_key in parameters:
		var key_text := String(raw_key).strip_edges()
		if key_text == "":
			return CharacterCommandResult.blocked(&"invalid_parameter_schema", "Action '%s' has a parameter with an empty name." % String(action_id), {"action_id": String(action_id)})
		var schema: Variant = parameters[raw_key]
		if not (schema is Dictionary):
			return CharacterCommandResult.blocked(&"invalid_parameter_schema", "Parameter '%s' of action '%s' needs a schema dictionary." % [key_text, String(action_id)], {"action_id": String(action_id), "parameter": key_text})
		var type_text := String((schema as Dictionary).get("type", "float")).strip_edges().to_lower()
		if not SUPPORTED_PARAMETER_TYPES.has(StringName(type_text)):
			return CharacterCommandResult.blocked(&"invalid_parameter_schema", "Parameter '%s' of action '%s' has unsupported type '%s'." % [key_text, String(action_id), type_text], {"action_id": String(action_id), "parameter": key_text, "type": type_text})
		if type_text in ["float", "int"]:
			var min_value := float((schema as Dictionary).get("min", -1000000.0))
			var max_value := float((schema as Dictionary).get("max", 1000000.0))
			if not is_finite(min_value) or not is_finite(max_value) or max_value < min_value:
				return CharacterCommandResult.blocked(&"invalid_parameter_schema", "Parameter '%s' of action '%s' has an invalid min/max range." % [key_text, String(action_id)], {"action_id": String(action_id), "parameter": key_text})
	return CharacterCommandResult.accepted(&"parameter_schemas_valid", "Parameter schemas are valid.")


func _validate_step(step: Dictionary, index: int) -> CharacterCommandResult:
	var kind := StringName(String(step.get("kind", "")).strip_edges())
	if kind == &"":
		return CharacterCommandResult.blocked(&"invalid_step", "Action '%s' step %d has no kind." % [String(action_id), index], {"action_id": String(action_id), "step": index})
	if not SUPPORTED_STEP_KINDS.has(kind):
		return CharacterCommandResult.blocked(&"invalid_step_kind", "Action '%s' step %d uses unsupported kind '%s'." % [String(action_id), index, String(kind)], {"action_id": String(action_id), "step": index, "kind": String(kind)})
	match kind:
		&"controller":
			var command := StringName(String(step.get("command", "")).strip_edges())
			if not SUPPORTED_COMMANDS.has(command):
				return CharacterCommandResult.blocked(&"invalid_step_command", "Action '%s' step %d uses unsupported controller command '%s'." % [String(action_id), index, String(command)], {"action_id": String(action_id), "step": index, "command": String(command)})
			var await_mode := StringName(String(step.get("await", "immediate")).strip_edges())
			if not SUPPORTED_AWAIT_MODES.has(await_mode):
				return CharacterCommandResult.blocked(&"invalid_await_mode", "Action '%s' step %d uses unsupported await mode '%s'." % [String(action_id), index, String(await_mode)], {"action_id": String(action_id), "step": index, "await": String(await_mode)})
			if command == &"move_to" and await_mode != &"move_to_complete":
				return CharacterCommandResult.blocked(&"invalid_await_mode", "Action '%s' step %d move_to requires await 'move_to_complete'." % [String(action_id), index], {"action_id": String(action_id), "step": index})
			if command == &"dash" and await_mode != &"immediate" and await_mode != &"dash_complete":
				return CharacterCommandResult.blocked(&"invalid_await_mode", "Action '%s' step %d dash supports await 'immediate' or 'dash_complete'." % [String(action_id), index], {"action_id": String(action_id), "step": index})
			if await_mode == &"dash_complete" and command != &"dash":
				return CharacterCommandResult.blocked(&"invalid_await_mode", "Action '%s' step %d await 'dash_complete' is only valid for dash." % [String(action_id), index], {"action_id": String(action_id), "step": index})
			if await_mode == &"move_to_complete" and command != &"move_to":
				return CharacterCommandResult.blocked(&"invalid_await_mode", "Action '%s' step %d await 'move_to_complete' is only valid for move_to." % [String(action_id), index], {"action_id": String(action_id), "step": index})
		&"pose":
			var roles: Variant = step.get("roles", {})
			if not (roles is Dictionary) or (roles as Dictionary).is_empty():
				return CharacterCommandResult.blocked(&"invalid_step_pose", "Action '%s' step %d pose needs a non-empty roles dictionary." % [String(action_id), index], {"action_id": String(action_id), "step": index})
			for role_key in roles:
				var rotation: Variant = (roles as Dictionary)[role_key]
				if not (rotation is Vector3) or not (rotation as Vector3).is_finite():
					return CharacterCommandResult.blocked(&"invalid_step_pose", "Action '%s' step %d role '%s' needs a finite Vector3 of degrees." % [String(action_id), index, String(role_key)], {"action_id": String(action_id), "step": index, "role": String(role_key)})
			var duration_value := float(step.get("duration", -1.0))
			if not is_finite(duration_value) or duration_value < 0.0:
				return CharacterCommandResult.blocked(&"invalid_step_duration", "Action '%s' step %d pose needs a finite non-negative duration." % [String(action_id), index], {"action_id": String(action_id), "step": index})
			if duration_value > 0.0 and (duration_value < MIN_DURATION or duration_value > MAX_DURATION):
				return CharacterCommandResult.blocked(&"invalid_step_duration", "Action '%s' step %d duration must be between %.2f and %.0f seconds." % [String(action_id), index, MIN_DURATION, MAX_DURATION], {"action_id": String(action_id), "step": index})
			for blend_key in ["blend_in", "blend_out"]:
				var blend := float(step.get(blend_key, 0.0))
				if not is_finite(blend) or blend < 0.0 or blend > MAX_DURATION:
					return CharacterCommandResult.blocked(&"invalid_step_blend", "Action '%s' step %d %s must be a finite non-negative duration." % [String(action_id), index, blend_key], {"action_id": String(action_id), "step": index})
		&"wait":
			var wait_duration := float(step.get("duration", -1.0))
			if not is_finite(wait_duration) or wait_duration < MIN_DURATION or wait_duration > MAX_DURATION:
				return CharacterCommandResult.blocked(&"invalid_step_duration", "Action '%s' step %d wait needs a duration between %.2f and %.0f seconds." % [String(action_id), index, MIN_DURATION, MAX_DURATION], {"action_id": String(action_id), "step": index})
	return CharacterCommandResult.accepted(&"step_valid", "Step is valid.")
