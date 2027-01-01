extends GutTest
## A standing pin that falls before the tongs reach it. The tongs close all the same, and the next
## clockwise turn of the table has to open them again (Service 4-11 steps 12 to 14).

const TABLE := NexgenCycle.TABLE
const DriveCheckpoint := preload("res://scripts/mechanics/drive_checkpoint.gd")
var hall: BowlingCenter
var rig: BowlingLane
var lane: LaneController


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	rig = hall.lane
	lane = rig.controller


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)


func _stand_only(mask: int) -> void:
	for pin: Pin in rig.deck.pins:
		if pin.state == Pin.State.DECK and pin.spot > 0 and (mask & (1 << (pin.spot - 1))) == 0:
			_lay_down(pin)


func _lay_down(pin: Pin) -> void:
	pin.global_transform = Transform3D(Basis(Vector3.RIGHT, PI * 0.5), pin.global_position + Vector3.UP * 0.07)


func _pin_on(spot: int) -> Pin:
	for pin: Pin in rig.deck.pins:
		if pin.state == Pin.State.DECK and pin.spot == spot:
			return pin
	return null


func _ready_again() -> bool:
	return rig.cycle.is_ready() or lane.displayed_code() != ""


func test_the_tongs_open_again_after_they_missed_a_pin(spots: Variant = use_parameters([[10], [1, 7, 10]])) -> void:
	var left := 0
	for spot: int in spots:
		left |= 1 << (spot - 1)
	_stand_only(left)
	rig.cycle.run_cycle(left)
	assert_true(await wait_until(rig.view.driver.is_active.bind(TABLE, &"lower_to_detect"), 10.0))
	_lay_down(_pin_on(10))
	assert_true(await wait_until(rig.view.driver.is_active.bind(TABLE, &"lower_to_set"), 20.0), "the missing pin comes from the table")
	assert_false(rig.view.stroke_probe.tongs_open(), "the tongs closed on nothing")
	# A game saved during this stroke goes on with it.
	await wait_physics_frames(24)
	var saved: Variant = JSON.parse_string(JSON.stringify(DriveCheckpoint.capture(rig.view)))
	assert_true(DriveCheckpoint.valid(saved))
	assert_false((saved.stroke.timing as Dictionary).is_empty())
	assert_true(await wait_until(_ready_again, 30.0))
	assert_eq(lane.displayed_code(), "")
	assert_true(rig.view.stroke_probe.tongs_open())
	assert_eq(lane.sensor_reading(NexgenCycle.ST), "closed")
	assert_eq(rig.deck.standing_mask(), left)
	# The next ball lifts the same pins and puts them back.
	rig.cycle.run_cycle(left)
	assert_true(await wait_until(_ready_again, 30.0))
	assert_eq(lane.displayed_code(), "")
	assert_eq(rig.cycle.last_kind, "respot")
	assert_eq(rig.deck.standing_mask(), left)
	assert_true(rig.view.stroke_probe.tongs_open())


## A dead solenoid leaves them closed on this stroke too, and the controller says so.
func test_a_dead_solenoid_still_gives_76_on_that_stroke() -> void:
	_stand_only(1 << 9)
	rig.cycle.run_cycle(1 << 9)
	assert_true(await wait_until(rig.view.driver.is_active.bind(TABLE, &"lower_to_detect"), 10.0))
	_lay_down(_pin_on(10))
	assert_true(await wait_until(rig.view.driver.is_active.bind(TABLE, &"lower_to_set"), 20.0))
	lane.sim.store.set_field(&"table.tong_solenoid", ComponentStore.FIELD_CONNECTION, "disconnected")
	assert_true(await wait_until(_ready_again, 30.0))
	assert_eq(lane.displayed_code(), "76")
