extends GutTest
## Heat belongs to the pair's one accelerator. Only mechanical observations
## and the injected clock drive these cases, with no seeded fault draw.

const ACCELERATOR := &"ball_accelerator.assembly"


func _jam(pair: LanePair, side: int, local: bool = false) -> void:
	pair.handle_event(side, &"motion_blocked", {"component_id": ACCELERATOR,
			"blocker_id": &"lane.playing_surface", "lane_only": local})


func test_a_second_ball_encounters_heat_from_the_other_lane_after_the_first_clears() -> void:
	var pair := LanePair.new(CoreTestSupport.data(), 127, &"free_bowling")
	_jam(pair, 0)
	pair.advance_time_ms(2000)
	assert_eq(pair.link.heat_fraction(), 0.5)
	pair.handle_event(0, &"motion_completed", {"component_id": ACCELERATOR, "action": &"ball_cleared"})
	assert_false(pair.link.blocked())
	assert_eq(pair.link.heat_fraction(), 0.5)
	assert_eq(pair.link.next_deadline_ms(), -1)
	pair.advance_time_ms(1001)
	_jam(pair, 1)
	# 2 s of stall plus 1.001 s of 1/5-rate cooling leaves 1.7998 s
	# of exposure. Open the protection on the first whole ms at the limit.
	assert_eq(pair.link.next_deadline_ms(), 2201)
	var log: Array = JSON.parse_string(JSON.stringify(pair.input_log))
	var copy := LanePair.replay(CoreTestSupport.data(), 127, &"free_bowling", &"running", log)
	assert_eq(copy.snapshot(), pair.snapshot())
	for bank: LanePair in [pair, copy]:
		bank.advance_time_ms(2200)
		assert_eq(bank.displayed_codes(), PackedStringArray(["", ""]))
		assert_eq(bank.link.next_deadline_ms(), 1)
		bank.advance_time_ms(1)
		assert_eq(bank.displayed_codes(), PackedStringArray(["BA", "BA"]))
		assert_true(bank.link.thermal_open())
		assert_true(bank.lane(0).draw_log.is_empty())
	assert_eq(copy.snapshot(), pair.snapshot())


func test_stopping_both_lanes_cools_the_blocked_return_without_erasing_heat() -> void:
	var link := AcceleratorLink.new(2)
	link.set_lane(0, true, false, false, true)
	link.set_lane(1, true, false, false)
	link.advance(1500)
	link.set_lane(0, false, true, false, true)
	link.advance(1000)
	assert_eq(link.next_deadline_ms(), 1500, "partner keeps the loaded return energized")
	link.set_lane(1, false, true, false)
	link.power_lost()
	link.advance(2000)
	assert_eq(link.next_deadline_ms(), -1)
	link.set_lane(0, true, false, false, true)
	assert_eq(link.next_deadline_ms(), 1900)
	link.set_lane(0, false, true, false, true)
	link.advance(30000)
	assert_eq(link.heat_fraction(), 0.0)
	link.set_lane(0, true, false, false, true)
	assert_eq(link.next_deadline_ms(), 4000)
	link.advance(3999)
	assert_false(link.latched)
	link.advance(1)
	assert_true(link.latched)
	assert_eq(link.heat_fraction(), 1.0)


func test_a_hot_common_drive_retrips_sooner_and_the_second_key_cannot_extend_its_margin() -> void:
	var pair := LanePair.new(CoreTestSupport.data(), 129, &"free_bowling")
	_jam(pair, 0)
	pair.advance_time_ms(7000)
	assert_eq(pair.displayed_codes(), PackedStringArray(["BA", "BA"]))
	assert_eq(pair.link.heat_fraction(), 0.85)
	var key := {"run": true, "retry_ba": true}
	pair.handle_event(0, &"stop_run_changed", key)
	assert_eq(pair.link.heat_fraction(), 0.85)
	assert_eq(pair.link.next_deadline_ms(), 600, "only 3 s of cooling after the trip")
	pair.advance_time_ms(599)
	pair.handle_event(1, &"stop_run_changed", key)
	assert_eq(pair.displayed_codes(), PackedStringArray(["", ""]))
	assert_eq(pair.link.next_deadline_ms(), 1)
	pair.advance_time_ms(1)
	assert_eq(pair.displayed_codes(), PackedStringArray(["BA", "BA"]))
	assert_eq(pair.link.snapshot().stall_ms, 600, "only time actually powered counts as stall")
	var log: Array = JSON.parse_string(JSON.stringify(pair.input_log))
	var copy := LanePair.replay(CoreTestSupport.data(), 129, &"free_bowling", &"running", log)
	assert_eq(copy.snapshot(), pair.snapshot())


func test_an_as_disconnect_interrupts_heating_even_with_a_lodged_ball() -> void:
	var link := AcceleratorLink.new()
	link.set_lane(0, true, false, false, true)
	link.advance(2500)
	link.set_lane(0, true, false, true, true)
	assert_true(link.latched)
	assert_eq(link.next_deadline_ms(), -1)
	link.advance(6000)
	assert_false(link.thermal_open())
	link.retry_stall()
	assert_true(link.latched, "a retry cannot repair the AS circuit")
	link.set_lane(0, false, true, false, true)
	link.advance(5000)
	assert_false(link.latched)
	link.set_lane(0, true, false, false, true)
	assert_eq(link.next_deadline_ms(), 3700, "11 seconds off leaves 0.3 s of equivalent stall")


func test_injecting_an_as_fault_during_a_stall_preserves_actual_motor_heat() -> void:
	var pair := LanePair.new(CoreTestSupport.data(), 128, &"sandbox")
	_jam(pair, 0)
	pair.advance_time_ms(1000)
	assert_true(pair.inject_variant(0, "BA", "as_cable_disconnected"))
	assert_eq(pair.displayed_codes(), PackedStringArray(["BA", "BA"]))
	assert_false(pair.link.thermal_open())
	assert_eq(pair.link.heat_fraction(), 0.25)


func test_a_long_step_stops_heating_at_trip_and_matches_split_steps() -> void:
	var whole := AcceleratorLink.new()
	var split := AcceleratorLink.new()
	for link: AcceleratorLink in [whole, split]:
		link.set_lane(0, true, false, false, true)
	whole.advance(7333)
	for ms: int in [500, 3499, 1, 1, 3332]:
		split.advance(ms)
	assert_eq(whole.snapshot(), split.snapshot())
	for link: AcceleratorLink in [whole, split]:
		assert_true(link.latched)
		assert_true(link.thermal_open())
		link.retry_stall()
		assert_eq(link.next_deadline_ms(), 667)


func test_a_lane_only_trip_cools_with_its_partner_running_and_preserves_the_practice_window() -> void:
	var pair := LanePair.new(CoreTestSupport.data(), 210, &"mechanic_training")
	_jam(pair, 1, true)
	pair.advance_time_ms(5000)
	assert_eq(pair.displayed_codes(), PackedStringArray(["", "BA"]))
	assert_true(pair.link.energized())
	assert_eq(pair.link.heat_fraction(), 0.95)
	pair.handle_event(0, &"elevator_pulsed")
	pair.handle_event(1, &"stop_run_changed", {"run": true, "retry_ba": true})
	assert_eq(pair.link.heat_fraction(), 0.95)
	assert_eq(pair.link.next_deadline_ms(), 4000)
	pair.advance_time_ms(3999)
	assert_eq(pair.displayed_codes(), PackedStringArray(["", ""]))
	pair.advance_time_ms(1)
	assert_eq(pair.displayed_codes(), PackedStringArray(["", "BA"]))


func test_a_retry_at_full_heat_waits_for_actual_current_before_retripping() -> void:
	var link := AcceleratorLink.new()
	link.set_lane(0, true, false, false, true)
	link.advance(4000)
	link.retry_stall()
	assert_true(link.blocked())
	assert_false(link.thermal_open())
	assert_eq(link.next_deadline_ms(), 1)
	link.advance(0)
	assert_false(link.latched)
	link.advance(1)
	assert_true(link.latched)
