extends GutTest
## Check the Beginner menu's recommendation against the actual service steps
## in the main scene. Asking for a hint must never perform a diagnostic test.

const Steps := preload("res://scripts/ui/repair_steps.gd")
const TrainingCauses := preload("res://scripts/session/training_causes.gd")
const CauseRepair := preload("res://tests/game/cause_repair.gd")
## With these codes the plug of the part can be out, so the hint is to look before measuring.
const PLUGS := {"64": &"sweep.motor", "76": NexgenCycle.ST}

var hall: BowlingCenter
var lane: LaneController
var actions: InteractionSystem
var _mode: StringName
var _level: StringName
var _seed: int
var _reveal: bool


func before_each() -> void:
	_mode = Config.game_mode
	_level = Config.assistance_level
	_seed = Config.rng_seed
	_reveal = Config.reveal_root_cause
	Config.set_reveal_root_cause(false)
	ComponentRegistry.clear()
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	TestPhysicsWorld.load_tables(hall.lane)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	lane = hall.lane.controller
	lane.clock_running = false
	actions = InteractionSystem.find(get_tree())


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(_mode)
	Config.set_assistance_level(_level)
	Config.set_reveal_root_cause(_reveal)
	Config.rng_seed = _seed


func _suggestion(id: StringName) -> StringName:
	assert_true(actions.select(id), str(id))
	var before := lane.diagnosis()
	var hint := Steps.for_selection(lane, actions, id)
	assert_eq(lane.diagnosis(), before, "A hint cannot change evidence or repair progress")
	assert_eq(actions.selected_id, id, "A hint cannot select another part")
	if not hint.is_empty():
		assert_false(str(hint.get("text", "")).strip_edges().is_empty(), str(id))
	return hint.get("action", &"")


func _check_repair(id: StringName, probes: Array[StringName], repair: StringName) -> void:
	var label := "%s on %s" % [lane.displayed_code(), id]
	for probe: StringName in probes:
		assert_true(actions.set_tool(&"ohmmeter" if probe == &"measure" else &""))
		assert_eq(_suggestion(id), probe, label)
		assert_true(actions.perform(probe).allowed, label)
	assert_eq(_suggestion(id), repair, label)
	assert_true(actions.perform(repair).validated, label)
	assert_ne(_suggestion(id), repair, "No stale repair after " + label)


func _time_out_load() -> void:
	# Let the holder time out while both elevators still deliver pulses.
	for tick: int in 8:
		lane.pair.advance_time_ms(5000)
		for number: int in [1, 2]:
			lane.machine_input(number, &"elevator_pulsed")


func test_every_cause_of_a_numbered_code_leads_to_its_repair() -> void:
	for code: String in GameSession.training_codes():
		if not code.is_valid_int() and code != "P0":
			continue
		for cause: String in TrainingCauses.ids(code):
			var label := "%s %s" % [code, cause]
			assert_eq(hall.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 180, code, true, 1, false, cause), "", label)
			if ControllerMonitors.has_monitor(code):
				_time_out_load()
			assert_true(await wait_until(func() -> bool: return lane.displayed_code() == code, 20.0, label))
			await wait_physics_frames(1)
			var repair := CauseRepair.of(code, cause)
			var id: StringName = repair.target
			if repair.action == &"clear_obstruction":
				assert_ne(_suggestion(id), &"replace", label)
				if NexgenCycle.is_load(code):
					assert_ne(_suggestion(NexgenCycle.holder(int(code))), &"replace", label)
				continue
			var probes: Array[StringName] = [repair.probe]
			if PLUGS.get(code) == id and repair.probe == &"measure":
				probes.push_front(&"inspect")
			_check_repair(id, probes, repair.action)


func test_empty_holder_without_a_stuck_pin_needs_no_replacement() -> void:
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 439), "")
	TestPhysicsWorld.load_tables(hall.lane)
	HandGrab.find(get_tree()).take_pin(hall.lane.deck.holder_pin(9))
	_time_out_load()
	assert_eq(lane.displayed_code(), "09")
	assert_null(hall.lane.view.stuck_object(NexgenCycle.station(9)))
	assert_ne(_suggestion(NexgenCycle.holder(9)), &"replace")
	assert_ne(_suggestion(NexgenCycle.station(9)), &"replace")
	# In training the holder's own parts come into question only while a pin waits above it.
	for waiting: bool in [true, false]:
		assert_eq(hall.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 439, "09", true, 1, false, "gs_09_pinholder_switch"), "")
		if not waiting:
			TestPhysicsWorld.open_slot(hall.lane.deck, 9)
		_time_out_load()
		assert_eq(lane.displayed_code(), "09")
		assert_eq(_suggestion(NexgenCycle.holder(9)), &"measure" if waiting else &"")


func test_belt_tension_requires_adjustment_and_a_stuck_pin_does_not_need_a_motor() -> void:
	for variant: String in ["belt_loose", "pin_at_bottom"]:
		assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 439), "")
		assert_true(lane.inject_variant("EJ", variant))
		lane.advance_clock(6.0)
		await wait_physics_frames(2)
		assert_eq(lane.displayed_code(), "EJ")
		if variant == "belt_loose":
			_check_repair(&"distributor.motor_belt", [&"inspect"], &"adjust")
		else:
			assert_ne(_suggestion(&"elevator.assembly"), &"replace")
			assert_ne(_suggestion(&"distributor.motor"), &"replace")


func test_broken_and_disconnected_cables_have_different_repairs() -> void:
	var id := MachineCodeVisuals.AS_CABLE
	for variant: String in ["as_cable_disconnected", "as_cable_broken"]:
		assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 439), "")
		assert_true(lane.inject_variant("BA", variant))
		await wait_physics_frames(2)
		assert_eq(lane.displayed_code(), "BA")
		var unplugged := variant == "as_cable_disconnected"
		var probe := &"inspect" if unplugged else &"measure"
		var repair := &"connect" if unplugged else &"replace"
		assert_true(lane.interact(id, probe, &"" if unplugged else &"ohmmeter").allowed)
		assert_eq(_suggestion(id), repair, variant)
		assert_true(actions.perform(repair).validated, variant)
		assert_ne(_suggestion(id), repair, variant)
