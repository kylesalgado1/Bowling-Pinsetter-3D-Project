extends GutTest
## BA (GS-TS-47-902739-000 p.6-12: "BALL ACCELERATOR - Thermal protection activated or accelerator
## cable not connected"; cause item 2: "Accelerator (AS) cable broken or disconnected") and the
## removable ladder, on the real main scene, with the core's
## clock driven by the game clock from the physics steps (LaneController). The core decides every state:
## - the ladder (RearLadder) picked up in both hands, refused where it does not stand (into
##   the machine), laid flat off the walkway, disabled while detached and remounted on reset;
## - ball jam: both physical balls removed after stopping both lanes and moving the ladder. Restore the
##   ladder, restart the pair, verify the case and deliver again.
## - pin jam: grab after STOP. Both lanes off for 5 s and on again (AcceleratorLink).
## - item 2 (AS cable): unplugged, its plug hangs out of the socket and is plugged back by hand
##   (connect through the core); broken, the cut is shown and the core's replace repairs it.

const JamGuidance := preload("res://scripts/ui/jam_guidance.gd")
const MAIN: String = "res://scenes/bowling_center/main.tscn"
const ACCELERATOR: StringName = &"ball_accelerator.assembly"
const CABLE: StringName = &"ball_accelerator.as_cable"

var center: BowlingCenter = null


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()


func after_each() -> void:
	for action: StringName in [&"interact", &"crouch", &"move_forward", &"move_back", &"move_left"]:
		Input.action_release(action)
	center = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()


## Moving the ladder leaves a clear approach for servicing the accelerator.
func test_ladder_moved_by_hand_and_returned_by_lane_reset() -> void:
	var ladder: RearLadder = RearLadder.for_gap(get_tree(), 1)
	assert_true(ladder.is_home())
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	await _pick_up_ladder(ladder)
	await _stand_at(Vector3(-0.3, 0.0, -21.0), PI)
	await _press(&"interact")
	assert_true(_hand().is_holding(), "refused into the machine: still carried")
	assert_ne(_hand().last_refusal, "", "with the reason")
	await _move_ladder_aside(ladder)
	assert_eq(ladder.state, RearLadder.State.DETACHED)
	assert_almost_eq(ladder.placement_grip().y, ladder.base_y + RearLadder.DEPTH_M * 0.5, 0.002, "flat on the mechanic floor")
	assert_false(ladder.can_climb_from(ladder.foot_approach(), Vector3.BACK), "removed ladder cannot be climbed")
	EventBus.lane_reset.emit()
	await wait_physics_frames(3)
	assert_true(ladder.is_home(), "home after a reset")
	assert_eq(ladder.global_transform, ladder.mount_transform)


## The ladder is not lifted by a mechanic lying down (one on the ball accelerator's top would strand
## itself), nor while something rests on it (it would be left in mid-air): both refused with the
## reason, the ladder stays where it stands; with the load taken off, it is lifted.
func test_ladder_not_lifted_lying_down_or_with_a_load() -> void:
	var ladder: RearLadder = get_tree().get_first_node_in_group(RearLadder.GROUP) as RearLadder
	var player: PlayerController = _player()
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	# Lying down beside its foot.
	await _stand_at(ladder.foot_approach(), 0.0)
	Input.action_press(&"crouch")
	await wait_physics_frames(40)
	await _press(&"crawl")
	await wait_physics_frames(30)
	assert_true(player.is_prone(), "lying down (%s)" % player.crawl_refusal)
	var lying: String = ladder.carry_pick_up(player)
	assert_string_contains(lying, "lying down")
	assert_false(ladder.carried, "not lifted")
	assert_true(ladder.is_home())
	await _press(&"crawl")
	await wait_physics_frames(30)
	Input.action_release(&"crouch")
	await wait_physics_frames(60)
	assert_false(player.is_prone())
	# A wrench resting on the top rung must come off first.
	var wrench: Node3D = ComponentRegistry.prop_node(&"tool_wrench")
	assert_not_null(wrench, "the wrench prop")
	var start: Transform3D = wrench.global_transform
	var box: AABB = ServiceAisle.prop_aabb(&"tool_wrench")
	var on_top: Vector3 = ladder.top_rung() + Vector3.UP * RearLadder.RAIL_SIZE_M * 0.5
	wrench.global_position += Vector3(on_top.x - box.get_center().x, on_top.y + 0.003 - box.position.y, on_top.z - box.get_center().z)
	await wait_physics_frames(3)
	assert_eq(ladder.resting_on_it(), "tool_wrench", "the wrench rests on the rung")
	var loaded: String = ladder.carry_pick_up(player)
	assert_string_contains(loaded, "take it off first")
	assert_false(ladder.carried, "not lifted with the wrench on it")
	# Taken off: lifted.
	wrench.global_transform = start
	await wait_physics_frames(3)
	assert_eq(ladder.resting_on_it(), "", "nothing on it")
	assert_eq(ladder.carry_pick_up(player), "")
	assert_true(ladder.carried)
	ladder.carry_cancel()
	assert_true(ladder.is_home())


## A training jam and the real delivery lodged behind it. Test mouse drags through the
## mechanic's camera, individual releases onto the transport band, pair restart and return to bowling.
func test_ba_ball_in_accelerator_cleared_by_hand() -> void:
	assert_eq(center.session.set_level(&"expert"), "")
	var lane: LaneController = center.lane.controller
	var service: AcceleratorJam = lane.accelerator
	var ladder: RearLadder = RearLadder.for_gap(get_tree(), 1)
	var delivery: BowlingBall = center.lane.ball
	var hud: MechanicHud = UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud
	await _force_ba_with_clear_landing("ball_in_accelerator")
	assert_true(await wait_until(func() -> bool: return service.lodged(delivery), 10.0, "delivery blocked"), "bowler ball is lodged")
	assert_eq(lane.displayed_code(), "BA")
	assert_eq(service._pending.size(), 2)
	var house: BowlingBall = service._pending.front()
	assert_ne(house, delivery)
	assert_null(center.lane.view.stuck_object(ACCELERATOR), "no duplicate visual or debris")
	assert_false(lane.interact(ACCELERATOR, &"clear_obstruction").allowed)
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	assert_string_contains(service.pickup_refusal(house), "STOP")
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	assert_string_contains(service.pickup_refusal(house), "02")
	assert_eq(center.controls.operate(OperatorControls.PARTNER_STOP_RUN), "")
	assert_true(lane.pair.power.contactors_on)
	assert_false(lane.pair.power.locked_out)
	await wait_physics_frames(4)
	assert_string_contains(service.pickup_refusal(house), "ladder")
	await _pick_up_ladder(ladder)
	# From the foot of the ladder, turn to park it. Walk up to the exposed channel under
	# the flat passage, reach both balls from one crouched position, then walk back.
	_player().set_look(0.0, 0.0)
	await wait_physics_frames(8)
	await _press(&"interact")
	assert_eq(ladder.state, RearLadder.State.DETACHED)
	Input.action_press(&"crouch")
	await wait_physics_frames(50)
	await _walk_to_z(ladder.front_z - PlayerController.CAPSULE_RADIUS - 0.05)
	for ball: BowlingBall in [delivery, house]:
		assert_same(service.door_target(), ball, "the most recent throw comes out first")
		await _look_at(ball.global_position)
		var reach := AcceleratorJam.SERVICE_REACH_M
		assert_lte(_interaction().hit_distance(_interaction().hovered_hit), reach)
		assert_eq(_interaction().hovered_hit.get("collider"), ball)
		if ball == delivery:
			await _open_ball_door()
			assert_string_contains(_prompt(), "2 balls")
			assert_string_contains(_prompt(), "newest ball")
		else:
			assert_true(service.door_open())
			assert_false(_prompt().contains("2 balls"))
		assert_string_contains(hud.crosshair_view()["prompt"], "Hold left mouse")
		await _drag_back(ball)
		assert_false(_hand().is_holding())
		if ball == delivery:
			assert_same(service.door_target(), house)
			assert_true(service.door_open())
		assert_string_contains(service.restart_refusal(true), "door")
		assert_false(service.lodged(ball))
		assert_eq(service.blocked(), ball == delivery, "only the ball still at the drum blocks the return")
		assert_eq(service._core_blocked(), ball == delivery)
		assert_eq(MechanicUiText.ba_return_clear(lane, 1), ball == house, "clear only after the last sphere leaves")
		assert_ne(ball.collision_mask, 0)
		assert_true(center.lane.ball_return.is_in_pit(ball.global_position))
		assert_eq(str(lane.physical_field(ACCELERATOR, &"obstruction")), "ball" if ball == delivery else "none")
		await wait_physics_frames(15)
	await _look_at(ComponentRegistry.world_aabb(AcceleratorJam.DOOR).get_center())
	await _press(&"operate_machine")
	await wait_physics_frames(35)
	assert_false(service.door_open())
	assert_string_contains(service.restart_refusal(true), "ladder")
	await _walk_to_z(ladder.placement_grip().z + 0.60)
	await _look_at(ladder.placement_grip() + Vector3.BACK * (ladder.carry_span() * 0.5))
	await _press(&"interact")
	assert_true(ladder.carried)
	await _walk_to_z(ladder.foot_approach().z)
	Input.action_release(&"crouch")
	await wait_physics_frames(30)
	await _press(&"interact")
	assert_true(ladder.is_home(), _hand().last_refusal)
	assert_true(lane.pair.power.contactors_on)
	assert_eq(service.restart_refusal(), "")
	assert_true(await wait_until(func() -> bool: return not lane.pair.link.latched, 5.5, "both STOP/RUN switches clear the BA latch"))
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	await wait_physics_frames(10)
	assert_string_contains(MechanicUiText.machine_status(lane, 1), "Return clear")
	_start_lane(1)
	assert_eq(lane.machine_state(), &"running")
	assert_eq(center.controls.operate(OperatorControls.PARTNER_STOP_RUN), "")
	_start_lane(2)
	assert_eq(lane.partner_machine_state(), &"running")
	assert_eq(lane.verification_status(), &"passed")
	_player().global_position = _player().bowler_spot()
	await wait_physics_frames(10)
	assert_eq(_player().set_role(PlayerController.ROLE_BOWLER), "")
	assert_true(await wait_until(func() -> bool: return center.lane.ball_return.on_rack, 20.0, "the released ball returns from the band"))
	assert_eq(center.lane.ball, delivery)
	assert_true(is_instance_valid(house))
	assert_ne(house.global_position, delivery.global_position)
	assert_true(await wait_until(center.lane.bowler.can_throw, 25.0, "ready after restart"))
	# Keep the follow-up delivery independent of a new obstruction.
	# The reset sweep can otherwise lodge the 10 pin across the door.
	center.lane.deck.reset_all(0)
	assert_true(center.lane.bowler.throw_ball(0.7))
	assert_true(await wait_until(func() -> bool: return center.lane.ball_return.on_rack, 25.0, "next ball returns"))
	assert_false(delivery.freeze)
	assert_lt(delivery.linear_velocity.length(), BallReturn.AT_REST_SPEED_M_S)


## Feed the actual even-side delivery. Keep the measured controller clock
## still until the channel is blocked so we can inspect the pre-trip state.
func test_cold_jam_on_lane_04_uses_its_actual_ball_and_second_ladder() -> void:
	assert_eq(center.session.start(Config.MODE_SANDBOX, &"expert", 284), "")
	var lane := center.lane.controller
	var service := lane.service_for(4)
	var belt := center.lane.ball_return
	var rack := belt.ball.global_position
	lane.clock_running = false
	var profile := FaultProfiles.factory(FaultProfiles.CUSTOM)
	profile.rows["03/04"]["JAM"] = {"enabled": true, "percent": 100.0}
	lane.configure_probabilities(profile, 284)
	assert_eq(center.controls.operate(&"nexgen.stop_run_switch@3"), "")
	assert_true(belt.feed_spare(4))
	var incoming := belt._spares[3].ball
	assert_false(service.blocked())
	assert_true(await wait_until(service.blocked, 8.0, "arrival at the drum"))
	assert_eq(service._pending.size(), 1)
	assert_true(service.lodged(incoming))
	assert_same(AcceleratorJam.for_ball(center.lane, incoming), service)
	assert_false(lane.accelerator.blocked())
	assert_eq(lane.machine(3).probabilities.history.size(), 1)
	assert_eq(lane.machine(3).displayed_code(), "")
	assert_true(lane.second_pair.link.blocked())
	assert_false(lane.second_pair.link.latched)
	assert_false(lane.second_pair.link.thermal_open())
	assert_eq(belt.ball.global_position, rack)
	assert_true(belt.on_rack)
	assert_eq(lane.deliveries.size(), 0)
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	assert_eq(service.owner_number(), 4)
	assert_string_contains(service.pickup_refusal(incoming), "lane 4")
	assert_eq(center.controls.operate(&"nexgen.stop_run_switch@4"), "")
	await wait_physics_frames(4)
	assert_string_contains(service.pickup_refusal(incoming), "ladder")
	var ladder := RearLadder.for_gap(get_tree(), 3)
	await _pick_up_ladder(ladder)
	_player().set_look(0.0, 0.0)
	await wait_physics_frames(8)
	await _press(&"interact")
	assert_eq(ladder.state, RearLadder.State.DETACHED)
	Input.action_press(&"crouch")
	await wait_physics_frames(50)
	await _walk_to_z(ladder.front_z - PlayerController.CAPSULE_RADIUS - 0.05)
	await _look_at(incoming.global_position)
	assert_eq(_interaction().hovered_hit.get("collider"), incoming)
	await _open_ball_door()
	await _drag_back(incoming)
	assert_false(_hand().is_holding())
	_player().set_look(PI / 2.0, -0.15)
	await wait_physics_frames(25)
	assert_false(service.blocked())
	assert_false(lane.second_pair.link.blocked())
	await _press(&"interact")
	assert_false(_hand().is_holding(), _hand().last_refusal)
	assert_false(incoming.freeze)
	assert_false(service.blocked())
	assert_false(lane.second_pair.link.blocked())
	assert_true(lane.pair.power.main_power_on)
	assert_true(lane.second_pair.power.contactors_on)
	assert_false(lane.second_pair.power.locked_out)
	assert_eq(lane.physical_field(&"ball_accelerator.assembly@3", &"obstruction"), "none")
	assert_eq(lane.machine(3).probabilities.history.front().detected_code, "")


func test_second_pair_as_connector_uses_its_own_plug_and_waiting_delivery() -> void:
	assert_eq(center.session.start(Config.MODE_SANDBOX, &"expert", 142), "")
	var lane := center.lane.controller
	var belt := center.lane.ball_return
	var profile := FaultProfiles.factory(FaultProfiles.CUSTOM)
	profile.rows["03/04"]["BA"] = {"enabled": true, "percent": 100.0}
	lane.configure_probabilities(profile, 142)
	assert_true(belt.feed_spare(3))
	var incoming := belt._spares[3].ball
	assert_true(await wait_until(func() -> bool: return lane.machine(3).displayed_code() == "BA", 8.0, "AS disconnected"))
	assert_false(lane.service_for(3).blocked(), "no ball obstruction for an open AS circuit")
	assert_false(lane.second_pair.link.blocked())
	assert_null(lane.machine_view(1).code_visuals.unplugged_plug())
	assert_null(lane.machine_view(4).code_visuals.unplugged_plug())
	var visuals := lane.machine_view(3).code_visuals
	var plug := visuals.unplugged_plug()
	assert_not_null(plug)
	if plug == null:
		return
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	var ladder := RearLadder.for_gap(get_tree(), 3)
	await _pick_up_ladder(ladder)
	await _move_ladder_aside(ladder)
	var handle := plug.find_child("WorkHandle_connect", true, false) as Node3D
	assert_true(await _reach_from_walkway(handle.global_position, HandGrab.KIND_WORK, MachinePairAssembly.center(2)))
	await _press(&"interact")
	assert_false(_interaction().last_result.allowed)
	assert_eq(center.controls.operate(&"nexgen.stop_run_switch@3"), "")
	await _press(&"interact")
	assert_true(_interaction().last_result.validated, _interaction().last_result.reason)
	assert_null(visuals.unplugged_plug())
	assert_eq(lane.physical_field(&"ball_accelerator.as_cable@3", &"connection_status"), "connected")
	assert_true(is_instance_valid(incoming))
	assert_eq(center.controls.operate(&"nexgen.stop_run_switch@4"), "")
	await wait_seconds(5.5)
	assert_eq(center.controls.operate(&"nexgen.stop_run_switch@3"), "")
	assert_eq(center.controls.operate(&"nexgen.stop_run_switch@4"), "")
	_start_lane(3)
	_start_lane(4)
	# The original sphere coasts down the rods and brakes in the rack.
	assert_true(await wait_until(func() -> bool: return not belt.pair_moving(3), 15.0, "delivery released"))
	assert_false(incoming.freeze)
	assert_lt(incoming.linear_velocity.length(), BallReturn.AT_REST_SPEED_M_S)
	assert_true(lane.service_for(3).manages(incoming))
	assert_gt(incoming.global_position.z, belt.channels[1].track.lift[-1].z)
	assert_eq(lane.machine(3).state(), &"running")
	assert_eq(lane.machine(4).state(), &"running")
	assert_eq(lane.deliveries.size(), 0)


## An AS fault stops a guided delivery without creating a ball obstruction.
## The return tracks the rolling body until the player actually takes it.
func test_pull_back_original_spare_without_repairing_the_disconnected_as_cable() -> void:
	assert_eq(center.session.start(Config.MODE_SANDBOX, &"beginner", 142), "")
	var lane := center.lane.controller
	var belt := center.lane.ball_return
	var service := lane.service_for(4)
	var profile := FaultProfiles.factory(FaultProfiles.CUSTOM)
	profile.rows["03/04"]["BA"] = {"enabled": true, "percent": 100.0}
	lane.configure_probabilities(profile, 142)
	assert_true(belt.feed_spare(4))
	var incoming := belt._spares[3].ball
	assert_true(await wait_until(func() -> bool: return lane.machine(4).displayed_code() == "BA", 8.0))
	assert_false(service.blocked())
	await _at_rear(3)
	assert_ne(_hand().grab({"collider": incoming}), "", "a BA trip alone is not a pair shutdown")
	assert_eq(center.controls.operate(&"nexgen.stop_run_switch@3"), "")
	await _press(&"crawl")
	await wait_physics_frames(30)
	await _stand_at(Vector3(4.45, 0.0, -20.55), PI)
	await _look_at(incoming.global_position)
	assert_same(_interaction().hovered_hit.get("collider"), incoming)
	assert_string_contains(_prompt(), "Open mini door")
	await _press(&"interact")
	await wait_physics_frames(35)
	assert_string_contains(_prompt(), "04")
	assert_string_contains(_prompt(), "STOP")
	await _press(&"interact")
	assert_false(_hand().is_holding())
	assert_true(belt.guides(incoming))
	assert_eq(center.controls.operate(&"nexgen.stop_run_switch@4"), "")
	await wait_physics_frames(5)
	assert_same(service.waiting_ball(), incoming)
	assert_string_contains(_prompt(), "Hold left mouse")
	assert_eq(belt.channels[1].active_side, 1, "the spare entered from lane 04")
	assert_true(belt.guides(incoming))
	await _press(&"operate_machine")
	await wait_physics_frames(35)
	assert_false(service.door_open())
	await _open_ball_door()
	await _drag_back(incoming)
	assert_false(_hand().is_holding())
	assert_false(belt.guides(incoming))
	assert_true(belt.on_rack, "lane 01 keeps its own ball")
	_player().set_look(PI / 2.0, -0.15)
	await wait_physics_frames(32)
	assert_false(service.blocked())
	assert_false(lane.second_pair.link.blocked())
	assert_eq(lane.physical_field(&"ball_accelerator.as_cable@3", &"connection_status"), "disconnected")
	assert_true(lane.completed_steps(3).is_empty())
	await _press(&"interact")
	assert_false(incoming.freeze)
	assert_eq(service.to_save().floor.size(), 1)
	assert_false(service.to_save().has("waiting"))


func test_pull_back_scored_ball_with_broken_as_cable_leaves_the_fault_open() -> void:
	assert_eq(center.session.set_level(&"intermediate"), "")
	var lane := center.lane.controller
	var feed := center.lane.ball_return
	var delivery := feed.ball
	await _force_ba_with_clear_landing("as_cable_broken")
	assert_true(await wait_until(func() -> bool: return feed.stopped_transit(1) != null, 12.0))
	await _at_rear()
	assert_false(feed.pair_stopped(1))
	assert_false(lane.accelerator.blocked())
	await _look_at(lane.accelerator.door_aim(0))
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	assert_true(feed.channels[0].held_open())
	assert_ne(_hand().grab({"collider": delivery}), "")
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	await _left_button(true)
	assert_false(_hand().is_holding(), "one lane at STOP cannot release the delivery")
	await _left_button(false)
	assert_true(feed.guides(delivery))
	assert_eq(center.controls.operate(OperatorControls.PARTNER_STOP_RUN), "")
	await wait_seconds(5.5)
	assert_false(lane.pair.link.latched, "both STOP switches have reset the latch")
	assert_string_contains(_prompt(), "Hold left mouse")
	assert_true(feed.guides(delivery))
	await _drag_back(delivery)
	assert_true(feed.is_in_pit(delivery.global_position))
	assert_false(feed.guides(delivery))
	assert_true(feed.placed_by_hand)
	assert_false(lane.pair.link.blocked())
	assert_eq(lane.physical_field(CABLE, &"electrical_condition"), "open_circuit")
	assert_true(lane.is_case_open())
	assert_true(lane.completed_steps().is_empty())


func test_pull_back_lodged_ball_needs_both_lanes_stopped_even_with_the_door_open() -> void:
	var lane := center.lane.controller
	var service := lane.accelerator
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var ball := service.door_target() as BowlingBall
	await _at_rear()
	await _look_at(service.door_aim(0))
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	assert_true(center.lane.ball_return.channels[0].held_open())
	for stopped in 2:
		if stopped == 1:
			assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
			await wait_physics_frames(3)
		assert_string_contains(_prompt(), "STOP")
		assert_string_contains(_prompt(), "02")
		assert_eq(_prompt().contains("01"), stopped == 0)
		assert_false(_prompt().contains("Hold left mouse"))
		await _left_button(true)
		assert_false(_hand().is_holding(), "%d lanes stopped" % stopped)
		await _left_button(false)
		assert_ne(_hand().grab({"collider": ball}), "", "%d lanes stopped" % stopped)
		assert_true(service.lodged(ball))
		assert_true(service._core_blocked())
	assert_eq(center.controls.operate(OperatorControls.PARTNER_STOP_RUN), "")
	await wait_physics_frames(5)
	assert_string_contains(_prompt(), "Hold left mouse")
	await _drag_back(ball)
	assert_true(center.lane.ball_return.is_in_pit(ball.global_position))
	assert_false(service.lodged(ball))
	assert_false(service._core_blocked())


func test_shutdown_at_an_as_fault_allows_a_scored_ball_through_the_door() -> void:
	assert_eq(center.session.set_level(&"expert"), "")
	var lane := center.lane.controller
	var belt := center.lane.ball_return
	await _force_ba_with_clear_landing("as_cable_disconnected")
	assert_true(await wait_until(func() -> bool: return belt.stopped_transit(1) != null, 12.0))
	center.controls.set_stop_run(false)
	await _at_rear()
	await _look_at(ComponentRegistry.world_aabb(AcceleratorJam.DOOR).get_center())
	await _press(&"operate_machine")
	assert_false(lane.accelerator.door_open())
	assert_string_contains(_interaction().last_blocked_reason, "02")
	assert_eq(center.controls.operate(&"controls.mechanic_stop_switch@2"), "")
	assert_true(lane.pair.power.contactors_on)
	assert_false(lane.pair.power.locked_out)
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	assert_true(belt.channels[0].held_open(), _interaction().last_blocked_reason)
	assert_true(belt.guides(belt.ball))
	await _drag_back(belt.ball)
	assert_false(_hand().is_holding())
	assert_false(belt.is_travelling())
	_player().set_look(PI / 2.0, -0.15)
	await wait_physics_frames(32)
	assert_true(belt.placed_by_hand)
	assert_false(lane.pair.link.blocked())
	assert_true(lane.is_case_open())
	assert_true(lane.completed_steps().is_empty())


func test_shutdown_opens_either_empty_door_and_still_interlocks_restart(level: Variant = use_parameters([&"beginner", &"expert"])) -> void:
	assert_eq(center.session.set_level(level), "")
	var belt := center.lane.ball_return
	var service := center.lane.controller.accelerator
	await _at_rear()
	center.controls.set_mechanic_stop_switch(false)
	assert_eq(center.controls.operate(&"controls.mechanic_stop_switch@2"), "")
	for number: int in [2, 1]:
		var door := ComponentRegistry.world_aabb(ComponentRegistry.mounted_id(AcceleratorJam.DOOR, number)).get_center()
		await _look_at(door)
		assert_string_contains(_prompt().to_lower(), "open")
		await _press(&"operate_machine")
		await wait_physics_frames(36)
		assert_true(belt.channels[0].held_open(), _interaction().last_blocked_reason)
		assert_eq(belt.channels[0].active_side, number - 1)
		assert_eq(belt.channels[1].active_side, -1)
		assert_string_contains(service.restart_refusal(true), "door")
		assert_string_contains(_prompt().to_lower(), "close")
		await _press(&"interact")
		await wait_physics_frames(36)
		assert_eq(belt.channels[0].active_side, -1)
		if level == &"expert":
			assert_string_contains(service.restart_refusal(), "ladder", "closing an empty door leaves the ladder to refit")
		else:
			assert_eq(service.restart_refusal(), "")
	if level == &"expert":
		center.controls.set_mechanic_stop_switch(true)
		assert_true(center.lane.controller.pair.power.contactors_on)
		assert_string_contains(center.lane.controller.set_blocker(1), "ladder")
		assert_false(center.lane.controller.request_restart(1))
	assert_true(belt.on_rack)
	assert_ne(_hand().grab({"collider": belt.ball}), "")


func test_opening_a_door_to_reach_a_pin_stops_perpendicular(number: Variant = use_parameters([1, 4])) -> void:
	var lane := center.lane.controller
	var service := lane.service_for(number)
	var pair := service._channel
	var side: int = number - service.first
	lane.block_return(number, "pin", false)
	_stop_return_pair(service.first)
	await _at_rear(service.first)
	assert_not_null(service.jammed_pin())
	var door := pair.doors[side]
	var closed := door.global_basis
	await _look_at(service.door_aim(side))
	await _press(&"operate_machine")
	for frame in 36:
		await get_tree().physics_frame
		assert_gte(closed.z.dot(door.global_basis.z), -0.0001, "the panel never swings past perpendicular")
	assert_true(pair.held_open(side))
	assert_almost_eq(closed.z.dot(door.global_basis.z), 0.0, 0.0001)
	assert_almost_eq(door.global_basis.z.dot(closed.x), 1.0, 0.0001, "the door opens inward")


func test_aimed_ba_doors_switch_sides_and_choose_the_exit(number: Variant = use_parameters([1, 4])) -> void:
	var lane := center.lane.controller
	var service := lane.service_for(number)
	var channel := service._channel
	var side: int = number - service.first
	var opposite: int = service.first + 1 - side
	assert_true(lane.machine_pair(number).inject_variant(side, "BA", "ball_in_accelerator"))
	var ball := service.door_target() as BowlingBall
	_stop_return_pair(service.first)
	await _at_rear(service.first)
	var near := ComponentRegistry.world_aabb(ComponentRegistry.mounted_id(AcceleratorJam.DOOR, number)).get_center()
	var other := ComponentRegistry.world_aabb(ComponentRegistry.mounted_id(AcceleratorJam.DOOR, opposite)).get_center()
	var rests := [channel.doors[0].transform, channel.doors[1].transform]
	var hud := UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud
	await _look_at(other)
	assert_string_contains(_prompt(), "Lane %02d" % opposite)
	assert_eq(hud.crosshair_view().get("door_lane", 0), opposite)
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	assert_eq(channel.active_side, 1 - side)
	assert_true(channel.doors[side].transform.is_equal_approx(rests[side]))
	await _look_at(near)
	assert_string_contains(_prompt(), "Open mini door")
	assert_string_contains(_prompt(), "Lane %02d" % number)
	assert_eq(hud.crosshair_view().get("door_lane", 0), number)
	await _press(&"interact")
	await wait_physics_frames(60)
	assert_false(_hand().is_holding(), "opening a second door must not grab the ball")
	assert_true(channel.doors[1 - side].transform.is_equal_approx(rests[1 - side]))
	assert_true(channel.held_open(side))
	assert_eq(channel.active_side, side)
	await _look_at(other)
	assert_string_contains(_prompt(), "Lane %02d" % opposite)
	await _open_ball_door()
	assert_true(channel.doors[side].transform.is_equal_approx(rests[side]))
	assert_true(channel.held_open(1 - side))
	await _press(&"interact")
	assert_eq(_hand().drag_lane(), opposite, "aiming at an open doorway selects that exit")
	assert_false(hud.crosshair_view().has("door_lane"), "hide the aiming cues while pulling")
	await _drag_back(ball)
	assert_almost_eq(ball.global_position.x, MachinePairAssembly.center(opposite - 1), 0.07)
	assert_true(channel.doors[side].transform.is_equal_approx(rests[side]))
	assert_false(channel.doors[1 - side].transform.is_equal_approx(rests[1 - side]))
	assert_true(service.door_open())
	assert_string_contains(service.restart_refusal(), "door")
	await _look_at(other)
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	assert_false(service.door_open())
	assert_eq(service.restart_refusal(), "")
	# The pending BA still allows inspecting either opening after the
	# last ball has left the channel, before the player chooses to reset.
	assert_true(lane.is_case_open(number))
	await _look_at(service.door_aim(side))
	assert_string_contains(_prompt(), "Open mini door")
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	assert_true(channel.held_open(side))
	assert_false(channel.held_open(1 - side))


func test_aimed_ba_door_can_be_picked_from_either_edge_of_the_opening() -> void:
	var lane := center.lane.controller
	var service := lane.accelerator
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	_stop_return_pair()
	await _at_rear()
	var eye := _player().eye.global_position
	for side in 2:
		var gate := service._channel.doors[side]
		var at := Vector3(gate.global_position.x, -0.1865, service._channel.door_entry(side).z)
		for offset: Vector3 in [Vector3(0.085, 0.0, 0.0), Vector3(-0.085, 0.0, 0.0), Vector3(0, 0, 0.35)]:
			var from: Vector3 = eye + offset
			var hit := _interaction().pick(from, at - from)
			assert_same(AcceleratorJam.target(hit), service, str(offset, " ", hit.get("component_id")))
			assert_eq(service.aimed_side(hit), side, str(offset))
		await _look_at(at)
		await _press(&"operate_machine")
		await wait_physics_frames(36)
		assert_true(service.door_open(side))
		await _look_at(at)
		assert_string_contains(_prompt(), "Lane %02d" % (1 + side))
		await _press(&"operate_machine")
		await wait_physics_frames(36)
		assert_false(service.door_open(side))


func test_aimed_ba_door_does_not_change_a_grip_during_inspection() -> void:
	var lane := center.lane.controller
	var service := lane.accelerator
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var ball := service.door_target() as BowlingBall
	_stop_return_pair()
	await _at_rear()
	for side in 2:
		await _look_at(service.door_aim(side))
		await _press(&"operate_machine")
		await wait_physics_frames(36)
	await _press(&"interact")
	assert_eq(_hand().drag_lane(), 2)
	await _look_at(service.door_aim(0))
	await _press(&"operate_machine")
	assert_eq(_hand().drag_lane(), 2)
	assert_false(service.door_open(0))
	await _look_at(service.door_aim(1))
	await _press(&"close_up")
	await wait_physics_frames(62)
	assert_not_null(_player().inspection)
	assert_eq(service.inspection_lane(), 2)
	assert_same(_hand().held, ball)
	await _drag_back(ball)
	assert_almost_eq(ball.global_position.x, MachinePairAssembly.center(1), 0.08)


func test_aimed_ba_door_keeps_prop_on_its_own_side() -> void:
	var lane := center.lane.controller
	var service := lane.accelerator
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	_stop_return_pair()
	await _at_rear()
	var one := ComponentRegistry.world_aabb(AcceleratorJam.DOOR).get_center()
	var two := ComponentRegistry.world_aabb(&"ball_return.ball_door@2").get_center()
	await _look_at(one)
	await _open_ball_door()
	_hand().take_pin(center.lane.deck.pins.back())
	TestPhysicsWorld.stage_grip(_hand(), _hand().hold_transform())
	await _press(&"interact")
	assert_true(service.door_propped(0))
	await _look_at(two)
	await _press(&"operate_machine")
	assert_string_contains(_interaction().last_blocked_reason, "pin")
	await wait_physics_frames(36)
	assert_false(service.door_open(1))
	assert_true(service.door_propped(0))
	assert_true(service.door_open(0))
	_player().global_position = _player().bowler_spot()
	await wait_physics_frames(40)
	assert_true(service.door_open(0))
	assert_false(service.door_open(1))
	assert_eq(service.to_save().prop.side, 0)


func test_aimed_ba_door_overrides_an_interrupted_other_entrance() -> void:
	var feed := center.lane.ball_return
	var channel := feed.channels[1]
	assert_true(feed.feed_spare(4))
	var spare := feed._spares[3].ball
	# The ball leans on the panel and presses the button. Both lanes stop while the bolt
	# still holds. Once the bolt lets go, the ball is in the doorway within 0.1 s.
	assert_true(await wait_until(func() -> bool:
		return channel.key_pressed(1, spare) and channel.lock_demand(1) \
				and spare.linear_velocity.length() < BallReturn.AT_REST_SPEED_M_S, 5.0))
	assert_eq(center.controls.operate(&"nexgen.stop_run_switch@4"), "")
	assert_eq(center.controls.operate(&"nexgen.stop_run_switch@3"), "")
	await _at_rear(3)
	# Its spin still rolls it a few centimetres along the panel.
	assert_true(await wait_until(func() -> bool:
		return spare.linear_velocity.length() < 0.001 and spare.angular_velocity.length() < 0.01, 4.0))
	assert_true(channel.waits_outside(spare.global_position))
	var at := spare.global_position
	await _look_at(ComponentRegistry.world_aabb(&"ball_return.ball_door@3").get_center())
	await _press(&"operate_machine")
	await wait_physics_frames(40)
	assert_eq(channel.active_side, 0, "the ball waiting on lane 04 cannot force its door")
	assert_true(channel.held_open())
	assert_false(spare.freeze)
	assert_lt(spare.global_position.distance_to(at), 0.002, "opening the opposite door leaves the ball on its own lip")
	await _look_at(ComponentRegistry.world_aabb(&"ball_return.ball_door@4").get_center())
	await _press(&"operate_machine")
	await wait_physics_frames(60)
	assert_eq(channel.active_side, 1)
	assert_true(channel.held_open())
	await _drag_back(spare)
	assert_false(feed.guides(spare))


func test_cleared_ba_pin_leaves_the_coasting_delivery_grippable_at_its_door(number: Variant = use_parameters([1, 4])) -> void:
	var lane := center.lane.controller
	var feed := center.lane.ball_return
	var service := lane.service_for(number)
	var side := int(number) - service.first
	var ball := feed.ball
	if number == 1:
		_aim_for_clear_landing()
		assert_true(center.lane.bowler.throw_ball(0.7))
		assert_true(await wait_until(feed.is_travelling, 8.0))
	else:
		assert_true(feed.feed_spare(number))
		ball = feed._spares[service.first].ball
	assert_true(lane.machine_pair(number).inject_variant(side, "BA", "pin_in_accelerator"))
	_stop_return_pair(service.first)
	await _at_rear(service.first)
	assert_true(await wait_until(func() -> bool:
		return not feed.transport_moving(service.first) and ball.linear_velocity.length() < BallReturn.AT_REST_SPEED_M_S, 4.0))
	var channel := feed.channels[service.first / 2]
	assert_false(ball.freeze)
	assert_true(BallReturn._supported(ball))
	# The same waiting place as in test_loose_return.
	assert_gt((ball.global_position.x - channel.axis_x) * (-1.0 if side == 0 else 1.0), 0.0, "on its own side")
	assert_between(channel.door_gap(ball.global_position), -0.002, 0.003, "the ball leans on the closed panel")
	assert_between(ball.global_position.z - channel.door_entry(side).z, -0.045, 0.070, "at the panel")
	assert_true(channel.key_pressed(side, ball), "the waiting ball presses the button")
	assert_lt(ball.linear_velocity.length(), BallReturn.AT_REST_SPEED_M_S)
	await _look_at(ball.global_position)
	assert_ne(_interaction().hovered_hit.get("collider"), ball, "the closed door keeps the pit lip in the way")
	var gate := ComponentRegistry.world_aabb(ComponentRegistry.mounted_id(AcceleratorJam.DOOR, number)).get_center()
	await _look_at(gate)
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	await _look_at(service.stuck_pin().global_position)
	await _press(&"interact")
	assert_true(_hand().holding_pin())
	await _look_at(gate)
	await _press(&"interact")
	assert_true(service.door_propped())
	assert_same(service.door_target(), ball)
	await _look_at(ball.global_position)
	assert_same(_interaction().hovered_hit.get("collider"), ball, _prompt())
	var eye := _player().eye.global_position
	var aim := ball.global_position - eye
	assert_ne(_interaction().pick(eye - aim, aim).get("collider"), ball, "the same aim from outside service reach")
	if number == 1:
		# Also grip the same entrance ball from the deepest inspection
		# position, without steering the camera away from its auto aim.
		await _press(&"close_up")
		await wait_physics_frames(65)
		Input.action_press(&"move_forward")
		await wait_physics_frames(60)
		Input.action_release(&"move_forward")
		assert_gt(_player().eye.global_position.z, service.inspection_rim().z + 0.25)
		assert_same(AcceleratorJam.target(_interaction().hovered_hit), service, _prompt())
	await _drag_back(ball)
	assert_false(feed.guides(ball))
	assert_true(feed.is_in_pit(ball.global_position))
	assert_true(service.door_propped())


## Once the hand lets go, the pin slides down on the floor of the passage. Which wall it rolls to is
## chance, and it keeps the panel open from either one.
func test_a_propping_pin_holds_the_door_from_either_wall(speed: Variant = use_parameters([-2.0, 2.0])) -> void:
	var service := center.lane.controller.accelerator
	assert_true(center.lane.controller.inject_variant("BA", "ball_in_accelerator"))
	_stop_return_pair()
	await _at_rear()
	await _look_at(ComponentRegistry.world_aabb(AcceleratorJam.DOOR).get_center())
	await _open_ball_door()
	var pin := center.lane.deck.pins.back() as Pin
	_hand().take_pin(pin)
	TestPhysicsWorld.stage_grip(_hand(), _hand().hold_transform())
	await wait_physics_frames(3)
	await _press(&"interact")
	assert_true(service.door_propped())
	assert_true(await wait_until(func() -> bool:
		return service._seated and pin.linear_velocity.length() < 0.02, 6.0, "the pin lies still in the passage"))
	assert_true(service.door_propped())
	pin.linear_velocity.x = float(speed)
	var farthest := 0.0
	for tick: int in 180:
		await get_tree().physics_frame
		farthest = maxf(farthest, (AcceleratorJam.pin_center(pin).x - service._mouth.x) * signf(speed))
	assert_gt(farthest, 0.06, "it got to that side of the passage")
	assert_lt(pin.linear_velocity.length(), 0.05)
	assert_true(service.door_propped())
	assert_true(service.door_open())
	pin.global_position += Vector3(0.0, 0.05, -0.35)
	await wait_physics_frames(2)
	assert_false(service.door_propped(), "a pin outside the passage holds nothing")


func test_shutdown_at_the_ball_door_allows_retrieval_before_the_drum() -> void:
	var lane := center.lane.controller
	var belt := center.lane.ball_return
	var channel := belt.channels[1]
	assert_true(belt.feed_spare(4))
	var incoming := belt._spares[3].ball
	assert_true(await wait_until(func() -> bool: return channel.active_side == 1, 5.0))
	assert_eq(center.controls.operate(&"nexgen.stop_run_switch@4"), "")
	await _at_rear(3)
	assert_ne(_hand().grab({"collider": incoming}), "", "lane 03 is still running")
	assert_true(belt.guides(incoming))
	assert_eq(center.controls.operate(&"controls.mechanic_stop_switch@3"), "")
	var at := incoming.global_position
	await _look_at(ComponentRegistry.world_aabb(&"ball_return.ball_door@4").get_center())
	await _press(&"operate_machine")
	await wait_physics_frames(34)
	assert_true(channel.held_open(), _interaction().last_blocked_reason)
	assert_eq(channel.active_side, 1)
	assert_true(belt.guides(incoming))
	assert_false(incoming.freeze)
	assert_lt(incoming.global_position.distance_to(at), 0.002, "the manual swing leaves the stopped sphere in place")
	await _press(&"interact")
	assert_same(_hand().held, incoming, _interaction().last_blocked_reason)
	assert_eq(_hand().drag_lane(), 4)
	await _drag_back(incoming)
	assert_false(belt.guides(incoming))
	assert_true(channel.held_open())
	assert_true(lane.pair.link.energized())
	assert_false(lane.second_pair.link.blocked())


## A spare on the opposite band must neither lock the interrupted hinge
## nor be pulled through the wrong lane's entrance.
func test_shutdown_with_two_feeds_keeps_the_ball_at_its_own_door() -> void:
	var belt := center.lane.ball_return
	var channel := belt.channels[1]
	assert_true(belt.feed_spare(4))
	var even := belt._spares[3].ball
	var odd := BowlingBall.create(10)
	center.lane.add_child(odd)
	odd.launch(Vector3(MachinePairAssembly.center(2), -0.08, channel.head_z - 1.23), Vector3.ZERO, Vector3.ZERO)
	assert_true(await wait_until(func() -> bool: return channel.active_side == 0, 3.0))
	assert_eq(center.controls.operate(&"nexgen.stop_run_switch@3"), "")
	assert_eq(center.controls.operate(&"nexgen.stop_run_switch@4"), "")
	await _at_rear(3)
	await _look_at(ComponentRegistry.world_aabb(&"ball_return.ball_door@3").get_center())
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	assert_true(channel.held_open(), _interaction().last_blocked_reason)
	await _press(&"interact")
	assert_same(_hand().held, odd)
	assert_eq(_hand().drag_lane(), 3)
	await _drag_back(odd)
	assert_false(belt.guides(odd))
	assert_true(belt.guides(even))
	_player().set_look(PI / 2.0, -0.15)
	await wait_physics_frames(32)
	assert_null(center.lane.controller.service_for(3).door_target(), "the even ball stays behind its own door")


## The second real ball may knock the first one out of the detector.
## A retry can clear the trip, but cannot move either body.
func test_ba_detects_real_bodies_and_retrips_if_still_blocked() -> void:
	var lane: LaneController = center.lane.controller
	var service: AcceleratorJam = lane.accelerator
	var free: Array[BowlingBall] = []
	for weight: int in [6, 16]:
		var ball: BowlingBall = BowlingBall.create(weight)
		center.lane.add_child(ball)
		ball.global_position = service.next_position()
		free.append(ball)
		await wait_seconds(1.0)
		assert_true(service.lodged(ball), "detected %s at %s" % [weight, ball.global_position])
		assert_eq(lane.displayed_code(), "", "a physical blockage alone is not BA")
		assert_true(lane.pair.link.blocked())
		for body: BowlingBall in free:
			assert_eq(service.lodged(body), service._in_throat(body), "only the balls still inside count")
	lane.advance_clock(4.0)
	assert_eq(lane.displayed_code(), "BA")
	assert_eq(lane.partner_displayed_code(), "BA")
	assert_eq(center.controls.operate(OperatorControls.RESET), "")
	assert_eq(center.controls.operate(OperatorControls.PARTNER_RESET), "")
	assert_eq(str(lane.physical_field(ACCELERATOR, &"obstruction")), "ball")
	assert_eq(lane.machine_state(), &"running")
	assert_eq(lane.pair.displayed_codes(), PackedStringArray(["", ""]))
	assert_true(center.lane.ball_return.on_rack)
	assert_false(lane.interact(ACCELERATOR, &"clear_obstruction").allowed)
	lane.advance_clock(4.0)
	assert_eq(lane.pair.displayed_codes(), PackedStringArray(["BA", "BA"]))
	for body: BowlingBall in free:
		assert_eq(service.lodged(body), service._in_throat(body))
	assert_eq(service._house, free)


func test_training_ball_cannot_be_knocked_over_the_closed_rear_lip() -> void:
	assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 43, "BA", true, 1), "")
	var lane := center.lane.controller
	lane.clock_running = false
	var service := lane.accelerator
	var ball := service._pending.front() as BowlingBall
	# This rebound starts in the open rear pocket. The new default drum
	# position is under a cover which intercepts the upward impulse.
	ball.launch(service._mouth, Vector3.ZERO, Vector3.ZERO)
	await wait_physics_frames(60)
	assert_true(service.blocked())
	lane.advance_clock(4.0)
	assert_eq(lane.displayed_code(), "BA")
	ball.apply_central_impulse(Vector3(0.0, 2.8, -2.4) * ball.mass)
	for frame in 80:
		await get_tree().physics_frame
		assert_true(service.lodged(ball))
		assert_gte(ball.global_position.z, service._mouth.z - 0.02)
	assert_eq(service._house, [ball])
	assert_true(lane.pair.link.blocked())
	assert_false(service.door_open())


func test_expert_ball_knocked_clear_without_a_hand_removes_only_the_obstruction() -> void:
	assert_eq(center.session.set_level(&"expert"), "")
	var lane := center.lane.controller
	var service := lane.accelerator
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var ball := service._pending.front() as BowlingBall
	ball.launch(Vector3(-0.5, -0.31, -21.3), Vector3.ZERO, Vector3.ZERO)
	await wait_physics_frames(5)
	assert_false(service.blocked())
	assert_false(service._core_blocked(), "a displaced ball no longer obstructs even a live pair")
	assert_true(lane.pair.power.main_power_on)
	assert_eq(lane.displayed_code(), "BA", "clearing the detector does not reset protection")
	assert_ne(lane.machine_state(), &"running")
	assert_false(lane.can_retry_ba(1))


func test_expert_ba_ball_returning_after_the_reset_restores_the_load() -> void:
	assert_eq(center.session.set_level(&"expert"), "")
	var lane := center.lane.controller
	lane.clock_running = false
	var service := lane.service_for(4)
	lane.block_return(4, "ball")
	lane.advance_clock(4.0)
	assert_eq(lane.second_pair.displayed_codes(), PackedStringArray(["", "BA"]))
	var ball := service._pending.front() as BowlingBall
	var seat := ball.global_position
	var clear := Vector3(seat.x - 0.5, -0.31, -21.3)
	for side: int in [3, 4]:
		assert_eq(center.controls.operate(ComponentRegistry.mounted_id(OperatorControls.MECHANIC_STOP, side)), "")
	ball.launch(clear, Vector3.ZERO, Vector3.ZERO)
	await wait_physics_frames(8)
	assert_true(MechanicUiText.ba_return_clear(lane, 4))
	assert_string_contains(MechanicUiText.machine_status(lane, 4), "Nexgen STOP 04")
	assert_eq(center.controls.operate(&"nexgen.stop_run_switch@4"), "")
	lane.advance_clock(5.0)
	assert_false(lane.second_pair.link.latched)
	var repair := lane.machine(4).last_interaction
	ball.launch(seat, Vector3.ZERO, Vector3.ZERO)
	assert_true(await wait_until(func() -> bool: return service.lodged(ball), 2.0, "ball settles and completes detector dwell"))
	assert_eq(service._pending, [ball])
	assert_true(lane.second_pair.link.blocked())
	assert_false(MechanicUiText.ba_return_clear(lane, 4))
	assert_eq(MechanicUiText.retry_code(lane, 4), "BA")
	ball.launch(clear, Vector3.ZERO, Vector3.ZERO)
	await wait_physics_frames(8)
	assert_false(lane.second_pair.link.blocked())
	assert_true(MechanicUiText.ba_return_clear(lane, 4))
	assert_eq(lane.machine(4).last_interaction, repair, "the same ball cannot award a second repair")


func test_guided_delivery_in_the_detector_does_not_replace_the_removed_jam() -> void:
	var lane := center.lane.controller
	var belt := center.lane.ball_return
	var service := lane.accelerator
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var jam := service._pending.front() as BowlingBall
	# Pause the transfer just before the belt hands this second ball off.
	belt.set_physics_process(false)
	belt.restore_waiting(1, {"delivery": true, "side": 0, "weight": 14, "progress": 0.0})
	belt.ball.global_position = service.next_position()
	await wait_physics_frames(4)
	assert_true(belt.guides(belt.ball))
	assert_true(service.overlaps_body(belt.ball), "the waiting ball is still on its guide inside the detector")
	jam.launch(Vector3(-0.5, -0.31, -21.3), Vector3.ZERO, Vector3.ZERO)
	await wait_physics_frames(5)
	assert_false(service.blocked())
	assert_false(service._core_blocked())
	assert_eq(service.restart_refusal(), "")
	assert_true(belt.guides(belt.ball))


func test_ba_save_restores_lodged_delivery_and_parked_house_ball() -> void:
	assert_eq(center.session.set_level(&"expert"), "")
	var lane: LaneController = center.lane.controller
	var service: AcceleratorJam = lane.accelerator
	assert_true(lane.pair.inject_variant(LaneController.PARTNER, "BA", "ball_in_accelerator"))
	assert_eq(lane.accelerator_owner(), LaneController.PARTNER)
	var house: BowlingBall = service._pending.front()
	# The rear pull takes the closest ball. Park the house ball nearest
	# the opening, with the delivery behind it at the drum.
	house.launch(service._mouth, Vector3.ZERO, Vector3.ZERO)
	service.lodge(center.lane.ball)
	var ladder: RearLadder = RearLadder.for_gap(get_tree(), 1)
	assert_string_contains(service.pickup_refusal(house), "lane 2")
	assert_eq(center.controls.operate(OperatorControls.PARTNER_STOP_RUN), "")
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	assert_eq(center.controls.set_main_power(false), "")
	assert_eq(center.controls.set_lockout(true), "")
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	await _pick_up_ladder(ladder)
	await _move_ladder_aside(ladder)
	assert_true(await _reach_from_walkway(house.global_position, HandGrab.KIND_BALL))
	await _open_ball_door()
	await _drag_back(house)
	assert_lt(house.global_position.z, service._mouth.z - BowlingBall.DIAMETER_M, "the rear ball clears the pocket toward the walkway")
	assert_false(_hand().is_holding())
	assert_true(service.blocked())
	_player().set_look(-PI / 2.0, -0.15)
	await wait_physics_frames(26)
	await _press(&"interact")
	assert_false(_hand().is_holding())
	await wait_physics_frames(90)
	var pos: Vector3 = house.global_position
	var saved: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_eq(LaneController.check_save_shape(saved), "")
	var bad: Dictionary = saved.duplicate(true)
	bad["accelerator"]["pending"].append(bad["accelerator"]["pending"][0])
	assert_ne(LaneController.check_save_shape(bad), "", "reject duplicate bowler body")
	lane.start_lane(11, Config.MODE_FREE_BOWLING)
	assert_true(lane.load_save(saved))
	await wait_physics_frames(5)
	assert_eq(service._pending.size(), 1)
	assert_eq(service._pending[0], center.lane.ball)
	assert_false(center.lane.ball_return.on_rack)
	assert_eq(service._house.size(), 1)
	assert_lt(pos.distance_to(service._house[0].global_position), 0.01)
	assert_ne(center.controls.set_main_power(true), "")


## A ball can roll back in while power is locked off. The physical
## reading must follow it without creating a second repair step.
func test_ball_rolls_back_in_before_restart() -> void:
	assert_eq(center.session.set_level(&"expert"), "")
	var lane: LaneController = center.lane.controller
	var service: AcceleratorJam = lane.accelerator
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var ball: BowlingBall = service._pending.front()
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	assert_eq(center.controls.set_main_power(false), "")
	assert_eq(center.controls.set_lockout(true), "")
	var rest: Vector3 = Vector3(-0.5, -0.31, -21.3)
	ball.launch(rest, Vector3.ZERO, Vector3.ZERO)
	await wait_physics_frames(8)
	service.placed(ball)
	assert_false(service.blocked())
	assert_false(service._core_blocked())
	assert_eq(service.restart_refusal(), "")
	var repair: InteractionResult = lane.sim.last_interaction
	ball.launch(service.next_position(), Vector3.ZERO, Vector3.ZERO)
	await wait_physics_frames(6)
	assert_string_contains(service.restart_refusal(), "balls", "cannot beat the sensor dwell time")
	assert_false(MechanicUiText.ba_return_clear(lane, 1), "the HUD agrees with the live detector during dwell")
	assert_string_contains(center.controls.set_main_power(true), "locked off")
	await wait_seconds(1.0)
	assert_true(service.lodged(ball))
	assert_eq(service._house.size(), 1)
	assert_true(lane.pair.link.blocked(), "the rolled-back ball must also load the motor on restart")
	assert_false(MechanicUiText.ba_return_clear(lane, 1))
	assert_string_contains(service.restart_refusal(), "balls")
	assert_string_contains(center.controls.set_main_power(true), "locked off")
	assert_false(lane.pair.power.main_power_on)
	ball.launch(rest, Vector3.ZERO, Vector3.ZERO)
	await wait_physics_frames(8)
	service.placed(ball)
	assert_false(lane.pair.link.blocked())
	assert_true(MechanicUiText.ba_return_clear(lane, 1))
	assert_eq(lane.sim.last_interaction, repair, "same repair step, no second validation")
	assert_eq(center.controls.set_lockout(false), "")
	assert_eq(center.controls.set_main_power(true), "")


func test_removed_house_ball_drops_on_the_lane_and_can_be_grabbed_and_tossed_again() -> void:
	assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 47, "BA", true, 2), "")
	var lane := center.lane.controller
	var service := lane.accelerator
	lane.clock_running = false
	lane.advance_clock(4.0)
	assert_eq(lane.pair.displayed_codes(), PackedStringArray(["", "BA"]))
	assert_eq(service.owner_number(), 2)
	var ball := service._pending.front() as BowlingBall
	_stop_return_pair()
	await _at_rear()
	await _look_at(ball.global_position)
	await _open_ball_door()
	await _drag_back(ball)
	assert_eq(_hand().grab({"collider": ball}), "", "a separate pickup is possible only outside the door")
	assert_same(_hand().held, ball)
	var rear := ball.global_position
	await _stand_at(Vector3(0, 0, -10), 0.0)
	assert_lt(ball.global_position.distance_to(rear), 1.0, "moving the player 11 m cannot teleport the ball")
	# Start the independent lane drop with that same body in the hand.
	TestPhysicsWorld.stage_grip(_hand(), _hand().hold_transform())
	await wait_physics_frames(20)
	assert_false(service.blocked(), "the obstruction follows the ball out of the channel")
	assert_false(lane.pair.link.blocked())
	assert_false(ball.freeze)
	assert_ne(ball.collision_mask & PhysicsLayers.BALL, 0)
	assert_ne(ball.collision_mask & PhysicsLayers.WORLD, 0)
	var release := ball.global_position
	await _press(&"interact")
	assert_false(_hand().is_holding(), _hand().last_refusal)
	assert_false(service.blocked())
	assert_false(lane.pair.link.blocked())
	assert_true(lane.is_isolated(1), "removal cannot restart the other lane")
	assert_lt(ball.global_position.distance_to(release), 0.05)
	await wait_physics_frames(100)
	assert_almost_eq(ball.global_position.y, BowlingBall.RADIUS_M, 0.01)
	assert_eq(service._house, [ball])
	assert_true(center.lane.ball_return.on_rack, "the scored ball remains on the rack")
	assert_eq(_hand().grab({"collider": ball}), "")
	assert_same(_hand().held, ball)
	# An off-centre guard clears the aim ray but obstructs the ball.
	var wall := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.12, 1.0, 0.01)
	shape.shape = box
	wall.add_child(shape)
	center.add_child(wall)
	wall.global_position = _player().eye.global_position + Vector3(0.135, 0, -0.36)
	assert_true(await wait_until(func() -> bool:
		return ball.global_position.y > 0.55 and ball.linear_velocity.length() < 0.03,
			2.0, "lift and settle the ball before tossing"))
	assert_gt(ball.global_position.z, wall.global_position.z, "the sphere stays on the player's side")
	var contacts: Array[Node] = []
	ball.max_contacts_reported = 5
	ball.contact_monitor = true
	ball.body_entered.connect(func(body: Node) -> void: contacts.append(body))
	await _press(&"toss")
	await wait_physics_frames(10)
	assert_false(_hand().is_holding())
	assert_has(contacts, wall, "the same ball strikes the guard")
	assert_true(center.lane.ball_return.on_rack)


func test_return_stays_blocked_until_the_released_ball_clears_and_can_jam_again() -> void:
	var lane := center.lane.controller
	var service := lane.accelerator
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var ball := service._pending.front() as BowlingBall
	var mouth := ball.global_position
	ball.launch(mouth, Vector3.ZERO, Vector3.ZERO)
	service.placed(ball)
	assert_true(service.blocked())
	assert_true(service._core_blocked())
	assert_string_contains(service.restart_refusal(), "balls")
	ball.launch(Vector3(-0.5, -0.31, -21.3), Vector3.ZERO, Vector3.ZERO)
	await wait_physics_frames(8)
	assert_false(service.blocked())
	assert_false(service._core_blocked())
	ball.launch(mouth, Vector3.ZERO, Vector3.ZERO)
	await wait_seconds(1.0)
	assert_true(service.lodged(ball), "the same ball rolling back in must block restart again")
	assert_string_contains(service.restart_refusal(), "balls")
	assert_eq(service._house, [ball])


func test_practice_restarts_with_the_same_physical_ball_and_retrips_only_if_it_is_present(rollback: Variant = use_parameters([false, true])) -> void:
	var lane := center.lane.controller
	var service := lane.service_for(4)
	lane.clock_running = false
	lane.block_return(4, "ball")
	lane.advance_clock(4.0)
	assert_eq(lane.second_pair.displayed_codes(), PackedStringArray(["", "BA"]))
	var ball := service._pending.front() as BowlingBall
	var mouth := ball.global_position
	var clear := Vector3(mouth.x - 0.5, -0.31, -21.3)
	if rollback:
		ball.global_position = clear
		await wait_physics_frames(3)
		assert_false(service.blocked(), "moving a lodged body out releases it without a scripted drop")
		assert_false(service._core_blocked())
		ball.launch(mouth, Vector3.ZERO, Vector3.ZERO)
		await wait_seconds(1.0)
		assert_true(service.lodged(ball))
		assert_true(service._core_blocked(), "a ball rolled back into the repaired channel")
	assert_eq(center.controls.operate(&"nexgen.reset_button@4"), "")
	assert_eq(lane.machine_state(4), &"running")
	assert_eq(service._pending, [ball])
	assert_eq(service._house, [ball])
	lane.advance_clock(3.999)
	assert_eq(lane.displayed_code(4), "")
	lane.advance_clock(0.001)
	assert_eq(lane.second_pair.displayed_codes(), PackedStringArray(["", "BA"]))
	assert_eq(service._pending, [ball])
	ball.global_position = clear
	await wait_physics_frames(4)
	assert_false(service.blocked())
	assert_eq(center.controls.operate(&"nexgen.reset_button@4"), "")
	lane.advance_clock(5.0)
	assert_eq(lane.machine_state(4), &"running")
	assert_eq(lane.second_pair.displayed_codes(), PackedStringArray(["", ""]))


func test_switching_to_bowler_recovers_a_regrabbed_delivery_without_moving_the_house_ball() -> void:
	var lane := center.lane.controller
	var service := lane.accelerator
	var belt := center.lane.ball_return
	var mask := belt.ball.collision_mask
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var house := service._pending.front() as BowlingBall
	service.lodge(belt.ball)
	_stop_return_pair()
	await _at_rear()
	await _look_at(belt.ball.global_position)
	await _open_ball_door()
	await _drag_back(belt.ball)
	_player().set_look(PI / 2.0, -0.15)
	await wait_physics_frames(30)
	await _press(&"interact")
	assert_true(belt.placed_by_hand)
	assert_false(service.lodged(belt.ball))
	# Contact between the balls may push the house ball out of the throat.
	# The role change must leave it in the room, wherever it rolled.
	assert_eq(service._house, [house])
	assert_eq(_hand().grab({"collider": belt.ball}), "")
	await wait_physics_frames(10)
	var previous := house.global_position
	_player().global_position = _player().bowler_spot()
	assert_eq(_player().set_role(PlayerController.ROLE_BOWLER), "")
	await wait_physics_frames(4)
	assert_false(_hand().is_holding())
	assert_true(belt.on_rack)
	assert_true(belt.ball.freeze)
	assert_true(belt.ball.global_position.is_equal_approx(belt.rack_point))
	assert_eq(belt.ball.collision_mask, mask)
	assert_eq(service._house, [house])
	assert_lt(house.global_position.distance_to(previous), 0.04)
	assert_false(service.lodged(belt.ball))


## Item 2, the AS cable unplugged: its plug hangs out; plugged back by hand.
func test_ba_as_cable_plugged_back_by_hand() -> void:
	assert_eq(center.session.set_level(&"expert"), "")
	var lane: LaneController = center.lane.controller
	var visuals: MachineCodeVisuals = center.lane.view.code_visuals
	var interaction: InteractionSystem = _interaction()
	var ladder: RearLadder = get_tree().get_first_node_in_group(RearLadder.GROUP) as RearLadder
	await _force_on_ball("BA", "as_cable_disconnected")
	assert_true(await wait_until(func() -> bool: return lane.displayed_code() == "BA", 10.0, "BA"), "BA displayed")
	var plug: Node3D = visuals.unplugged_plug()
	assert_not_null(plug, "the unplugged plug hangs out of its socket")
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	await _pick_up_ladder(ladder)
	await _move_ladder_aside(ladder)
	var handle: Node3D = plug.find_child("WorkHandle_connect", true, false) as Node3D
	assert_true(await _reach_from_walkway(handle.global_position, HandGrab.KIND_WORK), "the plug under the dot within reach (%s)" % interaction.hovered_hit.get("collider"))
	await _press(&"interact")
	assert_false(interaction.last_result.allowed, "refused while running")
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	await _press(&"interact")
	assert_true(interaction.last_result.allowed and interaction.last_result.validated, interaction.last_result.reason)
	assert_eq(str(lane.physical_field(CABLE, &"connection_status")), "connected")
	await wait_physics_frames(2)
	assert_null(visuals.unplugged_plug(), "plugged in")
	await _both_lanes_off_5_s_then_on()
	assert_eq(lane.verification_status(), &"passed")
	assert_eq(lane.machine_state(), &"running")


## Item 2, the AS cable broken: the cut is shown; inspect, then the core's replace repairs it.
func test_ba_as_cable_broken_shown_and_replaced() -> void:
	var lane: LaneController = center.lane.controller
	var visuals: MachineCodeVisuals = center.lane.view.code_visuals
	await _force_on_ball("BA", "as_cable_broken")
	assert_true(await wait_until(func() -> bool: return lane.displayed_code() == "BA", 10.0, "BA"), "BA displayed")
	assert_not_null(visuals.cable_break(), "the cut in the cable is shown")
	assert_null(visuals.unplugged_plug(), "not unplugged")
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	assert_true(_perform(CABLE, &"inspect").allowed)
	var replaced: InteractionResult = _perform(CABLE, &"replace")
	assert_true(replaced.allowed and replaced.validated, replaced.reason)
	await wait_physics_frames(2)
	assert_null(visuals.cable_break(), "a whole cable")


func test_ba_pin_in_accelerator_cleared_by_hand_after_the_blocked_delivery() -> void:
	assert_eq(center.session.set_level(&"expert"), "")
	var lane: LaneController = center.lane.controller
	var view: PinsetterView = center.lane.view
	var interaction: InteractionSystem = _interaction()
	var ball_return: BallReturn = center.lane.ball_return
	await _force_ba_with_clear_landing("pin_in_accelerator")
	var stuck: Node3D = view.stuck_object(ACCELERATOR)
	var caught := lane.accelerator._wedged
	assert_not_null(caught)
	assert_false(caught.freeze)
	assert_ne(caught.collision_mask & PhysicsLayers.BALL, 0)
	assert_not_null(stuck)
	assert_eq(str(stuck.get_meta(StuckObject.META_KIND, "")), "pin")
	var box: AABB = ComponentRegistry.world_aabb(ACCELERATOR)
	var at: Vector3 = _center_of(stuck)
	assert_lt(at.distance_to(at.clamp(box.position, box.end)), 0.05, "in the accelerator")
	assert_true(await wait_until(func() -> bool: return ball_return.is_travelling() and ball_return.accelerator_failed(), 10.0, "ball held"), "the bowler's ball waits at the failed accelerator")
	await wait_seconds(1.0)
	assert_false(ball_return.on_rack, "it does not come back while the accelerator is off")
	await _at_rear()
	await _look_at(ball_return.ball.global_position)
	await _press(&"interact")
	assert_string_contains(interaction.last_blocked_reason, "STOP")
	assert_eq(interaction.last_result.component_id, ACCELERATOR)
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	assert_eq(center.controls.operate(OperatorControls.PARTNER_STOP_RUN), "")
	await _open_ball_door()
	assert_same(lane.accelerator.door_target(), ball_return.ball)
	await _drag_back(ball_return.ball)
	assert_same(lane.accelerator.door_target(), stuck)
	assert_false(MechanicUiText.ba_return_clear(lane, 1))
	await _look_at(at)
	await _press(&"interact")
	assert_true(interaction.last_result.allowed and interaction.last_result.validated, interaction.last_result.reason)
	assert_eq(_hand().held_kind, HandGrab.KIND_LOOSE)
	assert_false(_hand().held is BowlingBall, "not the bowler's ball")
	assert_same(_hand().held, caught)
	assert_false(caught.freeze)
	assert_null(view.stuck_object(ACCELERATOR))
	assert_true(MechanicUiText.ba_return_clear(lane, 1))
	_player().set_look(PI / 2.0, -0.5)
	var rim := lane.accelerator.inspection_rim().z
	assert_true(await wait_until(func() -> bool: return _hand().held.global_position.z < rim - Pin.HEIGHT_M * 0.5,
			3.0, "both ends of the pin are out before letting go"))
	await _press(&"interact")
	assert_false(_hand().is_holding(), "put down (%s)" % _hand().last_refusal)
	await _look_at(lane.accelerator.door_aim(0))
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	assert_false(lane.accelerator.door_open())
	Input.action_release(&"crouch")
	RearLadder.for_gap(get_tree(), 1).go_home()
	await _both_lanes_off_5_s_then_on()
	assert_eq(lane.verification_status(), &"passed")
	assert_eq(lane.machine_state(), &"running")
	assert_true(await wait_until(func() -> bool: return ball_return.on_rack, 20.0, "ball back"), "the bowler's ball comes back to the rack")


## Kyle, 2026-12-25: the same delivery at the expert level. Only the ball comes
## out at first. The pair runs without BA until the pin is pulled later.
func test_ba_pin_in_accelerator_left_in_by_an_expert_until_a_later_stop() -> void:
	assert_eq(center.session.set_level(&"expert"), "")
	var lane: LaneController = center.lane.controller
	var view: PinsetterView = center.lane.view
	var interaction: InteractionSystem = _interaction()
	var ball_return: BallReturn = center.lane.ball_return
	await _force_ba_with_clear_landing("pin_in_accelerator")
	var stuck: Node3D = view.stuck_object(ACCELERATOR)
	var caught := lane.accelerator._wedged
	assert_not_null(caught)
	assert_false(caught.freeze)
	assert_ne(caught.collision_mask & PhysicsLayers.BALL, 0)
	assert_not_null(stuck)
	assert_eq(str(stuck.get_meta(StuckObject.META_KIND, "")), "pin")
	var box: AABB = ComponentRegistry.world_aabb(ACCELERATOR)
	var at: Vector3 = _center_of(stuck)
	assert_lt(at.distance_to(at.clamp(box.position, box.end)), 0.05, "in the accelerator")
	assert_true(await wait_until(func() -> bool: return ball_return.is_travelling() and ball_return.accelerator_failed(), 10.0, "ball held"), "the bowler's ball waits at the failed accelerator")
	await wait_seconds(1.0)
	assert_false(ball_return.on_rack, "it does not come back while the accelerator is off")
	await _at_rear()
	await _look_at(ball_return.ball.global_position)
	await _press(&"interact")
	assert_string_contains(interaction.last_blocked_reason, "STOP")
	assert_eq(interaction.last_result.component_id, ACCELERATOR)
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	assert_eq(center.controls.operate(OperatorControls.PARTNER_STOP_RUN), "")
	await _open_ball_door()
	await _drag_back(ball_return.ball)
	assert_same(lane.accelerator.door_target(), stuck)
	# The ball is set down far from the return, or it would jam on the pin again.
	ball_return.ball.freeze = true
	ball_return.ball.global_position = Vector3(3.0, 1.0, -21.0)
	await wait_physics_frames(65)
	await _look_at(lane.accelerator.door_aim(0))
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	assert_false(lane.accelerator.door_open())
	Input.action_release(&"crouch")
	RearLadder.for_gap(get_tree(), 1).go_home()
	await _both_lanes_off_5_s_then_on()
	for number: int in [1, 2]:
		assert_eq(lane.verification_status(number), &"pending", "lane %d" % number)
		assert_eq(lane.displayed_code(number), "", "lane %d" % number)
		assert_eq(MechanicUiText.machine_status(lane, number), "Running · BA repair not verified", "an expert has to find the pin")
	assert_eq(lane.machine_state(), &"running")
	await wait_seconds(8.0)
	assert_same(lane.accelerator.wedged_pin(), caught)
	assert_eq(lane.displayed_code(), "")
	assert_eq(lane.machine_state(), &"running")
	# Later stop: the pin is still there to be pulled by hand.
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	assert_eq(center.controls.operate(OperatorControls.PARTNER_STOP_RUN), "")
	await _at_rear()
	await _look_at(lane.accelerator.door_aim(0))
	await _press(&"interact")
	await wait_physics_frames(36)
	assert_true(lane.accelerator.door_open(), interaction.last_blocked_reason)
	await _look_at(_center_of(stuck))
	await _press(&"interact")
	assert_same(_hand().held, caught, interaction.last_blocked_reason)
	_player().set_look(PI / 2.0, -0.5)
	var rim := lane.accelerator.inspection_rim().z
	assert_true(await wait_until(func() -> bool: return _hand().held.global_position.z < rim - Pin.HEIGHT_M * 0.5, 3.0, "pin out"))
	await _press(&"interact")
	assert_false(_hand().is_holding(), _hand().last_refusal)
	await _look_at(lane.accelerator.door_aim(0))
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	assert_false(lane.accelerator.door_open())
	Input.action_release(&"crouch")
	RearLadder.for_gap(get_tree(), 1).go_home()
	await _both_lanes_off_5_s_then_on()
	for number: int in [1, 2]:
		assert_eq(lane.verification_status(number), &"passed", "lane %d" % number)


## The same repair with the pin drawn out by the mouse: the core validates the
## same step, and the pair passes the same verification.
func test_ba_pin_dragged_out_with_the_mouse_completes_the_repair() -> void:
	assert_eq(center.session.set_level(&"expert"), "")
	var lane := center.lane.controller
	var service := lane.accelerator
	var ball_return := center.lane.ball_return
	await _force_ba_with_clear_landing("pin_in_accelerator")
	var pin := service.wedged_pin()
	assert_not_null(pin)
	assert_true(await wait_until(func() -> bool: return ball_return.is_travelling() and ball_return.accelerator_failed(), 10.0))
	await wait_seconds(1.0)
	await _at_rear()
	_stop_return_pair()
	await _look_at(ball_return.ball.global_position)
	await _open_ball_door()
	await _look_at(service.stuck_pin().global_position)
	await _drag_back(ball_return.ball)
	assert_same(service.door_target(), service.stuck_pin())
	await _look_at(service.stuck_pin().global_position)
	assert_string_contains(_prompt(), "drag down")
	await _left_button(true)
	assert_same(_hand().held, pin, _interaction().last_blocked_reason)
	assert_true(_hand().dragging_pin())
	_push_motion(Vector2.DOWN * 900)
	assert_true(await wait_until(func() -> bool: return service.jammed_pin() == null, 4.0, "drawn through the opening"))
	assert_true(_interaction().last_result.allowed and _interaction().last_result.validated, _interaction().last_result.reason)
	assert_same(_hand().held, pin, "still on the mouse once it is clear")
	await wait_physics_frames(90)
	await _left_button(false)
	assert_false(_hand().is_holding())
	assert_true(MechanicUiText.ba_return_clear(lane, 1))
	await _look_at(service.door_aim(0))
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	assert_false(service.door_open())
	Input.action_release(&"crouch")
	RearLadder.for_gap(get_tree(), 1).go_home()
	await _both_lanes_off_5_s_then_on()
	assert_eq(lane.verification_status(), &"passed")
	assert_eq(lane.machine_state(), &"running")
	assert_true(await wait_until(func() -> bool: return ball_return.on_rack, 20.0, "ball back"))


# --- Helpers ---------------------------------------------------------------------------------------

func _start_lane(number: int) -> void:
	var lane := center.lane.controller
	assert_ne(lane.machine_state(number), &"running")
	assert_true(lane.machine_view(number).driver.paused)
	assert_eq(center.controls.operate(ComponentRegistry.mounted_id(OperatorControls.SET_PINS, number)), "")
	assert_eq(lane.machine_state(number), &"running")


## The BA clear on a GS-X pair (Kyle, field_experience; AcceleratorLink.OFF_CLEAR_MS): the playable
## lane is already at STOP for the repair; the partner lane (lane 2, one shared accelerator) goes to
## STOP too, then both stay off 5 seconds before switching to RUN and pressing SET.
func _both_lanes_off_5_s_then_on() -> void:
	var lane: LaneController = center.lane.controller
	assert_true(bool(lane.lane_view(LaneController.PLAYABLE)["stop_run_at_stop"]), "lane 1 at STOP")
	if not lane.lane_view(LaneController.PARTNER)["stop_run_at_stop"]:
		assert_eq(center.controls.operate(OperatorControls.PARTNER_STOP_RUN), "")
	assert_true(bool(lane.lane_view(LaneController.PARTNER)["stop_run_at_stop"]), "lane 2 at STOP")
	await wait_seconds(5.5)
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	assert_eq(center.controls.operate(OperatorControls.PARTNER_STOP_RUN), "")
	_start_lane(1)
	_start_lane(2)
	assert_eq(lane.lane_view(LaneController.PARTNER)["machine_state"], &"running", "lane 2 runs again")

## A pocket hit can strand deadwood across the transport band. Keep
## the exit clear when testing a single obstruction or an AS fault.
func _aim_for_clear_landing() -> void:
	center.lane.bowler.set_stance(-0.45, 4.4)
	center.lane.bowler.set_aim(-4.0)


func _force_ba_with_clear_landing(variant: String) -> void:
	_aim_for_clear_landing()
	await _force_on_ball("BA", variant)
	if variant == "pin_in_accelerator":
		var lane := center.lane.controller
		assert_false(lane.pair.link.blocked(), "an inbound delivery has not reached the pin yet")
		assert_true(await wait_until(func() -> bool: return lane.pair.link.blocked(), 12.0))
		assert_lt(absf(lane.accelerator.pin_clearance(center.lane.ball.global_position)), 0.002)
		assert_eq(lane.displayed_code(), "")
		assert_true(await wait_until(func() -> bool: return lane.displayed_code() == "BA", 5.0))


func _force_on_ball(code: String, variant: String) -> void:
	var lane: LaneController = center.lane.controller
	assert_true(lane.force_variant(code, variant), "%s %s forced: %s" % [code, variant, lane.sim.faults.last_error])
	assert_true(center.lane.bowler.throw_ball(0.7), "a ball thrown")
	assert_true(await wait_until(func() -> bool: return lane.sim.faults.active_codes().has(code), 20.0, "applied"), "%s %s applied on the ball" % [code, variant])


## From the walkway, aim at the centre rung and take the ladder with E.
func _pick_up_ladder(ladder: RearLadder) -> void:
	assert_true(ladder.is_home(), "picked up from its home place")
	await _stand_at(ladder.foot_approach(), PI)
	await _look_at(ladder.placement_grip())
	assert_eq(HandGrab.kind_of(_interaction().hovered_hit), HandGrab.KIND_CARRY, "the ladder under the dot (%s)" % _interaction().hovered_hit.get("collider"))
	await _press(&"interact")
	assert_eq(_hand().held_kind, HandGrab.KIND_CARRY, "the ladder in both hands (%s / %s)" % [_hand().last_refusal, _interaction().last_blocked_reason])
	assert_true(ladder.carried)


## Carried to the walkway's left, facing away from the machine: set down on the mechanic floor.
func _move_ladder_aside(ladder: RearLadder) -> void:
	await _stand_at(Vector3(-0.6, 0.0, -21.1), 0.0)
	await wait_physics_frames(3)
	await _press(&"interact")
	assert_false(_hand().is_holding(), "the ladder set down (%s)" % _hand().last_refusal)
	assert_false(ladder.carried)


## Walk along the aisle normal using the real capsule, including braking distance.
func _walk_to_z(target: float) -> void:
	var player: PlayerController = _player()
	var direction: float = signf(target - player.global_position.z)
	player.set_look(PI if direction > 0.0 else 0.0, 0.0)
	Input.action_press(&"move_forward")
	for frame: int in 120:
		await wait_physics_frames(1)
		if direction * (target - player.global_position.z) <= 0.0:
			break
	Input.action_release(&"move_forward")
	await wait_physics_frames(12)
	assert_almost_eq(player.global_position.z, target, 0.13, "walked to the service position")
	assert_true(player.is_on_floor())


## Crouched at walkway spots behind the accelerator until `target` is under the dot as `kind`
## within arm's reach. Returns true when found.
func _reach_from_walkway(target: Vector3, kind: StringName, offset_x: float = 0.0) -> bool:
	var interaction: InteractionSystem = _interaction()
	for spot: Vector2 in [Vector2(0.95, -20.7), Vector2(0.95, -20.85), Vector2(0.75, -20.7), Vector2(1.1, -20.7), Vector2(0.95, -21.0)]:
		await _stand_at(Vector3(spot.x + offset_x, 0.0, spot.y), 0.0)
		Input.action_press(&"crouch")
		await wait_physics_frames(50)
		for nudge: Vector3 in [Vector3.ZERO, Vector3(0.05, 0.0, 0.0), Vector3(-0.05, 0.0, 0.0), Vector3(0.0, 0.05, 0.0), Vector3(0.0, 0.0, 0.05), Vector3(0.0, 0.0, -0.05)]:
			await _look_at(target + nudge)
			if HandGrab.kind_of(interaction.hovered_hit) == kind and interaction.hit_distance(interaction.hovered_hit) <= InteractionSystem.reach_for(interaction.hovered_hit):
				return true
		Input.action_release(&"crouch")
		await wait_physics_frames(20)
	return false


func _perform(id: StringName, kind: StringName) -> InteractionResult:
	assert_true(_interaction().select(id), "selected %s" % id)
	return _interaction().perform(kind)


## Feet on the floor under (x, z) (the highest floor below 1.0 m), facing yaw.
func _stand_at(at: Vector3, yaw: float) -> void:
	var player: PlayerController = _player()
	var from: Vector3 = Vector3(at.x, 1.0, at.z)
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 3.0, PhysicsLayers.WORLD | PhysicsLayers.TABLE)
	query.exclude = [player.get_rid()]
	var floor_hit: Dictionary = center.get_world_3d().direct_space_state.intersect_ray(query)
	var feet: Vector3 = (floor_hit["position"] as Vector3) if not floor_hit.is_empty() else at
	player.global_position = feet + Vector3.UP * 0.02
	player.velocity = Vector3.ZERO
	player.set_look(yaw, 0.0)
	await wait_physics_frames(15)


func _player() -> PlayerController:
	return center.services["player"] as PlayerController


func _interaction() -> InteractionSystem:
	return center.services["interaction"] as InteractionSystem


func _hand() -> HandGrab:
	return center.services["hand"] as HandGrab


func _center_of(stuck: Node3D) -> Vector3:
	return stuck.global_transform * StuckObject.center_of(stuck)


func _look_at(target: Vector3) -> void:
	var player: PlayerController = _player()
	var to: Vector3 = target - player.eye.global_position
	player.set_look(atan2(-to.x, -to.z), atan2(to.y, Vector2(to.x, to.z).length()))
	await wait_physics_frames(3)
	await wait_process_frames(2)


func _press(action: StringName) -> void:
	var event: InputEventAction = InputEventAction.new()
	event.action = action
	event.pressed = true
	Input.parse_input_event(event)
	await wait_process_frames(2)
	var up: InputEventAction = InputEventAction.new()
	up.action = action
	up.pressed = false
	Input.parse_input_event(up)
	await wait_process_frames(2)


func _stop_return_pair(first: int = 1) -> void:
	for number: int in [first, first + 1]:
		assert_eq(center.controls.operate(ComponentRegistry.mounted_id(OperatorControls.STOP_RUN, number)), "")
	assert_true(center.lane.ball_return.pair_stopped(first))


## Far enough back to see into the channel without the upper rail hiding
## the drum. Both the pin and the waiting delivery exceed ordinary reach.
func _at_rear(first: int = 1) -> void:
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	var ladder := RearLadder.for_gap(get_tree(), first)
	await _pick_up_ladder(ladder)
	await _move_ladder_aside(ladder)
	await _stand_at(Vector3(ladder.center_x(), 0.0, -21.05), PI)
	Input.action_press(&"crouch")
	await wait_physics_frames(52)


func _prompt() -> String:
	return (UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud).crosshair_view().prompt


func _jam_text() -> String:
	var hud := UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud
	var hint := hud.get_node("MachineStatus").find_child("JamNextAction", true, false) as Label
	return hint.text if hint.is_visible_in_tree() else ""


func test_both_stop_switches_allow_grip_without_main_power_cut_in_practice(level: Variant = use_parameters([&"beginner", &"intermediate"])) -> void:
	assert_eq(center.session.set_level(level), "")
	var lane := center.lane.controller
	var service := lane.accelerator
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var ball: BowlingBall = service._pending.front()
	var per_action := 1 if level == &"intermediate" else 0
	assert_string_contains(service.pickup_refusal(ball), "ladder")
	assert_string_contains(service.toggle_door({"position": ball.global_position}), "ladder")
	assert_false(service.door_open())
	await _at_rear()
	var door := ComponentRegistry.world_aabb(&"ball_return.ball_door").get_center()
	await _look_at(door)
	assert_string_contains(_prompt().to_lower(), "open")
	assert_eq(lane.safety_skips(), 0, "aiming and refused actions never count")
	await _press(&"operate_machine")
	assert_true(service.door_open(), _interaction().last_blocked_reason)
	assert_string_contains(service.action_refusal(AcceleratorJam.Action.PULL_BALL), "moving")
	await wait_physics_frames(35)
	await _look_at(ball.global_position)
	assert_string_contains(_prompt(), "STOP")
	_stop_return_pair()
	await wait_physics_frames(3)
	assert_string_contains(_prompt().to_lower(), "drag")
	assert_eq(lane.safety_skips(), per_action, "one warning for the opened door")
	await _drag_back(ball)
	assert_eq(_hand().grab({"collider": ball}), "", "a separate pickup is possible only outside the door")
	assert_same(_hand().held, ball, _interaction().last_blocked_reason)
	_player().set_look(PI / 2.0, -0.15)
	await wait_physics_frames(30)
	assert_eq(lane.safety_skips(), per_action, "retrieving the ball at STOP needs no warning")
	assert_false(service.blocked(), "the ball left the detector through the open door")
	assert_false(service._core_blocked())
	assert_string_contains(service.restart_refusal(true), "door")
	await _press(&"toss")
	assert_false(_hand().is_holding(), _hand().last_refusal)
	assert_false(ball.freeze)
	assert_gt(ball.linear_velocity.dot(-_player().eye.global_basis.z), 1.5, "the held ball was tossed forward")
	assert_false(service.blocked())
	assert_eq(lane.physical_field(ACCELERATOR, &"obstruction"), "none")
	assert_string_contains(service.restart_refusal(), "door")
	await _look_at(door)
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	assert_false(service.door_open())
	assert_eq(service.restart_refusal(), "")
	assert_true(lane.pair.power.main_power_on)
	assert_true(lane.pair.power.contactors_on)
	assert_false(lane.pair.power.locked_out)
	assert_true(lane.machine(1).safety.stop_run_at_stop)
	assert_true(lane.machine(2).safety.stop_run_at_stop)


func test_beginner_can_reach_a_stalled_pin_without_operating_the_switches() -> void:
	var lane := center.lane.controller
	var service := lane.accelerator
	assert_true(lane.inject_variant("BA", "pin_in_accelerator"))
	await _at_rear()
	await _look_at(service.stuck_pin().global_position)
	assert_gt(_interaction().hit_distance(_interaction().hovered_hit), InteractionSystem.HAND_REACH_M)
	await _press(&"interact")
	assert_true(_hand().holding_pin(), _interaction().last_blocked_reason)
	assert_null(service.stuck_pin())
	assert_eq(lane.physical_field(ACCELERATOR, &"obstruction"), "none")
	assert_true(lane.pair.power.main_power_on)
	assert_false(lane.machine(1).safety.stop_run_at_stop)
	assert_eq(lane.safety_skips(), 0)


func test_live_pair_preserves_the_propped_door_in_a_save() -> void:
	var lane := center.lane.controller
	var service := lane.service_for(4)
	assert_true(lane.second_pair.inject_variant(1, "BA", "ball_in_accelerator"))
	await _at_rear(3)
	await _look_at(ComponentRegistry.world_aabb(&"ball_return.ball_door@4").get_center())
	await _press(&"operate_machine")
	await wait_physics_frames(35)
	_hand().take_pin(lane.machine_view(4).deck.pins.back() as Pin)
	TestPhysicsWorld.stage_grip(_hand(), _hand().hold_transform())
	await _press(&"interact")
	await wait_physics_frames(4)
	assert_true(service.door_propped(), _interaction().last_blocked_reason)
	assert_true(lane.second_pair.power.contactors_on)
	var save: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_eq(LaneController.check_save_shape(save), "")
	assert_true(lane.load_save(save))
	await wait_physics_frames(35)
	assert_true(service.door_propped())
	assert_true(service.door_open())
	assert_string_contains(service.restart_refusal().to_lower(), "pin")
	assert_false(lane.accelerator.door_open())


## The stock exercise seats the pin farther along the rails. For the
## reverse order, put the same pin on the rear side of the stopped ball,
## still touching its surface, with the sole facing the delivery.
func _seat_pin_in_front(service: AcceleratorJam, ball: BowlingBall, drop := 0.089, slope := 0.207) -> void:
	var pin := service.jammed_pin()
	# Stage the pin on the other side of the ball, sole against the cover.
	var body := service._wedged
	var pitch := asin(slope)
	var reach := (Pin.HEIGHT_M * 0.5 + BowlingBall.RADIUS_M - drop * sin(pitch)) / cos(pitch)
	var at := ball.global_position - Vector3(0.0, drop, reach)
	body.global_transform = Transform3D(Basis(Vector3.RIGHT, -PI * 0.5 - pitch), at)
	body.linear_velocity = Vector3.ZERO
	body.angular_velocity = Vector3.ZERO
	body.sleeping = false
	service._follow_wedge()
	assert_lt(pin.global_position.z, ball.global_position.z)
	assert_lt(absf(service.pin_clearance(ball.global_position)), 0.002)
	assert_same(service.door_target(), pin)


func test_pull_ball_behind_pin_at_rear_door() -> void:
	assert_eq(center.session.set_level(&"expert"), "")
	var lane := center.lane.controller
	var belt := center.lane.ball_return
	var channel := belt.channels[0]
	var delivery := belt.ball
	await _force_ba_with_clear_landing("pin_in_accelerator")
	assert_true(await wait_until(func() -> bool: return not belt.waiting_delivery(1).is_empty(), 15.0))
	_seat_pin_in_front(lane.accelerator, delivery)
	await _at_rear()
	var pin := center.lane.view.stuck_object(ACCELERATOR)
	var door := ComponentRegistry.world_aabb(&"ball_return.ball_door").get_center()
	var closed := channel.doors[0].transform
	await _look_at(door)
	assert_eq(_interaction().hovered_id, &"ball_return.ball_door")
	await _press(&"interact")
	assert_string_contains(_interaction().last_blocked_reason, "STOP")
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	await _press(&"interact")
	assert_string_contains(_interaction().last_blocked_reason, "02")
	assert_true(channel.doors[0].transform.is_equal_approx(closed))
	assert_eq(center.controls.operate(OperatorControls.PARTNER_STOP_RUN), "")
	assert_eq(center.session.set_level(&"beginner"), "", "show the live step guidance after STOP")
	await _look_at(delivery.global_position)
	assert_eq(_interaction().hovered_hit.get("collider"), delivery)
	assert_gt(_interaction().hit_distance(_interaction().hovered_hit), 1.5)
	assert_string_contains(_prompt().to_lower(), "door")
	await _press(&"interact")
	await wait_physics_frames(36)
	assert_false(channel.doors[0].transform.is_equal_approx(closed))
	assert_true(belt.is_travelling(), "opening alone cannot take the delivery")
	assert_string_contains(_jam_text(), "[E] Pull")
	assert_string_contains(_jam_text(), "ball")
	assert_string_contains(_prompt().to_lower(), "pin")
	assert_same(lane.accelerator.door_target(), pin)
	assert_string_contains(_hand().grab({"collider": delivery}), "pin")
	assert_true(belt.guides(delivery))
	await _press(&"interact")
	assert_eq(_hand().held_kind, HandGrab.KIND_LOOSE, _interaction().last_blocked_reason)
	assert_true(belt.is_travelling(), "taking the pin cannot also take the waiting ball")
	assert_null(lane.accelerator.stuck_pin())
	assert_eq(lane.physical_field(ACCELERATOR, &"obstruction"), "none")
	assert_true(_interaction().last_result != null and _interaction().last_result.validated)
	_player().set_look(PI / 2.0, -0.15)
	var hinge_z := channel.doors[0].global_position.z
	assert_true(await wait_until(func() -> bool: return _hand().held.global_position.z <= hinge_z, 1.5))
	assert_gt(_hand().held.global_position.y, -0.01, "the pin belly clears the top of the open panel")
	var clear_z := lane.accelerator.inspection_rim().z - Pin.HEIGHT_M * 0.5
	assert_true(await wait_until(func() -> bool: return _hand().held.global_position.z < clear_z, 1.5),
			"the whole pin clears the return before the ball is pulled")
	await _press(&"interact")
	assert_false(_hand().is_holding(), _hand().last_refusal)
	await _look_at(delivery.global_position)
	assert_string_contains(_prompt(), "Hold left mouse")
	await _drag_back(delivery)
	assert_false(belt.is_travelling())
	assert_false(lane.accelerator.blocked())
	assert_true(belt.placed_by_hand)
	assert_false(_hand().is_holding())
	await _look_at(ComponentRegistry.world_aabb(AcceleratorJam.DOOR).get_center())
	assert_string_contains(_prompt(), "R] Close")
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	assert_false(lane.accelerator.door_open())


func test_ball_grab_assist_is_limited_to_lodged_balls() -> void:
	var lane := center.lane.controller
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var ball: BowlingBall = lane.accelerator._pending.front()
	_stop_return_pair()
	await _at_rear()
	await _stand_at(Vector3(0.93, 0, -22.16), PI)
	await _look_at(ball.global_position)
	var hit := _interaction().hovered_hit
	assert_eq(hit.get("collider"), ball)
	assert_gt(_interaction().hit_distance(hit), InteractionSystem.HAND_REACH_M)
	assert_string_contains(_prompt(), "Open mini door")
	assert_string_contains(_hand().grab({"collider": ball}), "door")
	await _open_ball_door()
	var loose := BowlingBall.create(10)
	center.lane.add_child(loose)
	loose.global_position = ball.global_position + Vector3.RIGHT * 1.5
	assert_eq(InteractionSystem.reach_for({"collider": loose}), InteractionSystem.HAND_REACH_M)
	var start := ball.global_position
	await _press(&"interact")
	assert_same(_hand().held, ball, _interaction().last_blocked_reason)
	var goal := _hand().hold_transform().origin
	assert_gt(ball.global_position.distance_to(goal), 0.1, "a grip inside the channel is separate from a carry")
	assert_lt(ball.global_position.distance_to(start), 0.06, "a tap cannot bring the ball to the hand")
	await _drag_back(ball)
	assert_gt(ball.global_position.distance_to(goal), 0.3)
	assert_false(lane.accelerator.blocked(), "the ball leaves through the open door")
	assert_false(lane.accelerator._core_blocked())
	var saved: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_true(lane.load_save(saved))
	await wait_physics_frames(4)
	assert_false(lane.accelerator.blocked())
	assert_false(lane.accelerator._core_blocked())
	assert_eq(lane.accelerator._house.size(), 1)


func test_door_prop_keeps_real_pin_and_prevents_restart() -> void:
	assert_eq(center.session.set_level(&"expert"), "")
	var lane := center.lane.controller
	var service := lane.accelerator
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var ball: BowlingBall = service._pending.front()
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	assert_eq(center.controls.set_main_power(false), "")
	await _at_rear()
	var door := ComponentRegistry.world_aabb(&"ball_return.ball_door").get_center()
	await _look_at(door)
	var pin := center.lane.deck.pins.back() as Pin
	_hand().take_pin(pin)
	TestPhysicsWorld.stage_grip(_hand(), _hand().hold_transform())
	await wait_physics_frames(3)
	assert_string_contains(_prompt(), "02")
	assert_false(_prompt().contains("[R] Open"), "do not offer an unsafe door action")
	assert_eq(center.controls.operate(OperatorControls.PARTNER_STOP_RUN), "")
	assert_eq(center.session.set_level(&"beginner"), "", "show the live step guidance after STOP")
	assert_string_contains(_prompt(), "[R] Open")
	await _press(&"operate_machine")
	await wait_physics_frames(32)
	assert_string_contains(_prompt().to_lower(), "prop")
	await _press(&"interact")
	assert_false(_hand().is_holding())
	assert_eq(pin.state, Pin.State.HELD)
	assert_string_contains(service.restart_refusal().to_lower(), "pin")
	assert_string_contains(center.controls.set_main_power(true).to_lower(), "pin")
	assert_false(lane.pair.power.main_power_on)
	var saved: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	await _look_at(ball.global_position)
	await _drag_back(ball)
	assert_false(_hand().is_holding())
	_player().set_look(PI / 2.0, -0.15)
	await wait_physics_frames(28)
	await _press(&"interact")
	assert_false(service.blocked())
	assert_string_contains(service.restart_refusal().to_lower(), "pin")
	await _look_at(pin.global_position + pin.global_basis.y * 0.16)
	assert_string_contains(_jam_text(), "pin")
	assert_string_contains(_jam_text(), "[E] Remove")
	assert_string_contains(_prompt().to_lower(), "remove")
	await _press(&"interact")
	assert_same(_hand().held, pin)
	assert_false(service.restart_refusal().to_lower().contains("pin"))
	assert_true(lane.load_save(saved))
	await wait_physics_frames(35)
	assert_true(service.door_propped())
	assert_true(service.door_open())
	assert_string_contains(service.restart_refusal().to_lower(), "pin")
	assert_eq(center.lane.deck.pins_out_of_machine(), 1)
	assert_eq(center.lane.deck.standing_mask(), 1023)
	assert_eq(center.lane.deck.waiting_count(), 10, "the next rack is complete above the empty table")
	assert_true(service.blocked())
	EventBus.lane_reset.emit()
	await wait_physics_frames(2)
	assert_false(service.door_open())
	assert_false(service.door_propped())
	assert_eq(center.lane.deck.pins_out_of_machine(), 0)


## Use the pin pulled out of a real jam, not a second prop or a new ball.
## Opening the right door of 03/04 must leave the other three doors alone.
func test_pull_spare_through_lane_four_door_with_removed_pin() -> void:
	var lane := center.lane.controller
	var service := lane.service_for(4)
	var belt := center.lane.ball_return
	var channel := belt.channels[1]
	assert_true(belt.feed_spare(4))
	var incoming := belt._spares[3].ball
	assert_true(lane.second_pair.inject_variant(1, "BA", "pin_in_accelerator"))
	assert_true(await wait_until(func() -> bool: return belt.stopped_transit(3) != null, 8.0))
	assert_same(service.waiting_ball(), incoming)
	assert_eq(lane.displayed_code(4), "")
	assert_true(await wait_until(func() -> bool: return lane.displayed_code(4) == "BA", 5.0))
	# The spare is already at rest. Start with the pin lying along
	# the rods, instead of balancing its head down in the door pocket.
	# The delivery cases below also exercise a steeper obstruction.
	_seat_pin_in_front(service, incoming, 0.058, 0.11)
	_stop_return_pair(3)
	await _at_rear(3)
	var gate := ComponentRegistry.world_aabb(&"ball_return.ball_door@4").get_center()
	var closed := channel.doors[1].transform
	await _look_at(gate)
	assert_string_contains(_prompt().to_lower(), "open")
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	assert_eq(channel.active_side, 1)
	assert_false(channel.doors[1].transform.is_equal_approx(closed))
	assert_eq(belt.channels[0].active_side, -1)
	var obstruction := service.stuck_pin()
	assert_not_null(obstruction, "the reverse-order pin stays in the return until pulled")
	if obstruction == null:
		return
	await _look_at(obstruction.global_position)
	await _press(&"interact")
	var pin := _hand().held as RigidBody3D
	assert_not_null(pin)
	if pin == null:
		return
	assert_null(service.stuck_pin())
	assert_same(service.waiting_ball(), incoming)
	await _look_at(gate)
	assert_string_contains(_jam_text().to_lower(), "restart")
	await _press(&"interact")
	assert_true(service.door_propped(), _prompt())
	assert_true(await wait_until(func() -> bool: return service._seated, 2.0, "the pin is supported by the frame"))
	var saved: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	await _press(&"operate_machine")
	assert_true(service.door_propped())
	assert_string_contains(_interaction().last_blocked_reason.to_lower(), "pin")
	await _look_at(incoming.global_position)
	await _drag_back(incoming)
	assert_false(_hand().is_holding())
	assert_false(belt.pair_moving(3))
	assert_true(belt.on_rack)
	_player().set_look(PI / 2.0, -0.15)
	await wait_physics_frames(32)
	assert_false(service.blocked())
	assert_string_contains(service.restart_refusal(true).to_lower(), "pin")
	await _press(&"interact")
	assert_false(_hand().is_holding(), _hand().last_refusal)
	assert_false(service.blocked())
	assert_false(lane.accelerator.blocked())
	assert_true(lane.pair.power.main_power_on)
	await _look_at(pin.global_position)
	await _press(&"interact")
	assert_same(_hand().held, pin)
	assert_false(service.door_propped())
	await _look_at(gate)
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	assert_true(channel.doors[1].transform.is_equal_approx(closed))
	assert_false(service.door_open())
	assert_eq(channel.active_side, -1)
	assert_true(lane.load_save(saved))
	await wait_physics_frames(35)
	assert_true(service.door_propped())
	assert_not_null(service.waiting_ball())
	assert_eq(channel.active_side, 1)
	assert_eq(center.lane.views[3].deck.pins_out_of_machine(), 0)
	assert_false(belt.channels[0].manual)


## Fetching the scored delivery back to the rack must leave the pin and
## door together. A closed door would lose its side in the next save.
func test_fetching_scored_ball_keeps_propped_door_open_and_saveable() -> void:
	var lane := center.lane.controller
	var service := lane.accelerator
	var belt := center.lane.ball_return
	var original_mask := belt.ball.collision_mask
	await _force_ba_with_clear_landing("pin_in_accelerator")
	assert_true(await wait_until(func() -> bool: return service.waiting_ball() != null, 15.0))
	_seat_pin_in_front(service, belt.ball)
	_stop_return_pair()
	await _at_rear()
	var door := ComponentRegistry.world_aabb(&"ball_return.ball_door").get_center()
	await _look_at(door)
	await _press(&"interact")
	await wait_physics_frames(36)
	await _look_at(service.stuck_pin().global_position)
	await _press(&"interact")
	assert_true(_hand().holding_pin())
	await _look_at(door)
	await _press(&"interact")
	assert_true(service.door_propped(), _prompt())
	assert_true(await wait_until(func() -> bool: return service._seated, 2.0, "the pin leaves the opening"))
	await _look_at(belt.ball.global_position)
	await _drag_back(belt.ball)
	assert_eq(_hand().grab({"collider": belt.ball}), "", "a separate pickup is possible only outside the door")
	assert_same(_hand().held, belt.ball)
	_player().set_look(PI / 2.0, -0.15)
	# From some places on the band the ball first has to come up over the ball cushion.
	assert_true(await wait_until(func() -> bool: return belt.ball.global_position.distance_to(_hand().hold_transform().origin) < 0.1, 3.0, "the ball is in the hand"))
	await _press(&"toss")
	assert_false(_hand().is_holding(), _hand().last_refusal)
	assert_gt(belt.ball.linear_velocity.dot(-_player().eye.global_basis.z), 1.5)
	assert_true(belt.placed_by_hand, _hand().last_refusal)
	assert_ne(belt.ball.collision_mask & PhysicsLayers.TABLE, 0)
	_player().global_position = _player().bowler_spot()
	assert_eq(_player().set_role(PlayerController.ROLE_BOWLER), "")
	await wait_physics_frames(36)
	assert_true(belt.on_rack)
	assert_eq(belt.ball.collision_mask, original_mask)
	assert_true(service.door_propped())
	assert_true(belt.channels[0].held_open())
	assert_eq(belt.channels[0].active_side, 0)
	var saved: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_eq(LaneController.check_save_shape(saved), "")


func test_long_pin_grab_checks_pair_stop_and_keeps_the_stalled_delivery_reachable(grip_first: Variant = use_parameters([false, true])) -> void:
	assert_eq(center.session.set_level(&"expert"), "")
	var lane := center.lane.controller
	var belt := center.lane.ball_return
	var service := lane.accelerator
	await _force_ba_with_clear_landing("pin_in_accelerator")
	assert_true(await wait_until(func() -> bool: return service.waiting_ball() != null, 15.0))
	_seat_pin_in_front(service, belt.ball)
	await _at_rear()
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	var pin := service.stuck_pin()
	await _look_at(pin.global_position)
	assert_gt(_interaction().hit_distance(_interaction().hovered_hit), InteractionSystem.HAND_REACH_M)
	assert_string_contains(_prompt(), "02")
	await _press(&"interact")
	assert_same(service.stuck_pin(), pin)
	assert_false(_hand().is_holding())
	assert_eq(center.controls.operate(OperatorControls.PARTNER_STOP_RUN), "")
	assert_true(lane.pair.power.main_power_on)
	assert_false(lane.pair.power.locked_out)
	await _press(&"interact")
	assert_null(service.stuck_pin())
	assert_true(_hand().is_holding())
	assert_eq(center.session.set_level(&"beginner"), "", "show the live step guidance for the waiting ball")
	_player().set_look(PI / 2.0, -0.15)
	await wait_physics_frames(28)
	await _press(&"interact")
	assert_same(service.waiting_ball(), belt.ball)
	await _look_at(belt.ball.global_position)
	assert_string_contains(_jam_text().to_lower(), "waiting ball")
	assert_string_contains(_prompt().to_lower(), "door")
	await _press(&"interact")
	await wait_physics_frames(34)
	var delivery := belt.ball
	var side := belt.channels[0].active_side
	if grip_first:
		await _press(&"interact")
		assert_same(_hand().held, delivery)
		assert_gt(_hand().drag_lane(), 0)
	await _drag_back(delivery)
	assert_false(belt.is_travelling())
	assert_false(service.blocked())
	assert_true(belt.placed_by_hand)
	assert_almost_eq(delivery.global_position.x, MachinePairAssembly.center(side), 0.55)
	assert_almost_eq(delivery.global_position.z, belt.channels[0].head_z - 1.48, 0.06)
	assert_true(belt.is_in_pit(delivery.global_position))
	assert_eq(service.to_save().floor.size(), 1)


func test_restored_prop_preserves_another_lanes_blocked_transfer() -> void:
	var lane := center.lane.controller
	var source := lane.machine_view(3).deck
	# With the table loaded, the bow above station 4 is free and can keep the blocked transfer's pin.
	source.reset_all(PinDeck.FULL_RACK, true)
	var waiting := source.holder_pin(4)
	lane.machine_input(3, &"motion_blocked", {"component_id": NexgenCycle.station(4), "blocker_id": NexgenCycle.SURFACE})
	assert_eq(waiting.state, Pin.State.DISTRIBUTOR)
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	_stop_return_pair()
	await _at_rear()
	await _look_at(ComponentRegistry.world_aabb(&"ball_return.ball_door").get_center())
	await _press(&"interact")
	await wait_physics_frames(32)
	_hand().take_pin(source.pins.back())
	TestPhysicsWorld.stage_grip(_hand(), _hand().hold_transform())
	await _press(&"interact")
	assert_true(lane.accelerator.door_propped())
	# Save while the hand is still turning the pin into the opening.
	var prop := lane.accelerator._prop
	var at := prop.global_transform
	var speed := prop.linear_velocity
	var spin := prop.angular_velocity
	assert_false(prop.freeze)
	assert_gt(speed.length(), 0.01)
	var saved: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_true(lane.load_save(saved))
	var restored := lane.accelerator._prop
	assert_false(restored.freeze)
	assert_true(restored.global_transform.is_equal_approx(at))
	assert_almost_eq(restored.linear_velocity, speed, Vector3.ONE * 0.0001)
	assert_almost_eq(restored.angular_velocity, spin, Vector3.ONE * 0.0001)
	await wait_physics_frames(35)
	assert_true(lane.accelerator.door_propped())
	assert_null(source.holder_pin(4))
	assert_eq(source.pins_out_of_machine(), 1)
	assert_eq(waiting.state, Pin.State.DISTRIBUTOR, "the pin reserved for station 4 must stay in the distributor")


func test_inspect_deeper_reaches_the_ball_then_backs_out(number: Variant = use_parameters([1, 4])) -> void:
	var lane := center.lane.controller
	var service := lane.service_for(number)
	var channel := center.lane.ball_return.channels[(number - 1) / 2]
	assert_true(lane.machine_pair(number).inject_variant(number - service.first, "BA", "ball_in_accelerator"))
	var ball := service.door_target() as BowlingBall
	_stop_return_pair(service.first)
	await _at_rear(service.first)
	await _look_at(ComponentRegistry.world_aabb(ComponentRegistry.mounted_id(AcceleratorJam.DOOR, number)).get_center())
	var hud := UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud
	var player := _player()
	var feet := player.global_transform
	assert_false(hud.inspection_button.is_visible_in_tree())
	await _press(&"operate_machine")
	assert_false(hud.inspection_button.is_visible_in_tree(), "wait for the hinge")
	await wait_physics_frames(36)
	assert_string_contains(hud.inspection_button.text, "Inspect deeper")
	var original := player.eye.global_transform
	await _press(&"close_up")
	await wait_physics_frames(65)
	var inside := player.eye.global_position
	assert_gt(inside.z, original.origin.z + 0.32)
	assert_lt(inside.y, original.origin.y)
	assert_string_contains(hud.inspection_button.text, "Exit view")
	Input.action_press(&"move_forward")
	Input.action_press(&"move_left")
	await wait_physics_frames(82)
	Input.action_release(&"move_left")
	Input.action_release(&"move_forward")
	var deepest := player.eye.global_position
	assert_gt(deepest.z, inside.z + 0.12)
	assert_lt(deepest.z, channel.doors[channel.active_side].global_position.z, "head stays behind the open panel")
	assert_almost_eq(deepest.x, channel.axis_x, 0.02)
	assert_eq(hud.machine_number, int(number), "the view stays on the chosen side")
	assert_true(player.global_transform.is_equal_approx(feet), "the mechanic's feet stay planted")
	assert_string_contains(_prompt(), "Hold left mouse")
	await _drag_back(ball)
	assert_false(service.blocked())
	Input.action_press(&"move_back")
	await wait_physics_frames(17)
	assert_lt(player.eye.global_position.z, deepest.z)
	assert_gt(player.eye.global_position.z, original.origin.z + 0.2)
	await wait_physics_frames(128)
	Input.action_release(&"move_back")
	assert_true(player.global_transform.is_equal_approx(feet), "holding back after exit cannot move the body")
	assert_true(player.eye.global_basis.is_equal_approx(original.basis), "return to the original aim")
	assert_almost_eq(player.eye.global_position, original.origin, Vector3.ONE * 0.001, "allow crouch settling")
	assert_true(channel.held_open())
	assert_string_contains(hud.inspection_button.text, "Inspect deeper")
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	assert_false(service.door_open())


func test_ball_can_land_inside_the_band_edge_when_the_removed_pin_is_clear(number: Variant = use_parameters([1, 4])) -> void:
	var lane := center.lane.controller
	var service := lane.service_for(number)
	var feed := center.lane.ball_return
	var channel := feed.channels[(number - 1) / 2]
	var side: int = number - service.first
	assert_true(lane.machine_pair(number).inject_variant(side, "BA", "ball_in_accelerator"))
	var ball := service.door_target() as BowlingBall
	_stop_return_pair(service.first)
	await _at_rear(service.first)
	await _look_at(ComponentRegistry.world_aabb(ComponentRegistry.mounted_id(AcceleratorJam.DOOR, number)).get_center())
	await _open_ball_door()
	var pin := StuckObject.build_debris("pin")
	center.lane.add_child(pin)
	pin.freeze = true
	var entry := channel.door_entry(side)
	var toward := 1.0 if side == 0 else -1.0
	var at := Vector3(MachinePairAssembly.center(number - 1) + toward * 0.29, -0.25847, entry.z)
	pin.global_transform = Transform3D(Basis(Vector3.BACK, toward * PI / 2.0), at)
	await wait_physics_frames(3)
	await _drag_back(ball)
	assert_false(service.blocked())
	assert_false(service._in_throat(ball))
	assert_gt((entry.x - ball.global_position.x) * toward, 0.0, "a low pin leaves the ball room to roll onto the belt")
	assert_gt(pin.global_position.distance_to(ball.global_position), BowlingBall.RADIUS_M)
	assert_true(feed.is_in_pit(ball.global_position))
	assert_true(pin.global_position.is_equal_approx(at))


func test_inspect_deeper_can_drag_after_pulling_the_jammed_pin(prop_first: Variant = use_parameters([false, true])) -> void:
	assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 72, "BA", true, GameSession.BA_PIN_JAM), "")
	var lane := center.lane.controller
	var service := lane.accelerator
	var ball := center.lane.ball
	lane.clock_running = false
	lane.advance_clock(4.1)
	_seat_pin_in_front(service, ball)
	_stop_return_pair()
	await _at_rear()
	await _look_at(ComponentRegistry.world_aabb(AcceleratorJam.DOOR).get_center())
	await _press(&"interact")
	await wait_physics_frames(36)
	await _press(&"close_up")
	Input.action_press(&"move_forward")
	await wait_physics_frames(106)
	Input.action_release(&"move_forward")
	await _press(&"interact")
	await wait_physics_frames(45)
	var pin := _hand().held
	assert_null(service.stuck_pin())
	assert_true(_hand().holding_pin())
	assert_same(service.door_target(), ball)
	assert_string_contains(_prompt(), "Prop")
	assert_string_contains(_prompt(), "drag")
	if prop_first:
		await _press(&"interact")
		assert_same(service._prop, pin)
		assert_false(_hand().is_holding())
		assert_true(await wait_until(func() -> bool:
			return service._seated and _interaction().hovered_hit.get("collider") == ball,
			2.0, "the pin settles against the frame and leaves the ball exposed"))
	var start := ball.global_position
	await _left_button(true)
	assert_same(_hand().held, ball, _hand().last_refusal)
	assert_same(service._prop, pin)
	assert_true(ball.global_position.is_equal_approx(start), "grip alone cannot move the ball")
	await _move_mouse(Vector2.DOWN * 500)
	assert_almost_eq(ball.global_position.z, service._channel.door_entry(0).z, 0.005)
	assert_true(_hand().is_holding(), "a separate sideways stroke is required")
	await _move_mouse(Vector2.RIGHT * 800)
	await _left_button(false)
	assert_false(_hand().is_holding())
	assert_true(center.lane.ball_return.is_in_pit(ball.global_position))
	assert_same(service._prop, pin)
	assert_string_contains(service.restart_refusal(), "pin")


func test_inspect_deeper_button_pin_and_cancel() -> void:
	assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 72, "BA", true, GameSession.BA_PIN_JAM), "")
	var lane := center.lane.controller
	lane.clock_running = false
	lane.advance_clock(4.1)
	_stop_return_pair()
	await _at_rear()
	await _look_at(ComponentRegistry.world_aabb(AcceleratorJam.DOOR).get_center())
	await _press(&"interact")
	await wait_physics_frames(36)
	var player := _player()
	var ui := UiRoot.find(get_tree())
	var hud := ui.panel("mechanic_hud") as MechanicHud
	assert_true(hud.inspection_button.is_visible_in_tree())
	hud.inspection_button.pressed.emit()
	await wait_physics_frames(64)
	assert_not_null(player.inspection)
	assert_string_contains(_prompt(), "Ball first")
	await _press(&"cancel")
	assert_null(player.inspection)
	assert_false(ui.has_modal(), "Escape leaves the return before opening the main menu")
	assert_true(lane.accelerator.door_open())
	await _press(&"close_up")
	Input.action_press(&"move_forward")
	await wait_physics_frames(106)
	Input.action_release(&"move_forward")
	assert_not_null(player.inspection)
	await _drag_back(center.lane.ball)
	# Inspection refocuses from the cleared ball to the pin.
	await wait_physics_frames(16)
	assert_string_contains(_prompt(), "Pull out jammed pin")
	await _press(&"interact")
	assert_null(lane.accelerator.stuck_pin())
	assert_true(_hand().holding_pin())
	await _press(&"close_up")
	assert_null(player.inspection)
	assert_true(_hand().holding_pin())


func test_inspect_deeper_ends_on_door_close_and_reset() -> void:
	var lane := center.lane.controller
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	_stop_return_pair()
	await _at_rear()
	await _look_at(ComponentRegistry.world_aabb(AcceleratorJam.DOOR).get_center())
	var player := _player()
	var original := player.eye.position
	for reset: bool in [false, true]:
		await _open_ball_door()
		await _press(&"close_up")
		await wait_physics_frames(56)
		assert_not_null(player.inspection)
		if reset:
			lane.start_lane(77, Config.MODE_FREE_BOWLING)
		else:
			await _press(&"operate_machine")
		await wait_physics_frames(38)
		assert_null(player.inspection)
		assert_false(lane.accelerator.door_open())
		assert_almost_eq(player.eye.position, original, Vector3.ONE * 0.005)


func test_rear_pocket_ball_pulls_away_from_the_perpendicular_panel(number: Variant = use_parameters([1, 4])) -> void:
	var lane := center.lane.controller
	var service := lane.service_for(number)
	var side: int = number - service.first
	assert_true(lane.machine_pair(number).inject_variant(side, "BA", "ball_in_accelerator"))
	var ball := service.door_target() as BowlingBall
	ball.launch(service._mouth, Vector3.ZERO, Vector3.ZERO)
	_stop_return_pair(service.first)
	await _at_rear(service.first)
	var panel := service._channel.doors[side]
	var closed := panel.global_basis
	await _look_at(service.door_aim(side))
	await _open_ball_door()
	assert_almost_eq(panel.global_basis.z.dot(closed.x), 1.0, 0.0001)
	assert_string_contains(_prompt(), "rear opening")
	await _left_button(true)
	assert_same(_hand().held, ball, _interaction().last_blocked_reason)
	assert_string_contains(_prompt(), "rear opening")
	var start := ball.global_position
	await _move_mouse(Vector2.DOWN * 500)
	assert_lt(ball.global_position.z, start.z - BowlingBall.DIAMETER_M)
	assert_string_contains(_prompt(), "walkway")
	await _move_mouse(Vector2.RIGHT * (300 if side == 0 else -300))
	await _left_button(false)
	assert_false(service.lodged(ball))
	assert_false(ball.freeze)
	assert_gt(absf(ball.global_position.x - start.x), BowlingBall.DIAMETER_M)
	assert_almost_eq(panel.global_basis.z.dot(closed.x), 1.0, 0.0001)


func test_cushion_pull_uses_the_open_door_and_releases_the_same_ball(number: Variant = use_parameters([1, 4])) -> void:
	var lane := center.lane.controller
	var service := lane.service_for(number)
	var feed := center.lane.ball_return
	var channel := feed.channels[(number - 1) / 2]
	assert_true(lane.machine_pair(number).inject_variant(number - service.first, "BA", "ball_in_accelerator"))
	var ball: BowlingBall = service._pending.front()
	_stop_return_pair(service.first)
	await _at_rear(service.first)
	var door := ComponentRegistry.world_aabb(ComponentRegistry.mounted_id(AcceleratorJam.DOOR, number)).get_center()
	await _look_at(door)
	await _press(&"feed_sock")
	assert_true(service.blocked())
	assert_false(service.door_open())
	await _press(&"operate_machine")
	await _press(&"feed_sock")
	assert_false(_hand().is_holding(), "wait for the door")
	await wait_physics_frames(36)
	assert_eq(channel.active_side, number - service.first)
	assert_string_contains(_prompt().to_lower(), "mouse")
	await _press(&"feed_sock")
	assert_false(_hand().is_holding())
	await _left_button(true)
	assert_same(_hand().held, ball)
	# The ball can still roll until Jolt processes mouse-down.
	var start := ball.global_position
	assert_lt(start.distance_to(_hand().drag_for(ball).start), 0.003)
	assert_lt(_hand().drag_progress(), 0.01)
	await wait_physics_frames(28)
	assert_lt(ball.global_position.distance_to(start), 0.015, "the ball can settle without being drawn to the door")
	assert_false(ball.freeze)
	await _move_mouse(Vector2.DOWN * 40)
	assert_gt(ball.global_position.distance_to(start), 0.02, _interaction().last_blocked_reason)
	assert_lt(ball.global_position.distance_to(start), 0.3, "the pull is gradual")
	assert_true(service.blocked(), "the ball has not cleared the detector yet")
	assert_false(channel.admit(1 - channel.active_side), "the opposite gate stays locked during the pull")
	assert_false(_hand().toss(), "a second input cannot throw the ball through the cover")
	await _drag_back(ball)
	await wait_physics_frames(30)
	assert_false(service.blocked(), str(ball.global_position))
	assert_false(service._core_blocked())
	assert_false(_hand().is_holding())
	assert_false(ball.freeze)
	assert_true(service._house.has(ball))
	assert_almost_eq(ball.global_position.x, MachinePairAssembly.center(number - 1), 0.09)
	assert_almost_eq(ball.global_position.z, channel.head_z - 1.45, 0.09)
	assert_almost_eq(ball.global_position.y, -0.32 + BowlingBall.RADIUS_M, 0.02)
	assert_true(service.door_open())
	assert_string_contains(service.restart_refusal(true), "door")
	await _look_at(door)
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	assert_false(service.door_open())
	assert_eq(service.restart_refusal(), "")


func test_cushion_pull_stops_at_a_second_ball_and_retry_returns_the_original() -> void:
	assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 43, "BA", true, 3), "")
	var lane := center.lane.controller
	lane.clock_running = false
	lane.advance_clock(4.0)
	var feed := center.lane.ball_return
	var service := lane.accelerator
	var ball: BowlingBall = service._pending.front()
	_stop_return_pair()
	await _at_rear()
	var door := ComponentRegistry.world_aabb(AcceleratorJam.DOOR).get_center()
	await _look_at(door)
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	var obstacle := BowlingBall.create(14)
	center.lane.add_child(obstacle)
	obstacle.freeze = true
	obstacle.global_position = Vector3(0.36, -0.21, feed.channels[0].head_z - 1.48)
	await wait_physics_frames(3)
	await _left_button(true)
	assert_same(_hand().held, ball)
	await _move_mouse(Vector2.DOWN * 500)
	await _move_mouse(Vector2.RIGHT * 350)
	assert_false(ball.freeze)
	assert_same(_hand().held, ball)
	assert_true(service._core_blocked())
	assert_almost_eq(ball.global_position.distance_to(obstacle.global_position), BowlingBall.DIAMETER_M, 0.005)
	obstacle.queue_free()
	await wait_physics_frames(3)
	await _move_mouse(Vector2.RIGHT * 150)
	await _left_button(false)
	assert_false(service.blocked())
	assert_false(feed.guides(ball), "waits for the lane to run")
	await _look_at(door)
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	center.controls.set_stop_run(true)
	center.controls.set_partner_stop_run(true)
	assert_eq(center.controls.operate(OperatorControls.RESET), "")
	assert_true(await wait_until(func() -> bool: return feed.guides(ball), 1.0))
	assert_eq(service._house, [ball])
	assert_true(feed.on_rack, "the bowler's own delivery is undisturbed")


func test_deep_ball_cannot_skip_the_more_recent_ball() -> void:
	var lane := center.lane.controller
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var service := lane.accelerator
	var far := service.door_target() as BowlingBall
	var near_ball := BowlingBall.create(10)
	center.lane.add_child(near_ball)
	service.lodge(near_ball)
	_stop_return_pair()
	await _at_rear()
	assert_false(far.freeze)
	assert_gt(far.global_position.z - service._mouth.z, 0.65, "the ball sits at the drum")
	assert_gte(far.global_position.distance_to(near_ball.global_position), BowlingBall.DIAMETER_M - 0.002)
	assert_gt(near_ball.global_position.z, center.lane.ball_return.channels[0].head_z - 1.48)
	var rear := near_ball.global_position
	var front := far.global_position
	var door := ComponentRegistry.world_aabb(AcceleratorJam.DOOR).get_center()
	await _look_at(door)
	await _press(&"operate_machine")
	await wait_physics_frames(40)
	assert_lt(far.global_position.distance_to(front), 0.02, "the swinging door clears the deeper ball")
	assert_lt(near_ball.global_position.distance_to(rear), 0.02)
	await _look_at(near_ball.global_position)
	assert_string_contains(_prompt().to_lower(), "newest")
	await _press(&"feed_sock")
	assert_false(_hand().is_holding())
	assert_ne(_hand().grab({"collider": far}), "")
	await _drag_back(near_ball)
	assert_true(service.lodged(far))
	assert_false(service.lodged(near_ball))
	assert_true(service._core_blocked())
	assert_lt(far.global_position.distance_to(front), 0.02)
	await _look_at(door)
	assert_string_contains(_prompt(), "1 ball left")
	await _drag_back(far)
	assert_false(service.blocked())
	assert_false(service._core_blocked())
	assert_gte(far.global_position.distance_to(near_ball.global_position), BowlingBall.DIAMETER_M - 0.002)
	assert_almost_eq(near_ball.global_position.z, far.global_position.z, 0.05)


## Jolt can reuse the contacts of a slow ball until it has moved 1 mm, and saves leave that cache
## out (docs/NATIVE_TRANSFERS.md). By measurement a ball rolls a little faster or slower on the
## rails, depending on how many bodies earlier scenes gave back. Idle bodies take all of those
## numbers here, so a ball and its reloaded copy both get new ones and roll in the same way.
func _use_up_free_body_numbers() -> void:
	for i in center.find_children("*", "CollisionObject3D", true, false).size():
		var idle := StaticBody3D.new()
		idle.collision_layer = 0
		idle.collision_mask = 0
		center.add_child(idle)


func test_deep_jam_moves_on_the_rails_and_save_keeps_the_remaining_rear_ball() -> void:
	var lane := center.lane.controller
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var service := lane.accelerator
	var deep := service.door_target() as BowlingBall
	await wait_physics_frames(90)
	var at := deep.global_position
	deep.apply_central_impulse(Vector3.FORWARD * 0.24 * deep.mass)
	await wait_physics_frames(12)
	assert_lt(deep.global_position.z, at.z - 0.005, "the jam responds to contact")
	assert_true(service.lodged(deep))
	_use_up_free_body_numbers()
	var rear := BowlingBall.create(10)
	center.lane.add_child(rear)
	service.lodge(rear)
	await wait_physics_frames(24)
	assert_same(service.door_target(), rear)
	assert_same(service._pending.front(), deep)
	deep.launch(Vector3(-0.5, -0.31, -21.3), Vector3.ZERO, Vector3.ZERO)
	await wait_physics_frames(10)
	var pose := rear.global_position
	var velocity := rear.linear_velocity
	var spin := rear.angular_velocity
	var saved: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	# The remaining ball can still roll on the rails. Compare the two
	# trajectories after the same number of ticks, then a pause or a
	# scripted snap on reload cannot masquerade as a correct restore.
	await wait_physics_frames(45)
	var uninterrupted := rear.global_position
	assert_true(lane.load_save(saved))
	var restored := service.door_target() as BowlingBall
	assert_eq(restored.weight_lb, 10)
	assert_lt(restored.global_position.distance_to(pose), 0.0001)
	assert_lt(restored.linear_velocity.distance_to(velocity), 0.0001)
	assert_lt(restored.angular_velocity.distance_to(spin), 0.0001)
	await wait_physics_frames(45)
	assert_same(service.door_target(), restored)
	assert_lt(restored.global_position.distance_to(uninterrupted), 0.001)
	assert_true(service.blocked())
	assert_true(service._core_blocked())


func test_drag_stops_at_the_open_door_and_never_hands_over_the_ball() -> void:
	var lane := center.lane.controller
	var service := lane.accelerator
	var channel := center.lane.ball_return.channels[0]
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var ball: BowlingBall = service._pending.front()
	_stop_return_pair()
	await _at_rear()
	assert_true(await wait_until(func() -> bool: return ball.linear_velocity.length() < 0.005, 2.0, "settled before opening"))
	await _look_at(ball.global_position)
	var start := ball.global_position
	assert_string_contains(_prompt(), "Open")
	assert_ne(_hand().grab({"collider": ball}), "")
	await _press(&"interact")
	assert_false(_hand().is_holding(), "first press opens the door only")
	assert_true(service.door_open())
	assert_string_contains(_hand().grab({"collider": ball}), "moving")
	await wait_physics_frames(36)
	assert_almost_eq(ball.global_position, start, Vector3.ONE * 0.01)
	assert_string_contains(_prompt().to_lower(), "mouse")
	assert_string_contains(_jam_text().to_lower(), "mouse")
	await _press(&"feed_sock")
	assert_false(_hand().is_holding(), "Q cannot extract the ball")
	await _press(&"interact")
	assert_same(_hand().held, ball)
	var grip := ball.global_position
	Input.action_press(&"interact")
	await wait_physics_frames(120)
	Input.action_release(&"interact")
	assert_lt(ball.global_position.distance_to(grip), 0.01, "E alone should not pull the ball out")
	var camera := _player().eye.global_basis
	await _left_button(true)
	assert_false(ball.freeze)
	await _move_mouse(Vector2(0, 50))
	await _left_button(false)
	assert_false(_hand().is_holding(), "mouse-up frees the hand even before the turn")
	assert_eq(_hand().drag_lane(), 0)
	assert_ne(ball.collision_layer, 0)
	var halfway := ball.global_position
	assert_lt(halfway.z, start.z - 0.04)
	assert_gt(halfway.z, channel.head_z - 1.48)
	assert_true(_player().eye.global_basis.is_equal_approx(camera))
	assert_true(service.lodged(ball))
	await wait_physics_frames(22)
	assert_true(service._in_throat(ball), "the released ball settles on the channel")
	assert_false(ball.freeze)
	assert_false(_hand().toss())
	assert_false(_hand().drop())
	await _left_button(true)
	assert_same(_hand().held, ball, "another press grips the same ball")
	await _move_mouse(Vector2(0, 2000))
	var bend := ball.global_position
	assert_almost_eq(bend.z, channel.head_z - 1.48, 0.01)
	assert_almost_eq(bend.x, channel.axis_x, 0.005)
	var side := 1.0 if channel.active_side == 0 else -1.0
	await _move_mouse(Vector2(-2000 * side, 2000))
	assert_lt(absf(ball.global_position.x - channel.axis_x), BowlingBall.RADIUS_M, "the closed panel resists a large stroke")
	assert_true(channel.held_open())
	var leaf := channel.doors[channel.active_side].global_transform
	await _move_mouse(Vector2(490 * side, 0))
	assert_gt((bend.x - ball.global_position.x) * side, BowlingBall.DIAMETER_M)
	assert_true(service.lodged(ball), "retain the ball until the exit stroke completes")
	assert_true(channel.doors[channel.active_side].global_transform.is_equal_approx(leaf))
	await _move_mouse(Vector2(1000 * side, 0))
	assert_same(_hand().held, ball, "hold until mouse-up even at full travel")
	assert_false(ball.freeze)
	assert_true(service.lodged(ball))
	assert_string_contains(_prompt(), "Release")
	var over_belt := ball.global_position
	await _move_mouse(Vector2(250 * side, 0))
	assert_lt(ball.global_position.distance_to(over_belt), 0.01, "the hand has limited reach")
	assert_true(_player().eye.global_basis.is_equal_approx(camera))
	await _left_button(false)
	assert_false(service.blocked())
	assert_false(service._core_blocked())
	assert_false(_hand().is_holding())
	assert_false(ball.freeze)
	assert_true(service.door_open())
	assert_almost_eq(ball.global_position.x, MachinePairAssembly.center(channel.active_side), 0.08)
	await _look_at(ComponentRegistry.world_aabb(AcceleratorJam.DOOR).get_center())
	assert_string_contains(_prompt(), "R] Close")
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	assert_false(service.door_open())


func _left_button(pressed: bool) -> void:
	var button := InputEventMouseButton.new()
	button.button_index = MOUSE_BUTTON_LEFT
	button.pressed = pressed
	button.position = get_viewport().get_visible_rect().get_center()
	get_viewport().push_input(button)
	await wait_physics_frames(2)


func _push_motion(pixels: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.relative = pixels
	motion.screen_relative = pixels
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	get_viewport().push_input(motion)


func _move_mouse(pixels: Vector2) -> void:
	_push_motion(pixels)
	# A mouse event changes the hand force. Wait for the body to move
	# and settle against the grip, a rail, or another object.
	await wait_physics_frames(5)
	for tick: int in 240:
		var ball := _hand().held as BowlingBall
		if ball == null or ball.linear_velocity.length() < 0.025:
			break
		await get_tree().physics_frame


func _open_ball_door() -> void:
	assert_string_contains(_prompt(), "Open mini door")
	await _press(&"interact")
	assert_false(_hand().is_holding())
	await wait_physics_frames(36)
	assert_string_contains(_prompt(), "Hold left mouse")


func _drag_back(ball: BowlingBall) -> void:
	await _left_button(true)
	assert_same(_hand().held, ball, _interaction().last_blocked_reason)
	if _hand().drag_lane() > 0:
		assert_false(ball.freeze)
		assert_ne(ball.collision_mask & PhysicsLayers.BALL, 0)
		var direction := -1.0 if _hand().drag_lane() % 2 == 0 else 1.0
		await _move_mouse(Vector2.DOWN * 800)
		await _move_mouse(Vector2.RIGHT * direction * 800)
	await _left_button(false)
	assert_false(_hand().is_holding(), _hand().last_refusal)
	assert_false(ball.freeze)


func test_mouse_up_drops_the_ball_over_the_belt_before_full_travel(number: Variant = use_parameters([1, 2])) -> void:
	var lane := center.lane.controller
	var service := lane.accelerator
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var ball := service.door_target() as BowlingBall
	_stop_return_pair()
	await _at_rear()
	await _look_at(ComponentRegistry.world_aabb(ComponentRegistry.mounted_id(AcceleratorJam.DOOR, number)).get_center())
	await _open_ball_door()
	await _press(&"close_up")
	await wait_physics_frames(65)
	assert_not_null(_player().inspection)
	await _left_button(true)
	assert_same(_hand().held, ball)
	await _move_mouse(Vector2.DOWN * 500)
	var turn := ball.global_position
	await _move_mouse(Vector2.RIGHT * (240 if number == 1 else -240))
	# A last input queued on mouse-up must never jump the sphere.
	_push_motion(Vector2.RIGHT * (500 if number == 1 else -500))
	await _left_button(false)
	assert_false(_hand().is_holding())
	assert_false(ball.freeze)
	assert_ne(ball.collision_layer, 0)
	assert_almost_eq(absf(ball.global_position.x - turn.x), 0.6, 0.01)
	assert_true(center.lane.ball_return.is_in_pit(ball.global_position))
	assert_false(service.lodged(ball))
	assert_false(service._core_blocked())
	assert_true(service.door_open(number - 1))


func test_mouse_up_inside_door_allows_another_sideways_drag(inspecting: Variant = use_parameters([false, true])) -> void:
	var lane := center.lane.controller
	var service := lane.accelerator
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var ball := service.door_target() as BowlingBall
	_stop_return_pair()
	await _at_rear()
	if inspecting:
		await _look_at(ComponentRegistry.world_aabb(AcceleratorJam.DOOR).get_center())
		await _open_ball_door()
	await _look_at(ComponentRegistry.world_aabb(&"ball_return.ball_door@2").get_center())
	await _open_ball_door()
	if inspecting:
		await _press(&"close_up")
		await wait_physics_frames(65)
		assert_not_null(_player().inspection)
	await _left_button(true)
	await _move_mouse(Vector2.DOWN * 500)
	await _move_mouse(Vector2.LEFT * (110 if inspecting else 60))
	var at := ball.global_position
	await _left_button(false)
	await wait_physics_frames(15)
	assert_false(_hand().is_holding())
	assert_true(service.lodged(ball))
	assert_true(service._core_blocked())
	assert_almost_eq(ball.global_position, at, Vector3(0.008, 0.035, 0.008), "the ball settles vertically at the lip")
	assert_string_contains(_prompt(), "drag left")
	assert_string_contains(_jam_text(), "drag left")
	await _left_button(true)
	assert_same(_hand().held, ball)
	assert_almost_eq(ball.global_position, at, Vector3(0.008, 0.035, 0.008), "the ball settles vertically at the lip")
	await _move_mouse(Vector2.LEFT * 800)
	await _left_button(false)
	assert_false(_hand().is_holding())
	assert_false(service.lodged(ball))
	assert_false(ball.freeze)


func test_ba_grip_tolerates_small_aim_changes_and_releases_when_looking_up() -> void:
	var lane := center.lane.controller
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var ball := lane.accelerator.door_target() as BowlingBall
	_stop_return_pair()
	await _at_rear()
	await _look_at(ball.global_position)
	await _open_ball_door()
	await _press(&"interact")
	var player := _player()
	var start := ball.global_position
	assert_gt(player.eye.global_position.distance_to(start), InteractionSystem.HAND_REACH_M)
	player.set_look(player.yaw + deg_to_rad(18.0), player.pitch + deg_to_rad(8.0))
	await wait_physics_frames(8)
	assert_same(_hand().held, ball)
	assert_true(player.hands.holding)
	assert_lte(player.hands.hold_point.length(), InteractionSystem.HAND_REACH_M)
	player.set_look(player.yaw, deg_to_rad(78.0))
	await wait_physics_frames(3)
	assert_false(_hand().is_holding())
	assert_false(player.hands.holding)
	assert_lt(ball.global_position.distance_to(start), 0.01)
	assert_true(lane.accelerator.lodged(ball))


func test_ba_grip_releases_on_turn_without_advancing_the_stroke(mouse_up_now: Variant = use_parameters([false, true])) -> void:
	var lane := center.lane.controller
	var service := lane.accelerator
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var ball := service.door_target() as BowlingBall
	_stop_return_pair()
	await _at_rear()
	await _look_at(ball.global_position)
	await _open_ball_door()
	await _left_button(true)
	assert_same(_hand().held, ball)
	await _move_mouse(Vector2.DOWN * 50)
	var progress := _hand().drag_progress()
	var at := ball.global_position
	assert_gt(progress, 0.0)
	assert_true(_player().hands.holding)
	# A final mouse stroke can be queued before the next physics step.
	_player().set_look(_player().yaw + PI, 0.0)
	_push_motion(Vector2.DOWN * 500)
	if mouse_up_now:
		await _left_button(false)
	else:
		await wait_physics_frames(3)
	assert_false(_hand().is_holding())
	assert_false(_player().hands.holding)
	assert_eq(_hand().drag_lane(), 0)
	assert_true(service.door_open())
	assert_true(service.lodged(ball))
	assert_true(service._core_blocked())
	assert_lt(ball.global_position.distance_to(at), 0.01, "turning cannot apply queued input")
	if not mouse_up_now:
		await _left_button(false)
	await _look_at(ball.global_position)
	await _press(&"interact")
	assert_same(_hand().held, ball)
	assert_lt(_hand().drag_progress(), 0.01, "the next grip starts from the actual resting position")
	await _drag_back(ball)
	assert_false(service.blocked())
	assert_true(center.lane.ball_return.is_in_pit(ball.global_position))


func test_ba_grip_releases_on_backing_up_before_the_door_closes() -> void:
	var lane := center.lane.controller
	var service := lane.service_for(4)
	assert_true(lane.second_pair.inject_variant(1, "BA", "ball_in_accelerator"))
	var ball := service.door_target() as BowlingBall
	_stop_return_pair(3)
	await _at_rear(3)
	await _look_at(ComponentRegistry.world_aabb(&"ball_return.ball_door@4").get_center())
	await _open_ball_door()
	await _press(&"interact")
	assert_same(_hand().held, ball)
	assert_eq(_hand().drag_lane(), 4)
	assert_true(_player().hands.holding)
	var start := _player().global_position
	var at := ball.global_position
	Input.action_press(&"move_back")
	for frame in 80:
		await get_tree().physics_frame
		if _player().global_position.distance_to(start) >= 0.32:
			break
	Input.action_release(&"move_back")
	await wait_physics_frames(12)
	assert_gt(_player().global_position.distance_to(start), 0.30)
	assert_true(service.in_service_reach(), "the mini door is still within service reach")
	assert_true(service.door_open(1))
	assert_false(_hand().is_holding())
	assert_false(_player().hands.holding)
	assert_eq(_hand().drag_lane(), 0)
	assert_true(service.lodged(ball))
	assert_true(service._core_blocked())
	assert_false(ball.freeze)
	assert_lt(ball.global_position.distance_to(at), BowlingBall.RADIUS_M * 0.5, "the ball can roll in its seat")
	await _walk_to_z(start.z)
	await _look_at(ball.global_position)
	await _drag_back(ball)
	assert_false(service.blocked())
	assert_true(center.lane.ball_return.is_in_pit(ball.global_position))


func test_ba_grip_releases_over_belt_once_when_turning_before_mouse_up() -> void:
	var lane := center.lane.controller
	var service := lane.accelerator
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var ball := service.door_target() as BowlingBall
	_stop_return_pair()
	await _at_rear()
	await _look_at(ComponentRegistry.world_aabb(AcceleratorJam.DOOR).get_center())
	await _open_ball_door()
	await _left_button(true)
	await _move_mouse(Vector2.DOWN * 500)
	await _move_mouse(Vector2.RIGHT * 800)
	assert_same(_hand().held, ball)
	assert_gt(_hand().drag_progress(), 0.98)
	assert_true(service._core_blocked())
	_player().set_look(_player().yaw + PI, 0.0)
	await wait_physics_frames(3)
	assert_false(_hand().is_holding())
	assert_false(_player().hands.holding)
	assert_false(ball.freeze)
	assert_ne(ball.collision_layer, 0)
	assert_true(center.lane.ball_return.is_in_pit(ball.global_position))
	assert_false(service.blocked())
	assert_false(service._core_blocked())
	var repair := lane.sim.last_interaction
	await _left_button(false)
	assert_eq(lane.sim.last_interaction, repair, "the later button release cannot clear the jam twice")
	assert_eq(service._house, [ball])
	assert_true(center.lane.ball_return.on_rack)


func test_ba_grip_releases_when_leaning_back_in_inspect_deeper() -> void:
	var lane := center.lane.controller
	var service := lane.accelerator
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var ball := service.door_target() as BowlingBall
	_stop_return_pair()
	await _at_rear()
	await _look_at(ComponentRegistry.world_aabb(AcceleratorJam.DOOR).get_center())
	await _open_ball_door()
	var player := _player()
	var feet := player.global_transform
	await _press(&"close_up")
	await wait_physics_frames(65)
	assert_not_null(player.inspection)
	var inside := player.eye.global_position
	await _press(&"interact")
	assert_same(_hand().held, ball)
	var at := ball.global_position
	Input.action_press(&"move_back")
	await wait_physics_frames(26)
	Input.action_release(&"move_back")
	assert_not_null(player.inspection)
	assert_lt(player.eye.global_position.z, inside.z)
	assert_true(player.global_transform.is_equal_approx(feet))
	assert_false(_hand().is_holding())
	assert_false(player.hands.holding)
	assert_true(service.door_open())
	assert_true(service.lodged(ball))
	assert_true(service._core_blocked())
	assert_false(ball.freeze)
	assert_lt(ball.global_position.distance_to(at), BowlingBall.RADIUS_M * 0.5, "the ball can roll in its seat")
	Input.action_press(&"move_forward")
	await wait_physics_frames(30)
	Input.action_release(&"move_forward")
	await _drag_back(ball)
	assert_false(service.blocked())
	assert_true(center.lane.ball_return.is_in_pit(ball.global_position))


func test_walking_away_leaves_the_ball_and_door_prop(released: Variant = use_parameters([false, true])) -> void:
	var lane := center.lane.controller
	var service := lane.accelerator
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var ball := service.door_target() as BowlingBall
	_stop_return_pair()
	await _at_rear()
	await _look_at(ComponentRegistry.world_aabb(AcceleratorJam.DOOR).get_center())
	await _open_ball_door()
	var pin := center.lane.deck.pins.back() as Pin
	_hand().take_pin(pin)
	TestPhysicsWorld.stage_grip(_hand(), _hand().hold_transform())
	await wait_physics_frames(3)
	await _press(&"interact")
	assert_true(service.door_propped())
	await _look_at(ball.global_position)
	await _press(&"interact")
	assert_same(_hand().held, ball)
	if released:
		await _left_button(true)
		await _move_mouse(Vector2.DOWN * 500)
		await _left_button(false)
		assert_false(_hand().is_holding())
	_player().global_position += Vector3.FORWARD * 3.0
	await wait_physics_frames(4)
	assert_false(_hand().is_holding(), "the prop cannot extend reach")
	assert_true(service.door_propped())
	assert_true(service.door_open())
	assert_true(service.lodged(ball))
	assert_false(ball.freeze)
	assert_eq(service._house, [ball])


func test_released_ball_in_door_reloads_as_one_jam_and_needs_the_door_again() -> void:
	var lane := center.lane.controller
	var service := lane.accelerator
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var ball := service.door_target() as BowlingBall
	_stop_return_pair()
	await _at_rear()
	await _look_at(ball.global_position)
	await _open_ball_door()
	await _press(&"interact")
	await _left_button(true)
	await _move_mouse(Vector2.DOWN * 500)
	await _move_mouse(Vector2.RIGHT * (60 if _hand().drag_lane() == 1 else -60))
	await _left_button(false)
	assert_false(_hand().is_holding())
	assert_true(service._in_throat(ball))
	assert_true(service.lodged(ball))
	var at := ball.global_position
	var saved: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	var invalid: Dictionary = saved.duplicate(true)
	invalid.accelerator.pending[0].rail_offset = 10.0
	assert_ne(LaneController.check_save_shape(invalid), "")
	assert_true(lane.load_save(saved))
	await wait_physics_frames(6)
	assert_false(_hand().is_holding())
	assert_false(service.door_open())
	assert_true(service._core_blocked())
	assert_eq(service._pending.size(), 1)
	assert_eq(service._house, service._pending)
	ball = service._pending.front()
	assert_false(ball.freeze)
	assert_almost_eq(ball.global_position, at, Vector3(0.01, 0.035, 0.01), "the door must not knock the ball out on reload")
	assert_true(center.lane.ball_return.on_rack)
	assert_ne(_hand().grab({"collider": ball}), "")
	await _at_rear()
	var side := int(at.x > service._channel.axis_x)
	await _look_at(ComponentRegistry.world_aabb(ComponentRegistry.mounted_id(AcceleratorJam.DOOR, 1 + side)).get_center())
	await _open_ball_door()
	await _left_button(true)
	assert_same(_hand().held, ball)
	await _move_mouse(Vector2.RIGHT * (400 if side == 0 else -400))
	await _left_button(false)
	assert_false(service.blocked())
	assert_true(center.lane.ball_return.is_in_pit(ball.global_position))


func test_fixed_ball_in_doorway_stops_the_hand_at_actual_contact() -> void:
	var lane := center.lane.controller
	var service := lane.accelerator
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var ball := service.door_target() as BowlingBall
	_stop_return_pair()
	await _at_rear()
	await _look_at(ComponentRegistry.world_aabb(AcceleratorJam.DOOR).get_center())
	await _open_ball_door()
	var obstacle := BowlingBall.create(14)
	center.lane.add_child(obstacle)
	obstacle.freeze = true
	obstacle.global_position = center.lane.ball_return.channels[0].door_bend(0)[1]
	await wait_physics_frames(3)
	var start := ball.global_position
	await _left_button(true)
	assert_same(_hand().held, ball)
	await _move_mouse(Vector2.DOWN * 500)
	assert_true(service._core_blocked())
	assert_true(service.lodged(ball))
	assert_lt(ball.global_position.z, start.z - 0.03)
	assert_almost_eq(ball.global_position.distance_to(obstacle.global_position), BowlingBall.DIAMETER_M, 0.005)
	obstacle.queue_free()
	await _move_mouse(Vector2.DOWN * 200)
	await _move_mouse(Vector2.RIGHT * 500)
	await _left_button(false)
	assert_false(service.blocked())


func test_deep_ball_still_has_to_come_out_before_the_pin() -> void:
	var lane := center.lane.controller
	var service := lane.service_for(3)
	var feed := center.lane.ball_return
	var pin := StuckObject.build_debris("pin")
	center.lane.add_child(pin)
	pin.global_transform = Transform3D(Basis(Vector3.RIGHT, PI * 0.5), service._drum + Vector3.BACK * 1.35)
	pin.gravity_scale = 0.0
	pin.collision_mask = 0
	await wait_physics_frames(65)
	assert_same(service._wedged, pin)
	assert_true(feed.feed_spare(4))
	var ball := feed._spares[3].ball
	assert_true(await wait_until(func() -> bool: return lane.second_pair.link.blocked(), 7.0))
	_stop_return_pair(3)
	await _at_rear(3)
	await _look_at(service.door_aim(1))
	await _open_ball_door()
	assert_same(service.door_target(), ball)
	await _left_button(true)
	assert_same(_hand().held, ball, _interaction().last_blocked_reason)
	await _move_mouse(Vector2.DOWN * 850)
	await _move_mouse(Vector2.LEFT * 800)
	await _left_button(false)
	assert_false(feed.guides(ball))
	assert_false(service.lodged(ball))
	assert_same(service.door_target(), service.jammed_pin())
	await _look_at(service.door_aim(1))
	await _press(&"interact")
	assert_same(_hand().held, pin, _interaction().last_blocked_reason)


## Kyle, 2026-12-25: a stuck pin gives no BA by itself.
func test_a_restart_with_only_the_pin_left_runs_without_ba() -> void:
	assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 72, "BA", true, GameSession.BA_PIN_JAM), "")
	var lane := center.lane.controller
	var service := lane.accelerator
	var link := lane.machine_pair(1).link
	assert_true(await wait_until(func() -> bool: return lane.displayed_code() == "BA", 15.0))
	var pin := service.wedged_pin()
	var ball := service.pin_contact() as BowlingBall
	assert_not_null(ball)
	assert_string_contains(MechanicUiText.ba_retry_effect(lane, 1), "retries the return")
	# Lift the ball out. The pin keeps lying where it is.
	ball.freeze = true
	ball.collision_layer = 0
	ball.global_position = Vector3(3.0, 1.0, -21.0)
	await wait_physics_frames(65)
	assert_same(service.wedged_pin(), pin)
	assert_false(link.blocked())
	assert_true(MechanicUiText.ba_pin_alone(lane, 1))
	assert_string_contains(MechanicUiText.ba_retry_effect(lane, 1), "with the pin inside")
	for number: int in [1, 2]:
		if lane.machine_state(number) != &"running":
			assert_true(lane.request_restart(number), "lane %d" % number)
	await wait_physics_frames(900)
	assert_same(service.wedged_pin(), pin)
	assert_eq(lane.displayed_code(1), "")
	assert_eq(lane.displayed_code(2), "")
	assert_eq(lane.machine_state(1), &"running")
	assert_eq(MechanicUiText.machine_status(lane, 1), "Running · Pin still in the accelerator")
	assert_eq(str(lane.machine(1).store.get_field(&"ball_accelerator.assembly", &"obstruction")), "pin")
	for number: int in [1, 2]:
		assert_eq(lane.verification_status(number), &"pending", "lane %d" % number)
		assert_eq(JamGuidance.case_lane(lane, number), number, "the screen keeps pointing at the pin")
		assert_string_contains(JamGuidance.next_action(lane, number), "Pin still in the accelerator   ·   Lanes 01/02")
	_stop_return_pair()
	await wait_physics_frames(5)
	assert_string_contains(JamGuidance.next_action(lane, 1), "Pin still in the accelerator")
	var faults := (UiRoot.find(get_tree()).panel("workstation") as Workstation).panels[4] as StationPanel
	assert_eq(faults.rail_status(), UiTheme.MAINTENANCE, "the Faults panel does not call the pair clear")
	for number: int in [1, 2]:
		assert_eq(center.controls.operate(ComponentRegistry.mounted_id(OperatorControls.STOP_RUN, number)), "")
	await wait_physics_frames(5)
	assert_eq(MechanicUiText.machine_status(lane, 1), "Pin in accelerator · SET or RESET to run")
	service._servicing = true # As after a look through the mini door.
	assert_true(lane.can_request_restart(2), lane.set_blocker(2))
	assert_true(lane.request_restart(2))
	assert_true(lane.request_restart(1))
	await wait_physics_frames(60)
	assert_eq(lane.machine_state(1), &"running", "a second start with the pin inside")
	assert_eq(lane.displayed_code(1), "")
	assert_eq(lane.verification_status(1), &"pending")
	assert_eq(center.session.set_level(&"intermediate"), "")
	assert_eq(MechanicUiText.machine_status(lane, 1), "Running · BA repair not verified", "no cause is confirmed")
	assert_eq(center.session.set_level(&"beginner"), "")
	_stop_return_pair()
	assert_true(lane.interact(ACCELERATOR, &"clear_obstruction").validated)
	pin.queue_free()
	await wait_physics_frames(30)
	assert_string_contains(JamGuidance.next_action(lane, 1), "Pin out")


func test_a_second_pin_cannot_be_grabbed_through_the_ball() -> void:
	assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 72, "BA", true, GameSession.BA_PIN_JAM), "")
	var service := center.lane.controller.accelerator
	var deck := center.lane.deck
	var second := deck.free_distributor_pin()
	deck.take_carried_pin(second)
	var axis := Basis(Vector3.RIGHT, PI * 0.5)
	var at := service.jammed_pin().global_position + Vector3.BACK * Pin.HEIGHT_M
	second.release_at(Transform3D(axis, at - axis.y * Pin.HEIGHT_M * 0.5), Pin.State.OUT_OF_PLAY)
	assert_true(service.in_pin_channel(at))
	assert_string_contains(_hand().refusal({"collider": second}), "ball")
	var loose := StuckObject.build_debris("pin")
	center.lane.add_child(loose)
	loose.global_position = at
	assert_string_contains(_hand().refusal({"collider": loose}), "ball")
	loose.global_position = service._mouth
	assert_eq(_hand().refusal({"collider": loose}), "", "a reachable pin in front remains available")


func test_cancelled_pull_leaves_the_real_ball_in_front_of_the_pin() -> void:
	assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 72, "BA", true, GameSession.BA_PIN_JAM), "")
	var lane := center.lane.controller
	var service := lane.accelerator
	var ball := center.lane.ball
	var pin := service.jammed_pin()
	_stop_return_pair()
	await _at_rear()
	await _look_at(service.door_aim(0))
	await _open_ball_door()
	var start := ball.global_position
	await _left_button(true)
	await _move_mouse(Vector2.DOWN * 40)
	assert_lt(ball.global_position.z, start.z - 0.04)
	assert_false(lane.pair.link.blocked())
	var released := ball.global_position
	_hand().cancel_pull()
	await _left_button(false)
	assert_false(ball.freeze)
	assert_lt(ball.global_position.distance_to(released), 0.01)
	assert_same(service.door_target(), ball)
	assert_same(service.jammed_pin(), pin)
	assert_ne(service.pin_contact(), ball)
	assert_false(lane.pair.link.blocked())
	assert_false(lane.interact(ACCELERATOR, &"clear_obstruction").allowed)


func test_ball_in_the_bend_cannot_hide_the_contact_ball_from_the_removal_order() -> void:
	assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 72, "BA", true, GameSession.BA_PIN_JAM), "")
	var lane := center.lane.controller
	var service := lane.accelerator
	var feed := center.lane.ball_return
	var pin := service.jammed_pin()
	var first := center.lane.ball
	_stop_return_pair()
	var incoming := BowlingBall.create(10)
	center.lane.add_child(incoming)
	incoming.global_position = service._channel.door_bend(0)[1]
	feed.restore_loose(1, incoming, {"side": 0, "reached": PairReturn.ENTRY_POINT + 1, "outlet": feed.rack_point.z})
	await _at_rear()
	await _look_at(service.door_aim(0))
	await _open_ball_door()
	assert_same(service.waiting_ball(), incoming)
	assert_eq(service.ball_count(), 2)
	assert_string_contains(_prompt(), "2 balls")
	assert_same(service.door_target(), incoming)
	assert_false(lane.interact(ACCELERATOR, &"clear_obstruction").allowed)
	if service.stuck_pin() == null:
		return
	await _drag_back(incoming)
	assert_same(service.door_target(), first)
	assert_same(service.stuck_pin(), pin)
	await _look_at(first.global_position)
	await _drag_back(first)
	assert_same(service.door_target(), pin)


func test_both_balls_in_front_of_a_pin_come_out_first_after_reload() -> void:
	assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 72, "BA", true, GameSession.BA_PIN_JAM), "")
	var lane := center.lane.controller
	var service := lane.accelerator
	lane.clock_running = false
	lane.advance_clock(4.0)
	assert_true(lane.pair.link.thermal_open())
	assert_not_null(service.stuck_pin())
	assert_same(service.waiting_ball(), center.lane.ball)
	var extra := BowlingBall.create(10)
	center.lane.add_child(extra)
	service.lodge(extra, true)
	var saved: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_true(lane.load_save(saved))
	await wait_physics_frames(5)
	assert_eq(service._pending.size(), 1)
	assert_same(service.waiting_ball(), center.lane.ball)
	if service._pending.is_empty():
		return
	extra = service._pending.front()
	assert_eq(extra.weight_lb, 10)
	_stop_return_pair()
	await _at_rear()
	var pin := service.stuck_pin()
	var delivery := center.lane.ball
	assert_lt(extra.global_position.z, delivery.global_position.z)
	assert_lt(delivery.global_position.z, pin.global_position.z)
	assert_same(service.door_target(), extra)
	assert_string_contains(_jam_text().to_lower(), "ball")
	assert_string_contains(_jam_text().to_lower(), "first")
	await _look_at(ComponentRegistry.world_aabb(AcceleratorJam.DOOR).get_center())
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	assert_string_contains(_prompt(), "2 balls")
	assert_false(lane.interact(ACCELERATOR, &"clear_obstruction").allowed, "the menu cannot reach past a ball")
	assert_same(service.stuck_pin(), pin)
	if service.door_target() != extra:
		return
	assert_false(_hand().grab({"collider": delivery}).is_empty(), "the nearer ball blocks the delivery")
	await _drag_back(extra)
	assert_same(service.stuck_pin(), pin)
	assert_true(lane.pair.link.blocked(), "the delivery still presses on the pin")
	assert_same(service.door_target(), delivery)
	await _look_at(delivery.global_position)
	assert_string_contains(_prompt(), "Hold left mouse")
	await _drag_back(delivery)
	assert_false(lane.pair.link.blocked())
	assert_same(service.door_target(), pin)
	assert_eq(lane.physical_field(ACCELERATOR, &"obstruction"), "pin")
	await _look_at(pin.global_position)
	await _press(&"interact")
	assert_null(service.stuck_pin(), _interaction().last_blocked_reason)
	assert_true(_hand().holding_pin())
	assert_false(service._core_blocked())
	assert_null(service.door_target())


func test_grip_clears_either_drum_guide_after_an_off_center_impact() -> void:
	var pair := center.lane.ball_return.channels[1]
	_stop_return_pair(3)
	await _at_rear(3)
	pair.open_by_hand(1)
	await wait_physics_frames(36)
	assert_true(pair.held_open())
	var ball := BowlingBall.create(12)
	center.lane.add_child(ball)
	for offset: float in [-0.0007, 0.0007]:
		var start := Vector3(pair.axis_x + offset, -0.198, pair.head_z - 1.077)
		ball.launch(start, Vector3.ZERO, Vector3.ZERO)
		await wait_physics_frames(2)
		var pull := AcceleratorJam.BallPull.new()
		assert_true(pull.prepare(pair, ball))
		pull.advance(Vector2.DOWN * 500, _player().eye)
		for frame: int in 100:
			await get_tree().physics_frame
			pull.advance(Vector2.ZERO, _player().eye)
		assert_false(ball.freeze)
		assert_true(pull.at_door(), "the sphere clears both supports")


func test_spare_that_meets_a_lodged_ball_inside_the_door_can_be_pulled_first() -> void:
	var lane := center.lane.controller
	var feed := center.lane.ball_return
	var service := lane.service_for(4)
	var gate := feed.channels[1]
	assert_true(feed.feed_spare(4))
	var recent := feed._spares[3].ball
	assert_true(lane.second_pair.inject_variant(1, "BA", "ball_in_accelerator"))
	var older := service.door_target() as BowlingBall
	assert_true(await wait_until(func() -> bool: return service.lodged(recent), 6.0), "the spare joins the physical jam")
	assert_false(feed.guides(recent))
	assert_false(feed.transport_moving(3))
	if not service.lodged(recent):
		return
	assert_false(recent.freeze, "a ball pressing into the queue remains a live rigid body")
	assert_false(older.freeze, "contact pushes the older ball directly")
	var front := older.global_position
	await wait_physics_frames(45)
	assert_gt(older.global_position.z, front.z, "the arriving sphere transfers momentum")
	assert_eq(gate.active_side, -1)
	assert_eq(service._pending.size(), 2)
	assert_same(service.door_target(), recent)
	assert_same(service._pending.front(), older)
	assert_true(feed.on_rack)
	assert_false(lane.accelerator.blocked())
	_stop_return_pair(3)
	await _at_rear(3)
	var door := ComponentRegistry.world_aabb(&"ball_return.ball_door@4").get_center()
	await _look_at(door)
	await _open_ball_door()
	assert_eq(gate.active_side, 1)
	assert_string_contains(_prompt(), "2 balls")
	assert_string_contains(_jam_text(), "2 balls")
	await _drag_back(recent)
	assert_same(service.door_target(), older)
	assert_true(service._core_blocked())
	assert_string_contains(_jam_text(), "1 ball left")
	await _look_at(door)
	assert_true(gate.held_open())
	assert_string_contains(_prompt(), "Hold left mouse")
	await _drag_back(older)
	assert_false(service.blocked())
	assert_false(service._core_blocked())
	assert_true(feed.on_rack)
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	assert_false(service.door_open())


func test_power_cut_inside_the_bend_still_offers_the_incoming_ball_first(reload: Variant = use_parameters([false, true])) -> void:
	var lane := center.lane.controller
	var feed := center.lane.ball_return
	var service := lane.service_for(3)
	var gate := feed.channels[1]
	assert_true(feed.feed_spare(4))
	var trip := feed._spares[3] as BallReturn
	var recent := trip.ball
	assert_true(lane.second_pair.inject_variant(1, "BA", "ball_in_accelerator"))
	var older := service.door_target() as BowlingBall
	for frame in 650:
		await get_tree().physics_frame
		if gate.admitting(recent) and absf(recent.global_position.x - gate.axis_x) < 0.10:
			break
	assert_true(gate.admitting(recent))
	assert_eq(center.controls.operate(&"safety_controller.main_power_switch@3"), "")
	assert_false(feed.pair_stopped(3))
	_stop_return_pair(3)
	if reload:
		var at := recent.global_position
		var velocity := recent.linear_velocity
		var saved: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
		assert_true(lane.load_save(saved))
		assert_eq(service.ball_count(), 2, "the guide and the jam survive the shutdown")
		recent = service.waiting_ball()
		assert_not_null(recent)
		if recent == null:
			return
		assert_true(gate.admitting(recent), "the door must not reload through the ball in the bend")
		assert_true(gate.entrance_occupied(1))
		assert_almost_eq(recent.global_position, at, Vector3.ONE * 0.0001)
		assert_almost_eq(recent.linear_velocity, velocity, Vector3.ONE * 0.0001)
		await wait_physics_frames(5)
		assert_lt(recent.global_position.distance_to(at), 0.035, "the coasting ball receives no kick from the panel")
		older = service._pending.front()
	await _at_rear(3)
	assert_true(feed.guides(recent))
	assert_same(service.waiting_ball(), recent)
	assert_same(service.door_target(), recent)
	assert_same(service._pending.front(), older)
	await _look_at(ComponentRegistry.world_aabb(&"ball_return.ball_door@4").get_center())
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	assert_true(gate.held_open())
	assert_string_contains(_prompt(), "2 balls")
	if not reload:
		assert_true(gate.entrance_occupied(1))
		assert_false("[R] Close" in _prompt(), "the occupied panel cannot close through the delivery")
	else:
		var start := recent.global_position
		await _left_button(true)
		await _move_mouse(Vector2.DOWN * 100)
		await _move_mouse(Vector2.LEFT * 80)
		await _left_button(false)
		assert_false(_hand().is_holding())
		assert_same(service.door_target(), recent)
		assert_true(feed.guides(recent), "a partially withdrawn delivery remains on the unpowered guide")
		var released := recent.global_position
		assert_gt(released.distance_to(start), 0.1)
		var saved: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
		assert_true(lane.load_save(saved))
		await wait_physics_frames(5)
		assert_false(_hand().is_holding())
		assert_false(service.door_open())
		assert_eq(service.ball_count(), 2)
		recent = service.waiting_ball()
		assert_not_null(recent)
		if recent == null:
			return
		assert_almost_eq(recent.global_position, released, Vector3(0.01, 0.035, 0.01))
		assert_ne(_hand().grab({"collider": recent}), "")
		older = service._pending.front()
		await _at_rear(3)
		await _look_at(ComponentRegistry.world_aabb(&"ball_return.ball_door@4").get_center())
		await _press(&"operate_machine")
		await wait_physics_frames(36)
	await _drag_back(recent)
	assert_false(feed.guides(recent))
	assert_same(service.door_target(), older)
	assert_true(service._core_blocked())
	assert_true(service.door_open())


func test_one_open_door_serves_every_ball_in_order_of_reach(count: Variant = use_parameters([3, 4])) -> void:
	var lane := center.lane.controller
	var service := lane.accelerator
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var deep := service.door_target() as BowlingBall
	var near_ball := BowlingBall.create(16)
	var middle := BowlingBall.create(10)
	center.lane.add_child(near_ball)
	center.lane.add_child(middle)
	service.lodge(near_ball)
	service.lodge(middle)
	var queue: Array[BowlingBall] = [middle, near_ball, deep]
	if count == 4:
		var fourth := BowlingBall.create(8)
		center.lane.add_child(fourth)
		service.lodge(fourth)
		queue.push_front(fourth)
	_stop_return_pair()
	await _at_rear()
	var door := ComponentRegistry.world_aabb(AcceleratorJam.DOOR).get_center()
	await _look_at(door)
	await _open_ball_door()
	await wait_physics_frames(120)
	assert_eq(service._pending.size(), count, "the swinging door cannot eject a ball")
	for ball: BowlingBall in queue:
		assert_same(service.door_target(), ball)
		assert_true(service.door_open())
		await _look_at(door)
		if count > 1:
			assert_string_contains(_prompt(), "%d balls" % count)
		await _drag_back(ball)
		count -= 1
		assert_eq(service._core_blocked(), count > 0)
		assert_false(_hand().is_holding())
		await wait_physics_frames(15)
	assert_string_contains(_prompt(), "R] Close")
	await _press(&"operate_machine")
	await wait_physics_frames(36)
	assert_false(service.door_open())
	assert_false(service.blocked())


func test_two_ball_training_allows_another_pull_after_releasing_over_the_band(number: Variant = use_parameters([1, 2])) -> void:
	assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 72, "BA", true, GameSession.BA_TWO_BALL_JAM), "")
	var lane := center.lane.controller
	var service := lane.accelerator
	lane.clock_running = false
	lane.advance_clock(4.0)
	assert_true(lane.pair.link.thermal_open())
	var first := center.lane.ball
	var second: BowlingBall = service._pending.front()
	_stop_return_pair()
	await _at_rear()
	var door := ComponentRegistry.world_aabb(ComponentRegistry.mounted_id(AcceleratorJam.DOOR, number)).get_center()
	await _look_at(door)
	await _open_ball_door()
	await _left_button(true)
	assert_same(_hand().held, first)
	await _move_mouse(Vector2.DOWN * 500)
	await _move_mouse(Vector2.RIGHT * (240 if number == 1 else -240))
	await _left_button(false)
	assert_false(first.freeze)
	assert_false(service.lodged(first))
	await wait_physics_frames(90)
	assert_same(service.door_target(), second)
	await _look_at(door)
	await _drag_back(second)
	assert_false(service.blocked())
	assert_false(service._core_blocked())
	assert_false(first.freeze)
	assert_gte(first.global_position.distance_to(second.global_position), BowlingBall.DIAMETER_M - 0.002)


## The mechanic already aims at door 03 when the bolt of door 04 lets go. Until the ball is in
## the doorway, the hand takes the swing over: leaf 04 goes back to its stop.
func test_aimed_ba_door_takes_over_a_release_that_has_just_begun() -> void:
	var feed := center.lane.ball_return
	var channel := feed.channels[1]
	await _at_rear(3)
	await _look_at(ComponentRegistry.world_aabb(&"ball_return.ball_door@3").get_center())
	assert_true(feed.feed_spare(4))
	var spare := feed._spares[3].ball
	assert_true(await wait_until(func() -> bool: return channel.admitting(spare), 5.0))
	assert_eq(center.controls.operate(&"nexgen.stop_run_switch@4"), "")
	assert_eq(center.controls.operate(&"nexgen.stop_run_switch@3"), "")
	assert_eq(channel.active_side, 1, "the leaf of lane 04 has begun to swing")
	assert_false(channel.entrance_occupied(1), "the ball is not in the doorway yet")
	await _press(&"operate_machine")
	await wait_physics_frames(40)
	assert_eq(channel.active_side, 0, _interaction().last_blocked_reason)
	assert_true(channel.held_open(0))
	assert_eq(channel._open[1], 0.0, "leaf 04 is back at its stop")
	assert_false(spare.freeze)
	assert_true(feed.guides(spare))
	assert_true(channel.waits_outside(spare.global_position), "the ball stays on its own side")
	assert_true(await wait_until(func() -> bool:
		return spare.linear_velocity.length() < 0.001 and spare.angular_velocity.length() < 0.01, 4.0))
	await _look_at(ComponentRegistry.world_aabb(&"ball_return.ball_door@4").get_center())
	await _press(&"operate_machine")
	await wait_physics_frames(60)
	assert_eq(channel.active_side, 1)
	assert_true(channel.held_open(1))
	await _drag_back(spare)
	assert_false(feed.guides(spare))
