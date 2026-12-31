extends GutTest
## Without the C++ library (BOWLINGSIM_CPP=0, godot/README.md) the cords of the pin table do not bend.
## They still carry a pin into an open slot, and past a full table down the chute.
const Layout := preload("res://scripts/bowling/distributor_layout.gd")
const SETTING := "BOWLINGSIM_CPP"
const MID := Vector3.UP * Pin.HEIGHT_M * 0.5
var previous: StringName
var had_setting: bool
var setting: String
var hall: BowlingLane


func before_each() -> void:
	previous = Config.game_mode
	had_setting = OS.has_environment(SETTING)
	setting = OS.get_environment(SETTING)
	OS.set_environment(SETTING, "0")
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	hall = BowlingLane.new()
	TestPhysicsWorld.mount(self, hall)
	await wait_physics_frames(4)
	TestPhysicsWorld.clear_band(hall)
	hall.controller.clock_running = true
	assert_null(hall.deck.belts.solver)


func after_each() -> void:
	if had_setting:
		OS.set_environment(SETTING, setting)
	else:
		OS.unset_environment(SETTING)
	ComponentRegistry.clear()
	Config.set_game_mode(previous)


func test_the_straight_cords_carry_a_pin_into_its_slot_and_the_rack_drops() -> void:
	var spots: Array[int] = [8, 6, 7, 10]
	await wait_physics_frames(30)
	var pins: Array[Pin] = []
	for i: int in 4:
		pins.append(TestPhysicsWorld.open_slot(hall.views[i].deck, spots[i]))
	await wait_physics_frames(60)
	for i: int in 4:
		TestPhysicsWorld.ride(hall.views[i].deck, pins[i], -1 if spots[i] in Layout.LEFT else 1)
	await wait_physics_frames(720)
	for i: int in 4:
		var deck := hall.views[i].deck
		assert_same(deck.next_pin(spots[i]), pins[i], "slot %02d" % spots[i])
		assert_true(pins[i].is_still())
		deck.receive_rack()
	await wait_physics_frames(240)
	for i: int in 4:
		assert_eq(hall.views[i].deck.loaded_count(), 10, "slot %02d" % spots[i])


func test_a_full_table_sends_the_pin_down_its_chute() -> void:
	await wait_physics_frames(30)
	var pins: Array[Pin] = []
	for i: int in 4:
		var deck := hall.views[i].deck
		pins.append(deck.pins[20])
		TestPhysicsWorld.ride(deck, pins[i], 1 if i % 2 else -1)
	await wait_physics_frames(960)
	for i: int in 4:
		var deck := hall.views[i].deck
		var at := pins[i].global_transform * MID
		assert_lt(at.y, 0.5, "lane %d: the pin is off the table" % deck._number)
		assert_lt(at.z, deck.pit_edge_z, "lane %d: the pin is back in the pit" % deck._number)
		for spot: int in range(1, 11):
			assert_not_null(deck.next_pin(spot), "lane %d slot %02d stays full" % [deck._number, spot])
