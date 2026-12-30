extends GutTest
## Sandbox tools (SPEC section 20): edits go to an in-memory copy of the data, never to data/ and
## never to Config.core_data(); an applied copy drives the new lane only; faults and incidents go
## through the core and only supported codes are accepted.

var lane: LaneController = null
var session: GameSession = null
var saves: SaveService = null


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	lane = LaneController.new()
	add_child_autofree(lane)
	session = GameSession.new()
	add_child_autofree(session)
	saves = SaveService.new()
	saves.save_dir = "user://test_sandbox_saves_%d" % OS.get_process_id()
	add_child_autofree(saves)


func after_each() -> void:
	lane = null
	session = null
	saves = null
	await wait_physics_frames(1)
	Config.set_game_mode(Config.MODE_FREE_BOWLING)


## sha256 of every file under the repository's data/ folder.
func _data_hashes() -> Dictionary:
	var root: String = ProjectSettings.globalize_path("res://").path_join("../data").simplify_path()
	var result: Dictionary = {}
	var pending: PackedStringArray = PackedStringArray([root])
	while not pending.is_empty():
		var dir_path: String = pending[pending.size() - 1]
		pending.remove_at(pending.size() - 1)
		for sub: String in DirAccess.get_directories_at(dir_path):
			pending.append(dir_path.path_join(sub))
		for file: String in DirAccess.get_files_at(dir_path):
			var path: String = dir_path.path_join(file)
			result[path] = FileAccess.get_sha256(path)
	return result


func test_edits_apply_to_the_new_lane_only_and_never_touch_data() -> void:
	var hashes: Dictionary = _data_hashes()
	assert_gt(hashes.size(), 5, "data/ files found")
	var shared: CoreData = Config.core_data()
	var shared_probabilities: String = JSON.stringify(shared.probabilities)
	assert_eq(session.start(Config.MODE_SANDBOX, &"beginner", 5), "")
	var tools: SandboxTools = session.sandbox
	assert_not_null(tools)
	assert_ne(tools.data, shared, "a copy, not the shared data")

	# Validated edits.
	assert_string_contains(tools.set_base_probability("J1", 2.0), "between 0 and 1")
	assert_string_contains(tools.set_base_probability("ZZ", 0.1), "unknown error code")
	assert_eq(tools.set_base_probability("J1", 0.5), "")
	assert_string_contains(tools.set_mode_multiplier(Config.MODE_SANDBOX, 2.0), "sum above 1")
	assert_almost_eq(tools.mode_multiplier(Config.MODE_SANDBOX), 1.0, 0.0, "a refused edit is rolled back")
	assert_eq(tools.set_mode_multiplier(Config.MODE_SANDBOX, 1.5), "")
	assert_string_contains(tools.set_mode_multiplier(&"moon", 1.0), "unknown game mode")
	assert_string_contains(tools.set_start_state(&"stopped_fault"), "operating state")
	assert_string_contains(tools.set_start_state(&"nowhere"), "operating state")
	assert_eq(tools.set_start_state(&"running"), "")
	assert_eq(JSON.stringify(shared.probabilities), shared_probabilities, "the shared data is untouched")
	assert_eq(lane.sim.faults.probability_of("J1"), 0.005, "the running lane is untouched until apply")

	# Apply: a new lane on a copy of the edits.
	assert_eq(tools.apply(5), "")
	assert_true(tools.applied)
	assert_true(session.sandbox_override_active())
	assert_ne(lane.data, shared)
	assert_ne(lane.data, tools.data, "the lane gets its own copy")
	assert_almost_eq(lane.sim.faults.probability_of("J1"), 0.75, 1e-9, "0.5 x 1.5")
	assert_almost_eq(Config.core_data().probabilities["base_probabilities"]["J1"], 0.005, 0.0)
	# Later edits do not reach the running lane.
	assert_eq(tools.set_base_probability("J1", 0.1), "")
	assert_almost_eq(lane.sim.faults.probability_of("J1"), 0.75, 1e-9)
	# A lane edited in the sandbox cannot be saved (load_save replays on the shared data).
	assert_string_contains(saves.save_slot(0), "sandbox")

	# A new lane without the override uses the shared data again.
	lane.start_lane(5, Config.MODE_SANDBOX)
	assert_false(tools.applied)
	assert_false(session.sandbox_override_active())
	assert_eq(lane.data, shared)
	assert_almost_eq(lane.sim.faults.probability_of("J1"), 0.005, 1e-12)
	assert_eq(_data_hashes(), hashes, "data/ files unchanged")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(saves.save_dir))


func test_faults_and_incidents_go_through_the_core() -> void:
	assert_eq(session.start(Config.MODE_SANDBOX, &"intermediate", 9), "")
	var tools: SandboxTools = session.sandbox
	assert_eq(tools.supported_codes(), FaultEffects.supported_codes())
	assert_eq(tools.cause_ids("J1"), PackedStringArray(["foreign_object", "ts1_adjust", "ts1_short"]))
	assert_eq(tools.variant_count("J1", "foreign_object"), 3)
	assert_string_contains(tools.force_fault("77"), "not supported")
	assert_string_contains(tools.force_fault("00"), "not supported")
	assert_string_contains(tools.force_fault("J1", "gremlins"), "no modelled cause")
	assert_string_contains(tools.force_fault("J1", "foreign_object", 3), "no variant 3")
	assert_string_contains(tools.force_fault("J1", "", 1), "pick a cause")
	assert_string_contains(tools.inject_incident("77"), "not supported")
	assert_eq(lane.sim.event_log.size(), 0, "nothing reached the core")

	# Inject an incident now: the core applies it, derives J1 and stops.
	assert_eq(tools.inject_incident("J1", "ts1_adjust", 0), "")
	assert_eq(lane.displayed_code(), "J1")
	assert_eq(lane.machine_state(), &"stopped_fault")
	assert_eq(tools.sensor_readings()["table.switch_ts1"], "closed", "inspect sensors")
	# A second J1 is not eligible while one is active: the core refuses it.
	assert_ne(tools.inject_incident("J1", "foreign_object", 0), "")

	# Forced: drawn on the next machine event of a fresh sandbox lane.
	assert_eq(tools.apply(9), "")
	assert_eq(tools.force_fault("J1", "foreign_object", 2), "")
	assert_eq(lane.machine_state(), &"running")
	EventBus.ball_detected.emit()
	assert_eq(lane.displayed_code(), "J1")
	assert_eq(lane.sim.diagnostics.actual_fault.cause_id, "foreign_object")
	assert_eq(lane.sim.diagnostics.actual_fault.variant_index, 2)


func test_copy_data_is_deep() -> void:
	var source: CoreData = Config.core_data()
	var copy: CoreData = SandboxTools.copy_data(source)
	assert_eq(JSON.stringify(copy.probabilities), JSON.stringify(source.probabilities))
	assert_eq(copy.code_order, source.code_order)
	assert_eq(copy.components.size(), source.components.size())
	(copy.probabilities["base_probabilities"] as Dictionary)["J1"] = 0.9
	(copy.error_codes["J1"] as Dictionary)["eligible_states"] = []
	assert_almost_eq(float(source.probabilities["base_probabilities"]["J1"]), 0.005, 0.0)
	assert_eq((source.error_codes["J1"] as Dictionary)["eligible_states"], ["running"])


func test_start_state_applies_to_the_new_lane() -> void:
	assert_eq(session.start(Config.MODE_SANDBOX, &"beginner", 3), "")
	var tools: SandboxTools = session.sandbox
	assert_true(tools.start_states().has(&"waiting_for_ball"))
	assert_eq(tools.set_start_state(&"waiting_for_ball"), "")
	assert_eq(lane.machine_state(), &"running")
	assert_eq(tools.apply(3), "")
	assert_eq(lane.machine_state(), &"waiting_for_ball")


## The sandbox lists every supported code with its causes and named variants (FaultEffects
## variant ids with their source tags), and forces or injects one by its id through the core.
func test_named_variants_of_every_supported_code() -> void:
	assert_eq(session.start(Config.MODE_SANDBOX, &"intermediate", 9), "")
	var tools: SandboxTools = session.sandbox
	lane.clock_running = false
	for code: String in FaultEffects.supported_codes():
		assert_true(tools.supported_codes().has(code), "%s in the force-fault list" % code)
		for cause_id: String in tools.cause_ids(code):
			var ids: PackedStringArray = tools.variant_ids(code, cause_id)
			assert_eq(ids.size(), tools.variant_count(code, cause_id), "%s/%s: one id per variant" % [code, cause_id])
			for index: int in ids.size():
				var label: String = tools.variant_label(code, cause_id, index)
				assert_string_contains(label, ids[index])
				assert_true(label.contains("(") and label.ends_with(")"), "the source tag is shown: %s" % label)
	assert_string_contains(tools.force_variant("EJ", "gremlins"), "no variant 'gremlins'")
	assert_eq(lane.pair.input_log.size(), 0, "nothing reached the core")
	assert_eq(tools.inject_variant("EJ", "pin_at_top_bracket"), "")
	lane.advance_clock(6.5)
	assert_eq(lane.displayed_code(), "EJ")
	assert_eq(lane.sim.diagnostics.actual_fault.cause_id, "pin_caught")
	assert_eq(lane.sim.diagnostics.actual_fault.variant_index, 0)
	assert_eq(tools.apply(9), "")
	assert_eq(tools.force_variant("BA", "pin_in_accelerator"), "")
	EventBus.ball_detected.emit()
	assert_eq(lane.physical_field(&"ball_accelerator.assembly", &"obstruction"), "pin")
	assert_false(lane.pair.link.blocked())
	assert_eq(lane.pair.displayed_codes(), PackedStringArray(["", ""]))
	lane.machine_input(1, &"motion_blocked", {"component_id": &"ball_accelerator.assembly",
			"blocker_id": &"", "ball_against_pin": true})
	lane.advance_clock(3.999)
	assert_eq(lane.pair.displayed_codes(), PackedStringArray(["", ""]))
	lane.advance_clock(0.001)
	assert_eq(lane.displayed_code(), "BA")
	assert_eq(lane.partner_displayed_code(), "BA", "both pinsetters of the pair stop")

func test_sandbox_detector_trials_have_a_real_stroke_and_no_scored_delivery() -> void:
	for code: String in ["50", "51", "59"]:
		assert_eq(session.start(Config.MODE_SANDBOX, &"beginner", 210), "")
		var tools: SandboxTools = session.sandbox
		var cause_id := tools.cause_ids(code)[0]
		var variant := tools.variant_ids(code, cause_id)[0]
		var result := tools.inject_variant(code, variant) if code != "51" else tools.force_variant(code, variant)
		assert_eq(result, "", code)
		assert_eq(lane.displayed_code(), "")
		lane._advance(40000)
		assert_eq(lane.displayed_code(), code)
		assert_eq(lane.sim.cycle.missed_pin, 10 if code == "50" else int(code) - 50)
		assert_eq(lane.deliveries.size(), 0)
		assert_ne(tools.inject_incident(code), "", "cannot start a second trial with an outstanding error")
		assert_eq(lane.displayed_code(), code)
