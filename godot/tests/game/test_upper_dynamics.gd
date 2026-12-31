extends GutTest
const Layout := preload("res://scripts/bowling/distributor_layout.gd")
const MID := Vector3.UP * Pin.HEIGHT_M * 0.5
const DT := 1.0 / 120.0
const CORD := 1 << 30
var run: StaticBody3D
var deck: PinDeck
var previous: StringName


func before_each() -> void:
	previous = Config.game_mode
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	var hall := BowlingLane.new()
	TestPhysicsWorld.mount(self, hall)
	await wait_physics_frames(6)
	hall.controller.clock_running = true
	deck = hall.deck
	# Isolate this powered cord pair from the nearby bow and ejector
	# so no other surfaces can provide a lateral impulse in these tests.
	run = deck._part(&"distributor.belt").get_node("CordRun2")
	run.collision_layer |= CORD


func after_each() -> void:
	Config.set_game_mode(previous)
	ComponentRegistry.clear()


## Start with the actual mass center offset from the travel line.
func _load(clearance: float, velocity: Vector3, yaw_rate: float, tilt := 0.0) -> Pin:
	var pin := deck.pins[0]
	var center := Vector3(deck._center_x + Layout.LANES[2] - Layout.GAP, deck._path_points[deck._shark_index].y + clearance, Layout.REAR_Z + 0.32)
	var axis := Basis(Vector3.UP, 0.04 if tilt == 0.0 else 0.0) * Basis(Vector3.RIGHT, -PI * 0.5 - tilt)
	pin.spot = 0
	# Remove air drag to compare the first free steps with ballistic motion.
	pin.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	pin.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	pin.release_at(Transform3D(axis, center - axis * MID), Pin.State.DISTRIBUTOR)
	pin.collision_layer = 0
	pin.collision_mask = CORD
	pin.linear_velocity = velocity
	pin.angular_velocity = Vector3.UP * yaw_rate
	return pin


func test_air_gap_preserves_both_arrival_rates_until_contact() -> void:
	var velocity := Vector3(0.21, 0.1, 0.34)
	var pin := _load(0.058, velocity, 0.85)
	var start := pin.to_global(pin.center_of_mass)
	var axis := pin.global_basis.y
	for tick: int in 5:
		await get_tree().physics_frame
	var shift := pin.to_global(pin.center_of_mass) - start
	var time := 5.0 * DT
	assert_almost_eq(shift.x, velocity.x * time, 0.00001)
	assert_almost_eq(shift.z, velocity.z * time, 0.00003)
	assert_almost_eq(shift.y, velocity.y * time - 0.5 * deck._gravity * time * (time + DT), 0.0001)
	assert_almost_eq(axis.signed_angle_to(pin.global_basis.y.slide(Vector3.UP), Vector3.UP), 0.85 * time, 0.0001)
	assert_almost_eq(pin.linear_velocity.z, velocity.z, 0.00001)
	for tick: int in 40:
		await get_tree().physics_frame
	assert_gt(pin.linear_velocity.z, velocity.z + 0.1, "traction begins after landing")


func test_unloaded_guides_do_not_erase_a_glancing_arrival() -> void:
	var velocity := Vector3(-0.2, 0.0, 0.72)
	var pin := _load(0.0, velocity, -0.54)
	run.physics_material_override.friction = 0.0
	run.physics_material_override.rough = false
	# The drive applies its own friction at the contact (belt_traction.gd).
	deck.belts.motor.runs[run.get_rid()].grip = 0.0
	pin.physics_material_override.friction = 0.0
	var start := pin.to_global(pin.center_of_mass)
	var axis := pin.global_basis.y
	for tick: int in 8:
		await get_tree().physics_frame
	var shift := pin.to_global(pin.center_of_mass) - start
	var time := 8.0 * DT
	# Even smooth cords carry a normal load at their radiused edges.
	# The glancing velocity and yaw survive the first contact.
	assert_has(pin.get_colliding_bodies(), run)
	assert_lt(shift.x, 0.5 * velocity.x * time)
	assert_almost_eq(shift.z, velocity.z * time, 0.002)
	assert_lt(axis.signed_angle_to(pin.global_basis.y.slide(Vector3.UP), Vector3.UP), -0.25 * time)
	assert_almost_eq(pin.linear_velocity.z, velocity.z, 0.05)


func test_tilted_crown_touches_the_cords_before_the_belly() -> void:
	var pin := _load(0.08, Vector3.ZERO, 0.0, 0.35)
	run.physics_material_override.friction = 0.0
	run.physics_material_override.rough = false
	pin.physics_material_override.friction = 0.0
	for tick: int in 24:
		await get_tree().physics_frame
		if pin.angular_velocity.length() > 0.01:
			break
	assert_has(pin.get_colliding_bodies(), run)
	assert_gt(pin.angular_velocity.x, 0.01, "a strike at the crown pitches the base down")
	var lowest := INF
	for ring: Vector2 in Pin.PROFILE:
		var edge := pin.to_global(Vector3.UP * ring.x).y - ring.y * pin.global_basis.y.slide(Vector3.UP).length()
		lowest = minf(lowest, edge)
		if ring == Pin.PROFILE[5]:
			assert_gt(edge, PinDeck.BELT_TOP + 0.02)
	assert_almost_eq(lowest, PinDeck.BELT_TOP, 0.002)
