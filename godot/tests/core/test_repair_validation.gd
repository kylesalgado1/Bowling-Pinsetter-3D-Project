extends GutTest
## RepairValidator through the facade: safety gating with cited reasons, unknown component and
## interaction, undocumented steps, the ohmmeter, step order, preconditions, the validated signal.


func _stopped_j1(cause_id: String = "foreign_object", variant: int = 0) -> LaneSimulation:
	var sim: LaneSimulation = CoreTestSupport.new_sim(11)
	sim.force_fault("J1", cause_id, variant)
	sim.handle_event(&"ball_detected")
	assert_eq(sim.state(), &"stopped_fault")
	return sim


func test_safety_gating_with_cited_reason() -> void:
	var sim: LaneSimulation = _stopped_j1()
	watch_signals(sim)
	var blocked: InteractionResult = CoreTestSupport.interact(sim, "table.swing_shaft", "clear_obstruction")
	assert_false(blocked.allowed)
	assert_eq(blocked.reason_id, &"not_isolated")
	assert_string_contains(blocked.reason, "p.6-3")
	assert_signal_emitted_with_parameters(sim, "interaction_result", [&"table.swing_shaft", &"clear_obstruction", false, blocked.reason])
	assert_eq(sim.store.get_field(&"table.swing_shaft", &"obstruction"), "pin", "nothing changed")
	var look: InteractionResult = CoreTestSupport.interact(sim, "table.swing_shaft", "inspect")
	assert_false(look.allowed, "inside the machine: inspect needs isolation too")
	assert_eq(sim.diagnostics.completed_inspections.size(), 0)
	var display: InteractionResult = CoreTestSupport.interact(sim, "nexgen.diagnostic_display", "inspect")
	assert_true(display.allowed, "the Nexgen panel is reachable without isolation")


func test_unknown_component_and_interaction() -> void:
	var sim: LaneSimulation = _stopped_j1()
	CoreTestSupport.isolate_front(sim)
	var unknown: InteractionResult = CoreTestSupport.interact(sim, "table.flux_capacitor", "inspect")
	assert_false(unknown.allowed)
	assert_eq(unknown.reason_id, &"unknown_component")
	var weird: InteractionResult = CoreTestSupport.interact(sim, "table.swing_shaft", "kick")
	assert_false(weird.allowed)
	assert_eq(weird.reason_id, &"unknown_interaction")


func test_not_a_documented_step() -> void:
	var sim: LaneSimulation = _stopped_j1()
	CoreTestSupport.isolate_front(sim)
	var wrong: InteractionResult = CoreTestSupport.interact(sim, "table.swing_shaft", "adjust")
	assert_false(wrong.allowed)
	assert_eq(wrong.reason_id, &"not_documented_step")
	var elsewhere: InteractionResult = CoreTestSupport.interact(sim, "sweep.drive_belt", "replace")
	assert_eq(elsewhere.reason_id, &"not_documented_step")
	assert_eq(sim.store.get_field(&"sweep.drive_belt", &"mechanical_condition"), "ok")


func test_no_procedure_without_a_code() -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(3)
	CoreTestSupport.isolate_front(sim)
	var result: InteractionResult = CoreTestSupport.interact(sim, "table.swing_shaft", "clear_obstruction")
	assert_false(result.allowed)
	assert_eq(result.reason_id, &"no_procedure")


func test_legacy_spare_leaves_the_plug_and_an_unrelated_obstruction_alone() -> void:
	var sim := _stopped_j1("ts1_short", 0)
	CoreTestSupport.isolate_front(sim)
	var id := "table.switch_ts1"
	sim.handle_event(&"field_service", {"id": id, "action": "unplug"})
	assert_eq(sim.last_event_error, "")
	assert_true(sim.store.set_field(id, &"obstruction", "pin"))
	var replacement := CoreTestSupport.interact(sim, id, "replace")
	assert_true(replacement.validated, replacement.reason)
	assert_eq(sim.store.get_field(id, &"electrical_condition"), "ok")
	assert_eq(sim.store.get_field(id, &"obstruction"), "pin")
	assert_true(sim.service.unplugged(id))
	assert_false(sim.service.conducts(id))


func test_legacy_spare_cannot_swap_a_removed_switch() -> void:
	var sim := _stopped_j1("ts1_short", 0)
	CoreTestSupport.isolate_front(sim)
	var id := "table.switch_ts1"
	for action: String in ["unplug", "remove"]:
		sim.handle_event(&"field_service", {"id": id, "action": action})
		assert_eq(sim.last_event_error, "")
	var replacement := CoreTestSupport.interact(sim, id, "replace")
	assert_false(replacement.allowed)
	assert_eq(sim.store.get_field(id, &"electrical_condition"), "shorted")
	assert_true(sim.service.actions(id).has("replace"))
	assert_true(sim.diagnostics.repair_progress.all(func(row: Dictionary) -> bool: return row.completed == 0))


func test_broken_withdrawn_as_lead_needs_both_a_new_lead_and_a_seated_plug() -> void:
	var sim := CoreTestSupport.new_sim()
	assert_true(sim.inject_variant("BA", "as_cable_broken"))
	CoreTestSupport.isolate_front(sim)
	var id := "ball_accelerator.as_cable"
	sim.handle_event(&"field_service", {"id": id, "action": "unplug"})
	assert_eq(sim.last_event_error, "")
	var shortcut := CoreTestSupport.interact(sim, id, "replace")
	assert_false(shortcut.allowed)
	assert_eq(sim.store.get_field(id, &"electrical_condition"), "open_circuit")
	sim.handle_event(&"field_service", {"id": id, "action": "new_wire"})
	assert_eq(sim.last_event_error, "")
	assert_eq(sim.store.get_field(id, &"electrical_condition"), "ok")
	assert_true(sim.service.unplugged(id))
	assert_true(sim.accelerator.has_drive_fault())
	assert_true(CoreTestSupport.interact(sim, id, "connect").validated)
	assert_false(sim.accelerator.has_drive_fault())
	assert_true(sim.accelerator.latched)


func test_measure_needs_the_ohmmeter() -> void:
	var sim: LaneSimulation = _stopped_j1("ts1_short", 0)
	CoreTestSupport.isolate_rear(sim)
	var bare: InteractionResult = CoreTestSupport.interact(sim, "table.switch_ts1", "measure")
	assert_false(bare.allowed)
	assert_eq(bare.reason_id, &"tool_required")
	assert_string_contains(bare.reason, "p.6-7")
	var wrong_tool: InteractionResult = CoreTestSupport.interact(sim, "table.switch_ts1", "measure", "screwdriver")
	assert_false(wrong_tool.allowed)
	var meter: InteractionResult = CoreTestSupport.interact(sim, "table.switch_ts1", "measure", "ohmmeter")
	assert_true(meter.allowed)
	assert_eq(meter.observed, {"electrical_condition": "shorted"})
	var look: InteractionResult = CoreTestSupport.interact(sim, "table.switch_ts1", "inspect")
	assert_eq(look.observed.keys(), ["position", "obstruction", "mechanical_condition", "connection_status"])
	assert_false(look.observed.has("electrical_condition"), "inspection does not reveal electrical faults")


func test_validated_signal_and_progress() -> void:
	var sim: LaneSimulation = _stopped_j1()
	CoreTestSupport.isolate_front(sim)
	watch_signals(sim)
	var result: InteractionResult = CoreTestSupport.interact(sim, "table.swing_shaft", "clear_obstruction")
	assert_true(result.allowed)
	assert_true(result.validated)
	assert_eq([result.procedure_id, result.step_id], [&"j1_foreign_object", &"remove_stuck_object"])
	assert_signal_emitted_with_parameters(sim, "repair_step_validated", [&"j1_foreign_object", &"remove_stuck_object"])
	assert_signal_emitted_with_parameters(sim, "verification_changed", ["J1", &"pending"])
	assert_signal_emitted_with_parameters(sim, "interaction_result", [&"table.swing_shaft", &"clear_obstruction", true, result.reason])
	assert_eq(sim.validator.repair_progress("J1")[0], {"procedure_id": "j1_foreign_object", "completed": 1, "total": 1})
	assert_eq(sim.diagnostics.repair_progress, sim.validator.repair_progress("J1"))
	var again: InteractionResult = CoreTestSupport.interact(sim, "table.swing_shaft", "clear_obstruction")
	assert_true(again.validated)
	assert_signal_emit_count(sim, "repair_step_validated", 1, "validated once")


## A validator on modified procedures (a fresh CoreData copy) for order, tool, prerequisites.
func _validator_setup(mutate: Callable) -> Dictionary:
	var data: CoreData = CoreTestSupport.fresh_data()
	var procedures: Array = data.procedures["J1"]
	mutate.call(procedures[0] as Dictionary)
	var store: ComponentStore = ComponentStore.new(data.components)
	var sensors: SensorModel = SensorModel.new(store)
	var safety: SafetyState = SafetyState.new()
	var diagnostics: DiagnosticEngine = DiagnosticEngine.new(data)
	store.set_field(&"table.swing_shaft", &"obstruction", "pin")
	sensors.recompute()
	diagnostics.refresh(store, &"running")
	safety.set_flag(SafetyState.FLAG_STOP_RUN_AT_STOP, true)
	return {"validator": RepairValidator.new(data), "store": store, "sensors": sensors, "safety": safety, "diagnostics": diagnostics}


func _attempt(setup: Dictionary, id: String, interaction: String, tool: String = "") -> InteractionResult:
	var validator: RepairValidator = setup["validator"]
	return validator.attempt(id, interaction, tool, "J1", setup["store"], setup["safety"], setup["diagnostics"], setup["sensors"])


func test_step_order() -> void:
	var setup: Dictionary = _validator_setup(func(procedure: Dictionary) -> void:
		var steps: Array = procedure["steps"]
		var second: Dictionary = (steps[0] as Dictionary).duplicate(true)
		second["step_id"] = "reinstall_table_cover"
		second["order"] = 2
		second["target_component_id"] = "table.assembly"
		second["interaction_type"] = "reinstall"
		second["validation"] = {"component_id": "table.assembly", "field": "connection_status", "op": "eq", "value": "connected"}
		steps.append(second))
	var early: InteractionResult = _attempt(setup, "table.assembly", "reinstall")
	assert_false(early.allowed)
	assert_eq(early.reason_id, &"step_order")
	assert_string_contains(early.reason, "remove_stuck_object")
	assert_true(_attempt(setup, "table.swing_shaft", "clear_obstruction").validated)
	var later: InteractionResult = _attempt(setup, "table.assembly", "reinstall")
	assert_true(later.allowed)
	assert_true(later.validated)


func test_precondition() -> void:
	var setup: Dictionary = _validator_setup(func(procedure: Dictionary) -> void:
		var step: Dictionary = (procedure["steps"] as Array)[0]
		step["precondition"] = {"safety_flag": "mechanic_stop_switch_off", "value": true})
	var result: InteractionResult = _attempt(setup, "table.swing_shaft", "clear_obstruction")
	assert_false(result.allowed)
	assert_eq(result.reason_id, &"precondition")
	var store: ComponentStore = setup["store"]
	assert_eq(store.get_field(&"table.swing_shaft", &"obstruction"), "pin")
	(setup["safety"] as SafetyState).set_flag(SafetyState.FLAG_MECHANIC_STOP_SWITCH_OFF, true)
	assert_true(_attempt(setup, "table.swing_shaft", "clear_obstruction").validated)


func test_procedure_safety_prerequisites() -> void:
	var setup: Dictionary = _validator_setup(func(procedure: Dictionary) -> void:
		procedure["safety_prerequisites"] = [{"safety_flag": "mechanic_stop_switch_off", "value": true}])
	var result: InteractionResult = _attempt(setup, "table.swing_shaft", "clear_obstruction")
	assert_eq(result.reason_id, &"safety_prerequisite")
	assert_string_contains(result.reason, "p.6-3")


func test_stopped_guard_service_keeps_the_guard_sequence_and_honest_practice_notes() -> void:
	for practice: bool in [false, true]:
		var sim := CoreTestSupport.new_sim(740)
		assert_true(sim.force_variant("EJ", "pin_at_bottom"))
		sim.handle_event(&"elevator_pulsed")
		sim.handle_event(&"ball_detected")
		sim.advance_time_ms(6000)
		assert_eq(sim.displayed_code(), "EJ")
		if practice:
			CoreTestSupport.isolate_front(sim)
		else:
			CoreTestSupport.isolate_rear(sim)
		var early := CoreTestSupport.interact(sim, "elevator.assembly", "clear_obstruction")
		assert_eq(early.reason_id, &"step_order")
		for parts: Array in [["elevator.rear_guard", "remove"], ["elevator.assembly", "clear_obstruction"], ["elevator.rear_guard", "reinstall"]]:
			sim.handle_event(&"component_interacted", {"component_id": parts[0], "interaction": parts[1], "tool": &"", "practice_safety": practice})
			assert_true(sim.last_interaction.validated, sim.last_interaction.reason)
			assert_eq(sim.last_interaction.safety_note, "")
		assert_true(sim.power.main_power_on)
		assert_false(sim.safety.main_power_locked_out)
		assert_eq(sim.safety.stop_run_at_stop, practice)
		assert_eq(sim.safety.mechanic_stop_switch_off, not practice)


func test_step_tool() -> void:
	var setup: Dictionary = _validator_setup(func(procedure: Dictionary) -> void:
		var step: Dictionary = (procedure["steps"] as Array)[0]
		step["tool"] = "pin_hook")
	var bare: InteractionResult = _attempt(setup, "table.swing_shaft", "clear_obstruction")
	assert_eq(bare.reason_id, &"wrong_tool")
	assert_true(_attempt(setup, "table.swing_shaft", "clear_obstruction", "pin_hook").validated)


func test_controller_reset_changes_no_progress() -> void:
	var sim: LaneSimulation = _stopped_j1()
	CoreTestSupport.isolate_front(sim)
	CoreTestSupport.interact(sim, "table.swing_shaft", "clear_obstruction")
	var before: Dictionary = sim.validator.snapshot()
	sim.handle_event(&"controller_reset")
	assert_eq(sim.validator.snapshot(), before)
	var after_reset: InteractionResult = CoreTestSupport.interact(sim, "table.ts1_mechanism", "adjust")
	assert_true(after_reset.allowed, "the derived case code survives a blank display")


func test_measure_and_every_repair_need_isolation() -> void:
	var sim: LaneSimulation = _stopped_j1("ts1_short", 0)
	for id: String in ["table.switch_ts1", "wiring.switch_ts1"]:
		var meter: InteractionResult = CoreTestSupport.interact(sim, id, "measure", "ohmmeter")
		assert_false(meter.allowed, id)
		assert_eq(meter.reason_id, &"not_isolated", id)
		assert_string_contains(meter.reason, "p.6-3")
	assert_eq(sim.diagnostics.completed_inspections.size(), 0)
	var before: String = JSON.stringify(sim.store.snapshot())
	for interaction: String in sim.data.interaction_types:
		if RepairValidator.OBSERVE_INTERACTIONS.has(interaction):
			continue
		var result: InteractionResult = CoreTestSupport.interact(sim, "table.switch_ts1", interaction)
		assert_eq(result.reason_id, &"not_isolated", interaction)
	assert_eq(JSON.stringify(sim.store.snapshot()), before, "nothing changed")
	var running: LaneSimulation = CoreTestSupport.new_sim(3)
	assert_eq(CoreTestSupport.interact(running, "table.switch_ts1", "measure", "ohmmeter").reason_id, &"not_isolated", "running")
	CoreTestSupport.isolate_rear(sim)
	assert_true(CoreTestSupport.interact(sim, "table.switch_ts1", "measure", "ohmmeter").allowed, "isolated: allowed")


func test_no_work_inside_while_cycling_in_diagnostics() -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(3)
	CoreTestSupport.isolate_front(sim)
	sim.handle_event(&"diagnostic_mode_changed", {"mode": &"machine_cycling", "enable_50_err": true})
	assert_eq(sim.state(), &"machine_cycling_diagnostics")
	assert_false(sim.safety.is_isolated(), "a cycling pinsetter is not stopped (p.6-3 step 1)")
	for attempt: Array in [["table.swing_shaft", "inspect", ""], ["table.switch_ts1", "measure", "ohmmeter"], ["table.swing_shaft", "clear_obstruction", ""]]:
		var result: InteractionResult = CoreTestSupport.interact(sim, attempt[0], attempt[1], attempt[2])
		assert_false(result.allowed, str(attempt))
		assert_eq(result.reason_id, &"not_isolated", str(attempt))
		assert_string_contains(result.reason, "Machine Cycling diagnostics")
	assert_eq(sim.diagnostics.completed_inspections.size(), 0)
	assert_true(CoreTestSupport.interact(sim, "nexgen.diagnostic_display", "inspect").allowed, "the Nexgen panel stays reachable")
	# The assistant context must not call a cycling pinsetter isolated, even with a stop flag set.
	var safety: Dictionary = sim.context_snapshot(&"beginner", false)["safety"]
	assert_true(safety["stop_run_at_stop"], "the STOP flag is still set")
	assert_false(safety["isolated"], "context: not isolated while cycling in diagnostics")
	sim.handle_event(&"diagnostic_mode_changed", {"mode": &"off", "enable_50_err": true})
	assert_eq(sim.state(), &"stopped_by_operator")
	assert_true(sim.safety.is_isolated(), "stopped again")
	assert_true(CoreTestSupport.interact(sim, "table.swing_shaft", "inspect").allowed)


func test_a_failed_step_validation_is_not_validated() -> void:
	var setup: Dictionary = _validator_setup(func(procedure: Dictionary) -> void:
		var steps: Array = procedure["steps"]
		var step: Dictionary = steps[0]
		# The clear_obstruction effect writes obstruction "none", never "tool".
		step["validation"] = {"component_id": "table.swing_shaft", "field": "obstruction", "op": "eq", "value": "tool"}
		var second: Dictionary = step.duplicate(true)
		second["step_id"] = "reinstall_table_cover"
		second["order"] = 2
		second["target_component_id"] = "table.assembly"
		second["interaction_type"] = "reinstall"
		second["validation"] = {"component_id": "table.assembly", "field": "connection_status", "op": "eq", "value": "connected"}
		steps.append(second))
	var validator: RepairValidator = setup["validator"]
	watch_signals(validator)
	var result: InteractionResult = _attempt(setup, "table.swing_shaft", "clear_obstruction")
	assert_true(result.allowed, "performed")
	assert_false(result.validated)
	assert_eq(result.reason_id, &"not_validated")
	assert_signal_not_emitted(validator, "repair_step_validated")
	assert_false(validator.is_step_validated(&"j1_foreign_object", &"remove_stuck_object"))
	assert_eq((validator.repair_progress("J1")[0] as Dictionary)["completed"], 0)
	assert_eq(validator.completed_steps("J1"), [])
	assert_eq(_attempt(setup, "table.assembly", "reinstall").reason_id, &"step_order", "the next step stays blocked")


func test_procedure_verification_must_hold_too() -> void:
	var data: CoreData = CoreTestSupport.data()
	var store: ComponentStore = ComponentStore.new(data.components)
	var sensors: SensorModel = SensorModel.new(store)
	var safety: SafetyState = SafetyState.new()
	var validator: RepairValidator = RepairValidator.new(data)
	# A worn TS1 mechanism does not make TS1 (only "out_of_adjustment" does, p.6-12 item 2): J1's
	# code-level condition (TS1 open) holds, but j1_ts1_adjust's verification does not.
	store.set_field(&"table.ts1_mechanism", &"mechanical_condition", "worn")
	sensors.recompute()
	assert_eq(str(store.get_field(&"table.switch_ts1", &"sensor_state")), "open")
	assert_true(Predicate.evaluate_all(data.error_codes["J1"]["verification_conditions"], store, safety))
	watch_signals(validator)
	assert_eq(validator.verify("J1", store, safety), &"failed")
	assert_signal_emitted_with_parameters(validator, "verification_changed", ["J1", &"failed"])
	store.set_field(&"table.ts1_mechanism", &"mechanical_condition", "ok")
	sensors.recompute()
	assert_eq(validator.verify("J1", store, safety), &"passed")


func test_alternative_steps_count_once() -> void:
	# j1_ts1_short: replace the switch OR repair its wiring (p.6-12 J1 item 3), both order 1.
	var sim: LaneSimulation = _stopped_j1("ts1_short", 1)
	assert_eq(sim.validator.repair_progress("J1")[2], {"procedure_id": "j1_ts1_short", "completed": 0, "total": 1})
	CoreTestSupport.isolate_front(sim)
	assert_true(CoreTestSupport.interact(sim, "wiring.switch_ts1", "replace").validated)
	assert_eq(sim.validator.repair_progress("J1")[2], {"procedure_id": "j1_ts1_short", "completed": 1, "total": 1})
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.state(), &"running")
	assert_eq(sim.diagnostics.verification_status, &"passed")
	assert_eq(sim.diagnostics.repair_progress[2], {"procedure_id": "j1_ts1_short", "completed": 1, "total": 1}, "a complete repair is complete")


func test_one_alternative_unlocks_the_next_order() -> void:
	var setup: Dictionary = _validator_setup(func(procedure: Dictionary) -> void:
		var steps: Array = procedure["steps"]
		var alternative: Dictionary = (steps[0] as Dictionary).duplicate(true)
		alternative["step_id"] = "remove_via_cover"
		alternative["target_component_id"] = "table.assembly"
		alternative["interaction_type"] = "remove"
		alternative["validation"] = {"component_id": "table.assembly", "field": "connection_status", "op": "eq", "value": "disconnected"}
		steps.append(alternative)
		var second: Dictionary = (steps[0] as Dictionary).duplicate(true)
		second["step_id"] = "adjust_belt"
		second["order"] = 2
		second["target_component_id"] = "sweep.drive_belt"
		second["interaction_type"] = "adjust"
		second["validation"] = {"component_id": "sweep.drive_belt", "field": "mechanical_condition", "op": "eq", "value": "ok"}
		steps.append(second))
	var validator: RepairValidator = setup["validator"]
	assert_eq(validator.repair_progress("J1")[0], {"procedure_id": "j1_foreign_object", "completed": 0, "total": 2})
	assert_eq(_attempt(setup, "sweep.drive_belt", "adjust").reason_id, &"step_order")
	assert_true(_attempt(setup, "table.swing_shaft", "clear_obstruction").validated)
	assert_true(_attempt(setup, "sweep.drive_belt", "adjust").validated, "one alternative completes order 1")
	assert_eq(validator.repair_progress("J1")[0], {"procedure_id": "j1_foreign_object", "completed": 2, "total": 2})


func test_practice_repair_enters_clearing_without_changing_switches_and_replays() -> void:
	var sim := _stopped_j1()
	var flags := sim.safety.snapshot()
	sim.handle_event(&"component_interacted", {"component_id": &"table.swing_shaft",
		"interaction": &"clear_obstruction", "tool": &"", "practice_safety": true})
	assert_eq(sim.last_event_error, "")
	assert_eq(sim.store.get_field(&"table.swing_shaft", &"obstruction"), "none")
	assert_eq(sim.safety.snapshot(), flags)
	assert_eq(sim.state(), &"clearing")
	assert_eq(sim.diagnostics.verification_status, &"pending")
	sim.handle_event(&"stop_run_changed", {"run": true})
	assert_eq(sim.state(), &"running")
	assert_eq(sim.diagnostics.verification_status, &"passed")
	var replay := LaneSimulation.replay(sim.data, sim.rng_seed, sim.mode, sim.initial_state, sim.event_log)
	assert_eq(replay.snapshot(), sim.snapshot())
