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
## Entry points: handle_event (input events), force_fault / force_variant (developer hook),
## inject_incident / inject_variant (customer incidents, SPEC section 9) and advance_time (the
## injected clock of the watchdog timers, docs/adr/0005). FaultEngine.inject is internal: call
## inject_incident so the incident is logged, replayed, revealed and settled like every other input.
##
## Time (docs/adr/0005): the core never reads a frame clock. advance_time(seconds) moves this
## lane's clock in whole milliseconds; the watchdog timers (ControllerMonitors: EL 5.0 s, EJ 6.0 s)
## and the BA reset wait (AcceleratorLink: 5 s with both lanes off) step to each deadline exactly,
## so one long advance equals many short ones. It is logged as {"event": "advance_time",
## "clock": true, "payload": {"ms": int}} and replayed. Scenes feed it (and elevator_pulsed while
## the elevator turns); without it no timer code is ever raised.
##
## Lane pair (BA): the ball accelerator is shared by the two pinsetters of a pair. A solo lane
## has a one-slot AcceleratorLink (its partner is not simulated); LanePair builds two lanes on one
## two-slot link, owns the clock and keeps both lanes settled.
##
## GS-X Safety Power Controller (docs/adr/0006, 2026-12-11, Kyle approved): the simulated machine
## is a GS-X with Advanced (CE) guarding. A solo lane owns a one-slot SafetyPowerController;
## LanePair shares a two-slot one. The operator events (main power switch, lockout, restart,
## photosensor restart, e-stop) drive it; the interlocks and the photo sensor are switches
## (switch_changed) whose readings each lane pushes to it. When the contactors drop out the lane
## takes nexgen_power_changed {on: false} (powered_off: no display, CPU stop reason lost, BA latch
## lost); when they close again it takes {on: true} (power_failure, display PF) and STOP/RUN off
## then on clears PF and restarts. Neither a restart of the controller nor the PF toggle changes a
## root condition: an unrepaired cause is derived again after the restart.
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
## Motion clips are initiated in the scene. NexgenCycle samples their contacts.

signal machine_state_changed(from_state: StringName, to_state: StringName)
signal component_state_changed(id: StringName, field: StringName, value: Variant)
signal motion_commanded(component_id: StringName, action: StringName)
signal fault_raised(code: String)
signal display_changed(code: String)
signal trouble_light_changed(on: bool)
signal interaction_result(component_id: StringName, interaction: StringName, allowed: bool, reason: String)
signal repair_step_validated(procedure_id: StringName, step_id: StringName)
signal verification_changed(code: String, status: StringName)
signal nexgen_power_changed(on: bool)
signal safety_controller_changed(power_on: bool, ready_for_restart: bool, restart_photosensors: bool)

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
	&"motion_sampled": {"component_id": TYPE_STRING_NAME, "action": TYPE_STRING_NAME, "phase": TYPE_INT, "travel": TYPE_INT, "stalled": TYPE_BOOL},
	&"motion_completed": {"component_id": TYPE_STRING_NAME, "action": TYPE_STRING_NAME},
	&"motion_blocked": {"component_id": TYPE_STRING_NAME, "blocker_id": TYPE_STRING_NAME},
	&"timer_expired": {"timer_id": TYPE_STRING_NAME},
	&"stop_run_changed": {"run": TYPE_BOOL},
	&"mechanic_stop_switch_changed": {"on": TYPE_BOOL},
	&"controller_reset": {},
	&"diagnostic_mode_changed": {"mode": TYPE_STRING_NAME, "enable_50_err": TYPE_BOOL},
	&"component_interacted": {"component_id": TYPE_STRING_NAME, "interaction": TYPE_STRING_NAME, "tool": TYPE_STRING_NAME},
	&"main_power_switch_changed": {"on": TYPE_BOOL},
	&"main_power_lockout_changed": {"locked": TYPE_BOOL},
	&"safety_restart_pressed": {},
	&"photosensor_restart_pressed": {},
	&"emergency_stop_changed": {"pressed": TYPE_BOOL},
}
## Lane-addressed commands can carry extra typed metadata. Leave it
## absent in legacy logs and the regular EventBus signal.
const OPTIONAL_INPUT_FIELDS: Dictionary = {
	&"motion_sampled": {"lift_bind": TYPE_BOOL, "reverse_ms": TYPE_INT, "tong_open": TYPE_BOOL, "fingers": TYPE_INT},
	&"switch_changed": {"rod_contact": TYPE_BOOL},
	&"motion_completed": {"manual": TYPE_BOOL, "excursion": TYPE_INT, "endpoint": TYPE_INT},
	&"motion_blocked": {"lane_only": TYPE_BOOL, "return_object": TYPE_STRING_NAME, "ball_against_pin": TYPE_BOOL,
		"guard_resisted": TYPE_BOOL, "elevator_resisted": TYPE_BOOL,
		"shark_occupied": TYPE_INT, "shark_departed": TYPE_INT, "drive_resisted": TYPE_BOOL, "distributor_stopped": TYPE_BOOL},
	&"component_interacted": {"shark_slot": TYPE_INT, "practice_safety": TYPE_BOOL, "elevator_grip": TYPE_BOOL},
	&"stop_run_changed": {"pin_supply_available": TYPE_BOOL, "switch_only": TYPE_BOOL, "practice_safety": TYPE_BOOL,
			"retry_j1": TYPE_BOOL, "retry_ba": TYPE_BOOL, "retry_fault": TYPE_BOOL},
}
## gameplay_assumption: faults are
## evaluated on these machine events only (SPEC section 8 step 1: never per frame).
const EVALUATION_EVENTS: Array[StringName] = [&"ball_detected", &"pins_settled", &"motion_completed"]
## Watchdog timers docs/EVENTS.md names (pp.6-5, 6-8, 6-12). The core runs elevator_pulse_6s (EJ)
## and pin_count_closed_5s (EL) itself (ControllerMonitors, fed by advance_time).
## Keep pin_load_90s as a legacy input for replay. A timer_expired event sent by
## a scene is accepted and logged but never raises a code: the core owns its timers.
const TIMER_IDS: Array[StringName] = [&"pin_load_90s", &"pin_load_40s", &"pin_detection_40s", &"elevator_pulse_6s", &"pin_count_closed_5s"]
## event_log marker of a clock advance: {"event": "advance_time", "clock": true, "payload": {"ms"}}.
const CLOCK_EVENT: String = "advance_time"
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
## 0 = intact jam (or no jam). A player's first grab removes slot 1 or 2 only.
## Recorded in the lane log so loading a half-cleared EL restores the remaining pin.
var removed_shark_slot: int = 0
var store: ComponentStore
const ServiceCircuit := preload("res://scripts/core/service_circuit.gd")
var service: ServiceCircuit
var counted_pins := 0


var sensors: SensorModel
var safety: SafetyState
var faults: FaultEngine
## Each machine owns a configured opportunity stream and private history.
var probabilities := MachineProbabilities.new()
var diagnostics: DiagnosticEngine
var state_machine: MachineStateMachine
var validator: RepairValidator
## The Pinsetter CPU's watchdog timers of this lane (EL, EJ).
var monitors: ControllerMonitors
var cycle: NexgenCycle
## The pair's shared ball accelerator (BA); own one-slot link for a solo lane.
var accelerator: AcceleratorLink
var accelerator_slot: int = 0
## A pin on the rods is repairable before a ball reaches it. Only a
## trapped ball loads the drive. Both observations are replayed in order.
var return_pin_loaded := false
var _pin_entry_only := false
## Remember the original thermal trip through a lift, a STOP or a power cycle.
## An AS cable case must still follow the electrical reset procedure.
var ba_jam_case: bool = false
var _drive_test := false
var ba_lane_only: bool = false
## The pair's GS-X Safety Power Controller (own one-slot controller for a solo lane).
var power: SafetyPowerController
var power_slot: int = 0
## True when this lane advances the accelerator link's clock (a solo lane); LanePair owns it
## otherwise.
var owns_link: bool = true
## Milliseconds advanced so far (advance_time).
var clock_ms: int = 0
## History of the actual inputs after wiring overrides. The display reads
## a bounded buffer. It does not sample the scene or advance the CPU.
var contact_history: Array[Dictionary] = []
var contact_stop_ms := -1
var _contact_dirty := true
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
## The accelerator link version this lane last settled against.
var _seen_link_version: int = -1
## The safety controller version this lane last settled against.
var _seen_power_version: int = -1
## The Nexgen box has power (the controller's contactors as this lane last saw them).
var _nexgen_powered: bool = true
## A physical STOP to RUN edge after power returns acknowledges PF.
## The lane stays stopped until a separate start request arrives.
var pf_acknowledged := false
## The controller LEDs last posted (safety_controller_changed).
var _last_leds: Dictionary = {}


## `link` / `slot`: LanePair passes its shared two-slot link; a solo lane makes its own.
func _init(core_data: CoreData, seed_value: int, game_mode: StringName = &"center_operations", start_state: StringName = &"running", link: AcceleratorLink = null, slot: int = 0, power_controller: SafetyPowerController = null, manual_timing: bool = false) -> void:
	data = core_data
	rng_seed = seed_value
	mode = game_mode
	initial_state = start_state
	store = ComponentStore.new(data.components)
	sensors = SensorModel.new(store)
	safety = SafetyState.new()
	faults = FaultEngine.new(data, seed_value, game_mode)
	diagnostics = DiagnosticEngine.new(data)
	diagnostics.practice_causes = game_mode == &"mechanic_training"
	state_machine = MachineStateMachine.new(data, start_state)
	validator = RepairValidator.new(data)
	monitors = ControllerMonitors.new(data, manual_timing, start_state)
	state_machine.native = monitors.native
	diagnostics.monitors = monitors
	cycle = NexgenCycle.new(store, sensors, monitors, safety)
	diagnostics.cycle = cycle
	owns_link = link == null
	accelerator = link if link != null else AcceleratorLink.new(1)
	accelerator_slot = slot
	service = ServiceCircuit.new(store, accelerator, slot)
	sensors.service = service
	power = power_controller if power_controller != null else SafetyPowerController.new(1)
	power_slot = slot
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
	_last_leds = power.leds()
	_nexgen_powered = power.contactors_on
	_recompute()
	_record_contacts()
	diagnostics.refresh(store, state_machine.state)


func _record_contacts() -> void:
	if not _contact_dirty:
		return
	_contact_dirty = false
	var bits := 0
	for index: int in NexgenCycle.TRACE_CONTACTS.size():
		if store.get_field(NexgenCycle.TRACE_CONTACTS[index], ComponentStore.FIELD_SENSOR_STATE) == "closed":
			bits |= 1 << index
	if not contact_history.is_empty() and contact_history.back().bits == bits:
		return
	if contact_history.size() >= 256:
		contact_history.pop_front()
	contact_history.append({"ms": clock_ms, "bits": bits})


## Rebuilds a simulation from its seed, mode, initial state and event log.
static func replay(core_data: CoreData, seed_value: int, game_mode: StringName, start_state: StringName, entries: Array, manual_timing: bool = false) -> LaneSimulation:
	var sim: LaneSimulation = LaneSimulation.new(core_data, seed_value, game_mode, start_state, null, 0, null, manual_timing)
	for entry_variant: Variant in entries:
		var entry: Dictionary = entry_variant
		var payload: Dictionary = entry.get("payload", {})
		if bool(entry.get("developer", false)) and str(entry.get("event", "")) == DEVELOPER_FORCE_FAULT:
			sim.force_fault(str(payload["code"]), str(payload["cause_id"]), int(payload["variant_index"]))
		elif bool(entry.get("incident", false)) and str(entry.get("event", "")) == INCIDENT_EVENT:
			sim.inject_incident(str(payload["code"]), str(payload["cause_id"]), int(payload["variant_index"]))
		elif bool(entry.get("clock", false)) and str(entry.get("event", "")) == CLOCK_EVENT:
			sim.advance_time_ms(int(payload["ms"]))
		else:
			sim.handle_event(StringName(str(entry.get("event", ""))), payload)
	return sim


## The input event names this facade accepts (docs/EVENTS.md input tables).
static func input_event_names() -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for event: StringName in INPUT_EVENTS:
		result.append(String(event))
	return result


## The direct scene command is lane-addressed. It is not an EventBus
## broadcast, but is an accepted replay input for both lane pairs.
static func replay_event_names() -> PackedStringArray:
	var names := input_event_names()
	names.append(String(MachineProbabilities.EVENT))
	names.append(String(ServiceCircuit.EVENT))
	return names


static func probability_payload_error(payload: Dictionary) -> String:
	return MachineProbabilities.payload_error(payload)


## Count accepted rod closures, even with a disconnected output winding.
## The CPU retains its requested position when the spring returns the guide.
func shark_right() -> bool:
	return monitors.native.shark_right(counted_pins) if monitors.native != null else counted_pins % 5 in [1, 3]


func state() -> StringName:
	return state_machine.state


func displayed_code() -> String:
	return diagnostics.displayed_code


## Accepts one input event. Invalid events/payloads are rejected (push_error, not logged).
func handle_event(event: StringName, payload: Dictionary = {}) -> void:
	last_event_error = ""
	if event == ServiceCircuit.EVENT:
		if not ServiceCircuit.payload_ok(payload, accelerator_slot):
			last_event_error = "Unknown service target or action."
			return
		if ServiceCircuit.staging(payload.action):
			if mode != &"sandbox":
				last_event_error = "Fault exercises require Sandbox."
				return
		elif not safety.is_isolated() or (payload.id in [ServiceCircuit.AS_LEAD, ServiceCircuit.P1] and not accelerator.all_stopped()):
			last_event_error = "Stop the machine first. AS and P1 require both lanes at STOP."
			return
		_enqueue({"event": String(event), "payload": payload.duplicate()})
		return
	if event == MachineProbabilities.EVENT:
		var problem := probability_payload_error(payload)
		if not problem.is_empty():
			_reject("probability_opportunity: " + problem)
			return
		_enqueue({"event": String(event), "payload": MachineProbabilities.normalize(payload)})
		return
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


## force_fault by variant id (FaultEffects variant_ids, unique within a code), e.g.
## force_variant("EJ", "pin_at_top_bracket"). Logged as the cause and variant index.
func force_variant(code: String, variant_id: String) -> bool:
	var found: Dictionary = FaultEffects.find_variant(code, variant_id)
	if found.is_empty():
		faults.last_error = "code %s has no variant '%s'" % [code, variant_id]
		return false
	return force_fault(code, str(found["cause_id"]), int(found["variant_index"]))


## inject_incident by variant id, e.g. inject_variant("BA", "as_cable_disconnected").
func inject_variant(code: String, variant_id: String) -> bool:
	var found: Dictionary = FaultEffects.find_variant(code, variant_id)
	if found.is_empty():
		last_event_error = "incident refused: code %s has no variant '%s'" % [code, variant_id]
		return false
	return inject_incident(code, str(found["cause_id"]), int(found["variant_index"]))


## Advances this lane's clock (see the header). Returns false (last_event_error set) for a
## negative or non-finite duration, or for a lane of a LanePair (the pair owns the clock).
func advance_time(seconds: float) -> bool:
	last_event_error = ""
	if is_nan(seconds) or is_inf(seconds) or seconds < 0.0:
		_reject("advance_time: seconds must be a finite number >= 0, got %s" % str(seconds))
		return false
	return advance_time_ms(roundi(seconds * 1000.0))


func advance_time_ms(ms: int) -> bool:
	last_event_error = ""
	if ms < 0:
		_reject("advance_time: ms must be >= 0, got %d" % ms)
		return false
	if not owns_link:
		_reject("advance_time: this lane belongs to a LanePair; advance the pair's clock")
		return false
	_enqueue({"event": CLOCK_EVENT, "clock": true, "payload": {"ms": ms}})
	return true


## LanePair: one clock step of `ms` (not logged here; the pair logs its clock).
func step_clock(ms: int) -> void:
	_enqueue({"event": "_clock_step", "internal": true, "payload": {"ms": ms}})


## LanePair: true when the shared accelerator or the shared safety controller changed since this
## lane last settled.
func needs_accelerator_sync() -> bool:
	return _seen_link_version != accelerator.version or _seen_power_version != power.version


## LanePair: settle again against the shared accelerator (not logged: it is derived).
func sync_accelerator() -> void:
	_enqueue({"event": "_sync", "internal": true, "payload": {}})


## True when `code` needs the injected clock to be raised (a watchdog timer code).
static func code_needs_clock(code: String) -> bool:
	return ControllerMonitors.has_monitor(code)


## The assistant context snapshot for this lane (AssistanceFilter whitelist).
func context_snapshot(level: StringName, reveal_toggle: bool, scene_info: Dictionary = {}) -> Dictionary:
	return AssistanceFilter.build(level, reveal_toggle, state_machine.state, trouble_light, store, safety, diagnostics, validator, data.doc_ids, scene_info)


## Everything that defines the simulation's state, deterministic, for replay comparison.
func snapshot() -> Dictionary:
	return {
		"accelerator": accelerator.snapshot(),
		"ba_jam_case": ba_jam_case,
		"return_pin_loaded": return_pin_loaded,
		"pin_entry_only": _pin_entry_only,
		"ba_lane_only": ba_lane_only,
		"clock_ms": clock_ms,
		"cycle": cycle.snapshot(),
		"components": store.snapshot(),
		"service": service.snapshot(),
		"diagnostics": {"hidden": diagnostics.hidden_state(), "visible": diagnostics.visible_state()},
		"display": diagnostics.displayed_code,
		"draws": draw_log.duplicate(true),
		"event_count": event_log.size(),
		"faults": faults.snapshot(),
		"machine": state_machine.snapshot(),
		"manual_timing": monitors.manual_timing,
		"monitors": monitors.snapshot(),
		"power": power.snapshot(),
		"pf_acknowledged": pf_acknowledged,
		"probabilities": probabilities.snapshot(),
		"reported_switches": sensors.snapshot(),
		"removed_shark_slot": removed_shark_slot,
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
	if bool(entry.get("internal", false)):
		if event == "_clock_step":
			_step(int(payload["ms"]), false)
		else:
			_settle()
		return
	if bool(entry.get("clock", false)) and event == CLOCK_EVENT:
		event_log.append(entry)
		_advance(int(payload["ms"]))
		return
	if bool(entry.get("developer", false)) and event == DEVELOPER_FORCE_FAULT:
		if faults.force_next(str(payload["code"]), str(payload["cause_id"]), int(payload["variant_index"])):
			event_log.append(entry)
		return
	if bool(entry.get("incident", false)) and event == INCIDENT_EVENT:
		_run_incident(entry)
		return
	if event == ServiceCircuit.EVENT:
		var id := StringName(payload.id)
		last_event_error = service.apply(id, payload.action)
		if not last_event_error.is_empty():
			return
		if id in [ServiceCircuit.EC, &"distributor.motor"]:
			_drive_test = true
		event_log.append(entry)
		match payload.action:
			"unplug","connect":
				diagnostics.note_repair(id, PackedStringArray(["connection_status"]))
			"new_wire":
				var wire := id if id == ServiceCircuit.AS_LEAD else service.wire_id(id)
				if wire != &"":
					diagnostics.note_repair(wire, PackedStringArray(["electrical_condition"]))
			"replace":
				diagnostics.note_repair(id, RepairValidator.effect_fields(&"replace"))
		_settle()
		return
	event_log.append(entry)
	if event == MachineProbabilities.EVENT:
		_run_opportunity(payload)
		return
	_dispatch(StringName(event), payload)
	_settle()


func _run_opportunity(payload: Dictionary) -> void:
	var draw := probabilities.evaluate(self, payload)
	if draw == null:
		return
	_activate_condition(payload, draw)
	_settle()


func _activate_condition(payload: Dictionary, draw: FaultDraw) -> void:
	if draw.code == "JAM":
		# A physical ball can be freed before thermal protection opens.
		if payload.has("feed_side") and int(payload.feed_side) < accelerator.slots:
			accelerator.queue_entry(int(payload.feed_side), "ball")
		else:
			_obstruct(&"ball_accelerator.assembly", NexgenCycle.SURFACE)
	else:
		var fault := faults.apply(draw, store)
		if fault == null:
			return
		_apply_mechanical_condition(fault)
	probabilities.activated(self, payload, draw)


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
	_apply_scenario(faults.active_fault_for(draw.code), true)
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
		&"motion_sampled":
			# Gravity can carry the released guard to G even at STOP.
			# This updates the contact without completing the interrupted
			# command, clearing 75 or enabling powered motion.
			var falling_guard: bool = payload.action == &"lower_guard" and diagnostics.is_case_open() and diagnostics.case_code == "75"
			if state_machine.state == &"running" or safety.diagnostic_mode or falling_guard:
				cycle.observe_motion(payload)
		&"ball_detected", &"pins_settled", &"motion_completed":
			if event == &"motion_completed" and payload.action == &"holders_loaded" and payload.component_id == NexgenCycle.TABLE:
				# The physical rig supplied a full starting inventory. Preserve
				# the unmounted controller's initial switch defaults.
				for spot: int in range(1, 11):
					cycle.loaded(spot)
				return
			if event == &"motion_completed" and ((payload.action == &"holder_drive" and payload.component_id in ServiceCircuit.HOLDER_COILS) \
					or (payload.action == &"door_drive" and payload.component_id == ServiceCircuit.DOOR)):
				# A command at the mounted holder or ball door can trip
				# the common fuse. Replay has no scene to supply the load.
				if power.contactors_on and state_machine.drive_command():
					service.pulse(payload.component_id)
				return
			if event == &"motion_completed" and payload["component_id"] == &"ball_accelerator.assembly" and payload["action"] in [&"ball_cleared", &"object_cleared"]:
				var obstruction := str(store.get_field(&"ball_accelerator.assembly", ComponentStore.FIELD_OBSTRUCTION))
				var cleared := &"ball_cleared" if obstruction == "ball" else &"object_cleared"
				if obstruction != "none" and payload.action == cleared:
					store.set_field(&"ball_accelerator.assembly", ComponentStore.FIELD_OBSTRUCTION, "none")
					faults.resolve(store)
				return
			# Removing a pin opens its holder contact even at STOP. Like
			# pin_loaded, this is a sensor input, not a stroke or fault draw.
			# ControllerMonitors counts the wait only while the drive runs.
			if event == &"motion_completed" and payload["action"] in [&"request_load", &"holder_released", &"holder_emptied"]:
				cycle.phase(event, payload)
				return
			if not (event == &"motion_completed" and bool(payload.get("manual", false))):
				_evaluate_faults(event)
			if state_machine.state == &"running" or safety.diagnostic_mode:
				if event == &"motion_completed":
					var trial := probabilities.home_contact(self, payload)
					if trial != null:
						_activate_condition({"opportunity": MachineProbabilities.opportunity_for(trial.code)}, trial)
				cycle.phase(event, payload)
		&"pin_loaded":
			cycle.loaded(int(payload["position"]))
		&"motion_blocked":
			if payload.has("ball_against_pin"):
				if store.get_field(&"ball_accelerator.assembly", &"obstruction") == "pin":
					return_pin_loaded = payload.ball_against_pin
					if return_pin_loaded and _pin_entry_only:
						accelerator.queue_entry(accelerator_slot, "pin")
			elif payload.has("return_object"):
				if not accelerator.blocked():
					store.set_field(payload.component_id, ComponentStore.FIELD_OBSTRUCTION, str(payload.return_object))
			elif payload.has("guard_resisted"):
				cycle.observe_guard_stop(payload.guard_resisted)
			elif payload.has("distributor_stopped"):
				sensors.distributor_stopped = payload.distributor_stopped
				_drive_test = _drive_test or sensors.distributor_stopped
			elif payload.has("drive_resisted"):
				cycle.observe_drive_stop(payload.component_id, payload.drive_resisted)
			elif payload.has("shark_departed"):
				_shark_departure(payload.component_id, payload.shark_departed)
			elif payload.has("shark_occupied"):
				if store.get_field(payload.component_id, &"obstruction") == "none":
					store.set_field(payload.component_id, &"obstruction", "pin")
					removed_shark_slot = 2 if payload.shark_occupied == 1 else 0
			elif payload.has("elevator_resisted"):
				# Shovel load changes EC travel. The watchdog alone can
				# report EJ, even if the load disappears between pulses.
				store.set_field(payload.component_id, &"obstruction", "pin" if payload.elevator_resisted else "none")
				if not payload.elevator_resisted:
					faults.resolve(store)
			else:
				_obstruct(payload["component_id"], payload["blocker_id"], payload.get("lane_only", false))
		&"switch_changed":
			if payload.get("rod_contact", false):
				sensors.position_contact(payload.component_id, payload.closed)
			else:
				sensors.report_switch(payload["component_id"], bool(payload["closed"]))
			state_machine.handle(event, payload, store, safety)
		&"stop_run_changed":
			var run: bool = bool(payload["run"])
			# A retry is a start key, never a way to move a STOP switch.
			if payload.get("retry_j1", false) and (not run or not can_retry_j1()):
				return
			if payload.get("retry_ba", false) and (not run or safety.flag_isolated() or not can_retry_ba()):
				return
			if payload.get("retry_fault", false) and (not run or safety.flag_isolated() or not diagnostics.is_case_open()):
				return
			var was_at_stop: bool = safety.stop_run_at_stop
			safety.set_flag(SafetyState.FLAG_STOP_RUN_AT_STOP, not run)
			if not run:
				pf_acknowledged = false
				state_machine.handle(event, payload, store, safety)
			elif payload.get("switch_only", false):
				# A live toggle changes the physical switch only. Unmarked
				# RUN commands in older recordings include the restart.
				if was_at_stop and state() == &"power_failure":
					pf_acknowledged = true
			elif state() == &"power_failure" and not was_at_stop and not pf_acknowledged:
				# OM p.35 / p.36 step 6: PF is cleared by toggling STOP/RUN off then on. A switch already
				# at STOP when the power came back counts as the "off" (gameplay_assumption).
				state_machine.last_refusal_reason = "PF (power failure): toggle STOP/RUN off then on to clear it (bb_om_47_902005_gbr p.35)"
			else:
				_restart_attempt(payload)
				if state() != &"power_failure":
					pf_acknowledged = false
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
			# Save this permission with the action. A later difficulty change
			# must never reinterpret earlier repairs during replay.
			var practice := mode != &"expert_challenge" and bool(payload.get("practice_safety", false))
			_interact(payload["component_id"], payload["interaction"], payload["tool"], int(payload.get("shark_slot", 0)), practice, payload.get("elevator_grip", false))
		&"main_power_switch_changed":
			power.set_main_power(bool(payload["on"]))
		&"main_power_lockout_changed":
			power.set_lockout(bool(payload["locked"]))
		&"safety_restart_pressed":
			power.press_restart()
		&"photosensor_restart_pressed":
			power.press_photosensor_restart()
		&"emergency_stop_changed":
			power.set_estop(bool(payload["pressed"]))
		&"pin_count_pulsed":
			counted_pins += 1
		&"elevator_pulsed":
			# EC pulsed by the shovels (p.6-12): resets the EJ watchdog, but only while the elevator
			# actually turns (ControllerMonitors pulse gate).
			if service.accepts_pulse(ServiceCircuit.EC) and monitors.pulse(event, store) and _retry_pending() and diagnostics.case_code == "EJ":
				_verify_running_retry()
		_:
			# ball_released, ball_returned, foul_detected, gutter_entered (scoring / scenes),
			# timer_expired (the core owns its timers): accepted and logged.
			pass


## Advances the clock by `ms`, stepping to each watchdog / accelerator deadline so a timer trips
## exactly at its limit and the machine reacts before the rest of the time passes.
func _advance(ms: int) -> void:
	var remaining: int = ms
	while remaining > 0:
		var step: int = remaining
		var edge := service.next_edge_ms()
		if edge > 0:
			step = mini(edge, step)
		var deadline: int = monitors.next_deadline_ms()
		if deadline > 0 and deadline < step:
			step = deadline
		if owns_link:
			var link_deadline: int = accelerator.next_deadline_ms()
			if link_deadline > 0 and link_deadline < step:
				step = link_deadline
		_step(step, owns_link)
		remaining -= step


func _step(ms: int, advance_link: bool) -> void:
	if advance_link:
		accelerator.advance(ms)
	monitors.advance(ms)
	clock_ms += ms
	service.advance(clock_ms)
	_settle()


## SPEC section 8 on a machine event, only in states some code lists as eligible.
func _evaluate_faults(event: StringName) -> void:
	if probabilities.configured and not faults.has_forced():
		return
	if not _evaluation_states.has(String(state_machine.state)):
		return
	# A scripted exercise must finish sampling its selected condition.
	# In particular a holder wait can span several deliveries.
	if mode in [&"mechanic_training", &"expert_challenge"] and not faults.active_faults.is_empty() and not faults.has_forced():
		return
	var draw: FaultDraw = faults.evaluate(event, state_machine.state, faults.active_codes(), store, safety)
	last_draw = draw
	draw_log.append(draw.to_dict())
	if draw.ok and not draw.code.is_empty():
		var fault: ActiveFault = faults.apply(draw, store)
		if fault != null:
			_apply_scenario(fault, draw.forced)


## A physical departure is neither a player action nor a completed repair.
## Duplicate contact edges for a departed body cannot clear its neighbour.
func _shark_departure(id: StringName, slot: int) -> void:
	if store.get_field(id, &"obstruction") != "pin":
		return
	if slot != 0 and removed_shark_slot == 0:
		removed_shark_slot = slot
	elif slot == 0 or removed_shark_slot != slot:
		store.set_field(id, &"obstruction", "none")
		faults.resolve(store)


## Scene-observed contacts carry no code. A stopped ball may block the return
## without ever tripping the protection (p.6-6). Fresh jams start cold.
func _obstruct(id: StringName, blocker: StringName, lane_only: bool = false) -> void:
	# A bowling pin is a prop with no component id. A real wedge at the
	# guide holds the pin count switch by the same rule as a staged jam.
	if id == &"shark.pin_guide" and blocker.is_empty():
		store.set_field(id, &"obstruction", "pin")
		return
	if blocker.is_empty():
		return
	if id == &"ball_accelerator.assembly":
		if not accelerator.blocked():
			var object := "pin" if blocker == &"distributor.assembly" else "ball"
			if object == "pin":
				_pin_entry_only = lane_only
				store.set_field(id, &"obstruction", object)
			elif lane_only:
				accelerator.queue_entry(accelerator_slot, object)
			else:
				store.set_field(id, &"obstruction", object)
	elif id == NexgenCycle.TABLE and blocker == NexgenCycle.SURFACE:
		store.set_field(NexgenCycle.SURFACE, &"obstruction", "pin")
	elif id == NexgenCycle.SWEEP:
		store.set_field(id, &"obstruction", "pin")
	elif String(id).begins_with("distributor.pin_station."):
		store.set_field(id, &"obstruction", "pin")
		cycle.request_load(int(String(id).get_slice(".", 2)))


## A probability draw never runs a test stroke, issues RUN or preheats
## the accelerator. The scene must supply the actual mechanical sequence.
func _apply_mechanical_condition(fault: ActiveFault) -> void:
	if NexgenCycle.is_load(fault.code):
		cycle.request_load(int(fault.code))
	elif NexgenCycle.is_interruption(fault.code):
		var entry: Dictionary = data.error_codes[fault.code]
		var pose: Dictionary = entry["state_signature"]
		# With a broken "SM" switch (p.6-12, 90 item 4) the sweep did get forward. Only the reading is missing.
		var forward: bool = pose["sweep_forward"] or str(store.get_field(NexgenCycle.SWEEP, ComponentStore.FIELD_MECHANICAL)) == "ok"
		cycle.interrupted_pose(pose["table_position"] == "home", pose["sweep_position"] == "down",
				pose["st_switch"] == "closed", forward)


func _apply_scenario(fault: ActiveFault, staged: bool) -> void:
	diagnostics.set_actual_fault(fault)
	if fault == null:
		return
	_apply_mechanical_condition(fault)
	# Only the explicit lodged-ball exercise starts hot. A pin must
	# receive ball_against_pin before the powered drive starts heating.
	if staged and fault.code == "BA" and FaultEffects.variant_id(fault.code, fault.cause_id, fault.variant_index) == "ball_in_accelerator":
		accelerator.preheat_stall()
	elif NexgenCycle.is_interruption(fault.code):
		# Simulated interrupted restart. The state machine independently
		# matches the resulting four readings against Table 6-2.
		if state() == &"running":
			state_machine.handle(&"fault_raised", {}, store, safety)
			state_machine.handle(&"stop_run_changed", {"run": false}, store, safety)
		state_machine.handle(&"stop_run_changed", {"run": true}, store, safety)
	elif staged and NexgenCycle.is_cycle_code(fault.code) and not safety.diagnostic_mode:
		cycle.test_cycle()


## TS1 can be sampled with the motors off. A key press can test a transient
## contact even when no repair action or STOP/RUN toggle has taken place.
func can_retry_j1() -> bool:
	return state() in [&"stopped_fault", &"clearing"] and not safety.flag_isolated() \
		and diagnostics.is_case_open() and diagnostics.case_code == "J1"


func can_retry_ba() -> bool:
	return ba_jam_case and diagnostics.is_case_open() and diagnostics.case_code == "BA" \
		and not accelerator.has_drive_fault() and state() in [&"stopped_fault", &"clearing", &"stopped_by_operator", &"power_failure", &"powered_off"]


## The restart command re-reads the contacts and verifies the open case.
func _restart_attempt(payload: Dictionary) -> void:
	var from_state: StringName = state_machine.state
	var retry: bool = payload.get("retry_fault", false)
	# A detached cover is a procedure check. It supplies no evidence of
	# lost EC pulses. Keep the original case intact if access is still open.
	if elevator_guard_off() and (mode == &"expert_challenge" or not payload.get("practice_safety", false)):
		state_machine.last_refusal_reason = "Refit the rear elevator guard."
		return
	diagnostics.on_restart_attempt()
	if payload.get("retry_j1", false):
		_recompute()
		diagnostics.refresh(store, from_state)
		if diagnostics.derived_code == "J1" and (not cycle.reverse_finished or sensors.reading_for(NexgenCycle.TS1) == "closed"):
			# The CPU is already stopped. Keep the same case and paused stroke,
			# and report one failed verification for this press.
			diagnostics.set_verification_status(validator.verify("J1", store, safety))
			_post(&"fault_raised", ["J1"])
			return
	if retry and state_machine.state_kind() == "invalid":
		# The interrupted stroke may have reached home since the last key.
		_recompute()
		state_machine.handle(&"switch_changed", {}, store, safety)
	# A suspended drive must be able to move before the restart.
	# Acknowledging a fault never creates motion or completes the command.
	var retained := not cycle.live_action.is_empty()
	var stroke_retry := retained and diagnostics.is_case_open() and (cycle.reverse_finished or
		(NexgenCycle.is_cycle_code(diagnostics.case_code) and diagnostics.case_code != "P0"))
	if stroke_retry and cycle.guard_resisted and cycle.failed_contact == NexgenCycle.G:
		service.pulse(ServiceCircuit.RELEASE)
	var blocked_tongs := stroke_retry and cycle.failed_contact == NexgenCycle.ST and not service.pulse(ServiceCircuit.TONG)
	if stroke_retry and (blocked_tongs or (cycle.reverse_finished and sensors.reading_for(cycle.reverse_contact) == "closed") or cycle.guard_resisted or not cycle.resisted_drive.is_empty() or (not cycle.failed_contact.is_empty() and
			(sensors.reading_for(cycle.failed_contact) == "closed") != cycle.expected_closed and
			sensors.position_closed(cycle.failed_contact) == cycle.expected_closed)):
		diagnostics.set_verification_status(DiagnosticEngine.STATUS_FAILED)
		diagnostics.refresh(store, state())
		_post(&"fault_raised", [diagnostics.case_code])
		return
	state_machine.resume_axis = cycle.resumable_axis()
	var accepted := state_machine.handle(&"stop_run_changed", payload, store, safety)
	state_machine.resume_axis = &""
	if not accepted:
		if retry or payload.get("retry_j1", false) or payload.get("retry_ba", false):
			# A home contact still prevents motion. Redisplay the measured
			# stop without an artificial RUN or a second repair case.
			diagnostics.refresh(store, state())
			var stopped_code := diagnostics.case_code
			diagnostics.set_verification_status(validator.verify(stopped_code, store, safety, false))
			_post(&"fault_raised", [stopped_code])
		return
	if state_machine.state != &"running" or from_state == &"running":
		return
	var retry_ba: bool = payload.get("retry_ba", false)
	if retry_ba:
		accelerator.retry_stall()
	if stroke_retry:
		cycle.release_jam_latch()
		cycle.clear_sample()
	elif diagnostics.is_case_open() and NexgenCycle.is_cycle_code(diagnostics.case_code):
		cycle.test_cycle(diagnostics.case_code == "P0")
	_recompute()
	if stroke_retry:
		diagnostics.set_verification_status(DiagnosticEngine.STATUS_PENDING)
		_post(&"verification_changed", [diagnostics.case_code, DiagnosticEngine.STATUS_PENDING])
	elif retry_ba and accelerator.blocked():
		# The restarted motor must run against the real load. A jam that
		# clears during this interval can pass without another stop.
		diagnostics.set_verification_status(DiagnosticEngine.STATUS_PENDING)
		_post(&"verification_changed", ["BA", DiagnosticEngine.STATUS_PENDING])
	elif diagnostics.is_case_open() and diagnostics.case_code == "BA" and _pin_without_overload():
		# Kyle, 2026-12-25: a stuck pin gives no BA by itself. The pair runs with
		# it, and the repair stays unverified until the pin is out. A ball caught
		# behind the pin has to overheat the motor first, which opens a new case.
		diagnostics.set_verification_status(DiagnosticEngine.STATUS_PENDING)
		_post(&"verification_changed", ["BA", DiagnosticEngine.STATUS_PENDING])
	elif diagnostics.is_case_open():
		# A physical scene contact can still fail after an electrical part
		# is replaced. Report verification only after the new sample.
		var code := diagnostics.case_code
		var sample_ok: bool = cycle.detected() != code
		if NexgenCycle.is_detector_test(code):
			# The retest samples a complete rack outside diagnostic mode.
			# Even with a level plate, a stuck switch still fails its edge.
			sample_ok = not Predicate.evaluate_all(data.error_codes[code]["sensor_conditions"], store, safety)
		elif NexgenCycle.is_load(code):
			# A shortage can time out without a station obstruction. A pin
			# back on the stopped transport can feed only once RUN succeeds.
			var supplied := sensors.reading_for(NexgenCycle.holder(int(code))) == "closed"
			sample_ok = supplied if monitors.manual_timing else bool(payload.get("pin_supply_available", supplied or not validator.completed_steps(code).is_empty()))
		if ControllerMonitors.has_monitor(code) and _needs_live_test(code, retry, sample_ok):
			# Give the running mechanism its full detection interval again.
			# A key press changes neither a jammed station nor a failed part.
			if NexgenCycle.is_load(code):
				# Retesting an open lead on a full holder cannot remove the pin.
				monitors.request_load(int(code))
			diagnostics.set_verification_status(DiagnosticEngine.STATUS_PENDING)
			_post(&"verification_changed", [code, DiagnosticEngine.STATUS_PENDING])
		else:
			diagnostics.set_verification_status(validator.verify(code, store, safety, sample_ok))
	# A repaired fault is resolved whether or not another code is derived now (an unrepaired one
	# keeps an effect, so it stays active). _settle re-points actual_fault afterwards.
	faults.resolve(store)
	if diagnostics.is_case_open() and diagnostics.verification_status == DiagnosticEngine.STATUS_PASSED:
		probabilities.verified(self, diagnostics.case_code)
	var raised: String = diagnostics.refresh(store, state_machine.state)
	if not raised.is_empty():
		_stop_for(raised)
		return
	if diagnostics.is_case_open():
		cycle.resume_after_fault()
		diagnostics.close_case()
	# gameplay_assumption: the trouble light goes off once the machine runs again without a code
	# (p.6-3 documents only that the CPU stop turns it on).
	_set_trouble_light(false)


## This lane recorded the pin, or the partner did in the shared channel.
func pin_in_accelerator() -> bool:
	return store.get_field(&"ball_accelerator.assembly", ComponentStore.FIELD_OBSTRUCTION) == "pin" \
		or accelerator.pin_left_in()


## A pin lies in the accelerator, and nothing that gives BA is present: neither
## an overheated motor, nor the reset latch, nor a fault of the AS cable.
func _pin_without_overload() -> bool:
	return pin_in_accelerator() and not accelerator.thermal_open() \
		and not accelerator.latched_for(accelerator_slot) and not accelerator.has_drive_fault()


## In Manual mode, every restart of a timed case needs observed
## feedback. A healthy motor state alone cannot prove shovel motion.
func _needs_live_test(code: String, retry: bool, sample_ok: bool) -> bool:
	if code == "EJ" and _drive_test:
		return true
	var checks := validator.checks_pass(code, store, safety)
	if monitors.native != null:
		return monitors.native.needs_live_test(retry, code == "EJ", sample_ok, checks)
	if monitors.manual_timing:
		return code == "EJ" or not sample_ok or not checks
	return retry and (not sample_ok or not checks)


## The original stop is over, but the running mechanism still has to
## supply a good reading or trip its watchdog again.
func _retry_pending() -> bool:
	return state() == &"running" and not diagnostics.is_case_open() \
		and diagnostics.verification_status == DiagnosticEngine.STATUS_PENDING


func elevator_guard_off() -> bool:
	return store.get_field(&"elevator.rear_guard", ComponentStore.FIELD_CONNECTION) == "disconnected"


func _verify_running_retry() -> void:
	var code := diagnostics.case_code
	if (NexgenCycle.is_cycle_code(code) or code in ["J1", "J2"]) and not cycle.live_action.is_empty():
		return
	if code == "BA" and (accelerator.blocked() or pin_in_accelerator()):
		return
	if NexgenCycle.is_load(code) and monitors.load_requested(int(code)):
		return
	if NexgenCycle.is_detector_test(code) and monitors.is_armed(code):
		return
	# Only an accepted shovel pulse reaches this function for EJ. A lid
	# left aside in practice can still be refitted after the test passes.
	var ec_pulsed := code == "EJ"
	if not validator.checks_pass(code, store, safety, ec_pulsed):
		return
	if ec_pulsed:
		_drive_test = false
	faults.resolve(store)
	diagnostics.set_verification_status(validator.verify(code, store, safety, true, ec_pulsed))
	probabilities.verified(self, code)


## Allow inspection before a timeout in the two free maintenance modes.
## A deliberate in-game stop and the normal cover prerequisites still apply.
func permits_lift_inspection() -> bool:
	return mode in [&"sandbox", &"center_operations"] and safety.stopped_for_service() \
		and not diagnostics.is_case_open() and diagnostics.derived_code.is_empty()


func _interact(component_id: StringName, interaction: StringName, tool: StringName, shark_slot: int, practice: bool, elevator_grip: bool) -> void:
	var code: String = diagnostics.case_code if diagnostics.is_case_open() else diagnostics.derived_code
	if component_id == &"elevator.rear_guard" and interaction == &"remove" and permits_lift_inspection():
		# An independent validator avoids creating a repair case or marking
		# a step complete on an unrelated procedure.
		last_interaction = RepairValidator.new(data).attempt(component_id, interaction, tool,
			"EJ", store, safety, diagnostics, sensors)
		_post(&"interaction_result", [component_id, interaction, last_interaction.allowed, last_interaction.reason])
		return
	# A loose cover remains a real part after a successful drive test.
	# Refitting it must not start a new case or disturb a different repair.
	if component_id == &"elevator.rear_guard" and interaction == &"reinstall" and elevator_guard_off() and code != "EJ":
		last_interaction = validator.refit_elevator_guard(store, safety, practice)
		_post(&"interaction_result", [component_id, interaction, last_interaction.allowed, last_interaction.reason])
		return
	# A pre-trip obstruction is serviceable without a fabricated BA display.
	var early_accelerator: bool = component_id == &"ball_accelerator.assembly" and interaction == &"clear_obstruction" and AcceleratorLink.obstructed(store) and code != "BA"
	if early_accelerator:
		code = "BA"
	# Practice can remove a real pin while the five-second EL timer is
	# still counting. An open diagnosis always owns its own repair steps.
	var early_shark: bool = practice and code.is_empty() and interaction == &"clear_obstruction" \
		and component_id in [&"shark.pin_guide", &"shark.solenoid_linkage"] \
		and store.get_field(component_id, ComponentStore.FIELD_OBSTRUCTION) == "pin"
	var early_elevator: bool = practice and code.is_empty() and interaction == &"clear_obstruction" \
		and component_id in [&"elevator.assembly", &"elevator.top_bracket"] \
		and store.get_field(component_id, ComponentStore.FIELD_OBSTRUCTION) == "pin"
	if early_shark or early_elevator:
		code = "EL" if early_shark else "EJ"
	var silent_jam := early_accelerator or early_shark or early_elevator
	var partial := shark_slot != 0 and removed_shark_slot == 0
	var result: InteractionResult
	if early_accelerator and not practice and not accelerator.all_stopped():
		result = InteractionResult.new()
		result.component_id = component_id
		result.interaction = interaction
		result.reason_id = &"not_isolated"
		result.reason = "Stop both lanes before clearing the shared accelerator."
	elif shark_slot != 0 and (removed_shark_slot == shark_slot or str(store.get_field(component_id, ComponentStore.FIELD_OBSTRUCTION)) != "pin"):
		result = InteractionResult.new()
		result.component_id = component_id
		result.interaction = interaction
		result.reason_id = &"no_pin"
		result.reason = "That pin is no longer in the shark."
	else:
		result = validator.attempt(component_id, interaction, tool, code, store, safety, diagnostics, sensors, partial, practice, elevator_grip)
		if partial and result.allowed:
			removed_shark_slot = shark_slot
	last_interaction = result
	if silent_jam and result.validated:
		# No restart will retire this incident. A partial pull still holds
		# the switch closed and must leave the original deadline in place.
		faults.resolve(store)
	if result.allowed and not result.procedure_id.is_empty():
		# A performed repair changed these root conditions (validated or not): later observations
		# of them show the repair, not the fault's evidence.
		diagnostics.note_repair(component_id, RepairValidator.effect_fields(interaction))
	if result.validated and NexgenCycle.is_interruption(code):
		cycle.interrupted_pose(true, false, true, true)
		state_machine.handle(&"switch_changed", {}, store, safety)
	if result.validated and not silent_jam:
		if practice and state() == &"stopped_fault":
			state_machine.handle(&"component_interacted", {"practice_repair": true}, store, safety)
		# gameplay_assumption: a validated repair step leaves verification "pending" until the
		# test cycle (the next restart attempt) runs verify().
		diagnostics.set_verification_status(DiagnosticEngine.STATUS_PENDING)
		_post(&"verification_changed", [code, DiagnosticEngine.STATUS_PENDING])
	if diagnostics.is_case_open() and not silent_jam:
		# A cold accelerator service must not overwrite a different case.
		diagnostics.repair_progress = validator.repair_progress(code)
	_post(&"interaction_result", [component_id, interaction, result.allowed, result.reason])


## After every event: recompute readings, derive the code, stop the CPU on a raise, keep the
## hidden actual fault in step with the active faults and the case.
func _settle() -> void:
	# The right guide is a maintained output. A short can be connected
	# while isolated or become live again after a fuse exchange.
	if service.modified and service.has_defect(ServiceCircuit.SHARK, "short_coil") \
			and power.contactors_on and state_machine.drive_command() and shark_right():
		service.pulse(ServiceCircuit.SHARK)
	_recompute()
	if state() == &"running":
		cycle.check_jam()
	var raised: String = diagnostics.refresh(store, state_machine.state)
	if not raised.is_empty():
		_stop_for(raised)
	if diagnostics.actual_fault != null and not faults.active_faults.has(diagnostics.actual_fault):
		diagnostics.set_actual_fault(null)
	if diagnostics.case_number != _known_case:
		_known_case = diagnostics.case_number
		ba_jam_case = diagnostics.case_code == "BA" and accelerator.thermal_open() and not accelerator.has_drive_fault()
		ba_lane_only = ba_jam_case and accelerator.trip_slot >= 0
		if state_machine.state_kind() == "invalid":
			_set_trouble_light(true)
			_post(&"fault_raised", [diagnostics.case_code])
		validator.reset_progress()
		# The actual fault behind the new case, or null when no applied fault has that code (for
		# example a code derived from a scene-reported switch).
		diagnostics.set_actual_fault(faults.active_fault_for(diagnostics.case_code))
		diagnostics.repair_progress = validator.repair_progress(diagnostics.case_code)
	if _retry_pending() and diagnostics.case_code != "EJ":
		_verify_running_retry()
	probabilities.observe(self)
	_record_contacts()


## The CPU stop for a derived code (cpu_stop / diagnostics_detect_stop), then fault_raised: the
## signal follows the stop, as docs/EVENTS.md defines it.
func _stop_for(raised: String) -> void:
	# An energized lift can time out without a known blockage, for example
	# when its chain is broken or skips. A restart must prove motion at EC.
	if raised == "EJ" and mode in [&"sandbox", &"center_operations"] \
			and store.get_field(&"elevator.assembly", ComponentStore.FIELD_OPERATIONAL_STATUS) == "running":
		_drive_test = true
	cycle.park_on_fault(raised)
	state_machine.handle(&"fault_raised", {"code": raised}, store, safety)
	# The stopped CPU de-energizes the motors (and leaves the accelerator to the pair).
	_recompute()
	diagnostics.refresh(store, state_machine.state)
	_post(&"fault_raised", [raised])


## Layer 2 for this lane: the CPU outputs (distributor motor energized while running), the pair's
## accelerator link (this lane's inputs pushed, its outputs read), the readings and driven parts,
## then the watchdog timers. Called before every derivation.
func _recompute() -> void:
	var entry := accelerator.take_entry(accelerator_slot)
	if not entry.is_empty():
		store.set_field(&"ball_accelerator.assembly", &"obstruction", entry)
	# The interlock and photo sensor readings (layer 2) feed the pair's safety controller; a change
	# of its contactors is the Nexgen power edge.
	sensors.recompute()
	power.set_lane(power_slot, _interlocks_closed(), _beam_clear())
	_apply_power()
	var running: bool = state_machine.drive_command()
	var as_fault := accelerator_slot == 0 and not service.conducts(ServiceCircuit.AS_LEAD)
	var obstruction := str(store.get_field(&"ball_accelerator.assembly", &"obstruction"))
	if obstruction != "pin":
		return_pin_loaded = false
		_pin_entry_only = false
	var stalled := return_pin_loaded if obstruction == "pin" else obstruction != "none"
	accelerator.set_lane(accelerator_slot, running, safety.stop_run_at_stop,
			AcceleratorLink.lane_fault(store) or as_fault, stalled,
			safety.stopped_for_service(), obstruction == "pin")
	sensors.set_cpu_inputs(running, accelerator.energized(), accelerator.latched_for(accelerator_slot))
	sensors.recompute()
	var missed := cycle.missed_pin if safety.diagnostic_mode and safety.enable_50_err else 0
	if _retry_pending() and NexgenCycle.is_detector_test(diagnostics.case_code):
		# A normal start key retests just the previously missed detector.
		# Training accepts a new rack sample before the deadline.
		if Predicate.evaluate_all(data.error_codes[diagnostics.case_code]["sensor_conditions"], store, safety):
			var spot := int(diagnostics.case_code) - 50
			missed = 10 if spot == 0 else spot
	monitors.update(store, running, missed)
	_seen_link_version = accelerator.version
	_seen_power_version = power.version


func _interlocks_closed() -> bool:
	for id: StringName in SafetyPowerController.INTERLOCK_IDS:
		if store.has_component(id) and str(store.get_field(id, ComponentStore.FIELD_SENSOR_STATE)) != "closed":
			return false
	return true


func _beam_clear() -> bool:
	var id: StringName = SafetyPowerController.PHOTOSENSOR_ID
	return not store.has_component(id) or str(store.get_field(id, ComponentStore.FIELD_SENSOR_STATE)) != "closed"


## Mirrors the controller into the safety flags and takes the Nexgen power edge (see the header).
func _apply_power() -> void:
	safety.set_flag(SafetyState.FLAG_MAIN_POWER_OFF, not power.main_power_on)
	safety.set_flag(SafetyState.FLAG_MAIN_POWER_LOCKED_OUT, power.locked_out)
	safety.set_flag(SafetyState.FLAG_NEXGEN_POWER_OFF, not power.contactors_on)
	var leds: Dictionary = power.leds()
	if leds != _last_leds:
		_last_leds = leds
		_post(&"safety_controller_changed", [bool(leds["power_on"]), bool(leds["ready_for_restart"]), bool(leds["restart_photosensors"])])
	var on: bool = power.contactors_on
	if on == _nexgen_powered:
		return
	_nexgen_powered = on
	pf_acknowledged = false
	if not on:
		diagnostics.on_power_lost()
		accelerator.power_lost()
		# gameplay_assumption: the trouble light has no power either.
		_set_trouble_light(false)
	state_machine.handle(&"nexgen_power_changed", {"on": on}, store, safety)
	_post(&"nexgen_power_changed", [on])

func _on_component_state_changed(id: StringName, field: StringName, value: Variant) -> void:
	if field == ComponentStore.FIELD_SENSOR_STATE and id in NexgenCycle.TRACE_CONTACTS:
		_contact_dirty = true
	if field == ComponentStore.FIELD_OBSTRUCTION and id in [&"shark.pin_guide", &"shark.solenoid_linkage"]:
		removed_shark_slot = 0
	_post(&"component_state_changed", [id, field, value])


func _on_display_changed(code: String) -> void:
	_post(&"display_changed", [code])


func _on_repair_step_validated(procedure_id: StringName, step_id: StringName) -> void:
	_post(&"repair_step_validated", [procedure_id, step_id])


func _on_verification_changed(code: String, status: StringName) -> void:
	_post(&"verification_changed", [code, status])


func _on_machine_state_changed(from_state: StringName, to_state: StringName) -> void:
	if to_state in [&"running", &"machine_cycling_diagnostics"]:
		contact_stop_ms = -1
	elif contact_stop_ms < 0:
		contact_stop_ms = clock_ms
	if from_state == &"machine_cycling_diagnostics":
		safety.set_diagnostics(false, safety.enable_50_err)
		if to_state != &"stopped_fault":
			cycle.missed_pin = 0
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
	var optional: Dictionary = OPTIONAL_INPUT_FIELDS.get(event, {})
	if not optional.is_empty():
		spec = spec.merged(optional)
	var result: Dictionary = {}
	for key: Variant in payload:
		if not spec.has(str(key)):
			_fail("event '%s' has no payload key '%s'" % [event, str(key)])
			return {}
	for key: String in spec:
		if not payload.has(key) and not payload.has(StringName(key)):
			if optional.has(key):
				continue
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


## Reject partial or impossible stroke measurements before replay mutates
## a lane. JSON restores integer values as floats, so check the fraction too.
static func travel_error(event: StringName, payload: Dictionary) -> String:
	if event == &"motion_sampled":
		if payload.has("reverse_ms") or payload.has("lift_bind"):
			var ms: Variant = payload.get("reverse_ms", 0)
			if str(payload.get("component_id", "")) != String(NexgenCycle.TABLE) or not payload.get("lift_bind", false) is bool \
					or not (ms is int or ms is float) or int(ms) != ms or ms < 0 or ms > 1500:
				return "invalid table reversal observation"
		if payload.has("fingers"):
			var fingers: Variant = payload.fingers
			if str(payload.get("action", "")) != "lower_to_detect" or not (fingers is int or fingers is float) or int(fingers) != fingers or fingers < 0 or fingers > 1023:
				return "invalid detector finger mask"
		if payload.has("tong_open") and (not payload.tong_open is bool or str(payload.get("action", "")) not in ["lower_to_detect", "respot", "lower_to_set"]):
			return "invalid tong observation"
		var required: Dictionary = INPUT_EVENTS[event]
		for field: Variant in payload:
			if not required.has(field) and not OPTIONAL_INPUT_FIELDS[event].has(field):
				return "unknown motion observation field"
		if not payload.has_all(required.keys()) or not payload.get("stalled") is bool or not NexgenCycle.measured_stroke(
				StringName(str(payload.get("component_id", ""))), StringName(str(payload.get("action", "")))):
			return "invalid moving contact sample"
		for key: String in ["phase", "travel"]:
			var number: Variant = payload.get(key)
			if not (number is int or number is float) or int(number) != number or number < 0 or number > (1000 if key == "phase" else 2000):
				return "invalid shaft phase or travel"
		return ""
	if payload.has("excursion") or payload.has("endpoint"):
		if not (payload.has("excursion") and payload.has("endpoint")):
			return "stroke readings require excursion and endpoint together"
		for key: String in ["excursion", "endpoint"]:
			var value: Variant = payload[key]
			if not (value is int or value is float) or int(value) != value:
				return "stroke readings require integer measurements"
		if payload.endpoint < 0 or payload.endpoint > payload.excursion or payload.excursion > 2000:
			return "stroke readings require 0 <= endpoint <= excursion <= 2000"
		if event != &"motion_completed" or not NexgenCycle.measured_stroke(
				StringName(str(payload.get("component_id", ""))), StringName(str(payload.get("action", "")))):
			return "stroke readings require a table or sweep stroke"
	if payload.has("ball_against_pin"):
		if event != &"motion_blocked" or payload.size() != 3 or not payload.ball_against_pin is bool \
				or str(payload.get("component_id")) != "ball_accelerator.assembly" or str(payload.get("blocker_id")) != "":
			return "ball contact requires the shared accelerator"
	if payload.has("return_object"):
		if event != &"motion_blocked" or payload.size() != 3 or str(payload.get("component_id")) != "ball_accelerator.assembly" \
				or str(payload.get("blocker_id")) != "" or payload.return_object not in ["pin", "tool", "broken_part", "foreign_object"]:
			return "return_object requires a loose object in the shared accelerator"
	if payload.has("distributor_stopped"):
		if event != &"motion_blocked" or payload.size() != 3 or not payload.distributor_stopped is bool \
				or str(payload.get("component_id")) != "distributor.motor" or str(payload.get("blocker_id")) != "":
			return "distributor drive feedback requires a single motor observation"
	if payload.has("drive_resisted"):
		var blocker: Variant = payload.get("blocker_id")
		if event != &"motion_blocked" or payload.size() != 3 or not payload.drive_resisted is bool \
				or not (blocker is String or blocker is StringName) or not str(blocker).is_empty() \
				or StringName(str(payload.get("component_id", ""))) not in [NexgenCycle.TABLE, NexgenCycle.SWEEP]:
			return "drive resistance requires a single table or sweep measurement"
	return ""


func _check_values(event: StringName, payload: Dictionary) -> String:
	match event:
		&"component_interacted":
			if payload.has("elevator_grip") and (payload.interaction != &"clear_obstruction" or payload.component_id not in [&"elevator.assembly", &"elevator.top_bracket"]):
				return "elevator_grip must identify a pin in the elevator"
			if payload.has("shark_slot") and (payload.shark_slot not in [1, 2] or payload.interaction != &"clear_obstruction" or payload.component_id not in [&"shark.pin_guide", &"shark.solenoid_linkage"]):
				return "shark_slot must identify pin 1 or 2 of a shark obstruction"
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
			if payload.has("rod_contact") and payload.component_id not in [&"shark.pin_count_switch", NexgenCycle.G]:
				return "rod_contact requires the pin count switch or the guard switch"
		&"motion_sampled", &"motion_completed", &"motion_blocked":
			if not store.has_component(payload["component_id"]):
				return "%s: unknown component '%s'" % [event, payload["component_id"]]
			var problem := travel_error(event, payload)
			if not problem.is_empty():
				return problem
			if event == &"motion_blocked":
				if payload.has("guard_resisted") and payload["component_id"] != NexgenCycle.SWEEP:
					return "only the sweep measures guard resistance"
				if payload.has("shark_occupied") or payload.has("shark_departed"):
					if payload.component_id not in [&"shark.pin_guide", &"shark.solenoid_linkage"] or not payload.blocker_id.is_empty():
						return "guide contact requires a pin at the guide or linkage"
					if payload.has("shark_occupied") and (payload.has("shark_departed") or payload.shark_occupied not in [1, 2]):
						return "guide occupancy must identify a single arrival of one or two pins"
					if payload.has("shark_departed") and payload.shark_departed not in [0, 1, 2]:
						return "guide departure must identify a remaining pin or its slot"
				if payload.has("elevator_resisted") and (payload.component_id not in [&"elevator.assembly", &"elevator.top_bracket"] or not payload.blocker_id.is_empty()):
					return "elevator resistance requires pin contact at the elevator"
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
			if value is float and float(value) == roundf(float(value)):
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
