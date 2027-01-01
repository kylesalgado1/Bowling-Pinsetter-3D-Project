class_name DiagnosticEngine
extends RefCounted
## Derives the displayed code from sensor readings (layer 3 of the three-layer rule) and keeps the
## SPEC section 10 fields separate: displayed_code, actual_fault (hidden), suspected_causes,
## confirmed_root_cause, affected_components (hidden), completed_inspections, repair_progress,
## verification_status. No code is ever displayed directly: the display only shows what
## derive_code() finds in the switch readings, or the invalid state the machine is in.
##
## Display model:
## - In a state with a fault_raised transition (running, machine_cycling_diagnostics) the display
##   follows the derived code; refresh() returns a derived code as raised, and the facade then
##   stops the CPU (p.6-3) and emits fault_raised (this engine emits display_changed only).
## - In an invalid state the display shows that state's code, 90-95 (p.6-6 step 6, Table 6-2).
## - In stopped/clearing states the display holds the code that stopped the machine
##   (gameplay_assumption: the CPU latches its stop reason until the next restart attempt).
## - Case lifecycle (gameplay_assumption): a case opens when a code is raised that differs from
##   the open case's code (or after the previous case closed); it resets suspects, inspections,
##   confirmation and verification. It closes on a successful restart without a derived code and
##   stays visible until the next case opens.
## - fault_raised from machine_cycling_diagnostics takes diagnostics_detect_stop for any derived
##   code. Its p.6-9 citation covers codes 50-59; using it for other codes is a gameplay_assumption.
## - A state with a display_code in data/machine_states.json shows that value and derives nothing:
##   powered_off shows "" (the Nexgen box has no power) and power_failure shows "PF" (GS-X OM Table
##   1, p.46). PF is a display value only, never an error_codes.json code, a case or a cause.
##   Losing power also loses the CPU's latched stop reason (on_power_lost); the case (code, repair
##   progress, verification) survives, so the restart after the PF toggle verifies the repair and
##   an unrepaired cause is derived again (gameplay_assumption, docs/adr/0006).
## - controller_reset blanks the display only (SPEC hard rule; the controller_reset transition is
##   a gameplay_assumption in data/machine_states.json). The latch comes back on the next restart
##   attempt: the CPU re-reads the switches and an unresolved fault is derived again.

signal display_changed(code: String)

const STATUS_NONE: StringName = &"none"
const STATUS_PENDING: StringName = &"pending"
const STATUS_PASSED: StringName = &"passed"
const STATUS_FAILED: StringName = &"failed"
## What each interaction reveals (docs/adr/0004: inspect needs no tool; measure with an ohmmeter
## reveals electrical_condition, the continuity check of p.6-7).
const INSPECT_FIELDS: PackedStringArray = ["position", "obstruction", "mechanical_condition", "connection_status"]
const MEASURE_FIELDS: PackedStringArray = ["electrical_condition"]

var displayed_code: String = ""
## Hidden truth: the fault the FaultEngine applied (null when none).
var actual_fault: ActiveFault = null
## [{"code", "cause_id", "component_ids"}] still suspected, in registry order.
var suspected_causes: Array = []
## Cause ids the player's observations ruled out (current case).
var ruled_out_causes: PackedStringArray = PackedStringArray()
## {"code", "cause_id"} once observations confirm a unique cause; {} otherwise.
var confirmed_root_cause: Dictionary = {}
## Hidden truth: components the actual fault changed.
var affected_components: PackedStringArray = PackedStringArray()
## [{"component_id", "interaction", "observed": {field: value}}] in order.
var completed_inspections: Array = []
## [{"procedure_id", "completed", "total"}] mirrored from RepairValidator by the facade.
var repair_progress: Array = []
var verification_status: StringName = STATUS_NONE
## The code most recently derived from the switch readings ("" when none).
var derived_code: String = ""
## The derived code under diagnosis (persists through a reset and after a repair until the next
## case opens). "" before any fault.
var case_code: String = ""
var case_number: int = 0
## The lane's watchdog timers (set by LaneSimulation); null for an engine used on its own.
var monitors: ControllerMonitors = null
var cycle: NexgenCycle = null
## True when the fault can be any practice cause (Mechanic Training). An observation
## then also decides about the causes a random fault never draws.
var practice_causes: bool = false

var _data: CoreData
var _code_order: PackedStringArray = PackedStringArray()
var _state_kind: Dictionary = {}
var _state_code: Dictionary = {}
## state_id -> display_code (powered_off "", power_failure "PF").
var _state_display: Dictionary = {}
var _raising_states: PackedStringArray = PackedStringArray()
var _invalid_states: Array = []
var _switch_map: Dictionary = {}
var _latched: String = ""
var _blanked: bool = false
var _case_closed: bool = false
## "component|field" -> index into completed_inspections from which observations of that key
## were taken after a repair changed it (current case).
var _repaired_at: Dictionary = {}


func _init(data: CoreData) -> void:
	_data = data
	_switch_map = MachineStateMachine.switch_map(data)
	var invalid_codes: PackedStringArray = PackedStringArray()
	for state: Variant in data.machine.get("states", []):
		var entry: Dictionary = state
		var state_id: String = str(entry["state_id"])
		_state_kind[state_id] = str(entry.get("kind", ""))
		if entry.get("error_code") is String:
			_state_code[state_id] = str(entry["error_code"])
		if entry.get("display_code") is String:
			_state_display[state_id] = str(entry["display_code"])
		if str(entry.get("kind", "")) == "invalid":
			_invalid_states.append(entry)
			invalid_codes.append(str(entry.get("error_code", "")))
	for transition: Variant in data.machine.get("transitions", []):
		var t: Dictionary = transition
		if str(t.get("trigger_event", "")) == "fault_raised" and not _raising_states.has(str(t["from"])):
			_raising_states.append(str(t["from"]))
	# 90-95 are identified by the invalid states' error_code, never by a hardcoded list.
	for code: String in data.code_order:
		if not invalid_codes.has(code) and not NexgenCycle.is_cycle_code(code):
			_code_order.append(code)


## The first code in data order (excluding the invalid-state codes) whose sensor_conditions all
## hold, or "". Codes without sensor_conditions can never be derived. A timer code (EL, EJ:
## ControllerMonitors) is derived only when its monitor has also tripped; without monitors
## (an engine used on its own) it is never derived.
func derive_code(store: ComponentStore) -> String:
	var unloading := cycle != null and cycle.reversing()
	var ts1: bool = store.get_field(NexgenCycle.TS1, ComponentStore.FIELD_SENSOR_STATE) == "closed"
	var ts2: bool = store.get_field(NexgenCycle.TS2, ComponentStore.FIELD_SENSOR_STATE) == "closed"
	if cycle != null and cycle.reverse_finished:
		ts1 = cycle.reverse_contact == NexgenCycle.TS1
		ts2 = cycle.reverse_contact == NexgenCycle.TS2
	if monitors != null and monitors.native != null and cycle != null:
		return monitors.native.diagnose(cycle.oor_at_b,
			ts1 and not unloading, ts2 and not unloading,
			store.get_field(&"ball_accelerator.motor", ComponentStore.FIELD_OPERATIONAL_STATUS) == "failed")
	if cycle != null and not cycle.detected().is_empty():
		return cycle.detected()
	if verification_status == STATUS_PENDING and NexgenCycle.is_detector_test(case_code) \
			and monitors != null and monitors.is_tripped(case_code):
		return case_code
	for code: String in _code_order:
		if cycle != null and not cycle.reverse_contact.is_empty() and code in ["J1", "J2"]:
			if not unloading and (ts1 if code == "J1" else ts2):
				return code
			continue
		var entry: Dictionary = _data.error_codes[code]
		var conditions: Variant = entry.get("sensor_conditions", [])
		if conditions is Array and not (conditions as Array).is_empty():
			if ControllerMonitors.has_monitor(code) and (monitors == null or not monitors.is_tripped(code)):
				continue
			if Predicate.evaluate_all(conditions, store, null):
				return code
	return ""


## The 90-95 code whose Table 6-2 switch signature (p.6-6) matches the readings, or "".
func derive_invalid_state(store: ComponentStore) -> String:
	for entry: Dictionary in _invalid_states:
		if MachineStateMachine.signature_holds(entry.get("switch_signature", {}), _switch_map, store):
			return str(entry.get("error_code", ""))
	return ""


## Re-derives the code and updates the display for `machine_state` (see the display model above).
## Returns the code raised (the caller stops the CPU and emits fault_raised) or "".
func refresh(store: ComponentStore, machine_state: StringName) -> String:
	derived_code = derive_code(store)
	var state: String = String(machine_state)
	var kind: String = str(_state_kind.get(state, ""))
	if _state_display.has(state):
		_blanked = false
		_latched = ""
		_set_display(str(_state_display[state]))
		return ""
	if kind == "invalid":
		_blanked = false
		_latched = str(_state_code.get(state, ""))
		_open_case(_latched)
		_set_display(_latched)
		return ""
	# Either drive can keep the pair accelerator running (OSM 2-26). A
	# shared trip belongs to its physical service point even when that
	# lane is already at STOP. Keep STOP and any unrelated case intact.
	if state == "stopped_by_operator" and derived_code == AcceleratorLink.CODE and not is_case_open():
		if AcceleratorLink.lane_fault(store) or AcceleratorLink.obstructed(store):
			_latched = derived_code
			_blanked = false
			_open_case(_latched)
	if _raising_states.has(state):
		_blanked = false
		_latched = derived_code
		# gameplay_assumption: a failed restart preserves the original
		# stop even when its watchdog disarmed as the motors stopped.
		if _latched.is_empty() and is_case_open() and verification_status == STATUS_FAILED:
			_latched = case_code
		if _latched.is_empty():
			_set_display("")
			return ""
		_open_case(_latched)
		_set_display(_latched)
		return _latched
	_set_display("" if _blanked else _latched)
	return ""


## RESET on the Nexgen panel: clears the display only (SPEC hard rule).
func on_controller_reset() -> void:
	_blanked = true
	_set_display("")


## The Nexgen box lost its power: the CPU's latched stop reason and a reset blank are gone. The
## case stays open (see the display model).
func on_power_lost() -> void:
	_latched = ""
	_blanked = false


## Ends the blank of a reset: called on a restart attempt, when the CPU re-reads the switches.
func on_restart_attempt() -> void:
	_blanked = false


func set_actual_fault(fault: ActiveFault) -> void:
	actual_fault = fault
	affected_components = fault.component_ids() if fault != null else PackedStringArray()


## True while a derived code is under diagnosis (opened by a raise, not yet closed by recovery).
func is_case_open() -> bool:
	return not case_code.is_empty() and not _case_closed


## The fault was resolved and the machine restarted: the case stays visible until the next one.
func close_case() -> void:
	_case_closed = true
	set_actual_fault(null)


func set_verification_status(status: StringName) -> void:
	verification_status = status


## Records what an inspection/measurement observed (true values, read by RepairValidator), then
## rules causes out or confirms one (gameplay_assumption, the manual has no such rule): a cause is
## ruled out when every variant has an effect whose component+field was observed with a different
## value; a cause is confirmed when an observation equals one of its effect values and no other
## cause matches. A confirmation is never revoked within the case. Only evidence counts: an
## observation of a component field taken after a repair changed that field (note_repair) shows
## the repair, not the fault, so it neither rules out nor confirms. A closed case is frozen: its
## rule-outs and confirmation no longer change.
func record_inspection(component_id: StringName, interaction: StringName, observed: Dictionary) -> void:
	completed_inspections.append({
		"component_id": String(component_id),
		"interaction": String(interaction),
		"observed": observed.duplicate(true),
	})
	if is_case_open():
		_evaluate_causes()


## A performed repair changed these root-condition fields of `component_id` (current case).
func note_repair(component_id: StringName, fields: PackedStringArray) -> void:
	for field: String in fields:
		var key: String = "%s|%s" % [component_id, field]
		if not _repaired_at.has(key):
			_repaired_at[key] = completed_inspections.size()


func visible_state() -> Dictionary:
	return {
		"completed_inspections": completed_inspections.duplicate(true),
		"confirmed_root_cause": confirmed_root_cause.duplicate(true) if not confirmed_root_cause.is_empty() else null,
		"displayed_code": displayed_code,
		"repair_progress": repair_progress.duplicate(true),
		"ruled_out_causes": Array(ruled_out_causes),
		"suspected_causes": suspected_causes.duplicate(true),
		"verification_status": String(verification_status),
	}


## Hidden data for tests and snapshots. Never sent to the assistant (AssistanceFilter whitelists).
func hidden_state() -> Dictionary:
	return {
		"actual_fault": actual_fault.to_dict() if actual_fault != null else null,
		"affected_components": Array(affected_components),
		"blanked": _blanked,
		"case_closed": _case_closed,
		"case_code": case_code,
		"case_number": case_number,
		"derived_code": derived_code,
		"latched": _latched,
		"repaired_fields": _repaired_keys(),
	}


func _set_display(code: String) -> void:
	if displayed_code == code:
		return
	displayed_code = code
	display_changed.emit(code)


func _open_case(code: String) -> void:
	if code == case_code and not _case_closed:
		return
	case_code = code
	case_number += 1
	_case_closed = false
	ruled_out_causes = PackedStringArray()
	confirmed_root_cause = {}
	completed_inspections = []
	_repaired_at = {}
	repair_progress = []
	verification_status = STATUS_NONE
	suspected_causes = []
	for cause: Dictionary in _causes_of(code):
		suspected_causes.append({
			"code": code,
			"cause_id": str(cause.get("cause_id", "")),
			"component_ids": (cause.get("component_ids", []) as Array).duplicate(),
		})


func _evaluate_causes() -> void:
	if case_code.is_empty():
		return
	var observed: Dictionary = {}
	for index: int in completed_inspections.size():
		var inspection: Dictionary = completed_inspections[index]
		var values: Dictionary = inspection["observed"]
		for field: Variant in values:
			var observed_key: String = "%s|%s" % [inspection["component_id"], field]
			if _repaired_at.has(observed_key) and index >= int(_repaired_at[observed_key]):
				continue
			observed[observed_key] = values[field]
	var matching: PackedStringArray = PackedStringArray()
	for cause: Dictionary in _causes_of(case_code):
		var cause_id: String = str(cause.get("cause_id", ""))
		var variants: Array = FaultEffects.variants(case_code, cause_id, practice_causes)
		if variants.is_empty():
			continue
		var all_contradicted: bool = true
		for variant: Array in variants:
			var contradicted: bool = false
			for effect: Dictionary in variant:
				var key: String = "%s|%s" % [effect["component_id"], effect["field"]]
				if observed.has(key):
					if ComponentStore.values_equal(observed[key], effect["value"]):
						if not matching.has(cause_id):
							matching.append(cause_id)
					else:
						contradicted = true
			if not contradicted:
				all_contradicted = false
		var is_confirmed: bool = not confirmed_root_cause.is_empty() and str(confirmed_root_cause["cause_id"]) == cause_id
		if all_contradicted and not is_confirmed and not ruled_out_causes.has(cause_id):
			ruled_out_causes.append(cause_id)
	if confirmed_root_cause.is_empty() and matching.size() == 1:
		confirmed_root_cause = {"code": case_code, "cause_id": matching[0]}
		ruled_out_causes.erase(matching[0])
	var remaining: Array = []
	for suspect: Dictionary in suspected_causes:
		if not ruled_out_causes.has(str(suspect["cause_id"])):
			remaining.append(suspect)
	suspected_causes = remaining


func _repaired_keys() -> Array:
	var keys: Array = _repaired_at.keys()
	keys.sort()
	var result: Array = []
	for key: Variant in keys:
		result.append({"key": str(key), "from_inspection": int(_repaired_at[key])})
	return result


func _causes_of(code: String) -> Array:
	var entry: Dictionary = _data.error_codes.get(code, {})
	return entry.get("causes", [])
