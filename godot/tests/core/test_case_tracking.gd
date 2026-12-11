extends GutTest
## The hidden actual fault and the player's evidence follow the case: a restart that derives
## another code resolves the repaired fault; observations taken after a repair never rule out the
## cause they repaired; a closed case is frozen.


func _stopped_j1(cause_id: String, variant: int, seed_value: int = 5) -> LaneSimulation:
	var sim: LaneSimulation = CoreTestSupport.new_sim(seed_value)
	sim.force_fault("J1", cause_id, variant)
	sim.handle_event(&"ball_detected")
	assert_eq(sim.state(), &"stopped_fault")
	return sim


func test_a_restart_deriving_another_code_resolves_the_repaired_fault() -> void:
	var sim: LaneSimulation = _stopped_j1("foreign_object", 0)
	CoreTestSupport.isolate_front(sim)
	assert_true(CoreTestSupport.interact(sim, "table.swing_shaft", "clear_obstruction").validated)
	# The scene reports TS2 made (SensorModel precedence (d)): J2 is derivable (p.6-12).
	sim.handle_event(&"switch_changed", {"component_id": &"tower.switch_ts2", "closed": true})
	watch_signals(sim)
	CoreTestSupport.restart_front(sim)
	assert_signal_emitted_with_parameters(sim, "verification_changed", ["J1", &"passed"])
	assert_eq(sim.state(), &"stopped_fault")
	assert_eq(sim.displayed_code(), "J2")
	assert_eq(sim.diagnostics.case_code, "J2")
	assert_eq(sim.faults.active_codes(), PackedStringArray(), "the repaired J1 is resolved")
	assert_null(sim.diagnostics.actual_fault, "no applied fault is behind a scene-reported J2")
	assert_eq(sim.diagnostics.hidden_state()["affected_components"], [])
	assert_null(sim.context_snapshot(&"beginner", true)["revealed_fault"], "the reveal never shows a repaired J1")
	var reasons: PackedStringArray = sim.faults.eligibility_reasons("J1", &"running", sim.faults.active_codes(), sim.store, sim.safety)
	assert_false(reasons.has(FaultEngine.REASON_INCOMPATIBLE_ACTIVE), "J1 can be drawn again")


func test_inspecting_after_the_repair_does_not_rule_out_the_actual_cause() -> void:
	var sim: LaneSimulation = _stopped_j1("foreign_object", 0)
	CoreTestSupport.isolate_front(sim)
	assert_true(CoreTestSupport.interact(sim, "table.swing_shaft", "clear_obstruction").validated)
	assert_true(CoreTestSupport.interact(sim, "table.swing_shaft", "inspect").allowed)
	assert_false(sim.diagnostics.ruled_out_causes.has("foreign_object"), "the repair, not the fault, shows here")
	assert_eq(sim.diagnostics.suspected_causes.size(), 3)
	CoreTestSupport.interact(sim, "table.ts1_mechanism", "inspect")
	CoreTestSupport.interact(sim, "table.switch_ts1", "measure", "ohmmeter")
	CoreTestSupport.interact(sim, "wiring.switch_ts1", "measure", "ohmmeter")
	assert_eq(Array(sim.diagnostics.ruled_out_causes), ["ts1_adjust", "ts1_short"], "unrepaired evidence still counts")
	assert_eq(sim.diagnostics.suspected_causes.size(), 1)
	assert_eq(str((sim.diagnostics.suspected_causes[0] as Dictionary)["cause_id"]), "foreign_object")
	assert_eq(sim.displayed_code(), "J1")
	assert_eq((sim.context_snapshot(&"beginner", false)["suspected_causes"] as Array).size(), 1)


func test_evidence_before_the_repair_still_counts() -> void:
	var sim: LaneSimulation = _stopped_j1("ts1_adjust", 0)
	CoreTestSupport.isolate_front(sim)
	CoreTestSupport.interact(sim, "table.swing_shaft", "inspect")
	assert_true(sim.diagnostics.ruled_out_causes.has("foreign_object"), "observed before any repair")
	assert_true(CoreTestSupport.interact(sim, "table.ts1_mechanism", "adjust").validated)
	CoreTestSupport.interact(sim, "table.ts1_mechanism", "inspect")
	assert_false(sim.diagnostics.ruled_out_causes.has("ts1_adjust"))
	assert_true(sim.diagnostics.ruled_out_causes.has("foreign_object"))


func test_a_closed_case_is_frozen() -> void:
	var sim: LaneSimulation = _stopped_j1("foreign_object", 0)
	CoreTestSupport.isolate_front(sim)
	assert_true(CoreTestSupport.interact(sim, "table.swing_shaft", "clear_obstruction").validated)
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.state(), &"running")
	assert_false(sim.diagnostics.is_case_open())
	var progress: Array = sim.diagnostics.repair_progress.duplicate(true)
	assert_eq((progress[0] as Dictionary)["completed"], 1)
	var ruled_out: Array = Array(sim.diagnostics.ruled_out_causes)
	var suspects: Array = sim.diagnostics.suspected_causes.duplicate(true)
	CoreTestSupport.isolate_front(sim)
	assert_true(CoreTestSupport.interact(sim, "table.ts1_mechanism", "inspect").allowed)
	assert_true(CoreTestSupport.interact(sim, "table.swing_shaft", "inspect").allowed)
	assert_eq(Array(sim.diagnostics.ruled_out_causes), ruled_out, "no rule-outs on a closed case")
	assert_eq(sim.diagnostics.suspected_causes, suspects)
	assert_true(sim.diagnostics.confirmed_root_cause.is_empty())
	assert_eq(sim.diagnostics.repair_progress, progress, "the closed case keeps its progress")
