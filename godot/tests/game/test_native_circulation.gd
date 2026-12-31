extends GutTest
## Physical lift -> contact -> Rust watchdog. Exercise the actual mounts,
## including service and recovery, without bypassing the lane controls.

const Station := preload("res://scripts/interaction/field_station.gd")
const Layout := preload("res://scripts/bowling/distributor_layout.gd")
const EC := &"elevator.switch_ec"
var hall: BowlingCenter
var lanes: LaneController
var before: Array
const LID := &"elevator.rear_guard"


func before_each() -> void:
	before = [Config.game_mode, Config.assistance_level, Config.rng_seed]
	ComponentRegistry.clear()
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 779), "")
	TestPhysicsWorld.load_tables(hall.lane)
	lanes = hall.lane.controller
	lanes.clock_running = false
	lanes.configure_probabilities(FaultProfiles.factory(FaultProfiles.CUSTOM), 779)


func after_each() -> void:
	UiRoot.find(get_tree()).close_all()
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(before[0])
	Config.set_assistance_level(before[1])
	Config.rng_seed = before[2]


func _key(number: int, id: StringName) -> void:
	assert_eq(hall.controls.operate(ComponentRegistry.mounted_id(id, number)), "")


func _station(number: int) -> Station:
	var player: PlayerController = hall.services.player
	var hands: InteractionSystem = hall.services.interaction
	var id := ComponentRegistry.mounted_id(EC, number)
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	assert_true(hands.select(id))
	# Work from the grating beside the switch, clear of the sliding guard.
	var grate := ComponentRegistry.world_aabb(&"lane.mechanic_walkway" if number <= 2 else &"lane.mechanic_walkway@3")
	var ec := ComponentRegistry.world_aabb(id).get_center()
	player.global_position = Vector3(ec.x - 0.80, grate.end.y + 0.01, ec.z - 0.56)
	player.velocity = Vector3.ZERO
	assert_true(player.fits_at(player.global_position, PlayerController.CAPSULE_HEIGHT))
	var panel := Station.new(hands, id)
	assert_eq(panel.access(), "")
	return panel


func _sprockets(view: PinsetterView) -> Array[Node]:
	return view._rig_node(&"elevator.assembly").find_children("Sprocket*", "MeshInstance3D", false, false)


## Catch a stale scrolling strip, a reversed wheel or a chain pin that
## leaves its shovel behind during either of the two wraps.
func test_both_strands_drive_fourteen_axles_and_mesh_on_both_ends_of_each_lift() -> void:
	for view: PinsetterView in hall.lane.views:
		var lift := view.elevator
		var spacing := lift._links_per_pitch
		var link_count := lift._shovels.size() * spacing
		assert_eq(spacing, 18)
		assert_eq(link_count, 252)
		assert_almost_eq(lift._link_pitch, 0.015875, 0.000001)
		assert_almost_eq(lift._upper_centre.y, 1.59225 - ElevatorDrive.DROP_M, 0.00001)
		assert_almost_eq(lift._lower_centre.y, -0.23207 - ElevatorDrive.DROP_M, 0.00001)
		var chain := view._rig_node(&"elevator.chain")
		var strands := chain.find_children("*", "MultiMeshInstance3D", false, false)
		var wheels := _sprockets(view)
		if lift.physics == null:
			assert_true(strands.is_empty())
			assert_true(lift.has_chain_scroll())
			continue
		assert_eq(strands.size(), 2, "lane %d" % view.number)
		assert_eq(wheels.size(), 4, "lane %d" % view.number)
		if strands.size() != 2 or wheels.size() != 4:
			continue
		for strand: MultiMeshInstance3D in strands:
			assert_eq(strand.multimesh.instance_count, link_count)
			assert_almost_eq(absf(strand.position.x), 0.272, 0.00001)
		assert_lt(strands[0].position.x * strands[1].position.x, 0.0)
		for phase: float in [0.025, 0.084, 0.144, 0.19]:
			lift.advance = phase
			lift._pose_chain()
			var posed: PackedFloat32Array = strands[0].multimesh.buffer
			var contacts: PackedVector2Array = lift.physics.link_loads(phase)
			if posed.size() != 12 * link_count or contacts.size() != link_count:
				fail_test("Rendered and simulated chains must have %d links" % link_count)
				continue
			var worst_pitch := 0.0
			for i: int in link_count:
				var j := i * 12
				var point := Vector3(posed[j + 3], posed[j + 7], posed[j + 11])
				var axis := Vector3(posed[j + 1], posed[j + 5], posed[j + 9])
				var k := (i + 1) % link_count * 12
				var next := Vector3(posed[k + 3], posed[k + 7], posed[k + 11])
				worst_pitch = maxf(worst_pitch, (point + axis * lift._link_pitch).distance_to(next))
				if i % spacing == 0:
					var flight: Node3D = lift._shovels[floori(float(i) / spacing)].node
					assert_lt(flight.global_position.distance_to(chain.to_global(point)), 0.00005)
			assert_lt(worst_pitch, 0.00001, "each link ends at the next roller, including closure")
			for wheel: MeshInstance3D in wheels:
				var side := 1.0 if wheel.global_position.y > 0.0 else -1.0
				var engaged := 0
				var worst_angle := 0.0
				for i: int in contacts.size():
					if contacts[i].y != side:
						continue
					var j := i * 12
					var at := chain.to_global(Vector3(0, posed[j + 7], posed[j + 11]))
					var p := wheel.to_local(at)
					worst_angle = maxf(worst_angle, absf(angle_difference(0.0, atan2(-p.y, p.z) * 22.0)))
					engaged += 1
				assert_gte(engaged, 10)
				assert_lt(worst_angle, 0.01, "engaged rollers sit between teeth")


func test_chain_remembers_a_partly_engaged_clutch_and_accepts_older_saves() -> void:
	var lift := lanes.machine_view(2).elevator
	var clutch := lift.feed_clutch
	clutch.step(0.1, 100.0, 0.0)
	var ratio := clutch.ratio
	var load_n := clutch.pressure_n
	assert_gt(ratio, 1.0)
	var saved: Dictionary = JSON.parse_string(JSON.stringify(lift.capture()))
	lift.reset()
	assert_eq(clutch.ratio, 1.0)
	assert_true(ElevatorDrive.valid_checkpoint(saved))
	lift.restore_checkpoint(saved)
	assert_almost_eq(clutch.ratio, ratio, 0.00001)
	assert_almost_eq(clutch.pressure_n, load_n, 0.00001)
	assert_true(clutch.engaged)
	saved.clutch.ratio = -1.0
	assert_false(ElevatorDrive.valid_checkpoint(saved))
	saved.erase("clutch")
	assert_true(ElevatorDrive.valid_checkpoint(saved))
	lift.restore_checkpoint(saved)
	assert_eq(clutch.ratio, 1.0)
	assert_false(clutch.engaged)


func test_sprocket_phase_survives_multiple_loops_and_checkpoint_restore() -> void:
	var view := lanes.machine_view(2)
	var lift := view.elevator
	var wheels := _sprockets(view)
	if lift.physics == null:
		return
	assert_eq(wheels.size(), 4)
	if wheels.size() != 4:
		return
	lift.advance = 0.057
	lift._pose_chain()
	var initial: Basis = wheels[0].basis
	lift._move(lift._length * 2.0)
	var pockets := (2 * lift._shovels.size() * lift._links_per_pitch) % 22
	var expected := Basis(Vector3.RIGHT, -TAU * pockets / 22.0) * initial
	assert_true(wheels[0].basis.is_equal_approx(expected))
	var save: Dictionary = JSON.parse_string(JSON.stringify(lift.capture()))
	lift.reset()
	assert_true(ElevatorDrive.valid_checkpoint(save))
	lift.restore_checkpoint(save)
	assert_true(wheels[0].basis.is_equal_approx(expected))
	save.erase("turns")
	assert_true(ElevatorDrive.valid_checkpoint(save))
	lift.restore_checkpoint(save)
	assert_true(wheels[0].basis.is_equal_approx(initial), "legacy checkpoint starts at first lap")
	save.turns = -1
	assert_false(ElevatorDrive.valid_checkpoint(save))


## Measure the rendered flanks at the zero-angle +Z roller pocket. A
## roller of radius 4.6 mm must seat without cutting into either tooth.
func test_a_roller_clears_both_tooth_flanks_with_less_than_half_a_mm_of_play() -> void:
	var view := lanes.machine_view(1)
	var lift := view.elevator
	if lift.physics == null:
		return
	var wheel := _sprockets(view)[0] as MeshInstance3D
	var points := wheel.mesh.get_faces()
	var pitch: Vector4 = lift.physics.sprockets(lift.advance)
	var center := Vector2(0, pitch.z)
	var clearance := INF
	for i: int in range(0, points.size(), 3):
		for j: int in 3:
			var first := points[i + j]
			var second := points[i + (j + 1) % 3]
			if first.z < 0.047 or second.z < 0.047:
				continue
			var closest := Geometry2D.get_closest_point_to_segment(center,
				Vector2(first.y, first.z), Vector2(second.y, second.z))
			clearance = minf(clearance, center.distance_to(closest) - 0.0046)
	assert_between(clearance, 0.0, 0.0005)


func test_only_a_seated_pin_adds_weight_to_its_chain_pins() -> void:
	var view := lanes.machine_view(3)
	var lift := view.elevator
	if lift.physics == null:
		return
	assert_true(lift.physics.has_method("link_loads"), "inspect the actual lift tensions")
	if not lift.physics.has_method("link_loads"):
		return
	var deck := view.deck
	var pin := deck.pins[0]
	pin.carry(null, Transform3D.IDENTITY, Pin.State.PATH)
	deck._queue_pin(pin)
	deck._on_path[pin].tray = 3
	lift.on_game_time(0.0)
	var empty: PackedVector2Array = lift.physics.link_loads(lift.advance)
	deck._on_path[pin].lift_s = lift.shovel_s(3)
	lift.on_game_time(0.0)
	var loaded: PackedVector2Array = lift.physics.link_loads(lift.advance)
	# The two strands split the load at the third shovel's axle.
	var axle := 2 * lift._links_per_pitch
	var difference := (loaded[axle].x - loaded[axle - 1].x) - (empty[axle].x - empty[axle - 1].x)
	assert_almost_eq(difference, pin.mass * 9.8 * 0.5, 0.1)
	view.deck._on_path.erase(pin)
	lift.on_game_time(0.0)
	var cleared: PackedVector2Array = lift.physics.link_loads(lift.advance)
	assert_almost_eq(cleared[axle].x, empty[axle].x, 0.001)


func test_real_roller_crossings_include_missing_flights_and_multiple_turns() -> void:
	var lift := lanes.machine_view(4).elevator
	if OS.get_environment("BOWLINGSIM_NATIVE") == "0" or OS.get_environment("BOWLINGSIM_CPP") == "0":
		assert_null(lift.physics)
		return
	assert_not_null(lift.physics)
	if lift.physics == null:
		return
	assert_eq(lift.physics.crossings(0.0, lift._length * 3.0), 42)
	var sample := GsPhysics.create(&"GsCirculation")
	var path: Dictionary = ComponentRegistry.build_record(PinsetterView.ASSET).paths[ElevatorDrive.PATH_ID]
	var edges: Array = path.ec_switch.s_window_m
	sample.configure(lift._upper_centre, lift._lower_centre, lift._radius, lift._length,
		lift._pitch, Vector2(edges[0], edges[1]), PackedVector2Array(lift._attitude_keys))
	for index: int in 13:
		var flight: Dictionary = lift._shovels[index]
		sample.add_flight(flight.rest, flight.rest_s, flight.rest_angle)
	assert_eq(sample.crossings(0.0, lift._length * 3.0), 39)
	var split := 1.25
	assert_eq(sample.crossings(0.0, split) + sample.crossings(split, lift._length), 13)
	assert_eq(sample.crossings(split, split), 0)


func test_chain_break_and_open_ec_have_different_motion_and_the_same_indication() -> void:
	var station := _station(4)
	var stopped := lanes.machine_view(4).elevator
	var spinning := lanes.machine_view(3).elevator
	assert_eq(station.apply("break_chain", true), "")
	lanes.machine_input(3, Station.Circuit.EVENT, {"id": String(EC), "action": "damage"})
	var start := stopped.advance
	var other := spinning.advance
	lanes.advance_clock(5.999)
	assert_eq(lanes.displayed_code(3), "")
	assert_eq(lanes.displayed_code(4), "")
	assert_eq(stopped.advance, start)
	assert_gt(spinning.advance, other + 0.4)
	assert_gt(spinning.pulses_sent, 0)
	lanes.advance_clock(0.001)
	assert_eq(lanes.displayed_code(3), "EJ")
	assert_eq(lanes.displayed_code(4), "EJ")
	assert_eq(lanes.displayed_code(1), "")
	assert_eq(lanes.displayed_code(2), "")
	_key(4, OperatorControls.STOP_RUN)
	assert_true(lanes.interact(ComponentRegistry.mounted_id(LID, 4), &"remove").validated)
	await wait_physics_frames(68)
	assert_true(hall.services.player.is_on_floor())
	assert_eq(station.apply("remove_chain"), "")
	assert_false(lanes.machine_view(4)._rig_node(&"elevator.chain").visible)
	var chain := lanes.machine_view(4)._rig_node(&"elevator.chain")
	var strip := chain.find_children("*", "CollisionShape3D", true, false)[0] as CollisionShape3D
	assert_true(strip.disabled, "a removed chain cannot still block a pin")
	var saved: Dictionary = JSON.parse_string(JSON.stringify(lanes.to_save()))
	assert_true(lanes.load_save(saved))
	assert_eq(stopped.chain_tension, 0)
	assert_eq(stopped.chain_wear, 1.0)
	assert_false(lanes.machine_view(4)._rig_node(&"elevator.chain").visible)
	var fresh := _station(4)
	assert_eq(fresh.apply("refit_chain"), "")
	assert_eq(stopped.chain_wear, 1.0, "refitting a failed part does not cure it")
	assert_eq(fresh.apply("remove_chain"), "")
	assert_eq(fresh.apply("new_chain"), "")
	assert_false(strip.disabled, "refitting restores the chain's collision envelope")
	assert_eq(stopped.chain_tension, 1, "a replacement needs adjustment")
	assert_eq(fresh.apply("raise_chain"), "")
	assert_true(lanes.interact(ComponentRegistry.mounted_id(LID, 4), &"reinstall").validated)
	await wait_physics_frames(68)
	_key(4, OperatorControls.STOP_RUN)
	_key(4, OperatorControls.RESET)
	assert_eq(lanes.verification_status(4), &"pending", "a fitted chain still has to move past EC")
	lanes.advance_clock(3.5)
	assert_eq(lanes.verification_status(4), &"passed")
	assert_eq(lanes.displayed_code(4), "")
	assert_eq(lanes.displayed_code(3), "EJ")


func test_virtual_hand_index_moves_actual_contact_without_an_energized_pulse() -> void:
	var panel := _station(1)
	var lift := panel.lift()
	assert_false(panel.apply("index_chain").is_empty())
	var pulses := lift.pulses_sent
	_key(1, OperatorControls.STOP_RUN)
	assert_string_contains(panel.apply("index_chain"), "rear guard")
	assert_true(lanes.machine_view(1).rear_guard.offers_removal())
	assert_true(lanes.interact(LID, &"remove").validated)
	await wait_physics_frames(68)
	assert_false(lanes.is_case_open(1))
	var open := false
	var closed := false
	var starting := lift.shovel_s(3)
	var wheels := _sprockets(lanes.machine_view(1))
	var prior_wheel: Basis = wheels[0].basis if not wheels.is_empty() else Basis.IDENTITY
	for i: int in lift._links_per_pitch:
		assert_eq(panel.apply("index_chain"), "")
		if not wheels.is_empty():
			var stepped := Basis(Vector3.RIGHT, TAU / 22.0) * prior_wheel
			assert_true(wheels[0].basis.is_equal_approx(stepped), "one tooth per reverse service step")
			prior_wheel = wheels[0].basis
		panel.meter.sample(lanes, 1, EC)
		var contact := panel.meter.resistance(Station.Meter.DEVICE, Station.Meter.COMMON)
		if lift.at_switch():
			closed = true
			assert_lt(contact, 1.0)
		else:
			open = true
			assert_true(is_inf(contact))
	assert_true(open and closed)
	assert_almost_eq(lift.shovel_s(3), starting - lift._pitch, 0.00001)
	assert_eq(lift.pulses_sent, pulses)
	var saved: Dictionary = JSON.parse_string(JSON.stringify(lanes.to_save()))
	var prior := lift.shovel_s(3)
	assert_true(lanes.load_save(saved))
	assert_almost_eq(lift.shovel_s(3), prior, 0.00001)
	saved.lifts[0].tension = -1
	assert_ne(LaneController.check_save_shape(saved), "")


func test_slipping_transmission_delays_ec_on_one_machine_and_runs_out_the_watchdog() -> void:
	var panel := _station(2)
	var slow := panel.lift()
	var normal := lanes.machine_view(1).elevator
	assert_eq(panel.apply("slack_chain", true), "")
	lanes.advance_clock(4.75)
	assert_gt(slow.chain_speed, 0.0)
	assert_lt(slow.chain_speed, 0.4 * normal.chain_speed)
	lanes.advance_clock(7.5)
	assert_eq(lanes.displayed_code(2), "EJ")
	assert_eq(lanes.displayed_code(1), "")
	assert_eq(lanes.displayed_code(3), "")
	assert_eq(lanes.displayed_code(4), "")


## Probe the actual running surfaces under the moving centre of gravity, or under both halves of
## the pin where it crosses from one pair of belts onto the next.
func _over_belts(pin: Pin) -> bool:
	const HALF := Vector3.UP * 0.10
	return _over_cord(pin, pin.center_of_mass) or (_over_cord(pin, pin.center_of_mass - HALF) and
			_over_cord(pin, pin.center_of_mass + HALF))


## Allow the slot between a lane's two 12 mm cords (19 mm each side).
func _over_cord(pin: Pin, point: Vector3) -> bool:
	var space := pin.get_world_3d().direct_space_state
	var load_point := pin.to_global(point)
	load_point.y = PinDeck.BELT_TOP
	for dx: int in [0, -10, 10, -20, 20]:
		var p := load_point + Vector3.RIGHT * float(dx) * 0.001
		var ray := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 0.003,
			p + Vector3.DOWN * 0.006, PhysicsLayers.WORLD | PhysicsLayers.PIN_CONTACT)
		var hit := space.intersect_ray(ray)
		# The pair to the right runs on two wheels of its own.
		if not hit.is_empty() and (hit.collider.name == MachinePairAssembly.SHARK_BELTS or
				String(hit.collider.name).begins_with("Fork") or
				ComponentRegistry.component_of(hit.collider) == &"distributor.belt"):
			return true
	return false


## The belly meets the fin while the crown is still between the turn
## wedges. The base must lead onto the selected pair of cords, then
## the trailing end clears the blade and straightens on the same run.
func test_fin_steers_the_base_onto_the_rear_pulley_before_the_crown_follows() -> void:
	const MID := Vector3.UP * (Pin.HEIGHT_M * 0.5)
	var view := lanes.machine_view(1)
	var deck := view.deck
	lanes.clock_running = true
	var fork := deck._path_points[deck._shark_index]
	var shaft := deck._part(&"distributor.rear_shaft").global_position
	for i: int in 2:
		var side := 1.0 if i == 0 else -1.0
		var pin := deck.pins[i]
		# A contact at pickup can leave a small heading error on the tray.
		var across := Basis(Vector3.UP, 0.03 * side) * Basis(Vector3.BACK, side * PI * 0.5)
		TestPhysicsWorld.roll_off(deck, pin, across)
		var last := pin.global_transform
		var largest := 0.0
		var unsupported := PackedVector3Array()
		var contacts := {}
		var crossed := false
		var run := deck._center_x + Layout.LANES[1 if side < 0.0 else 2]
		var lowest := INF
		var highest := -INF
		for tick: int in 240:
			await get_tree().physics_frame
			var pose := pin.global_transform
			var middle := pose * MID
			for hit: Node3D in pin.get_colliding_bodies():
				contacts[hit.name] = true
			if middle.z > fork.z - 0.065:
				largest = maxf(largest, last.origin.distance_to(pose.origin))
				largest = maxf(largest, (last * (2 * MID)).distance_to(pose * (2 * MID)))
			# A rocking pin has different heights at the base and crown.
			# Check support under the widest contour during the transfer.
			if middle.z >= fork.z and middle.z <= fork.z + 0.32:
				if absf(pin.to_global(pin.center_of_mass).x - fork.x) >= 0.035 and not _over_belts(pin):
					unsupported.append(middle)
				var belly := pin.to_global(Vector3.UP * Pin.PROFILE[5].x)
				lowest = minf(lowest, belly.y)
				highest = maxf(highest, belly.y)
			if last.origin.z < shaft.z and pose.origin.z >= shaft.z:
				crossed = true
				assert_almost_eq(pose.origin.x, run, PinDeck.PIN_RADIUS_M, "the base crosses the selected pair")
				assert_lt(absf((pose * (2 * MID)).x - fork.x), 0.09, "the crown trails the turn")
			last = pose
			if middle.z >= shaft.z:
				break
		assert_true(crossed)
		assert_true(unsupported.is_empty(), "missing support during turn at %s" % unsupported.slice(0, 2))
		assert_gt(lowest, PinDeck.BELT_TOP + PinDeck.PIN_RADIUS_M * 0.5)
		assert_lt(highest, PinDeck.BELT_TOP + PinDeck.PIN_RADIUS_M * 2.0)
		assert_lt(largest, 0.028, "no abrupt jump as the blade contacts the belly")
		assert_has(contacts, view.shark._blade.name)
		assert_has(contacts, MachinePairAssembly.SHARK_BELTS)
		assert_has(contacts, &"CordRun2" if side > 0.0 else &"CordRun1")
		assert_gte((last * MID).z, shaft.z)
		assert_lt(absf((last * MID).x - run), Layout.GAP, "it lies between the two cords")
		assert_gt(last.basis.y.dot(Vector3.FORWARD), 0.90)
		assert_false(pin.freeze)
		assert_eq(view.shark.pins_passed, i + 1)
		await wait_physics_frames(100)


func test_documented_five_pin_repetition_reaches_the_guides_on_all_lanes() -> void:
	lanes.clock_running = true
	var right := [true, false, true, false, false]
	for step: int in 10:
		for n: int in range(1, 5):
			lanes.machine_view(n).shark.on_pin_passed()
		await wait_physics_frames(30)
		for n: int in range(1, 5):
			var fin := lanes.machine_view(n).shark
			assert_eq(fin.pins_passed, step + 1)
			assert_almost_eq(fin.fin_angle_deg(), 24.0 if right[step % 5] else 0.0, 0.5)


func test_in_range_offset_survives_a_tong_lift_and_respot() -> void:
	lanes.clock_running = true
	var view := lanes.machine_view(1)
	var cycle := hall.lane.cycles[0]
	var pin := view.deck.pins[0]
	var mark := view.deck.spots[1].origin
	var shifted := mark + Vector3(0.025, 0.0, 0.012)
	pin.release_at(Transform3D(Basis.IDENTITY, shifted))
	view.manual_cycle = true
	cycle.run_cycle(1023, true, true)
	assert_true(await wait_until(view.deck.has_gripped, 4.0, "closed tongs"))
	assert_eq(pin.state, Pin.State.GRIPPED)
	assert_true(await wait_until(cycle.is_ready, 14.0, "tongs returned to the deck"))
	assert_eq(cycle.last_kind, "respot")
	assert_eq(pin.state, Pin.State.DECK)
	assert_eq(pin.spot, 1)
	assert_almost_eq(pin.global_position.x, shifted.x, 0.003)
	assert_almost_eq(pin.global_position.z, shifted.z, 0.003)
