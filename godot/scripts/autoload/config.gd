extends Node
## Config autoload (SPEC section 22): session settings, the shared CoreData and the input map.
##
## Game modes are the mode keys of data/probabilities/default.json (SPEC section 20); an unknown
## mode is refused. Assistance levels control hints and the service safety rules.

signal settings_changed()

const BACKEND_URL_DEFAULT: String = "http://127.0.0.1:8765"
const BACKEND_URL_ENV: String = "BOWLINGSIM_BACKEND_URL"
const LANE_ID: String = "lane_01"
const TOGGLE_SIDEWAYS: StringName = &"toggle_sideways"
const DEFAULT_SIDEWAYS_KEY: Key = KEY_B
const TOGGLE_ASSISTANT: StringName = &"toggle_assistant"
const DEFAULT_ASSISTANT_KEY: Key = KEY_F1
const LEVELS: Array[StringName] = [&"beginner", &"intermediate", &"expert"]
const MODE_FREE_BOWLING: StringName = &"free_bowling"
const MODE_CENTER_OPERATIONS: StringName = &"center_operations"
const MODE_MECHANIC_TRAINING: StringName = &"mechanic_training"
const MODE_EXPERT_CHALLENGE: StringName = &"expert_challenge"
const MODE_SANDBOX: StringName = &"sandbox"
## Display names of the modes, in menu order (the ids come from the data file).
const MODE_TITLES: Dictionary = {
	MODE_FREE_BOWLING: "Free Bowling",
	MODE_CENTER_OPERATIONS: "Bowling Center Operations",
	MODE_MECHANIC_TRAINING: "Mechanic Training",
	MODE_EXPERT_CHALLENGE: "Expert Challenge",
	MODE_SANDBOX: "Sandbox",
}
## SPEC section 25: shown in the menu and the HUD.
## Default and limits of fov_deg (see there).
const FOV_DEFAULT_DEG: float = 49.0
const FOV_MIN_DEG: float = 40.0
const FOV_MAX_DEG: float = 90.0
const DISCLAIMER: String = "Training and entertainment simulator. Not a replacement for manufacturer-approved technician training. Fault probabilities are gameplay values, not real Brunswick failure rates."

## Base URL of the assistant backend (POST /assistant/query). The env var overrides it.
var backend_url: String = BACKEND_URL_DEFAULT
var game_mode: StringName = MODE_FREE_BOWLING
var assistance_level: StringName = &"beginner"
## Beginner only: the explicit, optional "reveal root cause" toggle (SPEC section 15).
var reveal_root_cause: bool = false
## Seed of the next lane simulation. Every scenario is reproducible from (seed, event_log).
var rng_seed: int = 20261211
## Mouse look sensitivity (radians per pixel).
var mouse_sensitivity: float = 0.0025
## Vertical field of view, shared by the eye and follow camera. The default gives about
## 78 degrees horizontally at 16:9. This framing is a gameplay assumption. The menu adjusts it
## live through set_fov_deg without rescaling the lane or the machine.
var fov_deg: float = FOV_DEFAULT_DEG
## Where the sweep rests on a machine that is switched off. False leaves it where it is, which is up on
## a machine that waits for a ball. The real controller has such a setting, "Off Sweep Dwn", with the same
## default (bb_om_47_902005_gbr p.24). It works there for a lane turned off from the scorer only. Using it
## for STOP, the rear switch and the main switch is the owner's choice (gameplay_assumption).
var sweep_down_when_off: bool = false

## Keyboard preferences belong to the player across game modes and save slots.
var controls_path: String = "user://controls.cfg"
## Keep automated runs independent of the owner's saved practice sessions.
var fault_profiles_path: String = OS.get_environment("BOWLINGSIM_FAULT_SETTINGS") if OS.has_environment("BOWLINGSIM_FAULT_SETTINGS") else "user://gs_fault_profiles.json"

var _core_data: CoreData = null


func _ready() -> void:
	var env_url: String = OS.get_environment(BACKEND_URL_ENV)
	if not env_url.is_empty():
		backend_url = env_url.trim_suffix("/")
	register_input_actions()


## The repository data (data/), loaded once. Fails loudly: the game cannot run without it.
func core_data() -> CoreData:
	if _core_data == null:
		_core_data = CoreData.load_from(CoreData.default_root())
		if not _core_data.ok:
			push_error("Config: data failed to load: %s" % "; ".join(_core_data.errors))
	return _core_data


## The game modes the probability config defines, in menu order.
func modes() -> Array[StringName]:
	var result: Array[StringName] = []
	var multipliers: Variant = core_data().probabilities.get("mode_multipliers", {})
	for mode: StringName in MODE_TITLES:
		if multipliers is Dictionary and (multipliers as Dictionary).has(String(mode)):
			result.append(mode)
	return result


func set_game_mode(mode: StringName) -> bool:
	if not modes().has(mode):
		push_error("Config: unknown game mode '%s'" % mode)
		return false
	game_mode = mode
	settings_changed.emit()
	return true


func set_assistance_level(level: StringName) -> bool:
	if not LEVELS.has(level):
		push_error("Config: unknown assistance level '%s'" % level)
		return false
	assistance_level = level
	if level != &"beginner":
		reveal_root_cause = false
	settings_changed.emit()
	return true


## Sets the first-person field of view (vertical degrees, clamped to FOV_MIN_DEG..FOV_MAX_DEG).
func set_fov_deg(degrees: float) -> void:
	fov_deg = clampf(degrees, FOV_MIN_DEG, FOV_MAX_DEG)
	settings_changed.emit()


func set_sweep_down_when_off(down: bool) -> void:
	sweep_down_when_off = down
	settings_changed.emit()


## The reveal toggle exists only at the beginner level (SPEC section 15, ADR 0004).
func set_reveal_root_cause(on: bool) -> void:
	reveal_root_cause = on and assistance_level == &"beginner"
	settings_changed.emit()


## Input actions for mouse, keyboard and controller (SPEC section 5). Registered in code so the
## map is reviewable in one place; existing actions (from the editor) are left alone.
## Some events are shared by role: Space, C, the shoulder buttons and the D-pad down are the
## bowler's throw, spin and previous ball and the mechanic's jump, crouch and crawl; the left mouse
## button and the right trigger are the bowler's throw and the mechanic's toss of a held item. Each
## consumer reads its action only in its own role (Bowler.input_enabled, PlayerController.role,
## HandGrab), so they never collide.
## Crouch is C, not Ctrl: on macOS Ctrl+arrow keys switch Spaces and Ctrl+Space switches the input
## source, and the arrow keys are movement keys here, so a held Ctrl would fight the system.
func register_input_actions() -> void:
	_action(&"move_forward", [_key(KEY_W), _key(KEY_UP), _axis(JOY_AXIS_LEFT_Y, -1.0)])
	_action(&"move_back", [_key(KEY_S), _key(KEY_DOWN), _axis(JOY_AXIS_LEFT_Y, 1.0)])
	_action(&"move_left", [_key(KEY_A), _axis(JOY_AXIS_LEFT_X, -1.0)])
	_action(&"move_right", [_key(KEY_D), _axis(JOY_AXIS_LEFT_X, 1.0)])
	_action(&"look_left", [_axis(JOY_AXIS_RIGHT_X, -1.0)])
	_action(&"look_right", [_axis(JOY_AXIS_RIGHT_X, 1.0)])
	_action(&"look_up", [_axis(JOY_AXIS_RIGHT_Y, -1.0)])
	_action(&"look_down", [_axis(JOY_AXIS_RIGHT_Y, 1.0)])
	_action(&"aim_left", [_key(KEY_LEFT), _button(JOY_BUTTON_DPAD_LEFT)])
	_action(&"aim_right", [_key(KEY_RIGHT), _button(JOY_BUTTON_DPAD_RIGHT)])
	# The bowler uses the same horizontal axis for moving and setting a hook.
	_action(&"toggle_curve", [_key(KEY_R), _mouse(MOUSE_BUTTON_RIGHT), _button(JOY_BUTTON_A)])
	_action(&"center_shot", [_key(KEY_X), _button(JOY_BUTTON_X)])
	_action(&"spin_left", [_key(KEY_Z), _button(JOY_BUTTON_LEFT_SHOULDER)])
	_action(&"spin_right", [_key(KEY_C), _button(JOY_BUTTON_RIGHT_SHOULDER)])
	_action(&"throw", [_key(KEY_SPACE), _mouse(MOUSE_BUTTON_LEFT), _axis(JOY_AXIS_TRIGGER_RIGHT, 1.0)])
	_action(&"ball_next", [_key(KEY_TAB), _button(JOY_BUTTON_DPAD_UP)])
	_action(&"ball_prev", [_key(KEY_Q), _button(JOY_BUTTON_DPAD_DOWN)])
	_action(&"interact", [_key(KEY_E), _button(JOY_BUTTON_A)])
	# With a pin in hand, right click also assists the feed outside inspection view.
	_action(&"feed_sock", [_key(KEY_Q), _mouse(MOUSE_BUTTON_RIGHT), _button(JOY_BUTTON_X)])
	_action(&"cross_sweep", [_key(KEY_J)])
	_action(&"orbit", [_mouse(MOUSE_BUTTON_RIGHT), _axis(JOY_AXIS_TRIGGER_LEFT, 1.0)])
	_action(&"exploded_view", [_key(KEY_X), _button(JOY_BUTTON_X)])
	_action(&"toggle_role", [_key(KEY_M), _button(JOY_BUTTON_BACK)])
	_action(TOGGLE_ASSISTANT, [_key(DEFAULT_ASSISTANT_KEY), _button(JOY_BUTTON_Y)])
	_action(&"physics_inspector", [_key(KEY_F3)])
	_action(&"inspect_lane", [_key(KEY_F2)])
	_action(&"inspect_body", [_key(KEY_F7)])
	_action(&"inspect_pick", [_key(KEY_F10)])
	_action(&"shot_setup", [_key(KEY_F4)])
	_action(&"toggle_nexgen", [_key(KEY_N)])
	_action(&"toggle_sandbox", [_key(KEY_F9)])
	_action(&"toggle_fault_settings", [_key(KEY_F6)])
	_action(&"cancel", [_key(KEY_ESCAPE), _button(JOY_BUTTON_B)])
	_action(&"save_game", [_key(KEY_F5)])
	_action(&"load_game", [_key(KEY_F8)])
	_action(&"pause_menu", [_key(KEY_P), _button(JOY_BUTTON_START)])
	_action(&"tool_next", [_key(KEY_T)])
	_action(&"tool_prev", [_key(KEY_G)])
	_action(&"close_up", [_key(KEY_V), _button(JOY_BUTTON_RIGHT_STICK)])
	_action(&"action_menu", [_key(KEY_F), _button(JOY_BUTTON_LEFT_STICK)])
	_action(&"operate_machine", [_key(KEY_R), _mouse(MOUSE_BUTTON_LEFT), _button(JOY_BUTTON_DPAD_RIGHT)])
	_action(&"toggle_lockout", [_key(KEY_K), _button(JOY_BUTTON_DPAD_UP)])
	_action(&"mechanic_details", [_key(KEY_H)])
	_action(&"repair_guide", [_key(KEY_I)])
	_action(&"unstuck", [_key(KEY_U)])
	# Mechanic only. Tap C or the left shoulder to cycle crouch, crawl, stand.
	_action(&"jump", [_key(KEY_SPACE), _button(JOY_BUTTON_RIGHT_SHOULDER)])
	_action(&"crouch", [_key(KEY_C), _button(JOY_BUTTON_LEFT_SHOULDER)])
	# Keep the controller's dedicated crawl toggle as a shortcut from crouch.
	_action(&"crawl", [_button(JOY_BUTTON_DPAD_DOWN)])
	_action(&"toss", [_mouse(MOUSE_BUTTON_LEFT), _axis(JOY_AXIS_TRIGGER_RIGHT, 1.0)])
	# Sprint (held, keyboard only: every controller button is taken) and the flashlight toggle.
	_action(&"sprint", [_key(KEY_SHIFT)])
	_action(&"flashlight", [_key(KEY_L), _button(JOY_BUTTON_DPAD_LEFT)])
	# The workstation: a number key for each instrument, its size, and the lane it reads.
	for number: int in 10:
		_action(StringName("panel_%d" % number), [_key((KEY_0 + number) as Key)])
	_action(&"panel_smaller", [_key(KEY_MINUS)])
	_action(&"panel_larger", [_key(KEY_EQUAL)])
	_action(&"panel_lane_back", [_key(KEY_COMMA)])
	_action(&"panel_lane_next", [_key(KEY_PERIOD)])
	# Check saved bindings after all other controls have been registered. The assistant's key comes
	# first, so the other one may have taken over the key it gave up.
	var assistant_key: Key = _saved_key(TOGGLE_ASSISTANT, DEFAULT_ASSISTANT_KEY)
	if assistant_key != DEFAULT_ASSISTANT_KEY:
		_replace_key(TOGGLE_ASSISTANT, assistant_key)
	if not InputMap.has_action(TOGGLE_SIDEWAYS):
		_action(TOGGLE_SIDEWAYS, [_key(_saved_key(TOGGLE_SIDEWAYS, DEFAULT_SIDEWAYS_KEY))])


func _saved_key(action: StringName, otherwise: Key) -> Key:
	var controls: ConfigFile = ConfigFile.new()
	if controls.load(controls_path) == OK:
		var saved: Variant = controls.get_value("keyboard", action, otherwise)
		if saved is int and _key_refusal(saved as Key, action).is_empty():
			return saved as Key
	return otherwise


## Avoid taking any plain key already assigned to gameplay or menu navigation. `rebound` is the action
## that gets the key, so its present key does not count.
func _key_refusal(code: Key, rebound: StringName = TOGGLE_SIDEWAYS) -> String:
	var label: String = OS.get_keycode_string(code)
	if code in [KEY_NONE, KEY_UNKNOWN, KEY_CTRL, KEY_ALT, KEY_META, KEY_CAPSLOCK, KEY_NUMLOCK, KEY_SCROLLLOCK] or label.is_empty():
		return "Choose a single key without modifiers."
	for action: StringName in InputMap.get_actions():
		if action == rebound:
			continue
		for binding: InputEvent in InputMap.action_get_events(action):
			var key: InputEventKey = binding as InputEventKey
			if key == null or key.get_modifiers_mask() != 0:
				continue
			if code == key.physical_keycode or code == key.keycode:
				var use: String = "menu navigation" if action.begins_with("ui_") else String(action).capitalize()
				return "%s is already used for %s." % [label, use]
	return ""


func set_sideways_key(code: Key) -> String:
	return _set_key(TOGGLE_SIDEWAYS, code)


## "" or why the key cannot open the assistant.
func set_assistant_key(code: Key) -> String:
	return _set_key(TOGGLE_ASSISTANT, code)


## Persist before applying so a failed save leaves the current key usable.
func _set_key(action: StringName, code: Key) -> String:
	var problem: String = _key_refusal(code, action)
	if not problem.is_empty():
		return problem
	var controls: ConfigFile = ConfigFile.new()
	if FileAccess.file_exists(controls_path) and controls.load(controls_path) != OK:
		return "Could not read the keyboard settings."
	controls.set_value("keyboard", action, code)
	if controls.save(controls_path) != OK:
		return "Could not save the keyboard settings."
	_replace_key(action, code)
	settings_changed.emit()
	return ""


func _replace_key(action: StringName, code: Key) -> void:
	for binding: InputEvent in InputMap.action_get_events(action):
		if binding is InputEventKey:
			InputMap.action_erase_event(action, binding)
	InputMap.action_add_event(action, _key(code))


func _action(action: StringName, events: Array[InputEvent]) -> void:
	if InputMap.has_action(action):
		return
	InputMap.add_action(action, 0.2)
	for event: InputEvent in events:
		InputMap.action_add_event(action, event)


func _key(code: Key) -> InputEvent:
	var event: InputEventKey = InputEventKey.new()
	event.physical_keycode = code
	return event


func _mouse(button: MouseButton) -> InputEvent:
	var event: InputEventMouseButton = InputEventMouseButton.new()
	event.button_index = button
	return event


func _button(button: JoyButton) -> InputEvent:
	var event: InputEventJoypadButton = InputEventJoypadButton.new()
	event.button_index = button
	return event


func _axis(axis: JoyAxis, direction: float) -> InputEvent:
	var event: InputEventJoypadMotion = InputEventJoypadMotion.new()
	event.axis = axis
	event.axis_value = direction
	return event
