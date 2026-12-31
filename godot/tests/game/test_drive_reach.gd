extends GutTest
## Walk to the motors in the level and use the real camera + E. The
## table belt is a submesh of table.motor, the other two have their own IDs.
const STATIONS: Array[StringName] = [&"table.motor", &"table.motor_brake", &"table.motor_terminal_block",
	&"sweep.motor", &"sweep.motor_brake", &"sweep.drive_belt",
	&"distributor.motor", &"distributor.motor_belt"]
const FieldStation := preload("res://scripts/interaction/field_station.gd")
var player: PlayerController
var interaction: InteractionSystem
var hall: BowlingCenter
var unreached: Array[StringName] = []
var before: Array


func before_each() -> void:
	before = [Config.game_mode, Config.assistance_level, Config.rng_seed]
	ComponentRegistry.clear()
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 8100), "")
	player = hall.services.player
	interaction = hall.services.interaction
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	for lane: int in range(1, 5):
		assert_eq(hall.controls.operate(ComponentRegistry.mounted_id(OperatorControls.STOP_RUN, lane)), "")
	for gap: int in [1, 3]:
		assert_eq(hall.controls.operate(ComponentRegistry.mounted_id(OperatorControls.MAIN_POWER, gap)), "")


func after_each() -> void:
	for action: StringName in [&"move_forward", &"jump", &"interact", Config.TOGGLE_SIDEWAYS, &"crouch"]:
		Input.action_release(action)
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(before[0])
	Config.set_assistance_level(before[1])
	Config.rng_seed = before[2]


func _walk(x: float, z: float) -> void:
	Input.action_press(&"move_forward")
	for i: int in 340:
		var offset := Vector2(x - player.global_position.x, z - player.global_position.z)
		if offset.length() < 0.06:
			break
		player.set_look(atan2(-offset.x, -offset.y), 0.0)
		await wait_physics_frames(1)
	Input.action_release(&"move_forward")
	await wait_physics_frames(22)
	assert_lt(Vector2(player.global_position.x - x, player.global_position.z - z).length(), 0.32, "Step onto the access surface")


func _tap(action: StringName) -> void:
	Input.action_press(action)
	await wait_physics_frames(2)
	Input.action_release(action)
	await wait_physics_frames(2)


func _press(action: StringName) -> void:
	for pressed: bool in [true, false]:
		var event := InputEventAction.new()
		event.action = action
		event.pressed = pressed
		Input.parse_input_event(event)
		await wait_process_frames(2)


func _service_sweep() -> void:
	var menu := (UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud).action_menu
	await _press(&"action_menu")
	assert_true(menu.service_button.is_visible_in_tree())
	menu.service_button.pressed.emit()
	await wait_process_frames(2)
	var field := menu.field
	var motor := hall.lane.controller.machine_view(3).driver.sweep_condition
	assert_same(field.station.motor, motor)
	for key: String in ["Exercise", "break_belt", "Drive", "remove_belt", "new_belt",
			"raise_tension", "raise_tension", "tighten_mount"]:
		var button := field.find_child(key, true, false) as Button
		if button == null or not button.is_visible_in_tree():
			fail_test("Drive control unavailable: " + key)
			break
		button.pressed.emit()
		await wait_process_frames(2)
		if key == "break_belt":
			assert_true(motor.belt_broken)
		elif key == "remove_belt":
			assert_true(motor.belt_removed)
		elif key == "new_belt":
			assert_true(motor.uncoupled(), "the new belt needs tension")
	assert_eq(motor.tension, 2)
	assert_false(motor.mount_loose)
	assert_false(motor.uncoupled())
	menu.close()


func _check(number: int) -> void:
	var eye := player.eye.global_position
	for base: StringName in unreached.duplicate():
		var id := ComponentRegistry.mounted_id(base, number)
		if not interaction.reach_refusal(id).is_empty():
			continue
		var target := MechanicAim.aim_point(interaction, eye, id, InteractionSystem.HAND_REACH_M)
		if not target.is_finite():
			continue
		var direction := target - eye
		player.set_look(atan2(-direction.x, -direction.z), atan2(direction.y, Vector2(direction.x, direction.z).length()))
		await wait_physics_frames(3)
		var hit := interaction.pick_from_camera()
		if hit.get("component_id") != id or interaction.hit_distance(hit) > InteractionSystem.HAND_REACH_M:
			continue
		interaction.select(&"")
		await _press(&"interact")
		assert_eq(interaction.selected_id, id)
		assert_eq(interaction.reach_refusal(id), "")
		var station := FieldStation.new(interaction, id)
		assert_eq(station.number, number)
		assert_eq(station.id, StringName(String(base).get_slice(".", 0) + ".motor"))
		assert_eq(station.isolation(), "")
		assert_not_null(station.motor)
		if base == &"sweep.motor" and number == 3:
			await _service_sweep()
		gut.p("%s reached from %s at %.3f m" % [id, eye, interaction.hit_distance(hit)])
		unreached.erase(base)


func test_drive_reach(number: Variant = use_parameters([1, 2, 3, 4])) -> void:
	unreached = STATIONS.duplicate()
	var aisle := CenterBuilding.find(get_tree()).aisle
	if number == 1:
		var x := aisle.inner_x - PlayerController.CAPSULE_RADIUS - 0.05
		player.global_position = Vector3(x, aisle.floor_top_y + 0.05, -17.50)
		player.velocity = Vector3.ZERO
		await wait_physics_frames(25)
		for z: float in [-17.8, -18.2, -18.85]:
			await _walk(x, z)
			await _check(number)
	else:
		var ladder := RearLadder.for_gap(get_tree(), 1 if number == 2 else 3)
		player.global_position = ladder.foot_approach() + Vector3.UP * 0.05
		player.velocity = Vector3.ZERO
		await wait_physics_frames(25)
		player.set_look(PI, 0.0)
		await wait_physics_frames(3)
		await _tap(&"jump")
		assert_true(player.is_climbing())
		await wait_physics_frames(220)
		assert_almost_eq(player.global_position.y, ladder.platform_top_y(), 0.025)
		await _tap(Config.TOGGLE_SIDEWAYS)
		assert_true(player.is_sideways())
		if number == 3:
			# No walkway in the division. From ladder 03, use the front
			# catwalk for the distributor. Return to the landing and climb
			# the frame for the two motors behind it.
			var deck := aisle.catwalk
			var x := MachinePairAssembly.center(2)
			await _walk(ladder.center_x(), deck.ladder_z)
			await _walk(x - 0.59, deck.ladder_z)
			Input.action_press(&"crouch")
			await wait_physics_frames(40)
			await _check(number)
			Input.action_release(&"crouch")
			await wait_physics_frames(40)
			await _walk(ladder.center_x(), deck.ladder_z)
			await _walk(ladder.center_x(), ladder.top_center().z)
			player.set_look(PI / 2.0 + 0.4, 0.0)
			await wait_physics_frames(2)
			await _tap(&"jump")
			await wait_physics_frames(120)
			var frame := ComponentRegistry.world_aabb(&"pinsetter.assembly@3")
			await _walk(frame.end.x - 0.04, frame.position.z + 0.25)
			await _walk(x + 0.15, -19.15)
			Input.action_press(&"crouch")
			await wait_physics_frames(40)
			await _walk(x - 0.30, -19.22)
			await _check(number)
		else:
			await _walk(ladder.center_x(), -18.85)
			await _check(number)
			await _walk(ladder.center_x(), -18.20)
			Input.action_press(&"crouch")
			await wait_physics_frames(40)
			await _check(number)
	assert_true(unreached.is_empty(), "Lane %d did not reach %s" % [number, unreached])
