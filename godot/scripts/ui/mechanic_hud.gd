class_name MechanicHud
extends Control
## The mechanic's HUD (Track 3 deliverable 7), shown in the mechanic role only. Display only: it
## has no control that repairs, clears a code or verifies anything; the action menu it owns
## (ActionMenu, F) sends interactions to InteractionSystem.perform and the core decides.
##
## Shows:
## - a crosshair; the hovered and the selected component (ComponentRegistry.display_name); the tool
##   in hand with the T / G hints;
## - the core's answer to the last interaction, with a blocked reason verbatim and prominent;
## - what the last inspect or measure observed (EventBus.observation_made);
## - safety (LaneController.is_isolated, safety_flags), the machine state and the displayed code;
## - repair progress and the verification status: per documented procedure (its id, completed /
##   total) only while permissions.step_guidance, else only the count of validated steps (the
##   procedure ids name the documented causes, which the expert level does not hint at);
## - by assistance level, from the AssistanceFilter snapshot (lane.context_snapshot()):
##   the documented steps of the case code only while permissions.step_guidance, the suspected
##   causes only while permissions.highlight_suspects, the confirmed cause only from
##   confirmed_root_cause (the diagnostic engine's);
## - a legend of the highlight colours (HighlightService.COLORS).
## Every Brunswick fact on it is read from data (procedures, error codes, registry names).

const PANEL_WIDTH: float = 360.0
## The panels never take more than this share of the screen height; longer content is clipped by
## a ScrollContainer (scrollable with the wheel while the cursor is free).
const PANEL_MAX_HEIGHT_SHARE: float = 0.62
## Room left at the right edge for the assistant's tab.
const RIGHT_EDGE_CLEARANCE: float = 56.0
const LEGEND: Array[Array] = [
	[&"confirmed", "Confirmed cause"],
	[&"suspected", "Suspected"],
	[&"repair_step", "Repair step"],
	[&"verified", "Verified"],
	[&"selected", "Selected"],
]
const VERIFICATION_COLORS: Dictionary = {
	&"passed": UiTheme.OK_COLOR,
	&"failed": UiTheme.FAULT_COLOR,
	&"pending": UiTheme.WARN_COLOR,
}

## The action menu (a modal child).
var action_menu: ActionMenu = null
## Readouts (public for tests and other panels; display only).
var hovered_label: Label = null
var selected_label: Label = null
var tool_label: Label = null
var result_label: Label = null
var blocked_label: Label = null
var observation_label: Label = null
var note_label: Label = null
var safety_label: Label = null
var switches_label: Label = null
var state_label: Label = null
var code_label: Label = null
var progress_box: VBoxContainer = null
var verification_label: Label = null
var guidance_box: VBoxContainer = null
var suspects_box: VBoxContainer = null
var confirmed_label: Label = null
var legend_box: VBoxContainer = null

var _dirty: bool = true
var _interaction: InteractionSystem = null
var _observation: Dictionary = {}
var _scrolls: Array[ScrollContainer] = []


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_crosshair()
	_build_left()
	_build_right()
	action_menu = ActionMenu.new()
	action_menu.name = "ActionMenu"
	add_child(action_menu)
	action_menu.chosen.connect(_on_menu_chosen)
	for bus_signal: Signal in [EventBus.machine_state_changed, EventBus.display_changed, EventBus.trouble_light_changed, EventBus.interaction_result, EventBus.repair_step_validated, EventBus.verification_changed, EventBus.stop_run_changed, EventBus.mechanic_stop_switch_changed, EventBus.controller_reset, EventBus.fault_raised, EventBus.tool_changed, EventBus.session_started]:
		_connect_dirty(bus_signal)
	EventBus.selection_changed.connect(_on_selection_changed)
	EventBus.observation_made.connect(_on_observation)
	EventBus.player_role_changed.connect(_on_role_changed)
	EventBus.lane_reset.connect(_on_lane_reset)
	Config.settings_changed.connect(_mark_dirty)
	_update_visibility()


## Marks the readouts for a refresh on the next frame (signals arrive while the core is mid-event).
func _mark_dirty() -> void:
	_dirty = true


## Connects a signal of any arity to _mark_dirty (its arguments are not needed: refresh re-reads).
func _connect_dirty(source: Signal) -> void:
	var count: int = 0
	for info: Dictionary in source.get_object().get_signal_list():
		if StringName(str(info.get("name", ""))) == source.get_name():
			count = (info.get("args", []) as Array).size()
	source.connect(_mark_dirty.unbind(count) if count > 0 else _mark_dirty)


func _process(_delta: float) -> void:
	if _interaction == null:
		_connect_interaction()
	if _dirty and visible:
		refresh()


## Re-reads everything shown from the public accessors and the AssistanceFilter snapshot.
func refresh() -> void:
	_dirty = false
	_refresh_interaction()
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null:
		return
	var flags: Dictionary = lane.safety_flags()
	var isolated: bool = lane.is_isolated()
	safety_label.text = "Isolated: %s" % ("yes" if isolated else "NO")
	safety_label.add_theme_color_override(&"font_color", UiTheme.OK_COLOR if isolated else UiTheme.WARN_COLOR)
	switches_label.text = "%s: %s\n%s: %s" % [
		ComponentRegistry.display_name(OperatorControls.MECHANIC_STOP), "OFF" if bool(flags.get("mechanic_stop_switch_off", false)) else "ON",
		ComponentRegistry.display_name(OperatorControls.STOP_RUN), "STOP" if bool(flags.get("stop_run_at_stop", false)) else "RUN",
	]
	state_label.text = "Machine: %s" % MechanicUiText.state_name(lane.machine_state())
	var code: String = lane.displayed_code()
	var title: String = MechanicUiText.code_title(code)
	code_label.text = "Display: %s%s" % [code if not code.is_empty() else "(blank)", "  (%s)" % title if not title.is_empty() else ""]
	var snapshot: Dictionary = lane.context_snapshot()
	_refresh_progress(lane, snapshot)
	var status: StringName = lane.verification_status()
	verification_label.text = "Verification: %s" % String(status)
	verification_label.add_theme_color_override(&"font_color", VERIFICATION_COLORS.get(status, UiTheme.DIM_TEXT_COLOR) as Color)
	_refresh_assistance(lane, snapshot)
	_fit_panels.call_deferred()


## True while the HUD shows the step guidance (the snapshot permits it and a case has steps).
func shows_step_guidance() -> bool:
	return guidance_box.visible and guidance_box.get_child_count() > 0


func shows_suspects() -> bool:
	return suspects_box.visible and suspects_box.get_child_count() > 0


func _refresh_interaction() -> void:
	var interaction: InteractionSystem = _interaction
	if interaction == null:
		return
	hovered_label.text = "Looking at: %s" % _hover_text(interaction.hovered_id, interaction.hovered_prop)
	selected_label.text = "Selected: %s" % (ComponentRegistry.display_name(interaction.selected_id) if not interaction.selected_id.is_empty() else "nothing")
	tool_label.text = "Tool: %s   (T / G: change tool, %d available)" % [_tool_text(interaction.current_tool), interaction.tools().size()]
	var result: InteractionResult = interaction.last_result
	if result == null:
		result_label.text = "Last action: none"
		result_label.add_theme_color_override(&"font_color", UiTheme.DIM_TEXT_COLOR)
	else:
		var verdict: String = "allowed"
		if not result.allowed:
			verdict = "BLOCKED"
		elif result.validated:
			verdict = "allowed, step validated"
		result_label.text = "Last action: %s on %s: %s" % [String(result.interaction), ComponentRegistry.display_name(result.component_id), verdict]
		result_label.add_theme_color_override(&"font_color", UiTheme.OK_COLOR if result.allowed else UiTheme.FAULT_COLOR)
	blocked_label.text = interaction.last_blocked_reason
	blocked_label.visible = not interaction.last_blocked_reason.is_empty()
	if _observation.is_empty():
		observation_label.text = ""
		observation_label.visible = false
	else:
		var lines: PackedStringArray = PackedStringArray()
		lines.append("Observed (%s, %s):" % [ComponentRegistry.display_name(StringName(str(_observation["component_id"]))), str(_observation["interaction"])])
		var observed: Dictionary = _observation["observed"]
		var fields: Array = observed.keys()
		fields.sort()
		for field: Variant in fields:
			lines.append("  %s: %s" % [str(field), MechanicUiText.value_text(observed[field])])
		observation_label.text = "\n".join(lines)
		observation_label.visible = true


func _refresh_progress(lane: LaneController, snapshot: Dictionary) -> void:
	_clear(progress_box)
	var case_code: String = lane.case_code()
	if case_code.is_empty():
		progress_box.add_child(_small("Repair progress: no case", UiTheme.DIM_TEXT_COLOR))
		return
	var permissions: Dictionary = snapshot.get("permissions", {}) as Dictionary
	if not bool(permissions.get("step_guidance", false)):
		var count: int = (snapshot.get("completed_steps", []) as Array).size()
		var total_line: Label = _small("Repair progress (%s): %d documented step(s) validated" % [case_code, count], UiTheme.OK_COLOR if count > 0 else UiTheme.DIM_TEXT_COLOR)
		total_line.name = "ProgressTotal"
		progress_box.add_child(total_line)
		return
	progress_box.add_child(_small("Repair progress (%s):" % case_code, UiTheme.TEXT_COLOR))
	for value: Variant in snapshot.get("repair_progress", []) as Array:
		var entry: Dictionary = value
		var completed: int = int(entry.get("completed", 0))
		var total: int = int(entry.get("total", 0))
		var line: Label = _small("  %s: %d/%d" % [str(entry.get("procedure_id", "")), completed, total], UiTheme.OK_COLOR if total > 0 and completed >= total else UiTheme.DIM_TEXT_COLOR)
		line.name = "Progress_%s" % str(entry.get("procedure_id", ""))
		progress_box.add_child(line)


func _refresh_assistance(lane: LaneController, snapshot: Dictionary) -> void:
	var permissions: Dictionary = snapshot.get("permissions", {}) as Dictionary
	var case_code: String = lane.case_code()
	# The confirmed cause: only the diagnostic engine's (snapshot confirmed_root_cause).
	var confirmed: Variant = snapshot.get("confirmed_root_cause")
	if confirmed is Dictionary:
		var cause: Dictionary = confirmed
		var code: String = str(cause.get("code", ""))
		var cause_id: String = str(cause.get("cause_id", ""))
		var description: String = MechanicUiText.cause_description(code, cause_id)
		# After the verified restart the case is closed: the same cause is shown as repaired (green,
		# as HighlightService turns its outline green), never still as a red fault.
		var repaired: bool = not lane.is_case_open() and lane.verification_status() == &"passed"
		confirmed_label.text = "%s (%s): %s\nParts: %s" % ["Repaired and verified" if repaired else "Confirmed cause", code, description if not description.is_empty() else cause_id, MechanicUiText.component_names(lane.cause_component_ids(code, cause_id))]
		confirmed_label.add_theme_color_override(&"font_color", UiTheme.OK_COLOR if repaired else UiTheme.FAULT_COLOR)
		confirmed_label.visible = true
	else:
		confirmed_label.text = ""
		confirmed_label.visible = false
	# Suspects: only while the level highlights them.
	_clear(suspects_box)
	var suspects: Array = snapshot.get("suspected_causes", []) as Array
	suspects_box.visible = bool(permissions.get("highlight_suspects", false)) and not suspects.is_empty() and lane.is_case_open()
	if suspects_box.visible:
		suspects_box.add_child(_small("Suspected causes:", UiTheme.WARN_COLOR))
		for value: Variant in suspects:
			var suspect: Dictionary = value
			var code: String = str(suspect.get("code", ""))
			var cause_id: String = str(suspect.get("cause_id", ""))
			var description: String = MechanicUiText.cause_description(code, cause_id)
			var line: Label = _small("  %s: %s (%s)" % [code, description if not description.is_empty() else cause_id, MechanicUiText.component_names(suspect.get("component_ids", []))], UiTheme.WARN_COLOR)
			line.name = "Suspect_%s" % cause_id
			suspects_box.add_child(line)
	# Step guidance: only while the level permits it.
	_clear(guidance_box)
	var procedures: Array = lane.procedures(case_code) if not case_code.is_empty() else []
	guidance_box.visible = bool(permissions.get("step_guidance", false)) and not procedures.is_empty()
	if guidance_box.visible:
		_build_guidance(case_code, procedures, lane.completed_steps())


func _build_guidance(case_code: String, procedures: Array, completed: Array) -> void:
	var done: Dictionary = {}
	for value: Variant in completed:
		var step: Dictionary = value
		done["%s/%s" % [str(step.get("procedure_id", "")), str(step.get("step_id", ""))]] = true
	guidance_box.add_child(_small("Documented repair steps for %s:" % case_code, UiTheme.INFO_COLOR))
	for value: Variant in procedures:
		var procedure: Dictionary = value
		var procedure_id: String = str(procedure.get("procedure_id", ""))
		guidance_box.add_child(_small("%s" % str(procedure.get("title", procedure_id)), UiTheme.TEXT_COLOR))
		for step_value: Variant in procedure.get("steps", []):
			var step: Dictionary = step_value
			var step_id: String = str(step.get("step_id", ""))
			var is_done: bool = done.has("%s/%s" % [procedure_id, step_id])
			var line: Label = _small("  [%s] %d. %s" % ["x" if is_done else " ", int(step.get("order", 0)), str(step.get("description", ""))], UiTheme.OK_COLOR if is_done else UiTheme.INFO_COLOR)
			line.name = "Step_%s_%s" % [procedure_id, step_id]
			guidance_box.add_child(line)
			var tool: Variant = step.get("tool")
			guidance_box.add_child(_small("      %s, %s, tool: %s" % [ComponentRegistry.display_name(StringName(str(step.get("target_component_id", "")))), str(step.get("interaction_type", "")), str(tool) if tool != null else "none"], UiTheme.DIM_TEXT_COLOR))
			guidance_box.add_child(_small("      Source: %s" % MechanicUiText.citation(step.get("source")), UiTheme.DIM_TEXT_COLOR))


func _hover_text(component: StringName, prop: StringName) -> String:
	if not component.is_empty():
		return ComponentRegistry.display_name(component)
	if not prop.is_empty():
		var tool: StringName = InteractionSystem.tool_of_prop(prop)
		return "%s (E: pick up)" % _tool_text(tool) if not tool.is_empty() else String(prop)
	return "nothing"


func _tool_text(tool: StringName) -> String:
	return "bare hands" if tool.is_empty() else String(tool)


func _connect_interaction() -> void:
	_interaction = get_tree().get_first_node_in_group(InteractionSystem.GROUP) as InteractionSystem
	if _interaction == null:
		return
	_interaction.hovered_changed.connect(_on_hovered)
	_interaction.interaction_performed.connect(_on_performed)
	_interaction.interaction_blocked.connect(_on_blocked)
	_dirty = true


func _on_hovered(_component: StringName, _prop: StringName) -> void:
	if _interaction != null and visible:
		hovered_label.text = "Looking at: %s" % _hover_text(_interaction.hovered_id, _interaction.hovered_prop)


func _on_performed(_result: InteractionResult) -> void:
	note_label.text = ""
	_dirty = true


func _on_blocked(_component: StringName, _interaction_kind: StringName, _reason: String) -> void:
	_dirty = true


func _on_selection_changed(component_id: StringName) -> void:
	if component_id.is_empty() and action_menu.visible:
		action_menu.close()
	_dirty = true


func _on_observation(component_id: StringName, interaction: StringName, observed: Dictionary) -> void:
	_observation = {"component_id": String(component_id), "interaction": String(interaction), "observed": observed.duplicate(true)}
	_dirty = true


func _on_role_changed(_role: StringName) -> void:
	_update_visibility()


func _on_lane_reset() -> void:
	action_menu.close()
	_observation = {}
	note_label.text = ""
	_dirty = true


func _on_menu_chosen(_kind: StringName, message: String) -> void:
	note_label.text = message
	_dirty = true


func _update_visibility() -> void:
	var player: PlayerController = PlayerController.find(get_tree())
	var mechanic: bool = player == null or player.role == PlayerController.ROLE_MECHANIC
	if not mechanic and action_menu.visible:
		action_menu.close()
	visible = mechanic
	_dirty = true


func _unhandled_input(event: InputEvent) -> void:
	if not visible or event.is_echo() or not event.is_action_pressed(&"action_menu"):
		return
	if action_menu.visible:
		action_menu.close()
		get_viewport().set_input_as_handled()
		return
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null and ui.has_modal():
		return
	note_label.text = action_menu.open()
	get_viewport().set_input_as_handled()


# --- Layout -------------------------------------------------------------------------------------

func _build_crosshair() -> void:
	var center: CenterContainer = CenterContainer.new()
	center.name = "Crosshair"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var mark: Label = UiTheme.label("+", UiTheme.TEXT_COLOR, UiTheme.TITLE_FONT_SIZE)
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(mark)


func _build_left() -> void:
	var box: VBoxContainer = _panel("Status", Control.PRESET_TOP_LEFT)
	box.add_child(UiTheme.label("Mechanic", UiTheme.TEXT_COLOR, UiTheme.TITLE_FONT_SIZE))
	hovered_label = _add(box, "Hovered", UiTheme.TEXT_COLOR)
	selected_label = _add(box, "Selected", UiTheme.TEXT_COLOR)
	tool_label = _add(box, "Tool", UiTheme.DIM_TEXT_COLOR)
	box.add_child(_small("E: select or pick up   F: actions", UiTheme.DIM_TEXT_COLOR))
	box.add_child(HSeparator.new())
	result_label = _add(box, "Result", UiTheme.DIM_TEXT_COLOR)
	blocked_label = _add(box, "Blocked", UiTheme.FAULT_COLOR)
	blocked_label.add_theme_font_size_override(&"font_size", UiTheme.TITLE_FONT_SIZE)
	blocked_label.visible = false
	note_label = _add(box, "Note", UiTheme.WARN_COLOR)
	box.add_child(HSeparator.new())
	# Safety, machine and verification before the observations: the panel is height-capped, and
	# these must stay in view without scrolling.
	safety_label = _add(box, "Safety", UiTheme.WARN_COLOR)
	state_label = _add(box, "MachineState", UiTheme.TEXT_COLOR)
	code_label = _add(box, "DisplayedCode", UiTheme.TEXT_COLOR)
	verification_label = _add(box, "Verification", UiTheme.DIM_TEXT_COLOR)
	progress_box = VBoxContainer.new()
	progress_box.name = "Progress"
	progress_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(progress_box)
	switches_label = _add(box, "Switches", UiTheme.DIM_TEXT_COLOR)
	box.add_child(HSeparator.new())
	observation_label = _add(box, "Observation", UiTheme.INFO_COLOR)
	observation_label.visible = false


func _build_right() -> void:
	var box: VBoxContainer = _panel("Assistance", Control.PRESET_TOP_RIGHT)
	confirmed_label = _add(box, "Confirmed", UiTheme.FAULT_COLOR)
	confirmed_label.visible = false
	suspects_box = VBoxContainer.new()
	suspects_box.name = "Suspects"
	suspects_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(suspects_box)
	legend_box = VBoxContainer.new()
	legend_box.name = "Legend"
	legend_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(legend_box)
	legend_box.add_child(_small("Highlight colours:", UiTheme.DIM_TEXT_COLOR))
	var legend_flow: HFlowContainer = HFlowContainer.new()
	legend_flow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	legend_box.add_child(legend_flow)
	for item: Array in LEGEND:
		var row: HBoxContainer = HBoxContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var swatch: ColorRect = ColorRect.new()
		swatch.custom_minimum_size = Vector2(14.0, 14.0)
		swatch.color = HighlightService.COLORS.get(item[0], UiTheme.TEXT_COLOR) as Color
		swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
		swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(swatch)
		var name_label: Label = _small(str(item[1]), UiTheme.TEXT_COLOR)
		# A wrapping label in an HBox needs the row's width, or it wraps one letter per line.
		name_label.autowrap_mode = TextServer.AUTOWRAP_OFF
		row.add_child(name_label)
		legend_flow.add_child(row)
	# The steps come last: the longest section, so it cannot push the legend off the screen.
	guidance_box = VBoxContainer.new()
	guidance_box.name = "Guidance"
	guidance_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(guidance_box)


## A display-only panel anchored to a corner; returns its content box.
func _panel(panel_name: String, preset: Control.LayoutPreset) -> VBoxContainer:
	var panel: PanelContainer = PanelContainer.new()
	panel.name = panel_name
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.custom_minimum_size = Vector2(PANEL_WIDTH, 0.0)
	add_child(panel)
	panel.set_anchors_and_offsets_preset(preset, Control.PRESET_MODE_MINSIZE, UiTheme.MARGIN)
	if preset == Control.PRESET_TOP_RIGHT:
		panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		panel.offset_right = -RIGHT_EDGE_CLEARANCE
		panel.offset_left = panel.offset_right - PANEL_WIDTH
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	panel.add_child(scroll)
	var box: VBoxContainer = VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(box)
	_scrolls.append(scroll)
	return box


## Sizes each panel's scroll area to its content, up to PANEL_MAX_HEIGHT_SHARE of the screen.
func _fit_panels() -> void:
	var cap: float = get_viewport_rect().size.y * PANEL_MAX_HEIGHT_SHARE
	for scroll: ScrollContainer in _scrolls:
		var content: Control = scroll.get_child(0) as Control
		var wanted: float = content.get_combined_minimum_size().y if content != null else 0.0
		scroll.custom_minimum_size = Vector2(PANEL_WIDTH - 2.0 * UiTheme.MARGIN, minf(wanted, cap))
		var panel: Control = scroll.get_parent() as Control
		panel.reset_size()


func _add(box: VBoxContainer, label_name: String, color: Color) -> Label:
	var label: Label = _small("", color)
	label.name = label_name
	label.add_theme_font_size_override(&"font_size", UiTheme.FONT_SIZE - 1)
	box.add_child(label)
	return label


func _small(text: String, color: Color) -> Label:
	var label: Label = UiTheme.label(text, color, UiTheme.SMALL_FONT_SIZE)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


func _clear(box: Container) -> void:
	for child: Node in box.get_children():
		box.remove_child(child)
		child.queue_free()
