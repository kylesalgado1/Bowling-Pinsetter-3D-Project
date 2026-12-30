extends GutTest
## Inspect and service the actual shaft and its independent motor supply.
const Condition := preload("res://scripts/mechanics/drive_condition.gd")
const Shaft := preload("res://scripts/mechanics/shaft_drive.gd")


func _shaft() -> Shaft:
	var shaft := Shaft.new()
	shaft.engage(true, 2.0, 0.0)
	return shaft


func _apply(drive: Condition, actions: Array) -> void:
	for action: String in actions:
		assert_eq(drive.workshop(action), "", action)


func test_broken_belt_freewheels_while_stuck_brake_draws_locked_current() -> void:
	var motor := Condition.new(true)
	var shaft := _shaft()
	_apply(motor, ["break_belt"])
	assert_eq(shaft.travel(0.2, 10.0, true, false, motor), 0.0)
	assert_gt(motor.current_a, 0.0)
	assert_lt(motor.current_a, 1.1)
	assert_eq(shaft.torque_nm, 0.0)
	assert_false(shaft.jammed)
	_apply(motor, ["remove_belt", "fit_belt"])
	assert_true(motor.belt_broken, "Old belt keeps its damage")
	assert_ne(motor.workshop("new_belt"), "")
	_apply(motor, ["remove_belt", "new_belt"])
	assert_false(motor.belt_broken)
	assert_eq(shaft.travel(0.2, 10.0, true, false, motor), 0.0, "New belt still needs tension")
	_apply(motor, ["raise_tension", "raise_tension", "tighten_mount", "stuck_brake"])
	assert_eq(shaft.travel(0.2, 10.0, true, false, motor), 0.0)
	assert_gt(motor.current_a, 5.0)
	assert_gt(shaft.brake_nm, 0.0)
	_apply(motor, ["remove_brake", "fit_brake"])
	assert_true(motor.brake_stuck)
	_apply(motor, ["remove_brake", "new_brake"])
	assert_gt(shaft.travel(0.2, 10.0, true, false, motor), 0.0)


func test_mount_slips_under_load_and_retightening_does_not_reset_tension() -> void:
	var motor := Condition.new(true)
	var shaft := _shaft()
	_apply(motor, ["loose_mount"])
	motor.rest(90.0)
	assert_eq(motor.tension, 2)
	shaft.travel(10.0, 10.0, true, false, motor)
	assert_eq(motor.tension, 0)
	_apply(motor, ["tighten_mount"])
	assert_eq(shaft.travel(0.2, 10.0, true, false, motor), 0.0)
	_apply(motor, ["raise_tension"])
	var slipping := shaft.travel(0.2, 10.0, true, false, motor)
	_apply(motor, ["raise_tension"])
	assert_gt(shaft.travel(0.2, 10.0, true, false, motor), slipping)
	assert_gt(slipping, 0.0)


func test_break_at_speed_disconnects_a_stuck_brake_from_the_sweep() -> void:
	var motor := Condition.new(true)
	var shaft := _shaft()
	shaft.travel(0.25, 10.0, true, false, motor)
	_apply(motor, ["break_belt", "stuck_brake"])
	assert_gt(shaft.travel(0.01, 10.0, true, false, motor), 0.0, "The disconnected sweep coasts")
	assert_false(shaft.powered)
	assert_eq(shaft.torque_nm, 0.0)
	assert_eq(shaft.brake_nm, 0.0)
	assert_gt(motor.current_a, 5.0, "The seized motor can still draw current")
	shaft.travel(0.5, 10.0, true, false, motor)
	assert_eq(shaft.rpm, 0.0)


func test_overtension_adds_drag_and_can_snap_a_belt_without_staging_a_failure() -> void:
	var nominal := Condition.new(true)
	var tight := Condition.new(true)
	_apply(tight, ["raise_tension", "raise_tension"])
	var shaft := _shaft()
	var healthy := _shaft()
	healthy.travel(0.25, 10.0, true, false, nominal)
	shaft.travel(0.25, 10.0, true, false, tight)
	assert_gt(shaft.drag_nm, healthy.drag_nm)
	assert_gt(tight.current_a, nominal.current_a)
	assert_gt(tight.wear, nominal.wear)
	tight.aging = 1000
	shaft.travel(3.0, 10.0, true, false, tight)
	assert_true(tight.belt_broken)
	# A late break leaves momentum on the output side of the belt.
	shaft.travel(0.5, 10.0, true, false, tight)
	assert_eq(shaft.rpm, 0.0)
	assert_eq(shaft.travel(0.5, 10.0, true, false, tight), 0.0)


func test_table_fixture_and_partial_repairs_survive_save_and_are_targeted() -> void:
	var motor := Condition.new(false)
	assert_ne(motor.workshop("remove_belt"), "")
	assert_ne(motor.workshop("remove_brake"), "")
	_apply(motor, ["secure_table", "seized_bearing", "stuck_brake", "remove_bearing"])
	assert_ne(motor.workshop("release_table"), "")
	assert_ne(motor.service(&"mechanical"), "")
	var slot: Dictionary = JSON.parse_string(JSON.stringify(motor.capture()))
	assert_true(Condition.valid(slot, false))
	assert_false(Condition.valid(slot, true))
	var restored := Condition.new(false)
	restored.restore(slot)
	assert_eq(restored.inspection(), motor.inspection())
	assert_true(restored.bearing_removed)
	_apply(restored, ["fit_bearing"])
	assert_eq(restored.wear, 1.0)
	_apply(restored, ["remove_bearing", "new_bearing", "release_table"])
	assert_eq(restored.wear, 0.0)
	assert_true(restored.brake_stuck)
	slot.hardware.tension = 5
	assert_false(Condition.valid(slot, false))
	slot.hardware.tension = 1.2
	assert_false(Condition.valid(slot, false))


func test_breaks_before_first_motor_start_and_old_slots_round_trip() -> void:
	var motor := Condition.new(false, true)
	assert_string_contains(motor.inspection(true, true), "Loose at pulley")
	assert_string_contains(motor.inspection(true, true), "Motor broken")
	assert_false(motor.inspection(true).contains("tension normal"))
	assert_false(motor.workshop_actions().has("remove_brake"))
	assert_ne(motor.workshop("stuck_brake"), "")
	assert_eq(motor.capture(), {})
	_apply(motor, ["break_belt"])
	var slot: Dictionary = JSON.parse_string(JSON.stringify(motor.capture()))
	assert_true(Condition.valid(slot, true, true))
	var restored := Condition.new(false, true)
	restored.restore(slot)
	assert_true(restored.belt_broken)
	slot.erase("hardware")
	assert_true(Condition.valid(slot, true, true))
	var legacy := Condition.new(false, true)
	legacy.restore(slot)
	assert_false(legacy.belt_broken)
	assert_eq(legacy.tension, 2)


func test_unplugged_power_feed_and_bearing_damage_are_independent() -> void:
	var motor := Condition.new(true)
	var shaft := _shaft()
	motor.line_ok = false
	_apply(motor, ["seized_bearing"])
	assert_eq(shaft.travel(0.25, 8.0, true, false, motor), 0.0)
	assert_eq(motor.current_a, 0.0)
	_apply(motor, ["remove_bearing", "new_bearing"])
	assert_eq(shaft.travel(0.25, 8.0, true, false, motor), 0.0)
	motor.line_ok = true
	assert_gt(shaft.travel(0.25, 8.0, true, false, motor), 0.0)
