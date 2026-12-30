extends GutTest
## A saved contact may still have lateral velocity, spin and a small offset
## from the rail centre line. Test the instant of loading before Jolt steps.

var hall: BowlingCenter
var service: AcceleratorJam
var previous_mode: StringName


func before_each() -> void:
	previous_mode = Config.game_mode
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	service = hall.lane.controller.accelerator


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(previous_mode)


func _save() -> Dictionary:
	var record: Dictionary = JSON.parse_string(JSON.stringify(hall.lane.controller.to_save()))
	assert_eq(LaneController.check_save_shape(record), "")
	return record


func test_queued_ball_keeps_its_pose_and_momentum_without_a_new_launch() -> void:
	var lane := hall.lane.controller
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var original: BowlingBall = service._pending.front()
	var pose := Transform3D(Basis(Vector3.UP, 0.5), service._drum + Vector3(0.002, 0.001, -0.008))
	original.cancel_launch()
	original.global_transform = pose
	var velocity := Vector3(-0.02, 0.015, 0.2)
	var spin := Vector3(1.8, 0.4, 0.09)
	original.linear_velocity = velocity
	original.angular_velocity = spin
	var save := _save()
	assert_true(lane.load_save(save))
	assert_eq(service._pending.size(), 1)
	var restored: BowlingBall = service._pending.front()
	assert_true(restored.global_transform.is_equal_approx(pose))
	assert_eq(restored.linear_velocity, velocity)
	assert_eq(restored.angular_velocity, spin)
	assert_false(restored.freeze)
	await get_tree().physics_frame
	assert_lt(restored.global_position.distance_to(pose.origin), 0.01)


func test_loose_delivery_retains_cross_track_motion_and_does_not_repeat_the_drum() -> void:
	var feed := hall.lane.ball_return
	var ball := feed.ball
	feed.take()
	feed.put_down_by_hand()
	var point := service._drum + Vector3(0.003, 0.0, 0.07)
	ball.global_position = point
	feed._catch(feed.channels[0], 1)
	feed._at_drum = true
	var velocity := Vector3(0.03, 0.01, -0.12)
	var spin := Vector3(-1.1, 0.1, 0.23)
	ball.linear_velocity = velocity
	ball.angular_velocity = spin
	var save := _save()
	assert_true(hall.lane.controller.load_save(save))
	assert_same(feed.ball, ball)
	assert_true(feed.guides(ball))
	assert_true(feed._at_drum)
	assert_eq(ball.global_position, point)
	assert_eq(ball.linear_velocity, velocity)
	assert_eq(ball.angular_velocity, spin)
	assert_false(ball.freeze)
	assert_false(service.blocked())


func test_legacy_queue_uses_its_rail_offset_and_invalid_motion_is_rejected() -> void:
	var lane := hall.lane.controller
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var save := _save()
	var record: Dictionary = save.accelerator.pending[0]
	record.motion[0] = NAN
	assert_ne(LaneController.check_save_shape(save), "")
	record.motion = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
	assert_ne(LaneController.check_save_shape(save), "")
	record.erase("motion")
	record.erase("at")
	assert_true(lane.load_save(save))
	assert_true(service.blocked())
	var at := service._mouth + Vector3.BACK * (AcceleratorJam.POCKET_EXTENSION_M + float(record.rail_offset))
	assert_true(service._pending[0].global_position.is_equal_approx(at))
