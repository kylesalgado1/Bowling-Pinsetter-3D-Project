extends GutTest
## Aim at the same guard before and after removal on each of the four machines.

const GUARD := &"elevator.rear_guard"
const ELEVATOR := &"elevator.assembly"
var center: BowlingCenter
var lane: LaneController
var player: PlayerController
var action: InteractionSystem
var hand: HandGrab
var saved_level: StringName
var saved_mode: StringName


func before_each() -> void:
	saved_mode = Config.game_mode
	saved_level = Config.assistance_level
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_SANDBOX)
	Config.set_assistance_level(&"beginner")
	center = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	lane = center.lane.controller
	lane.clock_running = false
	player = PlayerController.find(get_tree())
	action = InteractionSystem.find(get_tree())
	hand = HandGrab.find(get_tree())
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")


func after_each() -> void:
	Input.action_release(&"interact")
	Input.action_release(&"crouch")
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(saved_mode)
	Config.set_assistance_level(saved_level)


func _press() -> void:
	var event := InputEventAction.new()
	event.action = &"interact"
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


func _stop_elevators() -> void:
	for number: int in range(1, 5):
		lane.machine_input(number, &"probability_opportunity", {
			"opportunity": "configure", "number": number, "seed": 321, "rates": {"EJ": 1.0}})
		lane.machine_input(number, &"probability_opportunity", {"opportunity": "elevator"})
		# One jam each. At this rate the first pin after a restart would jam again.
		lane.machine_input(number, &"probability_opportunity", {
			"opportunity": "configure", "number": number, "seed": 321, "rates": {}})
	lane.advance_clock(6.0)
	await wait_physics_frames(3)
	for number: int in range(1, 5):
		assert_eq(lane.displayed_code(number), "EJ")


func _at_mount(guard: ElevatorRearGuard) -> void:
	Input.action_release(&"crouch")
	var at := guard.mount_aabb().get_center()
	var ground := ComponentRegistry.world_aabb(&"lane.mechanic_walkway").end.y
	player.global_position = Vector3(at.x, ground + 0.02, at.z - 0.64)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(45)
	await _aim(at + Vector3.UP * 0.3)


func _prompt() -> String:
	return (UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud).crosshair_view().prompt


func _assert_visible_guard(number: int) -> void:
	var id := ComponentRegistry.mounted_id(GUARD, number)
	var states := ComponentStateView.find(get_tree())
	assert_null(states.copy_of(id), "lane %d has no duplicate guard by the wall" % number)
	var meshes := ComponentRegistry.meshes_of(id)
	assert_false(meshes.is_empty())
	for mesh: MeshInstance3D in meshes:
		assert_true(mesh.is_visible_in_tree() and mesh.transparency < 1.0, "lane %d mesh %s stays visible" % [number, mesh.name])


func _retrieve_and_install(number: int) -> void:
	_assert_visible_guard(number)
	var guard := lane.machine_view(number).rear_guard
	assert_true(await wait_until(guard.at_rest, 1.5, "panel comes to rest on the floor"))
	var floor_box := guard.world_box()
	var across := (guard.guard.global_basis.x * Vector3(1, 0, 1)).normalized()
	player.global_position = floor_box.get_center() - across * 0.60 + Vector3.UP * 0.08
	player.velocity = Vector3.ZERO
	Input.action_press(&"crouch")
	await wait_physics_frames(50)
	await _aim(floor_box.get_center() - across * 0.15)
	var hit := action.pick_from_camera()
	assert_eq(HandGrab.kind_of(hit), HandGrab.KIND_CARRY, "aiming at lane %d cover on floor: %s" % [number, hit])
	assert_string_contains(_prompt(), "Pick up")
	await _press()
	assert_same(hand.held, guard, "pick up lane %d guard: %s" % [number, hand.last_refusal])
	if hand.held != guard:
		return
	await _at_mount(guard)
	assert_true(guard.aims_at_mount(player, action.pick_from_camera()))
	assert_string_contains(_prompt(), "Reinstall")
	await _press()
	await wait_physics_frames(65)
	assert_false(hand.is_holding(), hand.last_refusal)
	assert_eq(guard.place, ElevatorRearGuard.Place.MOUNTED)
	assert_true(guard.guard.global_transform.is_equal_approx(guard.mount_transform()))
	_assert_visible_guard(number)


func test_reversing_the_quick_locks_brakes_the_moving_guard_in_place() -> void:
	var guard := lane.machine_view(1).rear_guard
	guard.on_component_state(GUARD, ComponentStore.FIELD_CONNECTION, "disconnected")
	await wait_physics_frames(12)
	var travel := guard.slide_m()
	assert_gt(travel, 0.0)
	assert_lt(travel, 0.05)
	guard.on_component_state(GUARD, ComponentStore.FIELD_CONNECTION, "connected")
	assert_almost_eq(guard.slide_m(), travel, 0.00001)
	await wait_physics_frames(2)
	assert_gt(guard.slide_m(), travel, "the sheet has outward momentum while the pull reverses")
	assert_true(await wait_until(func() -> bool: return guard.place == ElevatorRearGuard.Place.MOUNTED, 1.0))
	assert_almost_eq(guard.slide_m(), 0.0, 0.00001)


func test_mounted_sheet_can_be_grabbed_through_the_ej_procedure() -> void:
	await _at_mount(lane.machine_view(1).rear_guard)
	assert_eq(HandGrab.kind_of(action.pick_from_camera()), &"", "normal selection outside EJ")
	await _stop_elevators()
	for number: int in range(1, 5):
		var guard := lane.machine_view(number).rear_guard
		await _at_mount(guard)
		var hit := action.pick_from_camera()
		assert_eq(hit.get("component_id"), ComponentRegistry.mounted_id(GUARD, number))
		assert_eq(HandGrab.kind_of(hit), HandGrab.KIND_WORK)
		assert_string_contains(_prompt(), "Remove")
		await _press()
		await wait_physics_frames(65)
		assert_same(hand.held, guard)
		if hand.held != guard:
			return
		_assert_visible_guard(number)
		player.set_look(0.0, -0.3)
		await wait_physics_frames(5)
		assert_string_contains(_prompt(), "Lay guard")
		await _press()
		assert_false(hand.is_holding(), hand.last_refusal)
		if hand.is_holding():
			return
		assert_eq(guard.place, ElevatorRearGuard.Place.LOOSE)
	for number: int in range(1, 5):
		var repair := lane.interact(ComponentRegistry.mounted_id(ELEVATOR, number), &"clear_obstruction")
		assert_true(repair.validated, repair.reason)
		await _retrieve_and_install(number)


func test_a_wall_stops_the_carried_guard_and_does_not_trap_it() -> void:
	await _stop_elevators()
	var guard := lane.machine_view(4).rear_guard
	await _at_mount(guard)
	await _press()
	await wait_physics_frames(65)
	assert_same(hand.held, guard)
	var building := CenterBuilding.find(get_tree())
	var rear := building.rear_z
	player.global_position = Vector3(guard.mount_aabb().get_center().x, building.mechanic_floor.end.y + 0.02, rear + 0.36)
	player.velocity = Vector3.ZERO
	player.set_look(0.0, -0.25)
	await wait_physics_frames(20)
	assert_gte(guard.world_box().position.z, rear, "the wall stops the full sheet")
	await _press()
	assert_same(hand.held, guard, "no room to put the guard through the wall")
	player.set_look(PI, -0.5)
	await wait_physics_frames(8)
	await _press()
	assert_false(hand.is_holding(), hand.last_refusal)
	assert_eq(guard.place, ElevatorRearGuard.Place.LOOSE)
	assert_true(lane.interact(ComponentRegistry.mounted_id(ELEVATOR, 4), &"clear_obstruction").validated)
	await _retrieve_and_install(4)


func test_guards_from_a_loaded_case_rest_clear_of_each_other_and_the_walls() -> void:
	await _stop_elevators()
	for number: int in range(1, 5):
		var id := ComponentRegistry.mounted_id(GUARD, number)
		var result := lane.interact(id, &"remove")
		assert_true(result.allowed, result.reason)
	assert_true(lane.load_save(JSON.parse_string(JSON.stringify(lane.to_save()))))
	await wait_physics_frames(5)
	for number: int in range(1, 5):
		var guard := lane.machine_view(number).rear_guard
		assert_eq(guard.place, ElevatorRearGuard.Place.LOOSE)
		assert_false(guard._blocked(guard.guard.global_transform, center.get_world_3d().direct_space_state, guard._own_rids()), "lane %d parked clear" % number)
		assert_almost_eq(guard.world_box().position.y, ServiceAisle.prop_aabb(&"mechanic_floor").end.y, 0.01)
	for number: int in range(1, 5):
		var repair := lane.interact(ComponentRegistry.mounted_id(ELEVATOR, number), &"clear_obstruction")
		assert_true(repair.validated, repair.reason)
		await _retrieve_and_install(number)


func test_parked_lid_is_reachable_standing_after_elevator_restart() -> void:
	await _stop_elevators()
	var guard := lane.machine_view(1).rear_guard
	assert_true(lane.interact(GUARD, &"remove").validated)
	await wait_physics_frames(66)
	var states := ComponentStateView.find(get_tree())
	assert_eq(states.state_of(GUARD), ComponentStateView.STATE_REMOVED)
	assert_true(await wait_until(guard.at_rest, 1.5, "sheet lies flat"))
	var middle := guard.world_box().get_center()
	var pin := lane.machine_view(1).stuck_object(ELEVATOR) as Pin
	assert_true(lane.interact(ELEVATOR, &"clear_obstruction").validated)
	# The pin has to come off the shovel as well, or it stops the restart.
	pin.release_at(lane.machine_view(1).deck.spots[2])
	assert_true(lane.request_restart(1))
	lane.advance_clock(8.0)
	assert_false(lane.is_case_open(1))
	assert_eq(guard.world_box().get_center(), middle, "a restart leaves the cover on the floor")
	_assert_visible_guard(1)
	player.global_position = middle + Vector3(0.0, 0.10, -0.82)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(36)
	await _aim(middle)
	var hit := action.pick_from_camera()
	assert_false(player.is_crouched())
	assert_same(HandGrab.carriable_of(hit.get("collider")), guard)
	assert_gt(action.hit_distance(hit), InteractionSystem.HAND_REACH_M)
	assert_eq(center.session.set_level(&"expert"), "")
	assert_eq(InteractionSystem.reach_for(hit), InteractionSystem.HAND_REACH_M)
	assert_eq(center.session.set_level(&"beginner"), "")
	assert_string_contains(_prompt(), "Pick up")
	await _press()
	assert_same(hand.held, guard, "a nearby loose cover should be reachable without a manual crouch")
	if hand.held != guard:
		return
	await _at_mount(guard)
	await _press()
	await wait_physics_frames(66)
	assert_true(guard.core_mounted())
	assert_eq(guard.place, ElevatorRearGuard.Place.MOUNTED)
	assert_eq(states.state_of(GUARD), ComponentStateView.STATE_IN_PLACE)
	assert_eq(lane.verification_status(), &"passed")
	assert_eq(lane.displayed_code(), "")


func test_cover_fits_beside_side_wall_and_can_be_picked_back_up_standing() -> void:
	await _stop_elevators()
	var guard := lane.machine_view(1).rear_guard
	await _at_mount(guard)
	await _press()
	await wait_physics_frames(65)
	assert_same(hand.held, guard)
	var building := CenterBuilding.find(get_tree())
	# The frame extends beyond the inner panel. Nudge away from the wall when
	# only the panel would fit directly ahead of the player's feet.
	player.global_position = Vector3(building.right_x - 0.87, building.mechanic_floor.end.y + 0.02, building.rear_z + 3.0)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(20)
	await _aim(player.global_position + Vector3.FORWARD * 0.95)
	await _press()
	assert_true(await wait_until(guard.at_rest, 1.5, "released sheet settles at the wall"))
	assert_false(hand.is_holding(), hand.last_refusal)
	assert_eq(guard.place, ElevatorRearGuard.Place.LOOSE)
	_assert_visible_guard(1)
	var actual := ComponentRegistry.world_aabb(GUARD)
	assert_lte(actual.end.x, building.right_x, "the full frame stays clear of the side wall")
	assert_almost_eq(actual.position.y, building.mechanic_floor.end.y, 0.01)
	assert_lt(actual.size.y, 0.1, "flat on the floor")
	assert_string_contains(_prompt(), "Pick up")
	await _press()
	assert_same(hand.held, guard, hand.last_refusal)
