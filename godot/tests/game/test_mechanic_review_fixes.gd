extends GutTest
## Regression tests for the review of the mechanic's body and hands (one test per finding, each
## failing on the code before its fix). Real input where the finding is about input: key and mouse
## events through Input.parse_input_event, actions through InputEventAction. Positions are only set
## to put the player at a step's start.

const MAIN: String = "res://scenes/bowling_center/main.tscn"
const MAX_S: float = 40.0
const SHAFT: StringName = &"table.swing_shaft"
const TABLE: StringName = &"table.assembly"
const METER: StringName = &"tool_multimeter"
const SAVE_SLOT: int = 7
## A standing spot inside the stopped machine, on the distributor (feet found below it).
const INSIDE_SPOT: Vector3 = Vector3(0.15, 1.0, -19.15)

var center: BowlingCenter = null


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	TestPhysicsWorld.load_tables(center.lane)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()


func after_each() -> void:
	for action: StringName in [&"interact", &"toss", &"crouch", &"move_forward", &"spin_right"]:
		Input.action_release(action)
	_key(KEY_C, false)
	_key(KEY_Z, false)
	UiRoot.find(get_tree()).close_all()
	center = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()


# --- 12: crouch is C, role-gated; Ctrl is not bound -------------------------------------------

func test_crouch_is_the_c_key_for_the_mechanic_and_spin_for_the_bowler() -> void:
	var keys: Array[Key] = []
	for event: InputEvent in InputMap.action_get_events(&"crouch"):
		if event is InputEventKey:
			keys.append((event as InputEventKey).physical_keycode)
	assert_has(keys, KEY_C, "crouch is on C")
	assert_does_not_have(keys, KEY_CTRL, "Ctrl is not bound (macOS uses Ctrl+arrows and Ctrl+Space)")
	var player: PlayerController = _player()
	var bowler: Bowler = center.lane.bowler
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	var spin: float = bowler.spin
	_key(KEY_C, true)
	await wait_physics_frames(30)
	assert_true(player.is_crouched(), "C crouches the mechanic")
	assert_eq(bowler.spin, spin, "the bowler's spin does not read C in the mechanic role")
	_key(KEY_C, false)
	await wait_physics_frames(40)
	assert_false(player.is_crouched())
	player.global_position = player.bowler_spot()
	await wait_physics_frames(5)
	assert_eq(player.set_role(PlayerController.ROLE_BOWLER), "")
	_key(KEY_C, true)
	await wait_physics_frames(30)
	assert_false(player.is_crouched(), "the bowler does not crouch")
	assert_gt(bowler.spin, spin, "C is the bowler's spin_right")
	_key(KEY_C, false)


func test_c_taps_cycle_crouch_crawl_stand_without_a_second_key() -> void:
	var player: PlayerController = _player()
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	await wait_physics_frames(10)
	_key(KEY_C, true)
	await wait_physics_frames(5)
	_key(KEY_C, false)
	await wait_physics_frames(50)
	assert_true(player.is_crouched() and not player.is_prone(), "a tap keeps the mechanic crouched")
	_key(KEY_Z, true)
	await wait_physics_frames(2)
	_key(KEY_Z, false)
	assert_false(player.is_prone(), "Z no longer changes mechanic posture")
	var menu: MainMenu = UiRoot.find(get_tree()).panel("main_menu") as MainMenu
	menu.open()
	_key(KEY_C, true)
	await wait_physics_frames(4)
	_key(KEY_C, false)
	await wait_physics_frames(4)
	menu.close()
	await wait_physics_frames(3)
	assert_true(player.is_crouched() and not player.is_prone(), "typing in the UI does not change posture")
	_key(KEY_C, true)
	await wait_physics_frames(40)
	assert_true(player.is_prone(), "one more press enters crawl only once")
	_key(KEY_C, false)
	await wait_physics_frames(4)
	assert_true(player.is_prone(), "releasing the key keeps the mechanic crawling")
	_key(KEY_C, true)
	await wait_physics_frames(3)
	_key(KEY_C, false)
	await wait_physics_frames(40)
	assert_false(player.is_crouched(), "a third press stands up in open space")


# --- 3: the action menu does not stand a crouched mechanic up ---------------------------------

func test_the_action_menu_keeps_a_crouched_mechanic_crouched() -> void:
	var lane: LaneController = center.lane.controller
	var interaction: InteractionSystem = _interaction()
	assert_true(lane.inject_incident("J1", "ts1_adjust", 0))
	center.controls.operate(OperatorControls.MECHANIC_STOP)
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	await _crouch_at_table_side(ComponentRegistry.world_aabb(&"table.ts1_mechanism").get_center())
	var aim: Vector3 = MechanicAim.aim_point(interaction, _player().eye.global_position, &"table.ts1_mechanism")
	assert_ne(aim, Vector3.INF, "the mechanism can be put under the dot from the table side")
	await _look_at(aim)
	await _press(&"interact")
	assert_eq(interaction.selected_id, &"table.ts1_mechanism", "selected with E")
	await _press(&"action_menu")
	var menu: ActionMenu = _menu()
	assert_true(menu.visible, "the action menu is open")
	await wait_physics_frames(40)
	assert_true(_player().is_crouched(), "still crouched while the menu has the input")
	assert_almost_eq(_player().eye_height(), PlayerController.CROUCH_EYE_HEIGHT, 0.02, "the eye stays low")
	menu.button_for(&"inspect").pressed.emit()
	assert_ne(interaction.last_result.reason_id, InteractionSystem.OUT_OF_REACH, interaction.last_result.reason)
	assert_true(interaction.last_result.allowed, interaction.last_result.reason)


# --- 10: a click that is not aiming (mouse not captured) never tosses -------------------------

func test_a_click_with_a_free_mouse_does_not_toss_the_held_item() -> void:
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	await _pick_up_meter()
	assert_ne(Input.mouse_mode, Input.MOUSE_MODE_CAPTURED, "test start: the mouse is free")
	_click(true)
	await wait_process_frames(2)
	_click(false)
	await wait_process_frames(2)
	assert_true(_hand().is_holding(), "the click captures the mouse; it does not toss")
	# The controller's trigger tosses (a tool is put down on the bench under the dot).
	await _look_at(ServiceAisle.prop_aabb(METER).get_center())
	var trigger: InputEventJoypadMotion = InputEventJoypadMotion.new()
	trigger.axis = JOY_AXIS_TRIGGER_RIGHT
	trigger.axis_value = 1.0
	Input.parse_input_event(trigger)
	await wait_process_frames(2)
	trigger = InputEventJoypadMotion.new()
	trigger.axis = JOY_AXIS_TRIGGER_RIGHT
	trigger.axis_value = 0.0
	Input.parse_input_event(trigger)
	await wait_process_frames(2)
	assert_false(_hand().is_holding(), "the trigger lets go")


# --- 8: a freed hovered item --------------------------------------------------------------------

func test_a_freed_hovered_item_never_reaches_the_hud() -> void:
	var interaction: InteractionSystem = _interaction()
	var hud: MechanicHud = _hud()
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	var walkway: AABB = ComponentRegistry.world_aabb(&"lane.mechanic_walkway")
	var spot: Vector3 = Vector3(-0.8, walkway.end.y, walkway.get_center().z)
	var debris: RigidBody3D = StuckObject.build_debris("broken_part")
	center.lane.add_child(debris)
	debris.freeze = true
	debris.global_position = spot + Vector3(0.0, 0.05, -0.5)
	await _stand_at(spot + Vector3(0.0, 0.0, 0.1))
	await _look_at(debris.global_position)
	await wait_physics_frames(2)
	assert_eq(interaction.hovered_hit.get("collider"), debris, "the loose part is under the dot")
	debris.free()
	assert_true(interaction.hovered_hit.is_empty(), "the hovered hit is cleared when its item is freed")
	assert_eq(HandGrab.kind_of({"collider": null}), &"")
	var view: Dictionary = hud.crosshair_view()
	assert_eq(view["state"], CrosshairDot.STATE_IDLE)
	hud.refresh_crosshair()


# --- 7: bare hands after the hand lets go on a role switch or a lane reset ----------------------

func test_the_tool_is_cleared_when_the_hand_lets_go_on_role_switch_and_reset() -> void:
	var interaction: InteractionSystem = _interaction()
	var meter: Node3D = ComponentRegistry.prop_node(METER)
	var origin: Vector3 = meter.global_position
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	await _pick_up_meter()
	assert_eq(interaction.current_tool, &"ohmmeter")
	_player().global_position = _player().bowler_spot()
	await wait_physics_frames(5)
	assert_eq(_player().set_role(PlayerController.ROLE_BOWLER), "")
	await wait_physics_frames(2)
	assert_false(_hand().is_holding())
	assert_eq(interaction.current_tool, InteractionSystem.NO_TOOL, "role switch: bare hands")
	assert_almost_eq(meter.global_position.distance_to(origin), 0.0, 0.01, "the meter is back on the bench")
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	await _pick_up_meter()
	center.lane.controller.start_lane(11, Config.MODE_FREE_BOWLING)
	await wait_physics_frames(2)
	assert_false(_hand().is_holding())
	assert_eq(interaction.current_tool, InteractionSystem.NO_TOOL, "lane reset: bare hands")


# --- 4: put down only off the machine; home to the ORIGINAL spot on a reset or a load -----------

func test_a_tool_is_put_down_only_off_the_machine_and_goes_home_on_reset() -> void:
	var interaction: InteractionSystem = _interaction()
	var meter: Node3D = ComponentRegistry.prop_node(METER)
	var origin: Transform3D = meter.global_transform
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	await _pick_up_meter()
	# Put down further along the bench, then picked up from there.
	var bench: AABB = ServiceAisle.prop_aabb(&"workbench")
	var elsewhere: Vector3 = Vector3(origin.origin.x + 0.2, bench.end.y, origin.origin.z + 0.25)
	await _look_at(elsewhere)
	await _press(&"interact")
	assert_false(_hand().is_holding(), "put down on the bench: %s" % _hand().last_refusal)
	var moved: Vector3 = meter.global_position
	assert_gt(moved.distance_to(origin.origin), 0.1, "it lies elsewhere on the bench")
	assert_almost_eq(ServiceAisle.prop_aabb(METER).position.y, bench.end.y, 0.01, "on the bench top")
	await _look_at(moved)
	await _press(&"interact")
	assert_true(_hand().is_holding(), "picked up again from the new spot")
	# Inside the machine (on the distributor, nothing under the dot): the surface below the hand is
	# the machine, so it is refused and stays in the hand.
	await _stand_at(INSIDE_SPOT)
	_player().set_look(0.0, 1.45)
	await wait_physics_frames(3)
	assert_false(InteractionSystem.selects_while_holding(interaction.hovered_hit), "nothing to select above (%s)" % interaction.hovered_hit.get("component_id", &""))
	await _press(&"interact")
	assert_true(_hand().is_holding(), "not put down on the machine")
	assert_string_contains(_hand().last_refusal, "machine")
	assert_string_contains(interaction.last_blocked_reason, "machine")
	assert_eq(HandGrab.put_down_refusal({"collider": ComponentRegistry.node_of(&"table.swing_shaft").find_children("*", "CollisionObject3D", true, false)[0]}), HandGrab.NOT_ON_THE_MACHINE, "a table part is the machine")
	# The neighbouring lanes' machines are machines; the building's floors are floors.
	var scenery: Node = get_tree().get_first_node_in_group(CenterBuilding.SCENERY_GROUP)
	assert_eq(HandGrab.put_down_refusal({"collider": scenery.find_children("*", "CollisionObject3D", true, false)[0]}), HandGrab.NOT_ON_THE_MACHINE, "the next lane's scenery")
	# On the rear ladder's platform (a floor, not the machine): put down.
	var ladder: RearLadder = get_tree().get_first_node_in_group(RearLadder.GROUP) as RearLadder
	await _stand_at(ladder.top_center() + Vector3.UP * 0.3)
	# The paired landing is 0.268 m wide. Reach along its centreline,
	# crouching so the tread itself is within arm's reach.
	_key(KEY_C, true)
	await wait_physics_frames(35)
	await _look_at(ladder.top_center() + Vector3.BACK * 0.42)
	var passage := ServiceAisle.ensure(center).catwalk.passage_for_gap(ladder.gap)
	assert_eq(interaction.hovered_hit.get("collider"), passage, "aimed at the actual tread")
	assert_lte(interaction.hit_distance(interaction.hovered_hit), InteractionSystem.HAND_REACH_M)
	await _press(&"interact")
	_key(KEY_C, false)
	assert_false(_hand().is_holding(), "put down on the ladder's platform: %s" % _hand().last_refusal)
	assert_almost_eq(ServiceAisle.prop_aabb(METER).position.y, ladder.platform_top_y(), 0.02, "on the platform")
	# A lane reset sends it home: the bench spot it started on, not where it was last picked up.
	center.lane.controller.start_lane(12, Config.MODE_FREE_BOWLING)
	await wait_physics_frames(2)
	assert_false(_hand().is_holding())
	assert_almost_eq(meter.global_position.distance_to(origin.origin), 0.0, 0.005, "back on its original bench spot")


# --- 2: E with a tool in the hand selects a part and keeps the tool -----------------------------

func test_e_with_a_tool_in_hand_selects_a_part_and_keeps_the_tool() -> void:
	var interaction: InteractionSystem = _interaction()
	var hud: MechanicHud = _hud()
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	await _pick_up_meter()
	var switch_box: AABB = ComponentRegistry.world_aabb(OperatorControls.MECHANIC_STOP)
	var walkway: AABB = ComponentRegistry.world_aabb(&"lane.mechanic_walkway")
	await _stand_at(Vector3(switch_box.get_center().x, walkway.end.y, switch_box.get_center().z - 0.55))
	await _look_at(switch_box.get_center())
	assert_eq(interaction.hovered_hit.get("component_id", &""), OperatorControls.MECHANIC_STOP)
	await wait_process_frames(2)
	assert_string_contains(hud.prompt_label.text, "Select", "the prompt offers the selection")
	assert_false(hud.prompt_label.text.begins_with("[E] Put down"))
	await _press(&"interact")
	assert_eq(interaction.selected_id, OperatorControls.MECHANIC_STOP, "E selected the switch")
	assert_true(_hand().is_holding(), "the tool stays in the hand")
	assert_eq(interaction.current_tool, &"ohmmeter")
	# Aimed at the walkway floor: E puts it down.
	await _look_at(Vector3(switch_box.get_center().x, walkway.end.y, switch_box.get_center().z - 0.9))
	await wait_process_frames(2)
	assert_string_contains(hud.prompt_label.text, "Put down")
	await _press(&"interact")
	assert_false(_hand().is_holding(), "put down on the walkway: %s" % _hand().last_refusal)
	assert_eq(interaction.current_tool, InteractionSystem.NO_TOOL)


# --- 11: loose debris does not survive a lane reset or a load -----------------------------------

func test_loose_debris_is_freed_on_lane_reset_and_on_load() -> void:
	var saves: SaveService = SaveService.find(get_tree())
	assert_not_null(saves)
	saves.save_dir = "user://test_debris_%d" % OS.get_process_id()
	assert_eq(saves.save_slot(SAVE_SLOT), "")
	var first: RigidBody3D = _drop_debris()
	center.lane.controller.start_lane(21, Config.MODE_FREE_BOWLING)
	await wait_physics_frames(2)
	assert_false(is_instance_valid(first), "a lane reset clears loose debris")
	var second: RigidBody3D = _drop_debris()
	assert_eq(saves.load_slot(SAVE_SLOT), "")
	await wait_physics_frames(2)
	assert_false(is_instance_valid(second), "a load clears loose debris")
	DirAccess.remove_absolute(saves.slot_path(SAVE_SLOT))
	DirAccess.remove_absolute(saves.save_dir)


# --- 13: clearing from the action menu leaves what a grab leaves --------------------------------

func test_clear_obstruction_from_the_menu_puts_the_object_in_the_hand_like_a_grab() -> void:
	var lane: LaneController = center.lane.controller
	var view: PinsetterView = center.lane.view
	var interaction: InteractionSystem = _interaction()
	assert_true(lane.inject_incident("J1", "foreign_object", 0))
	await wait_physics_frames(3)
	var stuck: Node3D = view.stuck_object(SHAFT)
	assert_not_null(stuck)
	center.controls.operate(OperatorControls.MECHANIC_STOP)
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	# Crouched on the ramp level with the swing shaft: E on the shaft itself selects it.
	var aisle: ServiceAisle = get_tree().get_first_node_in_group(ServiceAisle.GROUP) as ServiceAisle
	var side: Vector3 = aisle.table_side_spot()
	await _stand_at(Vector3(side.x, side.y, side.z - 0.15))
	_key(KEY_C, true)
	await wait_physics_frames(120)
	assert_true(await _select_with_e(SHAFT), "the swing shaft selected with E")
	await _press(&"action_menu")
	assert_true(_menu().visible)
	_menu().button_for(&"clear_obstruction").pressed.emit()
	assert_true(interaction.last_result.allowed and interaction.last_result.validated, interaction.last_result.reason)
	assert_null(view.stuck_object(SHAFT))
	assert_true(_hand().is_holding(), "the cleared object is in the hand, as after a grab")
	assert_eq(_hand().held_kind, HandGrab.KIND_LOOSE)
	assert_false(_hand().held is Pin)


## The menu's clear is reach-checked against the object itself, as the grab is: J2's wedged pin
## sits at the table's far side, so from the aisle beside the distributor the table assembly is
## selected (E on a table part, E again) and its bounds are near, but the pin is beyond arm's reach.
func test_a_menu_clear_is_reach_checked_against_the_stuck_object() -> void:
	var lane: LaneController = center.lane.controller
	var view: PinsetterView = center.lane.view
	var interaction: InteractionSystem = _interaction()
	assert_true(lane.inject_incident("J2", "wedged_object", 0))
	assert_true(await wait_until(func() -> bool: return view.jam_phase == PinsetterView.JAM_HELD, 8.0, "jam formed"))
	center.controls.operate(OperatorControls.MECHANIC_STOP)
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	var aisle: ServiceAisle = get_tree().get_first_node_in_group(ServiceAisle.GROUP) as ServiceAisle
	var z: float = -17.6
	await _stand_at(Vector3(aisle.inner_x - PlayerController.CAPSULE_RADIUS - 0.05, aisle.floor_height_at(z), z))
	var part: StringName = &""
	for key: Variant in Config.core_data().components:
		var entry: Dictionary = Config.core_data().components[key]
		var id: StringName = StringName(str(key))
		if str(entry.get("parent_id", "")) == String(TABLE) and not ComponentRegistry.meshes_of(id).is_empty():
			if MechanicAim.pick_distance(interaction, _player().eye.global_position, id) <= InteractionSystem.HAND_REACH_M:
				part = id
				break
	assert_ne(part, &"", "a table part is in reach from the aisle")
	assert_true(await _select_with_e(part), "%s selected with E" % part)
	await _press(&"interact")
	assert_eq(interaction.selected_id, TABLE, "E again: the table assembly")
	var stuck: Node3D = view.stuck_object(TABLE)
	var box: AABB = stuck.global_transform * StuckObject.local_bounds(stuck)
	var eye: Vector3 = _player().eye.global_position
	assert_gt(eye.distance_to(eye.clamp(box.position, box.end)), InteractionSystem.HAND_REACH_M, "the wedged pin is beyond arm's reach here")
	await _press(&"action_menu")
	_menu().button_for(&"clear_obstruction").pressed.emit()
	assert_eq(interaction.last_result.reason_id, InteractionSystem.OUT_OF_REACH, interaction.last_result.reason)
	assert_eq(view.stuck_object(TABLE), stuck, "the pin stays wedged")
	assert_false(_hand().is_holding())


# --- 5: a ball put down behind the pit stays out of the machine --------------------------------

func test_a_ball_put_down_behind_the_pit_is_not_carried_through_the_machine() -> void:
	var ball_return: BallReturn = center.lane.ball_return
	var ball: BowlingBall = center.lane.ball
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	var walkway: AABB = ComponentRegistry.world_aabb(&"lane.mechanic_walkway")
	var spot: Vector3 = Vector3(-0.4, walkway.end.y, walkway.get_center().z)
	# Test start: the ball lies on the walkway behind the machine.
	ball_return.take()
	ball.global_position = spot + Vector3(0.0, BowlingBall.RADIUS_M + 0.02, 0.2)
	ball.freeze = false
	await _stand_at(spot + Vector3(0.0, 0.0, -0.25))
	_key(KEY_C, true)
	await wait_physics_frames(50)
	await _look_at(ball.global_position)
	await _press(&"interact")
	assert_true(_hand().is_holding(), _interaction().last_blocked_reason)
	_key(KEY_C, false)
	await _look_at(spot + Vector3(0.0, 0.0, 0.25))
	# A released object keeps its velocity (docs/RIGID_MACHINE.md). Put the ball down once the mechanic
	# has stood up and it hangs still in the hand. Before that it is thrown toward the rear aisle.
	assert_true(await wait_until(func() -> bool: return not _player().is_crouched() and ball.linear_velocity.length() < BallReturn.AT_REST_SPEED_M_S, 3.0, "still in the hand"), "the ball hangs still in the hand")
	await _press(&"interact")
	assert_false(_hand().is_holding(), "put down on the walkway")
	var travelled: bool = false
	for i: int in 600:
		await wait_physics_frames(1)
		travelled = travelled or ball_return.is_travelling()
	assert_false(travelled, "the ball return never carried it (it is not in the pit)")
	assert_false(ball_return.on_rack, "it stays where the mechanic put it")
	assert_lt(ball.global_position.distance_to(spot), 1.0, "still on the walkway (at %s)" % ball.global_position)
	assert_lt(ball.global_position.z, ComponentRegistry.world_aabb(&"lane.pit").position.z, "behind the pit")
	# Back to bowling: the bowler fetches it.
	_player().global_position = _player().bowler_spot()
	await wait_physics_frames(5)
	assert_eq(_player().set_role(PlayerController.ROLE_BOWLER), "")
	assert_true(await wait_until(func() -> bool: return ball_return.on_rack, 3.0, "rack"), "on the rack for the bowler")


# --- 9: the HUD says when the machine waits for pins it does not have ---------------------------

func test_the_hud_says_the_machine_is_short_of_pins() -> void:
	var deck: PinDeck = center.lane.deck
	var hud: MechanicHud = _hud()
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	# Test start: 13 pins were taken out onto the mechanic floor (every holder's and both spares, and
	# the head pin), so the machine keeps 9 for a rack of 10.
	var floor_box: AABB = ServiceAisle.prop_aabb(&"mechanic_floor")
	var out: int = 0
	for pin: Pin in deck.pins:
		if pin.state == Pin.State.HOLDER or pin.state == Pin.State.DISTRIBUTOR or (pin.state == Pin.State.DECK and pin.spot == 1):
			pin.release_at(Transform3D(Basis(Vector3.RIGHT, PI / 2.0), Vector3(-2.2 + 0.12 * float(out), floor_box.end.y + 0.15, floor_box.position.z + 0.3)))
			out += 1
	assert_eq(out, 13)
	await wait_physics_frames(10)
	center.lane.cycle.run_cycle(1023)
	# (Dynamic calls: the API this finding adds.)
	var cycle: PinsetterCycle = center.lane.cycle
	assert_true(await wait_until(func() -> bool: return bool(cycle.call(&"waiting_for_pins")) and int(deck.call(&"pins_short")) > 0, 30.0, "short"), "the cycle waits for pins it cannot get")
	assert_eq(int(deck.call(&"pins_short")), 1, "one pin short of a rack")
	await wait_process_frames(3)
	var label: Label = hud.get(&"pins_hint_label") as Label
	assert_not_null(label, "the HUD has a pins hint")
	if label != null:
		assert_true(label.visible, "the hint shows")
		assert_string_contains(label.text, "short of pins (1 missing)")
	# The absent tenth pin stops this cycle. A retry gives the same empty
	# holder another 40 seconds.
	var controller := center.lane.controller
	assert_true(await wait_until(controller.is_case_open, 41.0, "load timeout"))
	# The guide and available bows now decide which holder remains open. Some of
	# the nine pins can wait above a full holder. Then more than one is open, and
	# the lowest number reports. The staged table of the next test has exactly one.
	# Verify the fault against the physical vacancy, including on retry.
	var vacancies: Array[int] = []
	for position: int in range(1, 11):
		if deck.holder_pin(position) == null:
			vacancies.append(position)
	assert_gt(vacancies.size(), 0)
	var vacancy: int = vacancies.min()
	assert_eq(controller.sensor_reading(NexgenCycle.holder(vacancy)), "open")
	assert_eq(controller.displayed_code(), "%02d" % vacancy)
	center.controls.set_stop_run(false)
	center.controls.set_stop_run(true)
	assert_eq(center.controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(controller.machine_state(), &"running")
	controller.advance_clock(39.999)
	assert_eq(controller.displayed_code(), "")
	assert_ne(controller.verification_status(), &"passed")
	assert_eq(deck.pins_short(), 1)
	controller.advance_clock(0.001)
	assert_eq(controller.displayed_code(), "%02d" % vacancy)
	assert_null(deck.holder_pin(vacancy))
	assert_eq(controller.machine_state(), &"stopped_fault")
	assert_true(controller.is_case_open())
	for pin: Pin in deck.pins:
		if pin.is_free() and pin.global_position.x < -1.0:
			pin.release_at(Transform3D(Basis.IDENTITY, Vector3(0.0, deck.deck_y, deck.pit_edge_z - 0.1)))
			break
	await wait_physics_frames(3)
	assert_eq(deck.pins_short(), 0)
	center.controls.set_stop_run(false)
	center.controls.set_stop_run(true)
	assert_true(controller.is_case_open())
	assert_eq(center.controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(controller.machine_state(), &"running")
	assert_false(controller.is_case_open())


## The load timeout on a staged table: nine pins are in the holders and holder 7 is empty. Its code
## appears after 40 s and again 40 s after a retry, until a tenth pin is in the machine.
func test_an_empty_holder_stops_the_cycle_with_its_own_code_and_again_on_retry() -> void:
	var deck: PinDeck = center.lane.deck
	var cycle: PinsetterCycle = center.lane.cycle
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	# Test start: the standing rack, both spares and the pin of holder 7 are out on the mechanic floor.
	const EMPTIED: int = 7
	var floor_box: AABB = ServiceAisle.prop_aabb(&"mechanic_floor")
	var out: int = 0
	for pin: Pin in deck.pins:
		if pin.state == Pin.State.DECK or pin.state == Pin.State.DISTRIBUTOR or (pin.state == Pin.State.HOLDER and pin.spot == EMPTIED):
			pin.release_at(Transform3D(Basis(Vector3.RIGHT, PI / 2.0), Vector3(-2.2 + 0.12 * float(out), floor_box.end.y + 0.15, floor_box.position.z + 0.3)))
			out += 1
	assert_eq(out, 13)
	await wait_physics_frames(10)
	center.lane.cycle.run_cycle(1023)
	assert_true(await wait_until(func() -> bool: return bool(cycle.call(&"waiting_for_pins")) and int(deck.call(&"pins_short")) > 0, 30.0, "short"), "the cycle waits for the tenth pin")
	assert_eq(int(deck.call(&"pins_short")), 1, "one pin short of a rack")
	var controller := center.lane.controller
	assert_true(await wait_until(controller.is_case_open, 41.0, "load timeout"))
	# Verify the fault against the physical vacancy, including on retry.
	assert_eq(deck.loaded_count(), 9)
	var vacancy := 0
	for position: int in range(1, 11):
		if deck.holder_pin(position) == null:
			vacancy = position
	assert_eq(vacancy, EMPTIED, "no other holder is open")
	assert_eq(controller.sensor_reading(NexgenCycle.holder(vacancy)), "open")
	assert_eq(controller.displayed_code(), "%02d" % vacancy)
	center.controls.set_stop_run(false)
	center.controls.set_stop_run(true)
	assert_eq(center.controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(controller.machine_state(), &"running")
	controller.advance_clock(39.999)
	assert_eq(controller.displayed_code(), "")
	assert_ne(controller.verification_status(), &"passed")
	assert_eq(deck.pins_short(), 1)
	controller.advance_clock(0.001)
	assert_eq(controller.displayed_code(), "%02d" % vacancy)
	assert_null(deck.holder_pin(vacancy))
	assert_eq(controller.machine_state(), &"stopped_fault")
	assert_true(controller.is_case_open())
	for pin: Pin in deck.pins:
		if pin.is_free() and pin.global_position.x < -1.0:
			pin.release_at(Transform3D(Basis.IDENTITY, Vector3(0.0, deck.deck_y, deck.pit_edge_z - 0.1)))
			break
	await wait_physics_frames(3)
	assert_eq(deck.pins_short(), 0)
	center.controls.set_stop_run(false)
	center.controls.set_stop_run(true)
	assert_true(controller.is_case_open())
	assert_eq(center.controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(controller.machine_state(), &"running")
	assert_false(controller.is_case_open())


# --- 6: J2 landing at home: the table never jumps ------------------------------------------------

func test_j2_landing_with_the_table_at_home_shows_on_its_next_rise() -> void:
	var lane: LaneController = center.lane.controller
	var view: PinsetterView = center.lane.view
	await wait_physics_frames(5)
	assert_almost_eq(view.table_depth(), 0.0, 0.0005, "test start: the table is at home")
	assert_true(lane.inject_incident("J2", "wedged_object", 0))
	assert_almost_eq(view.table_depth(), 0.0, 0.002, "no jump when the fault lands")
	var depths: Array[float] = [view.table_depth()]
	for i: int in 720:
		await wait_physics_frames(1)
		depths.append(view.table_depth())
	var worst: float = 0.0
	var deepest: float = 0.0
	for i: int in range(1, depths.size()):
		worst = maxf(worst, absf(depths[i] - depths[i - 1]))
		deepest = maxf(deepest, depths[i])
	assert_lt(worst, 0.02, "every tick is the table's stroke, never a jump (largest %.3f m)" % worst)
	assert_gt(deepest, view.table_short_m + 0.05, "the table went down on its stroke")
	assert_true(view.table_held, "the rise is stopped by the object")
	assert_almost_eq(view.table_depth(), view.table_short_m, 0.0005, "held where the object meets the distributor")
	var stuck: Node3D = view.stuck_object(TABLE)
	assert_not_null(stuck)
	var box: AABB = stuck.global_transform * StuckObject.local_bounds(stuck)
	var station: AABB = ComponentRegistry.world_aabb(PinsetterView.J2_STATION)
	assert_almost_eq(box.end.y, station.position.y, 0.002, "its top meets the distributor's pin station")
	assert_almost_eq(view.ts2_lever_angle_deg(), 3.0, 0.05, "the lever is on TS2 once the table is stopped")


# --- The stop-first warning is a compact banner at the top ---------------------------------------

func test_the_stop_first_warning_is_a_compact_banner_at_the_top() -> void:
	assert_eq(center.session.set_level(&"expert"), "")
	var hud: MechanicHud = _hud()
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	await _crouch_at_table_side(ComponentRegistry.world_aabb(SHAFT).get_center())
	await wait_process_frames(3)
	assert_true(hud.safety_warning.visible, "inside the machine, not isolated")
	var text: String = hud.safety_warning.text
	assert_lte(text.split("\n").size(), 2, "one short line and the cite line: %s" % text)
	assert_string_contains(text, "6-3", "the citation stays on it")
	# Measured in pixels (the headless window is tiny): anchored to the top edge, a few pixels down,
	# no taller than two small lines, and not wrapping the step's description.
	var rect: Rect2 = hud.safety_warning.get_global_rect()
	assert_eq(hud.safety_warning.anchor_top, 0.0, "anchored to the top edge")
	assert_eq(hud.safety_warning.anchor_bottom, 0.0, "anchored to the top edge")
	assert_lte(rect.position.y, 10.0, "at the top of the screen (%s)" % rect)
	assert_lte(rect.size.y, 56.0, "two short lines tall (%s)" % rect)
	assert_lte(rect.size.x, MechanicHud.BANNER_WIDTH + 1.0, "narrower than the space between the side panels")
	assert_eq(hud.safety_warning.autowrap_mode, TextServer.AUTOWRAP_OFF, "it never wraps into a block")
	assert_false(hud.safety_warning.tooltip_text.is_empty(), "the documented step stays available")
	assert_string_contains(hud.safety_warning.tooltip_text, str(MechanicUiText.stop_first_step().get("description", "")))


# --- Helpers ------------------------------------------------------------------------------------

func _player() -> PlayerController:
	return center.services["player"] as PlayerController


func _interaction() -> InteractionSystem:
	return center.services["interaction"] as InteractionSystem


func _hand() -> HandGrab:
	return center.services["hand"] as HandGrab


func _hud() -> MechanicHud:
	return UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud


func _menu() -> ActionMenu:
	return _hud().action_menu


func _drop_debris() -> RigidBody3D:
	var debris: RigidBody3D = StuckObject.build_debris("pin")
	center.lane.add_child(debris)
	var walkway: AABB = ComponentRegistry.world_aabb(&"lane.mechanic_walkway")
	debris.global_position = Vector3(-0.5, walkway.end.y + 0.2, walkway.get_center().z)
	return debris


## The mechanic at the bench with the multimeter in the hand (E on it).
func _pick_up_meter() -> void:
	var box: AABB = ServiceAisle.prop_aabb(METER)
	await _stand_at(Vector3(box.get_center().x, box.position.y - 0.9, box.get_center().z + 0.8), true)
	await _look_at(box.get_center())
	assert_eq(HandGrab.kind_of(_interaction().hovered_hit), HandGrab.KIND_TOOL, "the multimeter is under the dot")
	await _press(&"interact")
	assert_true(_hand().is_holding(), "the multimeter is in the hand")
	await wait_physics_frames(5)


## Puts the mechanic's feet on the floor below `at` (test start of a step).
func _stand_at(at: Vector3, find_floor: bool = true) -> void:
	var feet: Vector3 = at
	if find_floor:
		var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(at + Vector3.UP * 0.6, at + Vector3.DOWN * 3.0, PhysicsLayers.WORLD | PhysicsLayers.TABLE)
		var hit: Dictionary = center.get_world_3d().direct_space_state.intersect_ray(query)
		if not hit.is_empty():
			feet.y = (hit["position"] as Vector3).y
	_player().global_position = feet + Vector3.UP * 0.02
	_player().velocity = Vector3.ZERO
	await wait_physics_frames(10)


func _look_at(target: Vector3) -> void:
	var player: PlayerController = _player()
	var to: Vector3 = target - player.eye.global_position
	player.set_look(atan2(-to.x, -to.z), atan2(to.y, Vector2(to.x, to.z).length()))
	await wait_physics_frames(3)
	await wait_process_frames(2)


func _crouch_at_table_side(target: Vector3) -> void:
	var player: PlayerController = _player()
	var aisle: ServiceAisle = get_tree().get_first_node_in_group(ServiceAisle.GROUP) as ServiceAisle
	player.global_position = aisle.table_side_spot() + Vector3.UP * 0.02
	player.velocity = Vector3.ZERO
	_key(KEY_C, true)
	await wait_physics_frames(60)
	assert_true(player.is_crouched(), "crouched beside the table")
	await _look_at(target)


## Turns the view until the camera's ray is on `id` (as a player nudges the mouse) and presses E.
func _select_with_e(id: StringName) -> bool:
	var interaction: InteractionSystem = _interaction()
	for point: Vector3 in MechanicAim.aim_points(interaction, _player().eye.global_position, id, InteractionSystem.HAND_REACH_M):
		await _look_at(point)
		if interaction.pick_from_camera().get("component_id", &"") == id:
			break
	await _press(&"interact")
	return interaction.selected_id == id


func _key(code: Key, pressed: bool) -> void:
	var event: InputEventKey = InputEventKey.new()
	event.physical_keycode = code
	event.keycode = code
	event.pressed = pressed
	Input.parse_input_event(event)


func _click(pressed: bool) -> void:
	var event: InputEventMouseButton = InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	Input.parse_input_event(event)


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
