class_name ActionMenu
extends PanelContainer
## The mechanic's action menu (action_menu, F): what the player can do to the selected component.
## A modal child of MechanicHud.
##
## - Opens only in the mechanic role with a component selected.
## - Lists every interaction type of the core (InteractionSystem.interactions(), all 13 in schema
##   order). None is hidden: the core refuses the ones no documented step allows, and hiding them
##   would give the answer away. For an operator control (registry kind "control") operate_control
##   comes first. On the GS-X Safety Power Controller's main power switch a lockout entry follows
##   it: putting an approved lockout device on the switch, or taking it off (bb_om_47_902005_gbr
##   p.35, p.38 step 1). It is an operator event (main_power_lockout_changed), not an interaction
##   type, and it is hands-on: the switch must be within the walking player's arm's reach
##   (InteractionSystem.reach_refusal). Then the two views: close-up and exploded view.
## - Choosing an interaction calls InteractionSystem.perform_by_player. For a guided switch
##   test, keep the meter reading visible until the player chooses a repair or closes the menu. The
##   selected part must be within the walking player's reach (else it is refused there, with the
##   reason), then the core decides (SafetyState, RepairValidator); the HUD shows the result or the
##   blocked reason. Nothing here repairs, clears or verifies anything.
## - Keyboard and controller: the suggested step or the first button takes focus. ui_up / ui_down
##   move, ui_accept chooses, action_menu or cancel closes.

## The player chose an entry; message is a view's refusal ("" otherwise).
signal chosen(kind: StringName, message: String)

const CLOSE_UP: StringName = &"close_up"
const EXPLODED_VIEW: StringName = &"exploded_view"
const VIEW_TITLES: Dictionary = {CLOSE_UP: "Close-up", EXPLODED_VIEW: "Exploded view"}
const LOCKOUT: StringName = OperatorControls.LOCKOUT_ACTION
const WIDTH: float = 320.0
const GUIDED_WIDTH := 456.0
const RepairSteps := preload("res://scripts/ui/repair_steps.gd")

## The component the menu was opened for.
var component_id: StringName = &""
var suggested: StringName = &""
var suggestion_label: Label
const FieldPanel := preload("res://scripts/ui/field_panel.gd")
var field := FieldPanel.new()
var service_button := Button.new()
var _meter := Button.new()
var fittings: OptionButton = null
var _anchor: StringName = &""
var _title: Label = null
var _list: VBoxContainer = null
var _buttons: Dictionary = {}
var _order: Array[StringName] = []
var _cue_theme := UiTheme.recommended_action()
var _fitting_hint := -1


func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(WIDTH, 0.0)
	set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	minimum_size_changed.connect(_fit)
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BOTH
	var box: VBoxContainer = VBoxContainer.new()
	box.name = "Box"
	add_child(box)
	_title = UiTheme.label("", UiTheme.TEXT_COLOR, UiTheme.TITLE_FONT_SIZE)
	_title.name = "Title"
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_title)
	service_button.text = "Field service   ·   Multimeter"
	service_button.name = "FieldService"
	service_button.pressed.connect(_field_service)
	box.add_child(service_button)
	field.name = "Workshop"
	field.hide()
	field.back.connect(_return_menu)
	add_child(field)
	suggestion_label = UiTheme.label("", UiTheme.ACCENT, 14)
	suggestion_label.name = "Suggestion"
	suggestion_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(suggestion_label)
	_meter.name = "EquipMeter"
	_meter.text = "Equip ohmmeter"
	_meter.pressed.connect(_equip_meter)
	_meter.hide()
	box.add_child(_meter)
	fittings = OptionButton.new()
	fittings.name = "Fittings"
	fittings.fit_to_longest_item = false
	fittings.clip_text = true
	fittings.item_selected.connect(_choose_fitting)
	fittings.get_popup().about_to_popup.connect(_focus_fitting)
	box.add_child(fittings)
	var hint: Label = UiTheme.label("Up / Down to move, Enter to choose, F or Esc to close", UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	hint.name = "Hint"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(hint)
	_list = VBoxContainer.new()
	_list.name = "Entries"
	box.add_child(_list)


## Opens the menu for the selected component. Returns "" when it opened, else why not.
func open() -> String:
	var interaction: InteractionSystem = _interaction()
	if interaction == null:
		return "no interaction system in this scene"
	var player: PlayerController = PlayerController.find(get_tree())
	if player != null and player.role != PlayerController.ROLE_MECHANIC:
		return "the action menu is for the mechanic"
	if interaction.selected_id.is_empty():
		return "select a component first"
	field.hide()
	$Box.show()
	component_id = interaction.selected_id
	_anchor = component_id
	_build_fittings(interaction)
	_build(interaction)
	show()
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null:
		ui.open_modal(self)
	_guide(interaction)
	return ""


## Hides the menu and gives the input back.
func close() -> void:
	var ui: UiRoot = UiRoot.find(get_tree()) if is_inside_tree() else null
	if ui != null:
		ui.close_modal(self)
	hide()
	suggested = &""


## The entries in menu order: interaction types, then the two views.
func entries() -> Array[StringName]:
	return _order.duplicate()


## The button of an entry (an interaction type, CLOSE_UP or EXPLODED_VIEW), or null.
func button_for(kind: StringName) -> Button:
	return _buttons.get(kind, null) as Button


## The entry order for a component: every interaction type, operate_control first for a control
## (and the lockout after it on the main power switch).
static func entry_order(interactions: PackedStringArray, kind: String, component: StringName = &"") -> Array[StringName]:
	var result: Array[StringName] = []
	var operate: StringName = InteractionSystem.OPERATE_CONTROL
	if kind == "control" and interactions.has(String(operate)):
		result.append(operate)
	if ComponentRegistry.base_id(component) == OperatorControls.MAIN_POWER:
		result.append(LOCKOUT)
	for id: String in interactions:
		var entry: StringName = StringName(id)
		if not result.has(entry):
			result.append(entry)
	result.append(CLOSE_UP)
	result.append(EXPLODED_VIEW)
	return result


## A plate can cover a switch or solenoid completely. The menu models reaching
## around that specific plate by hand. These links describe the mounting, never
## the active fault. They exclude removable guards and the Nexgen cover.
static func fittings_for(anchor: StringName) -> Array[StringName]:
	var base: String = String(ComponentRegistry.base_id(anchor))
	var lane: int = ComponentRegistry.instance_lane(anchor)
	var parts: Array[StringName] = []
	match base:
		"sweep.release":
			parts.append(&"sweep.release_solenoid")
			# From the front catwalk the release can cover the G switch
			# immediately below it. Both must still be within reach.
			parts.append(NexgenCycle.G)
		"table.square_shaft", "table.tong_clutch":
			parts.append(&"table.tong_drive_gears")
		"switch_cluster.switch_b", "switch_cluster.switch_c", "switch_cluster.switch_d":
			# Switch A is catalogued under the table but mounted on the ABCD cluster.
			parts.append(&"table.switch_a")
			parts.append(&"switch_cluster.magnetic_activator")
		_:
			if base.begins_with("table.pin_detector_plate.") or base.begins_with("table.pinholder."):
				var station: String = base.get_slice(".", 2)
				parts.append(StringName("table.pinholder_solenoid." + station))
				parts.append(StringName("table.pinholder_switch." + station))
	if lane > 0:
		for i: int in parts.size():
			parts[i] = ComponentRegistry.instance_id(parts[i], lane)
	return parts


func _can_access_fittings(interaction: InteractionSystem) -> bool:
	var lane: LaneController = LaneController.find(get_tree())
	var number: int = maxi(1, ComponentRegistry.instance_lane(_anchor))
	if lane == null or number > 4:
		return false
	if lane.enforces_safety() and not lane.is_isolated(number):
		return false
	var hit: Dictionary = interaction.pick_from_camera()
	return is_instance_valid(hit.get("collider")) and hit.get("component_id") == _anchor \
			and interaction.hit_distance(hit) <= InteractionSystem.HAND_REACH_M


func _build_fittings(interaction: InteractionSystem) -> void:
	fittings.clear()
	fittings.hide()
	var parts: Array[StringName] = fittings_for(_anchor)
	if parts.is_empty() or not _can_access_fittings(interaction):
		return
	fittings.add_item("Mounted parts…")
	fittings.set_item_metadata(0, _anchor)
	for part: StringName in parts:
		if not ComponentRegistry.meshes_of(part).is_empty() and interaction.reach_refusal(part).is_empty():
			fittings.add_item(ComponentRegistry.display_name(part))
			fittings.set_item_metadata(fittings.item_count - 1, part)
	fittings.visible = fittings.item_count > 1


func _choose_fitting(index: int) -> void:
	var interaction: InteractionSystem = _interaction()
	if interaction == null or not fittings.is_visible_in_tree() or not _can_access_fittings(interaction):
		close()
		return
	var part: StringName = fittings.get_item_metadata(index)
	if not interaction.reach_refusal(part).is_empty() or not interaction.select(part):
		close()
		return
	component_id = part
	_title.text = ComponentRegistry.display_name(component_id)
	_guide(interaction)


func _focus_fitting() -> void:
	# OptionButton initially focuses its selected item as it opens. Move only
	# the popup cursor to the recommended item, leaving selection to the player.
	if _fitting_hint >= 0:
		fittings.get_popup().set_focused_item.call_deferred(_fitting_hint)


func _equip_meter() -> void:
	var interaction := _interaction()
	if not visible or not _meter.visible or interaction == null:
		return
	if interaction.set_tool(RepairValidator.TOOL_OHMMETER):
		_guide(interaction)
	else:
		suggestion_label.text = "Ohmmeter unavailable. Close [F] and check the workbench."


## Focus and the persistent cue are independent. Moving through the list never
## hides the recommendation, changes the selection or performs the repair.
func _field_service() -> void:
	var hands := _interaction()
	if hands == null or hands.selected_id != component_id or not service_button.visible:
		return
	$Box.hide()
	custom_minimum_size.x = 454
	field.open(FieldPanel.Station.new(hands, component_id))
	_fit()


func _return_menu() -> void:
	field.hide()
	$Box.show()
	_guide(_interaction())


func _guide(interaction: InteractionSystem) -> void:
	service_button.visible = not FieldPanel.Station.target(component_id).is_empty()
	var lane := LaneController.find(get_tree())
	var cue := RepairSteps.for_selection(lane, interaction, component_id) if lane != null else {}
	suggestion_label.text = cue.get("text", "")
	var fitting: StringName = cue.get("fitting", &"")
	var previous := button_for(suggested)
	if previous != null:
		previous.theme = null
		previous.text = previous.text.trim_prefix("→  ")
	suggested = cue.get("action", &"")
	var target := button_for(suggested)
	_meter.visible = suggested == &"measure" and interaction.current_tool != RepairValidator.TOOL_OHMMETER
	if _meter.visible:
		target = _meter
		_meter.text = "Equip ohmmeter"
	_fitting_hint = -1
	fittings.theme = null
	for i: int in fittings.item_count:
		var id: StringName = fittings.get_item_metadata(i)
		var title := "Mounted parts…" if i == 0 else ComponentRegistry.display_name(id)
		if i > 0 and ComponentRegistry.base_id(id) == NexgenCycle.G:
			title = RepairSteps.label(id)
		if fitting != &"" and id == fitting:
			title = "→  " + title
			_fitting_hint = i
			target = fittings
		fittings.set_item_text(i, title)
	if fitting != &"" and target != fittings:
		suggestion_label.text = "Move closer, aim at %s and reopen [F] to reach %s." % [
			ComponentRegistry.display_name(_anchor), ComponentRegistry.display_name(fitting)]
	if target != null:
		target.theme = _cue_theme
		target.text = "→  " + target.text
		target.grab_focus()
	elif not _order.is_empty():
		button_for(_order[0]).grab_focus()
	suggestion_label.visible = not suggestion_label.text.is_empty()
	# Keep the explanation and all 15–16 choices in view at 720p.
	custom_minimum_size.x = GUIDED_WIDTH if suggestion_label.visible else WIDTH
	_list.add_theme_constant_override(&"separation", 1 if suggestion_label.visible else (3 if service_button.visible else 6))
	_fit()


## Wrapping can change the minimum height again after the container resizes.
func _fit() -> void:
	if visible:
		if field.visible:
			set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT, Control.PRESET_MODE_MINSIZE, 62)
		else:
			set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)


func _build(interaction: InteractionSystem) -> void:
	for child: Node in _list.get_children():
		_list.remove_child(child)
		child.queue_free()
	_buttons.clear()
	_title.text = ComponentRegistry.display_name(component_id)
	var kind: String = str(ComponentRegistry.entry(component_id).get("kind", ""))
	_order = entry_order(interaction.interactions(), kind, component_id)
	for entry: StringName in _order:
		var button: Button = Button.new()
		button.name = String(entry)
		button.text = str(VIEW_TITLES.get(entry, String(entry).replace("_", " ")))
		if entry == LOCKOUT:
			button.text = _lockout_title()
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.focus_mode = Control.FOCUS_ALL
		button.pressed.connect(_choose.bind(entry))
		_list.add_child(button)
		_buttons[entry] = button


func _choose(kind: StringName) -> void:
	var interaction: InteractionSystem = _interaction()
	if interaction == null:
		close()
		return
	# Keep the original guided registry check in scripted cases. Once
	# field work begins, use the meter on every supported branch so a
	# healthy registry field cannot be mistaken for a good circuit.
	if kind == &"measure" and service_button.visible:
		var target := FieldPanel.Station.new(interaction, component_id)
		var pair := target.lane.machine_pair(target.number)
		if suggested != kind or pair.lane(0).service.workshop_used or pair.lane(1).service.workshop_used:
			_field_service()
			return
	# Show the actual reading in place. Equipping, testing and replacing
	# are three separate inputs, each checked against this lane's switch.
	if kind == &"measure" and suggested == kind and ComponentRegistry.base_id(component_id) in NexgenCycle.CONTACTS:
		var reading := interaction.perform_by_player(kind)
		if reading.allowed and interaction.selected_id == component_id:
			_guide(interaction)
		else:
			close()
		chosen.emit(kind, "")
		return
	close()
	var message: String = ""
	if kind == CLOSE_UP:
		if not interaction.toggle_close_up():
			message = "the close-up cannot frame %s" % ComponentRegistry.display_name(interaction.selected_id)
	elif kind == EXPLODED_VIEW:
		message = interaction.toggle_exploded_view()
	elif kind == LOCKOUT:
		message = apply_lockout(interaction, component_id)
	else:
		interaction.perform_by_player(kind)
	chosen.emit(kind, message)


## The lockout entry: hands-on (arm's reach of the switch), then the operator event; the core's
## Safety Power Controller refuses a lockout while the switch is on. Returns "" or why not.
static func apply_lockout(interaction: InteractionSystem, switch: StringName = OperatorControls.MAIN_POWER) -> String:
	var tree: SceneTree = interaction.get_tree()
	var controls: OperatorControls = OperatorControls.find(tree)
	if controls == null:
		return "no operator controls in this scene"
	if ComponentRegistry.base_id(switch) != OperatorControls.MAIN_POWER or not OperatorControls.is_operable(switch):
		return "select the main power switch"
	var refusal: String = interaction.reach_refusal(switch, InteractionSystem.HAND_REACH_M)
	if not refusal.is_empty():
		interaction.interaction_blocked.emit(switch, LOCKOUT, refusal)
		return refusal
	var reason: String = controls.toggle_lockout(switch)
	if not reason.is_empty():
		interaction.interaction_blocked.emit(switch, LOCKOUT, reason)
	return reason


func _lockout_title() -> String:
	var controller: LaneController = LaneController.find(get_tree())
	var locked: bool = controller != null and controller.machine_pair(ComponentRegistry.instance_lane(component_id)).power.locked_out
	return "remove lockout device" if locked else "apply lockout device"


func _unhandled_input(event: InputEvent) -> void:
	if not visible or event.is_echo():
		return
	if event.is_action_pressed(&"cancel") or event.is_action_pressed(&"action_menu"):
		close()
		get_viewport().set_input_as_handled()


func _interaction() -> InteractionSystem:
	return get_tree().get_first_node_in_group(InteractionSystem.GROUP) as InteractionSystem if is_inside_tree() else null
