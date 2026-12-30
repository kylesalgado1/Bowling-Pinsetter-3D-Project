extends GutTest
## GS-X Safety Power Controller (docs/adr/0006; GS-X Operation Manual 47-902005-GBR,
## bb_om_47_902005_gbr, p.15-17, p.35-38). The controller alone, then through the LaneSimulation
## facade (interlocks, photo sensor, e-stop, lockout, PF), the power cycle that never fixes a
## cause, and the lane pair that shares one controller.


func _leds(power: SafetyPowerController) -> Array:
	var leds: Dictionary = power.leds()
	return [leds["power_on"], leds["ready_for_restart"], leds["restart_photosensors"]]


func test_defaults_power_the_nexgen() -> void:
	var power: SafetyPowerController = SafetyPowerController.new(2)
	assert_true(power.contactors_on)
	assert_eq(_leds(power), [true, false, false], "red on: the contactors are energized (p.15 item 4)")
	assert_true(power.conditions_ok())


func test_power_up_sequence_of_page_17() -> void:
	var power: SafetyPowerController = SafetyPowerController.new(1)
	assert_false(power.set_lockout(true), "the lockout needs the switch off")
	assert_string_contains(power.last_refusal, "p.38")
	assert_true(power.set_main_power(false))
	assert_false(power.contactors_on, "main power off disconnects the Nexgen (p.16 item 8)")
	assert_true(power.set_lockout(true))
	assert_false(power.set_main_power(true), "locked off")
	assert_string_contains(power.last_refusal, "lockout")
	assert_true(power.set_lockout(false))
	assert_true(power.set_main_power(true))
	assert_eq(_leds(power), [false, false, true], "green Restart Photosensors LED after the power-up")
	assert_false(power.press_restart(), "not ready while the green LED is on")
	assert_string_contains(power.last_refusal, "photosensor restart")
	assert_true(power.press_photosensor_restart())
	assert_eq(_leds(power), [false, true, false], "yellow Ready For Restart")
	assert_true(power.press_restart())
	assert_eq(_leds(power), [true, false, false], "red: power to the Nexgen")


func test_an_interlock_in_either_slot_trips_the_pair() -> void:
	var power: SafetyPowerController = SafetyPowerController.new(2)
	power.set_lane(1, false, true)
	assert_false(power.contactors_on, "p.16 item 11: an interlock switch trips the contactors")
	assert_eq(_leds(power), [false, false, false], "no yellow while the interlock is open")
	assert_false(power.press_restart())
	assert_string_contains(power.last_refusal, "interlock")
	power.set_lane(1, true, true)
	assert_eq(_leds(power), [false, true, false], "only yellow: verify the interlocks, restart (p.17)")
	assert_true(power.press_restart())
	assert_true(power.contactors_on)


func test_an_obstructed_photosensor_needs_its_own_restart() -> void:
	var power: SafetyPowerController = SafetyPowerController.new(2)
	power.set_lane(0, true, false)
	assert_false(power.contactors_on)
	assert_eq(_leds(power), [false, false, true], "green: the beam was interrupted (p.15 item 6)")
	assert_false(power.press_photosensor_restart(), "remove the obstruction first")
	power.set_lane(0, true, true)
	assert_eq(_leds(power), [false, false, true], "the green LED stays until the photosensor restart")
	assert_true(power.press_photosensor_restart())
	assert_true(power.press_restart())
	assert_true(power.contactors_on)


func test_emergency_stop() -> void:
	var power: SafetyPowerController = SafetyPowerController.new(1)
	power.set_estop(true)
	assert_false(power.contactors_on, "p.15 item 3")
	assert_false(power.press_restart())
	assert_string_contains(power.last_refusal, "emergency stop")
	power.set_estop(false)
	assert_true(power.press_restart())
	assert_true(power.contactors_on)


func test_an_interlock_takes_the_lane_to_powered_off_and_back_through_pf() -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(3)
	assert_eq(CoreTestSupport.sensor(sim, "safety_controller.rear_door_interlock"), "closed", "door closed by default")
	watch_signals(sim)
	sim.handle_event(&"switch_changed", {"component_id": &"safety_controller.rear_door_interlock", "closed": false})
	assert_eq(sim.state(), &"powered_off")
	assert_eq(sim.displayed_code(), "", "no power, no display")
	assert_signal_emitted_with_parameters(sim, "nexgen_power_changed", [false])
	assert_true(sim.safety.nexgen_power_off)
	assert_true(sim.safety.is_isolated(), "OM p.36 step 1: the Nexgen without power isolates the pinsetter")
	assert_false(sim.safety.main_power_off)
	sim.handle_event(&"safety_restart_pressed")
	assert_eq(sim.state(), &"powered_off", "no restart while the door is open")
	sim.handle_event(&"switch_changed", {"component_id": &"safety_controller.rear_door_interlock", "closed": true})
	assert_eq(sim.state(), &"powered_off", "closing the door alone does not power the Nexgen")
	assert_signal_emitted_with_parameters(sim, "safety_controller_changed", [false, true, false])
	sim.handle_event(&"safety_restart_pressed")
	assert_eq(sim.state(), &"power_failure")
	assert_eq(sim.displayed_code(), "PF", "OM Table 1: PF PwrFail")
	assert_signal_emitted_with_parameters(sim, "nexgen_power_changed", [true])
	assert_false(sim.safety.is_isolated())
	# STOP/RUN was at RUN when the power came back: a RUN alone is not the toggle.
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.state(), &"power_failure")
	assert_string_contains(sim.state_machine.last_refusal_reason, "toggle STOP/RUN")
	CoreTestSupport.isolate_front(sim)
	assert_eq(sim.state(), &"power_failure", "STOP is the first half of the toggle")
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.state(), &"running", "OM p.35: toggling off then on clears PF")
	assert_eq(sim.displayed_code(), "")
	assert_eq(sim.state_machine.last_transition["transition_id"], "clear_power_failure")


func test_the_masking_unit_and_the_photosensor_trip_too() -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(3)
	sim.handle_event(&"switch_changed", {"component_id": &"safety_controller.masking_unit_interlock", "closed": false})
	assert_eq(sim.state(), &"powered_off")
	sim.handle_event(&"switch_changed", {"component_id": &"safety_controller.masking_unit_interlock", "closed": true})
	sim.handle_event(&"safety_restart_pressed")
	assert_eq(sim.state(), &"power_failure")
	CoreTestSupport.isolate_front(sim)
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.state(), &"running")
	sim.handle_event(&"switch_changed", {"component_id": &"safety_controller.safety_photosensor", "closed": true})
	assert_eq(sim.state(), &"powered_off", "the beam interrupted")
	assert_true(bool(sim.power.leds()["restart_photosensors"]))
	sim.handle_event(&"switch_changed", {"component_id": &"safety_controller.safety_photosensor", "closed": false})
	sim.handle_event(&"safety_restart_pressed")
	assert_eq(sim.state(), &"powered_off", "the photosensor restart comes first (p.17)")
	sim.handle_event(&"photosensor_restart_pressed")
	sim.handle_event(&"safety_restart_pressed")
	assert_eq(sim.state(), &"power_failure")


func test_lockout_blocks_the_switch_and_isolates() -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(3)
	sim.handle_event(&"main_power_lockout_changed", {"locked": true})
	assert_false(sim.power.locked_out, "the switch must be off first")
	CoreTestSupport.lock_out(sim)
	assert_true(sim.safety.main_power_off)
	assert_true(sim.safety.main_power_locked_out)
	assert_true(sim.safety.is_isolated())
	sim.handle_event(&"main_power_switch_changed", {"on": true})
	assert_false(sim.power.main_power_on, "locked off")
	var ctx: Dictionary = sim.context_snapshot(&"expert", false)
	assert_eq(ctx["safety"]["main_power_locked_out"], true)
	assert_eq(ctx["safety"]["isolated"], true)
	assert_eq(ctx["machine_state"], "powered_off")


## The power cycle is the GS-X "reset": it never fixes a root condition (CLAUDE.md hard rule).
## A failed verification keeps the original stop, even for a disarmed watchdog.
func test_a_power_cycle_never_fixes_a_cause() -> void:
	var cases: Array = [["J1", "pin_in_table", 0.0], ["BA", "as_cable_broken", 0.0], ["EL", "pin_count_wiring_shorted", 5.0], ["EJ", "pin_at_bottom", 6.0]]
	for item: Array in cases:
		var code: String = item[0]
		var sim: LaneSimulation = CoreTestSupport.new_sim(21)
		assert_true(sim.force_variant(code, str(item[1])), sim.faults.last_error)
		sim.handle_event(&"elevator_pulsed")
		sim.handle_event(&"ball_detected")
		CoreTestSupport.advance(sim, float(item[2]))
		assert_eq(sim.displayed_code(), code, code)
		CoreTestSupport.isolate_front(sim)
		CoreTestSupport.lock_out(sim)
		assert_eq(sim.displayed_code(), "", code)
		if code == "BA":
			assert_false(sim.accelerator.latched, "BA: the latch is lost with the Nexgen power (inferred, OM p.40)")
		CoreTestSupport.advance(sim, 10.0)
		CoreTestSupport.power_up(sim)
		assert_eq(sim.displayed_code(), "PF", code)
		CoreTestSupport.restart_front(sim)
		assert_eq(sim.diagnostics.verification_status, &"failed", "%s: nothing was repaired" % code)
		assert_eq(sim.state(), &"stopped_fault", code)
		assert_eq(sim.displayed_code(), code, "%s comes back after the power cycle" % code)
		CoreTestSupport.advance(sim, 10.0)
		assert_eq(sim.state(), &"stopped_fault", code)
		assert_eq(sim.faults.active_codes(), PackedStringArray([code]), code)


## The J1 procedure keeps its GS-TS prerequisite (a stop switch, p.6-3 step 1): the e-stop alone
## isolates the machine but does not satisfy it; with STOP as well the repair is allowed, and the
## PF restart verifies it.
func test_a_repair_with_the_nexgen_unpowered_verifies_on_the_pf_restart() -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(22)
	assert_true(sim.force_variant("J1", "pin_in_table"))
	sim.handle_event(&"ball_detected")
	assert_eq(sim.displayed_code(), "J1")
	sim.handle_event(&"emergency_stop_changed", {"pressed": true})
	assert_eq(sim.state(), &"powered_off")
	assert_true(sim.safety.is_isolated())
	var early: InteractionResult = CoreTestSupport.interact(sim, "table.swing_shaft", "clear_obstruction")
	assert_false(early.allowed, "the J1 procedure needs a stop switch (GS-TS p.6-3 step 1)")
	CoreTestSupport.isolate_front(sim)
	var fixed: InteractionResult = CoreTestSupport.interact(sim, "table.swing_shaft", "clear_obstruction")
	assert_true(fixed.allowed, fixed.reason)
	sim.handle_event(&"emergency_stop_changed", {"pressed": false})
	sim.handle_event(&"safety_restart_pressed")
	assert_eq(sim.displayed_code(), "PF")
	CoreTestSupport.restart_front(sim)
	assert_eq(sim.state(), &"running")
	assert_eq(sim.diagnostics.verification_status, &"passed")
	assert_eq(sim.displayed_code(), "")


func test_switch_only_pf_acknowledgement_survives_replay_but_not_another_power_loss() -> void:
	var pair := LanePair.new(CoreTestSupport.data(), 61)
	var on := {"run": true, "switch_only": true}
	pair.handle_event(0, &"emergency_stop_changed", {"pressed": true})
	pair.handle_event(0, &"emergency_stop_changed", {"pressed": false})
	pair.handle_event(0, &"safety_restart_pressed")
	pair.handle_event(0, &"stop_run_changed", on)
	assert_false(pair.lane(0).pf_acknowledged, "No STOP edge since the power cut")
	pair.set_run(0, false)
	pair.handle_event(0, &"stop_run_changed", on)
	assert_true(pair.lane(0).pf_acknowledged)
	assert_false(pair.lane(1).pf_acknowledged)
	assert_eq(pair.lane(0).state(), &"power_failure")
	var replayed := LanePair.replay(CoreTestSupport.data(), 61, &"center_operations", &"running", pair.input_log)
	assert_eq(replayed.snapshot(), pair.snapshot())
	replayed.set_run(0, true)
	assert_eq(replayed.lane(0).state(), &"running")
	assert_false(replayed.lane(0).pf_acknowledged)
	pair.handle_event(0, &"main_power_switch_changed", {"on": false})
	assert_false(pair.lane(0).pf_acknowledged)


func test_the_pair_shares_one_controller() -> void:
	var pair: LanePair = LanePair.new(CoreTestSupport.data(), 60)
	pair.handle_event(1, &"switch_changed", {"component_id": &"safety_controller.rear_door_interlock", "closed": false})
	assert_eq(pair.states(), [&"powered_off", &"powered_off"] as Array[StringName], "one controller per pair (OM p.12, p.15)")
	pair.handle_event(1, &"switch_changed", {"component_id": &"safety_controller.rear_door_interlock", "closed": true})
	pair.handle_event(0, &"safety_restart_pressed")
	assert_eq(pair.states(), [&"power_failure", &"power_failure"] as Array[StringName])
	assert_eq(pair.displayed_codes(), PackedStringArray(["PF", "PF"]))
	pair.set_run(0, false)
	pair.set_run(0, true)
	assert_eq(pair.states(), [&"running", &"power_failure"] as Array[StringName], "PF is cleared per pinsetter (OM p.38 step 6)")
	pair.set_run(1, false)
	pair.set_run(1, true)
	assert_eq(pair.states(), [&"running", &"running"] as Array[StringName])
	pair.handle_event(0, &"main_power_switch_changed", {"on": false})
	assert_eq(pair.states(), [&"powered_off", &"powered_off"] as Array[StringName])
	var replayed: LanePair = LanePair.replay(CoreTestSupport.data(), 60, &"center_operations", &"running", pair.input_log)
	assert_eq(replayed.snapshot(), pair.snapshot())
	assert_eq(replayed.states(), [&"powered_off", &"powered_off"] as Array[StringName])
