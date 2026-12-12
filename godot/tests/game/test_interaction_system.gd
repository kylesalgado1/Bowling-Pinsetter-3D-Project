extends GutTest
## InteractionSystem (SPEC sections 11 and 12): the 13 core interactions are offered and the core
## decides; a refused interaction shows its reason; selection by ray and the "selected" outline;
## tools from the environment's tool props (tool_multimeter gives the ohmmeter that measure needs).

const ACTIONS: Array[StringName] = [&"move_forward", &"move_back", &"move_left", &"move_right", &"orbit", &"look_left", &"look_right", &"look_up", &"look_down", &"crouch", &"jump"]

var lane: BowlingLane = null
var holder: Node3D = null
var services: Dictionary = {}
var bus_results: Array = []


func before_each() -> void:
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	bus_results = []
	lane = BowlingLane.new()
	add_child_autofree(lane)
	await wait_physics_frames(3)
	holder = Node3D.new()
	add_child_autofree(holder)
	services = InteractionServices.install(holder, lane)
	EventBus.interaction_result.connect(_on_interaction_result)
	await wait_physics_frames(2)


func after_each() -> void:
	for action: StringName in ACTIONS:
		Input.action_release(action)
	EventBus.interaction_result.disconnect(_on_interaction_result)
	lane = null
	holder = null
	services = {}
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _on_interaction_result(component_id: StringName, interaction: StringName, allowed: bool, reason: String) -> void:
	bus_results.append({"component_id": component_id, "interaction": interaction, "allowed": allowed, "reason": reason})


func _system() -> InteractionSystem:
	return services["interaction"]


func test_offers_all_thirteen_core_interactions() -> void:
	var offered: PackedStringArray = _system().interactions()
	assert_eq(offered.size(), 13)
	for name: String in ["inspect", "clear_obstruction", "remove", "reinstall", "attach", "detach", "connect", "disconnect", "adjust", "replace", "measure", "operate_control", "run_test_cycle"]:
		assert_true(offered.has(name), name)
	assert_eq(InteractionSystem.find(get_tree()), _system())


func test_blocked_interaction_shows_the_core_reason() -> void:
	var system: InteractionSystem = _system()
	watch_signals(system)
	assert_true(lane.controller.inject_incident("J1", "foreign_object", 0))
	assert_true(system.select(&"table.swing_shaft"))
	# Not isolated: the core refuses clearing the jam (GS-TS p.6-3 step 1).
	var result: InteractionResult = system.perform(&"clear_obstruction")
	assert_false(result.allowed)
	assert_eq(result.reason_id, &"not_isolated")
	assert_ne(result.reason, "")
	assert_eq(system.last_blocked_reason, result.reason)
	assert_signal_emitted_with_parameters(system, "interaction_blocked", [&"table.swing_shaft", &"clear_obstruction", result.reason])
	assert_eq(bus_results.size(), 1)
	assert_eq(bus_results[0]["allowed"], false)
	assert_eq(bus_results[0]["reason"], result.reason)
	var obstruction: String = str(lane.controller.sim.store.get_field(&"table.swing_shaft", ComponentStore.FIELD_OBSTRUCTION))
	assert_ne(obstruction, "none", "the stuck object is still there")
	# An action no documented step allows is refused by the core too, with its reason.
	EventBus.mechanic_stop_switch_changed.emit(false)
	var removed: InteractionResult = system.perform(&"remove")
	assert_false(removed.allowed)
	assert_ne(removed.reason, "")
	assert_eq(system.last_blocked_reason, removed.reason)
	# Isolated, the documented step is allowed and the blocked reason clears.
	var cleared: InteractionResult = system.perform(&"clear_obstruction")
	assert_true(cleared.allowed, cleared.reason)
	assert_true(cleared.validated)
	assert_eq(system.last_blocked_reason, "")
	assert_eq(system.last_result, cleared)


func test_nothing_selected_is_not_sent_to_the_core() -> void:
	var result: InteractionResult = _system().perform(&"inspect")
	assert_false(result.allowed)
	assert_eq(result.reason_id, &"nothing_selected")
	assert_eq(bus_results.size(), 0)


func test_select_by_ray_and_outline() -> void:
	var system: InteractionSystem = _system()
	var highlight: HighlightService = services["highlight"]
	watch_signals(EventBus)
	var hit: Dictionary = system.pick(Vector3(0.0, 1.0, 2.0), Vector3.DOWN)
	assert_eq(hit.get("component_id"), &"lane.approach")
	system.activate(hit)
	assert_eq(system.selected_id, &"lane.approach")
	assert_signal_emitted_with_parameters(EventBus, "selection_changed", [&"lane.approach"])
	assert_eq(highlight.role_of(&"lane.approach"), HighlightService.ROLE_SELECTED)
	# Pointing at nothing clears the selection and its outline.
	system.activate(system.pick(Vector3(0.0, 50.0, 0.0), Vector3.UP))
	assert_eq(system.selected_id, &"")
	assert_eq(highlight.role_of(&"lane.approach"), HighlightService.ROLE_NONE)
	assert_false(system.select(&"table.not_a_part"))


func test_tools_from_props_and_measure_needs_the_ohmmeter() -> void:
	var system: InteractionSystem = _system()
	watch_signals(EventBus)
	var tools: Array[StringName] = system.tools()
	assert_eq(tools[0], &"", "bare hands first")
	for tool: StringName in [&"ohmmeter", &"tool_wrench", &"tool_screwdriver", &"tool_pliers", &"tool_nut_driver", &"tool_flashlight"]:
		assert_true(tools.has(tool), String(tool))
	# Pick the multimeter up from the workbench with the interaction ray.
	var meter: Node3D = ComponentRegistry.prop_node(&"tool_multimeter")
	assert_not_null(meter)
	var top: Vector3 = ServiceAisle.prop_aabb(&"tool_multimeter").get_center()
	var hit: Dictionary = system.pick(top + Vector3.UP * 0.5, Vector3.DOWN)
	assert_eq(hit.get("prop_id"), &"tool_multimeter")
	system.activate(hit)
	assert_eq(system.current_tool, &"ohmmeter")
	assert_signal_emitted_with_parameters(EventBus, "tool_changed", [&"ohmmeter"])
	# Measuring needs the ohmmeter (GS-TS p.6-7); the core says so, then allows it.
	EventBus.mechanic_stop_switch_changed.emit(false)
	assert_true(system.select(&"table.switch_ts1"))
	assert_true(system.set_tool(&""))
	var bare: InteractionResult = system.perform(&"measure")
	assert_false(bare.allowed)
	assert_eq(bare.reason_id, &"tool_required")
	assert_true(system.set_tool(&"ohmmeter"))
	var measured: InteractionResult = system.perform(&"measure")
	assert_true(measured.allowed, measured.reason)
	# tool_next / tool_prev cycle through the carried tools.
	system.cycle_tool(1)
	assert_ne(system.current_tool, &"ohmmeter")
	system.cycle_tool(-1)
	assert_eq(system.current_tool, &"ohmmeter")
	assert_false(system.set_tool(&"sonic_screwdriver"))


func test_hover_follows_the_camera_centre_ray() -> void:
	var system: InteractionSystem = _system()
	var player: PlayerController = services["player"]
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	# Stand on the approach and look straight down at it.
	player.global_position = Vector3(0.0, 0.05, 2.0)
	player.set_look(0.0, deg_to_rad(-85.0))
	await wait_physics_frames(4)
	assert_eq(system.active_camera(), (services["camera"] as CameraRig).camera)
	assert_eq(system.hovered_id, &"lane.approach")


## Puts the player's eye `distance` metres in front of the part's bounds (physics off, so it stays).
func _stand_near(id: StringName, distance: float) -> void:
	var player: PlayerController = services["player"]
	player.set_physics_process(false)
	var box: AABB = ComponentRegistry.world_aabb(id)
	var eye: Vector3 = Vector3(box.get_center().x, box.get_center().y, box.end.z + distance)
	player.global_position = eye - Vector3(0.0, PlayerController.EYE_HEIGHT, 0.0)
	player.set_look(0.0, 0.0)


func _press_interact() -> void:
	var down: InputEventAction = InputEventAction.new()
	down.action = &"interact"
	down.pressed = true
	Input.parse_input_event(down)
	await wait_process_frames(2)
	var up: InputEventAction = InputEventAction.new()
	up.action = &"interact"
	up.pressed = false
	Input.parse_input_event(up)
	await wait_process_frames(2)


## T3-MECH-01: the interact key reaches from the walking player's eye, not from the view camera.
## A camera focused on the machine from the approach does not let the player select it.
func test_a_focused_camera_does_not_extend_the_players_reach() -> void:
	var system: InteractionSystem = _system()
	var player: PlayerController = services["player"]
	var rig: CameraRig = services["camera"]
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	assert_true(player.in_front_area(), "the player is on the approach")
	assert_true(rig.focus_on(&"table.swing_shaft"))
	await wait_seconds(2.5)
	var hit: Dictionary = system.pick_from_camera()
	var picked: StringName = hit.get("component_id", &"")
	assert_false(picked.is_empty(), "the focused view centres on a machine part")
	if picked.is_empty():
		return
	var far: float = player.eye.global_position.distance_to(hit["position"] as Vector3)
	assert_gt(far, InteractionSystem.HAND_REACH_M, "that part is out of the player's reach")
	watch_signals(system)
	await _press_interact()
	assert_eq(system.selected_id, &"", "nothing selected from the approach")
	assert_string_contains(system.last_blocked_reason, "reach")
	assert_signal_emitted(system, "interaction_blocked")
	assert_eq(bus_results.size(), 0, "the core is not asked")
	# Crouched on the approach and looking down at it, the same key selects what is in arm's reach
	# (standing, the floor is beyond it).
	rig.release_focus()
	player.global_position = Vector3(0.0, 0.05, 2.0)
	player.set_look(0.0, deg_to_rad(-85.0))
	Input.action_press(&"crouch")
	await wait_seconds(1.5)
	assert_true(player.is_crouched())
	assert_eq(system.pick_from_camera().get("component_id", &""), &"lane.approach")
	assert_lte(system.hit_distance(system.pick_from_camera()), InteractionSystem.HAND_REACH_M)
	await _press_interact()
	Input.action_release(&"crouch")
	assert_eq(system.selected_id, &"lane.approach", "within reach the key selects")
	assert_eq(system.last_blocked_reason, "", "the reach refusal is cleared")


## T3-MECH-01: an action chosen in the action menu needs the selected part within reach of the
## player's eye; the refusal is shown like the core's and the core is never asked. The operator
## controls the Nexgen panel also works from anywhere are not limited by it.
func test_action_menu_choices_need_the_part_in_reach() -> void:
	var system: InteractionSystem = _system()
	var player: PlayerController = services["player"]
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	var menu: ActionMenu = ActionMenu.new()
	add_child_autofree(menu)
	await wait_process_frames(1)
	assert_true(lane.controller.inject_incident("J1", "foreign_object", 0))
	EventBus.mechanic_stop_switch_changed.emit(false)
	# Selected through the API (a service may), with the player still on the approach.
	assert_true(system.select(&"table.swing_shaft"))
	assert_eq(menu.open(), "")
	watch_signals(system)
	menu.button_for(&"clear_obstruction").pressed.emit()
	await wait_process_frames(1)
	assert_false(menu.visible)
	assert_not_null(system.last_result)
	assert_eq(system.last_result.reason_id, &"out_of_reach")
	assert_false(system.last_result.allowed)
	assert_string_contains(system.last_blocked_reason, "reach")
	assert_signal_emitted_with_parameters(system, "interaction_blocked", [&"table.swing_shaft", &"clear_obstruction", system.last_blocked_reason])
	assert_eq(bus_results.size(), 0, "the core is not asked")
	var obstruction: String = str(lane.controller.sim.store.get_field(&"table.swing_shaft", ComponentStore.FIELD_OBSTRUCTION))
	assert_ne(obstruction, "none", "the stuck object is still there")
	# The API stays callable for services and tests.
	assert_ne(system.perform(&"inspect").reason_id, &"out_of_reach")
	# At the part, the menu's choice goes to the core.
	_stand_near(&"table.swing_shaft", 1.0)
	await wait_physics_frames(2)
	assert_eq(menu.open(), "")
	menu.button_for(&"clear_obstruction").pressed.emit()
	await wait_process_frames(1)
	assert_true(system.last_result.allowed and system.last_result.validated, system.last_result.reason)
	assert_eq(system.last_blocked_reason, "")
	# A part selected at the rear cannot be worked on after walking back to the front.
	var bowler_spot: Vector3 = player.bowler_spot()
	player.global_position = bowler_spot
	assert_eq(menu.open(), "")
	menu.button_for(&"inspect").pressed.emit()
	await wait_process_frames(1)
	assert_eq(system.last_result.reason_id, &"out_of_reach")
	# STOP/RUN is the Nexgen panel's control: operating it is not limited by reach.
	assert_true(system.select(OperatorControls.STOP_RUN))
	assert_eq(menu.open(), "")
	menu.button_for(InteractionSystem.OPERATE_CONTROL).pressed.emit()
	await wait_process_frames(1)
	assert_ne(system.last_result.reason_id, &"out_of_reach")
