extends GutTest
## J1 is "supported" (FaultEffects.supported_codes()): on the real main scene, every J1 cause other
## than the foreign object (test_main_integration covers that one) goes generate -> diagnose ->
## repair -> verify -> resume through the scene's TS1 arm and sensor and the InteractionSystem,
## with the backend OFF (a dead port: Godot's offline assistant) and ON (the backend that
## godot/tests/run_tests.sh starts). The repair is the documented step of data/repair_procedures
## for the cause, picked by the component the drawn variant changed (FaultEffects); the observation
## that reveals the cause is the one CoreTestSupport.J1_CASES uses in the core tests (inspect the
## mechanism; measure the switch or its wiring with the ohmmeter, GS-TS p.6-7).

const MAIN: String = "res://scenes/bowling_center/main.tscn"
const DEAD_URL: String = "http://127.0.0.1:1"
const TEST_BACKEND_ENV: String = "BOWLINGSIM_TEST_BACKEND_URL"
const MAX_S: float = 40.0
const TS1: StringName = &"table.switch_ts1"

var center: BowlingCenter = null
var recorded: int = 0
var ready_count: int = 0
var answers: Array[Dictionary] = []


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	recorded = 0
	ready_count = 0
	answers = []
	EventBus.delivery_recorded.connect(_on_delivery)
	EventBus.ready_to_bowl.connect(_on_ready)
	EventBus.assistant_answered.connect(_on_answer)
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	TestPhysicsWorld.mount(self, center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()


func after_each() -> void:
	EventBus.delivery_recorded.disconnect(_on_delivery)
	EventBus.ready_to_bowl.disconnect(_on_ready)
	EventBus.assistant_answered.disconnect(_on_answer)
	center = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _on_delivery(_f: int, _b: int, _p: int, _foul: bool, _m: int, _g: bool) -> void:
	recorded += 1


func _on_ready() -> void:
	ready_count += 1


func _on_answer(answer: Dictionary) -> void:
	answers.append(answer)


func test_ts1_adjust_backend_off() -> void:
	await _run_case("ts1_adjust", 0, false)


func test_ts1_adjust_backend_on() -> void:
	if await _backend_on():
		await _run_case("ts1_adjust", 0, true)


func test_ts1_short_switch_backend_off() -> void:
	await _run_case("ts1_short", 0, false)


func test_ts1_short_switch_backend_on() -> void:
	if await _backend_on():
		await _run_case("ts1_short", 0, true)


func test_ts1_short_wiring_backend_off() -> void:
	await _run_case("ts1_short", 1, false)


func test_ts1_short_wiring_backend_on() -> void:
	if await _backend_on():
		await _run_case("ts1_short", 1, true)


## Every J1 cause and variant the core models is covered here or by test_main_integration.
func test_every_j1_cause_is_covered() -> void:
	var covered: Array = [["foreign_object", 0], ["ts1_adjust", 0], ["ts1_short", 0], ["ts1_short", 1]]
	var modelled: Array = []
	for cause_id: String in FaultEffects.cause_ids("J1"):
		for variant: int in FaultEffects.variants("J1", cause_id).size():
			if cause_id != "foreign_object" or variant == 0:
				modelled.append([cause_id, variant])
	assert_eq(modelled, covered, "the scene tests cover every J1 cause (foreign_object's variants differ only in the object)")


func _backend_on() -> bool:
	var url: String = OS.get_environment(TEST_BACKEND_ENV)
	if url.is_empty():
		pending("%s is not set (BOWLINGSIM_NO_BACKEND=1): the backend-on run was not made" % TEST_BACKEND_ENV)
		return false
	center.assistant.backend_url_override = url
	await wait_physics_frames(1)
	return true


## The documented repair step for the drawn cause and variant: the step of the cause's procedure
## whose target is the component the variant changed. {} when the data has none.
func _documented_step(cause_id: String, variant: int) -> Dictionary:
	var effects: Array = FaultEffects.variants("J1", cause_id)[variant]
	var faulted: String = str((effects[0] as Dictionary)["component_id"])
	for procedure: Variant in center.lane.controller.procedures("J1"):
		var entry: Dictionary = procedure
		if str(entry.get("cause_id", "")) != cause_id:
			continue
		for step: Variant in entry.get("steps", []):
			if str((step as Dictionary).get("target_component_id", "")) == faulted:
				var found: Dictionary = (step as Dictionary).duplicate(true)
				found["procedure_id"] = entry["procedure_id"]
				return found
	return {}


func _run_case(cause_id: String, variant: int, backend_on: bool) -> void:
	if not backend_on:
		center.assistant.backend_url_override = DEAD_URL
	var label: String = "%s/%d backend %s" % [cause_id, variant, "on" if backend_on else "off"]
	var lane: LaneController = center.lane.controller
	var view: PinsetterView = center.lane.view
	var interaction: InteractionSystem = center.services["interaction"] as InteractionSystem
	var player: PlayerController = center.services["player"] as PlayerController
	var highlight: HighlightService = center.services["highlight"] as HighlightService
	var step: Dictionary = _documented_step(cause_id, variant)
	assert_false(step.is_empty(), "%s: a documented repair step in data/repair_procedures" % label)
	if step.is_empty():
		return
	var target: StringName = StringName(str(step["target_component_id"]))
	var repair_tool: StringName = StringName(str(step["tool"])) if step["tool"] != null else InteractionSystem.NO_TOOL
	var mechanical: bool = cause_id == "ts1_adjust"

	# Aim at the left corner, away from the ball door. A loose pin
	# following the first ball into the accelerator can trip BA during
	# the TS1 repair, depending on how long the assistant takes.
	center.lane.bowler.set_aim(-1.4)
	assert_true(center.lane.bowler.throw_ball(0.7), label)
	assert_true(await wait_until(func() -> bool: return recorded == 1, MAX_S, "first delivery"), "first delivery")
	assert_true(await wait_until(func() -> bool: return ready_count >= 1 and center.lane.ball_return.on_rack, MAX_S, "cycle"), "cycle")
	assert_true(lane.force_fault("J1", cause_id, variant), label)
	# Repeat that line for the interrupted ball, then test the centre
	# of the next rack after the restart.
	assert_true(center.lane.bowler.throw_ball(0.6), label)
	assert_true(await wait_until(func() -> bool: return lane.machine_state() == &"stopped_fault", MAX_S, "stopped"), "stopped")
	assert_eq(lane.machine_state(), &"stopped_fault", label)
	assert_eq(lane.displayed_code(), "J1", label)
	_check_answer(await _ask("What does J1 mean?"), backend_on, label)
	await wait_seconds(1.0)
	assert_eq(lane.sensor_reading(TS1), "closed", "%s: the CPU reads TS1 made" % label)
	assert_false(view.jammed, "%s: nothing is stuck in the table" % label)
	if mechanical:
		# p.6-12 J1 item 2: the arm sits high and makes the switch; the scene reports it.
		assert_true(view.ts1_misadjusted, "%s: the arm is shown out of adjustment" % label)
		assert_true(view.ts1.is_made(), "%s: the arm's lift makes TS1" % label)
		assert_eq(lane.reported_switch(TS1), "closed", "%s: the scene reports TS1 closed" % label)
	else:
		# p.6-12 J1 item 3: a short reads made with the arm at rest (Ts1JamSensor never reports one).
		assert_false(view.ts1_misadjusted, label)
		assert_false(view.ts1.is_made(), "%s: the arm is at rest" % label)
		assert_ne(lane.reported_switch(TS1), "closed", "%s: the arm never reported TS1 closed" % label)

	# The mechanic: RESET and a restart change nothing mechanical or electrical.
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "", label)
	assert_true(_perform(interaction, OperatorControls.RESET, &"operate_control").allowed, label)
	_restart_attempt(interaction)
	assert_ne(lane.machine_state(), &"running", "%s: no restart with the fault there" % label)
	assert_eq(lane.displayed_code(), "J1", "%s: the code is back" % label)
	assert_ne(lane.verification_status(), &"passed", "%s: RESET is not a repair" % label)
	await wait_physics_frames(10)
	assert_eq(lane.sensor_reading(TS1), "closed", "%s: TS1 still made after RESET" % label)
	assert_eq(view.ts1_misadjusted, mechanical, "%s: the arm is unchanged after RESET" % label)

	# Isolate at the rear, diagnose: inspect the mechanism, or measure with the ohmmeter from the
	# workbench (picked up with the interaction ray).
	var previous_level := center.session.level
	assert_eq(center.session.set_level(&"expert"), "")
	assert_false(_perform(interaction, target, StringName(str(step["interaction_type"]))).allowed, "%s: refused before isolation" % label)
	assert_true(_perform(interaction, OperatorControls.MECHANIC_STOP, &"operate_control").allowed, label)
	assert_true(lane.is_isolated(), label)
	assert_eq(center.session.set_level(previous_level), "")
	if mechanical:
		assert_true(_perform(interaction, target, &"inspect").allowed, label)
	else:
		var bench: Vector3 = ServiceAisle.prop_aabb(&"tool_multimeter").get_center()
		interaction.activate(interaction.pick(bench + Vector3.UP * 0.5, Vector3.DOWN))
		assert_eq(interaction.current_tool, &"ohmmeter", "%s: the ohmmeter from the bench" % label)
		var measured: InteractionResult = _perform(interaction, target, &"measure")
		assert_true(measured.allowed, "%s: %s" % [label, measured.reason])
	assert_eq(lane.confirmed_root_cause(), {"code": "J1", "cause_id": cause_id}, "%s: the engine confirms the cause" % label)
	assert_true(_shows_red(highlight, lane), "%s: the confirmed cause is red" % label)
	var second: Dictionary = await _ask("How do I fix it?")
	_check_answer(second, backend_on, label)
	for command: Variant in second.get("commands", []):
		assert_ne(str((command as Dictionary).get("role", "")), "confirmed", "%s: the assistant never paints red" % label)

	# The documented repair (data/repair_procedures/J1.json) through the interaction system.
	assert_true(interaction.set_tool(repair_tool), label)
	var fixed: InteractionResult = _perform(interaction, target, StringName(str(step["interaction_type"])))
	assert_true(fixed.allowed and fixed.validated, "%s: %s" % [label, fixed.reason])
	assert_eq(lane.completed_steps(), [{"procedure_id": str(step["procedure_id"]), "step_id": str(step["step_id"])}], label)
	await wait_physics_frames(10)
	assert_eq(lane.sensor_reading(TS1), "open", "%s: TS1 reads open after the repair" % label)
	assert_false(view.ts1_misadjusted, "%s: the arm is back at its adjusted position" % label)
	assert_false(view.ts1.is_made(), "%s: the arm no longer makes TS1" % label)
	assert_ne(lane.reported_switch(TS1), "closed", "%s: the scene reports TS1 open" % label)

	# Verify on the restart, then resume: the paused cycle finishes and the next ball scores.
	assert_true(_perform(interaction, OperatorControls.RESET, &"operate_control").allowed, label)
	assert_ne(lane.verification_status(), &"passed", "%s: RESET is not a repair" % label)
	assert_true(_perform(interaction, OperatorControls.MECHANIC_STOP, &"operate_control").allowed, label)
	_restart_attempt(interaction)
	assert_eq(lane.machine_state(), &"running", label)
	assert_eq(lane.verification_status(), &"passed", label)
	assert_eq(lane.displayed_code(), "", label)
	_check_answer(await _ask("Is it fixed?"), backend_on, label)
	assert_eq(player.set_role(PlayerController.ROLE_BOWLER), "", label)
	assert_true(await wait_until(func() -> bool: return not center.lane.cycle.running and center.lane.ball_return.on_rack, MAX_S, "resume"), "resume")
	assert_true(center.lane.cycle.is_ready(), "%s: the cycle finished" % label)
	center.lane.bowler.set_aim(0.0)
	assert_true(center.lane.bowler.throw_ball(0.8), label)
	assert_true(await wait_until(func() -> bool: return recorded == 3, MAX_S, "third delivery"), "third delivery")
	assert_eq(recorded, 3, "%s: the next ball scores" % label)
	assert_eq(lane.last_delivery_error, "", label)
	assert_eq(lane.machine_state(), &"running", "%s: no J1 again" % label)
	assert_eq(lane.displayed_code(), "", label)


func _ask(question: String) -> Dictionary:
	var before: int = answers.size()
	center.assistant.ask(question)
	assert_true(await wait_until(func() -> bool: return answers.size() > before, 20.0, "assistant answer"), "assistant answer")
	assert_gt(answers.size(), before, "the assistant answered: %s" % question)
	return answers[answers.size() - 1] if answers.size() > before else {}


func _check_answer(answer: Dictionary, backend_on: bool, label: String) -> void:
	assert_false(str(answer.get("message", "")).is_empty(), "%s: a message" % label)
	assert_has(answer, "offline", "%s: the answer says whether it is offline" % label)
	assert_eq(bool(answer.get("offline")), not backend_on, "%s: offline flag" % label)
	var provider: String = str(answer.get("provider", ""))
	if backend_on:
		assert_eq(provider, "offline_fallback", "%s: the backend's provider answered" % label)
	else:
		assert_eq(provider, OfflineAssistant.PROVIDER, "%s: Godot's offline assistant answered" % label)


## STOP/RUN to RUN through the switch in the world (to STOP first when it is already at RUN).
func _restart_attempt(interaction: InteractionSystem) -> void:
	if center.controls.stop_run_at_run():
		assert_true(_perform(interaction, OperatorControls.STOP_RUN, &"operate_control").allowed)
	assert_false(center.controls.stop_run_at_run())
	assert_true(_perform(interaction, OperatorControls.STOP_RUN, &"operate_control").allowed)
	assert_true(center.controls.stop_run_at_run())
	_perform(interaction, OperatorControls.SET_PINS, &"operate_control")


func _perform(interaction: InteractionSystem, id: StringName, kind: StringName) -> InteractionResult:
	assert_true(interaction.select(id), "selected %s" % id)
	return interaction.perform(kind)


func _shows_red(highlight: HighlightService, lane: LaneController) -> bool:
	for id: String in lane.confirmed_component_ids():
		if highlight.role_of(StringName(id)) == HighlightService.ROLE_CONFIRMED:
			return true
	return false
