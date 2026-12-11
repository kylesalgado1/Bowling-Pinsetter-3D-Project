class_name FaultEffects
extends RefCounted
## Cause -> root-condition table: what a documented cause physically changes on the machine.
##
## FaultEngine applies one variant of one cause (a list of {component_id, field, value} root
## condition changes). SensorModel then derives the switch readings and DiagnosticEngine derives
## the code, so a cause never sets a reading or a code directly.
##
## A code is "modelled" only when every one of its registry causes has effects here. Supported
## codes (generate -> diagnose -> repair -> verify -> recover under test): J1 only.
## The table lives in code for now (consumed only by the core); it is shaped so it can move to
## data/ later.

## code -> cause_id -> {"source": citation, "manual_item": int, "variants": [[effect, ...], ...]}
const TABLE: Dictionary = {
	"J1": {
		# p.6-12 J1 item 1: "a pin, broken part or tool" stuck in the table prevents rotation of the
		# swing shafts. One variant per object the manual names.
		"foreign_object": {
			"manual_item": 1,
			"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
			"variants": [
				[{"component_id": "table.swing_shaft", "field": "obstruction", "value": "pin"}],
				[{"component_id": "table.swing_shaft", "field": "obstruction", "value": "broken_part"}],
				[{"component_id": "table.swing_shaft", "field": "obstruction", "value": "tool"}],
			],
		},
		# p.6-12 J1 item 2: the TS1 jam mechanism is out of adjustment.
		"ts1_adjust": {
			"manual_item": 2,
			"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
			"variants": [
				[{"component_id": "table.ts1_mechanism", "field": "mechanical_condition", "value": "out_of_adjustment"}],
			],
		},
		# p.6-12 J1 item 3: "the switch or its wiring" to the Nexgen Controller is shorted.
		"ts1_short": {
			"manual_item": 3,
			"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
			"variants": [
				[{"component_id": "table.switch_ts1", "field": "electrical_condition", "value": "shorted"}],
				[{"component_id": "wiring.switch_ts1", "field": "electrical_condition", "value": "shorted"}],
			],
		},
	},
}


## A deep copy of the table in the shape FaultEngine consumes: code -> cause_id -> variants
## (Array of Array of effect Dictionaries).
static func table() -> Dictionary:
	var result: Dictionary = {}
	for code: String in TABLE:
		var causes: Dictionary = {}
		var source_causes: Dictionary = TABLE[code]
		for cause_id: String in source_causes:
			var cause: Dictionary = source_causes[cause_id]
			causes[cause_id] = (cause["variants"] as Array).duplicate(true)
		result[code] = causes
	return result


static func has_code(code: String) -> bool:
	return TABLE.has(code)


## True when every cause of the registry entry has effects (an entry with no causes is not).
static func is_modelled(code: String, entry: Dictionary) -> bool:
	return is_modelled_in(table(), code, entry)


## is_modelled against an explicit effects table (FaultEngine accepts injected tables).
static func is_modelled_in(effects: Dictionary, code: String, entry: Dictionary) -> bool:
	if not effects.has(code):
		return false
	var causes: Variant = entry.get("causes")
	if not (causes is Array) or (causes as Array).is_empty():
		return false
	var modelled: Dictionary = effects[code]
	for cause: Variant in causes:
		if not (cause is Dictionary):
			return false
		var cause_id: String = str((cause as Dictionary).get("cause_id", ""))
		var variants: Variant = modelled.get(cause_id)
		if not (variants is Array) or (variants as Array).is_empty():
			return false
	return true


## The variants of one cause (deep copy), or [] when unknown.
static func variants(code: String, cause_id: String) -> Array:
	if not TABLE.has(code):
		return []
	var causes: Dictionary = TABLE[code]
	if not causes.has(cause_id):
		return []
	var cause: Dictionary = causes[cause_id]
	return (cause["variants"] as Array).duplicate(true)


## Cause ids with effects for `code`, in table order.
static func cause_ids(code: String) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	if TABLE.has(code):
		var causes: Dictionary = TABLE[code]
		for cause_id: String in causes:
			result.append(cause_id)
	return result


## The citation of a cause's effects, or {} when unknown.
static func source_of(code: String, cause_id: String) -> Dictionary:
	if not TABLE.has(code):
		return {}
	var causes: Dictionary = TABLE[code]
	if not causes.has(cause_id):
		return {}
	var cause: Dictionary = causes[cause_id]
	return (cause["source"] as Dictionary).duplicate(true)


## Codes with effects, sorted.
static func supported_codes() -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for code: String in TABLE:
		result.append(code)
	result.sort()
	return result


## Every component id named by an effect, sorted (for data-integrity tests).
static func all_component_ids() -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for code: String in TABLE:
		for id: String in component_ids_in(table(), code):
			if not result.has(id):
				result.append(id)
	result.sort()
	return result


## Component ids named by any variant of any cause of `code` in `effects`, sorted.
static func component_ids_in(effects: Dictionary, code: String) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	if not effects.has(code):
		return result
	var causes: Dictionary = effects[code]
	for cause_id: Variant in causes:
		for variant: Variant in causes[cause_id]:
			for effect: Variant in variant:
				var id: String = str((effect as Dictionary).get("component_id", ""))
				if not result.has(id):
					result.append(id)
	result.sort()
	return result
