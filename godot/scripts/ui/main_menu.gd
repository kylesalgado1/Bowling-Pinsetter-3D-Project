class_name MainMenu
extends Control
## The main menu (modal). It opens when the scene loads and holds gameplay until the player starts
## or resumes a session; pause_menu (P) and cancel (Esc) reopen it during play.
##
## - Mode, assistance level and seed pickers start a session through GameSession: check_start
##   first (its refusal is shown verbatim), then start(mode, level, seed, scenario).
## - Mechanic Training: a scenario picker over GameSession.training_codes() (supported codes
##   only), each with its Nexgen extended code from data/error_codes/error_codes.json.
## - Expert Challenge: no scenario picker (GameSession draws it hidden) and the expert level.
## - The beginner-only "reveal root cause" toggle goes through GameSession.set_reveal_root_cause.
## - Changing the level of the running session goes through GameSession.set_level: assistance
##   only, the simulation is not restarted.
## - Resume closes the menu; Save / Load and (in a Sandbox session) Sandbox tools open their
##   panels; Quit quits (not in a headless run).
## The disclaimer is Config.DISCLAIMER (SPEC section 25). Nothing here touches the lane directly.

const SEED_MAX: float = 2147483647.0

var mode_picker: OptionButton = null
var level_picker: OptionButton = null
var seed_box: SpinBox = null
var scenario_row: HBoxContainer = null
var scenario_picker: OptionButton = null
var scenario_note: Label = null
var reveal_check: CheckBox = null
var start_button: Button = null
var resume_button: Button = null
var apply_level_button: Button = null
var save_load_button: Button = null
var sandbox_button: Button = null
var quit_button: Button = null
var status_label: Label = null
var session_label: Label = null

var _session: GameSession = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var shade: ColorRect = ColorRect.new()
	shade.name = "Shade"
	shade.color = Color(0.0, 0.0, 0.0, 0.45)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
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
	panel.custom_minimum_size = Vector2(560.0, 0.0)
	center.add_child(panel)
	var box: VBoxContainer = VBoxContainer.new()
	panel.add_child(box)
	_build(box)
	_session = GameSession.find(get_tree())
	if _session != null:
		_session.session_changed.connect(_on_session_changed)
	open()


func _build(box: VBoxContainer) -> void:
	box.add_child(UiTheme.label("BowlingSim2027", UiTheme.TEXT_COLOR, UiTheme.TITLE_FONT_SIZE))
	var disclaimer: Label = UiTheme.label(Config.DISCLAIMER, UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	disclaimer.name = "Disclaimer"
	disclaimer.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	disclaimer.custom_minimum_size = Vector2(520.0, 0.0)
	box.add_child(disclaimer)
	session_label = UiTheme.label("", UiTheme.INFO_COLOR, UiTheme.SMALL_FONT_SIZE)
	session_label.name = "Session"
	box.add_child(session_label)

	var grid: GridContainer = GridContainer.new()
	grid.columns = 2
	box.add_child(grid)
	grid.add_child(UiTheme.label("Mode"))
	mode_picker = OptionButton.new()
	mode_picker.name = "Mode"
	for mode: StringName in Config.modes():
		mode_picker.add_item(str(Config.MODE_TITLES.get(mode, String(mode))))
		mode_picker.set_item_metadata(mode_picker.item_count - 1, String(mode))
	mode_picker.item_selected.connect(_on_pickers_changed)
	grid.add_child(mode_picker)
	grid.add_child(UiTheme.label("Assistance level"))
	level_picker = OptionButton.new()
	level_picker.name = "Level"
	for level: StringName in Config.LEVELS:
		level_picker.add_item(String(level).capitalize())
		level_picker.set_item_metadata(level_picker.item_count - 1, String(level))
	level_picker.item_selected.connect(_on_pickers_changed)
	grid.add_child(level_picker)
	grid.add_child(UiTheme.label("Seed"))
	seed_box = SpinBox.new()
	seed_box.name = "Seed"
	seed_box.min_value = 0.0
	seed_box.max_value = SEED_MAX
	seed_box.step = 1.0
	seed_box.rounded = true
	seed_box.custom_minimum_size = Vector2(160.0, 0.0)
	grid.add_child(seed_box)

	scenario_row = HBoxContainer.new()
	scenario_row.name = "ScenarioRow"
	box.add_child(scenario_row)
	scenario_row.add_child(UiTheme.label("Code to practise"))
	scenario_picker = OptionButton.new()
	scenario_picker.name = "Scenario"
	scenario_picker.add_item("Choose a code")
	scenario_picker.set_item_metadata(0, "")
	for code: String in GameSession.training_codes():
		scenario_picker.add_item(code_title(code))
		scenario_picker.set_item_metadata(scenario_picker.item_count - 1, code)
	scenario_row.add_child(scenario_picker)
	scenario_note = UiTheme.label("", UiTheme.DIM_TEXT_COLOR, UiTheme.SMALL_FONT_SIZE)
	scenario_note.name = "ScenarioNote"
	box.add_child(scenario_note)
	reveal_check = CheckBox.new()
	reveal_check.name = "Reveal"
	reveal_check.text = "Reveal the root cause (beginner only)"
	reveal_check.toggled.connect(_on_reveal_toggled)
	box.add_child(reveal_check)

	var actions: HBoxContainer = HBoxContainer.new()
	box.add_child(actions)
	start_button = _button(actions, "Start", "Start new session", start_session)
	resume_button = _button(actions, "Resume", "Resume", close)
	apply_level_button = _button(actions, "ApplyLevel", "Apply level to this session", apply_level)
	var more: HBoxContainer = HBoxContainer.new()
	box.add_child(more)
	save_load_button = _button(more, "SaveLoad", "Save / Load", open_save_load)
	sandbox_button = _button(more, "Sandbox", "Sandbox tools", open_sandbox)
	quit_button = _button(more, "Quit", "Quit", quit_game)
	status_label = UiTheme.label("", UiTheme.WARN_COLOR, UiTheme.SMALL_FONT_SIZE)
	status_label.name = "Status"
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.custom_minimum_size = Vector2(520.0, 0.0)
	box.add_child(status_label)


func _button(parent: Control, node_name: String, text: String, action: Callable) -> Button:
	var button: Button = Button.new()
	button.name = node_name
	button.text = text
	button.pressed.connect(action)
	parent.add_child(button)
	return button


## "J1 (TS1 Jam)": the code and its Nexgen extended code from the error code data, else the code.
static func code_title(code: String) -> String:
	var entry: Variant = Config.core_data().error_codes.get(code, {})
	if entry is Dictionary:
		var name_value: Variant = (entry as Dictionary).get("extended_code")
		if name_value is String and not (name_value as String).is_empty():
			return "%s (%s)" % [code, name_value]
	return code


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"pause_menu"):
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
		var rig: CameraRig = CameraRig.find(get_tree())
		if rig != null and rig.is_focusing():
			return
		open()
		get_viewport().set_input_as_handled()


func _resume_if_running() -> void:
	if session_active():
		close()
	else:
		_set_status("Start a session first.", UiTheme.WARN_COLOR)


## Shows the menu (modal) with the pickers set to the running session.
func open() -> void:
	visible = true
	_sync_pickers()
	_refresh()
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null:
		ui.open_modal(self)
	if session_active():
		resume_button.grab_focus()
	else:
		start_button.grab_focus()


## Hides the menu and gives the input back to the lane.
func close() -> void:
	visible = false
	var focus: Control = get_viewport().gui_get_focus_owner() if get_viewport() != null else null
	if focus != null and is_ancestor_of(focus):
		focus.release_focus()
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null:
		ui.close_modal(self)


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


func selected_seed() -> int:
	return int(seed_box.value)


## Start: GameSession.check_start, then start; the refusal is shown and nothing changes.
func start_session() -> void:
	if _find_session() == null:
		_set_status("No game session service in this scene.", UiTheme.WARN_COLOR)
		return
	var mode: StringName = selected_mode()
	var level: StringName = selected_level()
	var scenario: String = selected_scenario()
	var refused: String = _session.check_start(mode, level, scenario)
	if refused.is_empty():
		refused = _session.start(mode, level, selected_seed(), scenario)
	if not refused.is_empty():
		_set_status("Not started: %s" % refused, UiTheme.WARN_COLOR)
		return
	var reveal_problem: String = ""
	if level == &"beginner":
		reveal_problem = _session.set_reveal_root_cause(reveal_check.button_pressed)
	if not reveal_problem.is_empty():
		# The session started, but the reveal toggle was refused: keep the menu open to say so.
		_set_status("Started, but %s" % reveal_problem, UiTheme.WARN_COLOR)
		_refresh()
		return
	_set_status("", UiTheme.WARN_COLOR)
	close()


## Changes the running session's assistance level (never the simulation).
func apply_level() -> void:
	if not session_active():
		_set_status("No session is running.", UiTheme.WARN_COLOR)
		return
	var level: StringName = StringName(str(level_picker.get_selected_metadata()))
	var refused: String = _session.set_level(level)
	if refused.is_empty() and level == &"beginner":
		refused = _session.set_reveal_root_cause(reveal_check.button_pressed)
	if refused.is_empty():
		_set_status("Assistance level is now %s (assistance only; the lane is unchanged)." % String(level).capitalize(), UiTheme.OK_COLOR)
	else:
		_set_status(refused, UiTheme.WARN_COLOR)


func open_save_load() -> void:
	var ui: UiRoot = UiRoot.find(get_tree())
	var panel: SaveLoadPanel = ui.panel("save_load_panel") as SaveLoadPanel if ui != null else null
	if panel == null:
		_set_status("Save / Load is not part of this build.", UiTheme.WARN_COLOR)
		return
	close()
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


## Pickers follow the running session only when the menu opens, so a session_changed (a level
## change) never overwrites what the player is picking.
func _sync_pickers() -> void:
	var mode: StringName = Config.game_mode
	var level: StringName = Config.assistance_level
	var seed_value: int = Config.rng_seed
	if session_active():
		mode = _session.mode
		level = _session.level
		seed_value = _session.seed_value
	_select_metadata(mode_picker, String(mode))
	_select_metadata(level_picker, String(level))
	seed_box.set_value_no_signal(float(seed_value))
	var scenario: String = _session.scenario_label() if session_active() else ""
	if not _select_metadata(scenario_picker, scenario):
		scenario_picker.select(0)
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


func _update_picker_rows() -> void:
	var mode: StringName = selected_mode()
	var challenge: bool = mode == Config.MODE_EXPERT_CHALLENGE
	scenario_row.visible = mode == Config.MODE_MECHANIC_TRAINING
	if challenge:
		scenario_note.text = "The Expert Challenge picks a hidden fault from the seed and runs at the expert level."
	else:
		scenario_note.text = ""
	scenario_note.visible = challenge
	level_picker.disabled = challenge
	if challenge:
		_select_metadata(level_picker, String(GameSession.CHALLENGE_LEVEL))
	reveal_check.visible = selected_level() == &"beginner"


func _on_session_changed() -> void:
	_refresh()


## Session line and the buttons that depend on the running session.
func _refresh() -> void:
	var running: bool = session_active()
	resume_button.visible = running
	apply_level_button.visible = running
	sandbox_button.visible = running and _session.mode == Config.MODE_SANDBOX
	if running:
		var state: Dictionary = _session.visible_state()
		var text: String = "Current session: %s, %s, seed %d" % [str(state.get("mode_title", "")), str(state.get("level", "")).capitalize(), int(state.get("seed", 0))]
		var scenario: String = str(state.get("scenario", ""))
		if not scenario.is_empty():
			text += ", code %s" % scenario
		elif bool(state.get("scenario_hidden", false)):
			text += ", hidden scenario"
		session_label.text = text
	else:
		session_label.text = "No session is running."


func _set_status(text: String, color: Color) -> void:
	status_label.text = text
	status_label.add_theme_color_override(&"font_color", color)
