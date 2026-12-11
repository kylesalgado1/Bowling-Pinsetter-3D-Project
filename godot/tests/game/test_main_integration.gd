extends GutTest
## Track 3 "Done when", on the real main scene with every service: bowl -> forced fault ->
## the player walks... (role switch) to the machine, isolates it with the rear stop switch, selects
## and inspects the part, the engine's confirmed cause shows red, the repair is made through the
## interaction system, the machine restarts with STOP/RUN, the repair verifies and the next ball is
## bowled. The assistant is asked at each stage: once with the backend ON (the real FastAPI backend
## that godot/tests/run_tests.sh starts, offline provider, no key) and once with it OFF (a dead
## port: Godot's own offline assistant answers). Either way the game result is the same.
## _full_run selects parts through InteractionSystem.select (no reach check there); the
## test_fault_to_resume_through_player_input_* tests are the ones that pick every part with the view
## from a spot the walking player reached (and never the swing shaft from the approach).

const MAIN: String = "res://scenes/bowling_center/main.tscn"
const DEAD_URL: String = "http://127.0.0.1:1"
const TEST_BACKEND_ENV: String = "BOWLINGSIM_TEST_BACKEND_URL"
const MAX_S: float = 40.0
const SAVE_DIR: String = "user://test_main_integration_saves"
const SAVE_SLOT: int = 3

var center: BowlingCenter = null
var recorded: int = 0
var ready_count: int = 0
var answers: Array[Dictionary] = []


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	recorded = 0
	ready_count = 0
	answers = []
	EventBus.delivery_recorded.connect(_on_delivery)
	EventBus.ready_to_bowl.connect(_on_ready)
	EventBus.assistant_answered.connect(_on_answer)
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	# The main menu opens at start; these tests drive the lane, so they close it first.
	UiRoot.find(get_tree()).close_all()
	assert_false(UiRoot.find(get_tree()).is_capturing(), "no panel holds the input after close_all")


func after_each() -> void:
	_remove_saves()
	for action: StringName in [&"throw", &"interact", &"move_forward"]:
		Input.action_release(action)
	EventBus.delivery_recorded.disconnect(_on_delivery)
	EventBus.ready_to_bowl.disconnect(_on_ready)
	EventBus.assistant_answered.disconnect(_on_answer)
	center = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _on_delivery(_f: int, _b: int, _p: int, _foul: bool, _m: int, _g: bool) -> void:
	recorded += 1


func _on_ready() -> void:
	ready_count += 1


func _on_answer(answer: Dictionary) -> void:
	answers.append(answer)


func _ask(question: String) -> Dictionary:
	var before: int = answers.size()
	center.assistant.ask(question)
	assert_true(await wait_until(func() -> bool: return answers.size() > before, 20.0, "assistant answer"), "assistant answer")
	assert_gt(answers.size(), before, "the assistant answered: %s" % question)
	return answers[answers.size() - 1] if answers.size() > before else {}


func test_services_are_in_the_main_scene() -> void:
	for group: StringName in [&"lane_controller", &"highlight_service", &"camera_rig", &"player", &"interaction_system", &"demonstration_service", &"assistant_client", &"game_session", &"save_service", &"operator_controls"]:
		assert_not_null(get_tree().get_first_node_in_group(group), "%s in the main scene" % group)
	assert_eq(ProjectSettings.get_setting("application/run/main_scene"), MAIN)
	assert_true(center.session.active)
	assert_true(center.lane.cycle.is_ready())


func test_full_run_backend_off() -> void:
	center.assistant.backend_url_override = DEAD_URL
	await _full_run(false)


func test_full_run_backend_on() -> void:
	var url: String = OS.get_environment(TEST_BACKEND_ENV)
	if url.is_empty():
		pending("%s is not set (BOWLINGSIM_NO_BACKEND=1): the backend-on run was not made" % TEST_BACKEND_ENV)
		return
	center.assistant.backend_url_override = url
	await _full_run(true)


func _full_run(backend_on: bool) -> void:
	var lane: LaneController = center.lane.controller
	var interaction: InteractionSystem = center.services["interaction"] as InteractionSystem
	var player: PlayerController = center.services["player"] as PlayerController
	var highlight: HighlightService = center.services["highlight"] as HighlightService
	var label: String = "backend %s" % ("on" if backend_on else "off")

	# Bowl a ball; the pinsetter cycles.
	assert_true(center.lane.bowler.throw_ball(0.7), label)
	assert_true(await wait_until(func() -> bool: return recorded == 1, MAX_S, "first delivery"), "first delivery")
	assert_true(await wait_until(func() -> bool: return ready_count >= 1 and center.lane.ball_return.on_rack, MAX_S, "cycle"), "cycle")

	# A forced J1 stops the machine on the next ball.
	assert_true(lane.force_fault("J1", "foreign_object", 0))
	assert_true(center.lane.bowler.throw_ball(0.6))
	assert_true(await wait_until(func() -> bool: return lane.machine_state() == &"stopped_fault", MAX_S, "stopped"), "stopped")
	assert_eq(lane.displayed_code(), "J1", label)
	var first: Dictionary = await _ask("What does J1 mean?")
	_check_answer(first, backend_on, label)

	# The jam holds TS1 closed while the machine sits stopped (the arm stays past its make point).
	await wait_seconds(1.0)
	assert_eq(lane.reported_switch(&"table.switch_ts1"), "closed", "%s: TS1 stays closed while jammed" % label)

	# The mechanic walks to the machine. RESET and a restart while the jam is still there change
	# nothing mechanical: the code comes back and nothing verifies.
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "", label)
	assert_false(center.lane.bowler.input_enabled, "the bowler has no input in the mechanic role")
	assert_true(_perform(interaction, OperatorControls.RESET, &"operate_control").allowed, "RESET operated in the world")
	assert_ne(lane.verification_status(), &"passed", "%s: RESET is not a repair" % label)
	_restart_attempt(interaction)
	assert_ne(lane.machine_state(), &"running", "%s: no restart while jammed" % label)
	assert_eq(lane.displayed_code(), "J1", "%s: the code is back after the restart attempt" % label)
	assert_ne(lane.verification_status(), &"passed", label)
	await wait_physics_frames(10)
	assert_eq(lane.reported_switch(&"table.switch_ts1"), "closed", "%s: TS1 still closed after RESET" % label)
	assert_true(center.lane.view.jammed, "%s: the jam is still shown" % label)

	# A save and load while jammed rebuilds the same jam.
	center.saves.save_dir = SAVE_DIR
	assert_eq(center.saves.save_slot(SAVE_SLOT), "", label)
	assert_eq(center.saves.load_slot(SAVE_SLOT), "", label)
	await wait_physics_frames(10)
	assert_eq(lane.displayed_code(), "J1", "%s: J1 after loading" % label)
	assert_true(center.lane.view.jammed, "%s: the jam after loading" % label)
	assert_eq(lane.reported_switch(&"table.switch_ts1"), "closed", "%s: TS1 closed after loading" % label)
	_remove_saves()

	# Isolate at the rear, then inspect the part.
	var blocked: InteractionResult = _perform(interaction, &"table.swing_shaft", &"clear_obstruction")
	assert_false(blocked.allowed, "%s: repair refused before isolation" % label)
	assert_ne(interaction.last_blocked_reason, "", "the blocked reason is shown")
	assert_true(_perform(interaction, OperatorControls.MECHANIC_STOP, &"operate_control").allowed)
	assert_true(lane.is_isolated(), label)
	assert_true(interaction.select(&"table.swing_shaft"))
	assert_eq(highlight.role_of(&"table.swing_shaft"), HighlightService.ROLE_SELECTED, "selected, not yet red")
	var seen: InteractionResult = _perform(interaction, &"table.swing_shaft", &"inspect")
	assert_true(seen.allowed, seen.reason)
	assert_eq(lane.confirmed_root_cause(), {"code": "J1", "cause_id": "foreign_object"}, label)
	assert_true(_shows_red(highlight, lane), "%s: the engine's confirmed cause is red" % label)
	var second: Dictionary = await _ask("How do I fix it?")
	_check_answer(second, backend_on, label)
	var commands: Array = second.get("commands", [])
	assert_false(commands.is_empty(), "%s: the repair answer carries visualization commands to check" % label)
	for command: Variant in commands:
		assert_ne(str((command as Dictionary).get("role", "")), "confirmed", "the assistant never paints red")

	# The documented repair, through the interaction system; the TS1 arm drops in the scene.
	var fixed: InteractionResult = _perform(interaction, &"table.swing_shaft", &"clear_obstruction")
	assert_true(fixed.allowed and fixed.validated, fixed.reason)
	assert_true(await wait_until(func() -> bool: return lane.reported_switch(&"table.switch_ts1") == "open", 3.0, "TS1 open"), "TS1 open")

	# A controller reset alone never verifies anything; the restart does.
	assert_true(_perform(interaction, OperatorControls.RESET, &"operate_control").allowed)
	assert_ne(lane.verification_status(), &"passed", "RESET is not a repair")
	assert_true(_perform(interaction, OperatorControls.MECHANIC_STOP, &"operate_control").allowed)
	_restart_attempt(interaction)
	assert_eq(lane.machine_state(), &"running", label)
	assert_eq(lane.verification_status(), &"passed", label)
	var third: Dictionary = await _ask("Is it fixed?")
	_check_answer(third, backend_on, label)

	# Resume: the paused cycle finishes, the bowler bowls again.
	assert_eq(player.set_role(PlayerController.ROLE_BOWLER), "", "back to the approach")
	assert_true(await wait_until(func() -> bool: return not center.lane.cycle.running and center.lane.ball_return.on_rack, MAX_S, "resume"), "resume")
	assert_true(center.lane.cycle.is_ready(), label)
	assert_true(center.lane.bowler.throw_ball(0.8), label)
	assert_true(await wait_until(func() -> bool: return recorded == 3, MAX_S, "third delivery"), "third delivery")
	assert_eq(recorded, 3, label)
	assert_eq(lane.last_delivery_error, "", label)


## STOP/RUN to RUN through the switch in the world (to STOP first when it is already at RUN).
func _restart_attempt(interaction: InteractionSystem) -> void:
	if center.controls.stop_run_at_run():
		assert_true(_perform(interaction, OperatorControls.STOP_RUN, &"operate_control").allowed)
	assert_false(center.controls.stop_run_at_run())
	assert_true(_perform(interaction, OperatorControls.STOP_RUN, &"operate_control").allowed)
	assert_true(center.controls.stop_run_at_run())


func _remove_saves() -> void:
	var dir: DirAccess = DirAccess.open(SAVE_DIR)
	if dir == null:
		return
	for file: String in dir.get_files():
		dir.remove(file)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_DIR))


func _perform(interaction: InteractionSystem, id: StringName, kind: StringName) -> InteractionResult:
	assert_true(interaction.select(id), "selected %s" % id)
	return interaction.perform(kind)


func _shows_red(highlight: HighlightService, lane: LaneController) -> bool:
	for id: String in lane.confirmed_component_ids():
		if highlight.role_of(StringName(id)) == HighlightService.ROLE_CONFIRMED:
			return true
	return false


func _check_answer(answer: Dictionary, backend_on: bool, label: String) -> void:
	assert_false(str(answer.get("message", "")).is_empty(), "%s: a message" % label)
	assert_has(answer, "offline", "%s: the answer says whether it is offline" % label)
	assert_eq(bool(answer.get("offline")), not backend_on, "%s: offline flag" % label)
	var provider: String = str(answer.get("provider", ""))
	if backend_on:
		assert_eq(provider, "offline_fallback", "%s: the backend's provider answered" % label)
	else:
		assert_eq(provider, OfflineAssistant.PROVIDER, "%s: Godot's offline assistant answered" % label)


## The same path driven by the player's input (Config's input actions): the throw key, toggle_role,
## the move keys and interact on what the view centres on. The action menu (UI) calls
## InteractionSystem.perform, as below. Every part is picked from a spot the player walked to with
## physics on (move_and_slide, no teleport); at each spot only the view turns. Backend off and on.
func test_fault_to_resume_through_player_input_backend_off() -> void:
	center.assistant.backend_url_override = DEAD_URL
	await _input_run(false)


func test_fault_to_resume_through_player_input_backend_on() -> void:
	var url: String = OS.get_environment(TEST_BACKEND_ENV)
	if url.is_empty():
		pending("%s is not set (BOWLINGSIM_NO_BACKEND=1): the backend-on run was not made" % TEST_BACKEND_ENV)
		return
	center.assistant.backend_url_override = url
	await _input_run(true)


func _input_run(backend_on: bool) -> void:
	var label: String = "input, backend %s" % ("on" if backend_on else "off")
	var lane: LaneController = center.lane.controller
	var interaction: InteractionSystem = center.services["interaction"] as InteractionSystem
	var player: PlayerController = center.services["player"] as PlayerController
	await _throw_by_input()
	assert_true(await wait_until(func() -> bool: return recorded == 1, MAX_S, "first delivery"), "first delivery")
	assert_true(await wait_until(func() -> bool: return center.lane.cycle.is_ready() and center.lane.ball_return.on_rack, MAX_S, "cycle"), "cycle")
	assert_true(lane.force_fault("J1", "foreign_object", 0))
	await _throw_by_input()
	assert_true(await wait_until(func() -> bool: return lane.machine_state() == &"stopped_fault", MAX_S, "stopped"), "stopped")
	_check_answer(await _ask("What does J1 mean?"), backend_on, label)

	await _press(&"toggle_role")
	assert_eq(player.role, PlayerController.ROLE_MECHANIC, "toggle_role switched to the mechanic")
	# From the approach the swing shaft cannot be picked, however the view is turned.
	await _assert_not_selectable_here(&"table.swing_shaft", "%s: from the approach" % label)
	# Walk (move keys) from the approach down the service aisle onto the walkway behind the machine.
	var aisle: ServiceAisle = get_tree().get_first_node_in_group(ServiceAisle.GROUP) as ServiceAisle
	var aisle_x: float = (aisle.outer_x + aisle.inner_x) * 0.5
	var walkway: Vector3 = ComponentRegistry.world_aabb(&"lane.mechanic_walkway").get_center()
	var stance_x: float = player.global_position.x
	for point: Vector2 in [Vector2(stance_x, 5.45), Vector2(aisle_x, 5.45), Vector2(aisle_x, aisle.ramp_start_z + 0.3), Vector2(aisle_x, walkway.z), Vector2(walkway.x, walkway.z)]:
		assert_true(await _walk_to(point.x, point.y, 12.0), "walked to %s" % point)
	assert_false(player.in_front_area())
	var rear: Array[Vector2] = _walkway_spots()
	assert_true(await _select_from(rear, OperatorControls.MECHANIC_STOP), "%s: the rear stop switch is picked from the walkway" % label)
	assert_true(interaction.perform(&"operate_control").allowed)
	assert_true(lane.is_isolated())
	assert_true(await _select_from(rear, &"table.swing_shaft"), "%s: the swing shaft is picked from the walkway" % label)
	assert_true(interaction.perform(&"inspect").allowed)
	_check_answer(await _ask("How do I fix it?"), backend_on, label)
	var fixed: InteractionResult = interaction.perform(&"clear_obstruction")
	assert_true(fixed.allowed and fixed.validated, fixed.reason)
	assert_true(await _select_from(rear, OperatorControls.MECHANIC_STOP), label)
	assert_true(interaction.perform(&"operate_control").allowed)
	# STOP/RUN is on the Nexgen controller: picked from the service aisle beside it.
	assert_true(await _select_from(_aisle_spots(), OperatorControls.STOP_RUN), "%s: STOP/RUN is picked from the aisle" % label)
	if center.controls.stop_run_at_run():
		assert_true(interaction.perform(&"operate_control").allowed)
	assert_true(interaction.perform(&"operate_control").allowed)
	assert_eq(lane.machine_state(), &"running", label)
	assert_eq(lane.verification_status(), &"passed", label)
	_check_answer(await _ask("Is it fixed?"), backend_on, label)

	# Refused away from the approach; walk back to the approach first.
	await _press(&"toggle_role")
	assert_eq(player.role, PlayerController.ROLE_MECHANIC, "no bowling from behind the machine")
	for point: Vector2 in [Vector2(aisle_x, walkway.z), Vector2(aisle_x, aisle.ramp_start_z + 0.3), Vector2(aisle_x, 5.45), Vector2(stance_x, 5.45)]:
		assert_true(await _walk_to(point.x, point.y, 12.0), "walked back to %s" % point)
	await _press(&"toggle_role")
	assert_eq(player.role, PlayerController.ROLE_BOWLER)
	assert_true(await wait_until(func() -> bool: return center.lane.cycle.is_ready() and center.lane.ball_return.on_rack, MAX_S, "resume"), "resume")
	await _throw_by_input()
	assert_true(await wait_until(func() -> bool: return recorded == 3, MAX_S, "third delivery"), "third delivery")
	assert_eq(recorded, 3, label)


## Holds the throw key long enough to charge the meter, then lets go (Bowler polls it).
func _throw_by_input() -> void:
	Input.action_press(&"throw")
	await wait_process_frames(40)
	Input.action_release(&"throw")
	await wait_process_frames(2)


func _press(action: StringName) -> void:
	var event: InputEventAction = InputEventAction.new()
	event.action = action
	event.pressed = true
	Input.parse_input_event(event)
	await wait_process_frames(2)
	var up: InputEventAction = InputEventAction.new()
	up.action = action
	up.pressed = false
	Input.parse_input_event(up)
	await wait_process_frames(2)


## Walks toward (x, z) by turning to it and holding move_forward. True when it arrived.
func _walk_to(x: float, z: float, max_seconds: float) -> bool:
	var player: PlayerController = center.services["player"] as PlayerController
	Input.action_press(&"move_forward")
	for i: int in int(max_seconds * 120.0):
		var offset: Vector2 = Vector2(x - player.global_position.x, z - player.global_position.z)
		if offset.length() < 0.2:
			Input.action_release(&"move_forward")
			await wait_physics_frames(30)
			return true
		player.set_look(atan2(-offset.x, -offset.y), 0.0)
		await wait_physics_frames(1)
	Input.action_release(&"move_forward")
	return false


## Standing spots (x, z) on the mechanic walkway behind the machine, kept a capsule radius and a
## margin inside its bounds.
func _walkway_spots() -> Array[Vector2]:
	var box: AABB = ComponentRegistry.world_aabb(&"lane.mechanic_walkway")
	var inset: float = PlayerController.CAPSULE_RADIUS + 0.05
	var spots: Array[Vector2] = []
	for i: int in 7:
		for j: int in 3:
			var x: float = lerpf(box.position.x + inset, box.end.x - inset, float(i) / 6.0)
			var z: float = lerpf(box.position.z + inset, box.end.z - inset, float(j) / 2.0)
			spots.append(Vector2(x, z))
	return spots


## Standing spots (x, z) along the service aisle beside the machine, from the ramp's top down to the
## walkway.
func _aisle_spots() -> Array[Vector2]:
	var aisle: ServiceAisle = get_tree().get_first_node_in_group(ServiceAisle.GROUP) as ServiceAisle
	var aisle_x: float = (aisle.outer_x + aisle.inner_x) * 0.5
	var walkway_z: float = ComponentRegistry.world_aabb(&"lane.mechanic_walkway").get_center().z
	var spots: Array[Vector2] = []
	var z: float = aisle.ramp_start_z + 1.0
	while z > walkway_z:
		spots.append(Vector2(aisle_x, z))
		z -= 0.5
	return spots


## Walks to the spots nearest the part first (move keys, physics on, routed through the aisle's
## foot when going between the aisle and the walkway). At each spot only the view turns, toward
## points of the part's bounds; when the centre ray hits the part, interact is pressed. True when
## the part got selected that way.
func _select_from(spots: Array[Vector2], id: StringName) -> bool:
	var interaction: InteractionSystem = center.services["interaction"] as InteractionSystem
	var player: PlayerController = center.services["player"] as PlayerController
	var target: Vector3 = ComponentRegistry.world_aabb(id).get_center()
	var ordered: Array[Vector2] = spots.duplicate()
	ordered.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.distance_to(Vector2(target.x, target.z)) < b.distance_to(Vector2(target.x, target.z)))
	for spot: Vector2 in ordered:
		if not await _go(spot):
			continue
		assert_true(player.is_on_floor(), "standing on a floor at %s" % player.global_position)
		assert_false(player.in_front_area(), "behind the foul line's area at %s" % player.global_position)
		var look: Vector2 = await _aim_at(id)
		if is_nan(look.x):
			continue
		player.set_look(look.x, look.y)
		await wait_process_frames(2)
		var hit: Dictionary = interaction.pick_from_camera()
		if hit.get("component_id", &"") != id:
			continue
		var reach: float = player.eye.global_position.distance_to(hit["position"] as Vector3)
		assert_lte(reach, InteractionSystem.REACH_M, "within reach")
		gut.p("%s picked from %s, %.2f m from the eye" % [id, player.global_position, reach])
		await _press(&"interact")
		return interaction.selected_id == id
	return false


## Walks to (x, z); between the aisle and the walkway it goes through the aisle's foot first.
func _go(spot: Vector2) -> bool:
	var player: PlayerController = center.services["player"] as PlayerController
	var aisle: ServiceAisle = get_tree().get_first_node_in_group(ServiceAisle.GROUP) as ServiceAisle
	var aisle_x: float = (aisle.outer_x + aisle.inner_x) * 0.5
	var walkway: AABB = ComponentRegistry.world_aabb(&"lane.mechanic_walkway")
	var on_walkway: bool = player.global_position.z < walkway.end.z
	var to_walkway: bool = spot.y < walkway.end.z
	if on_walkway != to_walkway:
		if not await _walk_to(aisle_x, walkway.get_center().z, 12.0):
			return false
	return await _walk_to(spot.x, spot.y, 12.0)


## The view (yaw, pitch) whose centre ray from where the player stands hits `id` nearest, aiming at
## a grid of points in its bounds; (NAN, NAN) when none does. Only the view turns.
func _aim_at(id: StringName) -> Vector2:
	var interaction: InteractionSystem = center.services["interaction"] as InteractionSystem
	var player: PlayerController = center.services["player"] as PlayerController
	var box: AABB = ComponentRegistry.world_aabb(id)
	var eye: Vector3 = player.eye.global_position
	var best: Vector2 = Vector2(NAN, NAN)
	var best_distance: float = INF
	for i: int in 5:
		for j: int in 3:
			for k: int in 3:
				var point: Vector3 = box.position + box.size * Vector3((float(i) + 0.5) / 5.0, (float(j) + 0.5) / 3.0, (float(k) + 0.5) / 3.0)
				var to: Vector3 = point - eye
				var look: Vector2 = Vector2(atan2(-to.x, -to.z), atan2(to.y, Vector2(to.x, to.z).length()))
				var hit: Dictionary = interaction.pick(eye, to)
				if hit.get("component_id", &"") != id:
					continue
				var distance: float = eye.distance_to(hit["position"] as Vector3)
				if distance < best_distance:
					best_distance = distance
					best = look
	await wait_physics_frames(1)
	return best


## From where the player stands, the view is turned toward every point of the part's bounds and
## interact pressed: the part is never hovered nor selected.
func _assert_not_selectable_here(id: StringName, label: String) -> void:
	var interaction: InteractionSystem = center.services["interaction"] as InteractionSystem
	var player: PlayerController = center.services["player"] as PlayerController
	var box: AABB = ComponentRegistry.world_aabb(id)
	var tries: int = 0
	for i: int in 5:
		for j: int in 3:
			var point: Vector3 = box.position + box.size * Vector3((float(i) + 0.5) / 5.0, (float(j) + 0.5) / 3.0, 0.5)
			var to: Vector3 = point - player.eye.global_position
			player.set_look(atan2(-to.x, -to.z), atan2(to.y, Vector2(to.x, to.z).length()))
			await wait_process_frames(2)
			assert_ne(interaction.pick_from_camera().get("component_id", &""), id, "%s: %s not under the view" % [label, id])
			await _press(&"interact")
			assert_ne(interaction.selected_id, id, "%s: %s not selected" % [label, id])
			tries += 1
	assert_eq(tries, 15, label)
