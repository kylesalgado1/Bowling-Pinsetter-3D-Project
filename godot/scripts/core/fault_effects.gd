class_name FaultEffects
extends RefCounted
## Cause -> root-condition table: what a documented cause physically changes on the machine.
##
## FaultEngine applies one variant of one cause (a list of {component_id, field, value} root
## condition changes). SensorModel then derives the switch readings and the driven parts' states,
## ControllerMonitors / AcceleratorLink derive the timer and overload inputs of the controller, and
## DiagnosticEngine derives the code, so a cause never sets a reading or a code directly.
##
## The registry retains all possible causes for diagnosis. Draw only variants
## backed by a playable physical effect and a registered repair procedure.
## The five multi-cause families below are combined with the playable
## preconditions in data/repair_procedures for the additional cycle cases.
##
## There are two pools. A random fault draws from the first one: every cause of the
## five families and one cause of each additional code. The practice pool holds all
## causes with a repair. Mechanic Training lets the player pick one of those by name.
## The practice pool starts with the draw pool in the same order, so an index means
## the same variant in both and a new practice cause never shifts a seeded draw.
##
## Every variant has a variant_id, unique within its code, so a variant can be named
## (force_variant / inject_variant on LaneSimulation, e.g. "EJ"/"pin_at_top_bracket"). The event
## log still records the variant_index. variant_notes carry each variant's provenance tag
## ("manual", "field_experience", "inferred", "gameplay_assumption") and, where Kyle gave one, a
## location hint for the scenes. The full source-tagged fact sheets of EL, EJ and BA are in
## data/documentation/fault_facts.json (docs/adr/0005).

const KYLE_NOTE: String = "supplied by Kyle 2026-12-11"

## code -> cause_id -> {"source": citation, "manual_item": int, "variants": [[effect, ...], ...],
## "variant_ids": [String, ...], "variant_notes": [{"source_tag": String, ...}, ...]}
const DIRECT_FAULTS: Dictionary = {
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
			"variant_ids": ["pin_in_table", "broken_part_in_table", "tool_in_table"],
			"variant_notes": [{"source_tag": "manual"}, {"source_tag": "manual"}, {"source_tag": "manual"}],
		},
		# p.6-12 J1 item 2: the TS1 jam mechanism is out of adjustment.
		"ts1_adjust": {
			"manual_item": 2,
			"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
			"variants": [
				[{"component_id": "table.ts1_mechanism", "field": "mechanical_condition", "value": "out_of_adjustment"}],
			],
			"variant_ids": ["ts1_mechanism_out_of_adjustment"],
			"variant_notes": [{"source_tag": "manual"}],
		},
		# p.6-12 J1 item 3: "the switch or its wiring" to the Nexgen Controller is shorted.
		"ts1_short": {
			"manual_item": 3,
			"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
			"variants": [
				[{"component_id": "table.switch_ts1", "field": "electrical_condition", "value": "shorted"}],
				[{"component_id": "wiring.switch_ts1", "field": "electrical_condition", "value": "shorted"}],
			],
			"variant_ids": ["ts1_switch_shorted", "ts1_wiring_shorted"],
			"variant_notes": [{"source_tag": "manual"}, {"source_tag": "manual"}],
		},
	},
	# J2 (p.6-12): "JAM SWITCH TS2 (TOWER) - This switch is made when the table is prevented from
	# raising to its home position." Every effect below is on a component the registry cause lists.
	"J2": {
		# p.6-12 J2 item 1: "A pin, broken part or tool is wedged between the table and
		# distributor." One variant per object the manual names. The obstruction is put on
		# table.assembly, not distributor.assembly: TS2 watches the table rising home, and the table
		# is what the object stops (gameplay_assumption: which of the two listed components carries
		# the obstruction). No J1 effect touches table.assembly, so J1 and J2 stay independent.
		"wedged_object": {
			"manual_item": 1,
			"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
			"variants": [
				[{"component_id": "table.assembly", "field": "obstruction", "value": "pin"}],
				[{"component_id": "table.assembly", "field": "obstruction", "value": "broken_part"}],
				[{"component_id": "table.assembly", "field": "obstruction", "value": "tool"}],
			],
			"variant_ids": ["pin_wedged", "broken_part_wedged", "tool_wedged"],
			"variant_notes": [{"source_tag": "manual"}, {"source_tag": "manual"}, {"source_tag": "manual"}],
		},
		# p.6-12 J2 item 2: "The table height adjustment is wrong allowing the table to be pulled up
		# against the distributor. Check the Angle "1" & "2" adjustment of the table and the table
		# height in the raised position adjustments." One variant per adjustment the item names;
		# that any single one of them being wrong produces J2 is a gameplay_assumption (the item
		# states the height adjustment as the cause and the angles as what to check).
		"table_height": {
			"manual_item": 2,
			"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
			"variants": [
				[{"component_id": "table.height_adjustment", "field": "mechanical_condition", "value": "out_of_adjustment"}],
				[{"component_id": "table.angle_adjustment.01", "field": "mechanical_condition", "value": "out_of_adjustment"}],
				[{"component_id": "table.angle_adjustment.02", "field": "mechanical_condition", "value": "out_of_adjustment"}],
			],
			"variant_ids": ["table_height_wrong", "angle_1_wrong", "angle_2_wrong"],
			"variant_notes": [{"source_tag": "manual"}, {"source_tag": "gameplay_assumption"}, {"source_tag": "gameplay_assumption"}],
		},
		# p.6-12 J2 item 3: "Check the TS2 adjustment to make sure the spring tension is adjusted
		# properly." The tension is a property of the spring (tower.ts2_spring), not of the switch.
		"ts2_spring": {
			"manual_item": 3,
			"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
			"variants": [
				[{"component_id": "tower.ts2_spring", "field": "mechanical_condition", "value": "out_of_adjustment"}],
			],
			"variant_ids": ["ts2_spring_tension_wrong"],
			"variant_notes": [{"source_tag": "manual"}],
		},
		# p.6-12 J2 item 4: "The wiring to the Nexgen Controller is possibly shorted." Only the
		# wiring is named (unlike J1 item 3, the switch itself is not), so there is one variant.
		"wiring": {
			"manual_item": 4,
			"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
			"variants": [
				[{"component_id": "wiring.switch_ts2", "field": "electrical_condition", "value": "shorted"}],
			],
			"variant_ids": ["ts2_wiring_shorted"],
			"variant_notes": [{"source_tag": "manual"}],
		},
	},
	# EL (p.6-12): "PIN COUNT - Pin count switch closed continuously"; Table 6-1 (p.6-5): "Pin
	# Count Switch Shorted for 5 Seconds". Each cause makes the pin count switch read closed
	# (SensorModel); ControllerMonitors raises EL after 5.0 s of continuous closure.
	"EL": {
		# p.6-12 EL item 1: "Pin jam at the Shark assembly pin guides." Kyle (field_experience):
		# jammed pins hold the white stick (shark solenoid linkage) up, which keeps the shark switch
		# closed; that variant (appended 2026-12-11, Kyle approved) puts the pins on the registry
		# component shark.solenoid_linkage (OSM 7-5, parts 28J). That the shark switch is the pin
		# count switch "SS" and that the linkage actuates it is inferred (Kyle); the manual's SS is
		# the Pincount Switch (GS-X OM p.44).
		"shark_jam": {
			"manual_item": 1,
			"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
			"variants": [
				[{"component_id": "shark.pin_guide", "field": "obstruction", "value": "pin"}],
				[{"component_id": "shark.solenoid_linkage", "field": "obstruction", "value": "pin"}],
			],
			"variant_ids": ["pin_jam_at_shark_guides", "pins_hold_solenoid_linkage"],
			"variant_notes": [
				{"source_tag": "manual", "location": "shark_pin_guides", "visual": "shark_solenoid_linkage_held_up", "visual_source_tag": "field_experience"},
				{"source_tag": "field_experience", "location": "shark_solenoid_linkage", "visual": "shark_solenoid_linkage_held_up"},
			],
		},
		# p.6-12 EL item 2: "Switch is stuck in the closed position." "Stuck" is the domain value
		# "binding" (gameplay_assumption, docs/adr/0004 domains).
		"switch_stuck": {
			"manual_item": 2,
			"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
			"variants": [
				[{"component_id": "shark.pin_count_switch", "field": "mechanical_condition", "value": "binding"}],
			],
			"variant_ids": ["pin_count_switch_stuck_closed"],
			"variant_notes": [{"source_tag": "manual"}],
		},
		# p.6-12 EL item 3: "The wiring between the Nexgen Controller and the switch is shorted."
		"wiring": {
			"manual_item": 3,
			"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
			"variants": [
				[{"component_id": "wiring.pin_count_switch", "field": "electrical_condition", "value": "shorted"}],
			],
			"variant_ids": ["pin_count_wiring_shorted"],
			"variant_notes": [{"source_tag": "manual"}],
		},
		# p.6-12 EL item 4: "The Nexgen Controller CPU PCB is defective." How a defective board
		# makes the pin count input read closed is not stated: modelled as a short on the board that
		# holds the input made (gameplay_assumption / inferred), found by measuring the board.
		"cpu": {
			"manual_item": 4,
			"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
			"variants": [
				[{"component_id": "nexgen.cpu_pcb", "field": "electrical_condition", "value": "shorted"}],
			],
			"variant_ids": ["cpu_pcb_defective"],
			"variant_notes": [{"source_tag": "gameplay_assumption"}],
		},
	},
	# EJ (p.6-12): "ELEVATOR JAM - Elevator shovels not rotating properly. "EC" switch on elevator
	# not being pulsed by a pin shovel at least once every 6 seconds." Each cause stops the elevator
	# turning (SensorModel derives elevator.assembly operational_status), so reported EC pulses are
	# ignored and ControllerMonitors raises EJ after 6.0 s without a pulse while the distributor
	# motor runs.
	"EJ": {
		# p.6-12 EJ item 1: "Elevator pin shovel flipped and wedged in the elevator." The wedged
		# shovel is the domain value "binding" on the shovels (gameplay_assumption); it differs in
		# field from pin_caught's top-bracket variant, so an inspection tells them apart.
		"shovel_wedged": {
			"manual_item": 1,
			"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
			"variants": [
				[{"component_id": "elevator.shovel", "field": "mechanical_condition", "value": "binding"}],
			],
			"variant_ids": ["flipped_shovel"],
			"variant_notes": [{"source_tag": "manual"}],
		},
		# p.6-12 EJ item 2: "Pin caught in the elevator preventing rotation of the shovels." Kyle
		# (field_experience) names the two places: jammed at the bottom of the elevator, or stuck at
		# the top against the gray metal bracket with the green circle sticker. Bottom ->
		# elevator.assembly (gameplay_assumption); top -> elevator.top_bracket (registry component
		# added 2026-12-11 with Kyle's approval, status field_experience).
		"pin_caught": {
			"manual_item": 2,
			"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
			"variants": [
				[{"component_id": "elevator.top_bracket", "field": "obstruction", "value": "pin"}],
				[{"component_id": "elevator.assembly", "field": "obstruction", "value": "pin"}],
			],
			"variant_ids": ["pin_at_top_bracket", "pin_at_bottom"],
			"variant_notes": [
				{"source_tag": "field_experience", "location": "elevator_top_bracket", "visual": "highlight the gray metal bracket with the green circle sticker at the top of the elevator"},
				{"source_tag": "field_experience", "location": "elevator_bottom"},
			],
		},
		# p.6-12 EJ item 3: "Transport drive has a bind which prevents the rear distributor shaft
		# from rotating elevator fast enough to keep pulsing "EC" switch."
		"transport_bind": {
			"manual_item": 3,
			"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
			"variants": [
				[{"component_id": "distributor.transport_drive", "field": "mechanical_condition", "value": "binding"}],
			],
			"variant_ids": ["transport_bind"],
			"variant_notes": [{"source_tag": "manual"}],
		},
		# p.6-12 EJ item 4: "Distributor motor defective." How the defect shows is not stated: an
		# open winding (found by measuring) or a broken motor (found by inspecting), both
		# gameplay_assumption.
		"distributor_motor": {
			"manual_item": 4,
			"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
			"variants": [
				[{"component_id": "distributor.motor", "field": "electrical_condition", "value": "open_circuit"}],
				[{"component_id": "distributor.motor", "field": "mechanical_condition", "value": "broken"}],
			],
			"variant_ids": ["distributor_motor_open_circuit", "distributor_motor_broken"],
			"variant_notes": [{"source_tag": "gameplay_assumption"}, {"source_tag": "gameplay_assumption"}],
		},
		# p.6-12 EJ item 5: "Belt drive from the motor to the distributor shafts is too loose."
		"belt_loose": {
			"manual_item": 5,
			"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
			"variants": [
				[{"component_id": "distributor.motor_belt", "field": "mechanical_condition", "value": "loose"}],
			],
			"variant_ids": ["belt_loose"],
			"variant_notes": [{"source_tag": "manual"}],
		},
	},
	# BA (p.6-12, Nexgen only): "BALL ACCELERATOR - Thermal protection activated or accelerator
	# cable not connected." The pair stops when thermal protection trips
	# or the AS lead loses continuity. A blockage starts cold in normal play.
	"BA": {
		# p.6-12 BA item 1: "Ball or pin stuck in accelerator, clear obstruction." One variant per
		# object the manual names. Kyle (field_experience): a pin can trap a ball and
		# overheat the accelerator. Downstream ball jams have no controller code.
		"stuck_object": {
			"manual_item": 1,
			"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
			"variants": [
				[{"component_id": "ball_accelerator.assembly", "field": "obstruction", "value": "ball"}],
				[{"component_id": "ball_accelerator.assembly", "field": "obstruction", "value": "pin"}],
			],
			"variant_ids": ["ball_in_accelerator", "pin_in_accelerator"],
			"variant_notes": [{"source_tag": "manual"}, {"source_tag": "manual"}],
		},
		# p.6-12 BA item 2: "Accelerator (AS) cable broken or disconnected. Check accelerator cable."
		# One variant per failure the item names.
		"as_cable": {
			"manual_item": 2,
			"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
			"variants": [
				[{"component_id": "ball_accelerator.as_cable", "field": "connection_status", "value": "disconnected"}],
				[{"component_id": "ball_accelerator.as_cable", "field": "electrical_condition", "value": "open_circuit"}],
			],
			"variant_ids": ["as_cable_disconnected", "as_cable_broken"],
			"variant_notes": [{"source_tag": "manual"}, {"source_tag": "manual"}],
		},
	},
}


## The product profile is immutable after first use. Resolve it lazily so tests
## and packaged builds have their data roots mounted before reading JSON.
static var _profiles: Dictionary = {}
static var _practice: Dictionary = {}


static func _all(practice: bool = false) -> Dictionary:
	if practice:
		if _practice.is_empty():
			_practice = DIRECT_FAULTS.duplicate(true)
			_practice.merge(NexgenCycle.profiles(CoreData.load_from(CoreData.default_root()), true))
		return _practice
	if _profiles.is_empty():
		_profiles = DIRECT_FAULTS.duplicate(true)
		_profiles.merge(NexgenCycle.profiles(CoreData.load_from(CoreData.default_root())))
	return _profiles


## A deep copy of the table in the shape FaultEngine consumes: code -> cause_id -> variants
## (Array of Array of effect Dictionaries).
static func table(practice: bool = false) -> Dictionary:
	var result: Dictionary = {}
	var source: Dictionary = _all(practice)
	for code: String in source:
		var causes: Dictionary = {}
		var source_causes: Dictionary = source[code]
		for cause_id: String in source_causes:
			var cause: Dictionary = source_causes[cause_id]
			causes[cause_id] = (cause["variants"] as Array).duplicate(true)
		result[code] = causes
	return result


static func has_code(code: String) -> bool:
	return _all().has(code)


## True when the playable subset of this entry is backed by effects.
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
	var count: int = 0
	for cause: Dictionary in causes:
		var cause_id: String = str(cause.get("cause_id", ""))
		if not modelled.has(cause_id):
			if cause.has("repair_procedure_id") and not practice_only(code, cause_id):
				return false
			continue
		var variants: Variant = modelled[cause_id]
		if not (variants is Array) or (variants as Array).is_empty():
			return false
		count += 1
	return count > 0 and count == modelled.size()


## A cause the player can pick, which a random fault never draws.
static func practice_only(code: String, cause_id: String) -> bool:
	return _cause(code, cause_id).is_empty() and not _cause(code, cause_id, true).is_empty()


## The variants of one cause (deep copy), or [] when unknown.
static func variants(code: String, cause_id: String, practice: bool = false) -> Array:
	var cause: Dictionary = _cause(code, cause_id, practice)
	if cause.is_empty():
		return []
	return (cause["variants"] as Array).duplicate(true)


## The variant ids of one cause, in variant order, or [] when unknown.
static func variant_ids(code: String, cause_id: String, practice: bool = false) -> PackedStringArray:
	var cause: Dictionary = _cause(code, cause_id, practice)
	if cause.is_empty():
		return PackedStringArray()
	return PackedStringArray(cause.get("variant_ids", []))


## The id of one variant, or "" when unknown. Names and finds the variants of both pools.
static func variant_id(code: String, cause_id: String, variant_index: int) -> String:
	var ids: PackedStringArray = variant_ids(code, cause_id, true)
	if variant_index < 0 or variant_index >= ids.size():
		return ""
	return ids[variant_index]


## The notes of one variant ({"source_tag", optional "location", "visual"}), or {} when unknown.
static func variant_note(code: String, cause_id: String, variant_index: int) -> Dictionary:
	var cause: Dictionary = _cause(code, cause_id, true)
	if cause.is_empty():
		return {}
	var notes: Array = cause.get("variant_notes", [])
	if variant_index < 0 or variant_index >= notes.size():
		return {}
	return (notes[variant_index] as Dictionary).duplicate(true)


## {"cause_id", "variant_index"} of a named variant of `code`, or {} when no variant has that id.
static func find_variant(code: String, wanted_id: String) -> Dictionary:
	if not _all(true).has(code):
		return {}
	var causes: Dictionary = _all(true)[code]
	for cause_id: String in causes:
		var ids: PackedStringArray = variant_ids(code, cause_id, true)
		var index: int = ids.find(wanted_id)
		if index >= 0:
			return {"cause_id": cause_id, "variant_index": index}
	return {}


## Every variant id of `code`, in table order.
static func all_variant_ids(code: String, practice: bool = false) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for cause_id: String in cause_ids(code, practice):
		result.append_array(variant_ids(code, cause_id, practice))
	return result


## Cause ids with effects for `code`, in table order.
static func cause_ids(code: String, practice: bool = false) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	if _all(practice).has(code):
		var causes: Dictionary = _all(practice)[code]
		for cause_id: String in causes:
			result.append(cause_id)
	return result


## The citation of a cause's effects, or {} when unknown.
static func source_of(code: String, cause_id: String) -> Dictionary:
	var cause: Dictionary = _cause(code, cause_id, true)
	if cause.is_empty():
		return {}
	return (cause["source"] as Dictionary).duplicate(true)


## Codes with effects, sorted.
static func supported_codes() -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for code: String in _all():
		result.append(code)
	result.sort()
	return result


## Every component id named by an effect, sorted (for data-integrity tests).
static func all_component_ids() -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	var effects: Dictionary = table(true)
	for code: String in effects:
		for id: String in component_ids_in(effects, code):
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


static func _cause(code: String, cause_id: String, practice: bool = false) -> Dictionary:
	if not _all(practice).has(code):
		return {}
	var causes: Dictionary = _all(practice)[code]
	if not causes.has(cause_id):
		return {}
	return causes[cause_id]
