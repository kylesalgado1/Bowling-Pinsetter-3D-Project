extends RefCounted
## The repair of one cause, for the tests that play all of them.

const REPAIRS := {
	ComponentStore.FIELD_OBSTRUCTION: &"clear_obstruction",
	ComponentStore.FIELD_ELECTRICAL: &"replace",
	ComponentStore.FIELD_CONNECTION: &"connect",
}


## Where the fault sits (`target`), what fixes it there (`action`), and the `probe` with its
## `tool` that finds it.
static func of(code: String, variant: String) -> Dictionary:
	var found := FaultEffects.find_variant(code, variant)
	var effect: Dictionary = FaultEffects.variants(code, found.cause_id, true)[found.variant_index][0]
	var electrical: bool = effect.field == ComponentStore.FIELD_ELECTRICAL
	return {
		"target": StringName(effect.component_id),
		"action": REPAIRS.get(StringName(effect.field), &"replace" if effect.value == "broken" else &"adjust"),
		"probe": &"measure" if electrical else &"inspect",
		"tool": &"ohmmeter" if electrical else &"",
	}
