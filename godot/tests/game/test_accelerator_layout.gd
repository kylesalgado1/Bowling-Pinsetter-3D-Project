extends GutTest
## Inspect the four imported machines and query live physics. Pair 01/02 is simulated,
## while pair 03/04 keeps its own scenery accelerator at the same relative position.

const MAIN: String = "res://scenes/bowling_center/main.tscn"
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
		var pivot_x: float = [0.0, 1.94, 4.0, 5.94][i]
		var machine: Node3D = machines[i]
		assert_almost_eq(machine.global_position.x, pivot_x, 0.0001, "whole machine root")
		var lane: Node3D = center.lane.lane_root if i == 0 else machine
		var approach: MeshInstance3D = lane.find_child("lane_approach", true, false) as MeshInstance3D
		var pit: MeshInstance3D = lane.find_child("lane_pit", true, false) as MeshInstance3D
		pits.append(pit.global_transform * pit.get_aabb())
		assert_almost_eq((approach.global_transform * approach.get_aabb()).get_center().x, pivot_x, 0.0001, "approach stays aligned")
		for part: String in ["pinsetter_assembly", "table_pinholder_01", "sweep_board", "distributor_pin_station_01"]:
			var node: Node3D = machine.find_child(part, true, false) as Node3D
			assert_almost_eq(node.global_position.x, pivot_x, 0.0001, "lane %d %s" % [i + 1, part])
		var mesh: MeshInstance3D = machine.find_child("pinsetter_assembly", true, false) as MeshInstance3D
		var frame: AABB = mesh.global_transform * mesh.get_aabb()
		frames.append(frame)
		assert_almost_eq(frame.position.x, pivot_x - 0.7961, 0.0002, "local frame offset")
		if i in [0, 2]:
			var drive: Node3D = machine.find_child("ball_accelerator_assembly", true, false) as Node3D
			assert_almost_eq(drive.global_position.x, pivot_x + 0.900, 0.0001)
			assert_almost_eq(frame.end.x, pivot_x + 0.8561, 0.0002)
		else:
			assert_almost_eq(frame.end.x, pivot_x + 0.7961, 0.0002, "translated partner")
	var space: PhysicsDirectSpaceState3D = center.get_world_3d().direct_space_state
	for i: int in range(frames.size() - 1):
		var left: float = frames[i].end.x
		var right: float = frames[i + 1].position.x
		assert_gt(pits[i + 1].position.x - pits[i].end.x, 0.01, "pit floors do not intersect")
		assert_almost_eq(right - left, 0.468 if i == 1 else 0.288, 0.0003)
		var passage: ServiceAisle.Catwalk.Passage = building.aisle.catwalk.passages[i]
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
