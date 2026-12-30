extends GutTest
## Test both the registered part under the ray and the visible state.
## No connector changes the fixed collision envelope of a machine.
const Circuit := LaneSimulation.ServiceCircuit
const MAIN := "res://scenes/bowling_center/main.tscn"

var center: BowlingCenter
var lane: LaneController
var hands: InteractionSystem


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	center = (load(MAIN) as PackedScene).instantiate()
	add_child_autofree(center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	assert_eq(center.session.start(Config.MODE_SANDBOX, &"beginner", 57), "")
	lane = center.lane.controller
	hands = InteractionSystem.find(get_tree())
	await wait_physics_frames(2)


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _apply(number: int, id: StringName, action: String) -> void:
	lane.machine_input(number, Circuit.EVENT, {"id":String(id), "action":action})
	assert_eq(lane.machine(number).last_event_error, "", "%d %s %s" % [number, id, action])


func _stop() -> void:
	for number: int in range(1,5):
		var control := lane.machine_view(number).part_id(OperatorControls.STOP_RUN)
		assert_eq(center.controls.operate(control), "")


func test_each_local_connector_and_only_one_panel_and_as_lead_per_pair() -> void:
	for number: int in range(1,5):
		var view := lane.machine_view(number)
		for id: StringName in Circuit.ids():
			var fitting := view.code_visuals.connector(id)
			if number % 2 == 0 and id in [Circuit.AS_LEAD, Circuit.P1, Circuit.P23]:
				assert_null(fitting)
				continue
			assert_not_null(fitting, "%s lane %d" % [id, number])
			if fitting == null:
				continue
			assert_true(fitting.socket.is_visible_in_tree())
			assert_true(fitting.plug.is_visible_in_tree())
			assert_eq(ComponentRegistry.component_of(fitting.plug), view.part_id(id))
			assert_eq(fitting.find_children("*","CollisionObject3D",true,false).size(), 0)


func test_as_remains_selectable_after_reconnection_and_on_saved_second_pair() -> void:
	_stop()
	var ladder := RearLadder.for_gap(get_tree(),3)
	assert_eq(ladder.place_at(Vector3(-0.7,ladder.base_y,-22.4),PI/2), "")
	await wait_physics_frames(2)
	var visuals := lane.machine_view(3).code_visuals
	var fitting := visuals.connector(Circuit.AS_LEAD)
	var plug := fitting.plug
	var mounted := plug.global_position
	var eye := Vector3(ladder.center_x(),ladder.base_y+PlayerController.CROUCH_EYE_HEIGHT,-20.82)
	assert_eq(hands.pick(eye, mounted-eye).get("component_id"), &"ball_accelerator.as_cable@3")
	_apply(3,Circuit.AS_LEAD,"unplug")
	assert_same(visuals.unplugged_plug(), plug)
	assert_not_null(plug.get_node_or_null("WorkHandle_connect"))
	assert_gt(mounted.distance_to(plug.global_position), 0.07)
	assert_null(lane.machine_view(1).code_visuals.unplugged_plug())
	var saved: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	_apply(3,Circuit.AS_LEAD,"connect")
	assert_null(visuals.unplugged_plug())
	assert_null(plug.get_node_or_null("WorkHandle_connect"))
	assert_same(fitting.plug, plug)
	assert_true(plug.is_visible_in_tree())
	assert_eq(plug.global_position,mounted)
	assert_eq(hands.pick(eye, mounted-eye).get("component_id"), &"ball_accelerator.as_cable@3")
	assert_true(lane.load_save(saved))
	assert_same(visuals.unplugged_plug(), plug)


func test_service_defects_are_independent_on_an_unplugged_switch() -> void:
	_stop()
	var id := NexgenCycle.G
	var part := lane.machine_view(4).code_visuals.connector(id)
	var original := part.plug.global_position
	var lead := part.lead.mesh
	var shell := part.plug.get_node("PlugShell") as MeshInstance3D
	var intact := shell.mesh
	_apply(4,id,"damage")
	_apply(4,id,"break_terminal")
	_apply(4,id,"unplug")
	assert_ne(part.lead.mesh, lead)
	assert_ne(shell.mesh, intact)
	assert_ne(part.plug.global_position,original)
	assert_true(part.damaged)
	_apply(4,id,"remove")
	assert_false(part.socket.is_visible_in_tree())
	assert_true(part.plug.is_visible_in_tree())
	_apply(4,id,"replace")
	assert_true(part.socket.is_visible_in_tree())
	assert_true(part.damaged)
	assert_ne(shell.mesh, intact)
	_apply(4,id,"new_wire")
	assert_false(part.damaged)
	assert_ne(shell.mesh, intact)
	_apply(4,id,"new_terminal")
	assert_same(shell.mesh, intact)
	_apply(4,id,"connect")
	assert_eq(part.plug.global_position,original)
	assert_same(part.lead.mesh,lead)


func test_p23_uses_even_circuit_on_shared_odd_mount() -> void:
	_stop()
	var view := lane.machine_view(3)
	var port := view.code_visuals.connector(Circuit.P23)
	var eye := Vector3(MachinePairAssembly.center(2)+0.66,1.15,-17.05)
	assert_eq(hands.pick(eye,port.plug.global_position-eye).get("component_id"), &"nexgen.connector_p23@3")
	_apply(4,Circuit.P23,"unplug")
	assert_true(port.detached)
	assert_false(view.code_visuals.connector(Circuit.P1).detached)
	assert_false(lane.machine_view(1).code_visuals.connector(Circuit.P23).detached)
	assert_eq(hands.pick(eye,port.plug.global_position-eye).get("component_id"), &"nexgen.connector_p23@3")
	_apply(4,Circuit.P23,"connect")
	assert_false(port.detached)


func test_broken_and_removed_belts_and_brake_caps_follow_hardware() -> void:
	var view := lane.machine_view(4)
	var state := view.driver.sweep_condition
	var belt := view._rig_node(&"sweep.drive_belt")
	var cap := view._rig_node(&"sweep.motor_brake")
	assert_eq(state.workshop("break_belt"), "")
	assert_eq(state.workshop("remove_brake"), "")
	await wait_process_frames(2)
	assert_false(belt.visible)
	assert_false(cap.visible)
	var remnant := belt.get_parent().get_node("OpenBelt") as MeshInstance3D
	assert_true(remnant.is_visible_in_tree())
	assert_eq(state.workshop("remove_belt"), "")
	await wait_process_frames(2)
	assert_false(remnant.is_visible_in_tree())
	assert_eq(state.workshop("new_belt"), "")
	assert_eq(state.workshop("fit_brake"), "")
	await wait_process_frames(2)
	assert_true(belt.is_visible_in_tree())
	assert_true(cap.is_visible_in_tree())


func test_all_eighty_holder_plugs_can_be_picked_clear_of_the_rack() -> void:
	_stop()
	await wait_physics_frames(2)
	# Inspect the service side of each holder from an oblique angle.
	# These are line-of-sight checks. Normal interactions also require reach.
	for number: int in range(1, 5):
		var rig := lane.machine_view(number)
		for id: StringName in Circuit.HOLDER_SWITCHES + Circuit.HOLDER_COILS:
			var fitting := rig.code_visuals.connector(id)
			var target := fitting.plug.global_position
			var offset := fitting.plug.global_basis.orthonormalized() * Vector3(0.025, -0.048, 0.095)
			var hit := hands.pick(target + offset, -offset)
			assert_eq(hit.get("component_id"), rig.part_id(id), "%02d %s" % [number, id])
