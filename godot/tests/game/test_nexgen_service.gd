extends GutTest
## Exercise every code from the actual bowling center with the panel controls
## and scene's component registry. test_procedure_reach covers player reach.
const MAIN := "res://scenes/bowling_center/main.tscn"
const LEGACY_CASES := {
	"J1": ["foreign_object", "table.swing_shaft", "clear_obstruction"],
	"J2": ["wedged_object", "table.assembly", "clear_obstruction"],
	"EJ": ["transport_bind", "distributor.transport_drive", "adjust"],
	"EL": ["shark_jam", "shark.pin_guide", "clear_obstruction"],
	"BA": ["as_cable", "ball_accelerator.as_cable", "connect"],
}

var center: BowlingCenter
var lane: LaneController


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	lane = center.lane.controller
	lane.clock_running = false


func after_each() -> void:
	center = null
	lane = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)


## Accelerate only the controller's wait. Supply EC pulses from both lanes
## every five seconds, just as a moving drive trips its sensor.
func _wait_for_holder() -> void:
	for step: int in 8:
		lane.pair.advance_time_ms(5000)
		for number: int in [1, 2]:
			lane.machine_input(number, &"elevator_pulsed")


func _check_pin_light(number: int, lit: bool, label: String = "") -> void:
	var building := CenterBuilding.find(get_tree())
	var lamp := building.pin_lights[number - 1]
	var strip := building.pin_strips[number - 1].get_active_material(0) as StandardMaterial3D
	assert_eq(lamp.is_visible_in_tree(), lit, "%s deck %02d" % [label, number])
	assert_eq(strip.emission_enabled, lit, "%s strip %02d" % [label, number])
	var lights: Vector4 = building._finishes.maple.get_shader_parameter("pin_lights")
	assert_eq(lights[number - 1], 1.0 if lit else 0.0, "%s maple %02d" % [label, number])
	var pin := center.lane.views[number - 1].deck.pins[0]
	var surfaces := 0
	for mesh: MeshInstance3D in pin.find_children("*", "MeshInstance3D", true, false):
		for slot: int in mesh.mesh.get_surface_count():
			var finish := mesh.get_active_material(slot) as ShaderMaterial
			assert_not_null(finish, "%s pin %02d" % [label, number])
			if finish != null:
				assert_eq(finish.get_shader_parameter("pin_lights"), lights)
				surfaces += 1
	assert_eq(surfaces, 2, "White body and red stripes both follow the deck light")


func test_both_start_keys_recheck_every_training_code_without_a_repair() -> void:
	for code: String in GameSession.training_codes():
		if LEGACY_CASES.has(code):
			assert_eq(center.session.start(Config.MODE_SANDBOX, &"beginner", 180), "")
			assert_eq(center.session.sandbox.inject_incident(code, LEGACY_CASES[code][0], 0), "", code)
		else:
			assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 180, code), "", code)
			if not ControllerMonitors.has_monitor(code):
				lane.machine_input(1, &"ball_detected")
		if code == "J1":
			assert_true(await wait_until(func() -> bool: return lane.reported_switch(&"table.switch_ts1") == "closed", 2.0))
		for key: StringName in [OperatorControls.SET_PINS, OperatorControls.RESET]:
			if code in ["EL", "EJ"]:
				lane.pair.advance_time_ms(5000)
				lane.machine_input(2, &"elevator_pulsed")
				lane.pair.advance_time_ms(1000)
			elif ControllerMonitors.has_monitor(code):
				_wait_for_holder()
			assert_eq(lane.displayed_code(), code, code)
			assert_true(lane.can_request_restart(1), code)
			assert_eq(center.controls.operate(key), "", "%s %s" % [code, key])
			if ControllerMonitors.has_monitor(code):
				assert_eq(lane.machine_state(), &"running", code)
				assert_eq(lane.displayed_code(), "", code)
				assert_eq(lane.verification_status(), &"pending", code)
			else:
				assert_eq(lane.displayed_code(), code, code)
				assert_eq(lane.verification_status(), &"failed", code)
				assert_true(lane.is_case_open(), code)
		assert_true(lane.deliveries.is_empty(), code)


func test_pin_light_tracks_ej_during_a_retry_and_another_stop() -> void:
	assert_true(lane.second_pair.inject_incident(1, "EJ", "transport_bind", 0))
	lane.advance_clock(5.1)
	await wait_physics_frames(2)
	assert_eq(lane.displayed_code(4), "")
	_check_pin_light(4, true)
	lane.advance_clock(1.0)
	await wait_physics_frames(2)
	assert_eq(lane.displayed_code(4), "EJ")
	_check_pin_light(4, false)
	for number: int in [1, 2, 3]:
		_check_pin_light(number, true)
	assert_eq(center.controls.operate(ComponentRegistry.mounted_id(OperatorControls.RESET, 4)), "")
	await wait_physics_frames(2)
	assert_eq(lane.displayed_code(4), "")
	_check_pin_light(4, true, "RESET starts a fresh EC check")
	lane.advance_clock(6.0)
	await wait_physics_frames(2)
	assert_eq(lane.displayed_code(4), "EJ")
	_check_pin_light(4, false)


func test_component_service_and_restart_for_each_code(level: Variant = use_parameters([&"expert", &"beginner", &"intermediate"])) -> void:
	var strict: bool = level == &"expert"
	assert_eq(GameSession.training_codes().size(), 47)
	for code: String in GameSession.training_codes():
		var target: StringName
		var action: StringName
		if LEGACY_CASES.has(code):
			var sample: Array = LEGACY_CASES[code]
			assert_eq(center.session.start(Config.MODE_SANDBOX, level, 180), "", code)
			assert_eq(center.session.sandbox.inject_incident(code, sample[0], 0), "", code)
			target = StringName(sample[1])
			action = StringName(sample[2])
			if code in ["EJ", "EL"]:
				lane.pair.advance_time_ms(5000)
				lane.machine_input(2, &"elevator_pulsed")
				lane.pair.advance_time_ms(1000)
		else:
			assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, level, 180, code), "", code)
			if NexgenCycle.is_load(code) or NexgenCycle.is_detector_test(code):
				_wait_for_holder()
			else:
				lane.machine_input(1, &"ball_detected")
			var step: Dictionary = lane.procedures(code)[0]["steps"][0]
			target = StringName(step["target_component_id"])
			action = StringName(step["interaction_type"])
		await wait_physics_frames(1)
		if code == "J1":
			assert_true(await wait_until(func() -> bool: return lane.reported_switch(&"table.switch_ts1") == "closed", 2.0, "TS1 made"))
		assert_eq(lane.displayed_code(), code, code)
		assert_eq(lane.deliveries.size(), 0, code)
		assert_true(ComponentRegistry.has_component(target), "%s %s" % [code, target])
		assert_true(lane.is_case_open(), code)
		_check_pin_light(1, false, code)
		if strict:
			if NexgenCycle.is_detector_test(code):
				# Entering diagnostics already moved STOP/RUN to STOP.
				assert_true(lane.machine(1).safety.stopped_for_service(), code)
			elif not LEGACY_CASES.has(code):
				assert_false(lane.interact(target, action).allowed, code + " cannot repair before STOP")
			center.controls.set_stop_run(false)
			center.controls.set_partner_stop_run(false)
			assert_eq(center.controls.operate(OperatorControls.MAIN_POWER), "", code)
			assert_eq(center.controls.toggle_lockout(), "", code)
			assert_false(lane.nexgen_powered(), code)
		assert_eq(lane.machine(3).state(), &"running", "second pair unaffected")
		var electrical := action == &"replace"
		var evidence := lane.interact(target, &"measure" if electrical else &"inspect", &"ohmmeter" if electrical else &"")
		assert_true(evidence.allowed, code + " " + evidence.reason)
		assert_false(lane.confirmed_root_cause().is_empty(), code)
		var repaired := lane.interact(target, action)
		assert_true(repaired.validated, code + " " + repaired.reason)
		if code == "J1":
			# The spring-loaded TS1 arm must physically drop first.
			assert_true(await wait_until(func() -> bool: return lane.sensor_reading(&"table.switch_ts1") == "open", 2.0, "TS1 released"))
		if strict:
			assert_eq(center.controls.toggle_lockout(), "", code)
			assert_eq(center.controls.operate(OperatorControls.MAIN_POWER), "", code)
			assert_eq(center.controls.operate(OperatorControls.PHOTOSENSOR_RESTART), "", code)
			assert_eq(center.controls.operate(OperatorControls.SAFETY_RESTART), "", code)
			assert_eq(lane.displayed_code(), "PF", code)
			center.lane.pair_view.refresh()
			_check_pin_light(1, false, code + " repaired, awaiting restart")
			_check_pin_light(2, false, "PF")
			center.controls.set_stop_run(true)
			center.controls.set_partner_stop_run(true)
		else:
			assert_false(lane.is_isolated(), code)
			assert_true(lane.nexgen_powered(), code)
			assert_eq(lane.safety_skips() > 0, level == &"intermediate", code)
			if code == "BA":
				# This is the pair's overload reset after service.
				center.controls.set_stop_run(false)
				center.controls.set_partner_stop_run(false)
				lane.pair.advance_time_ms(5000)
				center.controls.set_stop_run(true)
				center.controls.set_partner_stop_run(true)
		await wait_physics_frames(2)
		_check_pin_light(1, false, code + " still waiting for a key")
		var partner_stopped: bool = strict or code == "BA"
		_check_pin_light(2, not partner_stopped, code + " partner light")
		var key := OperatorControls.RESET if level == &"intermediate" else OperatorControls.SET_PINS
		assert_eq(center.controls.operate(key), "", code)
		if partner_stopped:
			assert_eq(center.controls.operate(OperatorControls.PARTNER_RESET), "", code)
		await wait_physics_frames(1)
		assert_eq(lane.machine_state(), &"running", code)
		assert_eq(lane.partner_machine_state(), &"running", code)
		if code == "75":
			# The key came just two frames after removal. No successful
			# verification until the falling guard actually reaches G.
			assert_eq(lane.sensor_reading(NexgenCycle.G), "open")
			assert_eq(lane.verification_status(), &"pending")
			assert_true(await wait_until(func() -> bool: return lane.sensor_reading(NexgenCycle.G) == "closed", 0.5, "guard reached G"))
			await wait_physics_frames(2)
		assert_eq(lane.verification_status(), &"passed", code)
		assert_false(lane.is_case_open(), code)
		_check_pin_light(1, true, code)
		assert_eq(lane.deliveries.size(), 0, code)
