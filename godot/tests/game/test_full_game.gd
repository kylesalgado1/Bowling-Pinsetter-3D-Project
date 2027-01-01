extends GutTest
## Whole games on the real scene: every ball is bowled by physics and scored from the settled
## pins, and after every pinsetter cycle the deck must hold exactly the pins the next ball expects,
## with no deadwood left and all 22 pins accounted for. Also: a fault drawn mid-cycle (pins
## gripped by the table) and a premature delivery (Bowling Center Operations).

const MAX_DELIVERY_S: float = 20.0
const MAX_CYCLE_S: float = 40.0
## [stance_x, start_distance, aim_deg, spin, power]: a spread of throws, a gutter ball (right
## gutter: far right stance aimed out) and a foul (a short approach slides over the line).
const THROWS: Array = [
	[0.12, 4.4, -0.6, 0.5, 0.80],
	[-0.20, 4.4, 0.8, -0.3, 0.55],
	[0.45, 4.4, 4.0, 0.0, 0.70],
	[0.00, 4.4, 0.0, 0.0, 0.95],
	[0.30, 0.8, -1.5, 0.2, 0.60],
	[-0.35, 4.0, 1.2, 0.8, 0.40],
	[0.05, 4.4, -0.2, 0.3, 0.70],
]

var lane: BowlingLane = null
var controls: OperatorControls
var recorded: Array = []
var ready_count: int = 0
var gutters: int = 0
var serviced_guide: bool = false
## The sweep can ride over a pin that lies across the edge of the lane with its head in a gutter. The
## pin then stays at the end of the lane until the next sweep takes it along (docs/adr/0015). A game
## may leave one such pin. A second one, one that stays, or any other deadwood is still a fault.
var ridden_over: Pin = null
## A pin that the ball knocks down can slip into the ball door with it. A later ball then waits behind
## that pin, without a code, until a mechanic takes the pin out (docs/adr/0015). A game may need that
## once. A second pin there, or a ball that waits for any other reason, is still a fault.
var door_pin: Pin = null


func _on_gutter(_side: StringName) -> void:
	gutters += 1


func before_each() -> void:
	controls = OperatorControls.new()
	add_child_autofree(controls)
	ComponentRegistry.clear()
	recorded = []
	ready_count = 0
	ridden_over = null
	door_pin = null
	EventBus.delivery_recorded.connect(_on_delivery_recorded)
	EventBus.ready_to_bowl.connect(_on_ready_to_bowl)


func after_each() -> void:
	EventBus.delivery_recorded.disconnect(_on_delivery_recorded)
	EventBus.ready_to_bowl.disconnect(_on_ready_to_bowl)
	lane = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)


func _start(mode: StringName) -> void:
	Config.set_game_mode(mode)
	lane = BowlingLane.new()
	TestPhysicsWorld.mount(self, lane)
	await wait_physics_frames(3)


func _on_delivery_recorded(frame: int, ball: int, pinfall: int, foul: bool, next_mask: int, game_over: bool) -> void:
	recorded.append({"frame": frame, "ball": ball, "pinfall": pinfall, "foul": foul, "next_mask": next_mask, "game_over": game_over})


func _on_ready_to_bowl() -> void:
	ready_count += 1


func _aim(throw: Array) -> void:
	lane.bowler.set_stance(float(throw[0]), float(throw[1]))
	lane.bowler.set_aim(float(throw[2]))
	lane.bowler.set_spin(float(throw[3]))


## Free bowling still allows a real pair of pins to pinch the count rod.
## Service one verified pinch within the same cycle timeout. A repeat stop,
## a false EL or a different fault must still fail the game.
func _cycle_and_return(ready_before: int) -> bool:
	var controller := lane.controller
	if not serviced_guide and controller.displayed_code() == "EL" and controller.machine_state() == &"stopped_fault":
		serviced_guide = true
		var pair := lane.deck.shark_pins()
		assert_eq(pair.size(), 2)
		assert_true(lane.view.shark.linkage_held())
		assert_eq(controller.sensor_reading(SharkDrive.SWITCH), "closed")
		controls.set_stop_run(false)
		assert_true(controller.interact(SharkDrive.PIN_GUIDE, &"inspect").allowed)
		assert_true(controller.interact(SharkDrive.PIN_GUIDE, &"clear_obstruction").validated)
		assert_eq(controller.sensor_reading(SharkDrive.SWITCH), "open")
		controls.set_stop_run(true)
		assert_eq(controls.operate(OperatorControls.RESET), "")
		assert_eq(controller.verification_status(), "passed")
		assert_eq(controller.machine_state(), &"running")
	return ready_count > ready_before and lane.ball_return.on_rack


## Stop the machine, take the pin that the ball waits against out of the ball door and put it back in
## through the chute.
func _clear_ball_door() -> bool:
	if door_pin != null:
		return false
	var at := lane.ball.global_position
	for pin: Pin in lane.deck.pins:
		var near := Geometry3D.get_closest_point_to_segment(at, pin.global_position, pin.to_global(Vector3.UP * Pin.HEIGHT_M))
		if pin.state != Pin.State.OUT_OF_PLAY or near.distance_to(at) > BowlingBall.RADIUS_M + PinDeck.PIN_RADIUS_M + 0.02:
			continue
		door_pin = pin
		gut.p("ball %d: %s lay in the ball door" % [recorded.size() - 1, pin.name])
		controls.set_stop_run(false)
		lane.deck.take_carried_pin(pin)
		pin.place(lane.deck.sock_entry(1.0))
		assert_true(lane.deck.feed_sock(pin, 1.0))
		controls.set_stop_run(true)
		assert_eq(controls.operate(OperatorControls.RESET), "")
		return true
	return false


func _bowl_and_cycle(throw: Array) -> bool:
	var before: int = recorded.size()
	var ready_before: int = ready_count
	var original := lane.deck.pins.duplicate()
	serviced_guide = false
	_aim(throw)
	if not lane.bowler.throw_ball(float(throw[4])):
		fail_test("the bowler could not throw")
		return false
	assert_true(await wait_until(func() -> bool: return recorded.size() > before, MAX_DELIVERY_S, "delivery scored"), "delivery scored")
	if recorded.size() == before:
		fail_test("no delivery was recorded")
		return false
	var returned: bool = await wait_until(_cycle_and_return.bind(ready_before), MAX_CYCLE_S, "cycle and ball return")
	if not returned and ready_count > ready_before and _clear_ball_door():
		returned = await wait_until(_cycle_and_return.bind(ready_before), MAX_CYCLE_S, "ball return with the door clear")
	assert_true(returned, "cycle and ball return")
	assert_eq(recorded.size(), before + 1, "one score for this ball")
	assert_eq(ready_count, ready_before + 1, "one completed cycle")
	assert_eq(lane.deck.pins, original, "all original pins retained")
	if ready_count == ready_before or not lane.ball_return.on_rack:
		fail_test("the pinsetter cycle did not finish (%s, path %d, holders %d)" % [lane.view.driver.active_motions(), lane.deck.pins_on_path(), lane.deck.loaded_count()])
		return false
	return true


## The deck holds what the next ball expects, nothing else lies on it, every pin is somewhere.
func _check_deck(label: String) -> void:
	var controller: LaneController = lane.controller
	var expected: int = 1023 if controller.scoring.is_complete() else controller.scoring.expected_standing_mask()
	assert_eq(lane.deck.standing_mask(), expected, "%s: standing pins" % label)
	assert_eq(lane.deck.pins.size(), PinDeck.PIN_COUNT)
	var standing: int = 0
	for pin: Pin in lane.deck.pins:
		var where: String = "%s %s state %d at %s" % [label, pin.name, pin.state, pin.global_position]
		assert_gt(pin.global_position.y, -3.0, "%s: fell out of the world" % where)
		if pin.state == Pin.State.DECK:
			if ridden_over == null and _hangs_over_gutter(pin):
				ridden_over = pin
				gut.p("%s: the sweep rode over it" % where)
				continue
			assert_true(pin.spot > 0 and pin.is_upright(), "%s: deadwood left on the deck" % where)
			standing += 1
		assert_ne(pin.state, Pin.State.GRIPPED, "%s: still gripped" % where)
	assert_eq(standing, _popcount(expected), "%s: free pins on the deck" % label)


## A fallen pin at the end of the lane, no more than its own width from the pit, that reaches over
## the side of the lane.
func _hangs_over_gutter(pin: Pin) -> bool:
	if pin.is_upright() or pin.global_position.z > lane.deck.pit_edge_z + 2.0 * PinDeck.PIN_RADIUS_M:
		return false
	var center := lane.deck._center_x
	return maxf(absf(pin.global_position.x - center), absf(pin.to_global(Vector3.UP * Pin.HEIGHT_M).x - center)) > lane.ball.lane_half_width


func test_full_game_with_varied_throws() -> void:
	await _start(Config.MODE_FREE_BOWLING)
	var controller: LaneController = lane.controller
	var n: int = 0
	var fouls: int = 0
	gutters = 0
	EventBus.gutter_entered.connect(_on_gutter)
	while not controller.scoring.is_complete() and n < 25:
		var throw: Array = THROWS[n % THROWS.size()]
		if not await _bowl_and_cycle(throw):
			return
		assert_eq(controller.last_delivery_error, "", "ball %d scored" % n)
		if bool(recorded[recorded.size() - 1]["foul"]):
			fouls += 1
		_check_deck("ball %d" % n)
		n += 1
	assert_true(controller.scoring.is_complete(), "a full game in %d balls" % n)
	assert_between(n, 11, 21)
	assert_gt(fouls, 0, "the short approach fouled")
	assert_gt(gutters, 0, "the gutter ball reached a gutter")
	assert_eq(controller.machine_state(), &"running")
	EventBus.gutter_entered.disconnect(_on_gutter)
	gut.p("game: %d balls, total %d, %d fouls, %d gutter entries" % [n, controller.scoring.total(), fouls, gutters])


func test_fault_drawn_mid_cycle_then_resume() -> void:
	await _start(Config.MODE_FREE_BOWLING)
	var controller: LaneController = lane.controller
	# Force J1 as soon as the delivery is scored: it is drawn on the next reported motion, inside
	# the cycle (pins gripped on a respot, or the set stroke on a new rack).
	var force: Callable = func(_f: int, _b: int, _p: int, _foul: bool, _m: int, _g: bool) -> void:
		controller.force_fault("J1", "foreign_object", 1)
	EventBus.delivery_recorded.connect(force, CONNECT_ONE_SHOT)
	_aim([0.35, 4.4, 0.6, 0.0, 0.35])
	assert_true(lane.bowler.throw_ball(0.35))
	assert_true(await wait_until(func() -> bool: return controller.machine_state() == &"stopped_fault", MAX_CYCLE_S, "stopped inside the cycle"), "stopped inside the cycle")
	assert_eq(controller.displayed_code(), "J1")
	assert_true(lane.cycle.running, "the cycle holds where it stopped")
	# The drives hold their positions while the load can settle on the stationary steel.
	assert_true(lane.view.driver.paused, "a stopped machine pauses the pinsetter")
	var held: Array = _cycle_motions()
	var poses: Array = _machine_poses()
	var path_pins: Dictionary = _path_pin_places()
	var advance := lane.view.elevator.advance
	var loaded: int = lane.deck.loaded_count()
	await wait_seconds(2.0)
	assert_true(lane.cycle.running)
	assert_true(lane.view.driver.paused)
	assert_eq(_cycle_motions(), held, "the cycle's motions hold their clip times")
	assert_eq(_machine_poses(), poses, "the table and sweep hold their poses")
	assert_eq(lane.view.elevator.advance, advance)
	var now_on_path: Dictionary = _path_pin_places()
	for pin: Pin in path_pins:
		assert_true(now_on_path.has(pin))
		if lane.deck._on_path.get(pin, {}).get("tray", 0) > 0:
			assert_false(pin.freeze)
			assert_lt(pin.global_position.distance_to(path_pins[pin]), PinDeck.PIN_RADIUS_M, "settled on the stopped chain")
		else:
			assert_eq(now_on_path.get(pin), path_pins[pin], "%s stayed at the stopped station" % pin.name)
	assert_eq(lane.deck.loaded_count(), loaded, "no holder loads")
	# Rear isolation, the documented repair, restart.
	EventBus.mechanic_stop_switch_changed.emit(false)
	assert_true(controller.interact(&"table.swing_shaft", &"inspect").allowed)
	assert_true(controller.interact(&"table.swing_shaft", &"clear_obstruction").validated)
	assert_true(await wait_until(func() -> bool: return controller.reported_switch(&"table.switch_ts1") == "open", 3.0, "TS1 open"), "TS1 open")
	EventBus.mechanic_stop_switch_changed.emit(true)
	EventBus.stop_run_changed.emit(true)
	assert_ne(controller.machine_state(), &"running")
	assert_true(lane.view.driver.paused)
	assert_eq(controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(controller.machine_state(), &"running", "restarted (held motions: %s)" % [held])
	assert_eq(controller.verification_status(), &"passed")
	assert_true(await wait_until(func() -> bool: return not lane.cycle.running and lane.ball_return.on_rack, MAX_CYCLE_S, "the cycle resumes and finishes"), "the cycle resumes and finishes")
	_check_deck("after the mid-cycle fault")


func test_premature_delivery_runs_its_cycle_next() -> void:
	await _start(Config.MODE_CENTER_OPERATIONS)
	var controller: LaneController = lane.controller
	assert_true(lane.bowler.allow_premature)
	_aim(THROWS[1])
	assert_true(lane.bowler.throw_ball(0.6))
	assert_true(await wait_until(func() -> bool: return recorded.size() == 1, MAX_DELIVERY_S, "first delivery"), "first delivery")
	assert_eq(recorded.size(), 1, "the first delivery is scored")
	# Let the first ball clear its pit door. The partner can then run the
	# shared accelerator while lane 01 holds the sweep down mid-cycle.
	assert_true(await wait_until(func() -> bool: return lane.ball_return._at_drum, MAX_DELIVERY_S, "at the drum"))
	assert_true(lane.cycle.running)
	EventBus.stop_run_changed.emit(false)
	assert_ne(controller.machine_state(), &"running")
	assert_true(await wait_until(func() -> bool: return lane.ball_return.on_rack, MAX_CYCLE_S, "ball back"), "ball back")
	assert_true(lane.cycle.running, "the cycle holds while the machine is stopped")
	assert_false(lane.cycle.is_ready())
	_aim(THROWS[0])
	assert_true(lane.bowler.throw_ball(0.9), "a premature delivery is allowed in center operations")
	assert_true(await wait_until(func() -> bool: return recorded.size() == 2, MAX_DELIVERY_S, "premature delivery scored"), "premature delivery scored")
	assert_eq(recorded.size(), 2, "the premature delivery is scored")
	assert_eq(controller.last_delivery_error, "", "Scoring accepted the premature delivery")
	var original := lane.ball
	assert_true(original.struck_sweep, "the second delivery hit the stopped guard")
	EventBus.stop_run_changed.emit(true)
	assert_ne(controller.machine_state(), &"running")
	assert_true(lane.view.driver.paused)
	assert_eq(controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(controller.machine_state(), &"running")
	assert_true(await wait_until(func() -> bool: return not lane.cycle.running, MAX_CYCLE_S * 2.0, "both cycles finish"), "both cycles finish")
	assert_false(lane.cycle.running)
	_check_deck("after a premature delivery")
	assert_false(lane.ball_return.on_rack, "finishing the cycles must not fetch a dead ball")
	assert_false(lane.bowler.can_throw())
	# Simulate the mechanic placing this same ball on the running pit belt.
	var pit := Vector3(0, -0.08, lane.ball_return.channels[0].head_z - 1.23)
	original.launch(pit, Vector3.ZERO, Vector3.ZERO)
	lane.ball_return.put_down_by_hand()
	assert_true(await wait_until(lane.ball_return.is_travelling, 2.0))
	assert_true(await wait_until(lane.bowler.can_throw, MAX_CYCLE_S))
	assert_same(lane.ball, original)
	assert_eq(recorded.size(), 2, "retrieval does not score another throw")


func test_second_game_other_throws() -> void:
	await _start(Config.MODE_FREE_BOWLING)
	var controller: LaneController = lane.controller
	var n: int = 0
	while not controller.scoring.is_complete() and n < 25:
		var base: Array = THROWS[(n * 3 + 2) % THROWS.size()]
		# Mirror the stance and aim and vary the power: another spread of pin actions.
		var throw: Array = [-float(base[0]), base[1], -float(base[2]), -float(base[3]), clampf(float(base[4]) + 0.1 * float(n % 3) - 0.1, 0.2, 1.0)]
		if not await _bowl_and_cycle(throw):
			return
		assert_eq(controller.last_delivery_error, "", "ball %d scored" % n)
		_check_deck("game 2 ball %d" % n)
		n += 1
	assert_true(controller.scoring.is_complete(), "a second full game in %d balls" % n)
	gut.p("game 2: %d balls, total %d" % [n, controller.scoring.total()])


## The running motions of the table and sweep (the cycle's), with their clip times.
func _cycle_motions() -> Array:
	var result: Array = []
	for motion: Variant in lane.view.driver.active_motions():
		var entry: Dictionary = motion
		if str(entry["component_id"]) in ["table.assembly", "sweep.assembly"]:
			result.append(entry)
	return result


## The global transforms of the table and the sweep.
func _machine_poses() -> Array:
	var result: Array = []
	for id: StringName in [&"table.assembly", &"sweep.assembly", &"sweep.board"]:
		var node: Node3D = ComponentRegistry.node_of(id)
		result.append(node.global_transform if node != null else Transform3D.IDENTITY)
	return result


## Pin name -> place, for the pins on the pin path.
func _path_pin_places() -> Dictionary:
	var result: Dictionary = {}
	for pin: Pin in lane.deck.pins:
		if pin.state == Pin.State.PATH:
			result[pin] = pin.global_position
	return result


static func _popcount(mask: int) -> int:
	var count: int = 0
	var value: int = mask
	while value != 0:
		value &= value - 1
		count += 1
	return count
