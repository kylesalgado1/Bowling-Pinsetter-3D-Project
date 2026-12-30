extends GutTest
## Exercise both the constrained solver and the real sleeve/hand collision
## queries. A pin stuck on one route must never advance a different one.

var _native: RefCounted
var _pose := Transform3D.IDENTITY
var _clear := true
var _mode: StringName
var _mounted := false


func before_each() -> void:
	_mode = Config.game_mode
	_native = GsPhysics.create(&"GsOverflow")
	if OS.get_environment("BOWLINGSIM_NATIVE") == "0" or OS.get_environment("BOWLINGSIM_CPP") == "0":
		assert_null(_native)
	else:
		assert_not_null(_native)


func after_each() -> void:
	if _mounted:
		await wait_physics_frames(1)
		ComponentRegistry.clear()
		Config.set_game_mode(_mode)
	_mounted = false
	_native = null


func _place(pose: Transform3D) -> bool:
	if _clear:
		_pose = pose
	return _clear


func _belt(mass: float) -> void:
	_native.configure(PackedVector3Array([Vector3.ZERO, Vector3.RIGHT]), [Basis.IDENTITY, Basis.IDENTITY],
		1, Pin.HEIGHT_M * 0.5, Pin.COG_HEIGHT_M, mass, Pin.MOMENTS.x, Pin.FRICTION, 0.0)


func test_belt_slips_under_load_and_cannot_bank_travel_at_a_blockage() -> void:
	if _native == null:
		return
	_belt(Pin.MASS_KG)
	assert_false(_native.advance(0.05, true, 1.4, 9.8, _place))
	var light: Vector4 = _native.motion()
	assert_gt(light.x, 0.0)
	assert_gt(light.y, 0.0)
	assert_almost_eq(light.x + light.y, 1.4, 0.0001)
	_belt(Pin.MASS_KG * 2.0)
	_native.advance(0.05, true, 1.4, 9.8, _place)
	var heavy: Vector4 = _native.motion()
	assert_lt(heavy.x, light.x)
	assert_gt(heavy.y, light.y)
	var before := _pose
	_clear = false
	assert_false(_native.advance(1.0, true, 1.4, 9.8, _place))
	var jam: Vector4 = _native.motion()
	assert_eq(_pose, before)
	assert_eq(jam.x, 0.0)
	assert_almost_eq(jam.y, 1.4, 0.0001)
	assert_eq(jam.z, 1.0)
	assert_eq(jam.w, heavy.w)
	_clear = true
	_native.advance(1.0 / 120.0, true, 1.4, 9.8, _place)
	assert_between(_pose.origin.x - before.origin.x, 0.00001, 0.001)
	assert_eq(_native.motion().z, 0.0)


func test_guide_contact_turns_the_ends_against_inertia_and_preserves_the_mark() -> void:
	if _native == null:
		return
	var guide := PackedVector3Array([Vector3.ZERO, Vector3.RIGHT])
	var turn := Basis(Vector3.RIGHT, 0.5) * Basis(Vector3.UP, 1.2)
	var deflection: Array[float] = []
	for multiplier: float in [1.0, 4.0]:
		_native.configure(guide, [Basis.IDENTITY, turn], 1, Pin.HEIGHT_M * 0.5, Pin.COG_HEIGHT_M,
			Pin.MASS_KG, Pin.MOMENTS.x * multiplier, Pin.FRICTION, 1.4)
		_native.advance(0.01, true, 1.4, 9.8, _place)
		deflection.append(Vector3.UP.angle_to(_pose.basis.y))
		assert_almost_eq(_pose.basis.x, Vector3.RIGHT, Vector3.ONE * 0.00001)
	assert_gt(deflection[1], 0.0)
	assert_gt(deflection[0], deflection[1])


func _mount() -> BowlingCenter:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	var hall := (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(hall)
	_mounted = true
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	return hall


func _touches(pin: Pin, object: Node) -> bool:
	var state := PhysicsServer3D.body_get_direct_state(pin.get_rid())
	for i: int in state.get_contact_count():
		var body := state.get_contact_collider_object(i) as Node
		if body == object or object.is_ancestor_of(body):
			return true
	return false


func test_gravity_and_the_sleeve_wall_turn_a_released_pin_without_a_carrier() -> void:
	var hall := await _mount()
	hall.controls.set_stop_run(false)
	var deck := hall.lane.deck
	var pin := deck.free_distributor_pin()
	deck.take_carried_pin(pin)
	pin.place(deck.sock_entry(1.0))
	pin.max_contacts_reported = 16
	var start := pin.global_position
	assert_true(deck.feed_sock(pin, 1.0))
	assert_eq(pin.global_position, start)
	assert_false(pin.freeze)
	assert_false(deck._on_path.has(pin))
	var sleeve := deck._chute.get_node("OverflowSockRight")
	var touched := false
	var turned := false
	var prior := start
	var max_step := 0.0
	for tick: int in 90:
		await get_tree().physics_frame
		assert_false(pin.freeze)
		assert_false(deck._on_path.has(pin))
		max_step = maxf(max_step, pin.global_position.distance_to(prior))
		prior = pin.global_position
		if tick == 5:
			assert_almost_eq(pin.linear_velocity.y, -9.8 * 6 / 120.0, 0.02)
			assert_almost_eq(pin.global_position.x, start.x, 0.001)
		if _touches(pin, sleeve):
			touched = true
		if touched and pin.linear_velocity.x < -0.1 and pin.global_basis.y.angle_to(Vector3.UP) > 0.05:
			turned = true
		if prior.y < deck._band_y + 0.05:
			break
	assert_true(touched)
	assert_true(turned)
	assert_lt(prior.x, start.x - 0.08)
	assert_lt(prior.y, deck._band_y + 0.05)
	assert_lt(max_step, 0.05)


func test_passive_vertical_drop_conserves_energy_and_restarts_from_rest() -> void:
	if _native == null:
		return
	var half := Pin.HEIGHT_M * 0.5
	_native.configure(PackedVector3Array([Vector3.ZERO, Vector3.DOWN]), [Basis.IDENTITY, Basis.IDENTITY],
		0, half, Pin.COG_HEIGHT_M, Pin.MASS_KG, Pin.MOMENTS.x, Pin.FRICTION, 0.0)
	assert_false(_native.powered())
	_native.advance(0.1, false, 0.0, 9.8, _place)
	var drop := -_pose.origin.y - half
	var state: Vector4 = _native.motion()
	assert_almost_eq(drop, 0.049, 0.00001)
	assert_almost_eq(state.x * state.x, 2.0 * 9.8 * drop, 0.00001)
	_clear = false
	_native.advance(0.5, false, 0.0, 9.8, _place)
	_clear = true
	_native.advance(0.1, false, 0.0, 9.8, _place)
	assert_almost_eq(-_pose.origin.y - half, 2.0 * drop, 0.00001)


func test_lip_preserves_incoming_speed_and_spends_the_tick_once() -> void:
	if _native == null:
		return
	var lip := Vector3.RIGHT * 0.014
	var half := Pin.HEIGHT_M * 0.5
	_native.configure(PackedVector3Array([Vector3.ZERO, lip, lip + Vector3.DOWN]),
		[Basis.IDENTITY, Basis.IDENTITY, Basis.IDENTITY], 1, half, Pin.COG_HEIGHT_M,
		Pin.MASS_KG, Pin.MOMENTS.x, Pin.FRICTION, 1.4)
	assert_true(_native.powered())
	# 10 ms to reach the lip. The remaining 8 ms are in free descent.
	_native.advance(0.018, true, 1.4, 9.8, _place)
	assert_false(_native.powered())
	assert_almost_eq(_pose.origin.x, lip.x, 0.00001)
	assert_almost_eq(-_pose.origin.y - half, 1.4 * 0.008 + 4.9 * 0.008 ** 2, 0.00001)
	_native.advance(0.01, false, 0.0, 9.8, _place)
	assert_almost_eq(-_pose.origin.y - half, 1.4 * 0.018 + 4.9 * 0.018 ** 2, 0.00001)


func test_four_real_sleeves_jam_and_release_without_power_or_pin_substitution() -> void:
	var hall := await _mount()
	var feeds: Array[Pin] = []
	var plugs: Array[Pin] = []
	var sides := [-1.0, 1.0, 1.0, -1.0]
	for i: int in 4:
		var deck := hall.lane.views[i].deck
		assert_eq(hall.controls.operate(ComponentRegistry.mounted_id(OperatorControls.STOP_RUN, i + 1)), "")
		var side: float = sides[i]
		var sleeve := deck._chute.get_node("OverflowSockLeft" if side < 0.0 else "OverflowSockRight") as MeshInstance3D
		var plug := deck.free_distributor_pin()
		deck.take_carried_pin(plug)
		plug.place(sleeve.global_transform.translated_local(Vector3.DOWN * (Pin.HEIGHT_M * 0.5 + 0.16)))
		plug.collision_layer = PhysicsLayers.HELD_PIN
		plugs.append(plug)
		var pin := deck.free_distributor_pin()
		deck.take_carried_pin(pin)
		pin.place(deck.sock_entry(side))
		pin.max_contacts_reported = 16
		assert_true(deck.feed_sock(pin, side))
		feeds.append(pin)
	var touched := [false, false, false, false]
	for tick: int in 90:
		await get_tree().physics_frame
		for i: int in 4:
			if _touches(feeds[i], plugs[i]):
				touched[i] = true
	for i: int in 4:
		var deck := hall.lane.views[i].deck
		assert_true(touched[i], "the lodged pin physically blocks the released body")
		assert_false(feeds[i].freeze)
		assert_false(deck._on_path.has(feeds[i]))
		assert_lt(feeds[i].global_position.y, deck.sock_entry(sides[i]).origin.y)
		if i % 2 == 0:
			plugs[i].hold()
	await wait_physics_frames(145)
	for i: int in [1, 3]:
		# A resting pin can settle sideways around the rounded crown.
		# Its base remains near that crown while the other two fall.
		var crown := plugs[i].to_global(Vector3.UP * Pin.HEIGHT_M)
		assert_lt(feeds[i].global_position.distance_to(crown), PinDeck.PIN_RADIUS_M * 1.5)
		assert_false(feeds[i].freeze)
		plugs[i].hold()
	for i: int in [0, 2]:
		assert_lt(feeds[i].to_global(Vector3.UP * Pin.HEIGHT_M * 0.5).y, 0.0)
	await wait_physics_frames(180)
	for i: int in 4:
		var deck := hall.lane.views[i].deck
		var center := feeds[i].to_global(Vector3.UP * Pin.HEIGHT_M * 0.5)
		assert_false(feeds[i].freeze)
		assert_false(deck._on_path.has(feeds[i]))
		assert_between(center.y, deck._band_y, deck._band_y + 0.20)
		assert_eq(deck.pins.size(), 22)
		assert_true(deck.pins.has(feeds[i]))
		assert_eq(deck.standing_mask(), 1023)
