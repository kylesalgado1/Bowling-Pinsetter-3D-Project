extends GutTest
## Real service inputs on the three non-scoring machines. The same station
## number on a different machine must never receive the interaction.
const MAIN := "res://scenes/bowling_center/main.tscn"
var center: BowlingCenter
var controller: LaneController
var player: PlayerController
var action: InteractionSystem
var _previous_mode: StringName
var _previous_level: StringName
var _previous_path: String


func before_each() -> void:
	ComponentRegistry.clear()
	_previous_mode = Config.game_mode
	_previous_level = Config.assistance_level
	_previous_path = Config.fault_profiles_path
	Config.fault_profiles_path = "user://test_auxiliary_service_profiles.json"
	Config.set_game_mode(Config.MODE_SANDBOX)
	Config.set_assistance_level(&"beginner")
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	controller = center.lane.controller
	controller.clock_running = false
	player = PlayerController.find(get_tree())
	action = InteractionSystem.find(get_tree())
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")


func after_each() -> void:
	for key: StringName in [&"interact", &"crouch", &"jump", &"move_forward", Config.TOGGLE_SIDEWAYS]:
		Input.action_release(key)
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(_previous_mode)
	Config.set_assistance_level(_previous_level)
	Config.fault_profiles_path = _previous_path


func _press(key: StringName) -> void:
	var event := InputEventAction.new()
	event.action = key
	event.pressed = true
	get_viewport().push_input(event)
	await wait_physics_frames(2)
	event.pressed = false
	get_viewport().push_input(event)
	await wait_physics_frames(2)


func _aim(point: Vector3) -> void:
	var offset := point - player.eye.global_position
	player.set_look(atan2(-offset.x, -offset.z), atan2(offset.y, Vector2(offset.x, offset.z).length()))
	await wait_physics_frames(4)


func _along_platform(first: int, z: float) -> void:
	var ladder := RearLadder.for_gap(get_tree(), first)
	player.global_position = ladder.foot_approach() + Vector3.UP * 0.015
	player.set_look(PI, 0.0)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(20)
	Input.action_press(&"jump")
	await wait_physics_frames(3)
	Input.action_release(&"jump")
	assert_true(player.is_climbing())
	await wait_physics_frames(220)
	Input.action_press(Config.TOGGLE_SIDEWAYS)
	await wait_physics_frames(3)
	Input.action_release(Config.TOGGLE_SIDEWAYS)
	assert_true(player.is_sideways())
	Input.action_press(&"move_forward")
	for i: int in 450:
		if player.global_position.z >= z - 0.06:
			break
		await get_tree().physics_frame
	Input.action_release(&"move_forward")
	Input.action_press(&"crouch")
	await wait_physics_frames(55)
	assert_almost_eq(player.global_position.z, z, 0.10)


func _operate(number: int, id: StringName) -> void:
	var part := ComponentRegistry.mounted_id(id, number)
	assert_eq(center.controls.operate(part), "", "operate %s" % part)


func test_pin_station_jam_by_hand(number: Variant = use_parameters([2, 3, 4])) -> void:
	assert_eq(center.session.set_level(&"expert"), "")
	var first := 3 if int(number) > 2 else 1
	var other := first + 1 if first == number else first
	var position := 8 if int(number) % 2 == 0 else 9
	var code := "%02d" % position
	var station := NexgenCycle.station(position)
	var id := ComponentRegistry.instance_id(station, number)
	controller.machine_input(number, &"probability_opportunity", {
		"opportunity": "configure", "number": number, "seed": 124, "rates": {code: 1.0}, "cooldown_ms": 10000})
	controller.machine_input(number, &"probability_opportunity", {"opportunity": "load", "position": position})
	# The blocked feed precedes the watchdog. Continue both EC inputs while
	# advancing the affected pair's clock through the 40 s waiting period.
	assert_eq(controller.physical_field(id, &"obstruction"), "pin")
	assert_eq(controller.displayed_code(number), "")
	for i: int in 8:
		controller.machine_pair(number).advance_time_ms(5000)
		for n: int in [first, first + 1]:
			controller.machine_input(n, &"elevator_pulsed")
	await wait_physics_frames(4)
	assert_eq(controller.displayed_code(number), code)
	var stuck := controller.machine_view(number).stuck_object(station)
	assert_not_null(stuck)
	if stuck == null:
		return
	for n: int in range(1, 5):
		if n != number:
			assert_null(controller.machine_view(n).stuck_object(station))
			assert_eq(controller.displayed_code(n), "")
	_operate(number, OperatorControls.STOP_RUN)
	_operate(other, OperatorControls.STOP_RUN)
	assert_true(controller.machine_pair(first).power.contactors_on)
	await _along_platform(first, stuck.global_position.z)
	var point := stuck.global_transform * StuckObject.local_bounds(stuck).get_center()
	await _aim(point)
	var hit := action.pick_from_camera()
	assert_eq(hit.get("component_id"), id, "%s at %s from %s" % [hit.get("collider"), point, player.eye.global_position])
	assert_eq(HandGrab.kind_of(hit), HandGrab.KIND_STUCK)
	assert_lte(action.hit_distance(hit), InteractionSystem.HAND_REACH_M)
	if HandGrab.kind_of(hit) != HandGrab.KIND_STUCK:
		return
	assert_true(action.select(id))
	assert_eq(controller.physical_field(id, &"obstruction"), "pin")
	assert_false(controller.machine_pair(first).power.locked_out)
	assert_true(action.perform_by_player(&"inspect").allowed)
	var hud := UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud
	hud.refresh()
	assert_eq(hud.machine_number, number)
	assert_true(hud.confirmed_label.visible)
	assert_true(controller.confirmed_root_cause(1).is_empty())
	var highlight := HighlightService.find(get_tree())
	assert_eq(highlight.role_of(id), HighlightService.ROLE_CONFIRMED)
	assert_ne(highlight.role_of(station), HighlightService.ROLE_CONFIRMED)
	await _press(&"interact")
	assert_true(action.last_result.validated, action.last_result.reason)
	assert_eq(controller.physical_field(id, &"obstruction"), "none")
	assert_eq(HandGrab.find(get_tree()).held_kind, HandGrab.KIND_LOOSE)
	assert_null(controller.machine_view(number).stuck_object(station))
	await _press(&"interact")
	assert_true(controller.machine_pair(first).power.contactors_on)
	_operate(number, OperatorControls.STOP_RUN)
	_operate(other, OperatorControls.STOP_RUN)
	_operate(number, OperatorControls.SET_PINS)
	_operate(other, OperatorControls.RESET)
	assert_eq(controller.verification_status(number), &"passed")
	assert_false(controller.is_case_open(number))
	assert_eq(controller.machine_state(number), &"running")
	assert_eq(controller.machine_state(other), &"running")
	assert_eq(controller.deliveries.size(), 0)


func test_every_diagnostic_and_repair_target_has_a_physical_instance() -> void:
	var data := Config.core_data()
	var targets := {}
	for code: String in FaultEffects.supported_codes():
		for procedure: Dictionary in data.procedures.get(code, []):
			for step: Dictionary in procedure.steps:
				targets[StringName(step.target_component_id)] = true
		for step: Dictionary in data.error_codes[code].get("diagnostic_procedure", []):
			for part: String in step.get("component_ids", []):
				targets[StringName(part)] = true
	for number: int in [2, 3, 4]:
		for base: StringName in targets:
			var id := ComponentRegistry.mounted_id(base, number)
			var nodes := ComponentRegistry.resolve(id)
			assert_false(nodes.is_empty(), "lane %d missing %s" % [number, id])
			for node: Node3D in nodes:
				assert_true(is_instance_valid(node) and node.is_inside_tree(), String(id))


func test_guard_and_jammed_pin_belong_to_machine_four() -> void:
	var view := controller.machine_view(4)
	var guard := view.rear_guard
	var hand := HandGrab.find(get_tree())
	controller.machine_input(4, &"probability_opportunity", {
		"opportunity": "configure", "number": 4, "seed": 321, "rates": {"EJ": 1.0}})
	controller.machine_input(4, &"probability_opportunity", {"opportunity": "elevator"})
	controller.second_pair.advance_time_ms(5000)
	controller.machine_input(3, &"elevator_pulsed")
	controller.second_pair.advance_time_ms(1500)
	await wait_physics_frames(3)
	assert_eq(controller.displayed_code(4), "EJ")
	assert_eq(controller.displayed_code(3), "")
	var jam := view.stuck_object(&"elevator.assembly")
	assert_not_null(jam)
	if jam == null:
		return
	_operate(4, OperatorControls.STOP_RUN)
	_operate(3, OperatorControls.STOP_RUN)
	_operate(3, OperatorControls.MAIN_POWER)
	var power := ComponentRegistry.mounted_id(OperatorControls.MAIN_POWER, 3)
	assert_eq(center.controls.toggle_lockout(power), "")
	var handle := guard.guard.find_child("WorkHandle_remove", true, false) as Node3D
	var grip := handle.global_transform * (handle.get_child(0) as CollisionShape3D).position
	var ground := ComponentRegistry.world_aabb(&"lane.mechanic_walkway@3").end.y
	player.global_position = Vector3(grip.x, ground + 0.02, grip.z - 0.6)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(20)
	await _aim(grip)
	assert_eq(HandGrab.kind_of(action.pick_from_camera()), HandGrab.KIND_WORK)
	await _press(&"interact")
	await wait_physics_frames(65)
	assert_eq(hand.held, guard)
	if hand.held != guard:
		return
	assert_eq(controller.machine_view(1).rear_guard.place, ElevatorRearGuard.Place.MOUNTED)
	assert_eq(controller.machine_view(3).rear_guard.place, ElevatorRearGuard.Place.MOUNTED)
	player.set_look(0.0, -0.3)
	await wait_physics_frames(6)
	await _press(&"interact")
	assert_false(hand.is_holding(), hand.last_refusal)
	var box := jam.global_transform * StuckObject.local_bounds(jam)
	# Close to the opening. The dropped guard is still settling farther back.
	player.global_position = Vector3(box.get_center().x, ground + 0.015, guard.mount_aabb().position.z - 0.53)
	Input.action_press(&"crouch")
	await wait_physics_frames(55)
	for offset: float in [0.0, -0.12, 0.12]:
		await _aim(box.get_center() + Vector3.RIGHT * offset)
		if HandGrab.kind_of(action.pick_from_camera()) == HandGrab.KIND_STUCK:
			break
	assert_eq(HandGrab.kind_of(action.pick_from_camera()), HandGrab.KIND_STUCK)
	await _press(&"interact")
	assert_eq(hand.held_kind, HandGrab.KIND_PIN, hand.last_refusal)
	assert_same(hand.held, jam)
	assert_true(view.deck.pins.has(hand.held))
	assert_null(view.stuck_object(&"elevator.assembly"))
	assert_eq(action.selected_id, &"elevator.assembly@4")
	player.set_look(-PI * 0.5, -0.2)
	await wait_physics_frames(6)
	await _press(&"interact")
	var at := guard.carry_grip_point()
	var across := (guard.guard.global_basis.x * Vector3(1, 0, 1)).normalized()
	player.global_position = at - across * 0.70 + Vector3.UP * 0.11
	player.velocity = Vector3.ZERO
	await wait_physics_frames(40)
	await _aim(at - across * 0.20)
	await _press(&"interact")
	assert_eq(hand.held, guard, hand.last_refusal)
	Input.action_release(&"crouch")
	player.global_position = Vector3(grip.x, ground + 0.02, grip.z - 0.6)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(40)
	await _aim(guard.mount_aabb().get_center() + Vector3.UP * 0.3)
	await _press(&"interact")
	await wait_physics_frames(65)
	assert_eq(guard.place, ElevatorRearGuard.Place.MOUNTED, hand.last_refusal)
	assert_eq(center.controls.toggle_lockout(power), "")
	_operate(3, OperatorControls.MAIN_POWER)
	_operate(3, OperatorControls.PHOTOSENSOR_RESTART)
	_operate(3, OperatorControls.SAFETY_RESTART)
	_operate(4, OperatorControls.STOP_RUN)
	_operate(3, OperatorControls.STOP_RUN)
	_operate(4, OperatorControls.RESET)
	assert_eq(controller.verification_status(4), &"passed")
	assert_eq(controller.machine_state(4), &"running")


func test_second_nexgen_cover_only_opens_the_shared_box_on_03_04() -> void:
	var cover := NexgenCover.find(get_tree(), 4)
	assert_eq(cover, NexgenCover.find(get_tree(), 3))
	assert_ne(cover, NexgenCover.find(get_tree()))
	var board: StringName = &"nexgen.cpu_pcb@3"
	var mount := cover.mount_aabb()
	var deck := CenterBuilding.find(get_tree()).aisle.catwalk
	player.global_position = Vector3(mount.get_center().x + 0.05, deck.DECK_Y + 0.02, deck.ladder_z)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(20)
	Input.action_press(&"crouch")
	await wait_physics_frames(45)
	assert_eq(MechanicAim.pick_distance(action, player.eye.global_position, board), INF)
	await _aim(mount.get_center())
	await _press(&"interact")
	var hand := HandGrab.find(get_tree())
	assert_eq(hand.held, cover)
	assert_true(NexgenCover.find(get_tree()).is_mounted())
	player.set_look(PI * 0.5, -0.6)
	await wait_physics_frames(5)
	await _press(&"interact")
	assert_eq(cover.place, NexgenCover.Place.LOOSE, hand.last_refusal)
	var point := MechanicAim.aim_point(action, player.eye.global_position, board, InteractionSystem.HAND_REACH_M)
	assert_true(point.is_finite(), "PCB visible with cover removed")
	if not point.is_finite():
		return
	await _aim(point)
	await _press(&"interact")
	assert_eq(action.selected_id, board)
	assert_eq(action.selectable_parent(board), &"nexgen.assembly@3")
	assert_eq(action.selectable_parent(&"nexgen.stop_run_switch@4"), &"nexgen.assembly@3")
