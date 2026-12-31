class_name TestPhysicsWorld
extends RefCounted
## Reusing Jolt body slots from a previous rack changes contact order.
## Give tests that depend on a particular scatter their own physics space.

const Layout := preload("res://scripts/bowling/distributor_layout.gd")


static func mount(test: GutTest, scene: Node) -> void:
	var viewport := SubViewport.new()
	viewport.world_3d = World3D.new()
	test.add_child_autofree(viewport)
	viewport.add_child(scene)


## The same for a test that sends its input through the main window. The window lets go of the old
## space first, so it has to live until then.
static func renew(test: GutTest) -> void:
	replace_space(test.get_tree().root)


static func replace_space(window: Window) -> void:
	var _old := window.world_3d
	window.world_3d = World3D.new()


## Start a test of the table, jaws or bows as after a respot: ten pins stand, the next ten are in
## the holders and two spares lie in slots 01 and 02. A new lane waits with an empty table.
static func load_tables(lane: BowlingLane) -> void:
	for cycle: PinsetterCycle in lane.cycles:
		cycle.deck.reset_all(PinDeck.FULL_RACK, true)


## A new lane has its two spares on the pit band. Take them away for a test that lays its own pins there.
static func clear_band(lane: BowlingLane) -> void:
	for cycle: PinsetterCycle in lane.cycles:
		for spare: Pin in cycle.deck.pins.slice(20):
			spare.hold()


## Lay a pin on the inner belts of one side as the shark leaves it, its base ahead.
static func ride(deck: PinDeck, pin: Pin, side: int, z := -19.42, speed := 1.1) -> Vector3:
	var axis := Basis(Vector3.RIGHT, -PI / 2.0)
	var at := Vector3(deck._center_x + Layout.LANES[1 if side < 0 else 2], PinDeck.BELT_TOP + PinDeck.PIN_RADIUS_M, z)
	pin.spot = 0
	pin.shark_return = false
	pin.release_at(Transform3D(axis, at - axis.y * Pin.HEIGHT_M * 0.5), Pin.State.DISTRIBUTOR)
	pin.linear_velocity = Vector3.BACK * speed
	return at


## Take the pin out of a slot of the pin table and hold it above the machine.
static func open_slot(deck: PinDeck, spot: int) -> Pin:
	var pin := deck.next_pin(spot)
	deck.take_carried_pin(pin)
	pin.place(pin.global_transform.translated(Vector3.UP * 2.0))
	return pin


## Take a jammed pair out of the guide by hand, the rear pin first, and lay it behind the machine.
## Clearing only the record leaves both bodies in the guide, and one of them can keep the rod up.
static func empty_guide(test: GutTest, view: PinsetterView, deck: PinDeck) -> void:
	var hand := HandGrab.find(test.get_tree())
	var pair := deck.shark_pins()
	test.assert_eq(pair.size(), 2)
	for i: int in range(pair.size() - 1, -1, -1):
		var pull := view.shark.take_pin(pair[i], &"", hand)
		test.assert_true(pull.allowed, pull.reason)
		test.assert_eq(pull.validated, i == 0, "the guide is clear once the last pin is out")
		test.assert_same(hand.leave_pin(), pair[i])
		pair[i].release_at(Transform3D(Basis.IDENTITY, Vector3(deck._center_x + i * 0.4, 0.3, -21.7)))
	test.assert_true(deck.shark_pins().is_empty())


## Start a hand test with the inventory pin already at the specified
## grip. Moving it from the machine to the test site is fixture setup.
static func stage_grip(hand: HandGrab, grip: Transform3D) -> void:
	var body := hand.held as RigidBody3D
	if body is Pin:
		body.place(grip.translated_local(Vector3.DOWN * Pin.HEIGHT_M * 0.5))
	else:
		body.global_transform = grip
	body.linear_velocity = Vector3.ZERO
	body.angular_velocity = Vector3.ZERO


## Start an upper-feed test as the belly rolls over the lip. Enter with
## momentum so the turn wedges, count rod and blade all see the arrival.
static func roll_off(deck: PinDeck, pin: Pin, across: Basis = Basis(Vector3.BACK, PI * 0.5)) -> void:
	var lip := deck._path_points[0] + Vector3.BACK * 0.018
	pin.release_at(Transform3D(across, lip - across.y * Pin.HEIGHT_M * 0.5), Pin.State.PATH)
	pin.linear_velocity = Vector3.BACK * 0.35
	deck._queue_pin(pin)
	var entry: Dictionary = deck._on_path[pin]
	entry.band_axis = across
	if deck._pickup != null:
		entry.tray = 1
		entry.lift_s = deck._tip_at
		PinDeck.ElevatorExit.from_shovel(deck, pin, entry)
	else:
		pin.carry(null, Transform3D.IDENTITY, Pin.State.PATH)
	entry.tray = -1
