extends GutTest
## Game modes and assistance levels (SPEC sections 19 and 20) through GameSession, on a bare
## LaneController (machine events are emitted on the EventBus as the scene would).
## Tests may read lane.sim to assert; GameSession itself never does.

var lane: LaneController = null
var session: GameSession = null
var started: Array = []


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	started = []
	lane = LaneController.new()
	add_child_autofree(lane)
	session = GameSession.new()
	add_child_autofree(session)
	EventBus.session_started.connect(_on_session_started)


func after_each() -> void:
	EventBus.session_started.disconnect(_on_session_started)
	lane = null
	session = null
	await wait_physics_frames(1)
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")


func _on_session_started(mode: StringName, level: StringName, scenario: String) -> void:
	started.append([mode, level, scenario])


## One ball's machine events (the evaluation events of the core: ball_detected, pins_settled and
## the reported motions).
func _machine_ball(standing: int) -> void:
	EventBus.ball_released.emit(&"ball_14lb", 14.0)
	EventBus.ball_detected.emit()
	EventBus.pins_settled.emit(standing)
	EventBus.motion_completed.emit(&"sweep.assembly", &"sweep_once")
	EventBus.motion_completed.emit(&"table.assembly", &"lower_to_set")


func test_free_bowling_draws_no_fault_over_many_machine_events() -> void:
	assert_eq(session.start(Config.MODE_FREE_BOWLING, &"beginner", 20261211), "")
	assert_eq(started, [[Config.MODE_FREE_BOWLING, &"beginner", ""]])
	assert_eq(lane.sim.mode, Config.MODE_FREE_BOWLING)
	assert_eq(lane.sim.faults.probability_of("J1"), 0.0, "free bowling multiplier 0 (data/probabilities)")
	for game: int in 15:
		lane.new_game()
		for ball: int in 20:
			_machine_ball(1023)
	assert_eq(lane.sim.draw_log.size(), 15 * 20 * 4, "every machine event was evaluated")
	for draw: Variant in lane.sim.draw_log:
		assert_eq(str((draw as Dictionary).get("code", "")), "", "no fault drawn")
	assert_eq(lane.displayed_code(), "")
	assert_eq(lane.machine_state(), &"running")
	assert_eq(lane.scoring.total(), 0)
	assert_true(lane.scoring.is_complete())


func test_bad_starts_are_refused_and_change_nothing() -> void:
	assert_eq(session.start(Config.MODE_FREE_BOWLING, &"beginner", 1), "")
	var sim_before: LaneSimulation = lane.sim
	assert_string_contains(session.start(&"bowling_on_mars", &"beginner", 2), "unknown game mode")
	assert_string_contains(session.start(Config.MODE_FREE_BOWLING, &"wizard", 2), "unknown assistance level")
	assert_string_contains(session.start(Config.MODE_FREE_BOWLING, &"beginner", 2, "J1"), "has no scenario")
	assert_string_contains(session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 2), "pick a code")
	assert_string_contains(session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 2, "77"), "not supported")
	assert_string_contains(session.start(Config.MODE_EXPERT_CHALLENGE, &"expert", 2, "00"), "not supported")
	assert_same(lane.sim, sim_before, "the lane was not restarted")
	assert_eq(Config.game_mode, Config.MODE_FREE_BOWLING)
	assert_eq(session.mode, Config.MODE_FREE_BOWLING)
	assert_eq(started.size(), 1)


func test_mechanic_training_raises_the_picked_supported_code() -> void:
	assert_eq(GameSession.training_codes(), FaultEffects.supported_codes())
	assert_string_contains(session.start(Config.MODE_MECHANIC_TRAINING, &"intermediate", 5, "77"), "not supported")
	assert_eq(session.start(Config.MODE_MECHANIC_TRAINING, &"intermediate", 5, "J1"), "")
	assert_eq(started, [[Config.MODE_MECHANIC_TRAINING, &"intermediate", "J1"]])
	assert_eq(session.visible_state()["scenario"], "J1", "training shows its scenario")
	assert_eq(Config.assistance_level, &"intermediate")
	assert_eq(lane.machine_state(), &"running", "drawn on the next machine event, not at once")
	EventBus.ball_detected.emit()
	assert_eq(lane.machine_state(), &"stopped_fault")
	assert_eq(lane.displayed_code(), "J1")
	assert_eq(lane.case_code(), "J1")


func test_training_j1_jams_a_pin_at_the_swing_shaft_on_the_next_ball() -> void:
	for level: StringName in Config.LEVELS:
		for seed_value: int in [5, 777]:
			assert_eq(session.start(Config.MODE_MECHANIC_TRAINING, level, seed_value, "J1"), "")
			assert_eq(lane.physical_field(&"table.swing_shaft", &"obstruction"), "none")
			EventBus.ball_detected.emit()
			assert_eq(lane.displayed_code(), "J1")
			assert_eq(lane.physical_field(&"table.swing_shaft", &"obstruction"), "pin", "%s seed %d" % [level, seed_value])


func test_training_09_starts_without_a_ball_and_stops_at_40_seconds() -> void:
	lane.clock_running = false
	assert_eq(session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 420, "09"), "")
	lane._advance(39999)
	assert_eq(lane.machine_state(), &"running")
	assert_eq(lane.displayed_code(), "")
	lane._advance(1)
	assert_eq(lane.machine_state(), &"stopped_fault")
	assert_eq(lane.displayed_code(), "09")
	assert_string_contains(MechanicUiText.display_title("09"), "40")
	assert_eq(lane.deliveries.size(), 0)


func test_compliant_inspections_have_the_same_effect_at_every_level() -> void:
	var runs: Array = []
	for level: StringName in Config.LEVELS:
		assert_eq(session.start(Config.MODE_MECHANIC_TRAINING, level, 777, "J1"), "")
		assert_eq(Config.assistance_level, level)
		_machine_ball(1023)
		EventBus.mechanic_stop_switch_changed.emit(false)
		lane.interact(&"table.swing_shaft", &"inspect")
		lane.interact(&"table.ts1_mechanism", &"inspect")
		lane.interact(&"table.switch_ts1", &"measure")
		runs.append({
			"log": JSON.stringify(lane.sim.event_log),
			"snapshot": JSON.stringify(lane.sim.snapshot()),
			"display": lane.displayed_code(),
			"state": lane.machine_state(),
		})
	assert_eq(runs[0]["display"], "J1")
	for i: int in range(1, runs.size()):
		assert_eq(runs[i], runs[0], "level %s: same simulation as %s" % [Config.LEVELS[i], Config.LEVELS[0]])
	# Changing the level mid-session leaves the existing physical state intact.
	var snapshot: String = JSON.stringify(lane.sim.snapshot())
	var sim_before: LaneSimulation = lane.sim
	assert_eq(session.set_level(&"beginner"), "")
	assert_eq(session.set_reveal_root_cause(true), "")
	assert_true(Config.reveal_root_cause)
	assert_eq(session.set_level(&"expert"), "")
	assert_false(Config.reveal_root_cause, "reveal is beginner only")
	assert_string_contains(session.set_reveal_root_cause(true), "beginner")
	assert_same(lane.sim, sim_before)
	assert_eq(JSON.stringify(lane.sim.snapshot()), snapshot, "the simulation did not change")


func test_expert_challenge_hides_its_scenario_and_scores_the_repair() -> void:
	# A seed whose hidden J1 draws the foreign-object cause (tests may read the hidden fault).
	var found: bool = false
	for seed_value: int in range(1, 60):
		assert_eq(session.start(Config.MODE_EXPERT_CHALLENGE, &"beginner", seed_value, "J1"), "")
		EventBus.ball_detected.emit()
		var actual: ActiveFault = lane.sim.diagnostics.actual_fault
		if actual != null and actual.cause_id == "foreign_object":
			found = true
			break
	assert_true(found, "a seed draws the foreign object")
	if not found:
		return
	assert_eq(Config.assistance_level, &"expert", "the challenge runs at the expert level")
	assert_eq(session.level, &"expert")
	assert_eq(started[started.size() - 1], [Config.MODE_EXPERT_CHALLENGE, &"expert", ""], "the scenario is not announced")
	assert_eq(session.scenario_label(), "")
	assert_true(bool(session.visible_state()["scenario_hidden"]))
	assert_string_contains(session.set_level(&"beginner"), "expert level")
	assert_eq(lane.displayed_code(), "J1")
	var challenge: Dictionary = session.visible_state()["challenge"]
	assert_true(bool(challenge["running"]), "the clock starts with the fault")
	assert_eq(challenge["code"], "J1", "the displayed code")
	await wait_physics_frames(30)
	# A blocked action (no isolation yet): safety compliance.
	var blocked: InteractionResult = lane.interact(&"table.swing_shaft", &"clear_obstruction")
	assert_false(blocked.allowed)
	EventBus.mechanic_stop_switch_changed.emit(false)
	assert_true(lane.interact(&"table.swing_shaft", &"inspect").allowed)
	assert_true(lane.interact(&"table.swing_shaft", &"clear_obstruction").validated)
	EventBus.mechanic_stop_switch_changed.emit(true)
	EventBus.stop_run_changed.emit(true)
	assert_eq(lane.verification_status(), &"pending")
	assert_true(lane.request_restart(1))
	assert_eq(lane.verification_status(), &"passed")
	challenge = session.visible_state()["challenge"]
	assert_false(bool(challenge["running"]))
	assert_true(bool(challenge["completed"]))
	assert_eq(challenge["blocked_actions"], 1)
	assert_eq(challenge["failed_verifications"], 0)
	var elapsed: float = float(challenge["elapsed_s"])
	assert_gt(elapsed, 0.0, "the clock ran")
	var score: int = int(challenge["score"])
	assert_eq(score, maxi(0, roundi(float(SessionChallenge.BASE_SCORE) - elapsed * SessionChallenge.SECOND_PENALTY - float(SessionChallenge.BLOCKED_PENALTY))))
	assert_lt(score, SessionChallenge.BASE_SCORE)
	await wait_physics_frames(10)
	assert_eq(float(session.visible_state()["challenge"]["elapsed_s"]), elapsed, "the clock stopped")


## The challenge's hidden J1 can be any modelled cause (GameSession forces the code only), so each
## one is completed with its documented step (data/repair_procedures, the step whose target the
## drawn variant changed). The scene-level runs of the same causes are in test_j1_causes.gd.
func test_expert_challenge_completes_with_every_j1_cause() -> void:
	for cause_id: String in FaultEffects.cause_ids("J1"):
		var found: bool = false
		for seed_value: int in range(1, 200):
			assert_eq(session.start(Config.MODE_EXPERT_CHALLENGE, &"beginner", seed_value, "J1"), "")
			EventBus.ball_detected.emit()
			var drawn: ActiveFault = lane.sim.diagnostics.actual_fault
			if drawn != null and drawn.cause_id == cause_id:
				found = true
				break
		assert_true(found, "a seed draws %s" % cause_id)
		if not found:
			continue
		var actual: ActiveFault = lane.sim.diagnostics.actual_fault
		var faulted: String = str((FaultEffects.variants("J1", cause_id)[actual.variant_index][0] as Dictionary)["component_id"])
		var step: Dictionary = {}
		for procedure: Variant in lane.procedures("J1"):
			if str((procedure as Dictionary)["cause_id"]) != cause_id:
				continue
			for candidate: Variant in (procedure as Dictionary)["steps"]:
				if str((candidate as Dictionary)["target_component_id"]) == faulted:
					step = candidate
		assert_false(step.is_empty(), "%s: a documented step repairs %s" % [cause_id, faulted])
		if step.is_empty():
			continue
		var target: StringName = StringName(faulted)
		assert_eq(lane.displayed_code(), "J1", cause_id)
		assert_true(bool(session.visible_state()["challenge"]["running"]), cause_id)
		EventBus.mechanic_stop_switch_changed.emit(false)
		# The observation the core tests use (CoreTestSupport.J1_CASES): measure needs the ohmmeter.
		var electrical: bool = cause_id == "ts1_short"
		var seen: InteractionResult = lane.interact(target, &"measure" if electrical else &"inspect", &"ohmmeter" if electrical else &"")
		assert_true(seen.allowed, "%s: %s" % [cause_id, seen.reason])
		assert_eq(lane.confirmed_root_cause(), {"code": "J1", "cause_id": cause_id}, cause_id)
		var tool: StringName = &"" if step["tool"] == null else StringName(str(step["tool"]))
		var fixed: InteractionResult = lane.interact(target, StringName(str(step["interaction_type"])), tool)
		assert_true(fixed.allowed and fixed.validated, "%s: %s" % [cause_id, fixed.reason])
		EventBus.mechanic_stop_switch_changed.emit(true)
		EventBus.stop_run_changed.emit(true)
		assert_true(lane.request_restart(1), cause_id)
		assert_eq(lane.verification_status(), &"passed", cause_id)
		assert_eq(lane.machine_state(), &"running", cause_id)
		var challenge: Dictionary = session.visible_state()["challenge"]
		assert_true(bool(challenge["completed"]), "%s: the challenge is completed" % cause_id)
		assert_eq(challenge["failed_verifications"], 0, cause_id)


## Kyle, 2026-12-25: the pair runs with only the pin left in. That is not a
## finished repair, whatever other code is repaired meanwhile.
func test_expert_challenge_goes_on_while_the_accelerator_pin_is_left_in() -> void:
	const ACCELERATOR := &"ball_accelerator.assembly"
	var press := func(against: bool) -> void:
		lane.pair.handle_event(0, &"motion_blocked", {"component_id": ACCELERATOR, "blocker_id": &"", "ball_against_pin": against})
	assert_eq(session.start(Config.MODE_EXPERT_CHALLENGE, &"expert", 5, "J1"), "")
	assert_true(lane.inject_variant("BA", "pin_in_accelerator"))
	press.call(true)
	lane.pair.advance_time_ms(4000)
	assert_eq(lane.displayed_code(), "BA")
	assert_eq(session.challenge.code, "BA")
	press.call(false)
	_switch_both(false)
	lane.pair.advance_time(6.0)
	_switch_both(true)
	assert_eq(lane.machine_state(), &"running")
	assert_eq(lane.verification_status(), &"pending")
	assert_true(session.challenge.running)
	# The next code opens its own case and passes its own check.
	EventBus.verification_changed.emit("J1", &"passed")
	await wait_physics_frames(3)
	assert_true(session.challenge.running, "the pin is still in")
	_switch_both(false)
	assert_true(lane.interact(ACCELERATOR, &"clear_obstruction").validated)
	await wait_physics_frames(3)
	assert_true(session.challenge.running, "not running yet")
	_switch_both(true)
	await wait_physics_frames(3)
	assert_eq(lane.verification_status(), &"passed")
	assert_true(session.challenge.completed)
	# The same, with the BA case replaced by another code that passed.
	session.challenge.completed = false
	session.challenge.running = true
	await wait_physics_frames(3)
	assert_true(session.challenge.completed, "the clock stops although BA itself sends no second result")


func _switch_both(run: bool) -> void:
	for side: int in 2:
		lane.pair.handle_event(side, &"stop_run_changed", {"run": run})


func test_hidden_scenario_never_reaches_the_visible_state_before_it_shows() -> void:
	assert_eq(session.start(Config.MODE_EXPERT_CHALLENGE, &"expert", 31, "J1"), "")
	assert_true(FaultEffects.supported_codes().has(GameSession.pick_hidden_scenario(31)))
	assert_eq(GameSession.pick_hidden_scenario(31), GameSession.pick_hidden_scenario(31), "deterministic")
	var visible: String = JSON.stringify(session.visible_state())
	for code: String in FaultEffects.supported_codes():
		assert_false(visible.contains('"%s"' % code), "%s not visible before the controller shows it" % code)
	assert_true(lane.sim.faults.has_forced(), "the hidden scenario waits in the core")


func test_center_operations_injects_a_scheduled_customer_incident() -> void:
	var seed_value: int = 4040
	assert_eq(session.start(Config.MODE_CENTER_OPERATIONS, &"beginner", seed_value), "")
	assert_eq(lane.sim.faults.probability_of("J1"), 0.005, "the data's probabilities")
	var due_at: int = session.incidents.next_at
	assert_between(due_at, SessionIncidentSchedule.MIN_DELIVERIES, SessionIncidentSchedule.MAX_DELIVERIES)
	assert_eq(SessionIncidentSchedule.new(seed_value).next_at, due_at, "seeded")
	for ball: int in due_at - 1:
		EventBus.ball_released.emit(&"ball_14lb", 14.0)
		EventBus.pins_settled.emit(1023)
	await wait_physics_frames(1)
	assert_eq(session.incidents.injected_count, 0, "not due yet")
	assert_eq(lane.displayed_code(), "", "no random fault on this seed either")
	EventBus.ball_released.emit(&"ball_14lb", 14.0)
	EventBus.pins_settled.emit(1023)
	await wait_physics_frames(1)
	assert_eq(session.incidents.injected_count, 1, "the incident was applied")
	# Cold BA stalls, EL and EJ all need time to trip.
	if lane.displayed_code().is_empty():
		lane.advance_clock(7.0)
	var catalog: Array[Dictionary] = SessionIncidentSchedule.available()
	var codes: PackedStringArray = PackedStringArray()
	for entry: Dictionary in catalog:
		codes.append(str(entry["code"]))
	assert_true(codes.has(lane.displayed_code()), "a catalog incident's code shows: '%s'" % lane.displayed_code())
	assert_true(String(lane.machine_state()).begins_with("stopped"), "the machine stopped: %s" % lane.machine_state())
	var incident_entries: int = 0
	for entry: Variant in lane.pair.input_log:
		var record: Dictionary = (entry as Dictionary).get("entry", {})
		if bool(record.get("incident", false)) or record.get("event") == "motion_blocked":
			incident_entries += 1
	assert_eq(incident_entries, 1, "logged by the core, so a replay reproduces it")
	# The pair (both lanes and the clock) is what a save replays.
	var replayed: LanePair = LanePair.replay(lane.data, lane.sim.rng_seed, lane.sim.mode, lane.sim.initial_state, lane.pair.input_log)
	for i: int in 2:
		assert_eq(JSON.stringify(replayed.lanes[i].snapshot()), JSON.stringify(lane.pair.lanes[i].snapshot()), "lane %d replays" % i)
	assert_eq(session.visible_state()["incidents"], {"incidents": 1}, "a count, never the cause")
	assert_eq(catalog.size(), SessionIncidentSchedule.CATALOG.size())
	for entry: Dictionary in catalog:
		assert_eq(entry["cause_source"]["page"], "6-12", "the cause is cited: %s" % entry["incident_id"])


## Every supported code can be the Expert Challenge's hidden scenario (seed search over
## GameSession.pick_hidden_scenario), stays hidden until the controller shows it, and shows once
## its condition holds on the game clock. A diagnostic test supplies its own full test rack.
func test_every_supported_code_can_be_the_hidden_scenario() -> void:
	for code: String in FaultEffects.supported_codes():
		var seed_found: int = -1
		for seed_value: int in range(1, 400):
			if GameSession.pick_hidden_scenario(seed_value) == code:
				seed_found = seed_value
				break
		assert_gt(seed_found, 0, "a seed hides %s" % code)
		if seed_found < 0:
			continue
		lane.clock_running = false
		assert_eq(session.start(Config.MODE_EXPERT_CHALLENGE, &"expert", seed_found), "")
		assert_eq(session.visible_state()["scenario"], "", "%s hidden" % code)
		assert_false(session.visible_state()["challenge"]["running"], "waiting for a fault")
		if NexgenCycle.is_load(code) or NexgenCycle.is_detector_test(code):
			assert_eq(lane.deliveries.size(), 0)
			lane._advance(39999)
			assert_eq(lane.displayed_code(), "", code)
			assert_false(session.challenge.running, code)
			lane._advance(1)
		else:
			EventBus.ball_released.emit(&"ball_14lb", 14.0)
			EventBus.ball_detected.emit()
			if lane.displayed_code().is_empty():
				lane.advance_clock(7.0)
		assert_eq(lane.displayed_code(), code, "seed %d shows its hidden %s" % [seed_found, code])
		assert_eq(session.visible_state()["challenge"]["code"], code, "the challenge starts with the code")
		lane.clock_running = true

func test_both_kinds_of_customer_blockage_start_cold() -> void:
	for entry: Dictionary in SessionIncidentSchedule.available():
		if entry["code"] != "BA":
			continue
		assert_eq(session.start(Config.MODE_CENTER_OPERATIONS, &"beginner", 190), "")
		lane.clock_running = false
		session._inject_incident(entry, session._generation)
		assert_eq(session.incidents.injected_count, 1)
		assert_eq(lane.physical_field(&"ball_accelerator.assembly", &"obstruction"), entry["effect"]["value"])
		if entry["effect"]["value"] == "pin":
			lane.advance_clock(5.0)
			assert_false(lane.pair.link.blocked())
			assert_eq(lane.displayed_code(), "")
			lane.machine_input(1, &"motion_blocked", {"component_id": &"ball_accelerator.assembly",
					"blocker_id": &"", "ball_against_pin": true})
		assert_true(lane.pair.link.blocked())
		lane.advance_clock(3.999)
		assert_false(lane.pair.link.thermal_open())
		assert_eq(lane.displayed_code(), "")
		lane.advance_clock(0.001)
		assert_eq(lane.displayed_code(), "BA")
		assert_eq(lane.partner_displayed_code(), "", "a customer's jam came from lane 01")
		assert_eq(lane.partner_machine_state(), &"running")
		assert_false(lane.partner_trouble_light())


func test_beginner_can_repair_without_stop_but_still_needs_a_restart() -> void:
	assert_eq(session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 777, "EL"), "")
	lane._advance(5000)
	assert_eq(lane.displayed_code(), "EL")
	assert_true(lane.can_request_restart(1))
	assert_false(lane.accepts_rack_request(1))
	assert_eq(lane.interact(&"shark.pin_guide", &"measure").reason_id, &"tool_required")
	assert_true(lane.interact(&"shark.pin_guide", &"inspect").allowed)
	assert_eq(lane.interact(&"shark.pin_guide", &"clear_obstruction", &"", 1).reason_id, &"pin_remaining")
	assert_true(lane.can_request_restart(1))
	assert_eq(lane.sensor_reading(&"shark.pin_count_switch"), "closed", "the second pin still holds the switch")
	assert_true(lane.request_restart(1))
	lane._advance(4999)
	assert_eq(lane.displayed_code(), "")
	var saved: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_true(lane.load_save(saved))
	assert_eq(lane.sim.removed_shark_slot, 1)
	assert_eq(lane.sim.monitors.elapsed_ms("EL"), 4999)
	lane._advance(1)
	assert_eq(lane.displayed_code(), "EL")
	assert_true(lane.interact(&"shark.pin_guide", &"clear_obstruction", &"", 2).validated)
	assert_false(lane.is_isolated())
	assert_false(lane.accepts_rack_request(1))
	assert_eq(lane.verification_status(), &"pending")
	assert_eq(lane.safety_skips(), 0)
	assert_true(lane.request_restart(1))
	assert_eq(lane.verification_status(), &"passed")


func test_intermediate_audits_only_successful_skips_and_preserves_them_across_save() -> void:
	assert_eq(session.start(Config.MODE_SANDBOX, &"intermediate", 722), "")
	watch_signals(EventBus)
	assert_true(lane.second_pair.inject_variant(1, "EJ", "pin_at_top_bracket"))
	lane._advance(6000)
	assert_eq(lane.displayed_code(4), "EJ")
	var guard := &"elevator.rear_guard@4"
	var pin := &"elevator.top_bracket@4"
	assert_eq(lane.interact(pin, &"clear_obstruction").reason_id, &"step_order")
	assert_eq(lane.safety_skips(), 0)
	assert_true(lane.interact(guard, &"remove").validated)
	assert_eq(lane.safety_skips(), 1)
	assert_signal_emit_count(EventBus, "safety_skipped", 1)
	assert_eq(session.set_level(&"expert"), "")
	assert_eq(lane.interact(pin, &"clear_obstruction").reason_id, &"not_isolated")
	var save: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_eq(session.start(Config.MODE_SANDBOX, &"expert", 723), "")
	assert_eq(lane.safety_skips(), 0)
	assert_true(lane.load_save(save))
	assert_eq(lane.safety_skips(), 1)
	assert_eq(lane.physical_field(guard, &"connection_status"), "disconnected")
	assert_eq(lane.interact(pin, &"clear_obstruction").reason_id, &"not_isolated")
	assert_eq(session.set_level(&"intermediate"), "")
	lane.machine_input(4, &"stop_run_changed", {"run": false})
	assert_true(lane.interact(pin, &"inspect").allowed)
	assert_eq(lane.safety_skips(), 1, "an isolated inspection followed the protocol")
	var removal := lane.interact(pin, &"clear_obstruction")
	assert_true(removal.validated)
	assert_eq(removal.safety_note, "")
	assert_eq(lane.safety_skips(), 1, "a stopped machine needs no additional power step")
	assert_signal_emit_count(EventBus, "safety_skipped", 1)
	assert_true(lane.interact(guard, &"reinstall").validated)
	lane.machine_input(4, &"stop_run_changed", {"run": true})
	assert_true(lane.request_restart(4))
	assert_eq(lane.verification_status(4), &"passed")


func test_detector_practice_keeps_a_manual_stop() -> void:
	assert_eq(session.start(Config.MODE_SANDBOX, &"beginner", 212), "")
	lane.machine_input(1, &"stop_run_changed", {"run": false})
	assert_eq(session.sandbox.inject_incident("59"), "")
	lane._advance(40000)
	assert_eq(lane.displayed_code(), "59")
	assert_true(lane.machine(1).safety.stop_run_at_stop)
	assert_false(lane.can_request_restart(1))


func test_expert_challenge_refuses_practice_input() -> void:
	assert_eq(session.start(Config.MODE_EXPERT_CHALLENGE, &"beginner", 210, "J1"), "")
	lane.machine_input(1, &"ball_detected")
	lane.machine_input(1, &"component_interacted", {"component_id": &"table.swing_shaft",
		"interaction": &"inspect", "tool": &"", "practice_safety": true})
	assert_eq(lane.machine(1).last_interaction.reason_id, &"not_isolated")
	assert_eq(session.challenge.blocked_actions, 1)
