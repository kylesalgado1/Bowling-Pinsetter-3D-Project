extends GutTest
## Kyle: EJ is a pin stuck underneath the elevator, or one that a shovel
## wedges against the structure on top, so that the chain cannot go on.
## Loose pins on all four machines. No injected fault unless a test says so.
const LIFT := &"elevator.assembly"
const BRACKET := &"elevator.top_bracket"
const GUARD := &"elevator.rear_guard"
const SCENE := "res://scenes/bowling_center/main.tscn"
const MID := Vector3.UP * (Pin.HEIGHT_M * 0.5)
const EVERYTHING := PhysicsLayers.WORLD | PhysicsLayers.TABLE | PhysicsLayers.PINS | PhysicsLayers.PIN_CONTACT
var hall: BowlingCenter
var lanes: LaneController


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	TestPhysicsWorld.renew(self)
	hall = (load(SCENE) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(hall)
	TestPhysicsWorld.load_tables(hall.lane)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	lanes = hall.lane.controller


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()


## Lets a spare pin of this machine fall from the first free place above `at`.
func _drop(view: PinsetterView, at: Vector3, basis := Basis(Vector3.BACK, PI * 0.5)) -> Pin:
	var pin := view.deck.spare_pin()
	view.deck._on_path.erase(pin)
	pin.spot = 0
	at.x += view.deck._center_x
	for step: int in 200:
		var pose := Transform3D(basis, at + Vector3.UP * 0.005 * step - basis * MID)
		if pin.contacts_at(pose, EVERYTHING).is_empty():
			pin.release_at(pose, Pin.State.PIT)
			return pin
	fail_test("no room for a pin at %s" % at)
	return pin


## Runs the machines until each one shows EJ. Returns the seconds between
## the last EC pulse and the code, lane by lane.
func _run_to_ej(seconds: float) -> Array[float]:
	var waited: Array[float] = [-1.0, -1.0, -1.0, -1.0]
	var sent: Array[int] = []
	var since: Array[int] = [0, 0, 0, 0]
	for view: PinsetterView in hall.lane.views:
		sent.append(view.elevator.pulses_sent)
	for frame: int in int(seconds * Engine.physics_ticks_per_second):
		await get_tree().physics_frame
		for i: int in 4:
			if waited[i] >= 0.0:
				continue
			var pulses := hall.lane.views[i].elevator.pulses_sent
			if pulses != sent[i]:
				sent[i] = pulses
				since[i] = frame
			if lanes.displayed_code(i + 1) == "EJ":
				waited[i] = float(frame - since[i]) / Engine.physics_ticks_per_second
		if waited.min() >= 0.0:
			break
	return waited


func _ids_touching(pin: Pin) -> Array[StringName]:
	var ids: Array[StringName] = []
	for body: Node3D in pin.get_colliding_bodies():
		ids.append(ComponentRegistry.base_id(ComponentRegistry.component_of(body)))
	return ids


## Underneath: a pin that fell down the back, on each lane from another
## height. At the bracket: a pin laid in by hand, and the next shovel
## presses it up. In the corner: one that went over the top with the
## shovel and hangs between it and the rear guard.
func test_a_loose_pin_that_gets_stuck_stops_the_elevator_until_it_is_out(place: Variant = use_parameters(["underneath", "bracket", "corner"])) -> void:
	var id := BRACKET if place == "bracket" else LIFT
	var pins: Array[Pin] = []
	var reports := {}
	if place != "underneath":
		lanes.clock_running = false
		for view: PinsetterView in hall.lane.views:
			view.elevator.advance = 0.07 if place == "bracket" else 0.04
			view.elevator._pose_chain()
		await wait_physics_frames(2)
	for i: int in 4:
		var view := hall.lane.views[i]
		match place:
			"underneath":
				pins.append(_drop(view, Vector3(0.0, 0.25 + 0.3 * i, -20.318)))
			"bracket":
				var box := ComponentRegistry.world_aabb(ComponentRegistry.mounted_id(BRACKET, i + 1))
				pins.append(_drop(view, Vector3(0.0, box.position.y - 0.062, box.position.z + 0.014)))
				pins[i].shark_return = true
			"corner":
				pins.append(_drop(view, Vector3(0.0, 1.48, -20.163)))
		reports[i + 1] = 0
	lanes.clock_running = true
	lanes.machine_component_changed.connect(func(number: int, component: StringName, field: StringName, value: Variant) -> void:
		if field == ComponentStore.FIELD_OBSTRUCTION and str(value) == "pin" and ComponentRegistry.base_id(component) in [LIFT, BRACKET]:
			reports[number] += 1)
	var waited := await _run_to_ej(30.0)
	var stood: Array[float] = []
	for i: int in 4:
		var view := hall.lane.views[i]
		assert_between(waited[i], 5.9, 6.2, "lane %d: six seconds without an EC pulse" % (i + 1))
		assert_same(view.stuck_object(id), pins[i], "lane %d: that very pin is the jam" % (i + 1))
		assert_true(view.elevator.touches(pins[i]), "lane %d: a shovel bears on it" % (i + 1))
		if place != "bracket":
			assert_eq(reports[i + 1], 1, "lane %d: reported once, without flickering" % (i + 1))
		assert_false(view.elevator.is_turning())
		stood.append(view.elevator.advance)
	# Starting again without taking the pin out.
	for number: int in range(1, 5):
		assert_true(lanes.request_restart(number))
	waited = await _run_to_ej(12.0)
	for i: int in 4:
		assert_gt(waited[i], 5.9, "lane %d stops again" % (i + 1))
		assert_same(hall.lane.views[i].stuck_object(id), pins[i], "a restart does not free it")
		assert_almost_eq(hall.lane.views[i].elevator.advance, stood[i], 0.03)
	# The pin comes out with the machine stopped and the guard off.
	for i: int in 4:
		var number := i + 1
		lanes.machine_pair(number).set_run(i % 2, false)
		assert_true(lanes.interact(ComponentRegistry.mounted_id(GUARD, number), &"remove").validated)
		assert_true(lanes.interact(ComponentRegistry.mounted_id(id, number), &"clear_obstruction").validated)
		pins[i].release_at(hall.lane.views[i].deck.spots[2])
	await wait_physics_frames(130)
	var sent: Array[int] = []
	for i: int in 4:
		assert_true(lanes.interact(ComponentRegistry.mounted_id(GUARD, i + 1), &"reinstall").validated)
		lanes.machine_pair(i + 1).set_run(i % 2, true)
		if lanes.machine_state(i + 1) != &"running":
			assert_true(lanes.request_restart(i + 1))
		sent.append(hall.lane.views[i].elevator.pulses_sent)
	await wait_physics_frames(1000)
	for i: int in 4:
		assert_eq(lanes.displayed_code(i + 1), "", "lane %d runs again" % (i + 1))
		assert_gt(hall.lane.views[i].elevator.pulses_sent, sent[i] + 2)


func test_pins_beside_the_elevator_do_not_stop_it() -> void:
	var sent: Array[int] = []
	for i: int in 4:
		var view := hall.lane.views[i]
		var side := 1.0 if i % 2 == 0 else -1.0
		# The corner of the band on two lanes, the ball door on the others.
		if i < 2:
			_drop(view, Vector3(0.52 * side, 0.0, -20.02))
			_drop(view, Vector3(-0.52 * side, 0.0, -20.02), Basis(Vector3.UP, 1.1) * Basis(Vector3.BACK, PI * 0.5))
		else:
			_drop(view, Vector3(0.68 * side, 0.0, -19.81), Basis.IDENTITY)
			_drop(view, Vector3(0.55 * side, 0.0, -19.81), Basis.IDENTITY)
		sent.append(view.elevator.pulses_sent)
	for frame: int in 1500:
		await get_tree().physics_frame
		for view: PinsetterView in hall.lane.views:
			if view.elevator.obstruction_m > 0.0032:
				fail_test("a shovel is held back")
				return
	for i: int in 4:
		assert_eq(lanes.displayed_code(i + 1), "")
		assert_gte(hall.lane.views[i].elevator.pulses_sent, sent[i] + 4)


func test_an_exercise_starts_with_a_shovel_on_the_pin_and_so_does_a_saved_game(top: Variant = use_parameters([false, true])) -> void:
	var id := BRACKET if top else LIFT
	EventBus.lane_reset.emit()
	for i: int in 4:
		assert_true(lanes.machine_pair(i + 1).inject_variant(i % 2, "EJ", "pin_at_top_bracket" if top else "pin_at_bottom"))
	for loaded: bool in [false, true]:
		if loaded:
			assert_true(lanes.load_save(JSON.parse_string(JSON.stringify(lanes.to_save()))))
		await wait_physics_frames(100)
		for i: int in 4:
			var view := hall.lane.views[i]
			var pin := view.stuck_object(id) as Pin
			var place := "lane %d%s" % [i + 1, ", loaded" if loaded else ""]
			assert_not_null(pin, place)
			if pin == null:
				return
			assert_true(view.elevator.touches(pin), "%s: a shovel is on the pin" % place)
			assert_gt(view.elevator.obstruction_m, 0.0015, "%s: and it is held back" % place)
			assert_has(_ids_touching(pin), id, "%s: on the other side is the structure" % place)
			assert_lt(pin.linear_velocity.length(), 0.02, "%s: at rest" % place)
			assert_false(view.elevator.is_turning())
			assert_eq(view.deck.pins.filter(func(p: Pin) -> bool: return p.state == Pin.State.ELEVATOR).size(), 1)
		if not loaded:
			assert_gt((await _run_to_ej(8.0)).min(), 0.0, "EJ on every lane")
	for number: int in range(1, 5):
		assert_eq(lanes.displayed_code(number), "EJ")
		assert_true(lanes.request_restart(number))
	await wait_physics_frames(2)
	assert_gt((await _run_to_ej(12.0)).min(), 5.9, "a restart alone does not help after loading either")


func test_the_elevator_turns_back_by_hand_only_when_it_stands() -> void:
	var lift := hall.lane.view.elevator
	lanes.clock_running = false
	var before := lift.advance
	lift.turn_back(0.05)
	assert_eq(lift.advance, before, "nobody turns it against the motor")
	lanes.machine_pair(1).set_run(0, false)
	await wait_physics_frames(4)
	lift.advance = 0.05
	lift._pose_chain()
	await wait_physics_frames(4)
	var sent := lift.pulses_sent
	var s := lift.shovel_s(5)
	var low := lift._flights[4].global_position.y
	for step: int in 100:
		lift.turn_back(0.001)
		await get_tree().physics_frame
	assert_gt(lift.advance, 0.0, "past the start of the loop it counts on from the end")
	assert_almost_eq(lift.shovel_s(5), s - 0.10, 0.002)
	assert_almost_eq(lift._flights[4].global_position.y, low - 0.10, 0.006, "the steel goes along")
	assert_eq(lift.pulses_sent, sent, "a machine without power counts nothing")
