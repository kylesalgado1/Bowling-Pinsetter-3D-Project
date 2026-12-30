extends GutTest
## Use the real two-pin obstruction, camera reach and interaction dispatch.
const MAIN := "res://scenes/bowling_center/main.tscn"
const GUIDE := &"shark.pin_guide"
const LINKAGE := &"shark.solenoid_linkage"
var center: BowlingCenter
var lane: LaneController
var hand: HandGrab
var action: InteractionSystem
var player: PlayerController


func before_each() -> void:
	ComponentRegistry.clear()
	center = (load(MAIN) as PackedScene).instantiate()
	add_child_autofree(center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	lane = center.lane.controller
	hand = HandGrab.find(get_tree())
	action = InteractionSystem.find(get_tree())
	player = PlayerController.find(get_tree())


func after_each() -> void:
	Input.action_release(&"interact")
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_assistance_level(&"beginner")
	Config.set_game_mode(Config.MODE_FREE_BOWLING)


func _start(level: StringName, before_trip: bool = false) -> void:
	assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, level, 298, "EL"), "")
	lane.clock_running = false
	if not before_trip:
		lane.advance_clock(5.0)
		assert_eq(lane.displayed_code(), "EL")
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	# Standing beside the distributor. Crouching used to be necessary
	# even with a clear view of both pins at the inlet.
	var top := Vector3(0.15, 2.6, -19.15)
	var ray := PhysicsRayQueryParameters3D.create(top, top + Vector3.DOWN * 4.0, PhysicsLayers.WORLD | PhysicsLayers.TABLE)
	var floor_hit := center.get_world_3d().direct_space_state.intersect_ray(ray)
	player.global_position = (floor_hit.position as Vector3) + Vector3.UP * 0.025
	player.velocity = Vector3.ZERO
	await wait_physics_frames(40)


func _look_at_pin(pin: Pin) -> void:
	var delta := pin.global_transform * (Vector3.UP * Pin.HEIGHT_M * 0.5) - player.eye.global_position
	player.set_look(atan2(-delta.x, -delta.z), atan2(delta.y, Vector2(delta.x, delta.z).length()))
	await wait_physics_frames(4)


func _grab() -> void:
	var key := InputEventAction.new()
	key.action = &"interact"
	key.pressed = true
	Input.parse_input_event(key)
	await wait_process_frames(2)
	key.pressed = false
	Input.parse_input_event(key)
	await wait_physics_frames(3)


func test_el_practice_can_pull_both_pins_while_standing(level: Variant = use_parameters([&"beginner", &"intermediate"])) -> void:
	await _start(level)
	var rig := lane.machine_view(1)
	var hud := UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud
	for remaining: int in [2, 1]:
		var pin := rig.shark.jam_pin(GUIDE)
		assert_not_null(pin)
		if pin == null:
			return
		await _look_at_pin(pin)
		assert_gt(action.hit_distance(action.hovered_hit), InteractionSystem.HAND_REACH_M)
		assert_eq(hud.crosshair_view().state, CrosshairDot.STATE_GRAB, str(hud.crosshair_view()))
		await _grab()
		assert_true(hand.holding_pin(), action.last_blocked_reason)
		if not hand.holding_pin():
			return
		assert_eq(hand.held, pin)
		assert_eq(rig.deck.shark_pins().size(), remaining - 1)
		assert_eq(action.last_blocked_reason, "")
		assert_eq(rig.deck.pins.size(), 22)
		assert_eq(lane.sensor_reading(SharkDrive.SWITCH), "closed" if remaining == 2 else "open")
		player.set_look(PI / 2.0, 0.0)
		await wait_physics_frames(35)
		var grip := pin.global_transform * (Vector3.UP * Pin.HEIGHT_M * 0.5)
		assert_lt(grip.distance_to(player.eye.global_position), 0.65, "the pull reaches the hand even during a turn")
		assert_true(hand.drop(), hand.last_refusal)
	assert_eq(lane.verification_status(), &"pending")
	var to_guide := rig.bounds_of(GUIDE).get_center() - player.eye.global_position
	player.set_look(atan2(-to_guide.x, -to_guide.z), atan2(to_guide.y, Vector2(to_guide.x, to_guide.z).length()))
	await wait_physics_frames(10)
	assert_false("crouch" in str(hud.crosshair_view().prompt).to_lower(), "looking through the cleared guide should not suggest crouching")
	assert_eq(center.controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(lane.machine_state(), &"running")
	assert_eq(lane.verification_status(), &"passed")


func test_practice_guide_hit_can_clear_pin_during_countdown_but_not_from_another_lane() -> void:
	await _start(&"beginner", true)
	var rig := lane.machine_view(1)
	var guide := rig.bounds_of(GUIDE)
	var hit := {"component_id": GUIDE, "position": guide.get_center(), "collider": rig._rig_node(GUIDE)}
	action.activate_by_player(hit)
	assert_true(hand.holding_pin(), action.last_blocked_reason)
	assert_eq(rig.deck.shark_pins().size(), 1)
	assert_eq(lane.sensor_reading(SharkDrive.SWITCH), "closed")
	assert_eq(lane.displayed_code(), "")
	assert_eq(lane.verification_status(), &"none")
	assert_true(lane.machine_view(2).deck.shark_pins().is_empty())


func test_retry_el_rechecks_the_remaining_pin_for_five_seconds(clear_in_motion: Variant = use_parameters([false, true])) -> void:
	await _start(&"beginner")
	var rig := lane.machine_view(1)
	var first := rig.shark.jam_pin(GUIDE)
	await _look_at_pin(first)
	await _grab()
	assert_same(hand.held, first)
	player.set_look(PI / 2.0, 0.0)
	await wait_physics_frames(35)
	assert_true(hand.drop(), hand.last_refusal)
	var remaining := rig.shark.jam_pin(GUIDE)
	assert_not_null(remaining)
	assert_eq(lane.sensor_reading(SharkDrive.SWITCH), "closed")
	assert_eq(center.controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(lane.machine_state(), &"running")
	assert_eq(lane.displayed_code(), "")
	assert_eq(lane.verification_status(), &"pending")
	assert_true(rig.elevator.is_turning())
	assert_same(rig.shark.jam_pin(GUIDE), remaining)
	assert_eq(rig.deck.shark_pins().size(), 1)
	lane.advance_clock(4.999)
	assert_eq(lane.displayed_code(), "")
	assert_eq(lane.sim.monitors.elapsed_ms("EL"), 4999)
	if clear_in_motion:
		await _look_at_pin(remaining)
		await _grab()
		assert_same(hand.held, remaining, action.last_blocked_reason)
		assert_eq(lane.sensor_reading(SharkDrive.SWITCH), "open")
		assert_eq(lane.verification_status(), &"passed")
		lane.advance_clock(5.0)
		assert_eq(lane.machine_state(), &"running")
		assert_eq(lane.displayed_code(), "")
	else:
		lane.advance_clock(0.001)
		assert_eq(lane.machine_state(), &"stopped_fault")
		assert_eq(lane.displayed_code(), "EL")
		assert_false(rig.elevator.is_turning())
		assert_same(rig.shark.jam_pin(GUIDE), remaining)


func test_a_rapid_turn_and_release_cannot_pull_a_pin_through_a_wide_guard() -> void:
	await _start(&"beginner")
	var pin := lane.machine_view(1).shark.jam_pin(GUIDE)
	await _look_at_pin(pin)
	await _grab()
	assert_eq(hand.held, pin)
	await wait_physics_frames(60)
	# Isolate the guard from the rest of the machine.
	player.global_position = Vector3(0.0, 0.02, -10.0)
	player.set_look(0.0, 0.0)
	await wait_physics_frames(12)
	var guard := StaticBody3D.new()
	guard.collision_layer = PhysicsLayers.PIN_CONTACT
	guard.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(2.0, 1.0, 0.01)
	shape.shape = box
	guard.add_child(shape)
	center.add_child(guard)
	guard.global_position = player.eye.global_position + Vector3.FORWARD * 0.25
	var middle := Vector3.UP * Pin.HEIGHT_M * 0.5
	assert_lt((pin.global_transform * middle).z, guard.global_position.z)
	player.set_look(PI, 0.0)
	await wait_physics_frames(30)
	assert_lt((pin.global_transform * middle).z, guard.global_position.z)
	# Back away in short steps. Falling behind the grip must not be
	# mistaken for a player teleport, even with a long stretch.
	for _step: int in 18:
		player.global_position += Vector3.BACK * 0.045
		await wait_physics_frames(1)
	assert_gt(player.eye.global_position.z - guard.global_position.z, 1.0)
	assert_lt((pin.global_transform * middle).z, guard.global_position.z)
	assert_true(hand.drop(), hand.last_refusal)
	assert_lt((pin.global_transform * middle).z, guard.global_position.z, "release stays on the original side of the guard")


func test_practice_menu_reach_applies_to_the_correct_linkage_and_stays_local() -> void:
	assert_eq(center.session.start(Config.MODE_SANDBOX, &"intermediate", 381), "")
	lane.clock_running = false
	assert_true(lane.second_pair.inject_incident(1, "EL", "shark_jam", 1))
	lane.advance_clock(5.0)
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	var id := ComponentRegistry.mounted_id(LINKAGE, 4)
	var pin := lane.machine_view(4).shark.jam_pin(LINKAGE)
	assert_not_null(pin)
	if pin == null:
		return
	assert_true(action.select(id))
	assert_eq(action.perform_by_player(&"clear_obstruction").reason_id, InteractionSystem.OUT_OF_REACH)
	player.global_position = pin.global_position + Vector3(0.0, 0.0, 0.6)
	var result := action.perform_by_player(&"clear_obstruction")
	assert_true(result.allowed, result.reason)
	assert_eq(hand.held, pin)
	assert_eq(lane.machine_view(4).deck.shark_pins().size(), 1)
	assert_eq(lane.machine(1).removed_shark_slot, 0)


func test_expert_still_needs_to_move_closer_and_stop_the_lane() -> void:
	await _start(&"expert")
	var pin := lane.machine_view(1).shark.jam_pin(GUIDE)
	await _look_at_pin(pin)
	await _grab()
	assert_false(hand.is_holding())
	assert_string_contains(action.last_blocked_reason, "out of reach")
	assert_eq(lane.machine_view(1).deck.shark_pins().size(), 2)


func test_leading_pin_slides_out_before_the_following_pin_settles() -> void:
	await _start(&"beginner")
	var rig := lane.machine_view(1)
	var bottom := rig.deck.shark_pins()[0]
	var top := rig.shark.jam_pin(GUIDE)
	await _look_at_pin(bottom)
	var old_top := top.global_position
	var old_bottom := bottom.global_position
	var mid := Vector3.UP * Pin.HEIGHT_M * 0.5
	var seat := bottom.global_transform * mid
	var above := top.global_transform * mid
	assert_true(action.select(GUIDE))
	var pull := action.perform_by_player(&"clear_obstruction", bottom)
	assert_true(pull.allowed, pull.reason)
	assert_eq(hand.held, bottom)
	assert_eq(top.global_position, old_top, "the upper pin has support at the instant of pickup")
	var motion := 0.0
	var previous := old_bottom
	var nearest := INF
	for _tick: int in 65:
		await wait_physics_frames(1)
		motion = maxf(motion, previous.distance_to(bottom.global_position))
		previous = bottom.global_position
		var gap := (bottom.global_transform * mid).distance_to(top.global_transform * mid)
		nearest = minf(nearest, gap)
	assert_lt(motion, 0.10, "pickup should not snap a pin to the camera")
	assert_gt(nearest, 0.105, "the two bodies cannot occupy the same space")
	assert_lt((top.global_transform * mid).y, above.y - 0.04)
	assert_almost_eq((top.global_transform * mid).y, seat.y, 0.04)
	assert_lt((bottom.global_transform * mid).distance_to(player.eye.global_position), 0.65)
	assert_eq(lane.sensor_reading(SharkDrive.SWITCH), "closed")
