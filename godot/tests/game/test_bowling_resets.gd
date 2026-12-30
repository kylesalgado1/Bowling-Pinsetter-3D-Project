extends GutTest
## A lane reset (a new session or a loaded save, EventBus.lane_reset) and the throws around it, on
## the real lane scene:
## - a cycle stopped in its detection stroke does not resume into the reset lane (no stray sweep);
## - a save of a completed game loads with a full rack on the deck;
## - no throw after the tenth frame, not even a premature one (Center Operations);
## - pins that were not on the deck when the ball was released are never scored as knocked down;
## - a reset during the approach cancels the throw (no ball released into the new lane).

const MAX_DELIVERY_S: float = 20.0
const MAX_CYCLE_S: float = 40.0
const TABLE: StringName = &"table.assembly"
const SWEEP: StringName = &"sweep.assembly"
## Pins 7 and 10 standing (bits 6 and 9).
const SEVEN_TEN: int = (1 << 6) | (1 << 9)

var lane: BowlingLane = null
var recorded: Array = []
var released: int = 0


func before_each() -> void:
	ComponentRegistry.clear()
	recorded = []
	released = 0
	EventBus.delivery_recorded.connect(_on_delivery_recorded)
	EventBus.ball_released.connect(_on_ball_released)


func after_each() -> void:
	EventBus.delivery_recorded.disconnect(_on_delivery_recorded)
	EventBus.ball_released.disconnect(_on_ball_released)
	lane = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)


func _start(mode: StringName) -> void:
	Config.set_game_mode(mode)
	lane = BowlingLane.new()
	add_child_autofree(lane)
	await wait_physics_frames(3)


func _on_delivery_recorded(frame: int, ball: int, pinfall: int, foul: bool, next_mask: int, game_over: bool) -> void:
	recorded.append({"frame": frame, "ball": ball, "pinfall": pinfall, "foul": foul, "next_mask": next_mask, "game_over": game_over})


func _on_ball_released(_ball_id: StringName, _weight: float) -> void:
	released += 1


## The lane's save with a completed game: twelve strikes.
func _completed_game_save() -> Dictionary:
	var save: Dictionary = lane.controller.to_save()
	var strikes: Array = []
	for i: int in 12:
		strikes.append({"before": 1023, "after": 0, "foul": false})
	save["deliveries"] = strikes
	return save


func _gripped_count() -> int:
	var count: int = 0
	for pin: Pin in lane.deck.pins:
		if pin.state == Pin.State.GRIPPED:
			count += 1
	return count


func test_reset_during_a_stopped_detect_stroke_starts_no_sweep() -> void:
	await _start(Config.MODE_FREE_BOWLING)
	var driver: MotionDriver = lane.view.driver
	lane.deck.reset_all(SEVEN_TEN)
	await wait_physics_frames(2)
	assert_eq(lane.deck.standing_mask(), SEVEN_TEN)
	lane.cycle.run_cycle(SEVEN_TEN)
	assert_true(await wait_until(func() -> bool: return driver.is_active(TABLE, &"lower_to_detect"), MAX_CYCLE_S, "the detection stroke starts"), "the detection stroke starts")
	# The machine stops before the tongs grip: the cycle waits inside its detection stroke.
	EventBus.stop_run_changed.emit(false)
	assert_ne(lane.controller.machine_state(), &"running")
	assert_lt(driver.motion_time(TABLE, &"lower_to_detect"), PinDeck.DETECT_GRIP_TIME, "stopped before the grip")
	await wait_seconds(0.5)
	assert_true(lane.cycle.running, "the stopped cycle holds")
	# A new session on the same lane (the menu, or a loaded save): lane_reset.
	lane.controller.start_lane(Config.rng_seed, Config.game_mode)
	await wait_physics_frames(5)
	assert_eq(lane.controller.machine_state(), &"running")
	assert_false(lane.cycle.running, "the old cycle is dropped")
	assert_false(driver.is_active(SWEEP, &"sweep_once"), "no sweep left over from the old cycle (%s)" % [driver.active_motions()])
	assert_false(driver.is_active(TABLE, &"detector_return"))
	assert_eq(_gripped_count(), 0, "no pin gripped by the old cycle")
	await wait_seconds(3.0)
	assert_eq(lane.deck.standing_mask(), 1023, "the new rack stays on the deck")
	assert_true(lane.cycle.is_ready())


func test_loading_a_completed_game_sets_a_full_rack() -> void:
	await _start(Config.MODE_FREE_BOWLING)
	assert_true(lane.controller.load_save(_completed_game_save()))
	assert_true(lane.controller.scoring.is_complete())
	await wait_physics_frames(10)
	assert_eq(lane.deck.standing_mask(), 1023, "the game-over cycle always leaves a full rack")
	# The next game starts on the rack the deck holds.
	assert_true(lane.controller.new_game())
	assert_eq(lane.deck.standing_mask(), lane.controller.scoring.expected_standing_mask())


func test_head_first_pin_enters_the_pit_before_its_base_reaches_the_band() -> void:
	await _start(Config.MODE_FREE_BOWLING)
	var deck: PinDeck = lane.deck
	var pin: Pin = deck.pins[0]
	var edge: Vector3 = Vector3(0.0, deck.deck_y, deck.pit_edge_z)
	var inverted := Basis(Vector3.RIGHT, PI)
	var start := Transform3D(inverted, edge + Vector3(0.0, 0.20, -0.50))
	pin.release_at(start)
	deck._collect_pit_pins()
	assert_eq(pin.state, Pin.State.PIT, "entirely past the edge but still dropping")
	assert_eq(pin.global_transform, start, "the pit sensor cannot reposition a falling pin")
	assert_false(deck._on_path.has(pin))
	var landed := false
	var turned := false
	var previous := pin.global_position
	var largest_step := 0.0
	for tick: int in 3 * Engine.physics_ticks_per_second:
		await get_tree().physics_frame
		largest_step = maxf(largest_step, previous.distance_to(pin.global_position))
		previous = pin.global_position
		if not landed and pin.get_colliding_bodies().has(deck.belts._sheet):
			landed = true
			assert_gt(pin.global_position.y, deck.deck_y, "the head reaches the rubber ahead of the base")
			assert_lt(pin.global_basis.y.y, -0.9)
			assert_false(pin.freeze)
		if landed and absf(pin.global_basis.y.y) < 0.25:
			turned = true
			break
	assert_true(landed, "the original pin contacts the moving rubber")
	assert_true(turned, "the head catches and the body rolls onto its side")
	assert_lt(largest_step, 0.06, "no jump to a prescribed belt pose")
	assert_false(pin.freeze)
	assert_lt(pin.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5).z, start.origin.z)


func test_deadwood_over_the_rear_edge_stays_free_until_band_contact() -> void:
	await _start(Config.MODE_FREE_BOWLING)
	var deck := lane.deck
	var pin := deck.pins[0]
	var lip := Vector3(0, deck.deck_y + 0.064, deck.pit_edge_z - 0.008)
	# A base past the edge is not enough if the mass is still on deck.
	pin.release_at(Transform3D(Basis(Vector3.RIGHT, PI / 2.0), lip))
	deck._collect_pit_pins()
	assert_eq(pin.state, Pin.State.DECK)
	var past := Transform3D(Basis(Vector3.RIGHT, -PI / 2.0), lip)
	pin.release_at(past)
	deck._collect_pit_pins()
	assert_eq(pin.state, Pin.State.PIT)
	assert_false(pin.freeze)
	assert_eq(pin.global_transform, past)
	assert_false(deck._on_path.has(pin))
	# A rebound is deadwood again and cannot score as a standing pin.
	pin.global_position.z = deck.pit_edge_z + 0.30
	deck._collect_pit_pins()
	assert_eq(pin.state, Pin.State.DECK)
	assert_eq(pin.spot, 0)


func test_no_premature_throw_after_the_tenth_frame() -> void:
	await _start(Config.MODE_CENTER_OPERATIONS)
	assert_true(lane.bowler.allow_premature)
	assert_true(lane.bowler.can_throw(), "center operations: a throw is allowed during a game")
	assert_true(lane.controller.load_save(_completed_game_save()))
	await wait_physics_frames(3)
	assert_true(lane.bowler.allow_premature, "the save kept center operations")
	assert_true(lane.controller.scoring.is_complete())
	assert_false(lane.bowler.can_throw(), "no throw after the tenth frame, premature or not")
	assert_false(lane.bowler.throw_ball(0.7))
	assert_true(lane.controller.new_game())
	assert_true(lane.bowler.can_throw(), "a new game accepts throws again")


func test_pins_not_on_the_deck_at_release_are_not_scored() -> void:
	await _start(Config.MODE_CENTER_OPERATIONS)
	# The deck is empty (the rack is still in the machine) while Scoring expects a full rack.
	lane.deck.reset_all(0)
	await wait_physics_frames(2)
	assert_eq(lane.deck.standing_mask(), 0)
	lane.bowler.set_stance(0.0, 4.4)
	lane.bowler.set_aim(0.0)
	lane.bowler.set_spin(0.0)
	assert_true(lane.bowler.throw_ball(0.9))
	assert_true(await wait_until(func() -> bool: return recorded.size() == 1, MAX_DELIVERY_S, "delivery scored"), "delivery scored")
	assert_eq(recorded.size(), 1)
	assert_eq(lane.controller.last_delivery_error, "")
	assert_eq(int(recorded[0]["pinfall"]), 0, "the ball knocked down no pin: none stood on the deck")
	assert_eq(lane.controller.deliveries[0], {"before": 1023, "after": 1023, "foul": false})
	# The cycle sets the rack the next ball expects.
	assert_true(await wait_until(func() -> bool: return not lane.cycle.running and lane.ball_return.on_rack, MAX_CYCLE_S, "cycle and ball return"), "cycle and ball return")
	assert_eq(lane.deck.standing_mask(), lane.controller.scoring.expected_standing_mask())


func test_premature_ball_while_pins_are_gripped_scores_no_pinfall() -> void:
	await _start(Config.MODE_CENTER_OPERATIONS)
	var controller: LaneController = lane.controller
	# Ball 1 left pins 7 and 10 (scored straight through Scoring, the deck set to match).
	assert_true(controller.scoring.record_delivery(1023, SEVEN_TEN, false))
	lane.deck.reset_all(SEVEN_TEN)
	await wait_physics_frames(2)
	# The respot cycle grips them; the operator stops the machine with the pins held in the table.
	lane.cycle.run_cycle(SEVEN_TEN)
	assert_true(await wait_until(func() -> bool: return _gripped_count() == 2, MAX_CYCLE_S, "pins 7 and 10 gripped"), "pins 7 and 10 gripped")
	EventBus.stop_run_changed.emit(false)
	assert_ne(controller.machine_state(), &"running")
	assert_eq(lane.deck.standing_mask(), 0, "no pin stands on the deck")
	# A premature ball (allowed in center operations) rolls into the lowered guard.
	assert_true(lane.bowler.throw_ball(0.8))
	assert_true(await wait_until(func() -> bool: return recorded.size() == 1, MAX_DELIVERY_S, "premature delivery scored"), "premature delivery scored")
	assert_eq(recorded.size(), 1)
	assert_eq(controller.last_delivery_error, "")
	assert_eq([int(recorded[0]["frame"]), int(recorded[0]["ball"])], [1, 2])
	assert_eq(int(recorded[0]["pinfall"]), 0, "the gripped pins are not a spare")
	assert_eq(controller.scoring.frame_score(1), 8, "an open frame: 8 and a miss")


func test_reset_during_the_approach_cancels_the_throw() -> void:
	await _start(Config.MODE_FREE_BOWLING)
	assert_true(lane.bowler.throw_ball(0.7))
	await wait_physics_frames(20)
	assert_true(lane.bowler.delivering, "still in the approach")
	assert_eq(released, 0)
	lane.controller.start_lane(Config.rng_seed, Config.game_mode)
	await wait_seconds(1.5)
	assert_eq(released, 0, "no ball released into the reset lane")
	assert_false(lane.bowler.delivering)
	assert_true(lane.ball_return.on_rack)
	assert_true(lane.ball.freeze, "the ball rests on the rack")
	assert_almost_eq(lane.ball.global_position, lane.ball_return.rack_point, Vector3(0.01, 0.01, 0.01))
	assert_false(lane.deck.is_watching())
	assert_eq(lane.deck.standing_mask(), 1023)
	assert_true(lane.bowler.can_throw())


## Ordinary out-of-play recovery still applies to a ball resting outside
## the pit without a sweep impact. See test_sweep_ball for dead balls.
func test_a_ball_at_rest_outside_the_pit_comes_back() -> void:
	await _start(Config.MODE_FREE_BOWLING)
	var returns: Array[int] = [0]
	var on_return: Callable = func(_id: StringName) -> void: returns[0] += 1
	EventBus.ball_returned.connect(on_return)
	lane.ball_return.take()
	lane.ball.freeze = false
	lane.ball.global_position = Vector3(CenterBuilding.center_for_index(1) - 0.64, 0.2, -8.5)
	lane.ball.linear_velocity = Vector3.ZERO
	assert_true(await wait_until(func() -> bool: return lane.ball_return.on_rack, BallReturn.OUT_OF_PLAY_S + 3.0, "the ball is back"), "the ball is back on the rack")
	assert_eq(returns[0], 1, "ball_returned is reported once")
	assert_true(lane.ball.freeze, "it rests on the rack")
	EventBus.ball_returned.disconnect(on_return)


func test_a_rebound_rolling_on_the_concourse_is_out_of_play() -> void:
	await _start(Config.MODE_FREE_BOWLING)
	lane.ball_return.take()
	lane.ball.freeze = false
	lane.ball.global_position = Vector3(2.57, BowlingBall.RADIUS_M, 7.5)
	lane.ball.linear_velocity = Vector3.FORWARD * 0.16
	await wait_physics_frames(60)
	assert_false(lane.ball_return.on_rack, "the out-of-play grace period still applies")
	assert_true(await wait_until(func() -> bool: return lane.ball_return.on_rack, BallReturn.OUT_OF_PLAY_S + 0.5, "concourse recovery"))
	assert_true(lane.bowler.can_throw())


func test_detector_fingers_return_with_the_table_and_stay_at_rest_during_the_sweep() -> void:
	await _start(Config.MODE_FREE_BOWLING)
	var driver := lane.view.driver
	var plate := ComponentRegistry.node_of(&"table.pin_detector_plate.07")
	var home := plate.transform
	lane.deck.reset_all(SEVEN_TEN)
	await wait_physics_frames(2)
	lane.cycle.run_cycle(SEVEN_TEN)
	assert_true(await wait_until(func() -> bool: return driver.is_active(TABLE, &"lower_to_detect"), 6.0))
	assert_true(await wait_until(func() -> bool: return not plate.transform.is_equal_approx(home), 4.0))
	assert_true(await wait_until(func() -> bool: return not driver.is_active(TABLE, &"lower_to_detect"), 4.0))
	assert_false(driver.is_active(TABLE, &"detector_return"), "the plate already unloaded during the rise")
	var moved := false
	for tick: int in Engine.physics_ticks_per_second * 2:
		await get_tree().physics_frame
		moved = moved or not plate.transform.is_equal_approx(home)
	assert_false(moved, "there is no second stroke after the plate leaves the pin")
