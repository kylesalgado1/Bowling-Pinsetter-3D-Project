class_name SensorModel
extends RefCounted
## Computes every switch/sensor reading (layer 2 of the three-layer rule). Nothing else writes a
## switch's sensor_state; repairs and causes only change root conditions, and the readings follow.
##
## Precedence, highest first:
##   (a) forced closed: the switch's own electrical_condition "shorted", or its wiring's
##       (registry components of kind "wiring" whose parent_id is the switch).
##       Documented for TS1: "the TS1 switch or its wiring to the Nexgen Controller is shorted"
##       makes the switch read made (GS-TS-47-902739-000 p.6-12, J1 item 3). Documented for the
##       TS2 wiring: "The wiring to the Nexgen Controller is possibly shorted" is a J2 cause, and J2
##       means TS2 made (p.6-12, J2 item 4; wiring.switch_ts2 is a wiring child of
##       tower.switch_ts2 in the registry). Applying it to every other switch, and to a short in the
##       TS2 switch itself, is a gameplay_assumption.
##   (b) forced open: own electrical "open_circuit"/"blown" or connection "disconnected", or the
##       wiring's electrical "open_circuit" or connection "disconnected". gameplay_assumption (an
##       open circuit fails the continuity check of p.6-7, so the CPU cannot see the switch made).
##       Documented for the pin count switch wiring too: "The wiring between the Nexgen
##       Controller and the switch is shorted" is an EL cause, and EL means the switch closed
##       continuously (p.6-12, EL item 3; wiring.pin_count_switch is a wiring child of
##       shark.pin_count_switch).
##   (c) mechanism rules (MECHANISM_RULES): the J1 (TS1), J2 (TS2) and EL (pin count switch) rules.
##   (d) the last physically reported actuation (switch_changed from the scenes).
##   (e) the simulated cam contact or the default reading (ComponentStore.default_reading).
## Rules are data-shaped Dictionaries using the common.schema.json predicate shape so they can
## move to data/ later.
##
## Driven parts (DRIVE_RULES, docs/adr/0005): SensorModel also derives the operational_status of
## the parts the Pinsetter CPU drives, from the CPU's outputs and the root conditions:
##   distributor.motor          running (energized, healthy) / failed (energized, defective) /
##                              stopped (not energized)
##   elevator.assembly          running (the shovels turn) / failed (energized but jammed or not
##                              driven) / stopped
##   ball_accelerator.motor     running / failed (the AS overload latch, as the controller reads it)
##                              / stopped
## The CPU outputs come from LaneSimulation (set_cpu_inputs): the distributor motor is energized
## while the machine is in the running state, and the accelerator motor while either pinsetter of
## the pair runs (AcceleratorLink). This uses continuous distribution
## (OSM 3-23) and the shared drive described on 2-26. Operational status is
## derived evidence. Causes and repairs change the underlying conditions.

const OPEN: String = "open"
const CLOSED: String = "closed"

## Mechanism rules: the switch reads `reading` while `when` holds.
const MECHANISM_RULES: Array[Dictionary] = [
	{
		"rule_id": "ts1_swing_shaft_obstructed",
		"switch_id": "table.switch_ts1",
		"reading": "closed",
		# p.6-12 J1 item 1: a pin, broken part or tool stuck in the table prevents rotation of the
		# swing shafts, so the rear pin holder swing shaft cannot return to horizontal and TS1 is
		# made. An obstruction value other than "none" stands for "something stuck".
		"when": {"component_id": "table.swing_shaft", "field": "obstruction", "op": "neq", "value": "none"},
		"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
	},
	{
		"rule_id": "ts1_mechanism_out_of_adjustment",
		"switch_id": "table.switch_ts1",
		"reading": "closed",
		# p.6-12 J1 item 2: the TS1 jam mechanism out of adjustment makes the switch during proper
		# rotation of the swing shafts.
		"when": {"component_id": "table.ts1_mechanism", "field": "mechanical_condition", "op": "eq", "value": "out_of_adjustment"},
		"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
	},
	{
		"rule_id": "ts2_table_obstructed",
		"switch_id": "tower.switch_ts2",
		"reading": "closed",
		# p.6-12 J2: TS2 "is made when the table is prevented from raising to its home position";
		# item 1: a pin, broken part or tool wedged between the table and distributor. The fault
		# engine puts the object on table.assembly (see FaultEffects); any obstruction other than
		# "none" stands for "something wedged".
		"when": {"component_id": "table.assembly", "field": "obstruction", "op": "neq", "value": "none"},
		"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
	},
	{
		"rule_id": "ts2_table_height_out_of_adjustment",
		"switch_id": "tower.switch_ts2",
		"reading": "closed",
		# p.6-12 J2 item 2: the table height adjustment is wrong, allowing the table to be pulled up
		# against the distributor, so TS2 is made.
		"when": {"component_id": "table.height_adjustment", "field": "mechanical_condition", "op": "eq", "value": "out_of_adjustment"},
		"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
	},
	{
		"rule_id": "ts2_table_angle_out_of_adjustment",
		"switch_id": "tower.switch_ts2",
		"reading": "closed",
		# gameplay_assumption, inferred from p.6-12 J2 item 2, which tells the mechanic to "Check the
		# Angle "1" & "2" adjustment of the table" for this cause but does not say that a wrong angle
		# adjustment on its own makes TS2.
		"when": {"any": [
			{"component_id": "table.angle_adjustment.01", "field": "mechanical_condition", "op": "eq", "value": "out_of_adjustment"},
			{"component_id": "table.angle_adjustment.02", "field": "mechanical_condition", "op": "eq", "value": "out_of_adjustment"},
		]},
		"source": "gameplay_assumption",
	},
	{
		"rule_id": "ts2_spring_out_of_adjustment",
		"switch_id": "tower.switch_ts2",
		"reading": "closed",
		# p.6-12 J2 item 3: the TS2 spring tension not adjusted properly is a cause of J2 (TS2 made).
		# The page does not describe how the tension trips the switch; only that it does.
		"when": {"component_id": "tower.ts2_spring", "field": "mechanical_condition", "op": "eq", "value": "out_of_adjustment"},
		"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
	},
	{
		"rule_id": "pin_count_shark_jam_holds_linkage",
		"switch_id": "shark.pin_count_switch",
		"reading": "closed",
		# p.6-12 EL item 1: a pin jam at the Shark assembly pin guides is a cause of EL (pin count
		# switch closed continuously). Kyle (field_experience): the jammed pins hold the white stick
		# (shark solenoid linkage) up, which keeps the shark switch closed; that this shark switch is
		# the pin count switch SS and that the linkage actuates it is inferred (Kyle). Any obstruction
		# other than "none" stands for "pins jammed".
		"when": {"component_id": "shark.pin_guide", "field": "obstruction", "op": "neq", "value": "none"},
		"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
	},
	{
		"rule_id": "pin_count_solenoid_linkage_held_up",
		"switch_id": "shark.pin_count_switch",
		"reading": "closed",
		# Kyle (field_experience, 2026-12-11): jammed pins hold the white stick (the shark solenoid
		# linkage, shark.solenoid_linkage) up, which keeps the switch closed. No manual page says the
		# linkage holds the pin count switch; any obstruction other than "none" stands for the pins.
		"when": {"component_id": "shark.solenoid_linkage", "field": "obstruction", "op": "neq", "value": "none"},
		"source": "field_experience",
	},
	{
		"rule_id": "pin_count_switch_stuck_closed",
		"switch_id": "shark.pin_count_switch",
		"reading": "closed",
		# p.6-12 EL item 2: "Switch is stuck in the closed position" ("binding" in the domain).
		"when": {"component_id": "shark.pin_count_switch", "field": "mechanical_condition", "op": "eq", "value": "binding"},
		"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
	},
	{
		"rule_id": "pin_count_cpu_pcb_defective",
		"switch_id": "shark.pin_count_switch",
		"reading": "closed",
		# gameplay_assumption (inferred from p.6-12 EL item 4, "The Nexgen Controller CPU PCB is
		# defective", a cause of EL): a short on the CPU board holds the pin count input made, so
		# the CPU reads the switch closed. The page does not say how the defect shows.
		"when": {"component_id": "nexgen.cpu_pcb", "field": "electrical_condition", "op": "eq", "value": "shorted"},
		"source": "gameplay_assumption",
	},
]

const STATUS_RUNNING: String = "running"
const STATUS_FAILED: String = "failed"
const STATUS_STOPPED: String = "stopped"
## Driven parts: component -> {"input": which CPU output energizes it, "healthy": predicate that
## must hold for it to run when energized, "source"}. Evaluated in this order (the elevator reads
## the distributor motor's derived status).
const DRIVE_RULES: Array[Dictionary] = [
	{
		"component_id": "distributor.motor",
		"input": "distributor",
		# p.6-12 EJ item 4: a defective distributor motor. Which root values mean "defective" is a
		# gameplay_assumption (FaultEffects: open winding or broken).
		"healthy": {"all": [
			{"component_id": "distributor.motor", "field": "electrical_condition", "op": "eq", "value": "ok"},
			{"component_id": "distributor.motor", "field": "mechanical_condition", "op": "eq", "value": "ok"},
		]},
		"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
	},
	{
		"component_id": "elevator.assembly",
		"input": "distributor",
		# p.6-12 EJ items 1-5: a flipped and wedged shovel, a pin caught in the elevator, a bind in
		# the transport drive (the rear distributor shaft turns the elevator), a defective
		# distributor motor, or a loose motor-to-distributor belt each keep the shovels from
		# turning. The motor -> belt -> transport drive -> elevator chain is from items 3-5.
		"healthy": {"all": [
			{"component_id": "distributor.motor", "field": "operational_status", "op": "eq", "value": "running"},
			{"component_id": "distributor.motor_belt", "field": "mechanical_condition", "op": "eq", "value": "ok"},
			{"component_id": "distributor.transport_drive", "field": "mechanical_condition", "op": "eq", "value": "ok"},
			{"component_id": "elevator.assembly", "field": "obstruction", "op": "eq", "value": "none"},
			{"component_id": "elevator.shovel", "field": "obstruction", "op": "eq", "value": "none"},
			{"component_id": "elevator.shovel", "field": "mechanical_condition", "op": "eq", "value": "ok"},
			# Kyle (field_experience): a pin stuck against the top bracket stops the elevator.
			{"component_id": "elevator.top_bracket", "field": "obstruction", "op": "eq", "value": "none"},
		]},
		"source": {"doc_id": "GS-TS-47-902739-000", "page": "6-12", "section": "Section 6: Error Code Description and Causes", "pdf_page": 12},
	},
	{
		"component_id": "ball_accelerator.motor",
		"input": "accelerator",
		# The overload latch (AcceleratorLink) is the controller's view; "failed" while latched.
		"healthy": {},
		"source": "gameplay_assumption",
	},
]

const ServiceCircuit := preload("res://scripts/core/service_circuit.gd")
var service: ServiceCircuit
var _store: ComponentStore
## switch id -> Array of rule Dictionaries, in precedence order (forced closed, forced open,
## mechanism). Built once from the registry.
var _rules: Dictionary = {}
## switch id -> what its rules force it to read ("" when none holds), worked out at _forced_at. No
## rule reads a switch, so it can change only together with the store's conditions.
var _forced: Dictionary = {}
var _forced_at: int = -1
## switch id -> "open"/"closed": last actuation reported by switch_changed.
var _reported: Dictionary = {}
var _positions: Dictionary = {}
## CPU outputs (set_cpu_inputs). Default: a running machine, as ComponentStore's default readings.
var distributor_energized: bool = true
var distributor_stopped := false
var accelerator_energized: bool = true
var accelerator_latched: bool = false


func _init(store: ComponentStore) -> void:
	_store = store
	for id: String in store.switch_ids():
		_rules[id] = _build_rules(id)
	for rule: Dictionary in MECHANISM_RULES:
		var switch_id: String = str(rule["switch_id"])
		if not _rules.has(switch_id):
			push_error("SensorModel: mechanism rule %s targets unknown switch %s" % [rule["rule_id"], switch_id])
			continue
		var list: Array = _rules[switch_id]
		list.append(rule)


## Every rule (forced and mechanism) that can drive `id`, in precedence order.
func rules_for(id: StringName) -> Array:
	return (_rules.get(String(id), []) as Array).duplicate(true)


## Rules for `id` whose condition holds right now, in precedence order.
func active_rules(id: StringName) -> Array:
	var result: Array = []
	for rule: Dictionary in _rules.get(String(id), []):
		if Predicate.evaluate(rule["when"], _store, null):
			result.append(rule.duplicate(true))
	return result


## Records a physically reported actuation (switch_changed) and recomputes the readings.
## Returns false when `id` is not a switch or sensor.
func report_switch(id: StringName, closed: bool) -> bool:
	if not _store.is_switch(id):
		return false
	if service != null and service.modified and bare_contact(id) != closed:
		service.moved(id, closed)
	_reported[String(id)] = CLOSED if closed else OPEN
	recompute()
	return true


## The mechanical cam under the switch. Explicit scene readings and electrical
## faults take priority. A pulse can be sampled before the next full settle.
func position_contact(id: StringName, closed: bool) -> void:
	if service != null and service.modified and position_closed(id) != closed:
		service.moved(id, closed)
	_positions[String(id)] = CLOSED if closed else OPEN
	_store.set_sensor_reading(id, reading_for(id))


## Raw contact before electrical overrides. Read without copying the full
## position snapshot when comparing a physical switch with its replay.
func position_closed(id: StringName) -> bool:
	return _positions.get(String(id), OPEN) == CLOSED


func positions() -> Dictionary:
	return _positions.duplicate()


## The reading `id` should have now (see the precedence above).
func reading_for(id: StringName) -> String:
	if service != null and service.modified and ServiceCircuit.is_switch(id):
		# A harness short is upstream of the detachable plug. A welded
		# contact is downstream and still requires the plug to be seated.
		if service.shorted_harness(id):
			if id in ServiceCircuit.RIGHT and not service.connected(service.header()):
				return OPEN
			return CLOSED if is_finite(service.wire_ohms(id)) else OPEN
		if not service.conducts(id):
			return OPEN
		if _store.get_field(id, ComponentStore.FIELD_ELECTRICAL) == "shorted":
			return CLOSED
		return CLOSED if service.contact(id, local_reading(id) == CLOSED) else OPEN
	return local_reading(id)


func local_reading(id: StringName) -> String:
	var key: String = String(id)
	var forced: String = _forced_reading(key)
	if not forced.is_empty():
		return forced
	if _reported.has(key):
		return str(_reported[key])
	if _positions.has(key):
		return str(_positions[key])
	return _store.default_reading(id)


## The reading of the first rule of active_rules, or "".
func _forced_reading(key: String) -> String:
	if _forced_at != _store.conditions:
		_forced.clear()
		_forced_at = _store.conditions
	if not _forced.has(key):
		var reading: String = ""
		for rule: Dictionary in _rules.get(key, []):
			if Predicate.evaluate(rule["when"], _store, null):
				reading = str(rule["reading"])
				break
		_forced[key] = reading
	return _forced[key]


## The CPU outputs the driven parts follow: the distributor motor energized (the machine runs),
## the accelerator motor energized (either pinsetter of the pair runs) and the BA overload latch.
func set_cpu_inputs(distributor_on: bool, accelerator_on: bool, overload_latched: bool) -> void:
	distributor_energized = distributor_on
	accelerator_energized = accelerator_on
	accelerator_latched = overload_latched


## Writes every switch/sensor reading through ComponentStore.set_sensor_reading, then the driven
## parts' operational_status.
func recompute() -> void:
	for id: String in _store.switch_ids():
		_store.set_sensor_reading(id, reading_for(id))
	for rule: Dictionary in DRIVE_RULES:
		_store.set_field(StringName(str(rule["component_id"])), ComponentStore.FIELD_OPERATIONAL_STATUS, drive_status(rule))


## The operational_status a driven part should have now.
func drive_status(rule: Dictionary) -> String:
	var energized: bool = distributor_energized if str(rule["input"]) == "distributor" else accelerator_energized
	if str(rule["input"]) == "accelerator" and accelerator_latched:
		return STATUS_FAILED
	if not energized:
		return STATUS_STOPPED
	if rule.component_id == "distributor.motor" and (distributor_stopped or (service != null and not service.conducts(&"distributor.motor"))):
		return STATUS_FAILED
	var healthy: Dictionary = rule["healthy"]
	if healthy.is_empty() or Predicate.evaluate(healthy, _store, null):
		return STATUS_RUNNING
	return STATUS_FAILED


## Last reported actuations, sorted (for snapshots and replay comparison).
func snapshot() -> Dictionary:
	var result: Dictionary = {}
	var keys: Array = _reported.keys()
	keys.sort()
	for key: Variant in keys:
		result[str(key)] = _reported[key]
	return result


func _build_rules(id: String) -> Array:
	var wiring: PackedStringArray = PackedStringArray()
	for child: String in _store.children_of(id):
		if _store.kind_of(child) == "wiring":
			wiring.append(child)
	var closed_any: Array = [_cond(id, "electrical_condition", "shorted")]
	var open_any: Array = [
		_cond(id, "electrical_condition", "open_circuit"),
		_cond(id, "electrical_condition", "blown"),
		_cond(id, "connection_status", "disconnected"),
	]
	for wire: String in wiring:
		closed_any.append(_cond(wire, "electrical_condition", "shorted"))
		open_any.append(_cond(wire, "electrical_condition", "open_circuit"))
		open_any.append(_cond(wire, "connection_status", "disconnected"))
	return [
		{
			"rule_id": "%s_forced_closed" % id,
			"switch_id": id,
			"reading": CLOSED,
			"when": {"any": closed_any},
			# p.6-12 J1 item 3 for TS1 (switch or wiring) and J2 item 4 for the TS2 wiring;
			# gameplay_assumption for the other switches (see the header).
			"source": "gameplay_assumption",
		},
		{
			"rule_id": "%s_forced_open" % id,
			"switch_id": id,
			"reading": OPEN,
			"when": {"any": open_any},
			"source": "gameplay_assumption",
		},
	]


static func _cond(id: String, field: String, value: String) -> Dictionary:
	return {"component_id": id, "field": field, "op": "eq", "value": value}


## Test directly across the switch while its lead is disconnected.
## Rules 0–1 are the harness and electrical overrides. Mechanical rules
## and previously reported positions still move the actual actuator.
func bare_contact(id: StringName) -> bool:
	var rules: Array = _rules.get(String(id), [])
	for index: int in range(2, rules.size()):
		var rule: Dictionary = rules[index]
		if Predicate.evaluate(rule.when, _store, null):
			return rule.reading == CLOSED
	var key := String(id)
	return _reported.get(key, _positions.get(key, _store.default_reading(id))) == CLOSED
