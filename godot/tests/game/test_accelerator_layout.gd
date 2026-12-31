extends GutTest
## Inspect the four imported machines and query live physics. Pair 01/02 is simulated,
## as is pair 03/04, which has independent power and drive state.

const MAIN: String = "res://scenes/bowling_center/main.tscn"
const Layout := preload("res://scripts/bowling/distributor_layout.gd")
const PAIR_PARTS: Array[String] = [
	"ball_accelerator_assembly", "ball_accelerator_box", "ball_accelerator_motor",
	"ball_accelerator_flat_belt", "ball_accelerator_as_cable", "wiring_ball_lift_cable",
	"ball_return_transition_track",
]
const LANE_PARTS: Array[String] = [
	"ball_return_assembly", "ball_return_ball_door", "wiring_ball_door_cable",
	"ball_return_ball_cushion", "ball_return_transport_band",
]

var center: BowlingCenter


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)


func after_each() -> void:
	center = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func test_each_pair_has_one_accelerator_and_both_pits() -> void:
	var building: CenterBuilding = CenterBuilding.find(get_tree())
	var machines: Array[Node3D] = [center.lane.view.glb_root]
	machines.append_array(building.neighbours)
	assert_eq(machines.size(), 4)
	for i: int in machines.size():
		var machine: Node3D = machines[i]
		var expected: int = 1 if i in [0, 2] else 0
		for part: String in PAIR_PARTS:
			assert_eq(machine.find_children(part, "", true, false).size(), expected, "lane %d %s" % [i + 1, part])
		for part: String in LANE_PARTS:
			assert_eq(machine.find_children(part, "", true, false).size(), 1, "lane %d retains %s" % [i + 1, part])
	var active: Node3D = ComponentRegistry.node_of(&"ball_accelerator.assembly")
	assert_true(machines[0].is_ancestor_of(active))
	assert_not_null(building.partner_node(&"nexgen.stop_run_switch"))
	assert_eq(center.find_children("AcceleratorJam", "", true, false).size(), 1, "one simulation for the live pair")


## Verify actual mesh faces and ray hits independently of the walking surface.
## A narrower plate alone must never make the spacing test pass.
func test_paired_frame_faces_close_without_displacing_lane_mechanisms() -> void:
	var building: CenterBuilding = CenterBuilding.find(get_tree())
	var machines: Array[Node3D] = [center.lane.view.glb_root]
	machines.append_array(building.neighbours)
	var frames: Array[AABB] = []
	var pits: Array[AABB] = []
	for i: int in machines.size():
		var pivot_x: float = [0.0, 1.86, 3.52, 5.38][i]
		var machine: Node3D = machines[i]
		assert_almost_eq(machine.global_position.x, pivot_x, 0.0001, "whole machine root")
		var lane: Node3D = center.lane.lane_root if i == 0 else machine
		var approach: MeshInstance3D = lane.find_child("lane_approach", true, false) as MeshInstance3D
		var pit: MeshInstance3D = lane.find_child("lane_pit", true, false) as MeshInstance3D
		pits.append(pit.global_transform * pit.get_aabb())
		assert_almost_eq((approach.global_transform * approach.get_aabb()).get_center().x, pivot_x, 0.0001, "approach stays aligned")
		# Slot 01 lies beside its belt, a little to the right of the lane's middle.
		var parts: Dictionary[String, float] = {"pinsetter_assembly": 0.0, "table_pinholder_01": 0.0,
			"sweep_board": 0.0, "distributor_pin_station_01": Layout.slot_x(1)}
		for part: String in parts:
			var node: Node3D = machine.find_child(part, true, false) as Node3D
			assert_almost_eq(node.global_position.x, pivot_x + parts[part], 0.0001, "lane %d %s" % [i + 1, part])
		var mesh: MeshInstance3D = machine.find_child("pinsetter_assembly", true, false) as MeshInstance3D
		var frame: AABB = mesh.global_transform * mesh.get_aabb()
		frames.append(frame)
		assert_almost_eq(frame.position.x, pivot_x - 0.7961, 0.0002, "local frame offset")
		if i in [0, 2]:
			var drive: Node3D = machine.find_child("ball_accelerator_assembly", true, false) as Node3D
			assert_almost_eq(drive.global_position.x, pivot_x + 0.930, 0.0001)
			assert_almost_eq(frame.end.x, pivot_x + 0.7961, 0.0002)
		else:
			assert_almost_eq(frame.end.x, pivot_x + 0.7961, 0.0002, "translated partner")
	var space: PhysicsDirectSpaceState3D = center.get_world_3d().direct_space_state
	for i: int in range(frames.size() - 1):
		var left: float = frames[i].end.x
		var right: float = frames[i + 1].position.x
		assert_almost_eq(pits[i + 1].position.x - pits[i].end.x, 0.08282 if i == 1 else 0.0, 0.0003, "two pit pads meet at the shared return")
		assert_almost_eq(right - left, 0.0678 if i == 1 else 0.2678, 0.0003)
		var passage: ServiceAisle.Catwalk.Passage = building.aisle.catwalk.passage_for_gap(i + 1)
		if i == 1:
			assert_null(passage, "No access bridge or third accelerator on division")
			continue
		assert_almost_eq(passage.center_x, (left + right) * 0.5, 0.0001)
		for y: float in [0.82, 1.05, 1.50]:
			var origin: Vector3 = Vector3(passage.center_x, y, frames[i].get_center().z)
			for face: float in [left, right]:
				var to: Vector3 = origin + Vector3.RIGHT * signf(face - origin.x) * 0.29
				var ray: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(origin, to, PhysicsLayers.WORLD)
				var hit: Dictionary = space.intersect_ray(ray)
				assert_false(hit.is_empty(), "missing frame collision at %.3f" % face)
				if not hit.is_empty():
					assert_eq(hit.collider.get_parent().name, &"pinsetter_assembly")
					assert_almost_eq((hit.position as Vector3).x, face, 0.0002, "collision flush with the post")


func test_only_shared_channels_have_accelerator_collisions() -> void:
	assert_false(CenterBuilding.shares_accelerator(0))
	assert_true(CenterBuilding.shares_accelerator(1))
	assert_false(CenterBuilding.shares_accelerator(2))
	assert_true(CenterBuilding.shares_accelerator(3))
	assert_false(CenterBuilding.shares_accelerator(4))

	# Probe the same spot in each imported model, including the right side of lane 4.
	var belt: AABB = ComponentRegistry.world_aabb(&"ball_accelerator.flat_belt")
	var sphere: SphereShape3D = SphereShape3D.new()
	sphere.radius = 0.015
	var query: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
	query.shape = sphere
	query.collision_mask = PhysicsLayers.WORLD
	var space: PhysicsDirectSpaceState3D = center.get_world_3d().direct_space_state
	for i: int in CenterBuilding.NEIGHBOUR_LANES + 1:
		query.transform.origin = belt.get_center() + Vector3.RIGHT * CenterBuilding.center_for_index(i)
		var hits: int = 0
		for contact: Dictionary in space.intersect_shape(query):
			var collider: Node = contact["collider"] as Node
			if collider.get_parent().name == &"ball_accelerator_flat_belt":
				hits += 1
		assert_eq(hits, 1 if i in [0, 2] else 0, "belt collision just right of lane %d" % (i + 1))

func test_two_handed_pits_feed_one_inboard_return_and_panel_per_pair() -> void:
	var building := CenterBuilding.find(get_tree())
	assert_eq(building.assemblies.size(), 2)
	for name_pattern: String in ["nexgen_assembly", "lane_capping", "lane_ball_rack", "safety_controller_assembly", "power_main_cable"]:
		assert_eq(center.find_children(name_pattern, "", true, false).size(), 2, name_pattern)
	for assembly: MachinePairAssembly in building.assemblies:
		var axis: float = assembly.equipment[&"ball_accelerator.assembly"].global_position.x
		var cabinet := assembly.equipment[&"safety_controller.assembly"] as MeshInstance3D
		var bounds := cabinet.global_transform * cabinet.get_aabb()
		var lane_x := assembly.machines[0].global_position.x
		assert_lt(bounds.end.x, lane_x - PinDeck.DEFLECTOR_OUTER.x, "the shared cabinet clears both feed plates")
		var label := cabinet.get_node("PowerPair") as Label3D
		assert_eq(label.text, "%02d / %02d" % [assembly.odd_number, assembly.odd_number + 1])
		for i: int in 2:
			var machine := assembly.machines[i]
			var door := machine.find_child("ball_return_ball_door", true, false) as Node3D
			var bolt := machine.find_child("ball_return_ball_door_solenoid", true, false) as Node3D
			assert_almost_eq(door.global_position.x, axis + (0.09641 if i else -0.09641), 0.001)
			assert_lt(absf(bolt.global_position.x - axis), 0.20)
			var motor := machine.find_child("sweep_motor", true, false) as Node3D
			assert_lt(motor.global_position.x, machine.global_position.x, "Both drive banks stay on the left")
			var id := OperatorControls.STOP_RUN if assembly.odd_number + i == 1 else ComponentRegistry.instance_id(OperatorControls.STOP_RUN, assembly.odd_number + i)
			assert_true(assembly.equipment[&"nexgen.assembly"].is_ancestor_of(ComponentRegistry.node_of(id)))


func test_four_timed_machines_and_two_independent_power_domains_replay() -> void:
	var controller := center.lane.controller
	controller.clock_running = false
	assert_ne(controller.pair.power, controller.second_pair.power)
	assert_ne(controller.pair.link, controller.second_pair.link)
	assert_eq(center.controls.operate(&"nexgen.stop_run_switch@4"), "")
	assert_true(controller.machine(4).safety.stop_run_at_stop)
	assert_false(controller.machine(3).safety.stop_run_at_stop)
	assert_eq(center.controls.operate(&"safety_controller.main_power_switch@3"), "")
	assert_eq(center.controls.toggle_lockout(&"safety_controller.main_power_switch@3"), "")
	controller.advance_clock(8.0)
	assert_false(controller.second_pair.power.contactors_on)
	assert_true(controller.pair.power.contactors_on)
	assert_eq(controller.pair.clock_ms, controller.second_pair.clock_ms)
	var saved: Dictionary = JSON.parse_string(JSON.stringify(controller.to_save()))
	controller.start_lane(77, Config.MODE_FREE_BOWLING)
	assert_true(controller.load_save(saved))
	assert_true(controller.second_pair.power.locked_out)
	assert_true(controller.machine(4).safety.stop_run_at_stop)
	assert_eq(controller.machine(1).state(), &"running")
	assert_eq(controller.machine(2).state(), &"running")


func test_only_the_mini_door_swings_on_its_vertical_hinge() -> void:
	for pair: PairReturn in center.lane.ball_return.channels:
		for side: int in 2:
			var leaf := pair.doors[side]
			var other := pair.doors[1 - side]
			var cable := leaf.get_parent().find_child("wiring_ball_door_cable", true, false) as Node3D
			var housing := ComponentRegistry.node_of(ComponentRegistry.mounted_id(AcceleratorJam.BOX, pair.first))
			var button := leaf.find_child("ball_return_ball_door__mesh_01", true, false) as MeshInstance3D
			var disc := leaf.find_child("ball_return_ball_door__col", true, false) as PairReturn.Link
			var plate := disc.get_child(0) as CollisionShape3D
			var visible_button := button.get_meta(&"moving_skin") as MeshInstance3D
			assert_same(visible_button.get_parent(), disc)
			var center_button := button.get_aabb().get_center()
			var button_start := button.to_global(center_button)
			var closed := leaf.global_transform
			var fixed_cable := cable.global_transform
			var fixed_housing := housing.global_transform
			var fixed_other := other.global_transform
			var manual_open: Transform3D
			pair.open_by_hand(side)
			for opening: bool in [true, false]:
				if not opening:
					pair.release()
				for step in 8:
					pair.advance(PairReturn.OPEN_SECONDS / 8.0, false)
					assert_true(leaf.global_basis.y.is_equal_approx(Vector3.UP), "the panel stays upright")
					assert_true(leaf.global_position.is_equal_approx(closed.origin), "the pivot stays in place")
					assert_almost_eq(button.to_global(center_button).y, button_start.y, 0.00001)
					# The bearing is at the hinge. Compare the offset steel with the handle
					# in both the mechanism and the independently simulated rigid body.
					assert_true((disc.bearing() * plate.transform).is_equal_approx(button.global_transform))
					assert_true(plate.global_transform.is_equal_approx(visible_button.global_transform))
					var handle := button.to_global(center_button)
					assert_lte(absf(handle.x - pair.axis_x), absf(button_start.x - pair.axis_x) + 0.00001,
						"the panel stays on the accelerator side of the opening")
					assert_true(cable.global_transform.is_equal_approx(fixed_cable), "the cable stays on the frame")
					assert_true(housing.global_transform.is_equal_approx(fixed_housing))
					assert_true(other.global_transform.is_equal_approx(fixed_other))
				assert_eq(pair.held_open(), opening)
				if opening:
					manual_open = leaf.global_transform
					assert_almost_eq(manual_open.basis.z.dot(closed.basis.x), 1.0, 0.0001, "one inward quarter turn")
					var pulled := button.to_global(center_button)
					assert_lt(absf(pulled.x - pair.axis_x), 0.04, "pull inward toward the shared rails")
					assert_lt(pulled.z, button_start.z, "pull toward the mechanic at the rear")
				assert_eq(button.to_global(center_button).is_equal_approx(button_start), not opening)
				assert_eq(leaf.global_transform.is_equal_approx(closed), not opening)
			assert_false(pair.admit(side), "the incoming ball waits for the door")
			pair.advance(PairReturn.OPEN_SECONDS, true)
			assert_true(leaf.global_transform.is_equal_approx(manual_open), "the automatic swing also pulls inward")
			pair.release()
			pair.advance(PairReturn.OPEN_SECONDS, true)
			assert_true(leaf.global_transform.is_equal_approx(closed))


func _panel_bounds(leaf: Node3D) -> AABB:
	var disc := leaf.find_child("ball_return_ball_door__col", true, false)
	var shape := disc.get_child(0) as CollisionShape3D
	var points := (shape.shape as ConvexPolygonShape3D).points
	var bounds := AABB(shape.to_global(points[0]), Vector3.ZERO)
	for point: Vector3 in points:
		bounds = bounds.expand(shape.to_global(point))
	return bounds


func test_switching_manual_doors_closes_the_first_before_opening_the_second() -> void:
	for pair: PairReturn in center.lane.ball_return.channels:
		var closed := [pair.doors[0].transform, pair.doors[1].transform]
		pair.open_by_hand(0)
		pair.advance(PairReturn.OPEN_SECONDS, false)
		pair.open_by_hand(1)
		for step in 32:
			pair.advance(PairReturn.OPEN_SECONDS / 32.0, false)
			assert_false(_panel_bounds(pair.doors[0]).intersects(_panel_bounds(pair.doors[1])), "the leaves never cross")
			assert_true(pair.doors[0].transform.is_equal_approx(closed[0]) or pair.doors[1].transform.is_equal_approx(closed[1]))
		assert_eq(pair.active_side, 1)
		assert_false(pair.is_manual(0))
		assert_true(pair.held_open(1))
		assert_almost_eq(pair.doors[1].basis.z.dot(closed[1].basis.x), 1.0, 0.0001)
		for side: int in 2:
			assert_false(pair.admit(side))
		pair.release()
		for step in 32:
			assert_false(pair.admit(0))
			pair.advance(PairReturn.OPEN_SECONDS / 32.0, false)
			assert_false(_panel_bounds(pair.doors[0]).intersects(_panel_bounds(pair.doors[1])))
		assert_false(pair.manual)
		assert_eq(pair.active_side, -1)
		for side: int in 2:
			assert_true(pair.doors[side].transform.is_equal_approx(closed[side]))


func test_manual_takeover_closes_an_unoccupied_opposite_automatic_door() -> void:
	var pair := center.lane.ball_return.channels[0]
	var ball := center.lane.ball
	ball.global_position = pair.door_entry(1)
	var opposite := pair.doors[1].transform
	assert_false(pair.admit(1, ball))
	pair.advance(PairReturn.OPEN_SECONDS * 0.5, true)
	assert_true(pair.admitting(ball))
	assert_false(pair.admit(0))
	var midway := pair.doors[1].transform
	var closed := pair.doors[0].transform
	pair.open_by_hand(0)
	pair.advance(0.0, false)
	assert_true(pair.doors[1].transform.is_equal_approx(midway))
	assert_true(pair.doors[0].transform.is_equal_approx(closed), "no swing is copied onto the opposite hinge")
	assert_false(pair.admitting(ball))
	pair.advance(PairReturn.OPEN_SECONDS, false)
	assert_true(pair.doors[1].transform.is_equal_approx(opposite), "the ball is still outside its entrance")
	assert_false(pair.is_manual(1))
	assert_true(pair.held_open(0))
	pair.open_by_hand(1)
	pair.advance(PairReturn.OPEN_SECONDS, false)
	assert_false(pair.is_manual(0))
	assert_true(pair.held_open(1))


func test_manual_takeover_does_not_close_a_leaf_through_an_entering_ball() -> void:
	var pair := center.lane.ball_return.channels[1]
	var ball := center.lane.ball
	ball.global_position = pair.door_entry(0)
	assert_false(pair.admit(0, ball))
	pair.advance(PairReturn.OPEN_SECONDS, true)
	assert_true(pair.admit(0, ball))
	ball.global_position.x = pair.axis_x - 0.16
	pair.open_by_hand(1)
	assert_false(pair.is_closing(0))
	pair.advance(PairReturn.OPEN_SECONDS, false)
	assert_true(pair.admitting(ball))
	assert_false(pair.is_manual(1))
	assert_eq(pair.active_side, 0)
	pair.open_by_hand(0)
	assert_true(pair.held_open(0))
	pair.open_by_hand(1)
	assert_true(pair.held_open(0), "manual takeover preserves the ball in the opening")
	pair.close_by_hand(0)
	assert_false(pair.is_closing(0), "release the hinge to the stopped guide without closing through the ball")
	assert_false(pair.manual)
	assert_true(pair.admitting(ball))
	pair.open_by_hand(0)
	pair.clear_track(ball)
	assert_true(pair.held_open(0), "pulling the ball out leaves the mechanic in control")
	pair.open_by_hand(1)
	pair.advance(PairReturn.OPEN_SECONDS, false)
	assert_true(pair.held_open(1))


func test_repeated_walkaway_requests_do_not_restart_a_closing_stroke() -> void:
	var pair := center.lane.ball_return.channels[0]
	pair.open_by_hand(0)
	pair.open_by_hand(1)
	pair.advance(PairReturn.OPEN_SECONDS, false)
	for step in 32:
		pair.close_by_hand(0)
		pair.close_by_hand(1)
		pair.advance(PairReturn.OPEN_SECONDS / 32.0, false)
	assert_false(pair.manual)
	assert_eq(pair.active_side, -1)


func test_switching_sides_during_a_swing_keeps_the_shared_arc_clear() -> void:
	var pair := center.lane.ball_return.channels[0]
	pair.open_by_hand(1)
	pair.advance(1.0 / 120.0, false)
	pair.open_by_hand(0)
	for step in 6:
		pair.advance(1.0 / 120.0, false)
	pair.open_by_hand(1)
	for step in 32:
		pair.advance(1.0 / 120.0, false)
		assert_false(_panel_bounds(pair.doors[0]).intersects(_panel_bounds(pair.doors[1])))
	assert_false(pair.is_manual(0))
	assert_true(pair.held_open(1))
	pair.release()
	pair.advance(PairReturn.OPEN_SECONDS * 0.3, false)
	pair.open_by_hand(1)
	for step in 32:
		pair.advance(1.0 / 120.0, false)
		assert_false(_panel_bounds(pair.doors[0]).intersects(_panel_bounds(pair.doors[1])))
	assert_true(pair.held_open(1))
	assert_false(pair.is_manual(0))


func test_manual_hinge_keeps_automatic_admission_locked_until_closed() -> void:
	var pair := center.lane.ball_return.channels[1]
	pair.open_by_hand(1)
	pair.advance(PairReturn.OPEN_SECONDS * 0.25, false)
	pair.open_by_hand(0)
	pair.advance(PairReturn.OPEN_SECONDS, false)
	assert_true(pair.held_open(0))
	assert_false(pair.is_manual(1))
	assert_eq(pair.active_side, 0)
	var left: Transform3D = pair.doors[0].transform
	pair.close_by_hand(1)
	pair.advance(PairReturn.OPEN_SECONDS, false)
	assert_true(pair.doors[0].transform.is_equal_approx(left))
	assert_eq(pair.active_side, 0)
	assert_false(pair.is_manual(1))
	assert_true(pair.held_open())
	pair.select_side(1)
	assert_eq(pair.active_side, 0)
	pair.close_by_hand(0)
	pair.advance(PairReturn.OPEN_SECONDS * 0.5, false)
	assert_true(pair.manual and pair.is_manual(0))
	assert_false(pair.admit(1))
	pair.advance(PairReturn.OPEN_SECONDS * 0.5, false)
	assert_false(pair.manual)
	assert_false(pair.admit(1))
	pair.advance(PairReturn.OPEN_SECONDS, true)
	assert_true(pair.admit(1))
	assert_false(pair.admit(0))
