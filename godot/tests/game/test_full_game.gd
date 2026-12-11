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
var recorded: Array = []
var ready_count: int = 0
var gutters: int = 0


func _on_gutter(_side: StringName) -> void:
	gutters += 1


func before_each() -> void:
	ComponentRegistry.clear()
	recorded = []
	ready_count = 0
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
	add_child_autofree(lane)
	await wait_physics_frames(3)


func _on_delivery_recorded(frame: int, ball: int, pinfall: int, foul: bool, next_mask: int, game_over: bool) -> void:
	recorded.append({"frame": frame, "ball": ball, "pinfall": pinfall, "foul": foul, "next_mask": next_mask, "game_over": game_over})


func _on_ready_to_bowl() -> void:
	ready_count += 1


func _aim(throw: Array) -> void:
	lane.bowler.set_stance(float(throw[0]), float(throw[1]))
	lane.bowler.set_aim(float(throw[2]))
	lane.bowler.set_spin(float(throw[3]))


func _bowl_and_cycle(throw: Array) -> bool:
	var before: int = recorded.size()
	var ready_before: int = ready_count
	_aim(throw)
	if not lane.bowler.throw_ball(float(throw[4])):
		fail_test("the bowler could not throw")
		return false
	assert_true(await wait_until(func() -> bool: return recorded.size() > before, MAX_DELIVERY_S, "delivery scored"), "delivery scored")
	if recorded.size() == before:
		fail_test("no delivery was recorded")
		return false
	assert_true(await wait_until(func() -> bool: return ready_count > ready_before and lane.ball_return.on_rack, MAX_CYCLE_S, "cycle and ball return"), "cycle and ball return")
	if ready_count == ready_before:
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
			assert_true(pin.spot > 0 and pin.is_upright(), "%s: deadwood left on the deck" % where)
			standing += 1
		assert_ne(pin.state, Pin.State.GRIPPED, "%s: still gripped" % where)
	assert_eq(standing, _popcount(expected), "%s: free pins on the deck" % label)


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
	# Nothing of the machine moves while it is stopped: the cycle's motions keep their clip times,
	# the table and sweep their poses, the pin path and the holders their pins. (The ball return
	# and the J1 jam pose are not cycle motions and may still move.)
	assert_true(lane.view.driver.paused, "a stopped machine pauses the pinsetter")
	var held: Array = _cycle_motions()
	var poses: Array = _machine_poses()
	var path_pins: Dictionary = _path_pin_places()
	var loaded: int = lane.deck.loaded_count()
	await wait_seconds(2.0)
	assert_true(lane.cycle.running)
	assert_true(lane.view.driver.paused)
	assert_eq(_cycle_motions(), held, "the cycle's motions hold their clip times")
	assert_eq(_machine_poses(), poses, "the table and sweep hold their poses")
	# (A pin still falling into the pit may join the path meanwhile; the ones on it stay put.)
	var now_on_path: Dictionary = _path_pin_places()
	for pin_name: Variant in path_pins:
		assert_eq(now_on_path.get(pin_name), path_pins[pin_name], "%s on the path does not travel" % pin_name)
	assert_eq(lane.deck.loaded_count(), loaded, "no holder loads")
	# Rear isolation, the documented repair, restart.
	EventBus.mechanic_stop_switch_changed.emit(false)
	assert_true(controller.interact(&"table.swing_shaft", &"inspect").allowed)
	assert_true(controller.interact(&"table.swing_shaft", &"clear_obstruction").validated)
	assert_true(await wait_until(func() -> bool: return controller.reported_switch(&"table.switch_ts1") == "open", 3.0, "TS1 open"), "TS1 open")
	EventBus.mechanic_stop_switch_changed.emit(true)
	EventBus.stop_run_changed.emit(true)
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
	# The operator stops the machine mid-cycle (STOP/RUN): the cycle holds while the ball comes
	# back, and the bowler throws before the pinsetter is ready (a premature delivery).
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
	EventBus.stop_run_changed.emit(true)
	assert_eq(controller.machine_state(), &"running")
	assert_true(await wait_until(func() -> bool: return not lane.cycle.running and lane.ball_return.on_rack, MAX_CYCLE_S * 2.0, "both cycles finish"), "both cycles finish")
	assert_false(lane.cycle.running)
	_check_deck("after a premature delivery")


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
			result[String(pin.name)] = pin.global_position
	return result


static func _popcount(mask: int) -> int:
	var count: int = 0
	var value: int = mask
	while value != 0:
		value &= value - 1
		count += 1
	return count
