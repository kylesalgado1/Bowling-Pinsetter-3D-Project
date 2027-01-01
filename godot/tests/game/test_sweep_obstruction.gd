extends GutTest
## Fault stops and code 75. Measure the rendered blade and the pin
## independently of the hinge solver, in live and staged incidents.

const SWEEP := NexgenCycle.SWEEP
const BOARD := &"sweep.board"
const EPS_M := 0.0002

var hall: BowlingCenter
var lane: LaneController
var _mode: StringName
var _assistance: StringName


func before_each() -> void:
	ComponentRegistry.clear()
	_mode = Config.game_mode
	_assistance = Config.assistance_level
	Config.set_game_mode(Config.MODE_SANDBOX)
	Config.set_assistance_level(&"beginner")
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	lane = hall.lane.controller
	lane.clock_running = false


func after_each() -> void:
	for key: StringName in [&"interact", &"crouch", &"crawl"]:
		Input.action_release(key)
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(_mode)
	Config.set_assistance_level(_assistance)


func _request(number: int) -> void:
	lane.machine_input(number, MachineProbabilities.EVENT, {
		"opportunity": "configure", "number": number, "seed": 751, "rates": {"75": 1.0}})
	assert_eq(hall.lane.request_set(number), "")


## World-space closest point on any triangle edge of the visible board.
## Measure the lip independently of its collision shape.
func _distance_to_edge(board: MeshInstance3D, target: Vector3) -> float:
	var vertices := board.mesh.get_faces()
	var local := board.to_local(target)
	var distance := INF
	for index: int in range(0, vertices.size(), 3):
		for i: int in 3:
			var closest := Geometry3D.get_closest_point_to_segment(local, vertices[index+i], vertices[index+(i+1)%3])
			distance = minf(distance, closest.distance_to(local))
	return distance


func _contact(number: int, height: float = 0.12108) -> void:
	var rig := lane.machine_view(number)
	var stuck := rig.stuck_object(SWEEP)
	assert_not_null(stuck)
	if stuck == null:
		return
	var highest := Vector3(0.0, -INF, 0.0)
	var bottom := INF
	for mesh: MeshInstance3D in stuck.find_children("*", "MeshInstance3D", true, false):
		for vertex: Vector3 in mesh.mesh.get_faces():
			var p := mesh.to_global(vertex)
			bottom = minf(bottom, p.y)
			if p.y > highest.y:
				highest = p
	var board := rig._rig_node(BOARD) as MeshInstance3D
	var gap := _distance_to_edge(board, highest)
	assert_almost_eq(bottom, rig.deck.deck_y, EPS_M, "it rests on lane %02d" % number)
	assert_almost_eq(highest.y - bottom, height, EPS_M)
	assert_lt(gap, EPS_M, "plank touching it on lane %02d at %s" % [number, highest])
	assert_eq(lane.sensor_reading(NexgenCycle.G, number), "open")
	assert_eq(lane.displayed_code(number), "75")
	assert_true(rig.driver.paused)
	assert_false(rig.driver.is_active(SWEEP, &"sweep_once"))


## A removed pin must release the weight of the board even at STOP.
## No command may move the wagon or the table during this drop.
func _assert_dropped(number: int) -> void:
	var rig := lane.machine_view(number)
	var board := rig._rig_node(BOARD)
	var clips := rig.driver.clips_of_motion(SWEEP, &"lower_guard")
	await wait_physics_frames(45)
	assert_true(board.basis.is_equal_approx(rig.driver.hinge_at(board, clips, rig.driver.duration_of(clips))), "blade reached its lower stop")
	assert_eq(lane.sensor_reading(NexgenCycle.G, number), "closed", "G follows the released guard")
	assert_true(rig.driver.paused)
	assert_true(lane.is_case_open(number))
	assert_false(rig.driver.is_active(SWEEP, &"sweep_once"))
	assert_false(rig.driver.shaft.running)


func test_all_four_drops_stop_at_first_contact_and_restore_that_pose() -> void:
	for number: int in range(1, 5):
		_request(number)
		assert_eq(lane.displayed_code(number), "", "pin present before G sampled")
	await wait_physics_frames(12)
	for rig: PinsetterView in hall.lane.views:
		assert_true(rig.driver.is_active(SWEEP, &"lower_guard"))
		assert_lt(rig.driver.motion_time(SWEEP, &"lower_guard"), rig.code_visuals.guard_contact_time())
	await wait_physics_frames(36)
	for number: int in range(1, 5):
		_contact(number)
	var save: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_true(lane.load_save(save))
	await wait_physics_frames(4)
	for number: int in range(1, 5):
		_contact(number)
	assert_true(lane.deliveries.is_empty())


func test_sweep_plank_legs_and_gutter_adapters_leave_the_center_open() -> void:
	for number: int in range(1, 5):
		_request(number)
	await wait_physics_frames(48)
	var space := hall.get_world_3d().direct_space_state
	for number: int in range(1, 5):
		var rig := lane.machine_view(number)
		var x := rig.deck.spots[1].origin.x
		# Lane-local X and height through the plank, each support and
		# each gutter shoe, followed by the open space over the plank.
		for sample: Vector2 in [Vector2(0, 0.18), Vector2(-0.6, 0.4), Vector2(0.6, 0.4),
				Vector2(-0.665, 0.18), Vector2(0.665, 0.18), Vector2(0, 0.4)]:
			var start := Vector3(x + sample.x, sample.y, -17.05)
			var ray := PhysicsRayQueryParameters3D.create(start, start + Vector3.FORWARD * 0.90, PhysicsLayers.WORLD)
			var hit := space.intersect_ray(ray)
			if sample == Vector2(0, 0.4):
				assert_ne(hit.get("collider"), rig.sweep_contact)
			else:
				assert_eq(hit.get("collider"), rig.sweep_contact, "lane %d at %s" % [number, sample])


func _interact() -> void:
	var event := InputEventAction.new()
	event.action = &"interact"
	for down: bool in [true, false]:
		event.pressed = down
		get_viewport().push_input(event)
		await wait_physics_frames(3)


func _operate(number: int, part: StringName) -> void:
	assert_eq(hall.controls.operate(ComponentRegistry.mounted_id(part, number)), "")


func test_fault_parks_only_its_guard_until_repaired_and_restarted() -> void:
	var rig := lane.machine_view(1)
	var blade := rig._rig_node(BOARD)
	var home := blade.global_transform
	var next_blade := lane.machine_view(2)._rig_node(BOARD)
	var next_home := next_blade.global_transform
	assert_eq(hall.session.sandbox.inject_incident("J2", "wedged_object", 0), "")
	assert_eq(lane.displayed_code(), "J2")
	assert_true(rig.driver.paused)
	await wait_physics_frames(12)
	var moving := blade.global_transform
	assert_false(moving.is_equal_approx(home), "the blade has started descending")
	await wait_physics_frames(48)
	var parked := blade.global_transform
	assert_false(parked.is_equal_approx(moving), "the blade follows the drop stroke")
	assert_true(hall.lane.cycle.guard_down)
	assert_eq(lane.sensor_reading(NexgenCycle.G), "closed")
	assert_false(rig.driver.is_active(SWEEP, &"sweep_once"))
	assert_true(next_blade.global_transform.is_equal_approx(next_home))
	_operate(1, OperatorControls.RESET)
	var save: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_true(lane.load_save(save))
	await wait_physics_frames(4)
	assert_true(blade.global_transform.is_equal_approx(parked), "blanking the code does not release the guard")
	_operate(1, OperatorControls.STOP_RUN)
	assert_true(lane.interact(NexgenCycle.TABLE, &"inspect").allowed)
	assert_true(lane.interact(NexgenCycle.TABLE, &"clear_obstruction").validated)
	await wait_physics_frames(48)
	assert_true(blade.global_transform.is_equal_approx(parked), "the repair alone cannot lift the guard")
	_operate(1, OperatorControls.STOP_RUN)
	await wait_physics_frames(12)
	assert_true(blade.global_transform.is_equal_approx(parked), "the guard stays down until a key is pressed")
	_operate(1, OperatorControls.SET_PINS)
	assert_false(hall.lane.cycle.is_ready(), "wait for the parked blade to return")
	assert_true(await wait_until(hall.lane.cycle.is_ready, 10.0))
	assert_true(blade.global_transform.is_equal_approx(home))
	assert_false(hall.lane.cycle.guard_down)
	assert_eq(lane.sensor_reading(NexgenCycle.G), "open")
	assert_eq(lane.displayed_code(), "")


func test_elevator_jam_and_obstructed_sweep_do_not_force_a_drop() -> void:
	var rig := lane.machine_view(1)
	var blade := rig._rig_node(BOARD)
	var home := blade.global_transform
	assert_eq(hall.session.sandbox.inject_incident("EJ", "transport_bind", 0), "")
	lane.advance_clock(6.0)
	assert_eq(lane.displayed_code(), "EJ")
	await wait_physics_frames(60)
	assert_true(blade.global_transform.is_equal_approx(home))
	assert_eq(lane.sensor_reading(NexgenCycle.G), "open")
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 751), "")
	lane.machine_input(1, &"motion_blocked", {"component_id": SWEEP, "blocker_id": NexgenCycle.SURFACE})
	assert_eq(hall.session.sandbox.inject_incident("J2", "wedged_object", 0), "")
	assert_eq(lane.displayed_code(), "J2")
	await wait_physics_frames(60)
	assert_true(blade.global_transform.is_equal_approx(home))
	assert_eq(lane.sensor_reading(NexgenCycle.G), "open")


func test_live_fault_cannot_replay_the_drop_or_start_the_lift() -> void:
	var rig := lane.machine_view(4)
	var blade := rig._rig_node(BOARD)
	lane.machine_input(4, MachineProbabilities.EVENT, {
		"opportunity": "configure", "number": 4, "seed": 614, "rates": {"61": 1.0}})
	assert_eq(hall.lane.request_set(4), "")
	assert_true(await wait_until(func() -> bool: return rig.driver.is_active(NexgenCycle.TABLE, &"lower_to_set"), 4.0))
	var down := blade.global_transform
	assert_true(await wait_until(func() -> bool: return lane.displayed_code(4) == "61", 4.0))
	await wait_physics_frames(60)
	assert_true(rig.driver.paused)
	assert_true(blade.global_transform.is_equal_approx(down), "queued raise holds at the bottom of its stroke")
	assert_eq(lane.sensor_reading(NexgenCycle.G, 4), "closed")


func test_09_on_second_pair_leaves_an_already_lowered_guard_down_through_replay() -> void:
	var rig := lane.machine_view(3)
	var blade := rig._rig_node(BOARD)
	var home := blade.global_transform
	assert_eq(hall.lane.request_set(3), "")
	await wait_physics_frames(55)
	assert_eq(lane.sensor_reading(NexgenCycle.G, 3), "closed")
	lane.machine_input(3, &"motion_blocked", {"component_id": NexgenCycle.station(9), "blocker_id": NexgenCycle.SURFACE})
	while lane.displayed_code(3).is_empty() and lane.machine_pair(3).clock_ms < ControllerMonitors.LOAD_MS:
		lane.machine_pair(3).advance_time_ms(5000)
		for number: int in [3, 4]:
			lane.machine_input(number, &"elevator_pulsed")
	assert_eq(lane.displayed_code(3), "09")
	var stopped := blade.global_transform
	await wait_physics_frames(60)
	assert_true(blade.global_transform.is_equal_approx(stopped), "a moving wagon stays stopped")
	var save: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_true(lane.load_save(save))
	await wait_physics_frames(4)
	assert_false(blade.global_transform.is_equal_approx(home))
	assert_eq(lane.sensor_reading(NexgenCycle.G, 3), "closed")
	_operate(3, OperatorControls.STOP_RUN)
	_operate(3, OperatorControls.MAIN_POWER)
	var main := ComponentRegistry.mounted_id(OperatorControls.MAIN_POWER, 3)
	assert_eq(hall.controls.toggle_lockout(main), "")
	var station := rig.part_id(NexgenCycle.station(9))
	assert_true(lane.interact(station, &"inspect").allowed)
	assert_true(lane.interact(station, &"clear_obstruction").validated)
	assert_eq(hall.controls.toggle_lockout(main), "")
	for control: StringName in [OperatorControls.MAIN_POWER, OperatorControls.PHOTOSENSOR_RESTART, OperatorControls.SAFETY_RESTART, OperatorControls.STOP_RUN]:
		_operate(3, control)
	_operate(3, OperatorControls.RESET)
	assert_true(await wait_until(hall.lane.cycles[2].is_ready, 10.0))
	assert_eq(lane.displayed_code(3), "")
	assert_true(blade.global_transform.is_equal_approx(home))
	assert_eq(lane.sensor_reading(NexgenCycle.G, 3), "open")


func test_fault_on_ball_detection_completes_just_one_drop() -> void:
	var rig := lane.machine_view(1)
	var blade := rig._rig_node(BOARD)
	var home := blade.global_transform
	assert_true(lane.force_fault("J2", "wedged_object", 0))
	EventBus.ball_detected.emit()
	assert_eq(lane.displayed_code(), "J2")
	await wait_physics_frames(64)
	var parked := blade.global_transform
	assert_false(parked.is_equal_approx(home))
	hall.lane.cycle.run_cycle(1023)
	assert_false(rig.driver.is_active(SWEEP, &"sweep_once"))
	_operate(1, OperatorControls.STOP_RUN)
	assert_true(lane.interact(NexgenCycle.TABLE, &"inspect").allowed)
	assert_true(lane.interact(NexgenCycle.TABLE, &"clear_obstruction").validated)
	_operate(1, OperatorControls.STOP_RUN)
	_operate(1, OperatorControls.SET_PINS)
	assert_true(await wait_until(func() -> bool: return rig.driver.is_active(SWEEP, &"sweep_once"), 1.0))
	assert_true(blade.global_transform.is_equal_approx(parked), "the blade stays down when the cycle takes over")
	assert_eq(lane.sensor_reading(NexgenCycle.G), "closed")
	assert_true(await wait_until(hall.lane.cycle.is_ready, 8.0))
	assert_true(blade.global_transform.is_equal_approx(home))


func _crawl_at(feet: Vector3) -> void:
	var player := PlayerController.find(get_tree())
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	player.global_position = feet
	player.velocity = Vector3.ZERO
	player.set_look(0.0, 0.0)
	await wait_physics_frames(10)
	for press: int in 2:
		Input.action_press(&"crouch")
		await wait_physics_frames(3)
		Input.action_release(&"crouch")
		await wait_physics_frames(12)
	await wait_physics_frames(40)
	assert_true(player.is_prone(), player.crawl_refusal)


func _face_board(number: int) -> void:
	await _aim_over(number, 0.12)
	var action := InteractionSystem.find(get_tree())
	var hit := action.pick_from_camera()
	var player := PlayerController.find(get_tree())
	assert_eq(hit.get("component_id"), lane.machine_view(number).part_id(BOARD), "%s from %s" % [hit, player.eye.global_position])
	assert_lte(action.hit_distance(hit), InteractionSystem.HAND_REACH_M)


## Lies in front of the sweep and looks at the point `above` the middle of the pin or the ball.
func _aim_over(number: int, above: float) -> void:
	var pin := lane.machine_view(number).stuck_object(SWEEP)
	await _crawl_at(pin.global_position + Vector3(0.0, -0.03, 0.85))
	var player := PlayerController.find(get_tree())
	var offset := pin.global_position + Vector3.UP * above - player.eye.global_position
	player.set_look(atan2(-offset.x, -offset.z), atan2(offset.y, Vector2(offset.x, offset.z).length()))
	await wait_physics_frames(5)


func test_crawl_lift_and_pull_from_the_board_without_a_menu(number: Variant = use_parameters([1, 4])) -> void:
	assert_eq(hall.session.set_level(&"expert"), "")
	_request(number)
	await wait_physics_frames(48)
	var rig := lane.machine_view(number)
	var board := rig._rig_node(BOARD)
	var contact := board.global_transform
	var pin := rig.stuck_object(SWEEP)
	var action := InteractionSystem.find(get_tree())
	var hud := UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud
	await _face_board(number)
	assert_string_contains(hud.crosshair_view().prompt, "STOP")
	assert_false(hud.sideways_label.visible, "no unrelated passage instruction on the sweep")
	await _interact()
	assert_string_contains(action.last_blocked_reason, "STOP")
	assert_false(hud.reason_label.visible and hud.reason_label.text == hud.prompt_label.text, "only one STOP warning")
	assert_true(board.global_transform.is_equal_approx(contact))
	_operate(number, OperatorControls.STOP_RUN)
	await wait_physics_frames(3)
	# Reaching the sweep can break the front beam automatically.
	assert_true(lane.machine_pair(number).power.main_power_on)
	assert_false(lane.machine_pair(number).power.locked_out)
	assert_string_contains(hud.crosshair_view().prompt, "Lift")
	await _interact()
	await wait_physics_frames(24)
	assert_string_contains(hud.crosshair_view().prompt, "Pull")
	assert_false(board.global_transform.is_equal_approx(contact), "the blade lifts by hand")
	var player := PlayerController.find(get_tree())
	assert_gt(player.hands.hold_point.x, player.eye.to_local(pin.global_position).x + 0.12, "leave the pin in view")
	assert_true(rig.driver.paused)
	assert_same(rig.stuck_object(SWEEP), pin)
	assert_true(lane.completed_steps(number).is_empty())
	await _interact()
	assert_null(rig.stuck_object(SWEEP), action.last_blocked_reason)
	assert_eq(HandGrab.find(get_tree()).held_kind, HandGrab.KIND_LOOSE)
	assert_eq(lane.completed_steps(number).size(), 1)
	await _assert_dropped(number)


## GS-TS p.6-11, 75 item 1, names a pin or a ball. The ball comes out by hand like the pin. In the hand
## it is a real house ball, which a saved game keeps and the pit belt takes back to the rack.
func test_pull_the_ball_from_under_the_sweep(how: Variant = use_parameters([[&"beginner", true], [&"expert", true], [&"beginner", false]])) -> void:
	var level: StringName = how[0]
	var lift: bool = how[1]
	assert_eq(hall.session.start(Config.MODE_MECHANIC_TRAINING, level, 745, "75", true, 1, false, "gs_75_ball"), "")
	UiRoot.find(get_tree()).close_all()
	assert_true(await wait_until(func() -> bool: return lane.displayed_code() == "75", 3.0))
	await wait_physics_frames(48)
	_contact(1, BowlingBall.DIAMETER_M)
	var rig := lane.machine_view(1)
	var stuck := rig.stuck_object(SWEEP)
	var solid := stuck.find_children("*", "StaticBody3D", true, false).filter(
		func(body: StaticBody3D) -> bool: return body.collision_layer == PhysicsLayers.BALL)
	assert_eq(solid.size(), 1, "a thrown ball cannot pass through it")
	if level == &"expert":
		_operate(1, OperatorControls.STOP_RUN)
	await _aim_over(1, 0.15 if lift else 0.05)
	var hud := UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud
	if lift:
		assert_string_contains(hud.crosshair_view().prompt, "Lift")
		await _interact()
		await wait_physics_frames(24)
	assert_string_contains(hud.crosshair_view().prompt, "Pull out the ball")
	await _interact()
	var hand := HandGrab.find(get_tree())
	var ball := hand.held as BowlingBall
	assert_not_null(ball, InteractionSystem.find(get_tree()).last_blocked_reason)
	if ball == null:
		return
	assert_eq(hand.held_kind, HandGrab.KIND_BALL)
	assert_ne(ball, hall.lane.ball, "the bowler keeps the scored ball")
	assert_eq(lane.completed_steps().size(), 1)
	await _assert_dropped(1)
	await _interact()
	assert_false(hand.is_holding())
	await wait_physics_frames(30)
	assert_almost_eq(ball.global_position.y, rig.deck.deck_y + BowlingBall.RADIUS_M, 0.002, "it lies on the boards")
	assert_gt(ball.global_position.z, rig._rig_node(BOARD).global_position.z + BowlingBall.RADIUS_M, "in front of the sweep")
	var at := ball.global_position
	var save: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_true(lane.load_save(save))
	await wait_physics_frames(6)
	var kept: Array[BowlingBall] = []
	for each: BowlingBall in get_tree().get_nodes_in_group(BowlingBall.GROUP):
		if each != hall.lane.ball and not each.is_queued_for_deletion():
			kept.append(each)
	assert_eq(kept.size(), 1, "the saved game has the ball")
	if kept.size() != 1:
		return
	assert_almost_eq(kept[0].global_position, at, Vector3.ONE * 0.05, "it may still roll a little")
	kept[0].launch(Vector3(MachinePairAssembly.center(0), -0.05, -19.75), Vector3.ZERO, Vector3.ZERO)
	PlayerController.find(get_tree()).global_position = Vector3(0.0, 0.1, -12.0)
	await wait_physics_frames(6)
	if level == &"expert":
		# The hands on the sweep broke the front beam.
		for control: StringName in [OperatorControls.PHOTOSENSOR_RESTART, OperatorControls.SAFETY_RESTART, OperatorControls.STOP_RUN]:
			_operate(1, control)
	_operate(1, OperatorControls.RESET)
	assert_true(await wait_until(hall.lane.cycle.is_ready, 10.0))
	assert_eq(lane.verification_status(1), &"passed")
	assert_true(await wait_until(func() -> bool: return kept[0].global_position.z > -17.0, 6.0), "the return takes the ball to the rack")


func test_lift_and_pull_without_stop_or_lockout(level: Variant = use_parameters([&"beginner", &"intermediate"])) -> void:
	assert_eq(hall.session.set_level(level), "")
	_request(1)
	await wait_physics_frames(48)
	_contact(1)
	await _face_board(1)
	var rig := lane.machine_view(1)
	var safety := lane.machine(1).safety
	assert_false(safety.is_isolated())
	assert_false(safety.main_power_off)
	assert_false(safety.main_power_locked_out)
	var hud := UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud
	assert_string_contains(hud.crosshair_view().prompt, "Lift")
	await _interact()
	await wait_physics_frames(24)
	assert_true(rig.code_visuals.sweep_held())
	assert_not_null(rig.stuck_object(SWEEP))
	assert_true(lane.completed_steps().is_empty())
	assert_string_contains(hud.crosshair_view().prompt, "Pull")
	if level == &"beginner":
		var guidance := hud.get_node("MachineStatus").find_child("JamNextAction", true, false) as Label
		assert_string_contains(guidance.text, "[E] Pull")
	await _interact()
	var result := InteractionSystem.find(get_tree()).last_result
	assert_true(result.validated, result.reason)
	assert_null(rig.stuck_object(SWEEP))
	assert_eq(HandGrab.find(get_tree()).held_kind, HandGrab.KIND_LOOSE)
	assert_eq(lane.completed_steps().size(), 1)
	await _assert_dropped(1)
	assert_eq(lane.displayed_code(), "75")


## The same pulled pin must clear the opening above the plank, while
## aiming directly into the plank must still stop it.
func test_throw_the_pulled_pin_past_the_sweep(aim: Variant = use_parameters([12.0, 0.0])) -> void:
	assert_eq(hall.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 745, "75"), "")
	lane.machine_input(1, &"ball_detected")
	await wait_physics_frames(3)
	_operate(1, OperatorControls.STOP_RUN)
	_operate(1, OperatorControls.MAIN_POWER)
	assert_eq(hall.controls.toggle_lockout(), "")
	await _face_board(1)
	await _interact()
	await wait_physics_frames(24)
	await _interact()
	var hand := HandGrab.find(get_tree())
	var pin := hand.held as RigidBody3D
	assert_true(hand.holding_pin())
	if pin == null:
		return
	var rig := lane.machine_view(1)
	var contacts: Array[Node] = []
	pin.max_contacts_reported = 8
	pin.contact_monitor = true
	pin.body_entered.connect(func(body: Node) -> void: contacts.append(body))
	PlayerController.find(get_tree()).set_look(0.0, deg_to_rad(aim))
	await wait_physics_frames(44)
	assert_true(hand.toss(), hand.last_refusal)
	await wait_physics_frames(45)
	var behind := pin.global_position.z < rig._rig_node(BOARD).global_position.z - 0.10
	if aim > 0.0:
		assert_false(contacts.has(rig.sweep_contact), "the opening between the legs is clear")
		assert_true(behind, "the pin reaches the machine")
	else:
		assert_has(contacts, rig.sweep_contact)
		assert_false(behind, "the steel plank blocks a low toss")


func test_parked_lift_releases_on_retreat_or_loss_of_stop() -> void:
	assert_eq(hall.session.start(Config.MODE_MECHANIC_TRAINING, &"expert", 745, "75"), "")
	lane.machine_input(1, &"ball_detected")
	await wait_physics_frames(3)
	var rig := lane.machine_view(1)
	var board := rig._rig_node(BOARD)
	var contact := board.global_transform
	_operate(1, OperatorControls.STOP_RUN)
	await _face_board(1)
	await _interact()
	await wait_physics_frames(24)
	assert_false(board.global_transform.is_equal_approx(contact))
	_operate(1, OperatorControls.STOP_RUN)
	await wait_physics_frames(3)
	assert_false(rig.code_visuals.sweep_held())
	assert_false(board.global_transform.is_equal_approx(contact), "the blade cannot snap back on release")
	assert_true(await wait_until(func() -> bool: return board.global_transform.is_equal_approx(contact), 0.5))
	_operate(1, OperatorControls.STOP_RUN)
	await _interact()
	await wait_physics_frames(24)
	assert_false(board.global_transform.is_equal_approx(contact))
	var player := PlayerController.find(get_tree())
	var pitch := player.pitch
	player.set_look(PI, 0.0)
	await wait_physics_frames(3)
	assert_false(player.hands.holding)
	assert_true(await wait_until(func() -> bool: return board.global_transform.is_equal_approx(contact), 0.5, "turning away releases the sweep"))
	player.set_look(0.0, pitch)
	await wait_physics_frames(3)
	await _interact()
	await wait_physics_frames(24)
	assert_false(board.global_transform.is_equal_approx(contact))
	player.global_position += Vector3.BACK * 2.0
	assert_true(await wait_until(func() -> bool: return board.global_transform.is_equal_approx(contact), 0.5))
	assert_not_null(rig.stuck_object(SWEEP))
	assert_true(lane.completed_steps().is_empty())


func test_loading_during_lift_restores_the_pin_at_contact_without_a_grip() -> void:
	_request(1)
	await wait_physics_frames(48)
	_operate(1, OperatorControls.STOP_RUN)
	_operate(1, OperatorControls.MAIN_POWER)
	assert_eq(hall.controls.toggle_lockout(), "")
	await _face_board(1)
	var rig := lane.machine_view(1)
	var contact := rig._rig_node(BOARD).global_transform
	await _interact()
	await wait_physics_frames(24)
	assert_true(rig.code_visuals.sweep_held())
	var save: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_true(lane.load_save(save))
	await wait_physics_frames(4)
	assert_false(rig.code_visuals.sweep_held())
	assert_true(rig._rig_node(BOARD).global_transform.is_equal_approx(contact))
	assert_false(PlayerController.find(get_tree()).hands.holding)
	assert_not_null(rig.stuck_object(SWEEP))
	assert_true(lane.completed_steps().is_empty())


func test_distant_pin_stays_jammed_even_if_the_end_of_the_blade_is_near() -> void:
	_request(1)
	await wait_physics_frames(48)
	await _face_board(1)
	# Move to the opposite end of the plank and sight along the lane.
	var player := PlayerController.find(get_tree())
	player.global_position.x = 0.58
	player.global_position.z += 0.20
	await wait_physics_frames(4)
	var action := InteractionSystem.find(get_tree())
	assert_eq(action.hovered_id, BOARD)
	assert_lte(action.hit_distance(action.hovered_hit), InteractionSystem.HAND_REACH_M)
	await _interact()
	assert_eq(action.last_result.reason_id, InteractionSystem.OUT_OF_REACH)
	var rig := lane.machine_view(1)
	assert_false(rig.code_visuals.sweep_held())
	assert_not_null(rig.stuck_object(SWEEP))


func test_pick_actual_obstruction_only_after_lane_stop(number: Variant = use_parameters([1, 2, 3, 4])) -> void:
	assert_eq(hall.session.set_level(&"expert"), "")
	_request(number)
	await wait_physics_frames(48)
	var rig := lane.machine_view(number)
	var stuck := rig.stuck_object(SWEEP)
	assert_not_null(stuck)
	if stuck == null:
		return
	var player := PlayerController.find(get_tree())
	var locked_pose := rig._rig_node(BOARD).global_transform
	# Crawl toward the front of the blade, sight the exposed base.
	await _crawl_at(Vector3(MachinePairAssembly.center(int(number) - 1) - 0.23, 0.03, -16.71))
	var target := stuck.to_global(Vector3(0.15, 0.0, 0.0))
	var offset := target - player.eye.global_position
	player.set_look(atan2(-offset.x, -offset.z), atan2(offset.y, Vector2(offset.x, offset.z).length()))
	await wait_physics_frames(5)
	var action := InteractionSystem.find(get_tree())
	var hit := action.pick_from_camera()
	assert_eq(hit.get("component_id"), rig.part_id(SWEEP), "%s at %s from %s" % [hit.get("collider"), target, player.eye.global_position])
	assert_eq(HandGrab.kind_of(hit), HandGrab.KIND_STUCK)
	assert_lte(action.hit_distance(hit), InteractionSystem.HAND_REACH_M)
	if HandGrab.kind_of(hit) != HandGrab.KIND_STUCK:
		return
	await _interact()
	assert_false(action.last_result.allowed)
	assert_string_contains(action.last_blocked_reason, "STOP")
	assert_same(rig.stuck_object(SWEEP), stuck)
	_operate(number, OperatorControls.MECHANIC_STOP)
	await wait_physics_frames(3)
	assert_true(lane.machine_pair(number).power.main_power_on)
	assert_false(lane.machine_pair(number).power.locked_out)
	var hud := UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud
	assert_string_contains(hud.crosshair_view().prompt, "Pull")
	await _interact()
	assert_true(action.last_result.validated, action.last_result.reason)
	assert_null(rig.stuck_object(SWEEP))
	assert_eq(HandGrab.find(get_tree()).held_kind, HandGrab.KIND_LOOSE)
	assert_false(rig._rig_node(BOARD).global_transform.is_equal_approx(locked_pose), "drop begins as the pin clears")
	await _assert_dropped(number)


func test_parked_guard_waits_for_key_before_returning_home() -> void:
	assert_eq(hall.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 745, "75"), "")
	var rig := lane.machine_view(1)
	var board := rig._rig_node(BOARD)
	var home := board.global_transform
	lane.machine_input(1, &"ball_detected")
	await wait_physics_frames(3)
	_contact(1)
	var contact := board.global_transform
	assert_false(home.is_equal_approx(contact))
	_operate(1, OperatorControls.STOP_RUN)
	_operate(2, OperatorControls.STOP_RUN)
	_operate(1, OperatorControls.MAIN_POWER)
	assert_eq(hall.controls.toggle_lockout(), "")
	assert_true(lane.interact(SWEEP, &"inspect").allowed)
	assert_true(lane.interact(SWEEP, &"clear_obstruction").validated)
	await wait_physics_frames(4)
	assert_false(board.global_transform.is_equal_approx(contact), "released blade already moving")
	await _assert_dropped(1)
	var down := board.global_transform
	assert_eq(hall.controls.toggle_lockout(), "")
	for control: StringName in [OperatorControls.MAIN_POWER, OperatorControls.PHOTOSENSOR_RESTART, OperatorControls.SAFETY_RESTART]:
		_operate(1, control)
	await wait_physics_frames(4)
	assert_true(board.global_transform.is_equal_approx(down))
	_operate(1, OperatorControls.STOP_RUN)
	await wait_physics_frames(6)
	assert_true(board.global_transform.is_equal_approx(down))
	_operate(1, OperatorControls.SET_PINS)
	var steps: Array[float] = []
	for tick: int in 6:
		await get_tree().physics_frame
		steps.append(rig.driver.motion_time(SWEEP, &"recover_parked_guard"))
	assert_gt(steps[0], steps[1])
	assert_gt(steps[4] - steps[5], steps[0] - steps[1], "the lift accelerates away from the lower stop")
	assert_false(board.global_transform.is_equal_approx(down))
	assert_false(board.global_transform.is_equal_approx(home))
	assert_true(await wait_until(hall.lane.cycle.is_ready, 10.0))
	assert_true(board.global_transform.is_equal_approx(home))
	assert_eq(lane.displayed_code(), "")
	assert_true(lane.deliveries.is_empty())


func test_pin_meeting_a_moving_guard_holds_the_wagon_until_descent_finishes() -> void:
	var rig := lane.machine_view(3)
	var board := rig._rig_node(BOARD)
	assert_eq(hall.lane.request_set(3), "")
	await wait_physics_frames(10)
	assert_true(rig.driver.is_active(SWEEP, &"lower_guard"))
	lane.machine_input(3, &"motion_blocked", {"component_id": SWEEP, "blocker_id": NexgenCycle.SURFACE})
	await wait_physics_frames(38)
	_contact(3)
	var contact := board.global_transform
	var target := rig.part_id(SWEEP)
	_operate(3, OperatorControls.STOP_RUN)
	_operate(4, OperatorControls.STOP_RUN)
	_operate(3, OperatorControls.MAIN_POWER)
	var main := ComponentRegistry.mounted_id(OperatorControls.MAIN_POWER, 3)
	assert_eq(hall.controls.toggle_lockout(main), "")
	assert_true(lane.interact(target, &"inspect").allowed)
	assert_true(lane.interact(target, &"clear_obstruction").validated)
	assert_eq(hall.controls.toggle_lockout(main), "")
	for control: StringName in [OperatorControls.MAIN_POWER, OperatorControls.PHOTOSENSOR_RESTART, OperatorControls.SAFETY_RESTART]:
		_operate(3, control)
	await wait_physics_frames(5)
	assert_false(board.global_transform.is_equal_approx(contact))
	await _assert_dropped(3)
	_operate(3, OperatorControls.STOP_RUN)
	_operate(3, OperatorControls.RESET)
	await wait_physics_frames(3)
	assert_false(rig.driver.is_active(SWEEP, &"lower_guard"), "no second drop")
	assert_true(await wait_until(func() -> bool: return rig.driver.is_active(SWEEP, &"sweep_once"), 0.5))
	assert_eq(lane.sensor_reading(NexgenCycle.G, 3), "closed")
	assert_true(lane.deliveries.is_empty())


## The drop that meets a pin or a ball is not finished, so the cycle behind it has to wait.
func test_the_cycle_waits_for_a_guard_that_a_pin_or_a_ball_holds_up(cause: Variant = use_parameters(["gs_75_obstruction", "gs_75_ball"])) -> void:
	assert_eq(hall.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 745, "75", false, 1, false, cause), "")
	EventBus.ball_detected.emit()
	assert_true(await wait_until(func() -> bool: return lane.displayed_code() == "75", 3.0))
	await wait_physics_frames(60)
	var rig := lane.machine_view(1)
	assert_true(rig.guard_held, cause)
	assert_false(rig.driver.is_active(SWEEP, &"sweep_once"))


func test_reloading_a_released_drop_reaches_g_and_waits_for_one_restart() -> void:
	_request(3)
	await wait_physics_frames(55)
	_contact(3)
	var rig := lane.machine_view(3)
	var target := rig.part_id(SWEEP)
	_operate(3, OperatorControls.STOP_RUN)
	assert_true(lane.interact(target, &"inspect").allowed)
	assert_true(lane.interact(target, &"clear_obstruction").validated)
	await wait_physics_frames(4)
	var at := rig.stroke_probe.position(&"lower_guard")
	assert_lt(at, 980)
	var save: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_true(lane.load_save(save))
	assert_almost_eq(rig.stroke_probe.position(&"lower_guard"), at, 1)
	await _assert_dropped(3)
	_operate(3, OperatorControls.STOP_RUN)
	_operate(3, OperatorControls.RESET)
	assert_true(await wait_until(hall.lane.cycles[2].is_ready, 5.0))
	assert_eq(lane.sensor_reading(NexgenCycle.G, 3), "open")
	assert_eq(lane.verification_status(3), &"passed")
	assert_false(lane.is_case_open(3))
	assert_true(lane.deliveries.is_empty())
