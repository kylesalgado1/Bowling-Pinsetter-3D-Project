extends GutTest
## The bowling HUD (BowlingHud, ScoreSheet) on the real main scene: the score sheet follows the
## lane's Scoring after real deliveries, the HUD shows only in the bowler role, the power meter
## follows the Bowler while the throw key is held, a stopped machine is reported with the code the
## Nexgen display shows (no meaning text), and "New game" resets only the score sheet.

const MAIN: String = "res://scenes/bowling_center/main.tscn"
const MAX_DELIVERY_S: float = 20.0
const MAX_CYCLE_S: float = 40.0
## [stance_x, start_distance, aim_deg, spin, power] (test_full_game's throws): a right-gutter ball,
## a foul (a short approach slides over the line) and a straight ball.
const GUTTER_THROW: Array[float] = [0.45, 4.4, 4.0, 0.0, 0.70]
const FOUL_THROW: Array[float] = [0.30, 0.8, -1.5, 0.2, 0.60]
const STRAIGHT_THROW: Array[float] = [0.00, 4.4, 0.0, 0.0, 0.95]

var center: BowlingCenter = null
var hud: BowlingHud = null
var recorded: Array[Dictionary] = []
var ready_count: int = 0
var flashes: PackedStringArray = PackedStringArray()


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	recorded = []
	ready_count = 0
	flashes = PackedStringArray()
	EventBus.delivery_recorded.connect(_on_delivery)
	EventBus.ready_to_bowl.connect(_on_ready)
	await _open_center(false)


## In a physics space of its own the pins fall the same way whatever test ran before
## (TestPhysicsWorld). Key events do not reach the scene there, so only the deliveries use it.
func _open_center(own_space: bool) -> void:
	if center != null:
		EventBus.foul_detected.disconnect(_on_flash_event)
		EventBus.gutter_entered.disconnect(_on_gutter)
		center.free()
		await wait_physics_frames(1)
		ComponentRegistry.clear()
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	if own_space:
		TestPhysicsWorld.mount(self, center)
	else:
		add_child_autofree(center)
	# After the scene: the HUD's handlers run first, so its flash is up when these run.
	EventBus.foul_detected.connect(_on_flash_event)
	EventBus.gutter_entered.connect(_on_gutter)
	await wait_physics_frames(3)
	# A main menu (or any other modal panel) may open at start: close it before playing, and
	# fail here rather than play against a captured input gate.
	var ui: UiRoot = UiRoot.find(get_tree())
	for attempt: int in 3:
		ui.close_all()
		await wait_process_frames(2)
		if not ui.has_modal():
			break
	assert_false(ui.has_modal(), "no modal panel is open before gameplay")
	assert_false(ui.is_capturing(), "the interface does not hold gameplay input")
	hud = ui.panel("bowling_hud") as BowlingHud


func after_each() -> void:
	Input.action_release(&"throw")
	EventBus.delivery_recorded.disconnect(_on_delivery)
	EventBus.ready_to_bowl.disconnect(_on_ready)
	EventBus.foul_detected.disconnect(_on_flash_event)
	EventBus.gutter_entered.disconnect(_on_gutter)
	hud = null
	center = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _on_delivery(frame: int, ball: int, pinfall: int, foul: bool, next_mask: int, game_over: bool) -> void:
	recorded.append({"frame": frame, "ball": ball, "pinfall": pinfall, "foul": foul, "next_mask": next_mask, "game_over": game_over})


func _on_ready() -> void:
	ready_count += 1


## Records what the HUD's flash shows when a foul or gutter event arrives.
func _on_flash_event() -> void:
	flashes.append(hud.flash_label.text if hud != null and hud.flash_label.visible else "")


func _on_gutter(_side: StringName) -> void:
	_on_flash_event()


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


func _bowl_and_cycle(throw: Array[float]) -> bool:
	var lane: BowlingLane = center.lane
	var before: int = recorded.size()
	var ready_before: int = ready_count
	lane.bowler.set_stance(float(throw[0]), float(throw[1]))
	lane.bowler.set_aim(float(throw[2]))
	lane.bowler.set_spin(float(throw[3]))
	if not lane.bowler.throw_ball(float(throw[4])):
		fail_test("the bowler could not throw")
		return false
	assert_true(await wait_until(func() -> bool: return recorded.size() > before, MAX_DELIVERY_S, "delivery scored"), "delivery scored")
	if recorded.size() == before:
		fail_test("no delivery was recorded")
		return false
	assert_true(await wait_until(func() -> bool: return ready_count > ready_before and lane.ball_return.on_rack, MAX_CYCLE_S, "cycle and ball return"), "cycle and ball return")
	if ready_count == ready_before:
		fail_test("the pinsetter cycle did not finish")
		return false
	await wait_process_frames(2)
	return true


## Every frame of the sheet shows exactly what Scoring reports.
func _check_sheet(label: String) -> void:
	var scoring: Scoring = center.lane.controller.scoring
	for frame: int in range(1, Scoring.FRAME_COUNT + 1):
		assert_eq(hud.sheet.marks_text(frame), "".join(scoring.frame_marks(frame)), "%s: marks of frame %d" % [label, frame])
		var running: int = scoring.running_total(frame)
		assert_eq(hud.sheet.total_text(frame), str(running) if running >= 0 else "", "%s: total of frame %d" % [label, frame])


func test_hud_is_mounted_and_ignores_the_mouse() -> void:
	assert_not_null(hud, "UiRoot mounted the bowling HUD")
	assert_true(hud.visible, "shown in the bowler role")
	assert_eq(hud.mouse_filter, Control.MOUSE_FILTER_IGNORE)
	assert_eq(hud.sheet.mouse_filter, Control.MOUSE_FILTER_IGNORE)
	# Only the New game button takes the mouse: the HUD never blocks a click-throw.
	var stack: Array[Node] = [hud]
	var checked: int = 0
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		stack.append_array(node.get_children())
		var control: Control = node as Control
		if control == null or control == hud.new_game_button:
			continue
		assert_eq(control.mouse_filter, Control.MOUSE_FILTER_IGNORE, "%s ignores the mouse" % hud.get_path_to(control))
		checked += 1
	assert_gt(checked, 40, "every HUD control was checked")
	assert_false(UiRoot.find(get_tree()).has_modal(), "the HUD is not modal")
	assert_eq(hud.status_label.text, "Ready to bowl")
	assert_true(center.lane.bowler.can_throw())
	for action: String in ["Space", "Click", "Left", "Right", "Z", "C", "Tab", "Q", "A", "D", "W", "S", "M"]:
		assert_string_contains(hud.hints_label.text, action)
	assert_eq(hud.sheet.marks_text(1), "")
	assert_string_contains(hud.frame_label.text, "Frame 1")
	assert_false(hud.game_over_panel.visible)


func test_sheet_shows_marks_and_totals_after_real_deliveries() -> void:
	await _open_center(true)
	var scoring: Scoring = center.lane.controller.scoring
	assert_true(await _bowl_and_cycle(GUTTER_THROW))
	assert_eq(center.lane.controller.last_delivery_error, "")
	assert_eq(int(recorded[0]["pinfall"]), 0, "the gutter ball knocked nothing")
	assert_true(flashes.has("Gutter ball"), "the gutter flash showed: %s" % flashes)
	assert_eq(hud.sheet.marks_text(1), Scoring.MARK_MISS)
	assert_string_contains(hud.frame_label.text, "Frame 1  ·  Ball 2")
	_check_sheet("after the gutter ball")

	assert_true(await _bowl_and_cycle(FOUL_THROW))
	assert_true(bool(recorded[1]["foul"]), "the short approach fouled")
	assert_true(flashes.has("FOUL"), "the foul flash showed: %s" % flashes)
	assert_eq(hud.sheet.marks_text(1), Scoring.MARK_MISS + Scoring.MARK_FOUL)
	assert_eq(hud.sheet.total_text(1), "0", "an open frame of 0 is final")
	assert_eq(scoring.current_frame(), 2)
	assert_string_contains(hud.frame_label.text, "Frame 2  ·  Ball 1")
	_check_sheet("after the foul")

	assert_true(await _bowl_and_cycle(STRAIGHT_THROW))
	assert_eq(center.lane.controller.last_delivery_error, "")
	assert_gt(int(recorded[2]["pinfall"]), 0, "the straight ball knocked pins down")
	assert_ne(hud.sheet.marks_text(2), "", "frame 2 has a mark")
	_check_sheet("after the straight ball")
	assert_string_contains(hud.frame_label.text, "Total %d" % scoring.total())
	assert_eq(hud.status_label.text, "Ready to bowl")


func test_hud_hides_in_the_mechanic_role_and_comes_back() -> void:
	var player: PlayerController = PlayerController.find(get_tree())
	await _press(&"toggle_role")
	assert_eq(player.role, PlayerController.ROLE_MECHANIC, "toggle_role switched to the mechanic")
	assert_false(hud.visible, "no bowling HUD for the mechanic")
	await _press(&"toggle_role")
	assert_eq(player.role, PlayerController.ROLE_BOWLER)
	assert_true(hud.visible, "the HUD is back on the approach")


func test_power_meter_follows_the_bowler_while_charging() -> void:
	var bowler: Bowler = center.lane.bowler
	assert_eq(hud.power_bar.value, 0.0, "no meter before the throw key")
	Input.action_press(&"throw")
	await wait_process_frames(20)
	assert_true(bowler.charging, "the bowler charges while the key is held")
	assert_gt(bowler.power, 0.0)
	assert_almost_eq(hud.power_bar.value, bowler.power * 100.0, 0.01, "meter = bowler power")
	assert_string_contains(hud.power_label.text, "Power %d%%" % roundi(bowler.power * 100.0))
	var first: float = hud.power_bar.value
	await wait_process_frames(15)
	assert_ne(hud.power_bar.value, first, "the meter moves")
	assert_almost_eq(hud.power_bar.value, bowler.power * 100.0, 0.01, "meter = bowler power")
	Input.action_release(&"throw")
	await wait_process_frames(3)
	assert_false(bowler.charging)
	assert_eq(hud.power_bar.value, 0.0, "the meter drops after the release")
	assert_true(await wait_until(func() -> bool: return recorded.size() == 1, MAX_DELIVERY_S, "the released ball is scored"), "the released ball is scored")
	assert_eq(recorded.size(), 1, "releasing the key bowled the ball")

	# The other readouts follow the Bowler's parameters.
	bowler.set_aim(-2.5)
	bowler.set_spin(0.4)
	assert_string_contains(hud.aim_label.text, "-2.5")
	assert_string_contains(hud.spin_label.text, "+40%")
	assert_string_contains(hud.ball_label.text, "%d lb" % bowler.ball.weight_lb)


func test_stopped_machine_shows_the_nexgen_code() -> void:
	var lane: LaneController = center.lane.controller
	assert_true(lane.force_fault("J1", "foreign_object", 0))
	assert_true(center.lane.bowler.throw_ball(0.6))
	assert_true(await wait_until(func() -> bool: return lane.machine_state() == &"stopped_fault", MAX_CYCLE_S, "stopped"), "stopped")
	await wait_process_frames(2)
	assert_eq(lane.displayed_code(), "J1")
	var expected: String = "Machine stopped — code %s on the Nexgen display" % lane.displayed_code()
	assert_true(hud.status_label.text.begins_with(expected), "status: %s" % hud.status_label.text)
	assert_eq(hud.status_label.text.contains("trouble light on"), lane.trouble_light())
	# Plain status only: none of the code's documented wording is written by the HUD.
	var entry: Dictionary = Config.core_data().error_codes.get("J1", {}) as Dictionary
	for field: String in ["title", "extended_code"]:
		var wording: String = str(entry.get(field, ""))
		assert_false(wording.is_empty(), "J1 has a %s in the data (the check below is not vacuous)" % field)
		assert_false(hud.status_label.text.contains(wording), "no %s text in the status" % field)
	assert_eq(hud.status_label.get_theme_color(&"font_color"), UiTheme.WARN_COLOR, "a stop is a warning, not red")
	assert_false(center.lane.bowler.can_throw(), "no throw while stopped")


func test_new_game_after_the_tenth_frame() -> void:
	var lane: LaneController = center.lane.controller
	# Fast-forward to the end of the game through Scoring's own API (twelve strikes on the fresh
	# rack the deck holds); Scoring's frame_scored reaches the HUD through the LaneController.
	var scoring: Scoring = lane.scoring
	for i: int in 12:
		assert_true(scoring.roll(10), "strike %d" % (i + 1))
	await wait_process_frames(2)
	assert_true(scoring.is_complete())
	assert_true(hud.game_over_panel.visible, "game over is shown")
	assert_string_contains(hud.final_label.text, "Final score 300")
	assert_eq(hud.sheet.total_text(10), "300")
	assert_eq(hud.sheet.marks_text(10), "XXX")
	assert_eq(hud.sheet.marks_text(1), "X")
	assert_false(hud.new_game_button.disabled, "a set rack and a running machine: New game is offered")
	assert_eq(hud.new_game_button.focus_mode, Control.FOCUS_NONE, "Space never presses it")

	# A stopped machine: New game waits (the button is disabled and a press does nothing).
	var controls: OperatorControls = OperatorControls.find(get_tree())
	controls.set_stop_run(false)
	await wait_process_frames(2)
	assert_ne(lane.machine_state(), &"running")
	assert_true(hud.status_label.text.begins_with("Machine stopped"), hud.status_label.text)
	assert_true(hud.new_game_button.disabled, "no New game while the machine is stopped")
	hud.new_game_button.pressed.emit()
	assert_same(lane.scoring, scoring, "the press was refused")
	controls.set_stop_run(true)
	await wait_process_frames(2)
	assert_true(hud.new_game_button.disabled, "RUN alone does not start the lane")
	assert_eq(controls.operate(OperatorControls.RESET), "")
	assert_true(await wait_until(center.lane.cycle.is_ready, MAX_CYCLE_S, "reset finished"))
	# The ten pins that the reset swept away are still on their way up. A ball thrown now puts
	# twenty pins into one elevator, and that jams about one time in three with either rack order.
	# This test is about the score sheet, so it lets the next rack fill up above the table first.
	assert_true(await wait_until(func() -> bool: return center.lane.deck.waiting_count() == 10, MAX_CYCLE_S, "next rack"), "next rack")
	assert_eq(lane.machine_state(), &"running")
	assert_false(hud.new_game_button.disabled)

	var state: StringName = lane.machine_state()
	hud.new_game_button.pressed.emit()
	await wait_process_frames(2)
	assert_ne(lane.scoring, scoring, "a new score sheet")
	assert_eq(lane.scoring.current_frame(), 1)
	assert_eq(lane.scoring.total(), 0)
	assert_false(hud.game_over_panel.visible)
	assert_eq(hud.sheet.marks_text(1), "")
	assert_eq(hud.sheet.total_text(10), "")
	assert_eq(lane.machine_state(), state, "the machine is untouched")
	assert_eq(hud.status_label.text, "Ready to bowl")

	# The next real ball is frame 1, ball 1 of the new game.
	assert_true(await _bowl_and_cycle(STRAIGHT_THROW))
	assert_eq(lane.last_delivery_error, "")
	assert_eq(int(recorded[0]["frame"]), 1)
	assert_eq(int(recorded[0]["ball"]), 1)
	_check_sheet("first ball of the new game")


func test_new_game_never_touches_an_open_fault() -> void:
	var lane: LaneController = center.lane.controller
	assert_true(lane.force_fault("J1", "foreign_object", 0))
	assert_true(center.lane.bowler.throw_ball(0.6))
	assert_true(await wait_until(func() -> bool: return lane.machine_state() == &"stopped_fault" and recorded.size() == 1, MAX_CYCLE_S, "stopped and scored"), "stopped and scored")
	assert_eq(recorded.size(), 1)
	assert_true(lane.is_case_open())
	# Finish the score sheet through Scoring (every ball takes the pins left standing).
	var scoring: Scoring = lane.scoring
	var guard: int = 0
	while not scoring.is_complete() and guard < 30:
		assert_true(scoring.roll(scoring.pins_standing()))
		guard += 1
	await wait_process_frames(2)
	assert_true(hud.game_over_panel.visible)
	assert_true(hud.new_game_button.disabled, "no New game while the machine is stopped on a code")
	hud.new_game_button.pressed.emit()
	await wait_process_frames(2)
	assert_same(lane.scoring, scoring, "the press was refused")
	assert_eq(lane.machine_state(), &"stopped_fault")
	assert_eq(lane.displayed_code(), "J1")
	assert_true(lane.is_case_open(), "the diagnosis case is still open")
	assert_true(hud.status_label.text.begins_with("Machine stopped — code J1 on the Nexgen display"), hud.status_label.text)
