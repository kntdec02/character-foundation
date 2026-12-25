class_name CharacterCommandResult
extends RefCounted

## Outcome of a character/public API request.
## ACCEPTED  - applied exactly as requested.
## CLAMPED   - applied after a documented, deterministic clamp.
## BLOCKED   - rejected; reason explains why; caller state is unchanged.
## UNSUPPORTED - valid request for a feature this character does not implement/enable.

enum Status { ACCEPTED, CLAMPED, BLOCKED, UNSUPPORTED }

var status: Status = Status.ACCEPTED
var reason: StringName = &"ok"
var message: String = ""
## Small structured facts about the result (applied values, limits, ids).
var context: Dictionary = {}


static func accepted(p_reason: StringName = &"ok", p_message: String = "", p_context: Dictionary = {}) -> CharacterCommandResult:
	var result := CharacterCommandResult.new()
	result.status = Status.ACCEPTED
	result.reason = p_reason
	result.message = p_message
	result.context = p_context
	return result


static func clamped(p_reason: StringName, p_message: String = "", p_context: Dictionary = {}) -> CharacterCommandResult:
	var result := CharacterCommandResult.new()
	result.status = Status.CLAMPED
	result.reason = p_reason
	result.message = p_message
	result.context = p_context
	return result


static func blocked(p_reason: StringName, p_message: String = "", p_context: Dictionary = {}) -> CharacterCommandResult:
	var result := CharacterCommandResult.new()
	result.status = Status.BLOCKED
	result.reason = p_reason
	result.message = p_message
	result.context = p_context
	return result


static func unsupported(p_reason: StringName, p_message: String = "", p_context: Dictionary = {}) -> CharacterCommandResult:
	var result := CharacterCommandResult.new()
	result.status = Status.UNSUPPORTED
	result.reason = p_reason
	result.message = p_message
	result.context = p_context
	return result


func is_ok() -> bool:
	return status == Status.ACCEPTED or status == Status.CLAMPED


func is_exact() -> bool:
	return status == Status.ACCEPTED


func status_name() -> String:
	return Status.keys()[status].to_lower()


func to_dict() -> Dictionary:
	return {
		"status": status_name(),
		"reason": String(reason),
		"message": message,
		"context": context.duplicate(true),
	}


func _to_string() -> String:
	return "%s(%s)%s" % [status_name(), String(reason), ": " + message if message != "" else ""]
