extends GutTest
## DemonstrationService (SPEC sections 13 and 14): a normal-operation demonstration animates a
## visual copy with its own drive and leaves the real machine untouched. The
## rig identifies the documented motions and the joints they operate.

var lane: BowlingLane = null
var holder: Node3D = null
var services: Dictionary = {}


func before_each() -> void:
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	lane = BowlingLane.new()
	add_child_autofree(lane)
	await wait_physics_frames(3)
	holder = Node3D.new()
	add_child_autofree(holder)
	services = InteractionServices.install(holder, lane)
	await wait_physics_frames(2)


func after_each() -> void:
	lane = null
	holder = null
	services = {}
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _service() -> DemonstrationService:
	return services["demonstration"]


func _transforms() -> Dictionary:
	var result: Dictionary = {}
	for node: Node in lane.view.glb_root.find_children("*", "Node3D", true, false):
		result[node] = (node as Node3D).global_transform
	return result


func test_demonstration_moves_a_copy_and_leaves_the_real_machine_untouched() -> void:
	var service: DemonstrationService = _service()
	watch_signals(service)
	assert_eq(DemonstrationService.find(get_tree()), service)
	# A jammed, stopped machine: the real shaft is held off horizontal (J1).
	assert_true(lane.controller.inject_incident("J1", "foreign_object", 0))
	# The healthy neighbour still powers the shared pulley (OSM 2-26).
	# Stop it and let the drum coast down before taking the baseline.
	assert_true(lane.controller.pair.link.energized())
	lane.controller.machine_input(2, &"stop_run_changed", {"run": false})
	assert_false(lane.controller.pair.link.energized())
	await wait_seconds(1.5)
	assert_true(await wait_until(func() -> bool: return lane.controller.pair.link.drum_rpm == 0.0, 3.5))
	var shaft: Node3D = ComponentRegistry.node_of(&"table.swing_shaft")
	var before: Dictionary = _transforms()
	var ts1: String = lane.controller.reported_switch(&"table.switch_ts1")
	EventBus.demonstration_requested.emit(&"table.swing_shaft")
	assert_true(service.is_active())
	assert_eq(service.component_id, &"table.swing_shaft")
	assert_eq(service.motions, PackedStringArray(["swing_and_return"]), "the jam clip is not normal operation")
	assert_signal_emitted(service, "demonstration_started")
	var params: Array = get_signal_parameters(service, "demonstration_started")
	var sources: Array = params[2]
	assert_gt(sources.size(), 0)
	assert_eq(str((sources[0] as Dictionary).get("doc_id")), "GS-TS-47-902739-000", "the clip's motion_source is cited")
	var copy: Node3D = service.copy_root()
	assert_not_null(copy)
	assert_eq(copy.find_children("*", "CollisionObject3D", true, false).size(), 0, "visual only")
	assert_false(copy.has_meta(ComponentRegistry.META_COMPONENT))
	assert_eq(ComponentRegistry.component_of(copy), &"", "the copy is never resolved as the real part")
	# The copy starts at the machine's home pose, not the jammed one.
	assert_true(copy.transform.is_equal_approx(lane.view.driver.rest_transform(shaft)))
	assert_false(shaft.transform.is_equal_approx(lane.view.driver.rest_transform(shaft)), "the real shaft is jammed")
	var home: Quaternion = copy.quaternion
	var turned: float = 0.0
	# Step just the independent preview between snapshots. The stopped
	# lane still has live springs and pins that can deflect its feelers.
	for i: int in 60:
		service._physics_process(1.0 / 120.0)
		turned = maxf(turned, copy.quaternion.angle_to(home))
	assert_gt(turned, deg_to_rad(20.0), "the roller turns the copied shaft")
	# The real machine did not move.
	var moved: PackedStringArray = PackedStringArray()
	for node: Variant in before:
		if not (node as Node3D).global_transform.is_equal_approx(before[node] as Transform3D):
			moved.append(String((node as Node3D).name))
	assert_eq(moved.size(), 0, "real nodes untouched %s" % moved)
	assert_eq(lane.controller.reported_switch(&"table.switch_ts1"), ts1)
	assert_eq(lane.controller.machine_state(), &"stopped_fault")
	# The copy sits beside the component.
	var real_box: AABB = ComponentRegistry.world_aabb(&"table.swing_shaft")
	assert_gt(real_box.get_center().distance_to(copy.global_position), real_box.size.x * 0.5)
	service.stop()
	assert_false(service.is_active())
	assert_signal_emitted(service, "demonstration_stopped")
	await wait_process_frames(2)
	assert_false(is_instance_valid(copy), "the copy is removed")


func test_assembly_demonstration_plays_its_documented_motions() -> void:
	var service: DemonstrationService = _service()
	assert_eq(service.demonstrate(&"sweep.assembly"), "")
	assert_true(service.motions.has("sweep_once"))
	assert_true(service.motions.has("lower_guard"))
	assert_false(service.motions.has("turn_by_hand"), "manual motions are not normal operation")
	await wait_process_frames(30)
	service.stop()


func test_components_without_a_documented_motion_are_refused() -> void:
	var service: DemonstrationService = _service()
	watch_signals(service)
	var arm: String = service.demonstrate(&"table.ts1_actuator_arm")
	assert_ne(arm, "", "the arm's only clip is the J1 jam")
	assert_string_contains(arm, "no documented")
	assert_ne(service.demonstrate(&"lane.foul_line"), "", "not a moving part")
	assert_ne(service.demonstrate(&"nexgen.diagnostic_display"), "")
	assert_ne(service.demonstrate(&"table.no_such_part"), "")
	assert_false(service.is_active())
	assert_signal_emit_count(service, "demonstration_refused", 4)


func test_preview_cannot_advance_on_render_frames_without_a_physics_step() -> void:
	var service := _service()
	assert_eq(service.demonstrate(&"table.swing_shaft"), "")
	var copy := service.copy_root()
	var home := copy.transform
	service.set_physics_process(false)
	await wait_process_frames(24)
	assert_true(copy.transform.is_equal_approx(home), "rendering cannot turn a stopped shaft")
	service._shaft.brake()
	service.set_physics_process(true)
	await wait_physics_frames(24)
	assert_true(copy.transform.is_equal_approx(home), "a braked shaft cannot turn on physics ticks")
	service._shaft.engage(false, service._period, 0.0)
	await wait_physics_frames(45)
	assert_gt(copy.quaternion.angle_to(home.basis.get_rotation_quaternion()), deg_to_rad(10.0))
	service.stop()


func test_guard_preview_falls_and_lifts_under_torque() -> void:
	var service := _service()
	assert_eq(service.demonstrate(&"sweep.assembly"), "")
	var guard := service.motions.find("lower_guard")
	assert_gte(guard, 0)
	service._verb_index = guard
	service._start_drive()
	var peak := 0.0
	var previous := 0.0
	for tick: int in 180:
		service._physics_process(1.0 / 120.0)
		var angle := service._guard.x
		assert_lt(absf(angle - previous), 0.06, "no jump at the return stop")
		previous = angle
		peak = maxf(peak, angle)
		if service._gap > 0.0:
			break
	assert_eq(peak, 1.0)
	assert_eq(previous, 0.0)
	service.stop()


func test_cushion_demo_absorbs_a_single_impulse_without_turning_the_drive() -> void:
	var service := _service()
	assert_eq(service.demonstrate(&"ball_return.ball_cushion"), "")
	var copy := service.copy_root()
	var home := copy.basis
	assert_false(service._shaft.running, "an impact can move the board with the motor off")
	var peak := 0.0
	for tick: int in 90:
		service._physics_process(1.0 / 120.0)
		peak = maxf(peak, copy.basis.y.angle_to(home.y))
	assert_gt(peak, deg_to_rad(0.5))
	assert_lte(peak, deg_to_rad(4.01))
	assert_true(copy.basis.is_equal_approx(home), "the damper settles the board back against its stop")
	service.stop()
