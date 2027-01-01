extends GutTest
## Exercise every code with each of its causes from the actual bowling center, with the
## panel controls and the scene's component registry. test_procedure_reach covers player
## reach, and test_ba_scene the balls and pins in the accelerator.
const MAIN := "res://scenes/bowling_center/main.tscn"
const TrainingCauses := preload("res://scripts/session/training_causes.gd")
const CauseRepair := preload("res://tests/game/cause_repair.gd")
const Circuit := LaneSimulation.ServiceCircuit
const Station := preload("res://scripts/interaction/field_station.gd")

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


## The causes a mechanic can choose for `code`. The real balls of BA belong to test_ba_scene.
func _causes(code: String) -> PackedStringArray:
	var all := TrainingCauses.ids(code)
	return all.slice(TrainingCauses.BA.size()) if code == "BA" else all


## Starts one cause as mechanic and waits for its code.
func _stop_on(code: String, cause: String, level: StringName = &"beginner") -> void:
	assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, level, 180, code, true, 1, false, cause), "", cause)
	await _run_to(code, cause)


## Moves the controller's timers on, and the machine until it stops on `code`.
func _run_to(code: String, label: String) -> void:
	if code in ["EL", "EJ"]:
		lane.pair.advance_time_ms(5000)
		lane.machine_input(2, &"elevator_pulsed")
		lane.pair.advance_time_ms(1000)
	elif ControllerMonitors.has_monitor(code):
		_wait_for_holder()
	assert_true(await wait_until(func() -> bool: return lane.displayed_code() == code, 20.0, label))
	await wait_physics_frames(1)


func test_both_start_keys_recheck_every_cause_without_a_repair() -> void:
	for code: String in GameSession.training_codes():
		for cause: String in _causes(code):
			var label := "%s %s" % [code, cause]
			await _stop_on(code, cause)
			for key: StringName in [OperatorControls.SET_PINS, OperatorControls.RESET]:
				assert_true(lane.can_request_restart(1), label)
				assert_eq(center.controls.operate(key), "", label)
				if ControllerMonitors.has_monitor(code):
					assert_eq(lane.machine_state(), &"running", label)
					assert_eq(lane.displayed_code(), "", label)
					assert_eq(lane.verification_status(), &"pending", label)
				await _run_to(code, label)
				assert_ne(lane.verification_status(), &"passed", label)
				assert_true(lane.is_case_open(), label)
			assert_true(lane.deliveries.is_empty(), label)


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


func test_component_service_and_restart_for_each_cause(level: Variant = use_parameters([&"expert", &"beginner", &"intermediate"])) -> void:
	assert_eq(GameSession.training_codes().size(), 47)
	for code: String in GameSession.training_codes():
		for cause: String in _causes(code):
			await _service(code, cause, level)


## The registered steps around the repair, such as taking the rear elevator guard off and refitting it.
func _take_steps(code: String, cause_id: String, interaction: String) -> void:
	for procedure: Dictionary in lane.procedures(code):
		if procedure["cause_id"] != cause_id:
			continue
		for step: Dictionary in procedure["steps"]:
			if step["interaction_type"] == interaction:
				var done := lane.interact(StringName(step["target_component_id"]), StringName(interaction))
				assert_true(done.validated, "%s %s %s" % [code, step["step_id"], done.reason])


func _service(code: String, cause: String, level: StringName) -> void:
	var strict := level == &"expert"
	var label := "%s %s" % [code, cause]
	var repair := CauseRepair.of(code, cause)
	var target: StringName = repair.target
	var action: StringName = repair.action
	await _stop_on(code, cause, level)
	if code == "J1" and action != &"replace":
		# Here the scene's own arm makes TS1. Give it the time it needs.
		assert_true(await wait_until(func() -> bool: return lane.reported_switch(&"table.switch_ts1") == "closed", 2.0, "TS1 made"))
	assert_eq(lane.deliveries.size(), 0, label)
	assert_true(ComponentRegistry.has_component(target), "%s %s" % [label, target])
	assert_true(lane.is_case_open(), label)
	_check_pin_light(1, false, label)
	if strict:
		if NexgenCycle.is_detector_test(code):
			# Entering diagnostics already moved STOP/RUN to STOP.
			assert_true(lane.machine(1).safety.stopped_for_service(), label)
		else:
			assert_false(lane.interact(target, action).allowed, label + " cannot repair before STOP")
		center.controls.set_stop_run(false)
		center.controls.set_partner_stop_run(false)
		assert_eq(center.controls.operate(OperatorControls.MAIN_POWER), "", label)
		assert_eq(center.controls.toggle_lockout(), "", label)
		assert_false(lane.nexgen_powered(), label)
	assert_eq(lane.machine(3).state(), &"running", "second pair unaffected")
	var evidence := lane.interact(target, repair.probe, repair.tool)
	assert_true(evidence.allowed, label + " " + evidence.reason)
	var cause_id: String = FaultEffects.find_variant(code, cause).cause_id
	assert_eq(lane.confirmed_root_cause().get("cause_id"), cause_id, label)
	_take_steps(code, cause_id, "remove")
	var repaired := lane.interact(target, action)
	assert_true(repaired.validated, label + " " + repaired.reason)
	_take_steps(code, cause_id, "reinstall")
	if code == "J1":
		# The spring-loaded TS1 arm must physically drop first.
		assert_true(await wait_until(func() -> bool: return lane.sensor_reading(&"table.switch_ts1") == "open", 2.0, "TS1 released"))
	if strict:
		assert_eq(center.controls.toggle_lockout(), "", label)
		assert_eq(center.controls.operate(OperatorControls.MAIN_POWER), "", label)
		assert_eq(center.controls.operate(OperatorControls.PHOTOSENSOR_RESTART), "", label)
		assert_eq(center.controls.operate(OperatorControls.SAFETY_RESTART), "", label)
		assert_eq(lane.displayed_code(), "PF", label)
		center.lane.pair_view.refresh()
		_check_pin_light(1, false, label + " repaired, awaiting restart")
		_check_pin_light(2, false, "PF")
		center.controls.set_stop_run(true)
		center.controls.set_partner_stop_run(true)
	else:
		assert_false(lane.is_isolated(), label)
		assert_true(lane.nexgen_powered(), label)
		assert_eq(lane.safety_skips() > 0, level == &"intermediate", label)
		if code == "BA":
			# This is the pair's overload reset after service.
			center.controls.set_stop_run(false)
			center.controls.set_partner_stop_run(false)
			lane.pair.advance_time_ms(5000)
			center.controls.set_stop_run(true)
			center.controls.set_partner_stop_run(true)
	await wait_physics_frames(2)
	_check_pin_light(1, false, label + " still waiting for a key")
	var partner_stopped: bool = strict or code == "BA"
	_check_pin_light(2, not partner_stopped, label + " partner light")
	var key := OperatorControls.RESET if level == &"intermediate" else OperatorControls.SET_PINS
	assert_eq(center.controls.operate(key), "", label)
	if partner_stopped:
		assert_eq(center.controls.operate(OperatorControls.PARTNER_RESET), "", label)
	await wait_physics_frames(1)
	assert_eq(lane.machine_state(), &"running", label)
	assert_eq(lane.partner_machine_state(), &"running", label)
	var falling := code == "75" and action == &"clear_obstruction"
	if falling:
		# The key came just two frames after removal. No successful
		# verification until the falling guard actually reaches G.
		assert_eq(lane.sensor_reading(NexgenCycle.G), "open", label)
		assert_eq(lane.verification_status(), &"pending", label)
	assert_true(await wait_until(func() -> bool: return lane.verification_status() == &"passed", 20.0, label))
	if falling:
		assert_eq(lane.sensor_reading(NexgenCycle.G), "closed", label + " guard reached G")
	assert_false(lane.is_case_open(), label)
	_check_pin_light(1, true, label)
	assert_eq(lane.deliveries.size(), 0, label)


## The bench (F, Field service) is the other way to the same repair: pull the plug, renew the lead
## or fit a new part, and plug it in again.
func test_field_service_also_repairs_every_broken_circuit() -> void:
	var hands := InteractionSystem.find(get_tree())
	var player := PlayerController.find(get_tree())
	var repaired := 0
	for code: String in GameSession.training_codes():
		for cause: String in _causes(code):
			var label := "%s %s" % [code, cause]
			var repair := CauseRepair.of(code, cause)
			var work := _bench_work(repair)
			if work.is_empty():
				continue
			await _stop_on(code, cause)
			var mount := lane.machine_view(1).part_id(work.id)
			assert_true(hands.select(mount), label)
			player.global_position += ComponentRegistry.world_aabb(mount).get_center() - player.eye.global_position + Vector3.BACK * 0.25
			var bench := Station.new(hands, mount)
			assert_ne(bench.apply(work.actions[0]), "", label + " needs STOP first")
			_hold(false, code == "BA")
			for action: String in work.actions:
				assert_eq(bench.apply(action), "", "%s %s" % [label, action])
			if code == "BA":
				# The overload cools down.
				lane.pair.advance_time_ms(5000)
			_hold(true, code == "BA")
			assert_eq(center.controls.operate(OperatorControls.RESET), "", label)
			if code == "BA":
				assert_eq(center.controls.operate(OperatorControls.PARTNER_RESET), "", label)
			if code == "EJ":
				# After work on the drive only a shovel that really passes EC counts.
				lane.advance_clock(3.0)
			assert_true(await wait_until(func() -> bool: return lane.verification_status() == &"passed", 20.0, label), label)
			assert_eq(lane.displayed_code(), "", label)
			repaired += 1
	assert_gt(repaired, 45, "switches, coils, motors and their leads")


## The accelerator serves both lanes, so its lead needs both at STOP.
func _hold(running: bool, both: bool) -> void:
	center.controls.set_stop_run(running)
	if both:
		center.controls.set_partner_stop_run(running)


## The part on the bench and the work there. {} when the repair needs no bench.
func _bench_work(repair: Dictionary) -> Dictionary:
	if repair.action == &"connect" and repair.target in Circuit.ids():
		return {"id": repair.target, "actions": ["connect"]}
	if repair.action != &"replace":
		return {}
	for id: StringName in Circuit.ids():
		if lane.machine(1).service.wire_id(id) == repair.target or (id == Circuit.AS_LEAD and id == repair.target):
			return {"id": id, "actions": ["unplug", "new_wire", "connect"]}
		if id == repair.target:
			return {"id": id, "actions": ["unplug", "remove", "replace", "connect"]}
	return {}
