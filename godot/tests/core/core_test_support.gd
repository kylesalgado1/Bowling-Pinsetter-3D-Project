class_name CoreTestSupport
extends RefCounted
## Shared helpers for the logic-core GUT tests (not a test file itself: no test_ prefix).

## Every J1 (cause, variant) pair with the interaction that reveals it and the documented repair.
## inspect/measure fields per docs/adr/0004; repairs per data/repair_procedures/J1.json.
const J1_CASES: Array[Dictionary] = [
	{"cause_id": "foreign_object", "variant": 0, "observe": ["table.swing_shaft", "inspect", ""], "repair": ["table.swing_shaft", "clear_obstruction", ""], "step": ["j1_foreign_object", "remove_stuck_object"]},
	{"cause_id": "foreign_object", "variant": 1, "observe": ["table.swing_shaft", "inspect", ""], "repair": ["table.swing_shaft", "clear_obstruction", ""], "step": ["j1_foreign_object", "remove_stuck_object"]},
	{"cause_id": "foreign_object", "variant": 2, "observe": ["table.swing_shaft", "inspect", ""], "repair": ["table.swing_shaft", "clear_obstruction", ""], "step": ["j1_foreign_object", "remove_stuck_object"]},
	{"cause_id": "ts1_adjust", "variant": 0, "observe": ["table.ts1_mechanism", "inspect", ""], "repair": ["table.ts1_mechanism", "adjust", ""], "step": ["j1_ts1_adjust", "adjust_ts1_mechanism"]},
	{"cause_id": "ts1_short", "variant": 0, "observe": ["table.switch_ts1", "measure", "ohmmeter"], "repair": ["table.switch_ts1", "replace", ""], "step": ["j1_ts1_short", "replace_ts1_switch"]},
	{"cause_id": "ts1_short", "variant": 1, "observe": ["wiring.switch_ts1", "measure", "ohmmeter"], "repair": ["wiring.switch_ts1", "replace", ""], "step": ["j1_ts1_short", "repair_ts1_wiring"]},
]
## Every J2 (cause, variant) pair, same shape as J1_CASES; repairs per data/repair_procedures/J2.json.
const J2_CASES: Array[Dictionary] = [
	{"cause_id": "wedged_object", "variant": 0, "observe": ["table.assembly", "inspect", ""], "repair": ["table.assembly", "clear_obstruction", ""], "step": ["j2_wedged_object", "remove_wedged_object"]},
	{"cause_id": "wedged_object", "variant": 1, "observe": ["table.assembly", "inspect", ""], "repair": ["table.assembly", "clear_obstruction", ""], "step": ["j2_wedged_object", "remove_wedged_object"]},
	{"cause_id": "wedged_object", "variant": 2, "observe": ["table.assembly", "inspect", ""], "repair": ["table.assembly", "clear_obstruction", ""], "step": ["j2_wedged_object", "remove_wedged_object"]},
	{"cause_id": "table_height", "variant": 0, "observe": ["table.height_adjustment", "inspect", ""], "repair": ["table.height_adjustment", "adjust", ""], "step": ["j2_table_height", "adjust_table_height"]},
	{"cause_id": "table_height", "variant": 1, "observe": ["table.angle_adjustment.01", "inspect", ""], "repair": ["table.angle_adjustment.01", "adjust", ""], "step": ["j2_table_height", "adjust_angle_1"]},
	{"cause_id": "table_height", "variant": 2, "observe": ["table.angle_adjustment.02", "inspect", ""], "repair": ["table.angle_adjustment.02", "adjust", ""], "step": ["j2_table_height", "adjust_angle_2"]},
	{"cause_id": "ts2_spring", "variant": 0, "observe": ["tower.ts2_spring", "inspect", ""], "repair": ["tower.ts2_spring", "adjust", ""], "step": ["j2_ts2_spring", "adjust_ts2_spring"]},
	{"cause_id": "wiring", "variant": 0, "observe": ["wiring.switch_ts2", "measure", "ohmmeter"], "repair": ["wiring.switch_ts2", "replace", ""], "step": ["j2_wiring", "repair_ts2_wiring"]},
]
## Every EL (cause, variant) pair; repairs per data/repair_procedures/EL.json (generic clear flow).
const EL_CASES: Array[Dictionary] = [
	{"cause_id": "shark_jam", "variant": 0, "variant_id": "pin_jam_at_shark_guides", "observe": ["shark.pin_guide", "inspect", ""], "repair": ["shark.pin_guide", "clear_obstruction", ""], "step": ["el_shark_jam", "clear_shark_pin_guides"]},
	{"cause_id": "shark_jam", "variant": 1, "variant_id": "pins_hold_solenoid_linkage", "observe": ["shark.solenoid_linkage", "inspect", ""], "repair": ["shark.solenoid_linkage", "clear_obstruction", ""], "step": ["el_shark_jam", "clear_pins_holding_solenoid_linkage"]},
	{"cause_id": "switch_stuck", "variant": 0, "variant_id": "pin_count_switch_stuck_closed", "observe": ["shark.pin_count_switch", "inspect", ""], "repair": ["shark.pin_count_switch", "adjust", ""], "step": ["el_switch_stuck", "adjust_pin_count_switch"]},
	{"cause_id": "wiring", "variant": 0, "variant_id": "pin_count_wiring_shorted", "observe": ["wiring.pin_count_switch", "measure", "ohmmeter"], "repair": ["wiring.pin_count_switch", "replace", ""], "step": ["el_wiring", "repair_pin_count_wiring"]},
	{"cause_id": "cpu", "variant": 0, "variant_id": "cpu_pcb_defective", "observe": ["nexgen.cpu_pcb", "measure", "ohmmeter"], "repair": ["nexgen.cpu_pcb", "replace", ""], "step": ["el_cpu", "replace_cpu_pcb"]},
]
## Every EJ (cause, variant) pair; repairs per data/repair_procedures/EJ.json. "lockout": the
## GS-X elevator jam flow (bb_om_47_902005_gbr p.38): STOP, main power off and locked out, rear
## elevator guard removed, the jam cleared, the guard reinstalled, the controller restarted, PF
## cleared with STOP/RUN.
const EJ_CASES: Array[Dictionary] = [
	{"cause_id": "shovel_wedged", "variant": 0, "variant_id": "flipped_shovel", "lockout": true, "observe": ["elevator.shovel", "inspect", ""], "repair": ["elevator.shovel", "adjust", ""], "step": ["ej_shovel_wedged", "free_flipped_shovel"]},
	{"cause_id": "pin_caught", "variant": 0, "variant_id": "pin_at_top_bracket", "lockout": true, "observe": ["elevator.top_bracket", "inspect", ""], "repair": ["elevator.top_bracket", "clear_obstruction", ""], "step": ["ej_pin_caught", "clear_pin_at_top_bracket"]},
	{"cause_id": "pin_caught", "variant": 1, "variant_id": "pin_at_bottom", "lockout": true, "observe": ["elevator.assembly", "inspect", ""], "repair": ["elevator.assembly", "clear_obstruction", ""], "step": ["ej_pin_caught", "clear_pin_at_bottom"]},
	{"cause_id": "transport_bind", "variant": 0, "variant_id": "transport_bind", "observe": ["distributor.transport_drive", "inspect", ""], "repair": ["distributor.transport_drive", "adjust", ""], "step": ["ej_transport_bind", "free_transport_drive"]},
	{"cause_id": "distributor_motor", "variant": 0, "variant_id": "distributor_motor_open_circuit", "observe": ["distributor.motor", "measure", "ohmmeter"], "repair": ["distributor.motor", "replace", ""], "step": ["ej_distributor_motor", "replace_distributor_motor"]},
	{"cause_id": "distributor_motor", "variant": 1, "variant_id": "distributor_motor_broken", "observe": ["distributor.motor", "inspect", ""], "repair": ["distributor.motor", "replace", ""], "step": ["ej_distributor_motor", "replace_distributor_motor"]},
	{"cause_id": "belt_loose", "variant": 0, "variant_id": "belt_loose", "observe": ["distributor.motor_belt", "inspect", ""], "repair": ["distributor.motor_belt", "adjust", ""], "step": ["ej_belt_loose", "tighten_motor_belt"]},
]
## Every BA (cause, variant) pair; repairs per data/repair_procedures/BA.json.
const BA_CASES: Array[Dictionary] = [
	{"cause_id": "stuck_object", "variant": 0, "variant_id": "ball_in_accelerator", "observe": ["ball_accelerator.assembly", "inspect", ""], "repair": ["ball_accelerator.assembly", "clear_obstruction", ""], "step": ["ba_stuck_object", "clear_accelerator"]},
	{"cause_id": "stuck_object", "variant": 1, "variant_id": "pin_in_accelerator", "observe": ["ball_accelerator.assembly", "inspect", ""], "repair": ["ball_accelerator.assembly", "clear_obstruction", ""], "step": ["ba_stuck_object", "clear_accelerator"]},
	{"cause_id": "as_cable", "variant": 0, "variant_id": "as_cable_disconnected", "observe": ["ball_accelerator.as_cable", "inspect", ""], "repair": ["ball_accelerator.as_cable", "connect", ""], "step": ["ba_as_cable", "reconnect_as_cable"]},
	{"cause_id": "as_cable", "variant": 1, "variant_id": "as_cable_broken", "observe": ["ball_accelerator.as_cable", "measure", "ohmmeter"], "repair": ["ball_accelerator.as_cable", "replace", ""], "step": ["ba_as_cable", "repair_as_cable"]},
]
## The switch each switch-derived code is read from (its registry sensor_conditions). EJ and BA
## are derived from driven-part states (elevator.assembly / ball_accelerator.motor), not a switch.
const CODE_SWITCH: Dictionary = {"J1": "table.switch_ts1", "J2": "tower.switch_ts2", "EL": "shark.pin_count_switch"}
## Every supported code's driven-part (or switch) evidence after a cause: component, field, value.
const CODE_EVIDENCE: Dictionary = {
	"J1": ["table.switch_ts1", "sensor_state", "closed", "open"],
	"J2": ["tower.switch_ts2", "sensor_state", "closed", "open"],
	"EL": ["shark.pin_count_switch", "sensor_state", "closed", "open"],
	"EJ": ["elevator.assembly", "operational_status", "failed", "running"],
	"BA": ["ball_accelerator.motor", "operational_status", "failed", "running"],
}

static var _data: CoreData = null


## The repository data, loaded once per run.
static func data() -> CoreData:
	if _data == null:
		_data = CoreData.load_from(CoreData.default_root())
	return _data


## A fresh, independent CoreData (for tests that mutate procedures).
static func fresh_data() -> CoreData:
	return CoreData.load_from(CoreData.default_root())


static func new_sim(seed_value: int = 1, game_mode: StringName = &"center_operations", start_state: StringName = &"running") -> LaneSimulation:
	return LaneSimulation.new(data(), seed_value, game_mode, start_state)


static func j1_causes() -> Array:
	return causes_of("J1")


static func causes_of(code: String) -> Array:
	var entry: Dictionary = data().error_codes[code]
	return entry["causes"]


## The cases of a supported code (J1_CASES ... BA_CASES).
static func cases_of(code: String) -> Array[Dictionary]:
	match code:
		"J1":
			return J1_CASES
		"J2":
			return J2_CASES
		"EL":
			return EL_CASES
		"EJ":
			return EJ_CASES
		"BA":
			return BA_CASES
	return []


## Advances a solo lane's clock (asserts it was accepted).
static func advance(sim: LaneSimulation, seconds: float) -> void:
	var ok: bool = sim.advance_time(seconds)
	assert(ok, "advance_time refused: %s" % sim.last_event_error)


## Runs a healthy lane for `seconds`, pulsing EC every `period` seconds (what the elevator scene
## reports while the shovels turn), so the EJ watchdog never runs out.
static func run_with_pulses(sim: LaneSimulation, seconds: float, period: float = 2.0) -> void:
	var left: float = seconds
	while left > 0.0:
		var step: float = minf(period, left)
		advance(sim, step)
		sim.handle_event(&"elevator_pulsed")
		left -= step


## Running-state codes in manual order, excluding diagnostics and refused restarts.
static func running_codes() -> PackedStringArray:
	return PackedStringArray([
		"01", "02", "03", "04", "05", "06", "07", "08", "09", "10", "P0",
		"60", "61", "62", "63", "64", "65", "66", "67",
		"70", "71", "72", "73", "74", "75", "76", "EL", "EJ", "J1", "J2", "BA",
	])


## [low, high): the u window that selects `code` on the first draw of a fresh running lane, from
## the real engine's eligible set (data order) and probabilities. [0, 0] when not eligible.
static func draw_window(code: String) -> Array[float]:
	var store: ComponentStore = ComponentStore.new(data().components)
	var sensors: SensorModel = SensorModel.new(store)
	sensors.recompute()
	var engine: FaultEngine = FaultEngine.new(data(), 0, &"center_operations")
	var low: float = 0.0
	for eligible: String in engine.eligible_codes(&"running", PackedStringArray(), store, SafetyState.new()):
		var p: float = engine.probability_of(eligible)
		if eligible == code:
			return [low, low + p]
		low += p
	return [0.0, 0.0]


## The first seed >= start whose FIRST FaultEngine draw on a fresh running lane raises `code` with
## this cause and variant. Mirrors FaultEngine's RNG use: u = randi() / 2^32 (inside the code's
## cumulative window), then randi_range over the causes, then randi_range over the variants.
static func find_seed(code: String, cause_id: String, variant: int, start: int = 0) -> int:
	var window: Array[float] = draw_window(code)
	if window[1] <= window[0]:
		return -1
	var causes: Array = []
	for cause: Dictionary in causes_of(code):
		if FaultEffects.cause_ids(code).has(str(cause["cause_id"])):
			causes.append(cause)
	var cause_index: int = -1
	for i: int in causes.size():
		if str((causes[i] as Dictionary)["cause_id"]) == cause_id:
			cause_index = i
	var variant_count: int = FaultEffects.variants(code, cause_id).size()
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	for candidate: int in range(start, start + 2000000):
		rng.seed = candidate
		var u: float = float(rng.randi()) / 4294967296.0
		if u < window[0] or u >= window[1]:
			continue
		if rng.randi_range(0, causes.size() - 1) != cause_index:
			continue
		if rng.randi_range(0, variant_count - 1) == variant:
			return candidate
	return -1


## find_seed for J1 (J1 is first in data order, so its window starts at 0).
static func find_j1_seed(cause_id: String, variant: int, start: int = 0) -> int:
	return find_seed("J1", cause_id, variant, start)


static func interact(sim: LaneSimulation, component_id: String, interaction: String, tool: String = "") -> InteractionResult:
	sim.handle_event(&"component_interacted", {"component_id": component_id, "interaction": interaction, "tool": tool})
	return sim.last_interaction


static func isolate_front(sim: LaneSimulation) -> void:
	sim.handle_event(&"stop_run_changed", {"run": false})


static func isolate_rear(sim: LaneSimulation) -> void:
	sim.handle_event(&"mechanic_stop_switch_changed", {"on": false})


static func restart_front(sim: LaneSimulation) -> void:
	sim.handle_event(&"stop_run_changed", {"run": true})


static func restart_rear(sim: LaneSimulation) -> void:
	sim.handle_event(&"mechanic_stop_switch_changed", {"on": true})
	sim.handle_event(&"stop_run_changed", {"run": true})


## GS-X OM p.38 step 1 / p.35: main power switch off and locked out with a lockout device.
static func lock_out(sim: LaneSimulation) -> void:
	sim.handle_event(&"main_power_switch_changed", {"on": false})
	sim.handle_event(&"main_power_lockout_changed", {"locked": true})


## GS-X OM p.17 / p.38 step 5: lockout removed, main power on, photosensor restart, restart. The
## Nexgen then shows PF until STOP/RUN is toggled (restart_front from STOP).
static func power_up(sim: LaneSimulation) -> void:
	sim.handle_event(&"main_power_lockout_changed", {"locked": false})
	sim.handle_event(&"main_power_switch_changed", {"on": true})
	sim.handle_event(&"photosensor_restart_pressed")
	sim.handle_event(&"safety_restart_pressed")


static func sensor(sim: LaneSimulation, id: String) -> String:
	return str(sim.store.get_field(id, &"sensor_state"))


## True when every value in `value` (recursively) is JSON-safe: String, bool, int, float, null,
## Array, Dictionary with String keys. Returns the offending path or "".
static func json_problem(value: Variant, path: String = "$") -> String:
	if value == null or value is String or value is bool or value is int or value is float:
		return ""
	if value is Array:
		var items: Array = value
		for i: int in items.size():
			var problem: String = json_problem(items[i], "%s[%d]" % [path, i])
			if not problem.is_empty():
				return problem
		return ""
	if value is Dictionary:
		var dict: Dictionary = value
		for key: Variant in dict:
			if not (key is String):
				return "%s: key %s is %s" % [path, str(key), type_string(typeof(key))]
			var problem: String = json_problem(dict[key], "%s.%s" % [path, key])
			if not problem.is_empty():
				return problem
		return ""
	return "%s is %s" % [path, type_string(typeof(value))]
