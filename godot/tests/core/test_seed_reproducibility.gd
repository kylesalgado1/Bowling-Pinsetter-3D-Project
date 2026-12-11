extends GutTest
## Same seed -> same draws; different seeds -> different draws.

const CODES: Dictionary = {
	"AA": {"code": "AA", "causes": [{"cause_id": "a1"}, {"cause_id": "a2"}], "eligible_states": ["running"]},
	"BB": {"code": "BB", "causes": [{"cause_id": "b1"}], "eligible_states": ["running"]},
}
const EFFECTS: Dictionary = {
	"AA": {"a1": [[{"component_id": "table.swing_shaft", "field": "obstruction", "value": "pin"}], [{"component_id": "table.swing_shaft", "field": "obstruction", "value": "tool"}]], "a2": [[{"component_id": "table.ts1_mechanism", "field": "mechanical_condition", "value": "worn"}]]},
	"BB": {"b1": [[{"component_id": "tower.ts2_spring", "field": "mechanical_condition", "value": "worn"}]]},
}
const CONFIG: Dictionary = {"base_probabilities": {"AA": 0.3, "BB": 0.3}, "mode_multipliers": {"center_operations": 1.0}, "training_multipliers": {}}


func _draws(seed_value: int, count: int) -> Array:
	var engine: FaultEngine = FaultEngine.new(CoreTestSupport.data(), seed_value, &"center_operations", CONFIG, CODES, EFFECTS)
	var result: Array = []
	for i: int in count:
		result.append(engine.evaluate_codes(&"ball_detected", PackedStringArray(["AA", "BB"])).to_dict())
	return result


func test_same_seed_same_draws() -> void:
	var first: Array = _draws(12345, 200)
	var second: Array = _draws(12345, 200)
	assert_eq(JSON.stringify(first), JSON.stringify(second))
	var codes: PackedStringArray = PackedStringArray()
	for draw: Dictionary in first:
		codes.append(str(draw["code"]))
	assert_true(codes.has("AA") and codes.has("BB") and codes.has(""), "the sequence covers every outcome")


func test_different_seeds_differ() -> void:
	assert_ne(JSON.stringify(_draws(1, 50)), JSON.stringify(_draws(2, 50)))
	assert_ne(JSON.stringify(_draws(12345, 50)), JSON.stringify(_draws(54321, 50)))


func test_lane_simulation_is_deterministic() -> void:
	var a: LaneSimulation = CoreTestSupport.new_sim(99)
	var b: LaneSimulation = CoreTestSupport.new_sim(99)
	for i: int in 300:
		a.handle_event(&"ball_detected")
		b.handle_event(&"ball_detected")
	assert_eq(JSON.stringify(a.snapshot()), JSON.stringify(b.snapshot()))
	assert_eq(a.draw_log.size(), b.draw_log.size())
