extends GutTest
## Equivalent shaft unit tests. Loss of electrical power and a physical
## restraint can produce the same position with different torque readings.
const Shaft := preload("res://scripts/mechanics/shaft_drive.gd")
const STEP := 1.0 / 120.0
const PAYLOAD_KG := 15.0


func test_existing_two_argument_travel_keeps_the_healthy_curve() -> void:
	for sweep: bool in [false, true]:
		var implicit := Shaft.new()
		var explicit := Shaft.new()
		implicit.engage(sweep, 2.0, 0.35)
		explicit.engage(sweep, 2.0, 0.35)
		for load_kg: float in [0.0, PAYLOAD_KG, 300.0, 0.0]:
			assert_eq(implicit.travel(0.25, load_kg), explicit.travel(0.25, load_kg, true, false))
			assert_eq(implicit.rpm, explicit.rpm)
			assert_eq(implicit.torque_nm, explicit.torque_nm)
			assert_eq(implicit.drag_nm, explicit.drag_nm)
			assert_eq(implicit.slip, explicit.slip)
		assert_true(implicit.powered)
		assert_false(implicit.braking)
		assert_false(implicit.jammed)


func test_table_holds_on_loss_of_power_and_starts_again_from_rest() -> void:
	var shaft := Shaft.new()
	shaft.engage(false, 2.5, 0.0)
	assert_gt(shaft.travel(0.75, PAYLOAD_KG), 0.0)
	assert_gt(shaft.rpm, 0.0)
	assert_eq(shaft.travel(STEP, PAYLOAD_KG, false), 0.0)
	assert_eq(shaft.rpm, 0.0)
	assert_true(shaft.running, "the command is still pending")
	assert_false(shaft.powered)
	assert_true(shaft.braking)
	assert_gt(shaft.brake_nm, 0.0, "the brake holds the payload")
	assert_eq(shaft.torque_nm, 0.0)
	assert_eq(shaft.travel(1.0, PAYLOAD_KG, false), 0.0)
	assert_gt(shaft.travel(STEP, PAYLOAD_KG), 0.0)
	assert_eq(shaft.brake_nm, 0.0)
	assert_false(shaft.braking)


func test_sweep_has_finite_braked_runout_and_no_reverse_or_creep() -> void:
	var shaft := Shaft.new()
	shaft.engage(true, 2.0, 0.0)
	assert_eq(shaft.travel(0.5, PAYLOAD_KG, false), 0.0, "power loss at rest")
	assert_gt(shaft.travel(0.5, PAYLOAD_KG), 0.0)
	var start := shaft.rpm
	assert_gt(shaft.travel(STEP, PAYLOAD_KG, false), 0.0)
	assert_gt(shaft.rpm, 0.0)
	assert_lt(shaft.rpm, start)
	assert_eq(shaft.torque_nm, 0.0)
	assert_gt(shaft.brake_nm, 0.0)
	assert_true(shaft.braking)
	assert_false(shaft.jammed)
	assert_gt(shaft.travel(0.5, PAYLOAD_KG, false), 0.0)
	assert_eq(shaft.rpm, 0.0)
	assert_eq(shaft.travel(2.0, PAYLOAD_KG, false), 0.0)
	assert_gt(shaft.travel(STEP, PAYLOAD_KG), 0.0)
	assert_true(shaft.powered)


func test_sweep_lost_power_travel_is_invariant_to_step_splitting() -> void:
	var samples: Array[float] = []
	for frequency: int in [1, 60, 120, 240, 480]:
		var shaft := Shaft.new()
		shaft.engage(true, 2.0, 0.5)
		shaft.travel(0.5, PAYLOAD_KG)
		var travel := 0.0
		for tick: int in frequency:
			travel += shaft.travel(1.0 / frequency, PAYLOAD_KG, false)
		samples.append(travel)
		assert_eq(shaft.rpm, 0.0)
	assert_gt(samples.min(), 0.0)
	assert_almost_eq(samples.min(), samples.max(), 1.0e-9)


func test_drive_lock_absorbs_torque_until_released_and_cannot_restore_power() -> void:
	for sweep: bool in [false, true]:
		var shaft := Shaft.new()
		shaft.engage(sweep, 2.0, 0.2)
		shaft.travel(0.5, PAYLOAD_KG)
		assert_eq(shaft.travel(STEP, PAYLOAD_KG, true, true), 0.0)
		assert_true(shaft.jammed)
		assert_true(shaft.powered)
		assert_eq(shaft.rpm, 0.0)
		assert_gt(shaft.reaction_nm, 0.0)
		assert_gt(shaft.torque_nm, 0.0)
		assert_eq(shaft.travel(1.0, PAYLOAD_KG, true, true), 0.0)
		assert_eq(shaft.travel(STEP, PAYLOAD_KG, false, true), 0.0)
		assert_eq(shaft.torque_nm, 0.0)
		assert_eq(shaft.reaction_nm, 0.0)
		assert_eq(shaft.travel(STEP, PAYLOAD_KG, false, false), 0.0)
		assert_false(shaft.jammed)
		assert_gt(shaft.travel(STEP, PAYLOAD_KG, true, false), 0.0)
		shaft.brake()
		assert_eq(shaft.travel(STEP, 0.0, true, false), 0.0)
		assert_false(shaft.running)
		assert_false(shaft.powered)
		assert_eq(shaft.brake_nm, 0.0)
