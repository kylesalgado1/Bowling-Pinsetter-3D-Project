extends GutTest

const Locator := preload("res://scripts/highlighting/fault_locator.gd")
const MAIN := preload("res://scenes/bowling_center/main.tscn")
const CauseRepair := preload("res://tests/game/cause_repair.gd")
var hall: BowlingCenter
var lane: LaneController
var _mode: StringName
var _level: StringName
var _reveal: bool
var _seed: int


func before_each() -> void:
	_mode = Config.game_mode
	_level = Config.assistance_level
	_reveal = Config.reveal_root_cause
	_seed = Config.rng_seed
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_SANDBOX)
	Config.set_assistance_level(&"beginner")
	Config.set_reveal_root_cause(false)
	hall = MAIN.instantiate() as BowlingCenter
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 470), "")
	TestPhysicsWorld.load_tables(hall.lane)
	lane = hall.lane.controller
	lane.clock_running = false


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.rng_seed = _seed
	Config.set_game_mode(_mode)
	Config.set_assistance_level(_level)
	Config.set_reveal_root_cause(_reveal)


func _watchdog(code: String) -> void:
	if code in ["EL", "EJ"]:
		lane.advance_clock(6.0)
	elif ControllerMonitors.has_monitor(code):
		for tick: int in 8:
			lane.pair.advance_time_ms(5000)
			for number: int in [1, 2]:
				lane.machine_input(number, &"elevator_pulsed")


func test_every_modelled_variant_points_to_an_existing_part_or_body() -> void:
	assert_eq(GameSession.training_codes().size(), 47)
	for code: String in GameSession.training_codes():
		for variant: String in FaultEffects.all_variant_ids(code, true):
			var label := "%s %s" % [code, variant]
			var numbered := not FaultEffects.DIRECT_FAULTS.has(code)
			if numbered:
				assert_eq(hall.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 180, code, true, 1, false, variant), "", label)
			else:
				assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 180), "")
				assert_true(lane.inject_variant(code, variant), label)
				if variant == "pin_in_accelerator":
					assert_eq(lane.displayed_code(), "")
					assert_true(Locator.targets(lane, 1).is_empty())
					assert_true(hall.lane.ball_return.feed_spare(2))
					assert_true(await wait_until(func() -> bool: return lane.pair.link.blocked(), 6.0))
					lane.advance_clock(4.0)
			_watchdog(code)
			await wait_physics_frames(1)
			assert_true(await wait_until(func() -> bool: return lane.displayed_code() == code, 20.0, label))
			var found := Locator.targets(lane, 1)
			assert_false(found.is_empty(), label)
			for target: Dictionary in found:
				assert_true(target.node.is_inside_tree(), label)
				assert_false(target.node.is_queued_for_deletion(), label)
				assert_true(ComponentRegistry.has_component(target.id), str(target.id))
				assert_false(target.label.is_empty(), label)
				assert_false(target.confirmed, label)
				if not target.body:
					assert_false(ComponentRegistry.meshes_of(target.id).is_empty(), "drawable " + str(target.id))
			var repair := CauseRepair.of(code, variant)
			var expected: StringName = repair.target
			assert_true(found.any(func(target: Dictionary) -> bool: return target.id == expected), "%s should include %s" % [label, expected])
			if repair.action == &"clear_obstruction":
				for target: Dictionary in found:
					assert_true(target.body, label)
				if variant == "pin_jam_at_shark_guides":
					assert_eq(found.size(), 2)
			if numbered:
				# One reading at the right part ends the search.
				assert_true(lane.interact(expected, repair.probe, repair.tool).allowed, label)
				var verified := Locator.targets(lane, 1)
				assert_true(verified.size() == 1 and verified[0].id == expected and verified[0].confirmed, label)
				assert_true(lane.interact(expected, repair.action).validated, label)
				assert_true(Locator.targets(lane, 1).is_empty(), "cleared " + label)


func test_a_real_switch_and_its_wiring_need_evidence_to_tell_apart() -> void:
	assert_true(lane.inject_variant("J1", "ts1_wiring_shorted"))
	var suspects := Locator.targets(lane, 1)
	assert_eq(suspects.size(), 2, "switch or wiring")
	for item: Dictionary in suspects:
		assert_false(item.confirmed)
		assert_true(item.id in [&"table.switch_ts1", &"wiring.switch_ts1"])
	Config.set_reveal_root_cause(true)
	var visible := Locator.targets(lane, 1)
	assert_eq(visible.size(), 1)
	if not visible.is_empty():
		assert_eq(visible[0].id, &"wiring.switch_ts1")
		assert_false(visible[0].confirmed, "reveal does not confirm")
	Config.set_reveal_root_cause(false)
	assert_true(lane.interact(&"table.switch_ts1", &"measure", &"ohmmeter").allowed)
	var narrowed := Locator.targets(lane, 1)
	assert_true(narrowed.size() == 1 and narrowed[0].id == &"wiring.switch_ts1", "a good switch is no longer suspect")
	assert_true(lane.interact(&"wiring.switch_ts1", &"measure", &"ohmmeter").allowed)
	var measured := Locator.targets(lane, 1)
	assert_eq(measured.size(), 1)
	if not measured.is_empty():
		assert_eq(measured[0].id, &"wiring.switch_ts1")
		assert_true(measured[0].confirmed)
	assert_true(lane.interact(&"wiring.switch_ts1", &"replace").validated)
	assert_true(Locator.targets(lane, 1).is_empty())


func test_independent_jams_follow_their_bodies_and_retire_before_restart() -> void:
	assert_true(lane.second_pair.inject_variant(1, "EJ", "pin_at_top_bracket"))
	assert_true(lane.pair.inject_variant(1, "EL", "pin_jam_at_shark_guides"))
	lane.advance_clock(4.99)
	for number: int in range(1, 5):
		assert_true(Locator.targets(lane, number).is_empty(), "nothing before detection")
	lane.advance_clock(1.02)
	var upper := lane.machine_view(4).stuck_object(&"elevator.top_bracket") as Pin
	var top := Locator.targets(lane, 4)
	assert_eq(top.size(), 1)
	if top.size() == 1:
		assert_eq(top[0].id, &"elevator.top_bracket@4")
		assert_same(top[0].node, upper)
	var trapped := Locator.targets(lane, 2)
	assert_eq(trapped.size(), 2)
	for item: Dictionary in trapped:
		assert_eq(item.id, &"shark.pin_guide@2")
		assert_true(lane.machine_view(2).deck.shark_pins().has(item.node))
	for number: int in [1, 3]:
		assert_true(Locator.targets(lane, number).is_empty())
	if upper != null:
		upper.apply_central_impulse(Vector3.RIGHT * upper.mass * 6.0)
		await wait_physics_frames(12)
		assert_eq(lane.displayed_code(4), "EJ")
		assert_null(lane.machine_view(4).stuck_object(&"elevator.top_bracket"))
		assert_true(Locator.targets(lane, 4).is_empty(), "no new suspects after a physical escape")
	await _pull_both_shark_pins(2)
	assert_true(lane.is_case_open(2), "the lane has not been restarted")
	assert_true(Locator.targets(lane, 2).is_empty())
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 405), "")
	assert_true(lane.second_pair.inject_variant(1, "EJ", "transport_bind"))
	lane.advance_clock(6.0)
	assert_false(Locator.targets(lane, 4).is_empty(), "a new stop gets fresh evidence")


## A direct clear frees the guide and leaves both pins where they lie. One of them presses the
## count rod for a few more ticks, and the locator marks it for that long. Taking the pins out
## by hand has no such in-between: the switch stays closed until both are clear
## (godot/MAINTENANCE.md, "Free a shark jam in the simulator"). So take them out as the
## player does, from beside the distributor.
func _pull_both_shark_pins(number: int) -> void:
	var guide := ComponentRegistry.mounted_id(&"shark.pin_guide", number)
	var rig := lane.machine_view(number)
	var player := PlayerController.find(get_tree())
	var action := InteractionSystem.find(get_tree())
	var hand := HandGrab.find(get_tree())
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	# On the distributor, beside the shark. This place only creates the situation.
	var side := 1.0 if number % 2 else -1.0
	var top := Vector3(MachinePairAssembly.center(number - 1) + 0.15 * side, 2.6, -19.15)
	var floor_hit := hall.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(
		top, top + Vector3.DOWN * 4.0, PhysicsLayers.WORLD | PhysicsLayers.TABLE))
	assert_false(floor_hit.is_empty())
	if floor_hit.is_empty():
		return
	player.global_position = (floor_hit.position as Vector3) + Vector3.UP * 0.025
	player.velocity = Vector3.ZERO
	await wait_physics_frames(40)
	for left: int in [1, 0]:
		var pin := rig.shark.jam_pin(&"shark.pin_guide")
		assert_true(action.select(guide))
		var pull := action.perform_by_player(&"clear_obstruction")
		assert_true(pull.allowed, pull.reason)
		assert_eq(pull.validated, left == 0)
		assert_same(hand.held, pin)
		# Turn away with the pin and put it down beside the feed.
		player.set_look(PI * 0.5 * side, 0.0)
		await wait_physics_frames(35)
		var marks := Locator.targets(lane, number)
		assert_eq(marks.size(), left)
		if marks.size() == left and left == 1:
			assert_same(marks[0].node, rig.shark.jam_pin(&"shark.pin_guide"), "the mark stays with the other pin")
		assert_true(hand.drop(), hand.last_refusal)
		await wait_physics_frames(12)
	assert_eq(lane.sensor_reading(SharkDrive.SWITCH, number), "open", "both pins are clear")


func test_shared_returns_only_mark_balls_lodged_in_the_same_pair() -> void:
	assert_true(lane.second_pair.inject_variant(1, "BA", "ball_in_accelerator"))
	var service := lane.service_for(4)
	var first := service.door_target() as BowlingBall
	var second := BowlingBall.create(12)
	hall.add_child(second)
	service.lodge(second)
	var extra := BowlingBall.create(14)
	hall.add_child(extra)
	extra.launch(Vector3(0.0, 0.1, -8.0), Vector3.ZERO, Vector3.ZERO)
	for number: int in [1, 2]:
		assert_true(Locator.targets(lane, number).is_empty())
	for number: int in [3, 4]:
		assert_eq(lane.displayed_code(number), "BA")
		var blockage := Locator.targets(lane, number)
		assert_eq(blockage.size(), 2)
		for item: Dictionary in blockage:
			assert_eq(item.id, &"ball_accelerator.assembly@3")
			assert_true(item.node in [first, second])
	var clear := Vector3(0.0, 0.2, -5.0)
	first.launch(clear, Vector3.ZERO, Vector3.ZERO)
	await wait_physics_frames(4)
	var last := Locator.targets(lane, 4)
	assert_eq(last.size(), 1)
	if not last.is_empty():
		assert_same(last[0].node, second)
	second.launch(clear + Vector3.BACK, Vector3.ZERO, Vector3.ZERO)
	await wait_physics_frames(4)
	assert_true(Locator.targets(lane, 4).is_empty())
	assert_true(Locator.targets(lane, 3).is_empty())


func test_live_sweep_contact_on_a_spare_ball_tracks_the_exact_body() -> void:
	var rig := lane.machine_view(3)
	var board := ComponentRegistry.node_of(&"sweep.board@3") as MeshInstance3D
	var clips := rig.driver.clips_of_motion(NexgenCycle.SWEEP, &"lower_guard")
	var plank := MachineCodeVisuals._plank_section(board)
	var tip := Vector3.INF
	for tick: int in 121:
		var pose := rig.driver.rest_transform(board)
		pose.basis = rig.driver.hinge_at(board, clips, rig.driver.duration_of(clips) * tick / 120.0)
		for vertex: Vector3 in plank:
			var point := board.get_parent_node_3d().global_transform * pose * vertex
			if point.y < tip.y:
				tip = point
		if tip.y <= BowlingBall.DIAMETER_M + 0.001:
			break
	var ball := BowlingBall.create(14)
	hall.add_child(ball)
	var start := Vector3(tip.x, BowlingBall.RADIUS_M + 0.001, tip.z)
	ball.global_position = start
	await wait_physics_frames(15)
	assert_eq(hall.lane.request_set(3), "")
	await wait_physics_frames(96)
	assert_eq(lane.displayed_code(3), "75")
	var target := Locator.targets(lane, 3)
	assert_eq(target.size(), 1)
	if not target.is_empty():
		assert_same(target[0].node, ball)
		assert_eq(target[0].id, &"sweep.assembly@3")
		assert_true(target[0].body)
	ball.launch(start + Vector3.BACK * 1.2, Vector3.ZERO, Vector3.ZERO)
	await wait_physics_frames(6)
	assert_true(Locator.targets(lane, 3).is_empty())


func test_empty_holder_timeout_points_to_the_position_without_inventing_a_jam() -> void:
	var rig := lane.machine_view(1)
	var deck := rig.deck
	deck.take_carried_pin(deck.holder_pin(9))
	assert_null(deck.holder_pin(9))
	assert_null(rig.stuck_object(NexgenCycle.station(9)))
	assert_true(Locator.targets(lane, 1).is_empty())
	_watchdog("09")
	assert_eq(lane.displayed_code(), "09")
	var target := Locator.targets(lane, 1)
	assert_eq(target.size(), 1)
	if not target.is_empty():
		assert_eq(target[0].id, NexgenCycle.holder(9))
		assert_false(target[0].body)
		assert_false(target[0].confirmed)
		assert_false(ComponentRegistry.meshes_of(target[0].id).is_empty())
	lane.machine_input(1, &"pin_loaded", {"position": 9})
	assert_true(Locator.targets(lane, 1).is_empty(), "closed switch while the LCD still holds 09")


## A pin that turned around on the belts can wedge in a slot that has already let go of it. It lies
## in plain view, so the circuits of its holder are no suspects.
func test_a_pin_wedged_in_an_open_slot_is_marked_before_the_circuits_of_its_holder() -> void:
	assert_eq(hall.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 180, "07", true, 1, false, "gs_07_pinholder_solenoid"), "")
	_watchdog("07")
	assert_eq(lane.displayed_code(), "07")
	var deck := lane.machine_view(1).deck
	assert_true(await wait_until(func() -> bool: return deck.next_pin(7) != null, 5.0), "a pin waits above the holder")
	var pin := deck.next_pin(7)
	if pin == null:
		return
	var ids := func() -> Array: return Locator.targets(lane, 1).map(func(target: Dictionary) -> StringName: return target.id)
	assert_eq(ids.call(), [&"table.pinholder_switch.07", &"table.pinholder_solenoid.07"])
	deck.transfers._targets[7] = pin
	deck.transfers._stations._bows[6].opening = true
	pin.freeze = true
	var found := Locator.targets(lane, 1)
	assert_eq(found.size(), 1)
	assert_same(found[0].node, pin)
	assert_true(found[0].body)
	assert_eq(found[0].id, NexgenCycle.station(7))
	assert_eq(found[0].label, "Pin at station 7")
	deck.take_carried_pin(pin)
	assert_eq(ids.call(), [&"table.pinholder_switch.07"], "then the holder only waits for its next pin")
