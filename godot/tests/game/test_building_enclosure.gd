extends GutTest
## The walking player can never leave the bowling centre or fall below a floor. The real main
## scene, the real PlayerController in the mechanic role: from spots on every floor (approach,
## customer floor, service aisle, mechanic floor) it walks straight in eight directions until it
## stops against something. It must stay inside the building, never drop below the mechanic floor,
## and stay at customer level while it is in front of the foul line (no trench at the side of the
## approach either).

const MAIN: String = "res://scenes/bowling_center/main.tscn"
const WALK_S: float = 4.0
## Mechanic floor top (-0.4318) and the pit floor (-0.48) are the lowest walkable levels.
const LOWEST_Y: float = -0.6
const CUSTOMER_LEVEL_MIN_Y: float = -0.1

var center: BowlingCenter = null


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	var player: PlayerController = _player()
	assert_eq(player.toggle_role(), "", "the player takes the mechanic role")


func after_each() -> void:
	Input.action_release(&"move_forward")
	center = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func test_walking_never_leaves_the_building() -> void:
	var aisle: ServiceAisle = get_tree().get_first_node_in_group(ServiceAisle.GROUP) as ServiceAisle
	var building: CenterBuilding = CenterBuilding.find(get_tree())
	assert_not_null(building, "the lane builds the centre's building")
	var inside: AABB = building.interior().grow(0.05)
	var mechanic_y: float = aisle.mechanic_top_y
	var spots: Array[Vector3] = [
		_player().bowler_spot(),
		Vector3(2.0, 0.0, 7.0),
		Vector3(-2.0, 0.0, 9.0),
		Vector3((aisle.outer_x + aisle.inner_x) * 0.5, 0.0, 0.0),
		Vector3((aisle.outer_x + aisle.inner_x) * 0.5, 0.0, -12.0),
		Vector3(0.0, mechanic_y, -21.0),
		Vector3(-2.8, mechanic_y, -23.0),
		Vector3(2.8, mechanic_y, -23.0),
		# The rest of the building: concourse, a neighbouring approach and lane, the right side
		# walkway, the machine room under the neighbours' machines and the bay beside the last one.
		Vector3(3.0, 0.0, 12.0),
		Vector3(building.lane_center_x(3), 0.0, 3.0),
		Vector3(building.lane_center_x(2), 0.0, -8.0),
		Vector3(building.right_x - 0.45, 0.0, -6.0),
		Vector3(6.0, mechanic_y, -23.5),
		Vector3(building.right_x - 0.45, mechanic_y, -18.5),
	]
	var failures: PackedStringArray = PackedStringArray()
	for spot: Vector3 in spots:
		for step: int in 8:
			var yaw: float = TAU * float(step) / 8.0
			var walk: Dictionary = await _walk_line(spot, yaw)
			var label: String = "from (%.1f, %.2f, %.1f) at %d deg" % [spot.x, spot.y, spot.z, step * 45]
			var end: Vector3 = walk["end"]
			if not inside.has_point(end):
				failures.append("%s: left the building, at %s" % [label, end])
			elif float(walk["min_y"]) < LOWEST_Y:
				failures.append("%s: fell to y=%.1f near (%.1f, %.1f)" % [label, float(walk["min_y"]), float(walk["fall_x"]), float(walk["fall_z"])])
			elif float(walk["front_min_y"]) < CUSTOMER_LEVEL_MIN_Y:
				failures.append("%s: dropped below customer level (y=%.2f) near (%.1f, %.1f)" % [label, float(walk["front_min_y"]), float(walk["front_x"]), float(walk["front_z"])])
	assert_eq(failures.size(), 0, "the player stays on a floor inside the building:\n" + "\n".join(failures))


## Walks straight from `spot` facing `yaw` for WALK_S seconds (or until it falls well below).
func _walk_line(spot: Vector3, yaw: float) -> Dictionary:
	var player: PlayerController = _player()
	player.global_position = spot + Vector3(0.0, 0.05, 0.0)
	player.velocity = Vector3.ZERO
	player.set_look(yaw, 0.0)
	await wait_physics_frames(2)
	var result: Dictionary = {"min_y": INF, "front_min_y": INF, "fall_x": 0.0, "fall_z": 0.0, "front_x": 0.0, "front_z": 0.0}
	Input.action_press(&"move_forward")
	for i: int in int(WALK_S * 120.0):
		await wait_physics_frames(1)
		var at: Vector3 = player.global_position
		if at.y < float(result["min_y"]):
			result["min_y"] = at.y
			result["fall_x"] = at.x
			result["fall_z"] = at.z
		if at.z > 0.1 and at.y < float(result["front_min_y"]):
			result["front_min_y"] = at.y
			result["front_x"] = at.x
			result["front_z"] = at.z
		if at.y < LOWEST_Y - 2.0:
			break
	Input.action_release(&"move_forward")
	await wait_physics_frames(2)
	result["end"] = player.global_position
	return result


func test_the_aisle_guard_runs_beside_the_lane() -> void:
	var aisle: ServiceAisle = get_tree().get_first_node_in_group(ServiceAisle.GROUP) as ServiceAisle
	var machine: AABB = ComponentRegistry.world_aabb(&"pinsetter.assembly")
	assert_almost_eq(aisle.inner_x, machine.position.x - ServiceAisle.LANE_CLEARANCE_M, 0.01,
		"the aisle's inner edge is set by the lane and the machine, not the wider rear walkway")


func test_neighbouring_lanes_resolve_to_their_own_machine_and_shared_hardware() -> void:
	var building: CenterBuilding = CenterBuilding.find(get_tree())
	assert_eq(building.neighbours.size(), CenterBuilding.NEIGHBOUR_LANES)
	var interaction: InteractionSystem = center.services["interaction"] as InteractionSystem
	var machine: AABB = ComponentRegistry.world_aabb(&"pinsetter.assembly")
	var hits: int = 0
	for root: Node3D in building.neighbours:
		var number: int = building.neighbours.find(root) + 2
		var bad: Array[String] = []
		for node: Node in root.find_children("*", "", true, false):
			# The even STOP/RUN, RESET and SET caps mount on the paired odd console.
			var id := StringName(str(node.get_meta(ComponentRegistry.META_COMPONENT, "")))
			if not id.is_empty():
				var owner := ComponentRegistry.instance_lane(id)
				if owner != number and not (number % 2 == 1 and owner == number + 1 and MachinePairAssembly.RIGHT_CONTROLS.has(String(ComponentRegistry.base_id(id)))):
					bad.append("%s on %s" % [id, node.get_path()])
			if node is AnimationPlayer or node.has_meta(ComponentRegistry.META_PROP):
				bad.append("duplicate prop or animation on %s" % node.get_path())
		assert_eq(bad, [], "local service IDs and one motion clock per machine")
		for base: StringName in [&"table.switch_a", &"elevator.rear_guard", &"distributor.pin_station.09", &"lane.playing_surface", &"lane.pin_deck"]:
			var id := ComponentRegistry.instance_id(base, number)
			var part := ComponentRegistry.node_of(id)
			assert_not_null(part, String(id))
			if part != null:
				assert_true(root.is_ancestor_of(part))
				assert_eq(ComponentRegistry.component_of(part), id)
		for shared: StringName in [&"ball_accelerator.assembly", &"safety_controller.assembly", &"nexgen.assembly"]:
			assert_eq(ComponentRegistry.has_component(ComponentRegistry.instance_id(shared, number)), number == 3, "%s only on the odd carrier" % shared)
			assert_true(ComponentRegistry.has_component(ComponentRegistry.mounted_id(shared, number)))
		# Check the actual raycast as well as the registry metadata.
		var dx: float = root.position.x
		for target: Vector3 in [machine.get_center() + Vector3(dx, 0.0, 0.0), Vector3(dx, 0.0, -8.0)]:
			var origin: Vector3 = Vector3(target.x, 1.5, target.z + 1.2) if target.z > -10.0 else Vector3(target.x, 1.0, machine.position.z - 1.0)
			var hit: Dictionary = interaction.pick(origin, (target - origin).normalized(), 4.0)
			if hit.is_empty():
				continue
			hits += 1
			var hit_id: StringName = hit.get("component_id", &"")
			assert_true(hit_id == &"" or ComponentRegistry.is_instance(hit_id), "a neighbour's part is not a playable-lane component (lane at x=%.1f): %s" % [dx, hit_id])
			assert_eq(hit.get("prop_id", &""), &"", "nor a prop (lane at x=%.1f)" % dx)
	assert_gt(hits, CenterBuilding.NEIGHBOUR_LANES, "the ray reached the neighbours' lanes and machines")
	# The playable lane's parts are still found once each.
	assert_eq(ComponentRegistry.node_of(&"pinsetter.assembly").global_position.x, 0.0, "the registry still points at lane 1")


func test_a_fall_puts_the_player_back_on_the_approach() -> void:
	var player: PlayerController = _player()
	player.global_position = Vector3(0.0, PlayerController.FALL_RESET_Y - 1.0, -10.0)
	await wait_physics_frames(3)
	assert_almost_eq(player.global_position.z, player.bowler_spot().z, 0.1, "back behind the stance")
	assert_gt(player.global_position.y, -0.1)
	assert_eq(player.role, PlayerController.ROLE_MECHANIC, "the role is kept")


func _player() -> PlayerController:
	return center.services["player"] as PlayerController


func test_gutter_lips_and_pit_slabs_clear_the_overlapping_floor_faces() -> void:
	var concrete := CenterBuilding.find(get_tree()).mechanic_floor.end.y
	for number: int in range(1, 5):
		var surface := ComponentRegistry.node_of(ComponentRegistry.mounted_id(&"lane.playing_surface", number)) as MeshInstance3D
		var lane_top := surface.global_position.y + surface.get_aabb().end.y
		for component: StringName in [&"lane.gutter.01", &"lane.gutter.02", &"lane.pit"]:
			var mesh := ComponentRegistry.node_of(ComponentRegistry.mounted_id(component, number)) as MeshInstance3D
			var pit := component == &"lane.pit"
			var floor_y := concrete if pit else lane_top
			var separation := INF
			for vertex: Vector3 in mesh.mesh.get_faces():
				var point := mesh.global_transform * vertex
				if not pit and absf(point.x - surface.global_position.x) > surface.get_aabb().size.x * 0.5:
					continue
				separation = minf(separation, absf(point.y - floor_y))
			assert_gt(separation, 0.0002, "%s lane %d has no coplanar seam" % [component, number])
			assert_lt(separation, 0.001, "the visual offset stays under a millimetre")


func test_lane_finishes_preserve_markings_and_neighbours_stand_upright() -> void:
	var building: CenterBuilding = CenterBuilding.find(get_tree())
	var surfaces: Array[MeshInstance3D] = ComponentRegistry.meshes_of(&"lane.playing_surface")
	var wood: bool = false
	var marks: bool = false
	for mesh: MeshInstance3D in surfaces:
		var active: Material = mesh.get_active_material(0)
		if active is ShaderMaterial:
			wood = (active as ShaderMaterial).shader == preload("res://shaders/lane_finish.gdshader")
		elif active.resource_name == "lane_marking":
			marks = true
	assert_true(wood)
	assert_true(marks)
	for index: int in building.neighbours.size():
		var deck := center.lane.views[index + 1].deck
		var pins := 0
		for pin: Pin in deck.pins:
			if pin.state == Pin.State.DECK:
				assert_true(pin.is_upright())
				assert_lt(absf(pin.global_position.x - building.neighbours[index].global_position.x), 0.53)
				pins += 1
		assert_eq(pins, 10)
		assert_eq(deck.loaded_count(), 0, "the next rack waits above the empty table")
		assert_eq(deck.waiting_count(), 10)
		assert_eq(deck.standing_mask(), PinsetterCycle.FULL_RACK)
