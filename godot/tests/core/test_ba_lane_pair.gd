extends GutTest
## BA on a lane pair (LanePair, docs/adr/0005). Kyle, manual (bb_osm_47_902735_000 p.2-26): the
## accelerator motor runs whenever either pinsetter operates; the controller monitors an overload
## through the AS cable; both pinsetters shut off. Kyle, field_experience: BA clears per pair:
## check the AS cable and the accelerator, turn both lanes off, wait 5 seconds, turn both on.


func _pair(seed_value: int = 40) -> LanePair:
	var pair: LanePair = LanePair.new(CoreTestSupport.data(), seed_value)
	assert_eq(pair.states(), [&"running", &"running"] as Array[StringName])
	return pair


func test_early_accelerator_service_uses_both_lane_stops_without_a_power_cycle() -> void:
	var pair := _pair()
	var service := {"component_id": &"ball_accelerator.assembly", "interaction": &"clear_obstruction", "tool": &""}
	pair.handle_event(0, &"motion_blocked", {"component_id": service.component_id, "blocker_id": &"lane.playing_surface"})
	pair.advance_time_ms(200)
	pair.set_run(0, false)
	pair.handle_event(0, &"component_interacted", service)
	assert_false(pair.lane(0).last_interaction.allowed)
	assert_eq(pair.lane(0).last_interaction.reason_id, &"not_isolated")
	assert_true(pair.link.blocked())
	pair.handle_event(1, &"mechanic_stop_switch_changed", {"on": false})
	pair.handle_event(0, &"component_interacted", service)
	assert_true(pair.lane(0).last_interaction.validated)
	assert_false(pair.link.blocked())
	assert_false(pair.link.all_off(), "the rear stop does not operate the front reset switch")
	assert_true(pair.lane(0).power.main_power_on)
	assert_eq(pair.displayed_codes(), PackedStringArray(["", ""]))
	assert_eq(LanePair.replay(CoreTestSupport.data(), 40, &"center_operations", &"running", pair.input_log).snapshot(), pair.snapshot())


func test_lane_entry_jam_only_trips_its_own_panel_and_resets_independently() -> void:
	for side: int in 2:
		var pair := _pair()
		var source := pair.lane(side)
		var neighbour := pair.lane(1 - side)
		pair.handle_event(side, &"motion_blocked", {"component_id": &"ball_accelerator.assembly",
				"blocker_id": &"lane.playing_surface", "lane_only": true})
		pair.advance_time_ms(3999)
		assert_eq(pair.displayed_codes(), PackedStringArray(["", ""]))
		pair.advance_time_ms(1)
		assert_eq(source.displayed_code(), "BA")
		assert_eq(source.state(), &"stopped_fault")
		assert_true(source.trouble_light)
		assert_eq(neighbour.state(), &"running")
		assert_eq(neighbour.displayed_code(), "")
		assert_false(neighbour.trouble_light)
		assert_false(neighbour.diagnostics.is_case_open())
		assert_eq(pair.accelerator_owner(), side)
		pair.set_run(side, false)
		_repair(pair, "ball_in_accelerator")
		pair.handle_event(1 - side, &"elevator_pulsed")
		pair.advance_time_ms(4999)
		assert_true(pair.link.latched)
		assert_eq(pair.link.off_elapsed_ms(), 4999)
		assert_eq(pair.accelerator_owner(), side)
		var copy := LanePair.replay(CoreTestSupport.data(), 40, &"center_operations", &"running", pair.input_log)
		assert_eq(copy.snapshot(), pair.snapshot(), "a save preserves which switch is counting down")
		for bank: LanePair in [pair, copy]:
			bank.advance_time_ms(1)
			assert_false(bank.link.latched)
			bank.set_run(side, true)
			assert_eq(bank.states(), [&"running", &"running"] as Array[StringName])
			assert_eq(bank.displayed_codes(), PackedStringArray(["", ""]))
			assert_eq(bank.lane(side).diagnostics.verification_status, &"passed")
			assert_eq(bank.lane(1 - side).diagnostics.case_number, 0)


func test_an_injected_pin_can_be_cleared_before_any_ball_loads_the_motor() -> void:
	var pair := _pair()
	assert_true(pair.inject_variant(1, "BA", "pin_in_accelerator"))
	pair.advance_time_ms(5000)
	assert_eq(pair.accelerator_owner(), 1)
	assert_false(pair.link.blocked())
	assert_eq(pair.link.heat_fraction(), 0.0)
	assert_eq(pair.displayed_codes(), PackedStringArray(["", ""]))
	for sim: LaneSimulation in pair.lanes:
		assert_false(sim.trouble_light)
		assert_false(sim.diagnostics.is_case_open())
	pair.set_run_both(false)
	_repair(pair, "pin_in_accelerator")
	assert_true(pair.lane(1).faults.active_codes().is_empty())
	pair.set_run_both(true)
	assert_eq(pair.states(), [&"running", &"running"] as Array[StringName])
	assert_true(pair.inject_variant(1, "BA", "pin_in_accelerator"), "a new incident is eligible")
	assert_eq(LanePair.replay(CoreTestSupport.data(), 40, &"center_operations", &"running", pair.input_log).snapshot(), pair.snapshot())


## A pin needs a separate contact observation and a powered stall.
func _ba_pair(variant_id: String, index: int = 0) -> LanePair:
	var pair: LanePair = _pair()
	assert_true(pair.force_variant(index, "BA", variant_id))
	pair.handle_event(index, &"ball_detected")
	if variant_id == "pin_in_accelerator":
		assert_false(pair.link.blocked())
		pair.handle_event(index, &"motion_blocked", {"component_id": &"ball_accelerator.assembly",
				"blocker_id": &"", "ball_against_pin": true})
		pair.advance_time_ms(3999)
		assert_eq(pair.displayed_codes(), PackedStringArray(["", ""]))
		pair.advance_time_ms(1)
		assert_true(pair.link.thermal_open())
	return pair


func _repair(pair: LanePair, variant_id: String) -> void:
	for case: Dictionary in CoreTestSupport.BA_CASES:
		if str(case["variant_id"]) == variant_id:
			var owner: int = pair.accelerator_owner()
			var sim: LaneSimulation = pair.lane(owner)
			var repair: Array = case["repair"]
			var before: int = sim.event_log.size()
			pair.handle_event(owner, &"component_interacted", {"component_id": repair[0], "interaction": repair[1], "tool": repair[2]})
			assert_true(sim.last_interaction.validated, "%s: %s" % [variant_id, sim.last_interaction.reason])
			assert_gt(sim.event_log.size(), before)


func test_practice_ba_retry_rechecks_the_same_obstruction_and_tracks_early_clear() -> void:
	var pair := _ba_pair("ball_in_accelerator", 1)
	var key := {"run": true, "retry_ba": true}
	pair.handle_event(0, &"stop_run_changed", key)
	assert_eq(pair.displayed_codes(), PackedStringArray(["", "BA"]))
	assert_true(pair.link.blocked())
	assert_false(pair.link.thermal_open())
	pair.advance_time_ms(2500)
	pair.handle_event(1, &"stop_run_changed", key)
	assert_eq(pair.displayed_codes(), PackedStringArray(["", ""]))
	assert_eq(pair.lane(1).diagnostics.verification_status, &"pending")
	pair.advance_time_ms(1499)
	assert_eq(pair.link.next_deadline_ms(), 1, "The second switch cannot extend a shared stall.")
	pair.handle_event(1, &"component_interacted", {"component_id": &"ball_accelerator.assembly",
			"interaction": &"clear_obstruction", "tool": &"", "practice_safety": true})
	assert_true(pair.lane(1).last_interaction.validated)
	for side: int in 2:
		pair.handle_event(side, &"elevator_pulsed")
	pair.advance_time_ms(5000)
	assert_false(pair.link.blocked())
	assert_false(pair.link.latched)
	for side: int in 2:
		assert_eq(pair.lane(side).state(), &"running")
		assert_eq(pair.lane(side).diagnostics.verification_status, &"passed")
	assert_true(pair.lane(1).faults.active_faults.is_empty())
	var log: Array = JSON.parse_string(JSON.stringify(pair.input_log))
	assert_eq(LanePair.replay(CoreTestSupport.data(), 40, &"center_operations", &"running", log).snapshot(), pair.snapshot())


func test_ba_retry_does_not_bypass_cable_fault_or_turn_a_switch_to_run() -> void:
	var key := {"run": true, "retry_ba": true}
	var cable := _ba_pair("as_cable_disconnected")
	cable.handle_event(0, &"stop_run_changed", key)
	assert_eq(cable.displayed_codes(), PackedStringArray(["BA", "BA"]))
	assert_true(cable.link.latched)
	var jam := _ba_pair("ball_in_accelerator")
	jam.set_run(0, false)
	jam.handle_event(0, &"stop_run_changed", key)
	assert_true(jam.lane(0).safety.stop_run_at_stop)
	assert_true(jam.link.latched)


func test_ba_stops_both_lanes() -> void:
	for case: Dictionary in CoreTestSupport.BA_CASES:
		var variant_id: String = str(case["variant_id"])
		for index: int in 2:
			var pair: LanePair = _ba_pair(variant_id, index)
			var label: String = "%s on lane %d" % [variant_id, index]
			assert_eq(pair.states(), [&"stopped_fault", &"stopped_fault"] as Array[StringName], label)
			assert_eq(pair.displayed_codes(), PackedStringArray(["BA", "BA"]), label)
			for sim: LaneSimulation in pair.lanes:
				assert_true(sim.trouble_light, label)
				assert_eq(sim.store.get_field(&"ball_accelerator.motor", &"operational_status"), "failed", label)
			assert_true(pair.link.latched, label)
			assert_eq(pair.accelerator_owner(), index, "%s: the fault's root conditions are in that lane" % label)
			assert_not_null(pair.lane(index).diagnostics.actual_fault, label)
			assert_null(pair.lane(1 - index).diagnostics.actual_fault, "%s: the partner lane has no fault of its own" % label)


func test_the_full_both_lanes_sequence_clears_ba() -> void:
	for case: Dictionary in CoreTestSupport.BA_CASES:
		var variant_id: String = str(case["variant_id"])
		var pair: LanePair = _ba_pair(variant_id)
		pair.set_run_both(false)
		_repair(pair, variant_id)
		assert_true(pair.advance_time(5.0))
		assert_false(pair.link.latched, variant_id)
		pair.set_run_both(true)
		assert_eq(pair.states(), [&"running", &"running"] as Array[StringName], variant_id)
		assert_eq(pair.displayed_codes(), PackedStringArray(["", ""]), variant_id)
		for sim: LaneSimulation in pair.lanes:
			assert_eq(sim.diagnostics.verification_status, &"passed", variant_id)
			assert_false(sim.trouble_light, variant_id)
			assert_false(sim.diagnostics.is_case_open(), variant_id)
			assert_eq(sim.store.get_field(&"ball_accelerator.motor", &"operational_status"), "running", variant_id)
		# Both keep running (EC pulsed on each lane).
		for i: int in 5:
			pair.advance_time(2.0)
			pair.handle_event(0, &"elevator_pulsed")
			pair.handle_event(1, &"elevator_pulsed")
		assert_eq(pair.states(), [&"running", &"running"] as Array[StringName], variant_id)


func test_one_lane_off_for_five_seconds_does_not_clear() -> void:
	var pair: LanePair = _ba_pair("ball_in_accelerator")
	pair.set_run(0, false)
	_repair(pair, "ball_in_accelerator")
	pair.advance_time(30.0)
	assert_true(pair.link.latched, "the partner lane was never turned off")
	assert_eq(pair.link.off_elapsed_ms(), 0)
	pair.set_run(0, true)
	assert_eq(pair.lane(0).state(), &"stopped_fault", "BA again on the restart")
	assert_eq(pair.lane(0).displayed_code(), "BA")


func test_staggered_offs_count_from_the_second_lane() -> void:
	var pair: LanePair = _ba_pair("pin_in_accelerator")
	pair.set_run(0, false)
	_repair(pair, "pin_in_accelerator")
	pair.advance_time(3.0)
	pair.set_run(1, false)
	pair.advance_time(4.9)
	assert_true(pair.link.latched, "only 4.9 s with both off")
	assert_eq(pair.link.off_elapsed_ms(), 4900)
	pair.advance_time(0.1)
	assert_false(pair.link.latched)
	pair.set_run_both(true)
	assert_eq(pair.states(), [&"running", &"running"] as Array[StringName])


func test_restarting_too_early_does_not_clear() -> void:
	var pair: LanePair = _ba_pair("as_cable_disconnected")
	pair.set_run_both(false)
	_repair(pair, "as_cable_disconnected")
	pair.advance_time(4.9)
	pair.set_run_both(true)
	assert_eq(pair.states(), [&"stopped_fault", &"stopped_fault"] as Array[StringName], "4.9 s is not 5 s")
	assert_eq(pair.displayed_codes(), PackedStringArray(["BA", "BA"]))
	assert_eq(pair.lane(0).diagnostics.verification_status, &"failed")
	assert_true(pair.link.latched)
	# The count restarts from zero: a lane was turned on.
	pair.set_run_both(false)
	pair.advance_time(4.9)
	assert_true(pair.link.latched)
	pair.advance_time(0.1)
	pair.set_run_both(true)
	assert_eq(pair.states(), [&"running", &"running"] as Array[StringName])
	assert_eq(pair.lane(0).diagnostics.verification_status, &"passed")


func test_waiting_with_the_cause_unrepaired_gives_ba_again() -> void:
	for case: Dictionary in CoreTestSupport.BA_CASES:
		var variant_id: String = str(case["variant_id"])
		var pair: LanePair = _ba_pair(variant_id)
		pair.set_run_both(false)
		pair.advance_time(5.0)
		assert_false(pair.link.latched, "%s: the wait alone resets the latch" % variant_id)
		pair.set_run_both(true)
		assert_eq(pair.states(), [&"stopped_fault", &"stopped_fault"] as Array[StringName], "%s: the overload is still there" % variant_id)
		assert_eq(pair.displayed_codes(), PackedStringArray(["BA", "BA"]), variant_id)
		assert_true(pair.link.latched, variant_id)


## Kyle, 2026-12-25: a stuck pin gives no BA by itself. It takes the pin, a ball
## stuck behind it and an overheated accelerator.
func test_a_restart_with_the_pin_alone_brings_no_ba_until_a_ball_jams_again() -> void:
	for owner: int in 2:
		for retry: bool in [false, true]:
			var at := "lane %d, retry %s" % [owner, retry]
			var pair := _ba_pair("pin_in_accelerator", owner)
			_press_ball(pair, owner, false)
			_restart(pair, retry)
			assert_eq(pair.states(), [&"running", &"running"] as Array[StringName], at)
			assert_eq(pair.displayed_codes(), PackedStringArray(["", ""]), at)
			for i: int in 10:
				pair.advance_time_ms(3000)
				for side: int in 2:
					pair.handle_event(side, &"elevator_pulsed")
			assert_eq(pair.displayed_codes(), PackedStringArray(["", ""]), at)
			assert_eq(pair.link.heat_fraction(), 0.0, at)
			var sim := pair.lane(owner)
			assert_eq(str(sim.store.get_field(&"ball_accelerator.assembly", &"obstruction")), "pin", "still stuck")
			for side: int in 2:
				assert_eq(pair.lane(side).diagnostics.verification_status, &"pending", "a restart repairs nothing, %s" % at)
			assert_eq(sim.faults.active_codes(), PackedStringArray(["BA"]), at)
			_press_ball(pair, owner, true)
			pair.advance_time_ms(3999)
			assert_eq(pair.displayed_codes(), PackedStringArray(["", ""]), at)
			pair.advance_time_ms(1)
			assert_true(pair.link.thermal_open(), at)
			assert_eq(pair.displayed_codes(), PackedStringArray(["BA", "BA"]), at)
			assert_eq(sim.diagnostics.case_number, 2, at)
			var log: Array = JSON.parse_string(JSON.stringify(pair.input_log))
			assert_eq(LanePair.replay(CoreTestSupport.data(), 40, &"center_operations", &"running", log).snapshot(), pair.snapshot(), at)


func test_a_pin_left_in_passes_verification_once_it_is_out() -> void:
	var pair := _ba_pair("pin_in_accelerator")
	_press_ball(pair, 0, false)
	_restart(pair, false)
	pair.set_run_both(false)
	pair.handle_event(0, &"component_interacted", {"component_id": &"ball_accelerator.assembly", "interaction": &"clear_obstruction", "tool": &""})
	assert_true(pair.lane(0).last_interaction.validated, pair.lane(0).last_interaction.reason)
	pair.set_run_both(true)
	assert_eq(pair.states(), [&"running", &"running"] as Array[StringName])
	for side: int in 2:
		assert_eq(pair.lane(side).diagnostics.verification_status, &"passed")
		assert_true(pair.lane(side).faults.active_codes().is_empty())


## The ball can roll back onto the pin before the start. The motor is cold, so
## it takes the full stall again. Neither lane may pass meanwhile.
func test_a_ball_back_on_the_pin_has_to_overheat_the_motor_first() -> void:
	for owner: int in 2:
		var pair := _ba_pair("pin_in_accelerator", owner)
		_press_ball(pair, owner, false)
		pair.set_run_both(false)
		pair.advance_time(30.0)
		_press_ball(pair, owner, true)
		assert_false(pair.link.thermal_open())
		pair.set_run_both(true)
		assert_eq(pair.states(), [&"running", &"running"] as Array[StringName], "pin on lane %d" % owner)
		pair.advance_time_ms(3999)
		for side: int in 2:
			assert_eq(pair.displayed_codes()[side], "", "lane %d" % side)
			assert_eq(pair.lane(side).diagnostics.verification_status, &"pending", "lane %d" % side)
		pair.advance_time_ms(1)
		assert_true(pair.link.thermal_open())
		assert_eq(pair.displayed_codes(), PackedStringArray(["BA", "BA"]))
		var log: Array = JSON.parse_string(JSON.stringify(pair.input_log))
		assert_eq(LanePair.replay(CoreTestSupport.data(), 40, &"center_operations", &"running", log).snapshot(), pair.snapshot())


## The feeding lane can stop during the stall. The trip is then common, and the
## pin holds the repair of both lanes although it entered on one.
func test_a_lane_entry_pin_holds_both_lanes_after_a_common_trip() -> void:
	var pair := _pair()
	pair.handle_event(0, &"motion_blocked", {"component_id": &"ball_accelerator.assembly",
			"blocker_id": &"distributor.assembly", "lane_only": true})
	_press_ball(pair, 0, true)
	pair.advance_time_ms(2000)
	pair.set_run(0, false)
	pair.advance_time_ms(2000)
	assert_eq(pair.lane(1).displayed_code(), "BA")
	assert_eq(pair.link.trip_slot, -1)
	_press_ball(pair, 0, false)
	pair.set_run_both(false)
	pair.advance_time(30.0)
	pair.set_run_both(true)
	assert_eq(pair.states(), [&"running", &"running"] as Array[StringName])
	assert_eq(pair.lane(1).diagnostics.verification_status, &"pending", "the pin is still in the shared channel")


## In practice the pin can come out while both pinsetters run.
func test_taking_the_pin_out_under_way_verifies_both_lanes() -> void:
	for owner: int in 2:
		var pair := _ba_pair("pin_in_accelerator", owner)
		_press_ball(pair, owner, false)
		_restart(pair, true)
		pair.handle_event(owner, &"component_interacted", {"component_id": &"ball_accelerator.assembly",
				"interaction": &"clear_obstruction", "tool": &"", "practice_safety": true})
		assert_true(pair.lane(owner).last_interaction.validated)
		pair.advance_time_ms(100)
		for side: int in 2:
			assert_eq(pair.lane(side).diagnostics.verification_status, &"passed", "lane %d, pin on %d" % [side, owner])
		var log: Array = JSON.parse_string(JSON.stringify(pair.input_log))
		assert_eq(LanePair.replay(CoreTestSupport.data(), 40, &"center_operations", &"running", log).snapshot(), pair.snapshot())


func test_a_pin_alone_hides_neither_the_reset_wait_nor_a_loose_as_cable() -> void:
	var early := _ba_pair("pin_in_accelerator")
	_press_ball(early, 0, false)
	early.set_run_both(false)
	early.advance_time(4.9)
	early.set_run_both(true)
	assert_eq(early.displayed_codes(), PackedStringArray(["BA", "BA"]))
	assert_eq(early.lane(0).diagnostics.verification_status, &"failed")
	var cable := _pair()
	assert_true(cable.inject_variant(0, "BA", "pin_in_accelerator"))
	cable.lane(0).store.set_field(&"ball_accelerator.as_cable", &"connection_status", "disconnected")
	cable.advance_time(0.1)
	assert_eq(cable.displayed_codes(), PackedStringArray(["BA", "BA"]))
	_restart(cable, false)
	assert_eq(cable.displayed_codes(), PackedStringArray(["BA", "BA"]))
	assert_eq(cable.lane(0).diagnostics.verification_status, &"failed")
	cable.lane(0).store.set_field(&"ball_accelerator.as_cable", &"connection_status", "connected")
	_restart(cable, false)
	assert_eq(cable.states(), [&"running", &"running"] as Array[StringName])
	assert_eq(cable.displayed_codes(), PackedStringArray(["", ""]))


func _press_ball(pair: LanePair, index: int, against: bool) -> void:
	pair.handle_event(index, &"motion_blocked", {"component_id": &"ball_accelerator.assembly",
			"blocker_id": &"", "ball_against_pin": against})


## Both lanes off until the motor is cold, or the practice start keys.
func _restart(pair: LanePair, retry: bool) -> void:
	if retry:
		for side: int in 2:
			pair.handle_event(side, &"stop_run_changed", {"run": true, "retry_ba": true})
		return
	pair.set_run_both(false)
	pair.advance_time(30.0)
	pair.set_run_both(true)


func test_a_controller_reset_never_clears_ba() -> void:
	var pair: LanePair = _ba_pair("ball_in_accelerator")
	var before: Dictionary = pair.lane(0).store.snapshot()
	for i: int in 3:
		pair.handle_event(0, &"controller_reset")
		pair.handle_event(1, &"controller_reset")
		assert_eq(pair.displayed_codes(), PackedStringArray(["", ""]), "the display only")
		pair.set_run_both(false)
		pair.set_run_both(true)
		assert_eq(pair.states(), [&"stopped_fault", &"stopped_fault"] as Array[StringName], "attempt %d" % i)
		assert_eq(pair.displayed_codes(), PackedStringArray(["BA", "BA"]))
	assert_eq(pair.lane(0).store.get_field(&"ball_accelerator.assembly", &"obstruction"), "ball")
	assert_eq(pair.lane(0).store.snapshot(), before)


func test_lanes_of_a_pair_refuse_their_own_clock() -> void:
	var pair: LanePair = _pair()
	assert_false(pair.lane(0).advance_time(1.0))
	assert_push_error("belongs to a LanePair")
	assert_eq(pair.lane(0).clock_ms, 0)


func test_pair_watchdogs_run_per_lane() -> void:
	# EJ on one lane stops only that lane (its own controller watchdog); BA alone stops both.
	var pair: LanePair = _pair()
	pair.advance_time(3.0)
	pair.handle_event(1, &"elevator_pulsed")
	pair.advance_time(3.0)
	assert_eq(pair.states(), [&"stopped_fault", &"running"] as Array[StringName])
	assert_eq(pair.displayed_codes(), PackedStringArray(["EJ", ""]))
	assert_false(pair.link.latched)
	assert_eq(pair.lane(1).store.get_field(&"ball_accelerator.motor", &"operational_status"), "running", "the other lane keeps the motor running")


func test_pair_replay_is_identical() -> void:
	var pair: LanePair = _ba_pair("as_cable_broken", 1)
	pair.advance_time(1.0)
	pair.set_run(1, false)
	pair.handle_event(1, &"component_interacted", {"component_id": "ball_accelerator.as_cable", "interaction": "inspect", "tool": ""})
	_repair(pair, "as_cable_broken")
	pair.advance_time(2.0)
	pair.set_run(0, false)
	pair.advance_time(5.0)
	pair.set_run_both(true)
	assert_eq(pair.states(), [&"running", &"running"] as Array[StringName])
	assert_eq(pair.lane(0).snapshot()["clock_ms"], 8000, "every lane follows the pair clock")
	var replayed: LanePair = LanePair.replay(CoreTestSupport.data(), 40, &"center_operations", &"running", pair.input_log)
	assert_eq(replayed.snapshot(), pair.snapshot())
