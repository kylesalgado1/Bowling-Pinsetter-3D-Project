extends GutTest
## Let every loaded bow settle for six seconds, then remove the
## previous rack. The same ten pins must fall onto the saddle, contact
## both spring pads, ride the table and land upright on their own lane.
var before: StringName


func before_each() -> void:
	before = Config.game_mode


func after_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(before)


func test_all_forty_pins_fall_into_their_holders_and_set_under_gravity() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	var lane := BowlingLane.new()
	TestPhysicsWorld.mount(self, lane)
	TestPhysicsWorld.load_tables(lane)
	await wait_physics_frames(3)
	for cycle: PinsetterCycle in lane.cycles:
		var deck := cycle.deck
		for p: Pin in deck.pins.slice(20):
			p.hold()
		for i: int in range(1, 11):
			deck._park_in_distributor(deck.pins[i - 1], i)
	await wait_physics_frames(720)
	for cycle: PinsetterCycle in lane.cycles:
		var deck := cycle.deck
		for i: int in range(1, 11):
			var old := deck.holder_pin(i)
			deck.take_carried_pin(old)
			old.global_position += Vector3.UP * 2.0
	await wait_physics_frames(240)
	for cycle: PinsetterCycle in lane.cycles:
		var deck := cycle.deck
		for i: int in range(1, 11):
			var p := deck.pins[i - 1]
			assert_same(deck.holder_pin(i), p)
			assert_false(p.freeze)
			assert_true(deck.jaws.jaw(i).gripped())
		assert_eq(lane.request_set(deck._number, true), "")
	await wait_physics_frames(1200)
	for cycle: PinsetterCycle in lane.cycles:
		var deck := cycle.deck
		for i: int in range(1, 11):
			var p := deck.pins[i - 1]
			assert_eq(p.state, Pin.State.DECK)
			assert_false(p.freeze)
		assert_eq(deck.standing_mask(), 1023)
