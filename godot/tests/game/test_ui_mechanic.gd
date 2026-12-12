extends GutTest
## The mechanic's interface on the real main scene: MechanicHud, its ActionMenu and NexgenPanel.
## Driven through their real buttons and Config's input actions; the assertions check the game
## state (the core's answers), not only the labels.

const MAIN: String = "res://scenes/bowling_center/main.tscn"
const MAX_S: float = 40.0
const SHAFT: StringName = &"table.swing_shaft"

var center: BowlingCenter = null
var recorded: int = 0
var ready_count: int = 0


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	Config.set_reveal_root_cause(false)
	recorded = 0
	ready_count = 0
	EventBus.delivery_recorded.connect(_on_delivery)
	EventBus.ready_to_bowl.connect(_on_ready)
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)


func after_each() -> void:
	for action: StringName in [&"throw", &"interact", &"move_forward", &"crouch"]:
		Input.action_release(action)
	EventBus.delivery_recorded.disconnect(_on_delivery)
	EventBus.ready_to_bowl.disconnect(_on_ready)
	center = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_reveal_root_cause(false)
	Config.set_assistance_level(&"beginner")


func _on_delivery(_f: int, _b: int, _p: int, _foul: bool, _m: int, _g: bool) -> void:
	recorded += 1


func _on_ready() -> void:
	ready_count += 1


func _ui() -> UiRoot:
	return UiRoot.find(get_tree())


func _hud() -> MechanicHud:
	return _ui().panel("mechanic_hud") as MechanicHud


func _nexgen() -> NexgenPanel:
	return _ui().panel("nexgen_panel") as NexgenPanel


func _interaction() -> InteractionSystem:
	return center.services["interaction"] as InteractionSystem


func _player() -> PlayerController:
	return center.services["player"] as PlayerController


func test_full_repair_through_the_interface() -> void:
	_ui().close_all()
	var lane: LaneController = center.lane.controller
	var interaction: InteractionSystem = _interaction()
	var hud: MechanicHud = _hud()
	var nexgen: NexgenPanel = _nexgen()
	assert_not_null(hud, "the mechanic HUD is mounted")
	assert_not_null(nexgen, "the Nexgen panel is mounted")
	await _stop_with_j1()
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	await wait_process_frames(2)
	assert_true(hud.visible, "the HUD shows in the mechanic role")

	# The Nexgen panel shows the core's display and trouble light.
	await _press(&"toggle_nexgen")
	assert_true(nexgen.visible, "N opened the Nexgen panel")
	assert_true(_ui().has_modal(), "the panel is modal while open")
	assert_eq(lane.displayed_code(), "J1")
	assert_eq(nexgen.lcd_label.text, "J1")
	assert_true(lane.trouble_light())
	assert_true(nexgen.shows_trouble_light())
	await _press(&"toggle_nexgen")
	assert_false(nexgen.visible, "N closed the Nexgen panel")
	assert_false(_ui().has_modal())

	# From the approach the swing shaft is out of reach: the menu's choice is refused there.
	assert_true(interaction.select(SHAFT))
	await wait_process_frames(2)
	assert_string_contains(hud.selected_label.text, ComponentRegistry.display_name(SHAFT))
	await _menu_action(&"inspect")
	assert_eq(interaction.last_result.reason_id, InteractionSystem.OUT_OF_REACH, "the player has not walked to the machine")
	assert_true(hud.blocked_label.visible, "the reach refusal is shown")
	assert_eq(hud.blocked_label.text, interaction.last_blocked_reason)
	assert_eq(lane.confirmed_root_cause(), {}, "nothing was inspected")

	# The repair is refused before isolation: the core's reason is shown verbatim.
	await _go_to_the_rear()
	await _menu_action(&"clear_obstruction")
	assert_false(interaction.last_result.allowed, "clear_obstruction refused before isolation")
	assert_eq(interaction.last_result.reason_id, &"not_isolated", "the core's refusal, not the reach")
	assert_false(lane.is_isolated())
	assert_ne(interaction.last_blocked_reason, "")
	assert_true(hud.blocked_label.visible, "the blocked reason is shown")
	assert_eq(hud.blocked_label.text, interaction.last_blocked_reason)
	assert_string_contains(hud.safety_label.text, "NO")
	# Nothing is confirmed before an inspection: the HUD shows no confirmed cause.
	assert_eq(lane.confirmed_root_cause(), {}, "the engine has confirmed nothing yet")
	assert_false(hud.confirmed_label.visible, "no confirmed cause before the engine confirms one")
	# The beginner reveal toggle puts the actual fault in the snapshot; it is still not "confirmed".
	assert_eq(center.session.set_reveal_root_cause(true), "")
	await wait_process_frames(2)
	assert_not_null(lane.context_snapshot()["revealed_fault"], "the reveal toggle is on")
	assert_eq(lane.confirmed_root_cause(), {})
	assert_false(hud.confirmed_label.visible, "a revealed fault is never shown as confirmed")
	assert_eq(center.session.set_reveal_root_cause(false), "")
	await wait_process_frames(2)

	# Isolate with the panel's rear mechanic's stop switch.
	await _press(&"toggle_nexgen")
	await _click(nexgen.mechanic_stop_button)
	assert_true(lane.is_isolated(), "the rear stop switch isolated the machine")
	assert_eq(nexgen.refusal_label.text, "")
	assert_string_contains(nexgen.mechanic_stop_button.text, "OFF")
	await _press(&"toggle_nexgen")
	assert_false(nexgen.visible)
	assert_string_contains(hud.safety_label.text, "yes")

	# Inspect through the action menu: the observation is shown.
	await _menu_action(&"inspect")
	assert_true(interaction.last_result.allowed, interaction.last_result.reason)
	assert_false(interaction.last_result.observed.is_empty())
	assert_true(hud.observation_label.visible)
	for field: Variant in interaction.last_result.observed:
		assert_string_contains(hud.observation_label.text, str(field))
	assert_false(hud.blocked_label.visible, "an allowed action clears the blocked reason")

	# Beginner: the documented steps of J1 with their citations, as stored in the data.
	var snapshot: Dictionary = lane.context_snapshot()
	assert_true(bool((snapshot["permissions"] as Dictionary)["step_guidance"]))
	assert_true(hud.shows_step_guidance())
	var guidance: String = _texts(hud.guidance_box)
	var procedures: Array = lane.procedures("J1")
	assert_false(procedures.is_empty())
	for procedure: Variant in procedures:
		for step: Variant in (procedure as Dictionary)["steps"]:
			var entry: Dictionary = step
			assert_string_contains(guidance, str(entry["description"]))
			assert_string_contains(guidance, MechanicUiText.citation(entry["source"]))
	# The engine confirmed the cause: the HUD says so, from the snapshot.
	assert_eq(lane.confirmed_root_cause(), {"code": "J1", "cause_id": "foreign_object"})
	assert_true(hud.confirmed_label.visible)
	assert_string_contains(hud.confirmed_label.text, MechanicUiText.cause_description("J1", "foreign_object"))

	# The documented repair through the action menu.
	await _menu_action(&"clear_obstruction")
	assert_true(interaction.last_result.allowed and interaction.last_result.validated, interaction.last_result.reason)
	var progress: Label = hud.progress_box.get_node_or_null("Progress_j1_foreign_object") as Label
	assert_not_null(progress)
	if progress != null:
		assert_string_contains(progress.text, "1/1")
	var done: Label = hud.guidance_box.get_node_or_null("Step_j1_foreign_object_remove_stuck_object") as Label
	assert_not_null(done)
	if done != null:
		assert_string_contains(done.text, "[x]")
	assert_true(await wait_until(func() -> bool: return lane.reported_switch(&"table.switch_ts1") == "open", 3.0, "TS1 open"), "TS1 reported open after the repair")

	# RESET on the panel is a controller reset: nothing verifies.
	var controls: OperatorControls = center.controls
	await _press(&"toggle_nexgen")
	await _click(nexgen.reset_button)
	assert_eq(nexgen.refusal_label.text, "")
	assert_ne(lane.verification_status(), &"passed", "RESET is not a repair")
	# Rear switch back on, then STOP/RUN to RUN (to STOP first when it is at RUN).
	await _click(nexgen.mechanic_stop_button)
	assert_true(controls.mechanic_stop_switch_on())
	if controls.stop_run_at_run():
		await _click(nexgen.stop_run_button)
		assert_false(controls.stop_run_at_run())
	await _click(nexgen.stop_run_button)
	assert_true(controls.stop_run_at_run())
	assert_eq(lane.machine_state(), &"running")
	assert_eq(lane.verification_status(), &"passed")
	assert_string_contains(nexgen.stop_run_button.text, "RUN")
	await _press(&"toggle_nexgen")
	assert_false(nexgen.visible)
	assert_string_contains(hud.verification_label.text, "passed")
	assert_string_contains(hud.state_label.text, MechanicUiText.state_name(&"running"))


## The aiming dot and its prompt follow what is under the view and the hand's reach; the stop-first
## warning (the documented step and its citation, read from data) shows only inside the machine's
## envelope while it is not isolated; the controls line is built from the input map.
func test_dot_prompt_and_stop_first_warning() -> void:
	_ui().close_all()
	var lane: LaneController = center.lane.controller
	var hud: MechanicHud = _hud()
	var player: PlayerController = _player()
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	await wait_process_frames(2)
	assert_not_null(hud.crosshair)
	# The data step: GS-TS-47-902739-000 p.6-3, "Pinsetter Clearing Procedure After Stop" step 1.
	var step: Dictionary = MechanicUiText.stop_first_step()
	assert_false(step.is_empty(), "the documented stop-first step is in the data")
	var source: Dictionary = step.get("source", {}) as Dictionary
	assert_eq(str(source.get("doc_id", "")), "GS-TS-47-902739-000")
	assert_eq(str(source.get("page", "")), "6-3")
	assert_string_contains(MechanicUiText.stop_first_warning(), str(step["description"]))
	assert_string_contains(MechanicUiText.stop_first_warning(), MechanicUiText.citation(source))
	# On the approach: outside the envelope, no warning.
	assert_false(player.in_pinsetter_envelope())
	assert_false(hud.safety_warning.visible)
	# Looking at the lane from the approach, standing: the floor is beyond arm's reach.
	player.set_look(0.0, deg_to_rad(-80.0))
	await wait_physics_frames(4)
	await wait_process_frames(2)
	assert_eq(hud.crosshair.state, CrosshairDot.STATE_OUT_OF_REACH)
	assert_string_contains(hud.prompt_label.text, "crouch")
	# Crouched: in reach, the dot shows a part to select and the prompt names it.
	Input.action_press(&"crouch")
	await wait_physics_frames(60)
	await wait_process_frames(2)
	var hovered: StringName = _interaction().hovered_id
	assert_false(hovered.is_empty())
	assert_eq(hud.crosshair.state, CrosshairDot.STATE_INTERACT)
	assert_string_contains(hud.prompt_label.text, "Select %s" % ComponentRegistry.display_name(hovered))
	assert_string_contains(hud.prompt_label.text, MechanicUiText.key_name(&"interact"))
	Input.action_release(&"crouch")
	# Beside the table while the machine is not isolated: the warning shows; isolated, it goes.
	await _go_to_the_rear()
	await wait_process_frames(2)
	assert_true(player.in_pinsetter_envelope(), "beside the table is inside the machine's envelope")
	assert_false(lane.is_isolated())
	assert_true(hud.safety_warning.visible, "stop the pinsetter first")
	assert_string_contains(hud.safety_warning.text, "6-3")
	center.controls.operate(OperatorControls.MECHANIC_STOP)
	await wait_process_frames(2)
	assert_true(lane.is_isolated())
	assert_false(hud.safety_warning.visible, "isolated: no warning")
	# The controls line names the input map's keys.
	var help: String = hud.controls_label.text
	for action: StringName in [&"jump", &"crouch", &"crawl", &"interact", &"toss", &"action_menu"]:
		assert_string_contains(help, MechanicUiText.key_name(action))
	assert_string_contains(help, "jump")
	assert_string_contains(help, "crouch")
	assert_string_contains(help, "%s crawl (from a crouch)" % MechanicUiText.key_name(&"crawl"))
	assert_eq(MechanicUiText.key_name(&"crawl"), "Z")
	assert_eq(MechanicUiText.key_name(&"jump"), "Space")
	assert_eq(MechanicUiText.key_name(&"toss"), "Click")


func test_expert_level_hides_guidance_and_suspects() -> void:
	_ui().close_all()
	var lane: LaneController = center.lane.controller
	var interaction: InteractionSystem = _interaction()
	var hud: MechanicHud = _hud()
	await _stop_with_j1()
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	assert_true(interaction.select(SHAFT))
	await _go_to_the_rear()
	await wait_process_frames(2)

	# Beginner first, so the expert check below is not vacuous.
	var snapshot: Dictionary = lane.context_snapshot()
	assert_false((snapshot["suspected_causes"] as Array).is_empty(), "the engine suspects causes")
	assert_true(hud.shows_suspects(), "beginner: suspects shown")
	assert_true(hud.shows_step_guidance(), "beginner: steps shown")
	assert_eq(_texts(hud.suspects_box).is_empty(), false)
	assert_eq(lane.confirmed_root_cause(), {})
	assert_false(hud.confirmed_label.visible, "beginner: nothing confirmed, nothing shown as confirmed")
	var state_before: StringName = lane.machine_state()
	var code_before: String = lane.displayed_code()
	var verification_before: StringName = lane.verification_status()

	# Intermediate: suspects yes, steps only once the engine confirms a cause (not yet).
	assert_eq(center.session.set_level(&"intermediate"), "")
	await wait_process_frames(2)
	var permissions: Dictionary = lane.context_snapshot()["permissions"]
	assert_true(bool(permissions["highlight_suspects"]))
	assert_false(bool(permissions["step_guidance"]))
	assert_true(hud.shows_suspects(), "intermediate: suspects shown")
	assert_false(hud.shows_step_guidance(), "intermediate: no steps before a confirmed cause")

	assert_eq(center.session.set_level(&"expert"), "")
	await wait_process_frames(2)
	# Levels change the assistance only, never the simulation.
	assert_eq(lane.machine_state(), state_before)
	assert_eq(lane.displayed_code(), code_before)
	assert_eq(lane.verification_status(), verification_before)
	snapshot = lane.context_snapshot()
	permissions = snapshot["permissions"]
	assert_false(bool(permissions["step_guidance"]))
	assert_false(bool(permissions["highlight_suspects"]))
	assert_false(hud.shows_step_guidance(), "expert: no step guidance")
	assert_false(hud.shows_suspects(), "expert: no suspects")
	assert_eq(hud.guidance_box.get_child_count(), 0)
	assert_eq(hud.suspects_box.get_child_count(), 0)
	# Expert: the progress names no documented procedure (their ids name the causes).
	assert_eq(_progress_ids(hud), PackedStringArray(), "expert: no per-procedure progress")
	var total_line: Label = hud.progress_box.get_node_or_null("ProgressTotal") as Label
	assert_not_null(total_line, "expert: only the count of validated steps")
	if total_line != null:
		assert_string_contains(total_line.text, " 0 ")
		assert_false(total_line.text.contains("j1_"))
	assert_false(hud.confirmed_label.visible, "nothing is confirmed yet")
	assert_eq(lane.confirmed_root_cause(), {})

	# The action menu still offers every interaction type of the core.
	await _press(&"action_menu")
	var menu: ActionMenu = hud.action_menu
	assert_true(menu.visible)
	var kinds: PackedStringArray = interaction.interactions()
	assert_eq(kinds.size(), 13)
	for kind: String in kinds:
		assert_not_null(menu.button_for(StringName(kind)), "the menu lists %s" % kind)
	assert_not_null(menu.button_for(ActionMenu.CLOSE_UP))
	assert_not_null(menu.button_for(ActionMenu.EXPLODED_VIEW))
	assert_eq(menu.entries().size(), 15)
	assert_eq(menu.entries()[0], StringName(kinds[0]), "schema order for a part that is not a control")
	await _press(&"cancel")
	assert_false(menu.visible, "cancel closed the menu")

	# Expert: the core's answers are the same; the step still validates through the menu.
	await _press(&"toggle_nexgen")
	await _click(_nexgen().mechanic_stop_button)
	await _press(&"toggle_nexgen")
	assert_true(lane.is_isolated())
	# The player's own inspection lets the engine confirm the cause; the HUD shows the engine's.
	await _menu_action(&"inspect")
	assert_true(interaction.last_result.allowed, interaction.last_result.reason)
	assert_eq(lane.confirmed_root_cause(), {"code": "J1", "cause_id": "foreign_object"})
	assert_true(hud.confirmed_label.visible, "the engine-confirmed cause is shown")
	assert_false(hud.shows_step_guidance(), "expert: no step guidance even with a confirmed cause")
	# Intermediate with a confirmed cause: the snapshot now permits the steps, and the HUD follows.
	assert_eq(center.session.set_level(&"intermediate"), "")
	await wait_process_frames(2)
	assert_true(bool((lane.context_snapshot()["permissions"] as Dictionary)["step_guidance"]))
	assert_true(hud.shows_step_guidance(), "intermediate: steps once the engine confirmed a cause")
	assert_eq(center.session.set_level(&"expert"), "")
	await wait_process_frames(2)
	assert_false(hud.shows_step_guidance(), "expert again: the steps are hidden")
	await _menu_action(&"clear_obstruction")
	assert_true(interaction.last_result.allowed and interaction.last_result.validated, interaction.last_result.reason)
	assert_false(hud.shows_step_guidance(), "expert: still no step guidance")
	assert_false(hud.shows_suspects(), "expert: still no suspects")
	assert_eq(_progress_ids(hud), PackedStringArray(), "expert: still no per-procedure progress")
	var after_line: Label = hud.progress_box.get_node_or_null("ProgressTotal") as Label
	assert_not_null(after_line)
	if after_line != null:
		assert_string_contains(after_line.text, " %d " % lane.completed_steps().size())
	assert_eq(lane.completed_steps().size(), 1, "the core validated the one step")


func test_menu_and_panel_rules() -> void:
	_ui().close_all()
	var lane: LaneController = center.lane.controller
	var interaction: InteractionSystem = _interaction()
	var hud: MechanicHud = _hud()
	var nexgen: NexgenPanel = _nexgen()
	var controls: OperatorControls = center.controls

	# Bowler role: the HUD is hidden and F opens nothing.
	assert_eq(_player().role, PlayerController.ROLE_BOWLER)
	assert_false(hud.visible)
	await _press(&"action_menu")
	assert_false(hud.action_menu.visible)
	assert_ne(hud.action_menu.open(), "", "refused in the bowler role")
	assert_false(_ui().has_modal())

	# Mechanic with nothing selected: refused, with the reason on the HUD.
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	assert_true(interaction.select(&""))
	await _press(&"action_menu")
	assert_false(hud.action_menu.visible, "no menu without a selection")
	assert_false(_ui().has_modal())
	assert_ne(hud.note_label.text, "")

	# A control: operate_control first and focused; the keyboard moves and chooses.
	assert_true(interaction.select(OperatorControls.STOP_RUN))
	assert_eq(str(ComponentRegistry.entry(OperatorControls.STOP_RUN)["kind"]), "control")
	await _press(&"action_menu")
	var menu: ActionMenu = hud.action_menu
	assert_true(menu.visible)
	assert_eq(menu.entries()[0], InteractionSystem.OPERATE_CONTROL)
	assert_eq(menu.entries().size(), 15)
	var viewport: Viewport = get_viewport()
	assert_eq(viewport.gui_get_focus_owner(), menu.button_for(InteractionSystem.OPERATE_CONTROL), "the first entry has the focus")
	await _press(&"ui_down")
	assert_eq(viewport.gui_get_focus_owner(), menu.button_for(StringName(menu.entries()[1])), "ui_down moved the focus")
	await _press(&"ui_up")
	assert_eq(viewport.gui_get_focus_owner(), menu.button_for(InteractionSystem.OPERATE_CONTROL))
	assert_true(controls.stop_run_at_run())
	await _press(&"ui_accept")
	assert_false(menu.visible, "choosing closed the menu")
	assert_false(controls.stop_run_at_run(), "operate_control moved STOP/RUN to STOP through OperatorControls")
	assert_true(bool(lane.safety_flags()["stop_run_at_stop"]))
	assert_true(interaction.last_result.allowed)

	# The Nexgen panel: three controls only, names and the figure citation from the registry.
	await _press(&"toggle_nexgen")
	assert_true(nexgen.visible)
	assert_eq(_count_buttons(nexgen), 3, "STOP/RUN, RESET and the rear stop switch only")
	assert_eq(nexgen.lcd_label.text, lane.displayed_code(), "the display as the core shows it")
	assert_eq(nexgen.lcd_label.text, "", "no code: the display is blank")
	assert_false(nexgen.shows_trouble_light())
	assert_string_contains(nexgen.stop_run_button.text, ComponentRegistry.display_name(OperatorControls.STOP_RUN))
	assert_string_contains(nexgen.stop_run_button.text, "STOP")
	assert_string_contains(nexgen.reset_button.text, ComponentRegistry.display_name(OperatorControls.RESET))
	assert_string_contains(nexgen.mechanic_stop_button.text, ComponentRegistry.display_name(OperatorControls.MECHANIC_STOP))
	var figure: Dictionary = MechanicUiText.figure_reference(OperatorControls.STOP_RUN)
	assert_false(figure.is_empty())
	assert_string_contains(nexgen.caption_label.text, MechanicUiText.citation(figure))
	# Mouse and keyboard inspection read the same next action as the physical buttons.
	nexgen.reset_button.grab_focus()
	assert_string_contains(nexgen.effect_label.text, "Mechanical faults remain")
	nexgen.stop_run_button.mouse_entered.emit()
	assert_string_contains(nexgen.effect_label.text, "Switch to RUN")
	# STOP/RUN back to RUN from the panel.
	await _click(nexgen.stop_run_button)
	assert_string_contains(nexgen.effect_label.text, "Switch to STOP")
	assert_true(controls.stop_run_at_run())
	assert_eq(lane.machine_state(), &"running")
	await _press(&"cancel")
	assert_false(nexgen.visible, "Esc closed the panel")

	# Another panel's modal (the main menu at start, for one) has the keys: F and N open nothing.
	var other: Control = Control.new()
	other.name = "OtherModal"
	_ui().root.add_child(other)
	_ui().open_modal(other)
	assert_true(_ui().has_modal())
	await _press(&"action_menu")
	assert_false(hud.action_menu.visible, "no action menu over another modal panel")
	await _press(&"toggle_nexgen")
	assert_false(nexgen.visible, "no Nexgen panel over another modal panel")
	_ui().close_modal(other)
	other.queue_free()
	await wait_process_frames(2)
	await _press(&"toggle_nexgen")
	assert_true(nexgen.visible, "N opens the panel again once the other modal closed")
	await _press(&"toggle_nexgen")
	assert_false(nexgen.visible)
	assert_false(_ui().has_modal())


# --- Helpers ------------------------------------------------------------------------------------

## A ball, then a forced J1 that stops the machine on the next ball.
func _stop_with_j1() -> void:
	var lane: LaneController = center.lane.controller
	assert_true(center.lane.bowler.throw_ball(0.7))
	assert_true(await wait_until(func() -> bool: return recorded == 1, MAX_S, "first delivery"), "the first delivery was scored")
	assert_true(await wait_until(func() -> bool: return ready_count >= 1 and center.lane.ball_return.on_rack, MAX_S, "cycle"), "the pinsetter cycle finished")
	assert_true(lane.force_fault("J1", "foreign_object", 0))
	assert_true(center.lane.bowler.throw_ball(0.6))
	assert_true(await wait_until(func() -> bool: return lane.machine_state() == &"stopped_fault", MAX_S, "stopped"), "J1 stopped the machine")
	assert_eq(lane.machine_state(), &"stopped_fault")


## Puts the mechanic on the ramp beside the table (ServiceAisle.table_side_spot), crouched with the
## crouch action: the swing shaft is within arm's reach there (a stand-in for the walk
## test_main_integration and test_player_walk script).
func _go_to_the_rear() -> void:
	var player: PlayerController = _player()
	var aisle: ServiceAisle = get_tree().get_first_node_in_group(ServiceAisle.GROUP) as ServiceAisle
	player.global_position = aisle.table_side_spot() + Vector3.UP * 0.02
	player.velocity = Vector3.ZERO
	Input.action_press(&"crouch")
	await wait_physics_frames(60)
	assert_true(player.is_crouched())
	assert_eq(_interaction().reach_refusal(SHAFT), "", "the swing shaft is within reach beside the table")


## Opens the action menu with its input action and presses one of its buttons.
func _menu_action(kind: StringName) -> void:
	var menu: ActionMenu = _hud().action_menu
	await _press(&"action_menu")
	assert_true(menu.visible, "the action menu opened for %s" % kind)
	await _click(menu.button_for(kind))
	assert_false(menu.visible, "choosing %s closed the menu" % kind)
	assert_false(_ui().has_modal())


func _click(button: Button) -> void:
	assert_not_null(button)
	if button == null:
		return
	assert_true(button.is_visible_in_tree(), "%s is shown" % button.name)
	button.pressed.emit()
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


## Every Label text under a node, one per line.
func _texts(node: Node) -> String:
	var lines: PackedStringArray = PackedStringArray()
	for child: Node in node.get_children():
		if child is Label:
			lines.append((child as Label).text)
		var inner: String = _texts(child)
		if not inner.is_empty():
			lines.append(inner)
	return "\n".join(lines)


## Names of the per-procedure progress lines the HUD shows ("Progress_<procedure_id>").
func _progress_ids(hud: MechanicHud) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for child: Node in hud.progress_box.get_children():
		if String(child.name).begins_with("Progress_"):
			result.append(String(child.name))
	return result


func _count_buttons(node: Node) -> int:
	var count: int = 0
	for child: Node in node.get_children():
		if child is BaseButton:
			count += 1
		count += _count_buttons(child)
	return count
