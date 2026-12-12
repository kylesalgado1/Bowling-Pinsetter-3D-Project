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
## - Choosing an interaction closes the menu and calls InteractionSystem.perform_by_player: the
##   selected part must be within the walking player's reach (else it is refused there, with the
##   reason), then the core decides (SafetyState, RepairValidator); the HUD shows the result or the
##   blocked reason. Nothing here repairs, clears or verifies anything.
## - Keyboard and controller: the first button takes the focus; ui_up / ui_down move, ui_accept
##   chooses; action_menu or cancel closes.

## The player chose an entry; message is a view's refusal ("" otherwise).
signal chosen(kind: StringName, message: String)

const CLOSE_UP: StringName = &"close_up"
const EXPLODED_VIEW: StringName = &"exploded_view"
const VIEW_TITLES: Dictionary = {CLOSE_UP: "Close-up", EXPLODED_VIEW: "Exploded view"}
const LOCKOUT: StringName = OperatorControls.LOCKOUT_ACTION
const WIDTH: float = 320.0

## The component the menu was opened for.
var component_id: StringName = &""
var _title: Label = null
var _list: VBoxContainer = null
var _buttons: Dictionary = {}
var _order: Array[StringName] = []


func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(WIDTH, 0.0)
	set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BOTH
	var box: VBoxContainer = VBoxContainer.new()
	box.name = "Box"
	add_child(box)
	_title = UiTheme.label("", UiTheme.TEXT_COLOR, UiTheme.TITLE_FONT_SIZE)
	_title.name = "Title"
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_title)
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
	component_id = interaction.selected_id
	_build(interaction)
	show()
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null:
		ui.open_modal(self)
	var first: Button = button_for(_order[0]) if not _order.is_empty() else null
	if first != null:
		first.grab_focus()
	return ""


## Hides the menu and gives the input back.
func close() -> void:
	var ui: UiRoot = UiRoot.find(get_tree()) if is_inside_tree() else null
	if ui != null:
		ui.close_modal(self)
	hide()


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
	if component == OperatorControls.MAIN_POWER:
		result.append(LOCKOUT)
	for id: String in interactions:
		var entry: StringName = StringName(id)
		if not result.has(entry):
			result.append(entry)
	result.append(CLOSE_UP)
	result.append(EXPLODED_VIEW)
	return result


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
	close()
	var interaction: InteractionSystem = _interaction()
	if interaction == null:
		return
	var message: String = ""
	if kind == CLOSE_UP:
		if not interaction.toggle_close_up():
			message = "the close-up cannot frame %s" % ComponentRegistry.display_name(interaction.selected_id)
	elif kind == EXPLODED_VIEW:
		message = interaction.toggle_exploded_view()
	elif kind == LOCKOUT:
		message = apply_lockout(interaction)
	else:
		interaction.perform_by_player(kind)
	chosen.emit(kind, message)


## The lockout entry: hands-on (arm's reach of the switch), then the operator event; the core's
## Safety Power Controller refuses a lockout while the switch is on. Returns "" or why not.
static func apply_lockout(interaction: InteractionSystem) -> String:
	var tree: SceneTree = interaction.get_tree()
	var controls: OperatorControls = OperatorControls.find(tree)
	if controls == null:
		return "no operator controls in this scene"
	var refusal: String = interaction.reach_refusal(OperatorControls.MAIN_POWER, InteractionSystem.HAND_REACH_M)
	if not refusal.is_empty():
		interaction.interaction_blocked.emit(OperatorControls.MAIN_POWER, LOCKOUT, refusal)
		return refusal
	var reason: String = controls.toggle_lockout()
	if not reason.is_empty():
		interaction.interaction_blocked.emit(OperatorControls.MAIN_POWER, LOCKOUT, reason)
	return reason


func _lockout_title() -> String:
	var controls: OperatorControls = OperatorControls.find(get_tree()) if is_inside_tree() else null
	var locked: bool = controls != null and bool(controls.safety_controller().get("locked_out", false))
	return "remove lockout device" if locked else "apply lockout device"


func _unhandled_input(event: InputEvent) -> void:
	if not visible or event.is_echo():
		return
	if event.is_action_pressed(&"cancel") or event.is_action_pressed(&"action_menu"):
		close()
		get_viewport().set_input_as_handled()


func _interaction() -> InteractionSystem:
	return get_tree().get_first_node_in_group(InteractionSystem.GROUP) as InteractionSystem if is_inside_tree() else null
