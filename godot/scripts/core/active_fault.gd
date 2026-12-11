class_name ActiveFault
extends RefCounted
## A fault the FaultEngine applied to the machine: the hidden truth (actual_fault, SPEC section 10).

var code: String = ""
var cause_id: String = ""
var variant_index: int = -1
## The applied root-condition changes: Array of {"component_id", "field", "value"}.
var effects: Array = []


func _init(fault_code: String = "", fault_cause_id: String = "", fault_variant: int = -1, fault_effects: Array = []) -> void:
	code = fault_code
	cause_id = fault_cause_id
	variant_index = fault_variant
	effects = fault_effects.duplicate(true)


## Component ids the effects change, in order.
func component_ids() -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for effect: Dictionary in effects:
		var id: String = str(effect.get("component_id", ""))
		if not result.has(id):
			result.append(id)
	return result


## True while at least one effect still holds on the store.
func any_effect_holds(store: ComponentStore) -> bool:
	for effect: Dictionary in effects:
		var value: Variant = store.get_field(StringName(str(effect["component_id"])), StringName(str(effect["field"])))
		if ComponentStore.values_equal(value, effect["value"]):
			return true
	return false


func to_dict() -> Dictionary:
	return {
		"cause_id": cause_id,
		"code": code,
		"effects": effects.duplicate(true),
		"variant_index": variant_index,
	}
