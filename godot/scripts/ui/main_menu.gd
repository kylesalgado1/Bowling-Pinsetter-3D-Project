class_name MainMenu
extends Control
## The main menu (modal). It opens when the scene loads and holds gameplay until the player starts
## or resumes a session; pause_menu (P) and cancel (Esc) reopen it during play.
##
## - Mode, assistance level and seed pickers start a session through GameSession: check_start
##   first (its refusal is shown verbatim), then start(mode, level, seed, scenario).
## - Mechanic Training: a scenario picker over GameSession.training_codes() (supported codes
##   only), each with its Nexgen extended code from data/error_codes/error_codes.json. Below it
##   one button per cause (TrainingCauses). A newly picked code starts on Random.
## - Expert Challenge: no scenario picker (GameSession draws it hidden) and the expert level.
## - The beginner-only "reveal root cause" toggle goes through GameSession.set_reveal_root_cause.
## - GameSession.set_level changes hints and safety checks without restarting the lane.
## - Resume closes the menu; Save / Load and (in a Sandbox session) Sandbox tools open their
##   panels; Quit quits (not in a headless run).
## The disclaimer is Config.DISCLAIMER (SPEC section 25). Nothing here touches the lane directly.

const SEED_MAX: float = 2147483647.0
const EDGE_MARGIN := 16.0
const SPACING := 8
## As wide as the title. The scroll bar fits beside it.
const WIDTH := 441.0
const TrainingCauses := preload("res://scripts/session/training_causes.gd")

var mode_picker: OptionButton = null
var level_picker: OptionButton = null
var timing_picker: OptionButton
var level_note: Label
var seed_box: SpinBox = null
var scenario_row: HBoxContainer = null
var scenario_picker: OptionButton = null
var cause_box: VBoxContainer
var cause_grid: GridContainer
var cause_note: Label
var reveal_check: CheckBox = null
var start_button: Button = null
var resume_button: Button = null
var unstuck_button: Button
var apply_level_button: Button = null
var save_load_button: Button = null
var sandbox_button: Button = null
var fault_button: Button = null
var practice_button: Button
var quit_button: Button = null
var status_label: Label = null
var session_label: Label = null

var _session: GameSession = null
var _opening: bool = true
var _preview: Camera3D
var mechanic_button: Button
var _mode_note: Label
var _view_value: Label
var view_slider: HSlider
var sideways_button: Button
var sideways_reset: Button
var _key_note: Label
var _scroll: ScrollContainer
var _setup: VBoxContainer
var _footer: VBoxContainer
var _listening_for_key: bool = false
var _causes := ButtonGroup.new()
## The code whose causes the grid shows.
var _cause_code: String = ""


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# The title view uses the live venue. Pausing leaves the player's own camera in place.
	_preview = Camera3D.new()
	_preview.name = "LanePreview"
	_preview.fov = 43.0
	add_child(_preview)
	_preview.position = Vector3(4.40, 0.67, -10.25)
	_preview.look_at(Vector3(1.30, 0.91, -16.6))
	var board: Control = Control.new()
	board.name = "Board"
	board.mouse_filter = Control.MOUSE_FILTER_IGNORE
	board.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	board.draw.connect(_draw_board.bind(board))
	add_child(board)
	var column := VBoxContainer.new()
	column.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
	column.offset_left = 55.0
	column.offset_right = 502.0
	column.offset_top = EDGE_MARGIN
	column.offset_bottom = -EDGE_MARGIN
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_theme_constant_override(&"separation", SPACING)
	add_child(column)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.follow_focus = true
	column.add_child(_scroll)
	_setup = _stack(_scroll)
	_footer = _stack(column)
	_build(_setup)
	_build_footer(_footer)
	for changed: Signal in [resized, _setup.minimum_size_changed, _footer.minimum_size_changed]:
		changed.connect(_fit)
	_fit()
	_session = GameSession.find(get_tree())
	if _session != null:
		_session.session_changed.connect(_on_session_changed)
		EventBus.session_started.connect(_on_session_started)
	var saves := SaveService.find(get_tree())
	if saves != null:
		saves.loaded.connect(_on_loaded)
	_sync_pickers()
	open()


func _stack(parent: Control) -> VBoxContainer:
	var stack := VBoxContainer.new()
	stack.custom_minimum_size.x = WIDTH
	stack.size_flags_horizontal = SIZE_SHRINK_BEGIN
	stack.add_theme_constant_override(&"separation", SPACING)
	parent.add_child(stack)
	return stack


## A code with many causes is taller than a small window. The settings scroll then, and the start
## buttons below them stay in view.
func _fit() -> void:
	var room := size.y - EDGE_MARGIN * 2.0 - SPACING - _footer.get_combined_minimum_size().y
	_scroll.custom_minimum_size.y = clampf(_setup.get_combined_minimum_size().y, 0.0, maxf(0.0, room))


func _build(box: VBoxContainer) -> void:
	var title: HBoxContainer = HBoxContainer.new()
	title.add_theme_constant_override(&"separation", 12)
	box.add_child(title)
	var logo: Control = Control.new()
	logo.custom_minimum_size = Vector2(56, 52)
	logo.draw.connect(_draw_mark.bind(logo))
	title.add_child(logo)
	var wordmark: Label = UiTheme.label("BOWLING SIM", UiTheme.TEXT_COLOR, 40)
	wordmark.add_theme_font_override(&"font", UiTheme.stencil_font())
	title.add_child(wordmark)
	var year: Label = UiTheme.label("2027", UiTheme.DIM_TEXT_COLOR, 40)
	year.add_theme_font_override(&"font", UiTheme.stencil_font())
	title.add_child(year)
	_mode_note = UiTheme.label("", UiTheme.DIM_TEXT_COLOR, 15)
	_mode_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_mode_note.custom_minimum_size = Vector2(412, 49)
	box.add_child(_mode_note)
	box.add_child(HSeparator.new())
	session_label = UiTheme.label("", UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	session_label.name = "Session"
	session_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(session_label)

	var grid: GridContainer = GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override(&"v_separation", 7)
	grid.add_theme_constant_override(&"h_separation", 20)
	box.add_child(grid)
	grid.add_child(UiTheme.label("Mode"))
	mode_picker = OptionButton.new()
	mode_picker.name = "Mode"
	for mode: StringName in Config.modes():
		mode_picker.add_item(str(Config.MODE_TITLES.get(mode, String(mode))))
		mode_picker.set_item_metadata(mode_picker.item_count - 1, String(mode))
	mode_picker.item_selected.connect(_on_pickers_changed)
	mode_picker.size_flags_horizontal = SIZE_EXPAND_FILL
	grid.add_child(mode_picker)
	grid.add_child(UiTheme.label("Difficulty"))
	var level_box := VBoxContainer.new()
	level_box.add_theme_constant_override(&"separation", 3)
	grid.add_child(level_box)
	level_picker = OptionButton.new()
	level_picker.name = "Level"
	for level: StringName in Config.LEVELS:
		level_picker.add_item(String(level).capitalize())
		level_picker.set_item_metadata(level_picker.item_count - 1, String(level))
	level_picker.item_selected.connect(_on_pickers_changed)
	level_box.add_child(level_picker)
	level_note = UiTheme.label("", UiTheme.DIM_TEXT_COLOR, 14)
	level_note.name = "LevelNote"
	level_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	level_box.add_child(level_note)
	grid.add_child(UiTheme.label("Pin timing"))
	timing_picker = OptionButton.new()
	timing_picker.name = "PinTiming"
	timing_picker.add_item("Training · %d s" % (ControllerMonitors.LOAD_MS / 1000))
	timing_picker.add_item("Manual · %d s load" % (ControllerMonitors.MANUAL_LOAD_MS / 1000))
	timing_picker.tooltip_text = "Training gives both pin checks the same delay.\nManual uses Brunswick’s load timeout. In that profile,\nthe simulator reports missed pins at the diagnostic sample."
	timing_picker.item_selected.connect(_on_pickers_changed)
	timing_picker.size_flags_horizontal = SIZE_EXPAND_FILL
	grid.add_child(timing_picker)
	grid.add_child(UiTheme.label("Seed"))
	seed_box = SpinBox.new()
	seed_box.name = "Seed"
	seed_box.min_value = 0.0
	seed_box.max_value = SEED_MAX
	seed_box.step = 1.0
	seed_box.rounded = true
	seed_box.value_changed.connect(_refresh.unbind(1))
	seed_box.custom_minimum_size = Vector2(160.0, 0.0)
	grid.add_child(seed_box)
	grid.add_child(UiTheme.label("Field of view"))
	var view: HBoxContainer = HBoxContainer.new()
	grid.add_child(view)
	view_slider = HSlider.new()
	view_slider.name = "FieldOfView"
	view_slider.size_flags_horizontal = SIZE_EXPAND_FILL
	view_slider.min_value = Config.FOV_MIN_DEG
	view_slider.max_value = Config.FOV_MAX_DEG
	view_slider.step = 1.0
	view_slider.value_changed.connect(_set_view)
	view_slider.tooltip_text = "A lower angle makes nearby machinery look larger."
	view.add_child(view_slider)
	_view_value = UiTheme.label("", UiTheme.ACCENT)
	_view_value.custom_minimum_size.x = 40
	view.add_child(_view_value)

	# An independent row leaves the mode and assistance selectors their full width.
	var binding: HBoxContainer = HBoxContainer.new()
	box.add_child(binding)
	var action: Label = UiTheme.label("Toggle Sideways Movement")
	action.size_flags_horizontal = SIZE_EXPAND_FILL
	binding.add_child(action)
	sideways_button = _button(binding, "ToggleSideways", "", _listen_for_key)
	sideways_button.size_flags_horizontal = SIZE_SHRINK_END
	sideways_button.custom_minimum_size.x = 106
	sideways_button.clip_text = true
	sideways_button.focus_exited.connect(_end_key_capture)
	sideways_reset = _button(binding, "ResetSideways", "Reset", _bind_sideways.bind(Config.DEFAULT_SIDEWAYS_KEY))
	sideways_reset.size_flags_horizontal = SIZE_SHRINK_END
	sideways_reset.tooltip_text = "Restore the default key (%s)." % OS.get_keycode_string(Config.DEFAULT_SIDEWAYS_KEY)
	_key_note = UiTheme.label("", UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	_key_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_key_note.hide()
	box.add_child(_key_note)

	scenario_row = HBoxContainer.new()
	scenario_row.name = "ScenarioRow"
	box.add_child(scenario_row)
	scenario_row.add_child(UiTheme.label("Code to practise"))
	scenario_picker = OptionButton.new()
	scenario_picker.name = "Scenario"
	scenario_picker.fit_to_longest_item = false
	scenario_picker.size_flags_horizontal = SIZE_EXPAND_FILL
	scenario_picker.clip_text = true
	scenario_picker.add_item("Choose a code")
	scenario_picker.set_item_metadata(0, "")
	for code: String in GameSession.training_codes():
		scenario_picker.add_item(code_title(code))
		scenario_picker.set_item_metadata(scenario_picker.item_count - 1, code)
	scenario_picker.item_selected.connect(_on_pickers_changed)
	scenario_row.add_child(scenario_picker)
	cause_box = VBoxContainer.new()
	cause_box.name = "CauseBox"
	box.add_child(cause_box)
	cause_box.add_child(UiTheme.label("Cause"))
	cause_grid = GridContainer.new()
	cause_grid.name = "Causes"
	cause_grid.columns = 2
	cause_box.add_child(cause_grid)
	cause_note = UiTheme.label("", UiTheme.DIM_TEXT_COLOR, 14)
	cause_note.name = "CauseNote"
	cause_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	cause_box.add_child(cause_note)
	reveal_check = CheckBox.new()
	reveal_check.name = "Reveal"
	reveal_check.text = "Reveal the root cause"
	reveal_check.toggled.connect(_on_reveal_toggled)
	box.add_child(reveal_check)
	var practice := HBoxContainer.new()
	box.add_child(practice)
	fault_button = _button(practice, "FaultSettings", "Fault settings    F6", open_fault_settings)
	practice_button = _button(practice, "StartPractice", "Start fault practice", _quick_practice)
	practice_button.add_theme_stylebox_override(&"normal", UiTheme.action_style(UiTheme.PLATE_DOWN, UiTheme.ACCENT))
	practice_button.add_theme_color_override(&"font_color", UiTheme.ACCENT)
	practice_button.tooltip_text = "Enter as a mechanic and run one unscored cycle with your saved probabilities."
	fault_button.tooltip_text = "Edit lane and pair settings for Sandbox and Bowling Center Operations."


func _build_footer(box: VBoxContainer) -> void:
	var actions: HBoxContainer = HBoxContainer.new()
	box.add_child(actions)
	start_button = _button(actions, "Start", "Start bowling", start_session)
	start_button.add_theme_stylebox_override(&"normal", UiTheme.action_style(UiTheme.ACCENT, UiTheme.ACCENT))
	start_button.add_theme_stylebox_override(&"hover", UiTheme.action_style(Color("fffaf0"), UiTheme.ACCENT))
	start_button.add_theme_stylebox_override(&"pressed", UiTheme.action_style(UiTheme.DIM_TEXT_COLOR, UiTheme.ACCENT))
	for state: StringName in [&"font_color", &"font_focus_color", &"font_hover_color", &"font_pressed_color"]:
		start_button.add_theme_color_override(state, UiTheme.INK_COLOR)
	start_button.custom_minimum_size.y = 48
	mechanic_button = _button(actions, "Mechanic", "Start as mechanic", _start_as_mechanic)
	resume_button = _button(actions, "Resume", "Resume", close)
	unstuck_button = _button(actions, "Unstuck", "Unstuck  [%s]" % MechanicUiText.key_name(&"unstuck"), _unstuck)
	unstuck_button.tooltip_text = "Move to clear floor and keep the current repair."
	var more: HBoxContainer = HBoxContainer.new()
	box.add_child(more)
	apply_level_button = _button(more, "ApplyLevel", "Apply level", apply_level)
	save_load_button = _button(more, "SaveLoad", "Save / Load", open_save_load)
	sandbox_button = _button(more, "Sandbox", "Sandbox tools", open_sandbox)
	quit_button = _button(more, "Quit", "Quit", quit_game)
	status_label = UiTheme.label("", UiTheme.WARN_COLOR, UiTheme.SMALL_FONT_SIZE)
	status_label.name = "Status"
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.hide()
	box.add_child(status_label)
	box.add_child(HSeparator.new())
	var disclaimer: Label = UiTheme.label(Config.DISCLAIMER, UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	disclaimer.name = "Disclaimer"
	disclaimer.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(disclaimer)


func _draw_mark(logo: Control) -> void:
	# The rack on the masking units, with the head pin in the hall's oxblood.
	for row: int in 4:
		for i: int in 4 - row:
			var at: Vector2 = Vector2(28.0 + (i - (3 - row) * 0.5) * 13.5, logo.size.y * 0.5 - 18.0 + row * 11.8)
			Ink.disc(logo, at, 5.4, ShotGuide.MOVE if row == 3 else UiTheme.TEXT_COLOR)


## A charcoal board down the left side. Its edge is the lane's foot rule: a tick for each foot from
## the foul line, a longer one at five and the number at ten.
func _draw_board(board: Control) -> void:
	const EDGE: float = 536.0
	board.draw_rect(Rect2(0.0, 0.0, EDGE, board.size.y), Color("17181af7"))
	board.draw_line(Vector2(EDGE, 0.0), Vector2(EDGE, board.size.y), UiTheme.DIM_TEXT_COLOR, 1.5)
	var foot: float = board.size.y / 60.0
	for i: int in range(1, 60):
		var y: float = board.size.y - i * foot
		var length: float = 18.0 if i % 10 == 0 else (11.0 if i % 5 == 0 else 6.0)
		board.draw_line(Vector2(EDGE - length, y), Vector2(EDGE, y), UiTheme.DIM_TEXT_COLOR if i % 5 == 0 else UiTheme.PANEL_BORDER, 1.0)
		if i % 10 == 0:
			board.draw_string(UiTheme.stencil_font(), Vector2(EDGE - 44.0, y + 6.0), str(i), HORIZONTAL_ALIGNMENT_RIGHT, 22.0, 17, UiTheme.DIM_TEXT_COLOR)


## The F6 shortcut can start a session only at the title screen. Opening
## settings during play must never discard a game or a repair in progress.
func at_title() -> bool:
	return visible and _opening


func _quick_practice() -> void:
	var problem := start_practice(_session.profiles.practice_lane())
	if not problem.is_empty():
		if not visible:
			open()
		_set_status(problem, UiTheme.WARN_COLOR)


func start_practice(number: int = 1) -> String:
	if not at_title():
		return "Start a new Center Operations or Sandbox session from the menu."
	if _session == null or _session.profiles.selected < 0:
		return "Save a fault profile in F6 first."
	if number < 1 or number > 4:
		return "Choose a practice lane from 01 to 04."
	if selected_mode() != Config.MODE_SANDBOX:
		_select_metadata(mode_picker, String(Config.MODE_CENTER_OPERATIONS))
	_update_picker_rows()
	_start_as_mechanic()
	return status_label.text if visible else _session.start_practice(number)


func _start_as_mechanic() -> void:
	start_session(true)
	if visible:
		return # Stay on the menu for the session's refusal, e.g. a missing training code.
	enter_service_aisle()


func enter_service_aisle() -> void:
	var player: PlayerController = PlayerController.find(get_tree())
	if player != null:
		player.set_role(PlayerController.ROLE_MECHANIC)
		# Mechanic launches use the aisle entrance. M still changes role in place.
		var aisle: ServiceAisle = get_tree().get_first_node_in_group(ServiceAisle.GROUP) as ServiceAisle
		if aisle != null:
			player.global_position = Vector3((aisle.inner_x + aisle.outer_x) * 0.5, aisle.floor_top_y, aisle.front_z + 0.52)
		player.set_look(0.0, -0.06)


func _set_view(value: float) -> void:
	Config.set_fov_deg(value)
	_view_value.text = "%d°" % roundi(Config.fov_deg)


func _button(parent: Control, node_name: String, text: String, action: Callable) -> Button:
	var button: Button = Button.new()
	button.name = node_name
	button.text = text
	button.size_flags_horizontal = SIZE_EXPAND_FILL
	button.pressed.connect(action)
	parent.add_child(button)
	return button


## "J1 (TS1 Jam)": the code and its Nexgen extended code from the error code data, else the code.
static func code_title(code: String) -> String:
	if code == "BA":
		return "BA · Ball accelerator"
	var entry: Variant = Config.core_data().error_codes.get(code, {})
	if entry is Dictionary:
		var name_value: Variant = (entry as Dictionary).get("extended_code")
		if name_value is String and not (name_value as String).is_empty():
			return "%s (%s)" % [code, name_value]
	return code


func _listen_for_key() -> void:
	sideways_button.grab_focus()
	_listening_for_key = true
	sideways_button.text = "Press a key"
	_show_key_note("Press a new key or Esc to cancel.", UiTheme.TEXT_COLOR)


func _show_key_note(message: String, color: Color = UiTheme.WARN_COLOR) -> void:
	_key_note.text = message
	_key_note.add_theme_color_override(&"font_color", color)
	_key_note.show()
	# Include feedback below the binding row on short screens.
	_scroll.ensure_control_visible.call_deferred(_key_note)


func _end_key_capture() -> void:
	_listening_for_key = false
	_key_note.hide()
	var label: String = MechanicUiText.key_name(Config.TOGGLE_SIDEWAYS)
	sideways_button.text = label
	sideways_button.tooltip_text = "Change key (%s)" % label
	sideways_reset.disabled = label == OS.get_keycode_string(Config.DEFAULT_SIDEWAYS_KEY)


func _bind_sideways(code: Key) -> void:
	var problem: String = Config.set_sideways_key(code)
	if problem.is_empty():
		_end_key_capture()
	else:
		_show_key_note(problem + (" Try another key or Esc." if _listening_for_key else ""))


## Capture before GUI shortcuts, save/load and pause handlers can consume the proposed key.
func _input(event: InputEvent) -> void:
	if not _listening_for_key or not visible:
		return
	if event.is_action_pressed(&"cancel"):
		_end_key_capture()
		get_viewport().set_input_as_handled()
		return
	var key: InputEventKey = event as InputEventKey
	if key == null:
		return
	get_viewport().set_input_as_handled()
	if not key.pressed or key.echo:
		return
	var code: Key = key.physical_keycode if key.physical_keycode != KEY_NONE else key.keycode
	if code == KEY_ESCAPE:
		_end_key_capture()
	elif key.get_modifiers_mask() != 0:
		_show_key_note("Choose a single key without modifiers or press Esc.")
	else:
		_bind_sideways(code)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"unstuck"):
		var ui := UiRoot.find(get_tree())
		if not visible and ui != null and ui.is_capturing():
			return
		if _can_unstick():
			_unstuck()
			get_viewport().set_input_as_handled()
	elif visible and event.is_action_pressed(&"save_game") and has_new_setup():
		# F5 must not overwrite slot zero with the game behind the menu.
		open_save_load()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"pause_menu"):
		if visible:
			_resume_if_running()
		else:
			var ui: UiRoot = UiRoot.find(get_tree())
			if ui != null:
				ui.close_all()
			open()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"cancel"):
		if visible:
			_resume_if_running()
			get_viewport().set_input_as_handled()
			return
		# Another panel's cancel (it closes itself) or the camera's close-up release come first.
		var ui_root: UiRoot = UiRoot.find(get_tree())
		if ui_root != null and (ui_root.has_modal() or ui_root.other_panel_wants_cancel(self)):
			return
		var player := PlayerController.find(get_tree())
		if player != null and player.inspection != null:
			player.leave_inspection()
			get_viewport().set_input_as_handled()
			return
		var rig: CameraRig = CameraRig.find(get_tree())
		if rig != null and rig.is_focusing():
			return
		open()
		get_viewport().set_input_as_handled()


func _can_unstick() -> bool:
	var player := PlayerController.find(get_tree())
	return not _opening and session_active() and player != null and player.role == PlayerController.ROLE_MECHANIC


func _unstuck() -> void:
	if not _can_unstick():
		return
	var why := PlayerController.find(get_tree()).unstuck()
	if not why.is_empty():
		if not visible:
			open()
		_set_status(why, UiTheme.WARN_COLOR)
	elif visible:
		close()


func _resume_if_running() -> void:
	if session_active():
		close()
	else:
		_set_status("Start a session first.", UiTheme.WARN_COLOR)


## Back and Esc keep a pending session choice. A real start or load
## replaces it through session_started, even when the menu is hidden.
func open() -> void:
	visible = true
	if _opening:
		_preview.make_current()
	_dim_hud(true)
	if not has_new_setup():
		_sync_pickers()
	else:
		_update_picker_rows()
	_refresh()
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null:
		ui.open_modal(self)
	if resume_button.visible:
		resume_button.grab_focus()
	else:
		start_button.grab_focus()
	_reveal_causes()


## Hides the menu and gives the input back to the lane.
func close() -> void:
	_leave_title()
	_hide_menu()


func _leave_title() -> void:
	if not _opening:
		return
	_opening = false
	var rig := CameraRig.find(get_tree())
	if rig != null:
		rig.camera.make_current()
	_preview.queue_free()


func _hide_menu() -> void:
	_end_key_capture()
	visible = false
	_dim_hud(false)
	var focus: Control = get_viewport().gui_get_focus_owner() if get_viewport() != null else null
	if focus != null and is_ancestor_of(focus):
		focus.release_focus()
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null:
		ui.close_modal(self)


## Keep the live HUD state (score and role changes) while the menu covers it.
func _dim_hud(dim: bool) -> void:
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui == null:
		return
	for id: String in ["bowling_hud", "mechanic_hud", "challenge_hud", "workstation", "assistant_panel"]:
		var hud: Control = ui.panel(id)
		if hud != null:
			hud.modulate.a = 0.0 if dim else 1.0


func session_active() -> bool:
	return _find_session() != null and _session.active


func _find_session() -> GameSession:
	if _session == null:
		_session = GameSession.find(get_tree())
		if _session != null and not _session.session_changed.is_connected(_on_session_changed):
			_session.session_changed.connect(_on_session_changed)
	return _session


func selected_mode() -> StringName:
	return StringName(str(mode_picker.get_selected_metadata())) if mode_picker.selected >= 0 else &""


func selected_level() -> StringName:
	if selected_mode() == Config.MODE_EXPERT_CHALLENGE:
		return GameSession.CHALLENGE_LEVEL
	return StringName(str(level_picker.get_selected_metadata())) if level_picker.selected >= 0 else &""


## The picked Mechanic Training code; "" in every other mode (Expert Challenge draws it hidden).
func selected_scenario() -> String:
	if selected_mode() != Config.MODE_MECHANIC_TRAINING or scenario_picker.selected < 0:
		return ""
	return str(scenario_picker.get_selected_metadata())


## The pressed cause button of the picked code, "" without a code.
func selected_cause() -> String:
	if selected_scenario().is_empty():
		return ""
	return str(_causes.get_pressed_button().get_meta(&"cause"))


func select_cause(id: String) -> void:
	for button: Button in cause_grid.get_children():
		button.set_pressed_no_signal(button.get_meta(&"cause") == id)


## One button per cause of `code`. The player picks one and then starts.
func _show_causes(code: String) -> void:
	if code == _cause_code:
		return
	_cause_code = code
	for old: Node in cause_grid.get_children():
		old.free()
	if code.is_empty():
		return
	var choices := PackedStringArray([TrainingCauses.RANDOM])
	choices.append_array(TrainingCauses.ids(code))
	for id: String in choices:
		var button := _button(cause_grid, id, TrainingCauses.label(code, id), _on_pickers_changed.bind(0))
		button.toggle_mode = true
		button.button_group = _causes
		button.set_meta(&"cause", id)
		button.add_theme_font_size_override(&"font_size", 14)
		for state: StringName in [&"pressed", &"hover_pressed"]:
			button.add_theme_stylebox_override(state, UiTheme.action_style(UiTheme.ACCENT, UiTheme.ACCENT))
		for state: StringName in [&"font_pressed_color", &"font_hover_pressed_color"]:
			button.add_theme_color_override(state, UiTheme.INK_COLOR)
	select_cause(TrainingCauses.RANDOM)
	_reveal_causes()


## The buttons can lie below the edge. They have their place after the next layout.
func _reveal_causes() -> void:
	await get_tree().process_frame
	if cause_box.is_visible_in_tree():
		_scroll.ensure_control_visible(cause_box)


func selected_seed() -> int:
	return int(seed_box.value)


func selected_manual_timing() -> bool:
	return timing_picker.selected == 1


## Assistance can be changed in place. Only these choices require a fresh lane.
func has_new_setup() -> bool:
	return session_active() and (selected_mode() != _session.mode \
		or selected_scenario() != _session.scenario_label() or selected_seed() != _session.seed_value \
		or selected_manual_timing() != _session.manual_timing \
		or (not selected_scenario().is_empty() and selected_cause() != _running_cause()))


## A session started without a cause, or saved before there was a choice, counts as Random.
func _running_cause() -> String:
	return _session.cause if not _session.cause.is_empty() else TrainingCauses.RANDOM


## Both Start and Start & save use the same validated session startup.
func start_session(as_mechanic: bool = false) -> void:
	var refused := start_selection(as_mechanic)
	if not refused.is_empty():
		_set_status("Not started: %s" % refused, UiTheme.WARN_COLOR)
		return
	close()


func start_selection(as_mechanic: bool = false) -> String:
	if _find_session() == null:
		return "No game session service in this scene."
	var reveal := reveal_check.button_pressed
	var level := selected_level()
	# From the pause menu a mechanic stays at the machine, with nobody to throw the ball.
	var player := PlayerController.find(get_tree())
	if not _opening and player != null and player.role == PlayerController.ROLE_MECHANIC:
		as_mechanic = true
	var problem := _session.start(selected_mode(), level, selected_seed(), selected_scenario(), as_mechanic, 1, selected_manual_timing(), selected_cause())
	if not problem.is_empty():
		return problem
	if level == &"beginner":
		problem = _session.set_reveal_root_cause(reveal)
		reveal_check.set_pressed_no_signal(Config.reveal_root_cause)
	_leave_title()
	return problem


## Apply the level to the current lane without starting a new session.
func apply_level() -> void:
	if not session_active():
		_set_status("No session is running.", UiTheme.WARN_COLOR)
		return
	var level: StringName = StringName(str(level_picker.get_selected_metadata()))
	var refused: String = _session.set_level(level)
	if refused.is_empty() and level == &"beginner":
		refused = _session.set_reveal_root_cause(reveal_check.button_pressed)
	if refused.is_empty():
		_set_status("%s difficulty applied to this session." % String(level).capitalize(), UiTheme.OK_COLOR)
	else:
		_set_status(refused, UiTheme.WARN_COLOR)


func open_save_load() -> void:
	var ui: UiRoot = UiRoot.find(get_tree())
	var panel: SaveLoadPanel = ui.panel("save_load_panel") as SaveLoadPanel if ui != null else null
	if panel == null:
		_set_status("Save / Load is not part of this build.", UiTheme.WARN_COLOR)
		return
	# Browsing slots is a detour, not the end of the title screen.
	_hide_menu()
	panel.open(self)


func open_sandbox() -> void:
	if not session_active() or _session.mode != Config.MODE_SANDBOX:
		_set_status("Sandbox tools need a Sandbox session: pick Sandbox and press Start.", UiTheme.WARN_COLOR)
		return
	var ui: UiRoot = UiRoot.find(get_tree())
	var panel: SandboxPanel = ui.panel("sandbox_panel") as SandboxPanel if ui != null else null
	if panel == null:
		_set_status("The sandbox tools are not part of this build.", UiTheme.WARN_COLOR)
		return
	close()
	panel.open(self)


func refresh_mode_note() -> void:
	if visible:
		_update_picker_rows()


func open_fault_settings() -> void:
	# Leave the pickers and preview intact underneath the settings.
	var panel := UiRoot.find(get_tree()).panel("fault_settings")
	if panel != null:
		panel.call(&"open")


func quit_game() -> void:
	if DisplayServer.get_name() == "headless":
		_set_status("Quit is not available in a headless run.", UiTheme.WARN_COLOR)
		return
	get_tree().quit()


func _on_reveal_toggled(on: bool) -> void:
	# Applies right away only to a running beginner session; otherwise it is used on Start.
	if session_active() and _session.level == &"beginner" and selected_level() == &"beginner":
		var refused: String = _session.set_reveal_root_cause(on)
		if not refused.is_empty():
			_set_status(refused, UiTheme.WARN_COLOR)


func _on_session_started(_mode: StringName, _level: StringName, _scenario: String) -> void:
	_set_status("", UiTheme.WARN_COLOR)
	_sync_pickers()


func _on_loaded(_slot: int, error: String) -> void:
	if error.is_empty():
		_leave_title()
		_update_picker_rows()
		_refresh()


## Ordinary session_changed signals (e.g. challenge progress) must not overwrite the draft.
func _sync_pickers() -> void:
	_end_key_capture()
	view_slider.set_value_no_signal(Config.fov_deg)
	_view_value.text = "%d°" % roundi(Config.fov_deg)
	var mode: StringName = Config.game_mode
	var level: StringName = Config.assistance_level
	var seed_value: int = Config.rng_seed
	if session_active():
		mode = _session.mode
		level = _session.level
		seed_value = _session.seed_value
	_select_metadata(mode_picker, String(mode))
	_select_metadata(level_picker, String(level))
	timing_picker.select(1 if session_active() and _session.manual_timing else 0)
	seed_box.set_value_no_signal(float(seed_value))
	var scenario: String = _session.scenario_label() if session_active() else ""
	if not _select_metadata(scenario_picker, scenario):
		scenario_picker.select(0)
	_show_causes(selected_scenario())
	if not selected_scenario().is_empty():
		select_cause(_running_cause())
	reveal_check.set_pressed_no_signal(Config.reveal_root_cause)
	_update_picker_rows()


static func _select_metadata(picker: OptionButton, value: String) -> bool:
	for index: int in picker.item_count:
		if str(picker.get_item_metadata(index)) == value:
			picker.select(index)
			return true
	return false


func _on_pickers_changed(_index: int) -> void:
	_update_picker_rows()
	_refresh()


func _update_picker_rows() -> void:
	var mode: StringName = selected_mode()
	_show_causes(selected_scenario())
	var practice_lane := _session.profiles.practice_lane() if _opening and _session != null else 0
	practice_button.visible = practice_lane > 0 and (mode == Config.MODE_FREE_BOWLING or mode in FaultProfiles.MODES)
	practice_button.text = "Start fault practice  ·  %02d" % practice_lane
	mechanic_button.text = "Explore as mechanic" if mode == Config.MODE_FREE_BOWLING else "Start as mechanic"
	match mode:
		Config.MODE_FREE_BOWLING:
			if practice_button.visible:
				_mode_note.text = "Free Bowling keeps faults off. Start fault practice to run lane %02d with your saved rates." % practice_lane
			elif _session != null and _session.profiles.selected >= 0:
				_mode_note.text = "Free Bowling keeps faults off. Use F6 to set rates for Center Operations or Sandbox."
			else:
				_mode_note.text = "Bowl ten frames or explore the machines. Press M on the approach to switch roles."
		Config.MODE_CENTER_OPERATIONS:
			_mode_note.text = "Run a live lane. Handle customer incidents and diagnose faults between deliveries."
		Config.MODE_MECHANIC_TRAINING:
			_mode_note.text = _training_note(selected_scenario())
		Config.MODE_EXPERT_CHALLENGE:
			_mode_note.text = "Find and repair a hidden fault against the clock. The seed sets the scenario."
		Config.MODE_SANDBOX:
			_mode_note.text = "Experiment with the machines. Press F9 for sandbox tools and fault controls."
	var challenge: bool = mode == Config.MODE_EXPERT_CHALLENGE
	scenario_row.visible = mode == Config.MODE_MECHANIC_TRAINING
	cause_box.visible = not selected_scenario().is_empty()
	if cause_box.visible:
		cause_note.text = TrainingCauses.note(selected_scenario(), selected_cause())
	level_picker.disabled = challenge
	if challenge:
		_select_metadata(level_picker, String(GameSession.CHALLENGE_LEVEL))
	match selected_level():
		&"beginner":
			level_note.text = "Step-by-step help. Safety steps are optional in the simulator."
		&"intermediate":
			level_note.text = "The safety audit records skipped steps without blocking repairs."
		&"expert":
			level_note.text = "No repair hints. Safety steps are required before repairs."
	reveal_check.visible = selected_level() == &"beginner"


## When the code of an exercise appears.
func _training_note(code: String) -> String:
	if code.is_empty():
		return "Choose a code to practise, then its cause." + ("" if _opening else " Resume keeps the current game.")
	if NexgenCycle.is_load(code) or NexgenCycle.is_detector_test(code):
		return MechanicUiText.timing_note(selected_manual_timing()) + " No throw needed."
	match code:
		"BA":
			return "A stuck ball stalls the accelerator motor, which overheats after 4 seconds under power. A bad AS cable shows BA right away. No throw needed."
		"EJ":
			return "EJ appears after 6 seconds without an EC pulse. No throw needed."
		"EL":
			return "EL appears after the pin count switch has been closed for 5 seconds. No throw needed."
	return "As a mechanic you see %s right away. As a bowler you get it with your first ball." % code


func _on_session_changed() -> void:
	_refresh()


## Session line and the buttons that depend on the running session.
func _refresh() -> void:
	var running: bool = session_active()
	mechanic_button.visible = _opening
	start_button.text = "Start bowling" if _opening else "Start new session"
	if not _opening and selected_mode() == Config.MODE_MECHANIC_TRAINING and has_new_setup():
		start_button.text = "Start training"
	resume_button.visible = running and not _opening
	unstuck_button.visible = _can_unstick()
	apply_level_button.visible = resume_button.visible and not has_new_setup()
	session_label.visible = resume_button.visible
	sandbox_button.visible = running and _session.mode == Config.MODE_SANDBOX
	if running:
		var state: Dictionary = _session.visible_state()
		var text: String = "%s   /   %s   /   Seed %d" % [str(state.get("mode_title", "")), str(state.get("level", "")).capitalize(), int(state.get("seed", 0))]
		var scenario: String = str(state.get("scenario", ""))
		if not scenario.is_empty():
			text += "   /   " + TrainingCauses.title(scenario, _session.cause)
		text += "   /   " + ("Manual timing" if state.manual_timing else "Training timing")
		session_label.text = "Playing  ·  " + text
	else:
		session_label.text = "No session is running."


func _set_status(text: String, color: Color) -> void:
	status_label.text = text
	status_label.visible = not text.is_empty()
	status_label.add_theme_color_override(&"font_color", color)
