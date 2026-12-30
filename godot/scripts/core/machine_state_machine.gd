class_name MachineStateMachine
extends RefCounted
## Deterministic pinsetter state machine driven by the transitions in data/machine_states.json.
## Every transition carries its source (a GS-TS-47-902739-000 citation, "gameplay_assumption" or
## "TODO(UNVERIFIED)"), exposed through last_transition.
##
## Event/payload semantics (docs/EVENTS.md):
## - fault_raised: cpu_stop (running) / diagnostics_detect_stop (machine_cycling_diagnostics).
## - stop_run_changed {run: false}: operator_stop_front (running) / begin_clearing_front
##   (stopped_fault). p.6-3 step 1.
## - stop_run_changed {run: true}: a restart attempt (p.6-6 step 5 turns STOP/RUN to RUN). The A-and-SM guard is the Track 0
##   contract guard in data/machine_states.json, a gameplay_assumption (ADR 0003): the manual
##   only says to return the table (up) or the sweep (forward) home (p.6-6 step 6). restart /
##   restart_from_operator_stop when the data guard holds (A and SM made) AND the rear mechanic's
##   stop switch is on: with it off the pinsetter does not turn on (p.6-14, problem 3, cause 4).
##   Otherwise, only from clearing, restart_refused_N whose invalid_N switch signature (Table 6-2)
##   matches the readings. If nothing matches the machine stays put and last_refusal_reason says
##   why. The attempt is made even when STOP/RUN was already at RUN (a rear-only stop:
##   gameplay_assumption, Section 6 does not say how a rear stop is restarted).
## - mechanic_stop_switch_changed {on: false}: operator_stop_rear / begin_clearing_rear (p.6-3).
##   {on: true}: no transition. Section 6 does not document what turning the rear switch back on
##   does by itself, so the restart stays with STOP/RUN.
## - controller_reset: the stopped_fault self-loop (gameplay_assumption; no state change signal).
## - switch_changed in invalid_N: return_home_N once the readings no longer match row N (p.6-6
##   step 6: the mechanic returns the table up or the sweep forward).
## - diagnostic_mode_changed combines the Diag selection and RUN of
##   OSM 3-29 after STOP. Exit to STOP is a simulator simplification.
## - nexgen_power_changed {on}: GS-X Safety Power Controller (docs/adr/0006). on: false from any
##   state -> powered_off (the Nexgen has no power, bb_om_47_902005_gbr p.15-16); on: true from
##   powered_off -> power_failure (PF, OM Table 1 p.46; "a PF code that must be cleared before the
##   machine will turn on", OSM 1-10). From power_failure, STOP/RUN to RUN is the restart
##   (clear_power_failure, same guard as restart) only when the switch was at STOP: toggling off
##   then on clears PF (OM p.35, p.36 step 6); LaneSimulation refuses a RUN that was not preceded
##   by STOP (last_refusal_reason).
## NexgenCycle handles table and sweep contacts within the running state.

signal machine_state_changed(from_state: StringName, to_state: StringName)

const MODE_MACHINE_CYCLING: StringName = &"machine_cycling"
const MODE_OFF: StringName = &"off"
const STATE_POWERED_OFF: String = "powered_off"
const STATE_POWER_FAILURE: String = "power_failure"

## Owned by ControllerMonitors, one native CPU per lane. Standalone state
## machine tests and builds without the extension use the registry interpreter.
var native: RefCounted
var resume_axis: StringName = &""
var state: StringName = &"running"
## {"transition_id", "from", "to", "trigger_event", "source"} of the last transition taken.
var last_transition: Dictionary = {}
## Why the last restart attempt (or diagnostics entry) was refused ("" when it was not).
var last_refusal_reason: String = ""

var _states: Dictionary = {}
var _transitions: Array = []
var _switch_map: Dictionary = {}


func _init(data: CoreData, initial_state: StringName = &"running") -> void:
	for entry: Variant in data.machine.get("states", []):
		var state_entry: Dictionary = entry
		_states[str(state_entry["state_id"])] = state_entry
	_transitions = data.machine.get("transitions", [])
	_switch_map = switch_map(data)
	if not _states.has(String(initial_state)):
		push_error("MachineStateMachine: unknown initial state '%s'" % initial_state)
	state = initial_state


## switch_id ("a", "sm", ...) -> component id, from machine_states.json "switches".
static func switch_map(data: CoreData) -> Dictionary:
	var result: Dictionary = {}
	for entry: Variant in data.machine.get("switches", []):
		var switch_entry: Dictionary = entry
		result[str(switch_entry["switch_id"])] = str(switch_entry["component_id"])
	return result


## True when every {switch_id: "open"/"closed"} of a signature matches the readings.
static func signature_holds(signature: Dictionary, switches: Dictionary, store: ComponentStore) -> bool:
	if signature.is_empty():
		return false
	for switch_id: Variant in signature:
		var component_id: String = str(switches.get(str(switch_id), ""))
		if component_id.is_empty() or not store.has_component(component_id):
			push_error("MachineStateMachine: unknown switch '%s' in a signature" % str(switch_id))
			return false
		if str(store.get_field(component_id, ComponentStore.FIELD_SENSOR_STATE)) != str(signature[switch_id]):
			return false
	return true


func state_kind(state_id: StringName = state) -> String:
	var entry: Dictionary = _states.get(String(state_id), {})
	return str(entry.get("kind", ""))


func has_state(state_id: StringName) -> bool:
	return _states.has(String(state_id))


## Every transition id in data order (for tests).
func transition_ids() -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for t: Dictionary in _transitions:
		result.append(str(t["transition_id"]))
	return result


## The invalid state whose Table 6-2 signature matches the readings, or &"".
func matching_invalid_state(store: ComponentStore) -> StringName:
	for state_id: String in _states:
		var entry: Dictionary = _states[state_id]
		if str(entry.get("kind", "")) == "invalid" and signature_holds(entry.get("switch_signature", {}), _switch_map, store):
			return StringName(state_id)
	return &""


func drive_command() -> bool:
	return native.distributor_on() if native != null else state == &"running"


func _closed(store: ComponentStore, contact: StringName) -> bool:
	return store.get_field(contact, ComponentStore.FIELD_SENSOR_STATE) == "closed"


## Send qualified operator inputs and contacts to the virtual CPU. Resolve
## its destination against the registry to preserve transition IDs, citations,
## signals and older replay markers.
func _native_event(event: StringName, payload: Dictionary, store: ComponentStore, safety: SafetyState) -> bool:
	var command := String(event)
	match event:
		&"component_interacted":
			if not payload.get("practice_repair", false):
				return false
		&"stop_run_changed":
			command = "stop"
			if payload.get("run", false):
				last_refusal_reason = ""
				command = "run"
				if payload.get("retry_j1", false):
					command = "retry_ts1"
				if payload.get("retry_fault", false) or payload.get("retry_ba", false):
					command = "retry"
		&"mechanic_stop_switch_changed":
			if payload.get("on", true):
				return false
			command = "stop"
		&"diagnostic_mode_changed":
			command = "diagnostic" if payload.get("mode") == MODE_MACHINE_CYCLING else "end_diagnostic"
		&"nexgen_power_changed":
			command = "restore" if payload.get("on", true) else "off"
		&"switch_changed":
			if state_kind() != "invalid":
				return false
	var rear := safety != null and safety.mechanic_stop_switch_off
	var home := _closed(store, NexgenCycle.A)
	var forward := _closed(store, NexgenCycle.SM)
	# Table 6-2 columns A, G, SM, ST, least significant bit first.
	var pose := int(home) | (int(_closed(store, NexgenCycle.G)) << 1) | (int(forward) << 2) | (int(_closed(store, NexgenCycle.ST)) << 3)
	if resume_axis == NexgenCycle.TABLE:
		pose |= 16
	elif resume_axis == NexgenCycle.SWEEP:
		pose |= 32
	var target: String = native.transition(command, pose, _closed(store, &"table.switch_ts1"), rear,
		store.get_field(NexgenCycle.SWEEP, ComponentStore.FIELD_MECHANICAL) == "out_of_adjustment")
	if target.is_empty():
		if command in ["run", "retry", "retry_ts1"]:
			if state == &"powered_off":
				last_refusal_reason = "Restart the Safety Power Controller first (bb_om_47_902005_gbr p.17)"
			elif not home or not forward:
				last_refusal_reason = "The table or sweep is away from home (GS-TS-47-902739-000 p.6-6)"
			elif rear:
				last_refusal_reason = "The rear mechanic's stop switch is off (GS-TS-47-902739-000 p.6-14)"
			else:
				last_refusal_reason = "no restart from state '%s'" % state
		elif command == "diagnostic" and rear and state == &"stopped_by_operator":
			last_refusal_reason = "The rear mechanic's stop switch is off (GS-Series Operations and Service Manual p.3-29)"
		return false
	var source := String(state)
	if target.begins_with("invalid_"):
		source = "clearing"
		last_refusal_reason = "invalid machine state: %s (GS-TS-47-902739-000 p.6-6, Table 6-2)" % target
	for t: Dictionary in _transitions:
		if t["from"] != source or t["to"] != target or t["trigger_event"] != String(event):
			continue
		if t["transition_id"] == "retry_j1" and command != "retry_ts1":
			continue
		_take(t)
		return true
	push_error("Unregistered native transition %s -> %s on %s" % [state, target, event])
	return false


## Handles one event. Returns true when a transition was taken (a self-loop counts).
func handle(event: StringName, payload: Dictionary, store: ComponentStore, safety: SafetyState) -> bool:
	if native != null:
		return _native_event(event, payload, store, safety)
	match event:
		&"fault_raised":
			return _take_first(event, func(_t: Dictionary) -> bool: return true)
		&"component_interacted":
			# Only the validated practice path in LaneSimulation sends this.
			return payload.get("practice_repair", false) and _take_first(event, _is_plain_stop)
		&"stop_run_changed":
			if bool(payload.get("run", false)):
				return _restart_attempt(store, safety, payload)
			return _take_first(event, _is_plain_stop)
		&"mechanic_stop_switch_changed":
			if bool(payload.get("on", true)):
				return false
			return _take_first(event, _is_plain_stop)
		&"controller_reset":
			return _take_first(event, func(_t: Dictionary) -> bool: return true)
		&"switch_changed":
			return _return_home(store)
		&"nexgen_power_changed":
			var powered: bool = bool(payload.get("on", true))
			return _take_first(event, func(t: Dictionary) -> bool: return (str(t["to"]) == STATE_POWERED_OFF) != powered)
		&"diagnostic_mode_changed":
			var entering: bool = StringName(str(payload.get("mode", ""))) == MODE_MACHINE_CYCLING
			var matches: Callable = func(t: Dictionary) -> bool: return (str(t["to"]) == "machine_cycling_diagnostics") == entering
			if entering and safety != null and safety.mechanic_stop_switch_off and _transitions_from(event).any(matches):
				last_refusal_reason = "the rear mechanic's stop switch is not on, so the pinsetter does not turn on for Machine Cycling diagnostics (GS-Series Operations and Service Manual p.3-29)"
				return false
			return _take_first(event, matches)
	return false


func _restart_attempt(store: ComponentStore, safety: SafetyState, payload: Dictionary) -> bool:
	last_refusal_reason = ""
	var restart: Dictionary = {}
	var refusals: Array = []
	for t: Dictionary in _transitions_from(&"stop_run_changed"):
		if t["transition_id"] == "retry_j1" and not payload.get("retry_j1", false):
			continue
		# Earlier recordings used a dedicated key marker for a BA jam.
		if t["transition_id"] == "retry_fault" and not (payload.get("retry_fault", false) or payload.get("retry_ba", false)):
			continue
		if str(t["to"]) == "running":
			restart = t
		elif state_kind(StringName(str(t["to"]))) == "invalid":
			refusals.append(t)
	if restart.is_empty():
		if String(state) == STATE_POWERED_OFF:
			last_refusal_reason = "the Nexgen box has no power: restart the Safety Power Controller first (bb_om_47_902005_gbr p.17)"
			return false
		last_refusal_reason = "no restart from state '%s'" % state
		return false
	var guard: Variant = restart.get("guard")
	var guard_holds: bool = not (guard is Dictionary) or Predicate.evaluate(guard, store, safety)
	if not guard_holds and store.get_field(NexgenCycle.SWEEP, ComponentStore.FIELD_MECHANICAL) != "out_of_adjustment":
		guard_holds = (resume_axis == NexgenCycle.TABLE and _closed(store, NexgenCycle.SM)) \
			or (resume_axis == NexgenCycle.SWEEP and _closed(store, NexgenCycle.A))
	if guard_holds and not safety.mechanic_stop_switch_off:
		_take(restart)
		return true
	if guard_holds:
		last_refusal_reason = "the rear mechanic's stop switch is not on, so the pinsetter does not turn on (GS-TS-47-902739-000 p.6-14, problem 3, cause 4)"
		return false
	# A partially repositioned sweep can be discovered after an operator
	# stop or power restoration as well as a fault stop. Apply the same
	# Table 6-2 signatures to the actual RUN input for this failed clear.
	if refusals.is_empty() and store.get_field(NexgenCycle.SWEEP, ComponentStore.FIELD_MECHANICAL) == "out_of_adjustment":
		for candidate: Dictionary in _transitions:
			if candidate["from"] == "clearing" and state_kind(StringName(candidate["to"])) == "invalid":
				refusals.append(candidate)
	for t: Dictionary in refusals:
		var target: Dictionary = _states.get(str(t["to"]), {})
		if signature_holds(target.get("switch_signature", {}), _switch_map, store):
			last_refusal_reason = "invalid machine state: %s (GS-TS-47-902739-000 p.6-6, Table 6-2)" % str(t["to"])
			_take(t)
			return true
	last_refusal_reason = "the table is not up (A) or the sweep is not forward (SM), and the switch states match no invalid state of Table 6-2 (GS-TS-47-902739-000 p.6-6; restart guard: data/machine_states.json, gameplay_assumption; see ADR 0003)"
	return false


func _return_home(store: ComponentStore) -> bool:
	if state_kind() != "invalid":
		return false
	var entry: Dictionary = _states.get(String(state), {})
	if signature_holds(entry.get("switch_signature", {}), _switch_map, store):
		return false
	return _take_first(&"switch_changed", func(_t: Dictionary) -> bool: return true)


func _is_plain_stop(t: Dictionary) -> bool:
	return not t.has("guard") and state_kind(StringName(str(t["to"]))) != "invalid" and str(t["to"]) != "running"


func _transitions_from(event: StringName) -> Array:
	var result: Array = []
	for t: Dictionary in _transitions:
		if str(t["from"]) == String(state) and str(t["trigger_event"]) == String(event):
			result.append(t)
	return result


func _take_first(event: StringName, accept: Callable) -> bool:
	for t: Dictionary in _transitions_from(event):
		if bool(accept.call(t)):
			_take(t)
			return true
	return false


func _take(t: Dictionary) -> void:
	var from_state: StringName = state
	var to_state: StringName = StringName(str(t["to"]))
	last_transition = {
		"from": String(from_state),
		"source": t.get("source", "TODO(UNVERIFIED)"),
		"to": String(to_state),
		"transition_id": str(t["transition_id"]),
		"trigger_event": str(t["trigger_event"]),
	}
	state = to_state
	if from_state != to_state:
		machine_state_changed.emit(from_state, to_state)


func snapshot() -> Dictionary:
	return {
		"last_refusal_reason": last_refusal_reason,
		"last_transition": last_transition.duplicate(true),
		"state": String(state),
	}
