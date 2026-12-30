extends GutTest
## The two red lamps on every masking unit: left for the first throw, both for the second, right
## alone for the mechanic, none when the lane is off. They follow the real machines, the real score
## sheet and the real power of each pair.

const FULL: int = PinsetterCycle.FULL_RACK
const TEN_PIN: int = 1 << 9
const FIRST := BallLights.Shown.FIRST_THROW
const SECOND := BallLights.Shown.SECOND_THROW
const MECHANIC := BallLights.Shown.MECHANIC
const OFF := BallLights.Shown.OFF

var hall: BowlingCenter
var lane: LaneController
var lights: BallLights
var _seed: int
var _mode: StringName
var _level: StringName


func before_each() -> void:
	_seed = Config.rng_seed
	_mode = Config.game_mode
	_level = Config.assistance_level
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	lane = hall.lane.controller
	lights = CenterBuilding.find(get_tree()).ball_lights


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.rng_seed = _seed
	Config.set_game_mode(_mode)
	Config.set_assistance_level(_level)


func _operate(number: int, part: StringName) -> void:
	assert_eq(hall.controls.operate(ComponentRegistry.mounted_id(part, number)), "")


## What each lane shows once the hall has drawn a few frames.
func _expect(wanted: Array[BallLights.Shown], when: String) -> void:
	await wait_process_frames(4)
	for number: int in range(1, 5):
		var what: BallLights.Shown = wanted[number - 1]
		assert_eq(BallLights.Shown.find_key(lights.shown(number)), BallLights.Shown.find_key(what), "lane %d %s, code '%s'" % [number, when, lane.displayed_code(number)])
		assert_eq(lights.left_lit(number), what in [FIRST, SECOND], "left lamp of lane %d %s" % [number, when])
		assert_eq(lights.right_lit(number), what in [SECOND, MECHANIC], "right lamp of lane %d %s" % [number, when])


## A machine that was stopped stands until somebody presses a key.
func _start_again(number: int) -> void:
	_operate(number, OperatorControls.RESET)
	assert_true(await wait_until(hall.lane.cycles[number - 1].is_ready, 40.0, "lane %d gets ready" % number))


func _bowled(deliveries: Array[Dictionary]) -> void:
	var save := lane.to_save()
	save.deliveries = deliveries
	assert_true(lane.load_save(save))


func _ball(before: int, after: int, foul: bool = false) -> Dictionary:
	return {"before": before, "after": after, "foul": foul}


func test_every_lane_opens_with_the_left_lamp_and_the_glass_follows() -> void:
	await _expect([FIRST, FIRST, FIRST, FIRST], "at the start")
	await wait_seconds(0.4)
	assert_eq(lights.find_children("*", "CollisionObject3D", true, false).size(), 0, "nothing to bump into")
	for number: int in range(1, 5):
		var left := lights.get_node("Left%02d" % number) as MeshInstance3D
		var right := lights.get_node("Right%02d" % number) as MeshInstance3D
		assert_eq(left.get_instance_shader_parameter(&"lit"), 1.0)
		assert_true(right.get_instance_shader_parameter(&"lit") in [null, 0.0])
		assert_lt(left.global_position.x, right.global_position.x, "left as the bowler sees it")


## The render budget skips small parts from afar. On Low it once took the lit glass and left the plate.
func test_the_bowler_sees_the_lamps_on_every_graphics_preset(preset: String = use_parameters(["low", "medium", "high", "ultra"])) -> void:
	assert_true(hall.graphics.apply_preset(preset))
	var eye: Vector3 = hall.get_viewport().get_camera_3d().global_position
	for lamp: Node in lights.get_children():
		var part := lamp as MeshInstance3D
		var reach: float = part.visibility_range_end
		assert_true(is_zero_approx(reach) or reach > part.global_position.distance_to(eye) + 2.0, "%s is drawn as far as %.1f m" % [part.name, reach])


func test_the_lamps_count_the_throws_of_the_score_sheet() -> void:
	var nine_strikes: Array[Dictionary] = []
	for frame: int in 9:
		nine_strikes.append(_ball(FULL, 0))
	var cases: Array[Array] = [
		["after a first ball", [_ball(FULL, TEN_PIN)], SECOND],
		["after a gutter ball", [_ball(FULL, FULL)], SECOND],
		["after a foul", [_ball(FULL, 0, true)], SECOND],
		["after a strike", [_ball(FULL, 0)], FIRST],
		["after a spare", [_ball(FULL, TEN_PIN), _ball(TEN_PIN, 0)], FIRST],
		["after an open frame", [_ball(FULL, TEN_PIN), _ball(TEN_PIN, TEN_PIN)], FIRST],
		["after a strike in the 10th frame", nine_strikes + [_ball(FULL, 0)], FIRST],
		["before the last ball", nine_strikes + [_ball(FULL, 0), _ball(FULL, TEN_PIN)], SECOND],
	]
	for case: Array in cases:
		var deliveries: Array[Dictionary] = []
		deliveries.assign(case[1])
		_bowled(deliveries)
		await _expect([case[2], FIRST, FIRST, FIRST], case[0])


func test_a_stopped_lane_belongs_to_the_mechanic_and_leaves_the_others_alone() -> void:
	_operate(2, OperatorControls.STOP_RUN)
	await _expect([FIRST, MECHANIC, FIRST, FIRST], "with lane 2 switched to STOP")
	_operate(2, OperatorControls.STOP_RUN)
	await _start_again(2)
	await _expect([FIRST, FIRST, FIRST, FIRST], "with lane 2 back at RUN")


func test_an_error_and_its_repair_keep_the_right_lamp_until_the_machine_runs() -> void:
	assert_eq(hall.lane.request_set(3), "")
	await wait_physics_frames(55)
	lane.machine_input(3, &"motion_blocked", {"component_id": NexgenCycle.station(9), "blocker_id": NexgenCycle.SURFACE})
	while lane.displayed_code(3).is_empty() and lane.machine_pair(3).clock_ms < ControllerMonitors.LOAD_MS:
		lane.machine_pair(3).advance_time_ms(5000)
		for number: int in [3, 4]:
			lane.machine_input(number, &"elevator_pulsed")
	assert_eq(lane.displayed_code(3), "09")
	await _expect([FIRST, FIRST, MECHANIC, FIRST], "with an error on lane 3")
	_operate(3, OperatorControls.STOP_RUN)
	_operate(3, OperatorControls.MAIN_POWER)
	await _expect([FIRST, FIRST, MECHANIC, OFF], "with the power cut for the repair")
	var main := ComponentRegistry.mounted_id(OperatorControls.MAIN_POWER, 3)
	assert_eq(hall.controls.toggle_lockout(main), "")
	await _expect([FIRST, FIRST, MECHANIC, OFF], "with the padlock on")
	var station := lane.machine_view(3).part_id(NexgenCycle.station(9))
	assert_true(lane.interact(station, &"inspect").allowed)
	assert_true(lane.interact(station, &"clear_obstruction").validated)
	await _expect([FIRST, FIRST, MECHANIC, OFF], "repaired, but not started again")
	assert_eq(hall.controls.toggle_lockout(main), "")
	for control: StringName in [OperatorControls.MAIN_POWER, OperatorControls.PHOTOSENSOR_RESTART, OperatorControls.SAFETY_RESTART, OperatorControls.STOP_RUN]:
		_operate(3, control)
	await _start_again(3)
	assert_eq(lane.displayed_code(3), "")
	await _expect([FIRST, FIRST, FIRST, MECHANIC], "running again, with PF still on lane 4")


func test_no_lamp_without_power_and_only_that_pair_goes_dark(first: int = use_parameters([1, 3])) -> void:
	var dark: Array[BallLights.Shown] = [OFF, OFF, FIRST, FIRST]
	var locked: Array[BallLights.Shown] = [MECHANIC, MECHANIC, FIRST, FIRST]
	if first == 3:
		dark = [FIRST, FIRST, OFF, OFF]
		locked = [FIRST, FIRST, MECHANIC, MECHANIC]
	_operate(first, OperatorControls.MAIN_POWER)
	await _expect(dark, "with the main switch off")
	var main := ComponentRegistry.mounted_id(OperatorControls.MAIN_POWER, first)
	assert_eq(hall.controls.toggle_lockout(main), "")
	await _expect(locked, "with a padlock on the main switch and no error")
	assert_eq(hall.controls.toggle_lockout(main), "")
	for control: StringName in [OperatorControls.MAIN_POWER, OperatorControls.PHOTOSENSOR_RESTART, OperatorControls.SAFETY_RESTART]:
		_operate(first, control)
	await _expect(locked, "with PF on the display after the restart")
	for number: int in [first, first + 1]:
		_operate(number, OperatorControls.STOP_RUN)
		_operate(number, OperatorControls.STOP_RUN)
	for number: int in [first, first + 1]:
		await _start_again(number)
	await _expect([FIRST, FIRST, FIRST, FIRST], "with PF cleared")


func test_the_lamps_sit_small_in_the_bottom_right_corner_of_the_panel() -> void:
	var building: CenterBuilding = CenterBuilding.find(get_tree())
	var panel: AABB = building.masking
	for number: int in range(1, 5):
		var housing: MeshInstance3D = lights.get_node("Housing%02d" % number)
		var plate: AABB = housing.global_transform * housing.get_aabb()
		var right: float = building.lane_center_x(number) + panel.end.x - plate.end.x
		var below: float = plate.position.y - panel.position.y
		assert_between(right, 0.03, 0.10, "lane %d, distance to the right edge" % number)
		assert_between(below, 0.055, 0.12, "lane %d, height above the lower edge, clear of the luminous strip" % number)
		assert_lt(plate.size.x, panel.size.x * 0.2, "lane %d, width" % number)
		assert_lt(plate.size.y, panel.size.y * 0.12, "lane %d, height" % number)


func test_lanes_without_a_bowler_show_what_their_machine_has_set() -> void:
	var stroke: PinsetterCycle = hall.lane.cycles[2]
	assert_true(await wait_until(func() -> bool: return stroke.is_ready() and stroke.deck.rack_ready(), 40.0))
	await _expect([FIRST, FIRST, FIRST, FIRST], "with a full rack on lane 3")
	# The cycles run without a ball: whether one comes back safely is the ball return's matter.
	stroke.view.manual_cycle = true
	stroke.run_cycle(stroke.deck.standing_mask(), true, true)
	assert_true(await wait_until(stroke.is_ready, 40.0))
	await _expect([FIRST, FIRST, SECOND, FIRST], "after a first ball on lane 3")
	assert_eq(hall.lane.request_set(3), "")
	assert_true(await wait_until(stroke.is_ready, 40.0))
	await _expect([FIRST, FIRST, FIRST, FIRST], "after a new rack on lane 3")


func test_the_sweep_is_smooth_and_clean_and_the_rest_keeps_its_wear() -> void:
	var clean: Material = CenterBuilding.Surfaces.sweep_paint()
	for number: int in range(1, 5):
		var painted: int = 0
		for part: StringName in [&"sweep.board", &"sweep.arms", &"sweep.wagon"]:
			for node: MeshInstance3D in ComponentRegistry.meshes_of(ComponentRegistry.mounted_id(part, number)):
				for surface: int in node.mesh.get_surface_count():
					var shown: Material = node.get_active_material(surface)
					assert_ne(shown.resource_name, "painted_steel", "%s of lane %d" % [node.name, number])
					painted += int(shown == clean)
		assert_gt(painted, 2, "clean paint on lane %d" % number)
	assert_ne(CenterBuilding.Surfaces.part("painted_steel"), clean)
