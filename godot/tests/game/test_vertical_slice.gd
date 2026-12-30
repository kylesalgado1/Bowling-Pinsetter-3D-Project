extends GutTest
## The vertical slice, end to end on the real scene (SPEC section 23 "Done when"): a physical
## ball is bowled and scored from the settled pins, the pinsetter cycles, a forced J1 stops the
## machine with the swing shaft jammed, the mechanic isolates it at the rear, inspects and clears
## the stuck object, the TS1 arm drops (the scene reports the switch open), the machine restarts,
## the repair verifies and the next ball is bowled.

const MAX_DELIVERY_S: float = 20.0
const MAX_CYCLE_S: float = 25.0

var lane: BowlingLane = null
var controls: OperatorControls
var recorded: Array = []
var ready_count: int = 0


func before_each() -> void:
	controls = OperatorControls.new()
	add_child_autofree(controls)
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	recorded = []
	ready_count = 0
	lane = BowlingLane.new()
	# Recycled body slots from a previous rack can change which pins
	# reach the accelerator during the J1 repair.
	TestPhysicsWorld.mount(self, lane)
	EventBus.delivery_recorded.connect(_on_delivery_recorded)
	EventBus.ready_to_bowl.connect(_on_ready_to_bowl)
	await wait_physics_frames(3)


func after_each() -> void:
	EventBus.delivery_recorded.disconnect(_on_delivery_recorded)
	EventBus.ready_to_bowl.disconnect(_on_ready_to_bowl)
	lane = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)


func _on_delivery_recorded(frame: int, ball: int, pinfall: int, foul: bool, next_mask: int, game_over: bool) -> void:
	recorded.append({"frame": frame, "ball": ball, "pinfall": pinfall, "foul": foul, "next_mask": next_mask, "game_over": game_over})


func _on_ready_to_bowl() -> void:
	ready_count += 1


func _bowl(power: float) -> int:
	var before: int = recorded.size()
	assert_true(lane.bowler.throw_ball(power), "the bowler may throw")
	assert_true(await wait_until(func() -> bool: return recorded.size() > before, MAX_DELIVERY_S, "delivery scored"), "delivery scored")
	return recorded.size() - before


func _await_cycle() -> void:
	var before: int = ready_count
	assert_true(await wait_until(func() -> bool: return ready_count > before and lane.ball_return.on_rack, MAX_CYCLE_S, "pinsetter cycle and ball return"), "pinsetter cycle and ball return")


func test_scene_registers_every_glb_component() -> void:
	for id: StringName in [&"lane.foul_line", &"lane.pin_deck", &"table.swing_shaft", &"table.switch_ts1", &"table.ts1_actuator_arm", &"nexgen.assembly"]:
		assert_true(ComponentRegistry.has_component(id), "%s registered" % id)
	assert_eq(lane.deck.standing_mask(), 1023, "a full rack stands at the start")
	assert_true(lane.ball_return.on_rack)
	assert_true(lane.cycle.is_ready())


func test_bowl_fault_repair_verify_resume() -> void:
	var controller: LaneController = lane.controller
	# 1. Bowl: the score comes from the pins that physics left standing.
	assert_eq(await _bowl(0.6), 1)
	var first: Dictionary = recorded[0]
	assert_eq([first["frame"], first["ball"]], [1, 1])
	assert_eq(controller.last_delivery_error, "")
	assert_eq(controller.scoring.expected_standing_mask(), first["next_mask"])
	await _await_cycle()
	assert_eq(lane.deck.standing_mask(), controller.scoring.expected_standing_mask(), "the pinsetter left the pins the next ball expects (%s)" % lane.cycle.last_kind)
	assert_eq(controller.machine_state(), &"running")

	# 2. A forced J1 (developer hook): drawn on the next ball's first machine event.
	var second_frame: int = controller.scoring.current_frame()
	var second_ball: int = controller.scoring.ball_in_frame()
	assert_true(controller.force_fault("J1", "foreign_object", 0))
	assert_true(lane.bowler.throw_ball(0.6))
	assert_true(await wait_until(func() -> bool: return controller.machine_state() == &"stopped_fault", MAX_DELIVERY_S, "the CPU stops"), "the CPU stops")
	assert_eq(controller.displayed_code(), "J1")
	assert_true(controller.trouble_light())
	assert_true(lane.view.jammed, "the stuck object holds the swing shaft")
	assert_true(await wait_until(func() -> bool: return controller.reported_switch(&"table.switch_ts1") == "closed", 3.0, "TS1 made by the lifted arm"), "TS1 made by the lifted arm")
	assert_eq(controller.reported_switch(&"table.switch_ts1"), "closed")
	# The machine is stopped: the cycle cannot finish and no ball can be bowled.
	assert_true(await wait_until(func() -> bool: return recorded.size() == 2, MAX_DELIVERY_S, "the second ball still scores"), "the second ball still scores")
	assert_eq(recorded.size(), 2)
	if recorded.size() == 2:
		assert_eq([recorded[1]["frame"], recorded[1]["ball"]], [second_frame, second_ball], "the ball bowled into the stop is scored as the next ball")
	assert_eq(controller.last_delivery_error, "", "Scoring accepted the ball")
	await wait_seconds(3.0)
	assert_false(lane.cycle.is_ready())
	assert_false(lane.bowler.throw_ball(0.5), "no delivery while the machine is stopped")

	# 3. The mechanic isolates at the rear, inspects and clears the stuck object.
	EventBus.mechanic_stop_switch_changed.emit(false)
	assert_true(controller.is_isolated())
	var seen: InteractionResult = controller.interact(&"table.swing_shaft", &"inspect")
	assert_true(seen.allowed, seen.reason)
	assert_eq(controller.confirmed_root_cause(), {"code": "J1", "cause_id": "foreign_object"})
	var cleared: InteractionResult = controller.interact(&"table.swing_shaft", &"clear_obstruction")
	assert_true(cleared.allowed, cleared.reason)
	assert_true(cleared.validated)
	assert_eq(controller.verification_status(), &"pending")
	# The shaft swings back (the rest of the jam clip), the arm drops, TS1 opens in the scene.
	assert_true(await wait_until(func() -> bool: return controller.reported_switch(&"table.switch_ts1") == "open", 3.0, "TS1 reported open"), "TS1 reported open")
	assert_false(lane.view.jammed)

	# 4. Restart at the rear and front: the test cycle verifies the repair.
	EventBus.mechanic_stop_switch_changed.emit(true)
	EventBus.stop_run_changed.emit(true)
	assert_ne(controller.machine_state(), &"running")
	assert_true(lane.view.driver.paused)
	assert_eq(controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(controller.machine_state(), &"running")
	assert_eq(controller.verification_status(), &"passed")
	assert_false(controller.trouble_light())

	# 5. Resume: the paused cycle finishes and the next ball is bowled.
	await _await_cycle()
	assert_eq(lane.deck.standing_mask(), controller.scoring.expected_standing_mask())
	assert_eq(await _bowl(0.7), 1)
	assert_eq(controller.last_delivery_error, "")
