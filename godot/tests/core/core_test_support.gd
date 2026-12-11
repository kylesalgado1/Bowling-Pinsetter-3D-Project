class_name CoreTestSupport
extends RefCounted
## Shared helpers for the logic-core GUT tests (not a test file itself: no test_ prefix).

const J1_PROBABILITY: float = 0.005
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
	var entry: Dictionary = data().error_codes["J1"]
	return entry["causes"]


## The first seed >= start whose FIRST FaultEngine draw raises J1 with this cause and variant when
## J1 is the only eligible code with probability J1_PROBABILITY. Mirrors FaultEngine's RNG use:
## u = randi() / 2^32, then randi_range over the causes, then randi_range over the variants.
static func find_j1_seed(cause_id: String, variant: int, start: int = 0) -> int:
	var causes: Array = j1_causes()
	var cause_index: int = -1
	for i: int in causes.size():
		if str((causes[i] as Dictionary)["cause_id"]) == cause_id:
			cause_index = i
	var variant_count: int = FaultEffects.variants("J1", cause_id).size()
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	for candidate: int in range(start, start + 2000000):
		rng.seed = candidate
		var u: float = float(rng.randi()) / 4294967296.0
		if u >= J1_PROBABILITY:
			continue
		if rng.randi_range(0, causes.size() - 1) != cause_index:
			continue
		if rng.randi_range(0, variant_count - 1) == variant:
			return candidate
	return -1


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
