class_name SaveLoadPanel
extends Control
## Save slots (modal). One row per SaveService slot: the slot number, when it was saved, its mode
## and level (or why it cannot be loaded), and Save / Load buttons that call
## SaveService.save_slot / load_slot. The service's own message (last_message, or the returned
## refusal) is shown verbatim. The rows refresh on SaveService.saved / loaded.
##
## Opened from the main menu (open(return_to)): "Back" and cancel return to it. close() only
## hides the panel (UiRoot.close_all uses it), so it never reopens anything.

var rows_box: VBoxContainer = null
var status_label: Label = null
var back_button: Button = null
## Per slot: the info label and its Save / Load buttons (index = slot number).
var slot_labels: Array[Label] = []
var save_buttons: Array[Button] = []
var load_buttons: Array[Button] = []

var _service: SaveService = null
var _return_to: Control = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center: CenterContainer = CenterContainer.new()
	center.name = "Center"
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel: PanelContainer = PanelContainer.new()
	panel.name = "Panel"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.custom_minimum_size = Vector2(620.0, 0.0)
	center.add_child(panel)
	var box: VBoxContainer = VBoxContainer.new()
	panel.add_child(box)
	box.add_child(UiTheme.label("Save / Load", UiTheme.TEXT_COLOR, UiTheme.TITLE_FONT_SIZE))
	rows_box = VBoxContainer.new()
	rows_box.name = "Rows"
	box.add_child(rows_box)
	for slot: int in SaveService.SLOT_COUNT:
		_add_row(slot)
	status_label = UiTheme.label("", UiTheme.INFO_COLOR, UiTheme.SMALL_FONT_SIZE)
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
func open(return_to: Control = null) -> void:
	_return_to = return_to
	_bind_service()
	visible = true
	refresh()
	status_label.text = _service.last_message if _service != null else "No save service in this scene."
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
	var target: Control = _return_to
	_return_to = null
	close()
	if target != null and is_instance_valid(target) and target.has_method(&"open"):
		target.call(&"open")


func save_to(slot: int) -> void:
	if _service == null:
		status_label.text = "No save service in this scene."
		return
	var problem: String = _service.save_slot(slot)
	_show_result(problem)


func load_from(slot: int) -> void:
	if _service == null:
		status_label.text = "No save service in this scene."
		return
	var problem: String = _service.load_slot(slot)
	_show_result(problem)


func _show_result(problem: String) -> void:
	refresh()
	status_label.text = _service.last_message if not _service.last_message.is_empty() else problem
	status_label.add_theme_color_override(&"font_color", UiTheme.OK_COLOR if problem.is_empty() else UiTheme.WARN_COLOR)


func _on_service_result(_slot: int, _error: String) -> void:
	if visible:
		refresh()
		status_label.text = _service.last_message


## Rewrites every slot row from SaveService.list_slots().
func refresh() -> void:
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
		save_buttons[slot].disabled = false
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
	var saved_at: int = int(float(info.get("saved_at_unix", 0.0)))
	var when: String = Time.get_datetime_string_from_unix_time(saved_at, true) + " UTC" if saved_at > 0 else "unknown time"
	return "Slot %d: %s - %s, %s" % [slot, when, title, str(info.get("level", "")).capitalize()]


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed(&"cancel"):
		back()
		get_viewport().set_input_as_handled()
