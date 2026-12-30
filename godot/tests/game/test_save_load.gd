extends GutTest
## Save and load on the real scene (Track 3 tests): a save made mid-game after a physical delivery
## and a save made mid-fault (J1 forced and raised, before the repair) load into a FRESH lane with
## the same scoring, machine state, displayed code, case and verification, and the physical scene
## re-synced through EventBus.lane_reset (deck, pinsetter pose, TS1). Corrupted or unknown files
## are refused and change nothing. Saves go to a test folder, never the player's slots.

const MAX_DELIVERY_S: float = 20.0
const MAX_CYCLE_S: float = 25.0
const TS1: StringName = &"table.switch_ts1"

var lane: BowlingLane = null
var session: GameSession = null
var saves: SaveService = null
var recorded: int = 0
var ready_count: int = 0
var switch_reports: Array = []


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	recorded = 0
	ready_count = 0
	switch_reports = []
	session = GameSession.new()
	add_child_autofree(session)
	saves = SaveService.new()
	saves.save_dir = "user://test_save_load_%d" % OS.get_process_id()
	add_child_autofree(saves)
	EventBus.delivery_recorded.connect(_on_delivery_recorded)
	EventBus.ready_to_bowl.connect(_on_ready_to_bowl)
	EventBus.switch_changed.connect(_on_switch_changed)
	await _fresh_lane()


func after_each() -> void:
	EventBus.delivery_recorded.disconnect(_on_delivery_recorded)
	EventBus.ready_to_bowl.disconnect(_on_ready_to_bowl)
	EventBus.switch_changed.disconnect(_on_switch_changed)
	if lane != null and is_instance_valid(lane):
		lane.free()
	lane = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	_remove_save_dir()
	session = null
	saves = null
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")


func _on_delivery_recorded(_frame: int, _ball: int, _pinfall: int, _foul: bool, _next_mask: int, _game_over: bool) -> void:
	recorded += 1


func _on_ready_to_bowl() -> void:
	ready_count += 1


func _on_switch_changed(component_id: StringName, closed: bool) -> void:
	switch_reports.append([component_id, closed])


## Frees the current lane (if any) and builds a new one: a fresh LaneController and scene.
func _fresh_lane() -> void:
	if lane != null and is_instance_valid(lane):
		lane.free()
		lane = null
		await wait_physics_frames(1)
	ComponentRegistry.clear()
	lane = BowlingLane.new()
	add_child(lane)
	await wait_physics_frames(3)


func _remove_save_dir() -> void:
	var dir: String = ProjectSettings.globalize_path(saves.save_dir)
	if not DirAccess.dir_exists_absolute(dir):
		return
	for file: String in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(file))
	DirAccess.remove_absolute(dir)


## Everything a load must restore, from the controller's visible getters (plus the core snapshot
## for an exact comparison; tests may read sim).
func _state() -> Dictionary:
	var c: LaneController = lane.controller
	return {
		"rolls": c.scoring.rolls(),
		"total": c.scoring.total(),
		"frame": c.scoring.current_frame(),
		"ball": c.scoring.ball_in_frame(),
		"expected_mask": c.scoring.expected_standing_mask(),
		"deliveries": JSON.stringify(c.deliveries),
		"machine_state": c.machine_state(),
		"display": c.displayed_code(),
		"trouble_light": c.trouble_light(),
		"case": c.case_code(),
		"verification": c.verification_status(),
		"diagnosis": JSON.stringify(c.diagnosis()),
		"ts1_reported": c.reported_switch(TS1),
		"ts1_reading": c.sensor_reading(TS1),
		"snapshot": JSON.stringify(c.sim.snapshot()),
	}


func _bowl(power: float) -> void:
	var before: int = recorded
	assert_true(lane.bowler.throw_ball(power), "the bowler may throw")
	assert_true(await wait_until(func() -> bool: return recorded > before, MAX_DELIVERY_S, "delivery scored"), "delivery scored")


func _await_cycle(ready_before: int) -> void:
	assert_true(await wait_until(func() -> bool: return ready_count > ready_before and lane.ball_return.on_rack, MAX_CYCLE_S, "pinsetter cycle and ball return"), "pinsetter cycle and ball return")


## Loads `slot` into a fresh lane and checks the visible state and the scene re-sync.
func _load_into_fresh_lane(slot: int, saved: Dictionary) -> void:
	await _fresh_lane()
	# Another session first, so the load visibly restores the saved one.
	assert_eq(session.start(Config.MODE_CENTER_OPERATIONS, &"expert", 1), "")
	switch_reports = []
	assert_eq(saves.load_slot(slot), "", "slot %d loads" % slot)
	# Compare the restored instant before a live elevator can emit its
	# next pulse. Still allow ten frames for the scene checks below.
	var restored_snapshot := JSON.stringify(lane.controller.sim.snapshot())
	await wait_physics_frames(10)
	var loaded: Dictionary = _state()
	loaded["snapshot"] = restored_snapshot
	for key: String in saved:
		assert_eq(loaded[key], saved[key], "slot %d: %s restored" % [slot, key])
	assert_eq(switch_reports, [], "slot %d: the re-sync reported no switch change" % slot)
	assert_eq(lane.deck.standing_mask(), saved["expected_mask"], "slot %d: the deck stands as the next ball expects" % slot)
	assert_true(lane.ball_return.on_rack, "slot %d: the ball is on the rack" % slot)
	assert_eq(session.mode, Config.MODE_FREE_BOWLING)
	assert_eq(session.level, &"intermediate")
	assert_eq(Config.game_mode, Config.MODE_FREE_BOWLING)
	assert_eq(Config.assistance_level, &"intermediate")


func test_save_mid_game_and_mid_fault_then_load_into_fresh_lanes() -> void:
	assert_eq(session.start(Config.MODE_FREE_BOWLING, &"intermediate", 424242), "")
	await wait_physics_frames(3)
	# 1. A real physical delivery, then the pinsetter cycle: save mid-game.
	var ready_before: int = ready_count
	await _bowl(0.75)
	await _await_cycle(ready_before)
	assert_eq(lane.controller.last_delivery_error, "")
	assert_eq(saves.save_slot(1), "")
	var mid_game: Dictionary = _state()
	assert_eq(mid_game["machine_state"], &"running")
	assert_eq((mid_game["rolls"] as PackedInt32Array).size(), 1)

	# 2. J1 forced and raised on the next ball (the stuck object jams the table): save mid-fault,
	#    in the steady state after the jam (before any repair).
	assert_true(lane.controller.force_fault("J1", "foreign_object", 0))
	await _bowl(0.6)
	assert_true(await wait_until(func() -> bool: return lane.controller.machine_state() == &"stopped_fault", MAX_DELIVERY_S, "the CPU stops"), "the CPU stops")
	await wait_seconds(1.0)
	assert_true(lane.view.jammed)
	assert_eq(saves.save_slot(2), "")
	var mid_fault: Dictionary = _state()
	assert_eq(mid_fault["display"], "J1")
	assert_eq(mid_fault["case"], "J1")
	assert_eq(mid_fault["ts1_reading"], "closed", "the CPU reads TS1 made")

	# 3. Load each into a fresh lane.
	await _load_into_fresh_lane(1, mid_game)
	assert_false(lane.view.jammed)
	# The game goes on from the loaded state: the next ball scores on the re-synced deck.
	var rolls_before: int = lane.controller.scoring.rolls().size()
	await _bowl(0.7)
	assert_eq(lane.controller.last_delivery_error, "", "the next delivery scored after the load")
	assert_eq(lane.controller.scoring.rolls().size(), rolls_before + 1)

	await _load_into_fresh_lane(2, mid_fault)
	assert_true(lane.view.jammed, "the stuck object holds the shaft again")
	assert_eq(lane.controller.displayed_code(), "J1", "J1 still shows: no spurious report cleared it")
	assert_eq(lane.controller.machine_state(), &"stopped_fault")
	assert_true(lane.controller.trouble_light())
	assert_eq(lane.controller.sensor_reading(TS1), "closed")
	# Either key rechecks the saved J1. A failed check leaves it repairable.
	var controls := OperatorControls.new()
	add_child_autofree(controls)
	watch_signals(lane.controller)
	for key: StringName in [OperatorControls.RESET, OperatorControls.SET_PINS]:
		assert_eq(controls.operate(key), "")
		assert_eq(lane.controller.displayed_code(), "J1")
		assert_eq(lane.controller.verification_status(), &"failed")
	assert_signal_emit_count(lane.controller, "machine_fault_raised", 2)
	assert_eq(lane.controller.machine_state(), &"stopped_fault", "a reset never fixes the jam")
	EventBus.mechanic_stop_switch_changed.emit(false)
	assert_true(lane.controller.interact(&"table.swing_shaft", &"inspect").allowed)
	assert_true(lane.controller.interact(&"table.swing_shaft", &"clear_obstruction").validated)
	assert_true(await wait_until(func() -> bool: return lane.controller.reported_switch(TS1) == "open", 3.0, "TS1 reported open"), "TS1 reported open")
	EventBus.mechanic_stop_switch_changed.emit(true)
	EventBus.stop_run_changed.emit(true)
	assert_eq(lane.controller.verification_status(), &"pending")
	assert_eq(controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(lane.controller.verification_status(), &"passed")
	assert_eq(lane.controller.machine_state(), &"running")


func test_save_keeps_a_scored_ball_coasting_to_an_operator_stopped_gate() -> void:
	assert_eq(session.start(Config.MODE_FREE_BOWLING, &"intermediate", 424242), "")
	await wait_physics_frames(3)
	# The left gutter feeds the far end of the pit without disturbing the rack. This throw is the
	# mirror image of the one in test_delivery_physics.gd that stays in the channel. A faster ball
	# hops over the gutter adapter and can fell a pin; it then reaches the gate before its score.
	# A headpin collision can leave the ball at the gate before the pins settle.
	lane.bowler.set_stance(-0.45, 4.4)
	lane.bowler.set_aim(-4.0)
	await _bowl(0.7)
	assert_eq(lane.deck.standing_mask(), PinDeck.FULL_RACK, "the rack is undisturbed")
	var feed := lane.ball_return
	EventBus.stop_run_changed.emit(false)
	assert_true(await wait_until(feed.is_travelling, 3.0, "rolling in the pit"))
	# The guide takes ownership at rest. Save after measurable travel.
	var start := lane.ball.global_position
	assert_true(await wait_until(func() -> bool: return lane.ball.global_position.distance_to(start) > 0.05, 1.0, "coasting toward gate"))
	assert_true(feed.transport_moving(1))
	var point := lane.ball.global_position
	var rolls := lane.controller.scoring.rolls()
	assert_eq(saves.save_slot(3), "")
	await _fresh_lane()
	assert_eq(saves.load_slot(3), "")
	feed = lane.ball_return
	assert_false(feed.on_rack)
	assert_almost_eq(lane.ball.global_position, point, Vector3.ONE * 0.002)
	assert_true(await wait_until(func() -> bool: return feed.stopped_for_service(1) == feed and lane.ball.linear_velocity.length() < BallReturn.AT_REST_SPEED_M_S, 4.0))
	# No guide sets the ball on its mark. The slope takes it on to the closed door, where it lies on
	# the band and leans on the panel, up to 41 mm behind the middle of the door (the cushion).
	await wait_physics_frames(60)
	var rest := lane.ball.global_position
	assert_between(feed.channels[0].door_gap(rest), -0.002, 0.003, "leans on the closed door")
	assert_between(rest.z - feed.channels[0].door_entry(0).z, -0.045, 0.070, "at the panel")
	var ray := PhysicsRayQueryParameters3D.create(rest, rest + Vector3.DOWN * 0.3, lane.ball.collision_mask, [lane.ball.get_rid()])
	var below := lane.get_world_3d().direct_space_state.intersect_ray(ray)
	assert_eq(ComponentRegistry.component_of(below.get("collider") as Node), &"ball_return.transport_band", "over the band")
	assert_almost_eq(rest.y - (below.get("position", Vector3.INF) as Vector3).y, BowlingBall.RADIUS_M, 0.002, "and on it")
	await wait_physics_frames(60)
	assert_almost_eq(lane.ball.global_position, rest, Vector3.ONE * 0.002, "and it stays there")
	assert_eq(feed.channels[0].active_side, -1)
	var controls := OperatorControls.new()
	add_child_autofree(controls)
	EventBus.stop_run_changed.emit(true)
	assert_eq(controls.operate(OperatorControls.RESET), "")
	assert_true(await wait_until(func() -> bool: return feed.on_rack, MAX_CYCLE_S, "released after restart"))
	assert_eq(lane.controller.scoring.rolls(), rolls)
	assert_true(lane.controller.service_for(1)._house.is_empty())


func test_ts1_out_of_adjustment_save_reloads_with_ts1_reported_closed() -> void:
	assert_eq(session.start(Config.MODE_FREE_BOWLING, &"intermediate", 99), "")
	assert_true(lane.controller.inject_incident("J1", "ts1_adjust", 0))
	assert_true(await wait_until(func() -> bool: return lane.controller.reported_switch(TS1) == "closed", 3.0, "the high arm makes TS1"), "the high arm makes TS1")
	await wait_physics_frames(10)
	assert_true(lane.view.ts1_misadjusted)
	assert_eq(lane.controller.reported_switch(TS1), "closed")
	assert_eq(saves.save_slot(4), "")
	var saved: Dictionary = _state()
	await _load_into_fresh_lane(4, saved)
	assert_true(lane.view.ts1_misadjusted, "the arm sits high again")
	assert_eq(lane.controller.reported_switch(TS1), "closed", "TS1 reported closed after the load")
	assert_eq(lane.controller.displayed_code(), "J1")


func test_corrupted_and_unknown_files_are_refused_and_change_nothing() -> void:
	assert_eq(session.start(Config.MODE_FREE_BOWLING, &"intermediate", 7), "")
	await _bowl(0.7)
	assert_eq(saves.save_slot(1), "")
	var path: String = saves.slot_path(1)
	var good: String = FileAccess.get_file_as_string(path)
	var parsed: Dictionary = JSON.parse_string(good)

	# Change the running game so a wrongful load would show.
	assert_eq(session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 8, "J1"), "")
	var before: Dictionary = _state()
	var config_before: Array = [Config.game_mode, Config.assistance_level, Config.reveal_root_cause, Config.rng_seed]
	var session_before: String = JSON.stringify(session.to_save())

	var bad_files: Dictionary = {
		"truncated": good.substr(0, good.length() / 2),
		"garbage": "this is not a save",
		"array": "[1, 2, 3]",
	}
	var wrong_version: Dictionary = parsed.duplicate(true)
	wrong_version["version"] = 99
	bad_files["unknown version"] = JSON.stringify(wrong_version)
	var wrong_format: Dictionary = parsed.duplicate(true)
	wrong_format["format"] = "someone-elses-save"
	bad_files["other format"] = JSON.stringify(wrong_format)
	var tampered: Dictionary = parsed.duplicate(true)
	# A legal first delivery can already be a strike. Always change a recorded bit.
	var delivery: Dictionary = tampered.body.lane.deliveries[0]
	delivery["foul"] = not bool(delivery["foul"])
	assert_ne(tampered, parsed)
	bad_files["tampered"] = JSON.stringify(tampered)
	var expected_reason: Dictionary = {
		"truncated": "corrupted", "garbage": "corrupted", "array": "corrupted",
		"unknown version": "unknown save version", "other format": "not a BowlingSim2027 save",
		"tampered": "checksum",
	}
	for label: String in bad_files:
		var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
		file.store_string(str(bad_files[label]))
		file.close()
		var reason: String = saves.load_slot(1)
		assert_string_contains(reason, str(expected_reason[label]), label)
		assert_eq(_state(), before, "%s: the lane is unchanged" % label)
		assert_eq([Config.game_mode, Config.assistance_level, Config.reveal_root_cause, Config.rng_seed], config_before, "%s: Config unchanged" % label)
		assert_eq(JSON.stringify(session.to_save()), session_before, "%s: the session is unchanged" % label)
	assert_string_contains(saves.load_slot(5), "empty")
	assert_string_contains(saves.load_slot(SaveService.SLOT_COUNT), "does not exist")
	assert_string_contains(saves.save_slot(-1), "does not exist")
	var slots: Array[Dictionary] = saves.list_slots()
	assert_eq(slots.size(), SaveService.SLOT_COUNT)
	assert_true(bool(slots[1]["exists"]))
	assert_false(bool(slots[1]["ok"]), "the tampered slot is listed as unusable")
	assert_false(bool(slots[5]["exists"]))


func test_hot_keys_save_and_load_slot_zero() -> void:
	assert_eq(session.start(Config.MODE_FREE_BOWLING, &"expert", 11), "")
	await _bowl(0.7)
	var saved: Dictionary = _state()
	var press: InputEventAction = InputEventAction.new()
	press.action = &"save_game"
	press.pressed = true
	saves._unhandled_input(press)
	assert_true(FileAccess.file_exists(saves.slot_path(SaveService.HOTKEY_SLOT)), "F5 saved slot 0")
	assert_eq(saves.last_message, "Saved to slot 0.")
	var slots: Array[Dictionary] = saves.list_slots()
	assert_true(bool(slots[0]["ok"]))
	assert_eq(slots[0]["mode"], String(Config.MODE_FREE_BOWLING))
	assert_eq(slots[0]["level"], "expert")
	assert_eq(session.start(Config.MODE_CENTER_OPERATIONS, &"beginner", 12), "")
	await wait_physics_frames(3)
	var load_press: InputEventAction = InputEventAction.new()
	load_press.action = &"load_game"
	load_press.pressed = true
	saves._unhandled_input(load_press)
	assert_eq(saves.last_message, "Loaded slot 0.")
	assert_eq(_state()["rolls"], saved["rolls"])
	assert_eq(_state()["snapshot"], saved["snapshot"])
	assert_eq(Config.assistance_level, &"expert")
	assert_eq(session.mode, Config.MODE_FREE_BOWLING)


func test_a_lane_without_a_started_session_saves_and_loads() -> void:
	assert_false(session.active)
	Config.set_assistance_level(&"intermediate")
	await _bowl(0.7)
	assert_eq(saves.save_slot(6), "")
	var saved: Dictionary = _state()
	await _load_into_fresh_lane(6, saved)
	assert_false(session.active, "the saved session was inactive")
