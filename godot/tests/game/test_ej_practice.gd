extends GutTest
## Both menu entries must start the same elevator fault without a delivery.

var center: BowlingCenter
var _saved_mode: StringName
var _saved_level: StringName
var _saved_seed: int
var _saved_reveal: bool


func before_each() -> void:
	_saved_mode = Config.game_mode
	_saved_level = Config.assistance_level
	_saved_seed = Config.rng_seed
	_saved_reveal = Config.reveal_root_cause
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	center = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(4)


func after_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(_saved_mode)
	Config.set_assistance_level(_saved_level)
	Config.set_reveal_root_cause(_saved_reveal)
	Config.rng_seed = _saved_seed


func _pick(picker: OptionButton, value: String) -> void:
	for index: int in picker.item_count:
		if str(picker.get_item_metadata(index)) == value:
			picker.select(index)
			picker.item_selected.emit(index)
			return
	fail_test("Missing menu choice %s" % value)


func test_ej_training_stalls_the_elevator_and_trips_after_six_seconds(as_mechanic: Variant = use_parameters([false, true])) -> void:
	var menu := UiRoot.find(get_tree()).panel("main_menu") as MainMenu
	var lane := center.lane.controller
	var view := center.lane.view
	var lights := CenterBuilding.find(get_tree()).pin_lights
	lane.clock_running = false
	watch_signals(EventBus)
	_pick(menu.mode_picker, String(Config.MODE_MECHANIC_TRAINING))
	_pick(menu.level_picker, "intermediate")
	_pick(menu.scenario_picker, "EJ")
	assert_string_contains(menu._mode_note.text, "6 seconds")
	assert_string_contains(menu._mode_note.text, "No throw")
	var button := menu.cause_grid.get_node("pin_at_bottom") as Button
	button.button_pressed = true
	button.pressed.emit()
	if as_mechanic:
		menu.mechanic_button.pressed.emit()
	else:
		menu.start_button.pressed.emit()
	assert_eq(PlayerController.find(get_tree()).role, PlayerController.ROLE_MECHANIC if as_mechanic else PlayerController.ROLE_BOWLER)
	assert_eq(center.session.scenario_label(), "EJ")
	var jam := view.stuck_object(&"elevator.assembly")
	assert_not_null(jam, "the bottom of the elevator is obstructed immediately")
	assert_false(lane.elevator_turning())
	assert_true(center.lane.deck.shark_pins().is_empty())
	assert_eq(lane.sensor_reading(&"shark.pin_count_switch"), "open")
	lane.advance_clock(5.999)
	assert_eq(lane.machine_state(), &"running")
	assert_eq(lane.displayed_code(), "", "the five-second EL threshold does not trip EJ")
	assert_true(lights[0].is_visible_in_tree())
	lane.advance_clock(0.001)
	await wait_physics_frames(3)
	assert_signal_not_emitted(EventBus, "ball_released")
	assert_eq(lane.displayed_code(), "EJ")
	assert_eq(lane.machine_state(), &"stopped_fault")
	assert_same(view.stuck_object(&"elevator.assembly"), jam)
	assert_true(view.driver.paused)
	assert_false(center.lane.cycle.guard_down, "EJ leaves the sweep up")
	assert_false(lights[0].is_visible_in_tree())
	assert_true(lights[1].is_visible_in_tree())
	assert_eq(lane.machine_state(2), &"running")


## The player picks where the pin is stuck. A restart of the exercise stays there.
func test_the_pin_is_stuck_where_the_chosen_cause_says() -> void:
	const PLACES := {"pin_at_bottom": &"elevator.assembly", "pin_at_top_bracket": &"elevator.top_bracket"}
	var lane := center.lane.controller
	var view := center.lane.view
	for cause: String in ["pin_at_bottom", "pin_at_bottom", "pin_at_top_bracket", "pin_at_top_bracket"]:
		# The exercise follows a game in which a pin was riding up.
		assert_eq(center.session.start(Config.MODE_FREE_BOWLING, &"beginner", 20261211), "")
		UiRoot.find(get_tree()).close_all()
		assert_true(await wait_until(func() -> bool: return view.elevator._pan_load_kg > 0.0, 10.0), "a pin rides up")
		assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 20261211, "EJ", true, 1, false, cause), "")
		await wait_physics_frames(60)
		var pin := view.stuck_object(PLACES[cause]) as Pin
		assert_not_null(pin, cause)
		if pin == null:
			return
		assert_true(view.elevator.touches(pin), "a shovel presses on it")
		assert_gt(view.elevator.obstruction_m, 0.0015, "and the pin holds it back")
		assert_false(lane.elevator_turning())
		assert_true(await wait_until(func() -> bool: return lane.displayed_code() == "EJ", 8.0), cause)
