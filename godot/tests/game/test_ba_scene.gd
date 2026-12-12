extends GutTest
## BA (GS-TS-47-902739-000 p.6-12: "BALL ACCELERATOR - Thermal protection activated or accelerator
## cable not connected"; cause item 2: "Accelerator (AS) cable broken or disconnected") and the
## removable ladder, on the real main scene, with the core's
## clock driven by the game clock from the physics steps (LaneController). The core decides every state:
## - the ladder (RearLadder) picked up in both hands, refused where it does not stand (into
##   the machine), laid flat off the walkway, disabled while detached and remounted on reset;
## - ball jam: both physical balls removed after STOP, isolation and ladder removal. Restore the
##   ladder, restart the pair, verify the case and deliver again.
## - pin jam: grab after STOP. Both lanes off for 5 s and on again (AcceleratorLink).
## - item 2 (AS cable): unplugged, its plug hangs out of the socket and is plugged back by hand
##   (connect through the core); broken, the cut is shown and the core's replace repairs it.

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
	for action: StringName in [&"interact", &"crouch", &"move_forward"]:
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


## A training jam and the real delivery lodged behind it. Test actual E picks through the
## mechanic's camera, individual floor placements, pair restart and return to bowling.
func test_ba_ball_in_accelerator_cleared_by_hand() -> void:
	var lane: LaneController = center.lane.controller
	var service: AcceleratorJam = lane.accelerator
	var ladder: RearLadder = RearLadder.for_gap(get_tree(), 1)
	var delivery: BowlingBall = center.lane.ball
	var hud: MechanicHud = UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud
	await _force_on_ball("BA", "ball_in_accelerator")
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
	assert_string_contains(service.pickup_refusal(house), "main power")
	assert_eq(center.controls.set_main_power(false), "")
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
	for ball: BowlingBall in [house, delivery]:
		await _look_at(ball.global_position)
		assert_lte(_interaction().hit_distance(_interaction().hovered_hit), InteractionSystem.HAND_REACH_M)
		assert_eq(_interaction().hovered_hit.get("collider"), ball)
		assert_string_contains(hud.crosshair_view()["prompt"], "Pick Up Ball")
		await _press(&"interact")
		assert_string_contains(hud.crosshair_view()["prompt"], "clear rear floor")
		assert_eq(_hand().held, ball, "exact body in hand %s" % _hand().last_refusal)
		assert_true(service.blocked())
		assert_false(lane.interact(ACCELERATOR, &"clear_obstruction").allowed)
		assert_ne(center.controls.set_main_power(true), "")
		_player().set_look(PI / 2.0 if ball == house else -PI / 2.0, -0.15)
		await wait_physics_frames(25)
		await _press(&"interact")
		assert_false(_hand().is_holding(), "put down %s at %s" % [_hand().last_refusal, ball.global_position])
		assert_false(ball.freeze, "a free rigid body")
		assert_eq(service.blocked(), ball == house)
		assert_eq(str(lane.physical_field(ACCELERATOR, &"obstruction")), "ball" if ball == house else "none")
		await wait_physics_frames(15)
	assert_string_contains(center.controls.set_main_power(true), "ladder")
	await _walk_to_z(ladder.placement_grip().z + 0.60)
	await _look_at(ladder.placement_grip() + Vector3.BACK * (ladder.carry_span() * 0.5))
	await _press(&"interact")
	assert_true(ladder.carried)
	await _walk_to_z(ladder.foot_approach().z)
	Input.action_release(&"crouch")
	await wait_physics_frames(30)
	await _press(&"interact")
	assert_true(ladder.is_home(), _hand().last_refusal)
	assert_eq(center.controls.set_main_power(true), "")
	assert_eq(center.controls.operate(OperatorControls.PHOTOSENSOR_RESTART), "")
	assert_eq(center.controls.operate(OperatorControls.SAFETY_RESTART), "")
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	await wait_physics_frames(10)
	assert_eq(lane.machine_state(), &"running")
	assert_eq(center.controls.operate(OperatorControls.PARTNER_STOP_RUN), "")
	assert_eq(center.controls.operate(OperatorControls.PARTNER_STOP_RUN), "")
	assert_eq(lane.partner_machine_state(), &"running")
	assert_eq(lane.verification_status(), &"passed")
	_player().global_position = _player().bowler_spot()
	await wait_physics_frames(10)
	assert_eq(_player().set_role(PlayerController.ROLE_BOWLER), "")
	assert_true(center.lane.ball_return.on_rack)
	assert_eq(center.lane.ball, delivery)
	assert_true(is_instance_valid(house))
	assert_ne(house.global_position, delivery.global_position)
	assert_true(await wait_until(center.lane.bowler.can_throw, 25.0, "ready after restart"))
	assert_true(center.lane.bowler.throw_ball(0.7))
	assert_true(await wait_until(func() -> bool: return center.lane.ball_return.on_rack, 20.0, "next ball returns"))


## A loose ball stalled at the rear channel raises the same BA as a training fault. A
## second obstruction joins that same case without spawning placeholder balls.
func test_ba_detects_real_bodies_and_cannot_be_reset() -> void:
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
		assert_eq(lane.displayed_code(), "BA")
		assert_eq(service._pending, free)
	assert_eq(center.controls.operate(OperatorControls.RESET), "")
	assert_eq(center.controls.operate(OperatorControls.PARTNER_RESET), "")
	# A CPU reset blanks its display but does not clear the physical obstruction.
	assert_eq(str(lane.physical_field(ACCELERATOR, &"obstruction")), "ball")
	assert_ne(lane.machine_state(), &"running")
	assert_true(center.lane.ball_return.on_rack)
	assert_false(lane.interact(ACCELERATOR, &"clear_obstruction").allowed)
	assert_eq(service._pending, free)
	assert_eq(service._house, free)


func test_ba_save_restores_lodged_delivery_and_parked_house_ball() -> void:
	var lane: LaneController = center.lane.controller
	var service: AcceleratorJam = lane.accelerator
	assert_true(lane.pair.inject_variant(LaneController.PARTNER, "BA", "ball_in_accelerator"))
	assert_eq(lane.accelerator_owner(), LaneController.PARTNER)
	var house: BowlingBall = service._pending.front()
	service.lodge(center.lane.ball)
	var ladder: RearLadder = RearLadder.for_gap(get_tree(), 1)
	assert_string_contains(service.pickup_refusal(house), "lane 2")
	assert_eq(center.controls.operate(OperatorControls.PARTNER_STOP_RUN), "")
	assert_eq(center.controls.set_main_power(false), "")
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	await _pick_up_ladder(ladder)
	await _move_ladder_aside(ladder)
	assert_true(await _reach_from_walkway(house.global_position, HandGrab.KIND_BALL))
	await _press(&"interact")
	assert_eq(_hand().held, house)
	assert_false(_hand().toss(), "a tossed ball would not be parked clear")
	assert_true(service.blocked())
	_player().set_look(-PI / 2.0, -0.15)
	await wait_physics_frames(26)
	await _press(&"interact")
	assert_false(_hand().is_holding())
	await wait_physics_frames(30)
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


## An already validated repair cannot authorize an obstructed restart. A loose ball can roll
## back in with the power off, even after the ladder has been refitted.
func test_ball_rolls_back_in_before_restart() -> void:
	var lane: LaneController = center.lane.controller
	var service: AcceleratorJam = lane.accelerator
	assert_true(lane.inject_variant("BA", "ball_in_accelerator"))
	var ball: BowlingBall = service._pending.front()
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	assert_eq(center.controls.set_main_power(false), "")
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
	assert_string_contains(center.controls.set_main_power(true), "balls", "cannot beat the sensor dwell time")
	await wait_seconds(1.0)
	assert_true(service.lodged(ball))
	assert_eq(service._house.size(), 1)
	assert_string_contains(center.controls.set_main_power(true), "balls")
	assert_false(lane.pair.power.main_power_on)
	ball.launch(rest, Vector3.ZERO, Vector3.ZERO)
	await wait_physics_frames(8)
	service.placed(ball)
	assert_eq(lane.sim.last_interaction, repair, "same repair step, no second validation")
	assert_eq(center.controls.set_main_power(true), "")


## Item 1, a pin stuck in the accelerator.
func test_ba_pin_in_accelerator_cleared_by_hand() -> void:
	await _stuck_cleared_by_hand("pin_in_accelerator", "pin")


## Item 2, the AS cable unplugged: its plug hangs out; plugged back by hand.
func test_ba_as_cable_plugged_back_by_hand() -> void:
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


func _stuck_cleared_by_hand(variant: String, kind: String) -> void:
	var lane: LaneController = center.lane.controller
	var view: PinsetterView = center.lane.view
	var interaction: InteractionSystem = _interaction()
	var ball_return: BallReturn = center.lane.ball_return
	var ladder: RearLadder = get_tree().get_first_node_in_group(RearLadder.GROUP) as RearLadder
	await _force_on_ball("BA", variant)
	assert_true(await wait_until(func() -> bool: return lane.displayed_code() == "BA", 10.0, "BA"), "BA displayed")
	var stuck: Node3D = view.stuck_object(ACCELERATOR)
	assert_not_null(stuck, "the %s is shown in the accelerator" % kind)
	assert_eq(str(stuck.get_meta(StuckObject.META_KIND, "")), kind)
	var box: AABB = ComponentRegistry.world_aabb(ACCELERATOR)
	var at: Vector3 = _center_of(stuck)
	assert_lt(at.distance_to(at.clamp(box.position, box.end)), 0.05, "in the accelerator")
	assert_true(await wait_until(func() -> bool: return ball_return.is_travelling() and ball_return.accelerator_failed(), 10.0, "ball held"), "the bowler's ball waits at the failed accelerator")
	await wait_seconds(1.0)
	assert_false(ball_return.on_rack, "it does not come back while the accelerator is off")
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	await _pick_up_ladder(ladder)
	await _move_ladder_aside(ladder)
	assert_true(await _reach_from_walkway(at, HandGrab.KIND_STUCK), "the %s under the dot within reach (%s %s at %s; eye %s; object %s)" % [kind, interaction.hovered_hit.get("collider"), interaction.hovered_hit.get("component_id"), interaction.hovered_hit.get("position"), _player().eye.global_position, at])
	await _press(&"interact")
	assert_false(interaction.last_result.allowed, "refused while running")
	assert_eq(interaction.last_result.component_id, ACCELERATOR)
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	await _press(&"interact")
	assert_true(interaction.last_result.allowed and interaction.last_result.validated, interaction.last_result.reason)
	assert_eq(_hand().held_kind, HandGrab.KIND_LOOSE, "the %s in the hand" % kind)
	assert_false(_hand().held is BowlingBall, "not the bowler's ball")
	assert_null(view.stuck_object(ACCELERATOR))
	_player().set_look(PI / 2.0, -0.5)
	await wait_physics_frames(3)
	await _press(&"interact")
	assert_false(_hand().is_holding(), "put down (%s)" % _hand().last_refusal)
	Input.action_release(&"crouch")
	await _both_lanes_off_5_s_then_on()
	assert_eq(lane.verification_status(), &"passed")
	assert_eq(lane.machine_state(), &"running")
	assert_true(await wait_until(func() -> bool: return ball_return.on_rack, 10.0, "ball back"), "the bowler's ball comes back to the rack")


# --- Helpers ---------------------------------------------------------------------------------------

## The BA clear on a GS-X pair (Kyle, field_experience; AcceleratorLink.OFF_CLEAR_MS): the playable
## lane is already at STOP for the repair; the partner lane (lane 2, one shared accelerator) goes to
## STOP too, both stay off 5 seconds on the game clock, then both go back to RUN.
func _both_lanes_off_5_s_then_on() -> void:
	var lane: LaneController = center.lane.controller
	assert_true(bool(lane.lane_view(LaneController.PLAYABLE)["stop_run_at_stop"]), "lane 1 at STOP")
	assert_eq(center.controls.operate(OperatorControls.PARTNER_STOP_RUN), "")
	assert_true(bool(lane.lane_view(LaneController.PARTNER)["stop_run_at_stop"]), "lane 2 at STOP")
	await wait_seconds(5.5)
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	assert_eq(center.controls.operate(OperatorControls.PARTNER_STOP_RUN), "")
	assert_eq(lane.lane_view(LaneController.PARTNER)["machine_state"], &"running", "lane 2 runs again")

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
func _reach_from_walkway(target: Vector3, kind: StringName) -> bool:
	var interaction: InteractionSystem = _interaction()
	for spot: Vector2 in [Vector2(0.95, -20.7), Vector2(0.95, -20.85), Vector2(0.75, -20.7), Vector2(1.1, -20.7), Vector2(0.95, -21.0)]:
		await _stand_at(Vector3(spot.x, 0.0, spot.y), 0.0)
		Input.action_press(&"crouch")
		await wait_physics_frames(50)
		for nudge: Vector3 in [Vector3.ZERO, Vector3(0.05, 0.0, 0.0), Vector3(-0.05, 0.0, 0.0), Vector3(0.0, 0.05, 0.0), Vector3(0.0, 0.0, 0.05), Vector3(0.0, 0.0, -0.05)]:
			await _look_at(target + nudge)
			if HandGrab.kind_of(interaction.hovered_hit) == kind and interaction.hit_distance(interaction.hovered_hit) <= InteractionSystem.HAND_REACH_M:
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
