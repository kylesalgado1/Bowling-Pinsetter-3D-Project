extends GutTest

const Condition := preload("res://scripts/mechanics/drive_condition.gd")


func test_heat_follows_duty_ventilation_and_rest_and_resets_only_after_cooling() -> void:
	var hot := Condition.new(true)
	var cool := Condition.new(true)
	hot.airflow = 0
	for period: int in 50:
		hot.load_step(1.0, 0.95, 0.80, 0.09, false)
		cool.load_step(1.0, 0.95, 0.80, 0.09, false)
	assert_true(hot.tripped)
	assert_false(cool.tripped)
	assert_gt(hot.heat, cool.heat)
	assert_false(hot.available(false))
	var wear: float = hot.wear
	hot.rest(2.0)
	assert_false(hot.available(false))
	hot.airflow = 100
	hot.rest(60.0)
	assert_true(hot.available(false))
	assert_eq(hot.wear, wear)
	assert_eq(hot.current_a, 0.0)


func test_stall_blows_only_the_active_direction_and_rest_cannot_replace_fuse() -> void:
	for ccw: bool in [true, false]:
		var drive := Condition.new(false)
		drive.load_step(0.5, 1.0, 0.0, 0.0, ccw)
		assert_true(drive.available(ccw))
		assert_gt(drive.current_a, 8.0)
		drive.load_step(0.6, 1.0, 0.0, 0.0, ccw)
		assert_false(drive.available(ccw))
		assert_true(drive.available(not ccw))
		drive.rest(1200.0)
		assert_false(drive.available(ccw))
		assert_eq(drive.wear, 0.0)
		assert_string_contains(drive.report(1).status, "F3" if ccw else "F1")
		assert_string_contains(drive.report(4).status, "F2" if ccw else "F4")
		assert_eq(drive.service(&"electrical"), "")
		assert_true(drive.available(ccw))


func test_hot_switching_wears_feed_and_only_electrical_service_restores_it() -> void:
	var drive := Condition.new(true)
	drive.aging = 1000
	for trial: int in 120:
		drive.load_step(0.04, 1.0, 0.2, 0.05, false)
		drive.rest(15.0)
		if not drive.available(false):
			break
	assert_string_contains(drive.report(1).status, "Feed open")
	assert_false(drive.available(false))
	assert_eq(drive.service(&"mechanical"), "")
	assert_false(drive.available(false))
	assert_eq(drive.service(&"electrical"), "")
	assert_true(drive.available(false))


func test_healthy_duty_reaches_equilibrium_and_has_little_wear() -> void:
	var drive := Condition.new(false)
	for turn: int in 500:
		drive.load_step(0.025, 1.0, 0.5, 0.0, false)
		drive.load_step(2.5, 0.32, 0.97, 0.0, false)
		drive.rest(5.0)
	assert_lt(drive.heat, 0.3)
	assert_lt(drive.wear, 0.01)
	assert_gt(drive.wear, 0.0)
	assert_true(drive.available(false))


func test_heat_is_independent_of_sampling_and_saved_state_restores_start_history() -> void:
	var first := Condition.new(false)
	var second := Condition.new(false)
	first.load_step(2.0, 0.6, 0.87, 0.0, true)
	for tick: int in 240:
		second.load_step(1.0 / 120.0, 0.6, 0.87, 0.0, true)
		if tick == 119:
			var saved: Dictionary = JSON.parse_string(JSON.stringify(second.capture()))
			second = Condition.new(false)
			second.restore(saved)
	assert_almost_eq(first.heat, second.heat, 1.0e-9)
	assert_almost_eq(first.contact_wear, second.contact_wear, 1.0e-9)
	assert_almost_eq(first.wear, second.wear, 1.0e-8)
