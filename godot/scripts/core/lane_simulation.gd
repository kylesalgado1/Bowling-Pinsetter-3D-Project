class_name LaneSimulation
extends RefCounted
## Facade of the logic core for one lane's pinsetter. It owns the component store, the sensor
## model, safety, the fault engine, the diagnostic engine, the state machine and the repair
## validator, accepts the input events of docs/EVENTS.md and emits the "Core -> scenes" signals.
##
## Pipeline per event (SPEC section 10): input -> safety / sensors / state machine / fault engine
## -> root conditions -> SensorModel recomputes every reading -> DiagnosticEngine derives the code
## -> the CPU stops (cpu_stop) when a code is derived while running.
## Everything is deterministic given (seed, mode, initial_state, event_log): replay() rebuilds an
## identical simulation.
##
## Entry points: handle_event (input events), force_fault (developer hook) and inject_incident
## (customer incidents, SPEC section 9). FaultEngine.inject is internal: call inject_incident so
## the incident is logged, replayed, revealed and settled like every other input.
##
## Signal delivery and re-entrancy: every "Core -> scenes" signal is buffered while an input is
## processed and flushed once that input has fully settled, so a listener always sees a
## consistent simulation (fault_raised arrives after the CPU stop and the trouble light, as
## docs/EVENTS.md defines it). A call to handle_event / force_fault / inject_incident made from a
## listener is queued and processed after the current input, in call order; event_log records
## inputs in processing order, so replay() reproduces a run with re-entrant listeners.
##
## A new case resets verification_status to "none" silently: docs/EVENTS.md lists only pending,
## passed and failed for verification_changed (contract question raised with Kyle).
##
## Scoring (frame_scored) is a separate class and is not forwarded here.
## motion_commanded is part of the contract but the core commands no motion yet: the operating
## cycle that would order sweep/table/tong motions is TODO(UNVERIFIED) (docs/MACHINE_STATES.md).

signal machine_state_changed(from_state: StringName, to_state: StringName)
signal component_state_changed(id: StringName, field: StringName, value: Variant)
signal motion_commanded(component_id: StringName, action: StringName)
signal fault_raised(code: String)
signal display_changed(code: String)
signal trouble_light_changed(on: bool)
signal interaction_result(component_id: StringName, interaction: StringName, allowed: bool, reason: String)
signal repair_step_validated(procedure_id: StringName, step_id: StringName)
signal verification_changed(code: String, status: StringName)

## Input events of docs/EVENTS.md (Physics -> core, Sensors and timers -> core, Operator -> core):
## event -> {payload key: Variant type} in contract order.
const INPUT_EVENTS: Dictionary = {
	&"ball_released": {"ball_id": TYPE_STRING_NAME, "weight_lb": TYPE_FLOAT},
	&"foul_detected": {},
	&"gutter_entered": {"side": TYPE_STRING_NAME},
	&"ball_detected": {},
	&"pins_settled": {"standing_mask": TYPE_INT},
	&"ball_returned": {"ball_id": TYPE_STRING_NAME},
	&"switch_changed": {"component_id": TYPE_STRING_NAME, "closed": TYPE_BOOL},
	&"pin_count_pulsed": {},
	&"elevator_pulsed": {},
	&"pin_loaded": {"position": TYPE_INT},
	&"motion_completed": {"component_id": TYPE_STRING_NAME, "action": TYPE_STRING_NAME},
	&"motion_blocked": {"component_id": TYPE_STRING_NAME, "blocker_id": TYPE_STRING_NAME},
	&"timer_expired": {"timer_id": TYPE_STRING_NAME},
	&"stop_run_changed": {"run": TYPE_BOOL},
	&"mechanic_stop_switch_changed": {"on": TYPE_BOOL},
	&"controller_reset": {},
	&"diagnostic_mode_changed": {"mode": TYPE_STRING_NAME, "enable_50_err": TYPE_BOOL},
	&"component_interacted": {"component_id": TYPE_STRING_NAME, "interaction": TYPE_STRING_NAME, "tool": TYPE_STRING_NAME},
}
## gameplay_assumption: the operating cycle is undocumented (TODO(UNVERIFIED)), so faults are
## evaluated on these machine events only (SPEC section 8 step 1: never per frame).
const EVALUATION_EVENTS: Array[StringName] = [&"ball_detected", &"pins_settled", &"motion_completed"]
## Watchdog timers docs/EVENTS.md names (pp.6-5, 6-8, 6-12). Accepted and logged; the timer codes
## (01-10, EJ, EL) are not modelled yet (their operating cycle is TODO(UNVERIFIED)).
const TIMER_IDS: Array[StringName] = [&"pin_load_90s", &"elevator_pulse_6s", &"pin_count_closed_5s"]
const GUTTER_SIDES: Array[StringName] = [&"left", &"right"]
const DIAGNOSTIC_MODES: Array[StringName] = [MachineStateMachine.MODE_MACHINE_CYCLING, MachineStateMachine.MODE_OFF]
const DEVELOPER_FORCE_FAULT: String = "force_fault"
## event_log marker of a customer incident: {"event": "incident", "incident": true, "payload":
## {"code", "cause_id", "variant_index"}} with the arguments as requested (an unspecified cause or
## variant is drawn from the seeded RNG again on replay, so the RNG stream stays identical).
const INCIDENT_EVENT: String = "incident"

var data: CoreData
var rng_seed: int = 0
var mode: StringName = &"center_operations"
var initial_state: StringName = &"running"
var store: ComponentStore
var sensors: SensorModel
var safety: SafetyState
var faults: FaultEngine
var diagnostics: DiagnosticEngine
var state_machine: MachineStateMachine
var validator: RepairValidator
## Flashing red trouble light on top of the elevator assembly (p.6-3).
var trouble_light: bool = false
## Accepted inputs in order: {"event": String, "payload": Dictionary} (deep copies). Developer
## hooks are logged as {"event": "force_fault", "developer": true, "payload": {...}}.
var event_log: Array = []
## Every FaultEngine evaluation (hidden; FaultDraw.to_dict()).
var draw_log: Array = []
var last_draw: FaultDraw = null
## The last inject_incident draw (ok or refused), null before any incident.
var last_incident: FaultDraw = null
var last_interaction: InteractionResult = null
## Why the last handle_event call was rejected ("" when accepted).
var last_event_error: String = ""

var _evaluation_states: PackedStringArray = PackedStringArray()
var _known_case: int = 0
## True while an input is processed (including the signal flush that follows it).
var _processing: bool = false
## Inputs waiting to be processed: event_log-shaped entries, in call order.
var _pending: Array = []
## Buffered outgoing signals: [signal name, args] in emission order.
var _outbox: Array = []
## The incident entry a top-level inject_incident call waits for, and whether it was applied.
var _awaited_incident: Dictionary = {}
var _awaited_ok: bool = false


func _init(core_data: CoreData, seed_value: int, game_mode: StringName = &"center_operations", start_state: StringName = &"running") -> void:
	data = core_data
	rng_seed = seed_value
	mode = game_mode
	initial_state = start_state
	store = ComponentStore.new(data.components)
	sensors = SensorModel.new(store)
	safety = SafetyState.new()
	faults = FaultEngine.new(data, seed_value, game_mode)
	diagnostics = DiagnosticEngine.new(data)
	state_machine = MachineStateMachine.new(data, start_state)
	validator = RepairValidator.new(data)
	for code: String in data.code_order:
		var entry: Dictionary = data.error_codes[code]
		for state_id: Variant in entry.get("eligible_states", []):
			if not _evaluation_states.has(str(state_id)):
				_evaluation_states.append(str(state_id))
	# Bound methods, not lambdas: a lambda capturing self would make a reference cycle.
	store.component_state_changed.connect(_on_component_state_changed)
	diagnostics.display_changed.connect(_on_display_changed)
	validator.repair_step_validated.connect(_on_repair_step_validated)
	validator.verification_changed.connect(_on_verification_changed)
	state_machine.machine_state_changed.connect(_on_machine_state_changed)
	sensors.recompute()
	diagnostics.refresh(store, state_machine.state)


## Rebuilds a simulation from its seed, mode, initial state and event log.
static func replay(core_data: CoreData, seed_value: int, game_mode: StringName, start_state: StringName, entries: Array) -> LaneSimulation:
	var sim: LaneSimulation = LaneSimulation.new(core_data, seed_value, game_mode, start_state)
	for entry_variant: Variant in entries:
		var entry: Dictionary = entry_variant
		var payload: Dictionary = entry.get("payload", {})
		if bool(entry.get("developer", false)) and str(entry.get("event", "")) == DEVELOPER_FORCE_FAULT:
			sim.force_fault(str(payload["code"]), str(payload["cause_id"]), int(payload["variant_index"]))
		elif bool(entry.get("incident", false)) and str(entry.get("event", "")) == INCIDENT_EVENT:
			sim.inject_incident(str(payload["code"]), str(payload["cause_id"]), int(payload["variant_index"]))
		else:
			sim.handle_event(StringName(str(entry.get("event", ""))), payload)
	return sim


## The input event names this facade accepts (docs/EVENTS.md input tables).
static func input_event_names() -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for event: StringName in INPUT_EVENTS:
		result.append(String(event))
	return result


func state() -> StringName:
	return state_machine.state


func displayed_code() -> String:
	return diagnostics.displayed_code


## Accepts one input event. Invalid events/payloads are rejected (push_error, not logged).
func handle_event(event: StringName, payload: Dictionary = {}) -> void:
	last_event_error = ""
	if not INPUT_EVENTS.has(event):
		_reject("unknown input event '%s'" % event)
		return
	var normalized: Dictionary = _normalize_payload(event, payload)
	if not last_event_error.is_empty():
		push_error("LaneSimulation: " + last_event_error)
		return
	_enqueue({"event": String(event), "payload": normalized.duplicate(true)})


## Developer hook (SPEC section 8: forced codes and causes): the next evaluation event raises
## this code if it is eligible. Logged so replay reproduces it. Returns false (faults.last_error
## set) for an unknown code, cause or variant.
func force_fault(code: String, cause_id: String = "", variant_index: int = -1) -> bool:
	var problem: String = faults.check_choice(code, cause_id, variant_index)
	if not problem.is_empty():
		faults.last_error = problem
		return false
	_enqueue({
		"event": DEVELOPER_FORCE_FAULT,
		"developer": true,
		"payload": {"code": code, "cause_id": cause_id, "variant_index": variant_index},
	})
	return true


## Customer incident (SPEC section 9, ADR 0001): the same eligibility and apply path as a random
## fault, applied now; the readings are recomputed and a derived code stops the CPU at once. An
## empty cause_id / variant -1 is drawn from the seeded RNG. Refused incidents (unknown choice or
## not eligible: last_event_error says why) change nothing and are not logged. Called from a
## signal listener the incident is queued: it returns true and last_incident holds the outcome.
func inject_incident(code: String, cause_id: String = "", variant_index: int = -1) -> bool:
	last_event_error = ""
	var problem: String = faults.check_choice(code, cause_id, variant_index)
	if not problem.is_empty():
		last_event_error = "incident refused: " + problem
		return false
	var queued: bool = _processing
	var entry: Dictionary = {
		"event": INCIDENT_EVENT,
		"incident": true,
		"payload": {"code": code, "cause_id": cause_id, "variant_index": variant_index},
	}
	if not queued:
		_awaited_incident = entry
		_awaited_ok = false
	_enqueue(entry)
	# Not last_incident: a listener may queue another incident while this call drains the queue.
	return true if queued else _awaited_ok


## The assistant context snapshot for this lane (AssistanceFilter whitelist).
func context_snapshot(level: StringName, reveal_toggle: bool, scene_info: Dictionary = {}) -> Dictionary:
	return AssistanceFilter.build(level, reveal_toggle, state_machine.state, trouble_light, store, safety, diagnostics, validator, data.doc_ids, scene_info)


## Everything that defines the simulation's state, deterministic, for replay comparison.
func snapshot() -> Dictionary:
	return {
		"components": store.snapshot(),
		"diagnostics": {"hidden": diagnostics.hidden_state(), "visible": diagnostics.visible_state()},
		"display": diagnostics.displayed_code,
		"draws": draw_log.duplicate(true),
		"event_count": event_log.size(),
		"faults": faults.snapshot(),
		"machine": state_machine.snapshot(),
		"reported_switches": sensors.snapshot(),
		"safety": safety.snapshot(),
		"trouble_light": trouble_light,
		"validator": validator.snapshot(),
	}


## Queues one input; processes the queue unless an input is already being processed (a call from
## a signal listener), in which case the outer call drains it after the current input.
func _enqueue(entry: Dictionary) -> void:
	_pending.append(entry)
	if _processing:
		return
	_processing = true
	while not _pending.is_empty():
		var next: Dictionary = _pending.pop_front()
		_run(next)
		_flush_signals()
	_processing = false


## Processes one queued input and logs it (in processing order) when it is accepted.
func _run(entry: Dictionary) -> void:
	var event: String = str(entry["event"])
	var payload: Dictionary = entry["payload"]
	if bool(entry.get("developer", false)) and event == DEVELOPER_FORCE_FAULT:
		if faults.force_next(str(payload["code"]), str(payload["cause_id"]), int(payload["variant_index"])):
			event_log.append(entry)
		return
	if bool(entry.get("incident", false)) and event == INCIDENT_EVENT:
		_run_incident(entry)
		return
	event_log.append(entry)
	_dispatch(StringName(event), payload)
	_settle()


func _run_incident(entry: Dictionary) -> void:
	var payload: Dictionary = entry["payload"]
	var code: String = str(payload["code"])
	var draw: FaultDraw = faults.inject(code, str(payload["cause_id"]), int(payload["variant_index"]), state_machine.state, store, safety)
	last_incident = draw
	if is_same(entry, _awaited_incident):
		_awaited_ok = draw.ok
	if not draw.ok:
		last_event_error = "incident refused: " + draw.error
		return
	last_draw = draw
	event_log.append(entry)
	draw_log.append(draw.to_dict())
	diagnostics.set_actual_fault(faults.active_fault_for(draw.code))
	_settle()


## Buffers an outgoing signal while an input is processed; emits at once otherwise.
func _post(signal_name: StringName, args: Array) -> void:
	if not _processing:
		_emit(signal_name, args)
		return
	_outbox.append([signal_name, args])


func _flush_signals() -> void:
	while not _outbox.is_empty():
		var item: Array = _outbox.pop_front()
		_emit(item[0], item[1])


func _emit(signal_name: StringName, args: Array) -> void:
	var call_args: Array = [signal_name]
	call_args.append_array(args)
	Callable(self, &"emit_signal").callv(call_args)


func _dispatch(event: StringName, payload: Dictionary) -> void:
	match event:
		&"ball_detected", &"pins_settled", &"motion_completed":
			_evaluate_faults(event)
		&"switch_changed":
			sensors.report_switch(payload["component_id"], bool(payload["closed"]))
			state_machine.handle(event, payload, store, safety)
		&"stop_run_changed":
			var run: bool = bool(payload["run"])
			safety.set_flag(SafetyState.FLAG_STOP_RUN_AT_STOP, not run)
			if run:
				_restart_attempt(payload)
			else:
				state_machine.handle(event, payload, store, safety)
		&"mechanic_stop_switch_changed":
			safety.set_flag(SafetyState.FLAG_MECHANIC_STOP_SWITCH_OFF, not bool(payload["on"]))
			state_machine.handle(event, payload, store, safety)
		&"controller_reset":
			state_machine.handle(event, payload, store, safety)
			diagnostics.on_controller_reset()
		&"diagnostic_mode_changed":
			# gameplay_assumption: diagnostic_mode mirrors the state, on only while the machine is in
			# Machine Cycling diagnostics (entering is only possible from stopped_by_operator).
			state_machine.handle(event, payload, store, safety)
			safety.set_diagnostics(state_machine.state == &"machine_cycling_diagnostics", bool(payload["enable_50_err"]))
		&"component_interacted":
			_interact(payload["component_id"], payload["interaction"], payload["tool"])
		_:
			# ball_released, foul_detected, gutter_entered, ball_returned (scoring / scenes),
			# pin_count_pulsed, elevator_pulsed, pin_loaded, motion_blocked, timer_expired:
			# accepted and logged. Their pinsetter effects need the operating cycle, which is
			# TODO(UNVERIFIED), so the core does not act on them yet.
			pass


## SPEC section 8 on a machine event, only in states some code lists as eligible.
func _evaluate_faults(event: StringName) -> void:
	if not _evaluation_states.has(String(state_machine.state)):
		return
	var draw: FaultDraw = faults.evaluate(event, state_machine.state, faults.active_codes(), store, safety)
	last_draw = draw
	draw_log.append(draw.to_dict())
	if draw.ok and not draw.code.is_empty():
		var fault: ActiveFault = faults.apply(draw, store)
		if fault != null:
			diagnostics.set_actual_fault(fault)


## STOP/RUN to RUN (p.6-6 step 5) is the test cycle: on a restart the CPU re-reads the switches,
## the repaired code is verified, and an unresolved fault is derived again and stops the machine
## (gameplay_assumption: the momentary pass through running; p.6-14 problem 3 cause 1 says the
## pinsetter does not turn on while TS1/TS2 is actuated, which the contract has no transition for).
func _restart_attempt(payload: Dictionary) -> void:
	var from_state: StringName = state_machine.state
	diagnostics.on_restart_attempt()
	if not state_machine.handle(&"stop_run_changed", payload, store, safety):
		return
	if state_machine.state != &"running" or from_state == &"running":
		return
	sensors.recompute()
	if diagnostics.is_case_open():
		var status: StringName = validator.verify(diagnostics.case_code, store, safety)
		diagnostics.set_verification_status(status)
	# A repaired fault is resolved whether or not another code is derived now (an unrepaired one
	# keeps an effect, so it stays active). _settle re-points actual_fault afterwards.
	faults.resolve(store)
	var raised: String = diagnostics.refresh(store, state_machine.state)
	if not raised.is_empty():
		_stop_for(raised)
		return
	if diagnostics.is_case_open():
		diagnostics.close_case()
	# gameplay_assumption: the trouble light goes off once the machine runs again without a code
	# (p.6-3 documents only that the CPU stop turns it on).
	_set_trouble_light(false)


func _interact(component_id: StringName, interaction: StringName, tool: StringName) -> void:
	var code: String = diagnostics.case_code if diagnostics.is_case_open() else diagnostics.derived_code
	var result: InteractionResult = validator.attempt(component_id, interaction, tool, code, store, safety, diagnostics, sensors)
	last_interaction = result
	if result.allowed and not result.procedure_id.is_empty():
		# A performed repair changed these root conditions (validated or not): later observations
		# of them show the repair, not the fault's evidence.
		diagnostics.note_repair(component_id, RepairValidator.effect_fields(interaction))
	if result.validated:
		# gameplay_assumption: a validated repair step leaves verification "pending" until the
		# test cycle (the next restart attempt) runs verify().
		diagnostics.set_verification_status(DiagnosticEngine.STATUS_PENDING)
		_post(&"verification_changed", [code, DiagnosticEngine.STATUS_PENDING])
	if diagnostics.is_case_open():
		# A closed case keeps the progress it ended with.
		diagnostics.repair_progress = validator.repair_progress(code)
	_post(&"interaction_result", [component_id, interaction, result.allowed, result.reason])


## After every event: recompute readings, derive the code, stop the CPU on a raise, keep the
## hidden actual fault in step with the active faults and the case.
func _settle() -> void:
	sensors.recompute()
	var raised: String = diagnostics.refresh(store, state_machine.state)
	if not raised.is_empty():
		_stop_for(raised)
	if diagnostics.actual_fault != null and not faults.active_faults.has(diagnostics.actual_fault):
		diagnostics.set_actual_fault(null)
	if diagnostics.case_number != _known_case:
		_known_case = diagnostics.case_number
		validator.reset_progress()
		# The actual fault behind the new case, or null when no applied fault has that code (for
		# example a code derived from a scene-reported switch).
		diagnostics.set_actual_fault(faults.active_fault_for(diagnostics.case_code))
		diagnostics.repair_progress = validator.repair_progress(diagnostics.case_code)


## The CPU stop for a derived code (cpu_stop / diagnostics_detect_stop), then fault_raised: the
## signal follows the stop, as docs/EVENTS.md defines it.
func _stop_for(raised: String) -> void:
	state_machine.handle(&"fault_raised", {"code": raised}, store, safety)
	diagnostics.refresh(store, state_machine.state)
	_post(&"fault_raised", [raised])


func _on_component_state_changed(id: StringName, field: StringName, value: Variant) -> void:
	_post(&"component_state_changed", [id, field, value])


func _on_display_changed(code: String) -> void:
	_post(&"display_changed", [code])


func _on_repair_step_validated(procedure_id: StringName, step_id: StringName) -> void:
	_post(&"repair_step_validated", [procedure_id, step_id])


func _on_verification_changed(code: String, status: StringName) -> void:
	_post(&"verification_changed", [code, status])


func _on_machine_state_changed(from_state: StringName, to_state: StringName) -> void:
	if from_state == &"machine_cycling_diagnostics":
		safety.set_diagnostics(false, safety.enable_50_err)
	# p.6-3: the CPU stop turns on the flashing red trouble light on the elevator assembly.
	if to_state == &"stopped_fault":
		_set_trouble_light(true)
	_post(&"machine_state_changed", [from_state, to_state])


func _set_trouble_light(on: bool) -> void:
	if trouble_light == on:
		return
	trouble_light = on
	_post(&"trouble_light_changed", [on])


func _normalize_payload(event: StringName, payload: Dictionary) -> Dictionary:
	var spec: Dictionary = INPUT_EVENTS[event]
	var result: Dictionary = {}
	for key: Variant in payload:
		if not spec.has(str(key)):
			_fail("event '%s' has no payload key '%s'" % [event, str(key)])
			return {}
	for key: String in spec:
		if not payload.has(key) and not payload.has(StringName(key)):
			_fail("event '%s' needs payload key '%s'" % [event, key])
			return {}
		var raw: Variant = payload[key] if payload.has(key) else payload[StringName(key)]
		var value: Variant = _coerce(raw, int(spec[key]))
		if value == null:
			_fail("event '%s': '%s' must be %s, got %s" % [event, key, type_string(int(spec[key])), type_string(typeof(raw))])
			return {}
		result[key] = value
	var problem: String = _check_values(event, result)
	if not problem.is_empty():
		_fail(problem)
		return {}
	return result


func _check_values(event: StringName, payload: Dictionary) -> String:
	match event:
		&"gutter_entered":
			if not GUTTER_SIDES.has(payload["side"]):
				return "gutter_entered: side must be left or right"
		&"pins_settled":
			var mask: int = payload["standing_mask"]
			if mask < 0 or mask > 1023:
				return "pins_settled: standing_mask must be in 0..1023"
		&"pin_loaded":
			var position: int = payload["position"]
			if position < 1 or position > 10:
				return "pin_loaded: position must be in 1..10"
		&"switch_changed":
			if not store.is_switch(payload["component_id"]):
				return "switch_changed: '%s' is not a switch or sensor" % payload["component_id"]
		&"motion_completed", &"motion_blocked":
			if not store.has_component(payload["component_id"]):
				return "%s: unknown component '%s'" % [event, payload["component_id"]]
			if event == &"motion_blocked":
				var blocker: StringName = payload["blocker_id"]
				if not blocker.is_empty() and not store.has_component(blocker):
					return "motion_blocked: unknown blocker '%s'" % blocker
		&"timer_expired":
			if not TIMER_IDS.has(payload["timer_id"]):
				return "timer_expired: unknown timer '%s'" % payload["timer_id"]
		&"diagnostic_mode_changed":
			if not DIAGNOSTIC_MODES.has(payload["mode"]):
				return "diagnostic_mode_changed: mode must be machine_cycling or off"
	return ""


## String is accepted for StringName and int for float; anything else must match exactly.
static func _coerce(value: Variant, type: int) -> Variant:
	match type:
		TYPE_STRING_NAME:
			if value is StringName:
				return value
			if value is String:
				return StringName(value)
		TYPE_FLOAT:
			if value is float or value is int:
				return float(value)
		TYPE_INT:
			if value is int:
				return value
			if value is float and is_equal_approx(float(value), roundf(float(value))):
				return int(value)
		TYPE_BOOL:
			if value is bool:
				return value
	return null


func _fail(message: String) -> void:
	if last_event_error.is_empty():
		last_event_error = message


func _reject(message: String) -> void:
	last_event_error = message
	push_error("LaneSimulation: " + message)
