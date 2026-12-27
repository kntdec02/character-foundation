class_name CharacterActionLibrary
extends Resource

## Reusable, data-authored collection of high-level CharacterActionDefinition
## resources. A character definition references a library and declares which
## action ids it supports; the Action SDK runtime resolves requests through
## that declaration instead of hard-coding character-specific actions.

@export var library_id: StringName = &"universal_actions"
@export var display_name: String = "Universal Actions"
@export var actions: Array[CharacterActionDefinition] = []


func get_action(action_id: StringName) -> CharacterActionDefinition:
	for action in actions:
		if action != null and action.action_id == action_id:
			return action
	return null


func has_action(action_id: StringName) -> bool:
	return get_action(action_id) != null


func get_action_ids() -> Array[StringName]:
	var ids: Array[StringName] = []
	for action in actions:
		if action != null and action.action_id != &"" and not ids.has(action.action_id):
			ids.append(action.action_id)
	return ids


func validate() -> CharacterCommandResult:
	if library_id == &"":
		return CharacterCommandResult.blocked(&"missing_library_id", "Action library needs a library_id.")
	if actions.is_empty():
		return CharacterCommandResult.blocked(&"empty_action_library", "Action library '%s' has no actions." % String(library_id), {"library_id": String(library_id)})
	var seen: Dictionary = {}
	for i in actions.size():
		var action := actions[i]
		if action == null:
			return CharacterCommandResult.blocked(&"null_action", "Action library '%s' entry %d is null." % [String(library_id), i], {"library_id": String(library_id), "index": i})
		var action_result := action.validate()
		if not action_result.is_ok():
			return action_result
		if seen.has(action.action_id):
			return CharacterCommandResult.blocked(&"duplicate_action_id", "Action library '%s' declares '%s' more than once." % [String(library_id), String(action.action_id)], {"library_id": String(library_id), "action_id": String(action.action_id)})
		seen[action.action_id] = true
	return CharacterCommandResult.accepted(&"action_library_valid", "Action library '%s' is valid." % String(library_id), {"library_id": String(library_id), "actions": actions.size(), "action_ids": get_action_ids()})


func describe() -> Dictionary:
	var entries: Array[Dictionary] = []
	for action in actions:
		if action != null:
			entries.append(action.describe())
	return {
		"library_id": String(library_id),
		"display_name": display_name,
		"actions": entries,
		"action_ids": get_action_ids(),
	}


func sanitized_copy() -> CharacterActionLibrary:
	var copy := duplicate(false) as CharacterActionLibrary
	if copy == null:
		copy = CharacterActionLibrary.new()
	copy.library_id = StringName(String(library_id).strip_edges())
	copy.display_name = display_name.strip_edges()
	if copy.display_name == "":
		copy.display_name = "Action Library"
	var copied_actions: Array[CharacterActionDefinition] = []
	for action in actions:
		if action == null:
			continue
		copied_actions.append(action.sanitized_copy())
	copy.actions = copied_actions
	return copy
