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
var _listening_for_key: bool = false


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
	var shade: TextureRect = TextureRect.new()
	var texture: GradientTexture2D = GradientTexture2D.new()
	var wash: Gradient = Gradient.new()
	wash.offsets = PackedFloat32Array([0.0, 0.33, 0.58, 1.0])
	wash.colors = PackedColorArray([Color("050e19ff"), Color("071521f7"), Color("0715214a"), Color("07152112")])
	texture.gradient = wash
	texture.width = 512
	texture.height = 1
	shade.name = "Shade"
	shade.texture = texture
	shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(shade)
	_scroll = ScrollContainer.new()
	_scroll.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
	_scroll.offset_left = 55.0
	_scroll.offset_right = 502.0
	_scroll.offset_top = 16.0
	_scroll.offset_bottom = -16.0
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.follow_focus = true
	add_child(_scroll)
	var align: CenterContainer = CenterContainer.new()
	align.size_flags_vertical = SIZE_EXPAND_FILL
	_scroll.add_child(align)
	var box: VBoxContainer = VBoxContainer.new()
	box.custom_minimum_size.x = 422.0
	box.size_flags_vertical = SIZE_SHRINK_CENTER
	box.add_theme_constant_override(&"separation", 11)
	align.add_child(box)
	_build(box)
	_session = GameSession.find(get_tree())
	if _session != null:
		_session.session_changed.connect(_on_session_changed)
	open()


func _build(box: VBoxContainer) -> void:
	var title: HBoxContainer = HBoxContainer.new()
	title.add_theme_constant_override(&"separation", 12)
	box.add_child(title)
	var logo: Control = Control.new()
	logo.custom_minimum_size = Vector2(60, 52)
	logo.draw.connect(_draw_mark.bind(logo))
	title.add_child(logo)
	var wordmark: Label = UiTheme.label("BOWLING SIM", UiTheme.TEXT_COLOR, 37)
	var bold: FontVariation = FontVariation.new()
	bold.base_font = ThemeDB.fallback_font
	bold.variation_embolden = 1.1
	bold.variation_transform = Transform2D(Vector2(0.93, 0.0), Vector2(-0.14, 1), Vector2.ZERO)
	wordmark.add_theme_font_override(&"font", bold)
	title.add_child(wordmark)
	var year: Label = UiTheme.label("2027", UiTheme.AMBER, 28)
	year.add_theme_font_override(&"font", bold)
	title.add_child(year)
	_mode_note = UiTheme.label("", UiTheme.DIM_TEXT_COLOR, 15)
	_mode_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_mode_note.custom_minimum_size = Vector2(412, 49)
	box.add_child(_mode_note)
	box.add_child(HSeparator.new())
	session_label = UiTheme.label("", UiTheme.INFO_COLOR, UiTheme.SMALL_FONT_SIZE)
	session_label.name = "Session"
	session_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(session_label)

	var grid: GridContainer = GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override(&"v_separation", 9)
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
	grid.add_child(UiTheme.label("Assistance"))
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
	scenario_row.add_child(scenario_picker)
	reveal_check = CheckBox.new()
	reveal_check.name = "Reveal"
	reveal_check.text = "Reveal the root cause"
	reveal_check.toggled.connect(_on_reveal_toggled)
	box.add_child(reveal_check)

	var actions: HBoxContainer = HBoxContainer.new()
	box.add_child(actions)
	start_button = _button(actions, "Start", "Start bowling", start_session)
	start_button.add_theme_stylebox_override(&"normal", UiTheme.action_style(UiTheme.ACCENT, UiTheme.ACCENT))
	start_button.add_theme_stylebox_override(&"hover", UiTheme.action_style(Color("9ffce7"), UiTheme.ACCENT))
	start_button.add_theme_stylebox_override(&"pressed", UiTheme.action_style(Color("4bb5a3"), UiTheme.ACCENT))
	for state: StringName in [&"font_color", &"font_focus_color", &"font_hover_color", &"font_pressed_color"]:
		start_button.add_theme_color_override(state, Color("08232e"))
	start_button.custom_minimum_size.y = 48
	mechanic_button = _button(actions, "Mechanic", "Start as mechanic", _start_as_mechanic)
	resume_button = _button(actions, "Resume", "Resume", close)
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
	var at: Vector2 = Vector2(37, logo.size.y * 0.5)
	for i: int in 3:
		var y: float = at.y - 10.0 + 10.0 * i
		logo.draw_line(Vector2(3.0 + i * 4, y), Vector2(26, y), UiTheme.ACCENT, 4.0, true)
	logo.draw_circle(at, 21, UiTheme.ACCENT, true, -1, true)
	for delta: Vector2 in [Vector2(3, -11), Vector2(11, -5), Vector2(-2, 0)]:
		logo.draw_circle(at + delta, 3.35, Color("081724"), true, -1, true)


func _start_as_mechanic() -> void:
	start_session()
	if visible:
		return # Stay on the menu for the session's refusal, e.g. a missing training code.
	var player: PlayerController = PlayerController.find(get_tree())
	if player != null:
		player.set_role(PlayerController.ROLE_MECHANIC)
		# Only a new mechanic start uses the aisle entrance. M still changes role in place.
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
	_show_key_note("Press a new key or Esc to cancel.", UiTheme.INFO_COLOR)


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
	if _opening:
		_preview.make_current()
	_dim_hud(true)
	_sync_pickers()
	_refresh()
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null:
		ui.open_modal(self)
	if resume_button.visible:
		resume_button.grab_focus()
	else:
		start_button.grab_focus()


## Hides the menu and gives the input back to the lane.
func close() -> void:
	_end_key_capture()
	visible = false
	_dim_hud(false)
	if _opening:
		_opening = false
		var rig: CameraRig = CameraRig.find(get_tree())
		if rig != null:
			rig.camera.make_current()
		_preview.queue_free()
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
	for id: String in ["bowling_hud", "mechanic_hud", "challenge_hud", "assistant_panel"]:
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
	match mode:
		Config.MODE_FREE_BOWLING:
			_mode_note.text = "Bowl ten frames or explore the machines. Press M on the approach to switch roles."
		Config.MODE_CENTER_OPERATIONS:
			_mode_note.text = "Run a live lane. Handle customer incidents and diagnose faults between deliveries."
		Config.MODE_MECHANIC_TRAINING:
			_mode_note.text = "Choose a fault and bowl to trigger it. Press M to walk down the left aisle and work on the pinsetter."
		Config.MODE_EXPERT_CHALLENGE:
			_mode_note.text = "Find and repair a hidden fault against the clock. The seed sets the scenario."
		Config.MODE_SANDBOX:
			_mode_note.text = "Experiment with the machines. Press F9 for sandbox tools and fault controls."
	var challenge: bool = mode == Config.MODE_EXPERT_CHALLENGE
	scenario_row.visible = mode == Config.MODE_MECHANIC_TRAINING
	level_picker.disabled = challenge
	if challenge:
		_select_metadata(level_picker, String(GameSession.CHALLENGE_LEVEL))
	reveal_check.visible = selected_level() == &"beginner"


func _on_session_changed() -> void:
	_refresh()


## Session line and the buttons that depend on the running session.
func _refresh() -> void:
	var running: bool = session_active()
	mechanic_button.visible = _opening
	start_button.text = "Start bowling" if _opening else "Start new session"
	resume_button.visible = running and not _opening
	apply_level_button.visible = resume_button.visible
	session_label.visible = resume_button.visible
	sandbox_button.visible = running and _session.mode == Config.MODE_SANDBOX
	if running:
		var state: Dictionary = _session.visible_state()
		var text: String = "%s   /   %s   /   Seed %d" % [str(state.get("mode_title", "")), str(state.get("level", "")).capitalize(), int(state.get("seed", 0))]
		var scenario: String = str(state.get("scenario", ""))
		if not scenario.is_empty():
			text += "   /   " + scenario
		session_label.text = text
	else:
		session_label.text = "No session is running."


func _set_status(text: String, color: Color) -> void:
	status_label.text = text
	status_label.visible = not text.is_empty()
	status_label.add_theme_color_override(&"font_color", color)
