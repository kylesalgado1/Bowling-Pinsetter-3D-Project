extends GutTest
## The interface's input gates on the real main scene: while a modal panel or the assistant field
## has the player's attention, gameplay input behind it stays still (role toggle, the camera's
## move-key interrupt, F9), and going back to the bowler role forgets the mechanic's mouse capture.
## The runner is headless, so the mouse mode itself cannot change here (UiRoot._can_set_mouse is
## false); the tests check the state that decides it.

const MAIN: String = "res://scenes/bowling_center/main.tscn"
const TARGET: StringName = &"lane.ball_rack"
const HELD: Array[StringName] = [&"move_forward", &"move_back", &"move_left", &"move_right"]

var center: BowlingCenter = null
var ui: UiRoot = null
var dummy: Control = null


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	ui = UiRoot.find(get_tree())
	ui.close_all()
	await wait_process_frames(2)
	dummy = Control.new()
	dummy.name = "OtherModal"
	ui.root.add_child(dummy)


func after_each() -> void:
	for action: StringName in HELD:
		Input.action_release(action)
	if ui != null and is_instance_valid(dummy):
		ui.close_modal(dummy)
	center = null
	ui = null
	dummy = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _player() -> PlayerController:
	return center.services["player"] as PlayerController


func _rig() -> CameraRig:
	return center.services["camera"] as CameraRig


func _assistant() -> AssistantPanel:
	return ui.panel("assistant_panel") as AssistantPanel


func _press(action: StringName) -> void:
	var down: InputEventAction = InputEventAction.new()
	down.action = action
	down.pressed = true
	Input.parse_input_event(down)
	await wait_process_frames(2)
	var up: InputEventAction = InputEventAction.new()
	up.action = action
	up.pressed = false
	Input.parse_input_event(up)
	await wait_process_frames(2)


## F2: M (toggle_role) behind an open modal panel does not switch the role.
func test_role_toggle_waits_for_the_modal_panel() -> void:
	var player: PlayerController = _player()
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	assert_true(player.in_front_area(), "on the approach, so M could go back to bowler")
	ui.open_modal(dummy)
	assert_true(ui.has_modal())
	await _press(&"toggle_role")
	assert_eq(player.role, PlayerController.ROLE_MECHANIC, "no role change behind a modal panel")
	ui.close_modal(dummy)
	await wait_process_frames(2)
	await _press(&"toggle_role")
	assert_eq(player.role, PlayerController.ROLE_BOWLER, "M works again once the panel closed")


## F3: back in the bowler role, closing a panel does not capture the mouse again.
func test_bowler_role_forgets_the_mechanic_mouse_capture() -> void:
	var player: PlayerController = _player()
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	ui.open_modal(dummy)
	# Headless stand-in for "the mechanic had the mouse captured when the panel opened".
	ui._mouse_was_captured = true
	assert_eq(player.set_role(PlayerController.ROLE_BOWLER), "")
	assert_false(ui._mouse_was_captured, "the bowler's pointer is not captured again on close")
	ui.close_modal(dummy)
	# Without a modal: the role change itself frees the flag too.
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	ui._mouse_was_captured = true
	assert_eq(player.set_role(PlayerController.ROLE_BOWLER), "")
	assert_false(ui._mouse_was_captured)


## F8: F9 does not open the sandbox over another modal panel.
func test_sandbox_key_waits_for_other_panels() -> void:
	var sandbox: SandboxPanel = ui.panel("sandbox_panel") as SandboxPanel
	ui.open_modal(dummy)
	await _press(&"toggle_sandbox")
	assert_false(sandbox.visible, "no sandbox over another modal panel")
	ui.close_modal(dummy)
	await wait_process_frames(2)
	await _press(&"toggle_sandbox")
	assert_true(sandbox.visible, "F9 opens the panel once the other one closed")
	await _press(&"toggle_sandbox")
	assert_false(sandbox.visible)


## F8: F9 does not open the sandbox while the player types a question.
func test_sandbox_key_waits_for_typing() -> void:
	var sandbox: SandboxPanel = ui.panel("sandbox_panel") as SandboxPanel
	assert_false(sandbox.visible)
	var assistant: AssistantPanel = _assistant()
	assistant.set_expanded(true)
	await wait_process_frames(2)
	assistant.line_edit.grab_focus()
	await wait_process_frames(2)
	assert_true(assistant.is_typing())
	await _press(&"toggle_sandbox")
	assert_false(sandbox.visible, "no sandbox while typing a question")
	assert_true(assistant.is_typing(), "the question field keeps the keyboard")
	assistant.line_edit.release_focus()
	await wait_process_frames(2)
	assert_false(ui.has_modal())
	await _press(&"toggle_sandbox")
	assert_true(sandbox.visible, "F9 still opens the panel with nothing else open")
	await _press(&"toggle_sandbox")
	assert_false(sandbox.visible)


## MECH-04: move keys held while a modal panel has the keyboard do not drop the camera's focus.
func test_move_keys_for_a_menu_keep_the_camera_focus() -> void:
	var rig: CameraRig = _rig()
	assert_true(rig.focus_on(TARGET))
	ui.open_modal(dummy)
	Input.action_press(&"move_back")
	await wait_process_frames(4)
	assert_true(rig.is_focusing(), "ui_down / S for a menu keeps the focus")
	Input.action_release(&"move_back")
	ui.close_modal(dummy)


## MECH-04: typing in the question field keeps the camera's focus; with the interface free a move
## key still releases it.
func test_move_keys_while_typing_keep_the_camera_focus() -> void:
	var rig: CameraRig = _rig()
	assert_true(rig.focus_on(TARGET))
	var assistant: AssistantPanel = _assistant()
	assistant.set_expanded(true)
	await wait_process_frames(2)
	assistant.line_edit.grab_focus()
	await wait_process_frames(2)
	Input.action_press(&"move_forward")
	await wait_process_frames(4)
	assert_true(rig.is_focusing(), "typing a 'w' keeps the focus")
	Input.action_release(&"move_forward")
	assistant.line_edit.release_focus()
	assistant.set_expanded(false)
	await wait_process_frames(4)
	assert_false(ui.is_capturing(), "the interface let go")
	Input.action_press(&"move_forward")
	await wait_process_frames(4)
	assert_false(rig.is_focusing(), "a move key for the player still releases the camera")
