extends GutTest
## A pin put back above the elevator should move into an open station
## without crossing the distributor housing or a foreign obstruction.
## Both spares are on their bows (docs/adr/0007). The one in the hand leaves bow 01 open.

const MID := Vector3.UP * Pin.HEIGHT_M * 0.5
const Overlap := preload("res://tests/game/pin_overlap.gd")
const Lane := preload("res://scripts/bowling/distributor_lane.gd")
## The layers on which the guided pin used to touch nothing.
const MASK := PhysicsLayers.WORLD | PhysicsLayers.PIN_CONTACT | PinDeck.FEED_MASK
## The limit for one delivery in test_rigid_transfers.gd.
const DELIVERY := 420
## How far a loose body that waits may stir. As for the braked rollers in test_rigid_transfers.gd.
const REST_M := 0.006
## A body that strikes another dips into it for a moment. In trials that was up to 6.1 mm in a fixed
## rail and 7.0 mm in a sprung guide.
const SUNK_M := 0.008
## A third of a second later the engine has pushed the two apart again. What stays is Jolt's slop
## and what the belts press into it. In trials that was up to 1.3 mm.
const STILL_M := 0.002
const SETTLE := 40
const WALL := Vector3(0.28, 0.35, 0.03)
var center: BowlingCenter
var deck: PinDeck


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	center = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(center)
	TestPhysicsWorld.load_tables(center.lane)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	deck = center.lane.deck


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _drop(point: Vector3, axis: Basis) -> Pin:
	var pin := deck.free_distributor_pin()
	pin.hold()
	pin.release_at(Transform3D(axis, point - axis.y * Pin.HEIGHT_M * 0.5))
	pin.shark_return = true
	return pin


func _barrier(point: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	var shape := BoxShape3D.new()
	shape.size = WALL
	var collision := CollisionShape3D.new()
	collision.shape = shape
	body.add_child(collision)
	body.collision_layer = PhysicsLayers.WORLD
	body.collision_mask = PhysicsLayers.PINS
	center.add_child(body)
	body.global_position = point
	return body


## The pin rides on belts, rails and bows (docs/RIGID_MACHINE.md), so it touches steel all the way.
## It may rest against the housing and strike the wall, but not sink into them, nor into any other
## part of the machine. The pin's contact list has the depth from before the last step, so each
## depth is also measured with a shape query. Returns true if it came up against the wall.
func _follow(pin: Pin, wall: StaticBody3D = null, limit: int = DELIVERY) -> bool:
	var last := pin.global_transform
	var largest := 0.0
	var in_housing := 0.0
	var in_wall := 0.0
	var struck := false
	var sunk := {}
	for tick: int in limit:
		await get_tree().physics_frame
		var current := pin.global_transform
		largest = maxf(largest, (last * MID).distance_to(current * MID))
		last = current
		var depths := Overlap.depths(pin, MASK, true)
		for body: CollisionObject3D in depths:
			if body == wall:
				struck = true
				in_wall = maxf(in_wall, depths[body])
				continue
			if depths[body] > SUNK_M:
				sunk[body.name] = [tick, depths[body]]
		var state := PhysicsServer3D.body_get_direct_state(pin.get_rid())
		for i: int in state.get_contact_count():
			var body := state.get_contact_collider_object(i) as Node
			var gap := state.get_contact_local_position(i) - state.get_contact_collider_position(i)
			var depth := -gap.dot(state.get_contact_local_normal(i))
			if wall != null and body == wall:
				struck = true
				in_wall = maxf(in_wall, depth)
			elif ComponentRegistry.component_of(body) == &"distributor.assembly":
				in_housing = maxf(in_housing, depth)
		if pin.spot > 0:
			break
	assert_lt(largest, 0.035, "the belt cannot jump straight into the final seat")
	assert_lte(in_housing, Overlap.allowed(), "no more than two resting bodies overlap")
	assert_lt(in_wall, SUNK_M, "nor into the wall")
	assert_true(sunk.is_empty(), "nor into any other part: %s" % sunk)
	await wait_physics_frames(SETTLE)
	var resting := Overlap.depths(pin, MASK, true)
	for body: CollisionObject3D in resting:
		if body is StaticBody3D and not _driven(body):
			assert_lt(resting[body], STILL_M, "%s holds the pin on its surface" % body.name)
	return struck


## Cords and bows run under the load and give way.
func _driven(body: CollisionObject3D) -> bool:
	return deck.belts.motor.runs.has(body.get_rid()) or deck.transfers.belt.runs.has(body.get_rid())


func test_guard_stops_an_outer_return_until_the_path_is_clear() -> void:
	# Station 03 is taken, 06 and 09 are open, so 10 comes next on this side (docs/adr/0007, section 3).
	deck.reset_all(1)
	for other: Pin in deck.pins:
		if other.state == Pin.State.DISTRIBUTOR and other.spot in [6, 9, 10]:
			deck.take_carried_pin(other)
	# The wall stands across the run to station 10, between its two guides. Both places are from a trial.
	var wall := _barrier(Vector3(0.305, 1.08, -19.18))
	wall.rotation.y = PI / 2.0
	# The stop rail closes the outer run from behind. The hand lays the pin on the inner cords.
	var pin := _drop(Vector3(0.1524, 1.12, -19.38), Basis(Vector3.RIGHT, -PI / 2))
	assert_true(pin.contacts_at(pin.global_transform, Pin.SERVICE_MASK).is_empty())
	assert_true(await _follow(pin, wall), "the wall stops it")
	assert_eq(pin.state, Pin.State.DISTRIBUTOR)
	assert_eq(pin.spot, 0)
	assert_lt((pin.global_transform * MID).x, wall.global_position.x - PinDeck.PIN_RADIUS_M)
	var stopped := pin.global_transform
	await wait_physics_frames(10)
	assert_lt((pin.global_transform * MID).distance_to(stopped * MID), REST_M, "the rollers push, the wall holds")
	wall.queue_free()
	await _follow(pin)
	assert_eq(pin.state, Pin.State.DISTRIBUTOR)
	assert_eq(pin.spot, 10)
	assert_eq(center.lane.view.shark.pins_passed, 0)


func test_transverse_pin_clears_the_fixed_distributor_frame() -> void:
	# Crosswise between the shark and the cords. Over the stations it would lie on the guides for good.
	# The place is from a trial.
	var pin := _drop(Vector3(0.0, 1.16, -19.68), Basis(Vector3.BACK, PI / 2))
	assert_true(pin.contacts_at(pin.global_transform, Pin.SERVICE_MASK).is_empty())
	# The old limit of 145 ticks, and the time the cords need for the 0.56 m that the start moved back.
	await _follow(pin, null, 145 + ceili(0.56 / Lane.RUN_SPEED * Engine.physics_ticks_per_second))
	assert_eq(pin.state, Pin.State.DISTRIBUTOR)
	assert_eq(pin.spot, 3)
	assert_eq(center.lane.view.shark.pins_passed, 0)


func test_fork_returns_to_the_near_run_without_a_jump() -> void:
	var wall := _barrier(Vector3(-0.15, 1.06, -19.38))
	# Start clear of the raised wedge and blade so the pin lands by gravity.
	var pin := _drop(Vector3(-0.035, PinDeck.BELT_TOP + 0.31, -19.71), Basis(Vector3.RIGHT, -PI / 2))
	assert_true(pin.contacts_at(pin.global_transform, PhysicsLayers.WORLD | PhysicsLayers.SHARK_FIN).is_empty())
	assert_true(await _follow(pin, wall), "the wall stops it")
	assert_eq(pin.state, Pin.State.DISTRIBUTOR)
	assert_eq(pin.spot, 0)
	assert_lt((pin.global_transform * MID).z, wall.global_position.z)
	wall.queue_free()
	await _follow(pin)
	assert_eq(pin.state, Pin.State.DISTRIBUTOR)
	assert_eq(pin.spot, 1, "the far bow of this side comes first (docs/adr/0007, section 3)")
	assert_eq(center.lane.view.shark.pins_passed, 0)


func test_hand_drop_on_the_live_belt_stops_at_a_wall() -> void:
	var player := PlayerController.find(get_tree())
	var hand := HandGrab.find(get_tree())
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	var pin := deck.free_distributor_pin()
	# Hold the eye still directly over the chosen run during the drop.
	player.set_physics_process(false)
	player.set_look(0.0, 0.0)
	player.global_position += Vector3(0.19, 1.22, -19.12) - player.eye.global_transform * HandGrab.HOLD_OFFSET
	hand.take_pin(pin)
	TestPhysicsWorld.stage_grip(hand, hand.hold_transform())
	await wait_physics_frames(30)
	assert_true(hand.drop(), hand.last_refusal)
	var wall := _barrier(Vector3(0.16, 1.09, -18.80))
	assert_true(await _follow(pin, wall), "the wall stops it")
	assert_eq(pin.state, Pin.State.DISTRIBUTOR)
	assert_eq(pin.spot, 0)
	var stopped := pin.global_transform
	assert_lt((stopped * MID).z, wall.global_position.z)
	await wait_physics_frames(10)
	assert_lt((pin.global_transform * MID).distance_to(stopped * MID), REST_M, "the belt pushes, the wall holds")
	wall.queue_free()
	await _follow(pin)
	assert_eq(pin.state, Pin.State.DISTRIBUTOR)
	assert_eq(pin.spot, 3, "the far bow of this side comes first")
