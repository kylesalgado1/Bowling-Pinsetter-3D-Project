class_name InteractionResult
extends RefCounted
## RepairValidator's answer to one component interaction (docs/EVENTS.md interaction_result).

var component_id: StringName = &""
var interaction: StringName = &""
var allowed: bool = false
## Human-readable reason, with the manual citation when the rule is documented.
var reason: String = ""
## Machine-readable reason id (e.g. &"not_isolated", &"wrong_tool", &"ok").
var reason_id: StringName = &""
var procedure_id: StringName = &""
var step_id: StringName = &""
## True when the step's validation predicate held after the interaction.
var validated: bool = false
## Optional gameplay feedback, separate from the repair outcome and the controller state.
var safety_note: String = ""
## Fields the player observed (inspect/measure only): {field: value}.
var observed: Dictionary = {}


func to_dict() -> Dictionary:
	return {
		"allowed": allowed,
		"component_id": String(component_id),
		"interaction": String(interaction),
		"observed": observed.duplicate(true),
		"procedure_id": String(procedure_id),
		"reason": reason,
		"reason_id": String(reason_id),
		"step_id": String(step_id),
		"validated": validated,
	}
