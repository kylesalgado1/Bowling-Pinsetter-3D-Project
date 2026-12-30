extends GutTest
## Exercise the hand directly so a camera hit or an alternate interaction
## cannot bypass the accelerator door by treating a trapped ball as loose.

const MAIN := "res://scenes/bowling_center/main.tscn"

var center: BowlingCenter
var hand: HandGrab


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	hand = center.services["hand"] as HandGrab


func after_each() -> void:
	Input.action_release(&"crouch")
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _at_return(first: int) -> void:
	var player := center.services["player"] as PlayerController
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	var ladder := RearLadder.for_gap(get_tree(), first)
	assert_eq(ladder.place_at(Vector3(-0.7, ladder.base_y, -22.4), PI / 2), "")
	player.global_position = Vector3(ladder.center_x(), ladder.base_y + 0.02, -21.05)
	player.velocity = Vector3.ZERO
	player.set_look(PI, 0.0)
	Input.action_press(&"crouch")
	await wait_physics_frames(52)
	var service := center.lane.controller.service_for(first)
	assert_true(service.in_service_reach())
	assert_eq(service.service_refusal(), "")


func test_ball_in_the_throat_cannot_be_picked_up_before_it_settles(tracked: Variant = use_parameters([false, true])) -> void:
	var service := center.lane.controller.accelerator
	center.controls.set_stop_run(false)
	center.controls.set_partner_stop_run(false)
	await _at_return(1)
	var ball := BowlingBall.create(10)
	center.lane.add_child(ball)
	if tracked:
		service.track_house_ball(ball)
	ball.global_position = service._mouth
	assert_true(service._in_throat(ball))
	assert_false(service.lodged(ball))
	assert_ne(hand.grab({"collider": ball}), "", "the detector dwell must not allow a direct grab")
	assert_false(hand.is_holding())
	assert_false(ball.freeze)
	assert_eq(ball.global_position, service._mouth)


func test_pair_shutdown_exposes_a_loose_ball_at_rest_without_a_jam() -> void:
	var lane := center.lane.controller
	var service := lane.accelerator
	assert_true(lane.inject_variant("BA", "as_cable_disconnected"))
	center.controls.set_stop_run(false)
	center.controls.set_partner_stop_run(false)
	await _at_return(1)
	var ball := BowlingBall.create(10)
	center.lane.add_child(ball)
	ball.global_position = service._drum
	await wait_physics_frames(120)
	assert_same(service.door_target(), ball)
	assert_false(lane.pair.link.blocked())
	assert_eq(service.toggle_door({"position": service.door_aim(0)}), "")
	await wait_physics_frames(36)
	assert_eq(hand.grab({"collider": ball}), "")
	assert_same(hand.held, ball)
	assert_eq(hand.drag_lane(), 1)
	assert_true(lane.completed_steps().is_empty())
	assert_false(lane.pair.link.blocked())


func test_grip_follows_the_stopped_pair_and_the_reachable_channel(level: Variant = use_parameters([&"beginner", &"expert"])) -> void:
	assert_eq(center.session.set_level(level), "")
	var lane := center.lane.controller
	var feed := center.lane.ball_return
	var service := lane.service_for(3)
	assert_eq(center.controls.operate(&"controls.mechanic_stop_switch@3"), "")
	assert_eq(center.controls.operate(&"nexgen.stop_run_switch@4"), "")
	assert_true(feed.pair_stopped(3))
	assert_true(lane.pair.link.energized())
	await _at_return(3)
	# Past the first ball length from the drum but still inside the opening.
	feed.restore_waiting(3, {"delivery": false, "side": 1, "weight": 14, "progress": 0.16})
	var ball := feed._spares[3].ball
	var start := ball.global_position
	assert_true(service._in_throat(ball))
	assert_eq(service.toggle_door({"position": service.door_aim(1)}), "")
	await wait_physics_frames(36)
	assert_same(service.door_target(), ball)
	assert_eq(hand.grab({"collider": ball}), "")
	assert_eq(hand.drag_lane(), 4)
	assert_eq(center.controls.operate(&"nexgen.stop_run_switch@4"), "")
	await wait_physics_frames(2)
	assert_false(hand.is_holding())
	assert_almost_eq(ball.global_position, start, Vector3.ONE * 0.01)
	assert_true(feed.guides(ball), "an interrupted grip must not become a new jam")
	assert_false(service.blocked())
	assert_string_contains(hand.grab({"collider": ball}), "04")
	assert_eq(center.controls.operate(&"nexgen.stop_run_switch@4"), "")
	assert_eq(hand.grab({"collider": ball}), "")
	assert_same(hand.held, ball)


func test_canceled_grip_preserves_the_scored_balls_position_across_a_save() -> void:
	var lane := center.lane.controller
	var feed := center.lane.ball_return
	var service := lane.accelerator
	assert_true(lane.inject_variant("BA", "as_cable_broken"))
	center.controls.set_stop_run(false)
	center.controls.set_partner_stop_run(false)
	await _at_return(1)
	feed.restore_waiting(1, {"delivery": true, "side": 0, "weight": 14, "progress": 0.14})
	var start := feed.ball.global_position
	assert_eq(service.toggle_door({"position": service.door_aim(0)}), "")
	await wait_physics_frames(36)
	assert_eq(hand.grab({"collider": feed.ball}), "")
	hand.cancel_pull()
	assert_true(feed.guides(feed.ball))
	var save: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_eq(LaneController.check_save_shape(save), "")
	assert_true(lane.load_save(save))
	await wait_physics_frames(3)
	assert_same(service.door_target(), feed.ball)
	assert_almost_eq(feed.ball.global_position, start, Vector3.ONE * 0.002)
	assert_false(lane.pair.link.blocked())
	assert_false(service.blocked())
	assert_true(lane.completed_steps().is_empty())


func test_secondary_stopped_ball_inside_the_bend_cannot_skip_the_door() -> void:
	var feed := center.lane.ball_return
	var service := center.lane.controller.accelerator
	assert_eq(center.controls.set_main_power(false), "")
	await _at_return(1)
	assert_false(feed.pair_stopped(1), "an outage alone leaves both switches at RUN")
	assert_string_contains(service.ball_stop_reason(), "01 and 02")
	center.controls.set_mechanic_stop_switch(false)
	assert_false(feed.pair_stopped(1))
	assert_string_contains(service.ball_stop_reason(), "02")
	center.controls.set_partner_stop_run(false)
	assert_true(feed.pair_stopped(1))
	# The delivery entered first, but the second ball is closer to the door.
	# Both hits must still respect the door and the position of each ball.
	feed.restore_waiting(1, {"delivery": true, "side": 0, "weight": 14, "progress": 0.0})
	var other := BowlingBall.create(10)
	center.lane.add_child(other)
	other.global_position = feed.channels[0].door_bend(1)[2]
	feed.restore_loose(1, other, {"side": 1, "reached": PairReturn.ENTRY_POINT + 2, "outlet": feed.rack_point.z})
	assert_same(service.waiting_ball(), other)
	assert_same(service.waiting_ball(feed.ball), feed.ball)
	assert_same(service.door_target(), other)
	assert_eq(service.ball_count(), 2)
	assert_same(service.waiting_ball(other), other)
	assert_true(service._in_throat(other))
	assert_false(service.door_open())
	assert_ne(hand.grab({"collider": other}), "", "a second guide must not become a normal carry")
	assert_ne(hand.grab({"collider": feed.ball}), "", "the rear grip cannot skip the closer ball")
	assert_false(hand.is_holding())
	assert_true(feed.guides(other))
	assert_true(feed.guides(feed.ball))


func test_closed_and_moving_doors_block_direct_grabs(number: Variant = use_parameters([1, 4])) -> void:
	var lane := center.lane.controller
	var service := lane.service_for(number)
	var side: int = number - service.first
	var gate := center.lane.ball_return.channels[(number - 1) / 2]
	assert_true(lane.machine_pair(number).inject_variant(side, "BA", "ball_in_accelerator"))
	for member: int in [service.first, service.first + 1]:
		assert_eq(center.controls.operate(ComponentRegistry.mounted_id(OperatorControls.STOP_RUN, member)), "")
	await _at_return(service.first)
	var ball := service.door_target() as BowlingBall
	var hit := {"collider": ball}
	var id := ComponentRegistry.mounted_id(AcceleratorJam.DOOR, number)
	var door := {"component_id": id, "position": ComponentRegistry.world_aabb(id).get_center()}
	assert_eq(gate.active_side, -1)
	assert_ne(hand.grab(hit), "")
	assert_eq(service.toggle_door(door), "")
	assert_eq(gate.active_side, side)
	assert_ne(hand.grab(hit), "", "opening")
	await wait_physics_frames(36)
	assert_true(gate.held_open())
	assert_eq(service.toggle_door(door), "")
	assert_ne(hand.grab(hit), "", "closing")
	await wait_physics_frames(36)
	assert_eq(gate.active_side, -1)
	assert_ne(hand.grab(hit), "", "both closed again")
	assert_false(hand.is_holding())
	assert_true(service.lodged(ball))
	assert_true(service._core_blocked())
