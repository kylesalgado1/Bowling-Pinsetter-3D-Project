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
## - diagnostic_mode_changed {mode}: enter_diagnostics / leave_diagnostics. Their sources are
##   TODO(UNVERIFIED) in the data (the Nexgen section is not available). The mode names
##   &"machine_cycling" (enter) and &"off" (leave) are a gameplay_assumption. Entering is refused
##   while the rear mechanic's stop switch is off (gameplay_assumption by analogy with p.6-14,
##   problem 3, cause 4: the pinsetter does not turn on), with last_refusal_reason set.
## - nexgen_power_changed {on}: GS-X Safety Power Controller (docs/adr/0006). on: false from any
##   state -> powered_off (the Nexgen has no power, bb_om_47_902005_gbr p.15-16); on: true from
##   powered_off -> power_failure (PF, OM Table 1 p.46; "a PF code that must be cleared before the
##   machine will turn on", OSM 1-10). From power_failure, STOP/RUN to RUN is the restart
##   (clear_power_failure, same guard as restart) only when the switch was at STOP: toggling off
##   then on clears PF (OM p.35, p.36 step 6); LaneSimulation refuses a RUN that was not preceded
##   by STOP (last_refusal_reason).
## The running sub-phases (waiting_for_ball, ready_to_sweep, table_lowered, table_home) have no
## transitions: their order is TODO(UNVERIFIED) and none are invented here.

signal machine_state_changed(from_state: StringName, to_state: StringName)

const MODE_MACHINE_CYCLING: StringName = &"machine_cycling"
const MODE_OFF: StringName = &"off"
const STATE_POWERED_OFF: String = "powered_off"
const STATE_POWER_FAILURE: String = "power_failure"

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


## Handles one event. Returns true when a transition was taken (a self-loop counts).
func handle(event: StringName, payload: Dictionary, store: ComponentStore, safety: SafetyState) -> bool:
	match event:
		&"fault_raised":
			return _take_first(event, func(_t: Dictionary) -> bool: return true)
		&"stop_run_changed":
			if bool(payload.get("run", false)):
				return _restart_attempt(store, safety)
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
				last_refusal_reason = "the rear mechanic's stop switch is not on, so the pinsetter does not turn on for Machine Cycling diagnostics (gameplay_assumption, by analogy with GS-TS-47-902739-000 p.6-14, problem 3, cause 4)"
				return false
			return _take_first(event, matches)
	return false


func _restart_attempt(store: ComponentStore, safety: SafetyState) -> bool:
	last_refusal_reason = ""
	var restart: Dictionary = {}
	var refusals: Array = []
	for t: Dictionary in _transitions_from(&"stop_run_changed"):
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
	if guard_holds and not safety.mechanic_stop_switch_off:
		_take(restart)
		return true
	if guard_holds:
		last_refusal_reason = "the rear mechanic's stop switch is not on, so the pinsetter does not turn on (GS-TS-47-902739-000 p.6-14, problem 3, cause 4)"
		return false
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
