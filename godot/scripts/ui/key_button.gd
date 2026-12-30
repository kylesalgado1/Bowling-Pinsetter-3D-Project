class_name KeyButton
extends Button
## Shows the key of an action. Pressed, it waits for the player's new key; Esc keeps the old one.

## What to tell the player beside the button, "" for nothing.
signal told(words: String)

var action: StringName = &""
## Takes a Key and returns "" or why that key cannot be used.
var change: Callable = Callable()
var listening: bool = false


func _init() -> void:
	focus_mode = FOCUS_NONE
	pressed.connect(listen)


func _ready() -> void:
	Config.settings_changed.connect(_show_key)
	visibility_changed.connect(func() -> void: if not is_visible_in_tree(): _keep())
	_show_key()


func listen() -> void:
	listening = true
	text = "Press a key"
	told.emit("Press the new key, or Esc to keep the old one.")


func _keep() -> void:
	if listening:
		listening = false
		told.emit("")
		_show_key()


func _show_key() -> void:
	if not listening:
		text = MechanicUiText.key_name(action)


## Before the interface and the game can take the key for themselves.
func _input(event: InputEvent) -> void:
	var key: InputEventKey = event as InputEventKey
	if not listening or key == null:
		return
	get_viewport().set_input_as_handled()
	if not key.pressed or key.echo:
		return
	var code: Key = key.physical_keycode if key.physical_keycode != KEY_NONE else key.keycode
	if code == KEY_ESCAPE:
		_keep()
		return
	var problem: String = str(change.call(code)) if key.get_modifiers_mask() == 0 else "Choose a single key without modifiers."
	if problem.is_empty():
		_keep()
	else:
		told.emit("%s Try another key, or Esc." % problem)
