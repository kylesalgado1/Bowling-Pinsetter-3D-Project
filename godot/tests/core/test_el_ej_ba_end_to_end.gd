extends GutTest
## EL, EJ and BA generate -> diagnose -> repair -> verify -> recover, for EVERY cause and variant,
## through the LaneSimulation facade only (events and advance_time in, signals and state out).
## Generated twice per case: by the seeded probability draw and by the developer force hook
## (named variant ids, force_variant). A solo lane has a one-slot accelerator link, so BA's
## both-lanes-off wait is this lane's own 5 s at STOP (the pair is test_ba_lane_pair.gd).
##
## EL: pin count switch closed for 5.0 s (Table 6-1 p.6-5, p.6-12). EJ: EC not pulsed for 6.0 s
## while the distributor motor runs (p.6-12; Kyle). BA: the AS overload flag (Kyle; p.6-12).

## Remaining controller delay after the trigger (zero for an open AS circuit).
const RAISE_AFTER: Dictionary = {"EL": 5.0, "EJ": 6.0, "BA": 0.0}
## The p.6-12 cause count of each code.
const CAUSE_COUNT: Dictionary = {"EL": 4, "EJ": 5, "BA": 2}


func _raise_by_seed(code: String, case: Dictionary) -> LaneSimulation:
	var seed_value: int = CoreTestSupport.find_seed(code, str(case["cause_id"]), int(case["variant"]))
	assert_ne(seed_value, -1, "a seed exists")
	var sim: LaneSimulation = CoreTestSupport.new_sim(seed_value)
	sim.handle_event(&"elevator_pulsed")
	sim.handle_event(&"ball_detected")
	assert_false(sim.last_draw.forced)
	assert_eq(sim.last_draw.code, code)
	if code == "BA" and case["cause_id"] == "stuck_object":
		assert_eq(sim.displayed_code(), "", "a new blockage starts cold")
		if case["variant_id"] == "ball_in_accelerator":
			sim.advance_time_ms(AcceleratorLink.STALL_TRIP_MS)
	return sim


func _raise_by_force(code: String, case: Dictionary) -> LaneSimulation:
	var sim: LaneSimulation = CoreTestSupport.new_sim(5150)
	assert_true(sim.force_variant(code, str(case["variant_id"])), sim.faults.last_error)
	sim.handle_event(&"elevator_pulsed")
	sim.handle_event(&"pins_settled", {"standing_mask": 0})
	assert_true(sim.last_draw.forced)
	return sim


func _run_case(code: String, sim: LaneSimulation, case: Dictionary, cycle_power: bool = false) -> void:
	var label: String = "%s %s" % [code, case["variant_id"]]
	if case["variant_id"] == "pin_in_accelerator":
		assert_false(sim.accelerator.blocked(), "the pin needs a ball against it")
		assert_eq(sim.displayed_code(), "")
		sim.handle_event(&"motion_blocked", {"component_id": &"ball_accelerator.assembly",
				"blocker_id": &"", "ball_against_pin": true})
		sim.advance_time_ms(AcceleratorLink.STALL_TRIP_MS)
	var actual: ActiveFault = sim.diagnostics.actual_fault
	assert_eq(sim.faults.active_codes(), PackedStringArray([code]), label)
	var raise_after: float = float(RAISE_AFTER[code])
	if raise_after > 0.0:
		# A timer code: the fault is in place, the CPU has not seen it yet.
		assert_eq(sim.state(), &"running", "%s: not before the watchdog runs out" % label)
		assert_eq(sim.displayed_code(), "", label)
		CoreTestSupport.advance(sim, raise_after - 0.1)
		assert_eq(sim.state(), &"running", "%s: still running 0.1 s before the limit" % label)
		watch_signals(sim)
		CoreTestSupport.advance(sim, 0.1)
		assert_signal_emitted_with_parameters(sim, "fault_raised", [code])
	# Generated: the CPU stopped, trouble light on (p.6-3), the code derived from what the CPU sees.
	assert_eq(sim.state(), &"stopped_fault", label)
	assert_true(sim.trouble_light, label)
	assert_eq(sim.displayed_code(), code, label)
	var evidence: Array = CoreTestSupport.CODE_EVIDENCE[code]
	actual = sim.diagnostics.actual_fault
	assert_not_null(actual, label)
	assert_eq([actual.code, actual.cause_id, actual.variant_index], [code, case["cause_id"], case["variant"]], label)
	assert_eq(sim.diagnostics.suspected_causes.size(), int(CAUSE_COUNT[code]), "%s: the p.6-12 causes" % label)
	# Isolate at the front (STOP/RUN to STOP; for BA this starts the both-lanes-off wait).
	CoreTestSupport.isolate_front(sim)
	assert_eq(sim.state(), &"clearing", label)
	# Exercises cover both the optional simulated power cycle (OM p.38)
	# and the simulator-only STOP shortcut for the very same procedures.
	var guard_required := bool(case.get("lockout", false))
	if guard_required and cycle_power:
		CoreTestSupport.lock_out(sim)
		assert_eq(sim.state(), &"powered_off", label)
		assert_eq(sim.displayed_code(), "", "%s: no power, no display" % label)
		assert_true(sim.diagnostics.is_case_open(), "%s: the case survives the power loss" % label)
	if guard_required:
		# p.38 step 2: the rear elevator guard comes off first.
		var guard_off: InteractionResult = CoreTestSupport.interact(sim, "elevator.rear_guard", "remove")
		assert_true(guard_off.allowed and guard_off.validated, "%s: %s" % [label, guard_off.reason])
	# Diagnose.
	var observe: Array = case["observe"]
	var seen: InteractionResult = CoreTestSupport.interact(sim, observe[0], observe[1], observe[2])
	assert_true(seen.allowed, "%s: %s" % [label, seen.reason])
	assert_eq(sim.diagnostics.confirmed_root_cause, {"code": code, "cause_id": case["cause_id"]}, label)
	# Repair.
	watch_signals(sim)
	var repair: Array = case["repair"]
	var fixed: InteractionResult = CoreTestSupport.interact(sim, repair[0], repair[1], repair[2])
	assert_true(fixed.allowed, "%s: %s" % [label, fixed.reason])
	assert_true(fixed.validated, label)
	var step: Array = case["step"]
	assert_signal_emitted_with_parameters(sim, "repair_step_validated", [StringName(step[0]), StringName(step[1])])
	if guard_required:
		# p.38 step 4: reinstall the guard; step 5: restart the controller; the Nexgen shows PF.
		var guard_on: InteractionResult = CoreTestSupport.interact(sim, "elevator.rear_guard", "reinstall")
		assert_true(guard_on.allowed and guard_on.validated, "%s: %s" % [label, guard_on.reason])
	if guard_required and cycle_power:
		CoreTestSupport.power_up(sim)
		assert_eq(sim.state(), &"power_failure", label)
		assert_eq(sim.displayed_code(), "PF", label)
	else:
		assert_true(sim.power.main_power_on)
		assert_false(sim.safety.main_power_locked_out)
		assert_eq(sim.displayed_code(), code, "%s: the display holds until restart" % label)
	if code == "BA":
		# Kyle (field_experience): both lanes off, wait 5 seconds, both on.
		CoreTestSupport.advance(sim, 5.0)
		assert_false(sim.accelerator.latched, label)
	# Verify on the restart and recover (p.6-6 steps 5-6; for the GS-X flow STOP/RUN was at STOP,
	# so this RUN is the PF toggle, OM p.38 step 6).
	CoreTestSupport.restart_front(sim)
	assert_signal_emitted_with_parameters(sim, "verification_changed", [code, &"passed"])
	assert_eq(sim.diagnostics.verification_status, &"passed", label)
	assert_eq(sim.state(), &"running", label)
	assert_eq(sim.displayed_code(), "", label)
	assert_false(sim.trouble_light, label)
	assert_eq(sim.faults.active_faults.size(), 0, label)
	assert_null(sim.diagnostics.actual_fault, label)
	assert_false(sim.diagnostics.is_case_open(), label)
	assert_eq(sim.store.get_field(StringName(str(evidence[0])), StringName(str(evidence[1]))), evidence[3], label)
	# Recovered: it keeps running (EC pulsed by the turning elevator, the switch open).
	CoreTestSupport.run_with_pulses(sim, 20.0, 2.0)
	assert_eq(sim.state(), &"running", "%s: stays running" % label)


func test_el_every_variant_by_force() -> void:
	for case: Dictionary in CoreTestSupport.EL_CASES:
		_run_case("EL", _raise_by_force("EL", case), case)


func test_el_every_variant_by_seeded_draw() -> void:
	for case: Dictionary in CoreTestSupport.EL_CASES:
		_run_case("EL", _raise_by_seed("EL", case), case)


func test_ej_every_variant_by_force() -> void:
	for case: Dictionary in CoreTestSupport.EJ_CASES:
		_run_case("EJ", _raise_by_force("EJ", case), case)


func test_ej_every_variant_by_seeded_draw() -> void:
	for case: Dictionary in CoreTestSupport.EJ_CASES:
		_run_case("EJ", _raise_by_seed("EJ", case), case, true)


func test_ba_every_variant_by_force() -> void:
	for case: Dictionary in CoreTestSupport.BA_CASES:
		_run_case("BA", _raise_by_force("BA", case), case)


func test_ba_every_variant_by_seeded_draw() -> void:
	for case: Dictionary in CoreTestSupport.BA_CASES:
		_run_case("BA", _raise_by_seed("BA", case), case)


func test_every_variant_by_incident() -> void:
	# inject_variant: the SPEC section 8 incident path, by variant id.
	for code: String in ["EL", "EJ", "BA"]:
		for case: Dictionary in CoreTestSupport.cases_of(code):
			var sim: LaneSimulation = CoreTestSupport.new_sim(77)
			assert_true(sim.inject_variant(code, str(case["variant_id"])), sim.last_event_error)
			assert_eq(sim.faults.active_codes(), PackedStringArray([code]))
			_run_case(code, sim, case)
	assert_false(CoreTestSupport.new_sim(1).inject_variant("EJ", "gremlins"))


func test_kyle_named_ej_variants() -> void:
	# Kyle's examples: pin_at_top_bracket | pin_at_bottom | flipped_shovel.
	for variant_id: String in ["pin_at_top_bracket", "pin_at_bottom", "flipped_shovel"]:
		var sim: LaneSimulation = CoreTestSupport.new_sim(9)
		assert_true(sim.force_variant("EJ", variant_id))
		sim.handle_event(&"ball_detected")
		assert_eq(sim.store.get_field(&"elevator.assembly", &"operational_status"), "failed", variant_id)
		CoreTestSupport.advance(sim, 6.0)
		assert_eq(sim.displayed_code(), "EJ", variant_id)
	assert_eq(FaultEffects.variant_note("EJ", "pin_caught", 0).get("location", ""), "elevator_top_bracket")
	assert_false(CoreTestSupport.new_sim(1).force_variant("EJ", "pin_in_table"), "a J1 variant is not an EJ one")


func test_a_wrong_repair_keeps_ej_stopped_without_another_six_second_run() -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(12)
	assert_true(sim.force_variant("EJ", "pin_at_bottom"))
	sim.handle_event(&"ball_detected")
	CoreTestSupport.advance(sim, 6.0)
	assert_eq(sim.displayed_code(), "EJ")
	CoreTestSupport.isolate_front(sim)
	# The documented belt adjustment, on a belt that was fine: validated, but the pin stays.
	assert_true(CoreTestSupport.interact(sim, "distributor.motor_belt", "adjust").validated)
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.diagnostics.verification_status, &"failed")
	assert_eq(sim.state(), &"stopped_fault")
	assert_eq(sim.displayed_code(), "EJ")
	assert_true(sim.diagnostics.is_case_open(), "the case stays open")
	for i: int in 5:
		CoreTestSupport.advance(sim, 1.0)
		sim.handle_event(&"elevator_pulsed")
	assert_eq(sim.state(), &"stopped_fault")
	CoreTestSupport.advance(sim, 1.0)
	assert_eq(sim.state(), &"stopped_fault")
	assert_eq(sim.displayed_code(), "EJ")
	assert_eq(sim.diagnostics.actual_fault.cause_id, "pin_caught")
	# The right repair now recovers it, in the GS-X order of OM p.38.
	CoreTestSupport.isolate_front(sim)
	CoreTestSupport.lock_out(sim)
	assert_true(CoreTestSupport.interact(sim, "elevator.rear_guard", "remove").validated)
	assert_true(CoreTestSupport.interact(sim, "elevator.assembly", "clear_obstruction").validated)
	assert_true(CoreTestSupport.interact(sim, "elevator.rear_guard", "reinstall").validated)
	CoreTestSupport.power_up(sim)
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.diagnostics.verification_status, &"passed")
	CoreTestSupport.run_with_pulses(sim, 12.0)
	assert_eq(sim.state(), &"running")


func test_a_wrong_repair_does_not_clear_el() -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(13)
	assert_true(sim.force_variant("EL", "pin_count_wiring_shorted"))
	sim.handle_event(&"ball_detected")
	sim.handle_event(&"elevator_pulsed")
	CoreTestSupport.advance(sim, 5.0)
	assert_eq(sim.displayed_code(), "EL")
	CoreTestSupport.isolate_rear(sim)
	assert_true(CoreTestSupport.interact(sim, "shark.pin_count_switch", "adjust").validated)
	assert_eq(CoreTestSupport.sensor(sim, "shark.pin_count_switch"), "closed", "the shorted wiring still closes it")
	CoreTestSupport.restart_rear(sim)
	assert_eq(sim.diagnostics.verification_status, &"failed")
	assert_eq(sim.state(), &"stopped_fault")
	assert_eq(sim.displayed_code(), "EL")
	sim.handle_event(&"elevator_pulsed")
	CoreTestSupport.advance(sim, 5.0)
	assert_eq(sim.displayed_code(), "EL")
	assert_eq(sim.state(), &"stopped_fault")
