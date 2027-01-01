class_name SaveLoadPanel
extends Control
## Save slots (modal). One row per SaveService slot: the slot number, when it was saved, its mode
## and level (or why it cannot be loaded), and Save / Load buttons that call
## SaveService.save_slot / load_slot. The service's own message (last_message, or the returned
## refusal) is shown verbatim. The rows refresh on SaveService.saved / loaded.
## A changed setup offers Start & save and an alternative to save current progress.
## Entering this screen or backing out never starts a game.
##
## Opened from the main menu (open(return_to)): "Back" and cancel return to it. close() only
## hides the panel (UiRoot.close_all uses it), so it never reopens anything.

const TrainingCauses := preload("res://scripts/session/training_causes.gd")

var rows_box: VBoxContainer = null
var status_label: Label = null
var back_button: Button = null
## Per slot: the info label and its Save / Load buttons (index = slot number).
var slot_labels: Array[Label] = []
var save_buttons: Array[Button] = []
var load_buttons: Array[Button] = []

var _service: SaveService = null
var _return_to: MainMenu = null
var _target: Label
var _save_current: CheckBox


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var shade := ColorRect.new()
	shade.color = Color(UiTheme.INK_COLOR, 0.62)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(shade)
	var center: CenterContainer = CenterContainer.new()
	center.name = "Center"
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel: PanelContainer = PanelContainer.new()
	panel.name = "Panel"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.custom_minimum_size = Vector2(700.0, 0.0)
	center.add_child(panel)
	var box: VBoxContainer = VBoxContainer.new()
	panel.add_child(box)
	box.add_child(UiTheme.label("Save / Load", UiTheme.TEXT_COLOR, UiTheme.TITLE_FONT_SIZE))
	_target = UiTheme.label("", UiTheme.ACCENT, 15)
	_target.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_target)
	_save_current = CheckBox.new()
	_save_current.name = "SaveCurrent"
	_save_current.toggled.connect(_refresh_target.unbind(1))
	box.add_child(_save_current)
	rows_box = VBoxContainer.new()
	rows_box.name = "Rows"
	box.add_child(rows_box)
	for slot: int in SaveService.SLOT_COUNT:
		_add_row(slot)
	status_label = UiTheme.label("", UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	status_label.name = "Status"
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(status_label)
	back_button = Button.new()
	back_button.name = "Back"
	back_button.text = "Back"
	back_button.pressed.connect(back)
	box.add_child(back_button)
	visible = false
	_bind_service()


func _add_row(slot: int) -> void:
	var row: HBoxContainer = HBoxContainer.new()
	row.name = "Slot%d" % slot
	rows_box.add_child(row)
	var info: Label = UiTheme.label("", UiTheme.TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	info.name = "Info"
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.clip_text = true
	row.add_child(info)
	var save_button: Button = Button.new()
	save_button.name = "Save"
	save_button.text = "Save"
	save_button.pressed.connect(save_to.bind(slot))
	row.add_child(save_button)
	var load_button: Button = Button.new()
	load_button.name = "Load"
	load_button.text = "Load"
	load_button.pressed.connect(load_from.bind(slot))
	row.add_child(load_button)
	slot_labels.append(info)
	save_buttons.append(save_button)
	load_buttons.append(load_button)


func _bind_service() -> void:
	var found: SaveService = SaveService.find(get_tree())
	if found == _service:
		return
	if _service != null and is_instance_valid(_service):
		_service.saved.disconnect(_on_service_result)
		_service.loaded.disconnect(_on_service_result)
	_service = found
	if _service != null:
		_service.saved.connect(_on_service_result)
		_service.loaded.connect(_on_service_result)


## Shows the panel (modal). `return_to` is reopened by Back / cancel (the main menu).
func open(return_to: MainMenu = null) -> void:
	_return_to = return_to
	_save_current.set_pressed_no_signal(false)
	_bind_service()
	visible = true
	refresh()
	status_label.text = "" if _service != null else "No save service in this scene."
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null:
		ui.open_modal(self)
	back_button.grab_focus()


## Hides the panel and gives the input back (UiRoot.close_all calls this).
func close() -> void:
	visible = false
	var focus: Control = get_viewport().gui_get_focus_owner() if get_viewport() != null else null
	if focus != null and is_ancestor_of(focus):
		focus.release_focus()
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null:
		ui.close_modal(self)


## Back: closes and reopens what opened this panel (the main menu), if anything.
func back() -> void:
	var target := _return_to
	_return_to = null
	close()
	if is_instance_valid(target):
		target.open()


func _new_session_selected() -> bool:
	return is_instance_valid(_return_to) and _return_to.has_new_setup() and not _save_current.button_pressed


func _refresh_target() -> void:
	var pending := is_instance_valid(_return_to) and _return_to.has_new_setup()
	_save_current.visible = pending
	var start_new := _new_session_selected()
	var needs_code := start_new and _return_to.selected_mode() == Config.MODE_MECHANIC_TRAINING and _return_to.selected_scenario().is_empty()
	var session := GameSession.find(get_tree())
	var current := str(Config.MODE_TITLES[session.mode]) if session != null else ""
	if session != null and not session.scenario_label().is_empty():
		current += "  ·  " + TrainingCauses.title(session.scenario_label(), session.cause)
	if session != null and session.manual_timing:
		current += "  ·  Manual timing"
	_save_current.text = "Save current game instead  ·  " + current
	if needs_code:
		_target.text = "Go back and choose a code for Mechanic Training before saving."
	elif start_new:
		var choice := str(Config.MODE_TITLES[_return_to.selected_mode()])
		if not _return_to.selected_scenario().is_empty():
			choice += "  ·  " + TrainingCauses.title(_return_to.selected_scenario(), _return_to.selected_cause())
		if _return_to.selected_manual_timing():
			choice += "  ·  Manual timing"
		_target.text = "New game  ·  %s  /  %s  /  Seed %d\nStart & save replaces the current game. Save your progress first to keep it." % [
			choice, String(_return_to.selected_level()).capitalize(), _return_to.selected_seed()]
	else:
		_target.text = "Current game  ·  " + current
	for button: Button in save_buttons:
		button.text = "Start & save" if start_new else "Save"
		button.disabled = needs_code or _service == null


func save_to(slot: int) -> void:
	if _service == null:
		status_label.text = "No save service in this scene."
		return
	if _new_session_selected():
		if slot < 0 or slot >= SaveService.SLOT_COUNT:
			return
		var refused := _return_to.start_selection()
		if not refused.is_empty():
			status_label.text = refused
			status_label.add_theme_color_override(&"font_color", UiTheme.WARN_COLOR)
			return
	_service.save_slot(slot)


func load_from(slot: int) -> void:
	if _service == null:
		status_label.text = "No save service in this scene."
		return
	_service.load_slot(slot)


func _on_service_result(_slot: int, error: String) -> void:
	if visible:
		refresh()
		status_label.text = _service.last_message
		status_label.add_theme_color_override(&"font_color", UiTheme.OK_COLOR if error.is_empty() else UiTheme.WARN_COLOR)


## Rewrites every slot row from SaveService.list_slots().
func refresh() -> void:
	_refresh_target()
	if _service == null:
		for slot: int in slot_labels.size():
			slot_labels[slot].text = "Slot %d: no save service" % slot
			save_buttons[slot].disabled = true
			load_buttons[slot].disabled = true
		return
	for info: Dictionary in _service.list_slots():
		var slot: int = int(info.get("slot", -1))
		if slot < 0 or slot >= slot_labels.size():
			continue
		slot_labels[slot].text = slot_text(info)
		load_buttons[slot].disabled = not bool(info.get("exists", false))


## One slot row's text from a SaveService.list_slots() entry.
static func slot_text(info: Dictionary) -> String:
	var slot: int = int(info.get("slot", -1))
	if not bool(info.get("exists", false)):
		return "Slot %d: empty" % slot
	if not bool(info.get("ok", false)):
		return "Slot %d: cannot be loaded (%s)" % [slot, str(info.get("reason", ""))]
	var mode: String = str(info.get("mode", ""))
	var title: String = str(Config.MODE_TITLES.get(StringName(mode), mode))
	if mode == String(Config.MODE_MECHANIC_TRAINING) and not str(info.get("scenario", "")).is_empty():
		title += " " + TrainingCauses.title(str(info.scenario), str(info.get("cause", "")))
	var saved_at: int = int(float(info.get("saved_at_unix", 0.0)))
	var when: String = Time.get_datetime_string_from_unix_time(saved_at, true) + " UTC" if saved_at > 0 else "unknown time"
	return "Slot %d: %s, %s  ·  %s" % [slot, title, str(info.get("level", "")).capitalize(), when]


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed(&"cancel"):
		back()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"save_game") and _new_session_selected():
		status_label.text = "Choose a slot to start and save the selected game."
		get_viewport().set_input_as_handled()
