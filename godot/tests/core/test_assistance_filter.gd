extends GutTest
## AssistanceFilter: the exact snapshot of docs/adr/0004, per-level permissions, hidden data
## only with beginner + reveal, only inspected observations, JSON-serialisable values.

const BRIEF_KEYS: Array = [
	"assistance_level", "available_docs", "camera_target", "completed_steps", "confirmed_root_cause",
	"displayed_code", "inspected_components", "lane_id", "machine_state", "permissions",
	"player_location", "repair_progress", "revealed_fault", "safety", "selected_tool",
	"sensor_readings", "suspected_causes", "trouble_light", "verification_status",
]
const SCENE: Dictionary = {"lane_id": "lane_07", "player_location": "mechanic_area", "camera_target": &"table.swing_shaft", "selected_tool": "", "debug_secret": "x"}


func _stopped_sim() -> LaneSimulation:
	var sim: LaneSimulation = CoreTestSupport.new_sim(41)
	sim.force_fault("J1", "foreign_object", 1)
	sim.handle_event(&"ball_detected")
	CoreTestSupport.isolate_rear(sim)
	return sim


func _sorted_keys(dict: Dictionary) -> Array:
	var keys: Array = []
	for key: Variant in dict:
		keys.append(str(key))
	keys.sort()
	return keys


func test_exact_key_set_and_json_values() -> void:
	var sim: LaneSimulation = _stopped_sim()
	for level: StringName in [&"beginner", &"intermediate", &"expert"]:
		for reveal: bool in [false, true]:
			var ctx: Dictionary = sim.context_snapshot(level, reveal, SCENE)
			assert_eq(_sorted_keys(ctx), BRIEF_KEYS)
			var sorted_filter_keys: Array = Array(AssistanceFilter.KEYS)
			sorted_filter_keys.sort()
			assert_eq(sorted_filter_keys, BRIEF_KEYS)
			assert_eq(CoreTestSupport.json_problem(ctx), "", "JSON-safe values only")
			var parsed: Variant = JSON.parse_string(JSON.stringify(ctx))
			assert_true(parsed is Dictionary)
			assert_eq(_sorted_keys(parsed), BRIEF_KEYS)
			assert_eq(JSON.stringify(parsed).length() > 0, true)
			assert_eq(_sorted_keys(ctx["safety"]), ["isolated", "main_power_locked_out", "main_power_off", "mechanic_stop_switch_off", "nexgen_power_off", "stop_run_at_stop"])
			assert_eq(_sorted_keys(ctx["permissions"]), ["auto_camera", "highlight_suspects", "reveal_root_cause", "step_guidance"])


func test_values_from_the_simulation() -> void:
	var sim: LaneSimulation = _stopped_sim()
	var ctx: Dictionary = sim.context_snapshot(&"beginner", false, SCENE)
	assert_eq(ctx["lane_id"], "lane_07")
	assert_eq(ctx["assistance_level"], "beginner")
	assert_eq(ctx["machine_state"], "clearing")
	assert_eq(ctx["displayed_code"], "J1")
	assert_eq(ctx["trouble_light"], true)
	assert_eq((ctx["sensor_readings"] as Dictionary)["table.switch_ts1"], "closed")
	assert_eq((ctx["sensor_readings"] as Dictionary).size(), sim.store.switch_ids().size())
	assert_eq(ctx["safety"], {"mechanic_stop_switch_off": true, "stop_run_at_stop": false, "main_power_off": false, "main_power_locked_out": false, "nexgen_power_off": false, "isolated": true})
	assert_eq(ctx["player_location"], "mechanic_area")
	assert_eq(ctx["camera_target"], "table.swing_shaft")
	assert_eq(ctx["selected_tool"], null, "an empty tool is null")
	assert_eq(ctx["available_docs"], ["GS-TS-47-902739-000", "bb_osm_47_902735_000", "bb_parts_47_902712_000", "bb_om_47_902005_gbr"])
	assert_eq(ctx["verification_status"], "none")
	assert_eq(ctx["repair_progress"], [
		{"procedure_id": "j1_foreign_object", "completed": 0, "total": 1},
		{"procedure_id": "j1_ts1_adjust", "completed": 0, "total": 1},
		{"procedure_id": "j1_ts1_short", "completed": 0, "total": 1},
	])
	assert_eq(ctx["completed_steps"], [])
	var defaults: Dictionary = sim.context_snapshot(&"beginner", false, {})
	assert_eq(defaults["lane_id"], "lane_01")
	assert_eq(defaults["camera_target"], null)


func test_permissions_per_level() -> void:
	var sim: LaneSimulation = _stopped_sim()
	assert_eq(sim.context_snapshot(&"beginner", false, SCENE)["permissions"], {"highlight_suspects": true, "auto_camera": true, "step_guidance": true, "reveal_root_cause": false})
	assert_eq(sim.context_snapshot(&"beginner", true, SCENE)["permissions"], {"highlight_suspects": true, "auto_camera": true, "step_guidance": true, "reveal_root_cause": true})
	assert_eq(sim.context_snapshot(&"intermediate", true, SCENE)["permissions"], {"highlight_suspects": true, "auto_camera": false, "step_guidance": false, "reveal_root_cause": false})
	assert_eq(sim.context_snapshot(&"expert", true, SCENE)["permissions"], {"highlight_suspects": false, "auto_camera": false, "step_guidance": false, "reveal_root_cause": false})
	CoreTestSupport.interact(sim, "table.swing_shaft", "inspect")
	assert_eq((sim.context_snapshot(&"intermediate", false, SCENE)["permissions"] as Dictionary)["step_guidance"], true, "after an engine confirmation")


func test_expert_hides_suspects() -> void:
	var sim: LaneSimulation = _stopped_sim()
	assert_eq((sim.context_snapshot(&"beginner", false, SCENE)["suspected_causes"] as Array).size(), 3)
	assert_eq((sim.context_snapshot(&"intermediate", false, SCENE)["suspected_causes"] as Array).size(), 3)
	assert_eq(sim.context_snapshot(&"expert", false, SCENE)["suspected_causes"], [])
	var suspect: Dictionary = (sim.context_snapshot(&"beginner", false, SCENE)["suspected_causes"] as Array)[0]
	assert_eq(suspect, {"code": "J1", "cause_id": "foreign_object", "component_ids": ["table.assembly", "table.swing_shaft"]})


func test_actual_fault_only_for_beginner_with_reveal() -> void:
	var sim: LaneSimulation = _stopped_sim()
	var revealed: Dictionary = sim.context_snapshot(&"beginner", true, SCENE)["revealed_fault"]
	assert_eq([revealed["code"], revealed["cause_id"]], ["J1", "foreign_object"])
	# variant_id (2026-12-11): the actual variant's id, hidden like the rest of actual_fault.
	assert_eq(revealed["variant_id"], FaultEffects.variant_ids("J1", "foreign_object")[sim.diagnostics.actual_fault.variant_index])
	for combo: Array in [[&"beginner", false], [&"intermediate", true], [&"expert", true]]:
		var ctx: Dictionary = sim.context_snapshot(combo[0], combo[1], SCENE)
		assert_eq(ctx["revealed_fault"], null)
		var text: String = JSON.stringify(ctx)
		assert_false(text.contains("broken_part"), "the hidden variant never leaks")
		assert_false(text.contains("variant"))
		assert_false(text.contains("rng"))
		assert_eq(ctx["confirmed_root_cause"], null)


func test_only_inspected_observations() -> void:
	var sim: LaneSimulation = _stopped_sim()
	assert_eq(sim.context_snapshot(&"beginner", false, SCENE)["inspected_components"], [])
	CoreTestSupport.interact(sim, "table.ts1_mechanism", "inspect")
	CoreTestSupport.interact(sim, "table.switch_ts1", "measure", "ohmmeter")
	CoreTestSupport.interact(sim, "table.swing_shaft", "inspect")
	var ctx: Dictionary = sim.context_snapshot(&"expert", false, SCENE)
	var inspected: Array = ctx["inspected_components"]
	assert_eq(inspected.size(), 3)
	assert_eq(inspected[1], {"component_id": "table.switch_ts1", "observed": {"electrical_condition": "ok"}})
	var shaft: Dictionary = inspected[2]
	assert_eq((shaft["observed"] as Dictionary)["obstruction"], "broken_part", "observed by the player, so visible")
	assert_false((shaft["observed"] as Dictionary).has("electrical_condition"))
	assert_eq(ctx["confirmed_root_cause"], {"code": "J1", "cause_id": "foreign_object", "variant_id": null}, "observations confirm a cause, never a variant")
	assert_false(JSON.stringify(ctx).contains("wiring.switch_ts1\":{"), "uninspected components are absent")
	assert_eq(ctx["verification_status"], "none", "inspect/measure never start verification")


func test_progress_after_a_validated_step() -> void:
	var sim: LaneSimulation = _stopped_sim()
	CoreTestSupport.interact(sim, "table.swing_shaft", "clear_obstruction")
	var ctx: Dictionary = sim.context_snapshot(&"intermediate", false, SCENE)
	assert_eq(ctx["completed_steps"], [{"procedure_id": "j1_foreign_object", "step_id": "remove_stuck_object"}])
	assert_eq((ctx["repair_progress"] as Array)[0], {"procedure_id": "j1_foreign_object", "completed": 1, "total": 1})
	assert_eq(ctx["verification_status"], "pending")


func test_malformed_scene_info_falls_back() -> void:
	var sim: LaneSimulation = _stopped_sim()
	var ctx: Dictionary = sim.context_snapshot(&"beginner", false, {"lane_id": "Lane 7", "player_location": "rear-deck", "camera_target": "table.flux_capacitor", "selected_tool": "Ohm Meter"})
	assert_eq(ctx["lane_id"], "lane_01")
	assert_eq(ctx["player_location"], "")
	assert_eq(ctx["camera_target"], null, "only registry component ids")
	assert_eq(ctx["selected_tool"], null)
	var good: Dictionary = sim.context_snapshot(&"beginner", false, {"selected_tool": &"ohmmeter", "player_location": "mechanic_area"})
	assert_eq(good["selected_tool"], "ohmmeter")
	assert_eq(good["player_location"], "mechanic_area")


func test_unknown_level_falls_back_to_expert() -> void:
	var sim: LaneSimulation = _stopped_sim()
	var ctx: Dictionary = sim.context_snapshot(&"wizard", true, SCENE)
	assert_push_error("unknown assistance level")
	assert_eq(ctx["assistance_level"], "expert")
	assert_eq(ctx["revealed_fault"], null)
	assert_eq(ctx["suspected_causes"], [])
