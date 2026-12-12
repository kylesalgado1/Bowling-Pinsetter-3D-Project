extends GutTest
## BA on a lane pair (LanePair, docs/adr/0005). Kyle, manual (bb_osm_47_902735_000 p.2-26): the
## accelerator motor runs whenever either pinsetter operates; the controller monitors an overload
## through the AS cable; both pinsetters shut off. Kyle, field_experience: BA clears per pair:
## check the AS cable and the accelerator, turn both lanes off, wait 5 seconds, turn both on.


func _pair(seed_value: int = 40) -> LanePair:
	var pair: LanePair = LanePair.new(CoreTestSupport.data(), seed_value)
	assert_eq(pair.states(), [&"running", &"running"] as Array[StringName])
	return pair


## BA raised on lane `index` by a forced variant; both lanes stop.
func _ba_pair(variant_id: String, index: int = 0) -> LanePair:
	var pair: LanePair = _pair()
	assert_true(pair.force_variant(index, "BA", variant_id))
	pair.handle_event(index, &"ball_detected")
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
