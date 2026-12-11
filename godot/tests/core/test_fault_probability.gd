extends GutTest
## SPEC section 8 probability math on synthetic configs: clamp, mode and training multipliers,
## p_none, the sum > 1 error (no normalisation, RNG untouched), cumulative selection boundaries.

const CODES: Dictionary = {
	"AA": {"code": "AA", "causes": [{"cause_id": "a1"}, {"cause_id": "a2"}], "eligible_states": ["running"]},
	"BB": {"code": "BB", "causes": [{"cause_id": "b1"}], "eligible_states": ["running"]},
	"CC": {"code": "CC", "causes": [{"cause_id": "c1"}], "eligible_states": ["running"]},
}
const EFFECTS: Dictionary = {
	"AA": {"a1": [[{"component_id": "table.swing_shaft", "field": "obstruction", "value": "pin"}]], "a2": [[{"component_id": "table.ts1_mechanism", "field": "mechanical_condition", "value": "worn"}], [{"component_id": "table.ts1_mechanism", "field": "mechanical_condition", "value": "loose"}]]},
	"BB": {"b1": [[{"component_id": "tower.ts2_spring", "field": "mechanical_condition", "value": "worn"}]]},
	"CC": {"c1": [[{"component_id": "sweep.drive_belt", "field": "mechanical_condition", "value": "worn"}]]},
}


func _config(base: Dictionary, modes: Dictionary = {"center_operations": 1.0, "free_bowling": 0.0, "double": 2.0}, training: Dictionary = {}) -> Dictionary:
	return {"base_probabilities": base, "mode_multipliers": modes, "training_multipliers": training}


func _engine(base: Dictionary, game_mode: StringName = &"center_operations", training: Dictionary = {}, seed_value: int = 7) -> FaultEngine:
	return FaultEngine.new(CoreTestSupport.data(), seed_value, game_mode, _config(base, {"center_operations": 1.0, "free_bowling": 0.0, "double": 2.0}, training), CODES, EFFECTS)


func test_real_config_is_valid() -> void:
	var engine: FaultEngine = FaultEngine.new(CoreTestSupport.data(), 1, &"center_operations")
	assert_true(engine.config_ok, ", ".join(engine.config_errors))
	assert_almost_eq(engine.probability_of("J1"), 0.005, 1e-12)
	assert_almost_eq(engine.probability_of("50"), 0.0002, 1e-12)
	var free: FaultEngine = FaultEngine.new(CoreTestSupport.data(), 1, &"free_bowling")
	assert_eq(free.probability_of("J1"), 0.0, "free_bowling multiplier is 0")


func test_mode_multiplier_and_clamp() -> void:
	var engine: FaultEngine = _engine({"AA": 0.2, "BB": 0.6, "CC": 0.0}, &"double")
	assert_almost_eq(engine.probability_of("AA"), 0.4, 1e-12)
	assert_eq(engine.probability_of("BB"), 1.0, "0.6 * 2 clamps to 1")
	assert_eq(engine.probability_of("CC"), 0.0)
	assert_eq(_engine({"AA": 0.2, "BB": 0.6, "CC": 0.0}, &"free_bowling").probability_of("AA"), 0.0)


func test_training_multiplier_defaults_to_one() -> void:
	var engine: FaultEngine = _engine({"AA": 0.1, "BB": 0.1, "CC": 0.1}, &"center_operations", {"AA": 3.0, "BB": 0.0})
	assert_almost_eq(engine.probability_of("AA"), 0.3, 1e-12)
	assert_eq(engine.probability_of("BB"), 0.0)
	assert_almost_eq(engine.probability_of("CC"), 0.1, 1e-12, "no training entry = 1.0")
	assert_eq(_engine({"AA": 0.5, "BB": 0.1, "CC": 0.1}, &"center_operations", {"AA": 10.0}).probability_of("AA"), 1.0)


func test_p_none_is_one_minus_sum() -> void:
	var engine: FaultEngine = _engine({"AA": 0.2, "BB": 0.3, "CC": 0.0})
	var draw: FaultDraw = engine.evaluate_codes(&"ball_detected", PackedStringArray(["AA", "BB", "CC"]))
	assert_true(draw.ok)
	assert_almost_eq(draw.p_sum, 0.5, 1e-12)
	assert_almost_eq(draw.p_none, 0.5, 1e-12)
	assert_true(draw.u >= 0.0 and draw.u < 1.0)
	assert_eq(draw.eligible, PackedStringArray(["AA", "BB", "CC"]))


func test_sum_above_one_is_an_error_and_rng_untouched() -> void:
	var engine: FaultEngine = _engine({"AA": 0.6, "BB": 0.6, "CC": 0.0})
	var before: String = str(engine.snapshot()["rng_state"])
	var draw: FaultDraw = engine.evaluate_codes(&"ball_detected", PackedStringArray(["AA", "BB"]))
	assert_push_error("exceeds 1")
	assert_false(draw.ok)
	assert_string_contains(draw.error, "never normalise")
	assert_eq(draw.code, "")
	assert_eq(draw.u, -1.0)
	assert_almost_eq(float(draw.p["AA"]), 0.6, 1e-12, "no normalisation")
	assert_eq(str(engine.snapshot()["rng_state"]), before)
	var exact: FaultDraw = _engine({"AA": 0.5, "BB": 0.5, "CC": 0.0}).evaluate_codes(&"ball_detected", PackedStringArray(["AA", "BB"]))
	assert_true(exact.ok, "a sum of exactly 1 is allowed")
	assert_eq(exact.p_none, 0.0)


func test_cumulative_selection_boundaries() -> void:
	var eligible: PackedStringArray = PackedStringArray(["AA", "BB", "CC"])
	var p: Dictionary = {"AA": 0.2, "BB": 0.3, "CC": 0.0}
	assert_eq(FaultEngine.select(0.0, eligible, p), "AA")
	assert_eq(FaultEngine.select(0.19999, eligible, p), "AA")
	assert_eq(FaultEngine.select(0.2, eligible, p), "BB")
	assert_eq(FaultEngine.select(0.49999, eligible, p), "BB")
	assert_eq(FaultEngine.select(0.5, eligible, p), "", "p_none region")
	assert_eq(FaultEngine.select(0.9999999, eligible, p), "")


## Seeds computed from the RNG itself: the first u of a seed decides the code.
func _seed_with_first_u(low: float, high: float) -> int:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	for candidate: int in 10000:
		rng.seed = candidate
		var u: float = float(rng.randi()) / 4294967296.0
		if u >= low and u < high:
			return candidate
	return -1


func test_seeded_draw_selects_by_cumulative_distribution() -> void:
	var base: Dictionary = {"AA": 0.2, "BB": 0.3, "CC": 0.0}
	var eligible: PackedStringArray = PackedStringArray(["AA", "BB", "CC"])
	var cases: Array = [[0.0, 0.2, "AA"], [0.2, 0.5, "BB"], [0.5, 1.0, ""]]
	for case: Array in cases:
		var seed_value: int = _seed_with_first_u(case[0], case[1])
		assert_ne(seed_value, -1)
		var draw: FaultDraw = _engine(base, &"center_operations", {}, seed_value).evaluate_codes(&"pins_settled", eligible)
		assert_true(draw.u >= float(case[0]) and draw.u < float(case[1]))
		assert_eq(draw.code, str(case[2]), "seed %d u %f" % [seed_value, draw.u])
		if draw.code == "AA":
			assert_true(["a1", "a2"].has(draw.cause_id))
			assert_true(draw.variant_index >= 0)
		elif draw.code.is_empty():
			assert_eq(draw.cause_id, "")
			assert_eq(draw.variant_index, -1)


func test_p_none_zero_always_yields_a_code() -> void:
	var engine: FaultEngine = _engine({"AA": 0.5, "BB": 0.5, "CC": 0.0})
	for i: int in 50:
		var draw: FaultDraw = engine.evaluate_codes(&"ball_detected", PackedStringArray(["AA", "BB"]))
		assert_true(draw.code == "AA" or draw.code == "BB", "p_none = 0: exactly one code")


func test_invalid_configs_are_rejected() -> void:
	var data: CoreData = CoreTestSupport.data()
	var unknown_mode: FaultEngine = FaultEngine.new(data, 1, &"league_night", _config({"AA": 0.1, "BB": 0.1, "CC": 0.1}), CODES, EFFECTS)
	assert_push_error("unknown mode")
	assert_false(unknown_mode.config_ok)
	var draw: FaultDraw = unknown_mode.evaluate_codes(&"ball_detected", PackedStringArray(["AA"]))
	assert_push_error("invalid probability config")
	assert_false(draw.ok)
	var bad_base: FaultEngine = FaultEngine.new(data, 1, &"center_operations", _config({"AA": 1.5, "BB": "0.1", "CC": 0.1}), CODES, EFFECTS)
	assert_push_error("base_probabilities[AA]")
	assert_push_error("base_probabilities[BB]")
	assert_false(bad_base.config_ok)
	var bad_multiplier: FaultEngine = FaultEngine.new(data, 1, &"center_operations", _config({"AA": 0.1, "BB": 0.1, "CC": 0.1}, {"center_operations": -1.0}, {"AA": -2.0}), CODES, EFFECTS)
	assert_push_error("mode_multipliers[center_operations]")
	assert_push_error("training_multipliers[AA]")
	assert_false(bad_multiplier.config_ok)
	var missing: FaultEngine = FaultEngine.new(data, 1, &"center_operations", _config({"AA": 0.1, "ZZ": 0.1}), CODES, EFFECTS)
	assert_push_error("unknown code 'ZZ'")
	assert_push_error("missing code 'BB'")
	assert_push_error("missing code 'CC'")
	assert_false(missing.config_ok)
