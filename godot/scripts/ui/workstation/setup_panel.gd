extends StationPanel
## 0 Set-up: the picture, the player's view, the size of the interface and the list of keys.
## It needs the cursor, so it is always a sheet.

const SIZES: Array[float] = [0.9, 1.0, 1.1]
const KEYS: Array[Array] = [
	["1 to 9, 0", "Show or hide an instrument"], ["−  and  =", "Make the last instrument smaller or larger"],
	[",  and  .", "Choose the lane, or follow the mechanic"], ["ASK  or  9", "Ask the assistant"], ["H", "Mechanic's details"],
	["I", "Repair guide"], ["N", "Lane 01 controller panel"], ["F6", "Fault settings"], ["F3", "Physics readings"], ["Esc", "Close, or open the menu"],
]

var preset_picker: OptionButton = OptionButton.new()
var preset_note: Label = UiTheme.label("", UiTheme.DIM_TEXT_COLOR, SMALL)
var lights: CheckButton = CheckButton.new()
var view_slider: HSlider = HSlider.new()
var mouse_slider: HSlider = HSlider.new()
var size_picker: OptionButton = OptionButton.new()
var sweep_picker: OptionButton = OptionButton.new()
var key_button: KeyButton = KeyButton.new()
var key_note: Label = UiTheme.label("", UiTheme.DIM_TEXT_COLOR, SMALL)
var reset_button: Button = Button.new()
var _form: GridContainer = GridContainer.new()
var _view_value: Label = UiTheme.label("")
var _mouse_value: Label = UiTheme.label("")


func _init() -> void:
	title = "Set-up"
	open_height = 0.0


func subtitle() -> String:
	return "Picture, view and keys"


func rail_text() -> String:
	return "—"


func _ready() -> void:
	super()
	_form.columns = 3
	_form.name = "Form"
	_form.position = Vector2(PAD * 2.0, HEAD + PAD * 2.0)
	_form.custom_minimum_size.x = 500.0
	_form.add_theme_constant_override(&"h_separation", 18)
	_form.add_theme_constant_override(&"v_separation", 14)
	add_child(_form)
	for i: int in GraphicsSettings.NAMES.size():
		preset_picker.add_item(GraphicsSettings.NAMES[i])
	preset_picker.item_selected.connect(_on_preset)
	_row("Picture quality", preset_picker, null)
	preset_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	preset_note.custom_minimum_size = Vector2(300.0, 36.0)
	_row("", preset_note, null)
	lights.text = "On"
	lights.toggled.connect(_on_lights)
	_row("Hall lights", lights, null)
	_slider(view_slider, Config.FOV_MIN_DEG, Config.FOV_MAX_DEG, 1.0)
	view_slider.value_changed.connect(_on_view)
	_row("Field of view", view_slider, _view_value)
	_slider(mouse_slider, 0.0005, 0.006, 0.0001)
	mouse_slider.value_changed.connect(_on_mouse)
	_row("Mouse speed", mouse_slider, _mouse_value)
	for size_step: float in SIZES:
		size_picker.add_item("%d%%" % roundi(size_step * 100.0))
	size_picker.item_selected.connect(_on_size)
	_row("Interface size", size_picker, null)
	sweep_picker.add_item("Up")
	sweep_picker.add_item("Down")
	sweep_picker.item_selected.connect(_on_sweep)
	_row("Sweep when off", sweep_picker, null)
	var sweep_note: Label = UiTheme.label("When you switch a machine off. It goes up again once the machine runs.", UiTheme.DIM_TEXT_COLOR, SMALL)
	sweep_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sweep_note.custom_minimum_size = Vector2(300.0, 36.0)
	_row("", sweep_note, null)
	key_button.action = Config.TOGGLE_ASSISTANT
	key_button.change = Config.set_assistant_key
	key_button.told.connect(func(words: String) -> void: key_note.text = words)
	_row("Assistant's key", key_button, null)
	key_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	key_note.custom_minimum_size = Vector2(300.0, 18.0)
	_row("", key_note, null)
	reset_button.text = "Hide every instrument"
	reset_button.pressed.connect(func() -> void: station.hide_all())
	_row("", reset_button, null)
	_load()


func _row(words: String, control: Control, value: Label) -> void:
	var name_label: Label = UiTheme.label(words, UiTheme.DIM_TEXT_COLOR)
	name_label.custom_minimum_size.x = 130.0
	_form.add_child(name_label)
	control.size_flags_horizontal = SIZE_EXPAND_FILL
	_form.add_child(control)
	_form.add_child(value if value != null else Control.new())


static func _slider(slider: HSlider, from: float, to: float, step: float) -> void:
	slider.min_value = from
	slider.max_value = to
	slider.step = step
	slider.custom_minimum_size = Vector2(300.0, 24.0)


func _resized_to(wanted: int) -> void:
	_form.visible = wanted == SHEET
	if wanted == SHEET:
		_sync()


## The controls show what the game uses now, also after the menu or a test changed it.
func _sync() -> void:
	if station == null:
		return
	var graphics: GraphicsSettings = station.graphics
	preset_picker.disabled = graphics == null
	lights.disabled = graphics == null
	if graphics != null:
		preset_picker.select(graphics.preset)
		preset_note.text = GraphicsSettings.NOTES[graphics.preset]
		lights.set_pressed_no_signal(graphics.overhead_lights)
		lights.text = "On" if graphics.overhead_lights else "Off, emergency lights only"
	view_slider.set_value_no_signal(Config.fov_deg)
	_view_value.text = "%d°" % roundi(Config.fov_deg)
	mouse_slider.set_value_no_signal(Config.mouse_sensitivity)
	_mouse_value.text = "%.1f" % (Config.mouse_sensitivity * 1000.0)
	sweep_picker.select(int(Config.sweep_down_when_off))
	size_picker.select(maxi(0, SIZES.find(snappedf(get_window().content_scale_factor, 0.1))))


func _on_preset(index: int) -> void:
	station.graphics.choose(index as GraphicsSettings.Preset)
	_sync()


func _on_lights(on: bool) -> void:
	station.graphics.set_overhead_lights(on)
	_sync()


func _on_view(degrees: float) -> void:
	Config.set_fov_deg(degrees)
	_save()
	_sync()


func _on_mouse(value: float) -> void:
	Config.mouse_sensitivity = value
	_save()
	_sync()


func _on_size(index: int) -> void:
	get_window().content_scale_factor = SIZES[index]
	_save()


func _on_sweep(index: int) -> void:
	Config.set_sweep_down_when_off(index == 1)
	_save()


func _save() -> void:
	var file: ConfigFile = ConfigFile.new()
	file.set_value("view", "mouse", Config.mouse_sensitivity)
	file.set_value("view", "size", get_window().content_scale_factor)
	file.set_value("view", "field", Config.fov_deg)
	file.set_value("machines", "sweep_down_when_off", Config.sweep_down_when_off)
	file.save(Workstation.FILE)


func _load() -> void:
	var file: ConfigFile = ConfigFile.new()
	if file.load(Workstation.FILE) != OK:
		return
	Config.mouse_sensitivity = clampf(float(file.get_value("view", "mouse", Config.mouse_sensitivity)), mouse_slider.min_value, mouse_slider.max_value)
	Config.set_fov_deg(float(file.get_value("view", "field", Config.fov_deg)))
	Config.set_sweep_down_when_off(file.get_value("machines", "sweep_down_when_off", false) == true)
	var saved: float = snappedf(float(file.get_value("view", "size", 1.0)), 0.1)
	if SIZES.has(saved):
		get_window().content_scale_factor = saved


func _draw_sheet(at: Rect2) -> void:
	var x: float = at.position.x + 580.0
	heading(Rect2(x, at.position.y + 12.0, at.end.x - x, 14.0), "Keys")
	for i: int in KEYS.size():
		var y: float = at.position.y + 52.0 + i * 32.0
		# The assistant's key can be changed on the left.
		write(Vector2(x, y), str(KEYS[i][0]).replace("ASK", AssistantPanel.tab_text()), UiTheme.TEXT_COLOR, 16, HORIZONTAL_ALIGNMENT_LEFT, -1.0, UiTheme.bold_font())
		write(Vector2(x + 104.0, y), str(KEYS[i][1]), UiTheme.TEXT_COLOR, 15, HORIZONTAL_ALIGNMENT_LEFT, at.end.x - x - 104.0)
		rule(y + 10.0, x, at.end.x)
