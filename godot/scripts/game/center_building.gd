class_name CenterBuilding
extends Node3D
## The bowling centre's building around the playable lane: closed walls, ceiling, every floor the
## player can reach, neighbouring lanes and the concourse (SPEC section 4: a bowling centre).
##
## Track 2's environment gives the customer floor in front of the approach, the mechanic floor and
## the rear wall behind the pinsetter; ServiceAisle adds the route between them. Nothing else
## closes the scene, so a walking player could leave every floor at its edge and fall. This node
## closes it with real geometry: every part is a visible mesh with a matching WORLD collider (no
## invisible wall), sized from the registered scene with the Track 2 build-record values as
## fallbacks.
##
## - Lane 1 is the playable lane (the odd lane of a pair: its ball rack is on its right). Lanes 2
##   to NEIGHBOUR_LANES + 1 stand to its right as scenery: copies of Track 2's lane and pinsetter
##   models at rest, with their component and prop tags and their animations removed, so the
##   interaction ray, the registry, the sensors and the highlights never see them. They are not
##   simulated: no ball, no cycle, no faults. Their pins are meshes without bodies.
## - Floors at customer level fill the concourse, the strips between the approaches and between
##   the lanes up to the masking units, and a side walkway on the right; the machine room behind
##   the masking units runs the building's width at mechanic floor level.
## - A curtain wall continues the masking units across the building (pillars between them and a
##   header above), so the machine room is reached from the service aisle only, as before.
## - A safety slab under the whole building catches anything that would pass a floor's edge.
##
## The whole layout (lane pitch, building size, furniture, lights) is gameplay_assumption: the GS
## manuals do not describe the building. A modelled shell is a candidate Track 2 asset.

const GROUP: StringName = &"center_building"
## Lane centre to lane centre. The playable pinsetter is 1.995 m wide, so its neighbours do not
## touch it (gameplay_assumption).
const LANE_PITCH_M: float = 2.0
const NEIGHBOUR_LANES: int = 3
const CEILING_Y: float = 3.9
const FRONT_WALL_Z: float = 14.0
## Clear width beside the last lane's machine (the right side walkway and machine bay).
const RIGHT_CLEARANCE_M: float = 0.9
const SLAB_M: float = 0.1
const WALL_M: float = 0.12
const SAFETY_SLAB_TOP_Y: float = -0.56
## Fallbacks: Track 2 build records (environment.json, lane.json, pinsetter.json) in Godot's frame.
const FALLBACK_APPROACH_HALF_X: float = 0.76
const FALLBACK_GUTTER_OUTER_X: float = 0.77
const FALLBACK_CAPPING_END_X: float = 1.03
const FALLBACK_CAPPING_TOP_Y: float = 0.03
const FALLBACK_MACHINE_MAX_X: float = 1.13029
const FALLBACK_MASKING: AABB = AABB(Vector3(-0.79, 0.5588, -16.35), Vector3(1.82, 1.8412, 0.06))
const FALLBACK_CUSTOMER_FLOOR: AABB = AABB(Vector3(-2.6, -0.06, 4.92014), Vector3(5.2, 0.06, 4.6))
const FALLBACK_MECHANIC_FLOOR: AABB = AABB(Vector3(-3.2, -0.5118, -26.56589), Vector3(6.4, 0.08, 6.29589))
const FALLBACK_REAR_WALL: AABB = AABB(Vector3(-3.2, -0.4318, -26.71589), Vector3(6.4, 3.6, 0.15))
const FALLBACK_SETTEE: AABB = AABB(Vector3(-1.6, 0.0, 8.14014), Vector3(3.2, 0.95, 0.62))
const FALLBACK_CONSOLE: AABB = AABB(Vector3(-0.36, 0.0, 5.78014), Vector3(0.72, 0.83, 0.58))
const FALLBACK_MONITOR: AABB = AABB(Vector3(-0.62, 2.25, 1.75), Vector3(1.24, 1.35, 0.1))

var aisle: ServiceAisle = null
var approach_half_x: float = FALLBACK_APPROACH_HALF_X
var gutter_outer_x: float = FALLBACK_GUTTER_OUTER_X
var capping_end_x: float = FALLBACK_CAPPING_END_X
var capping_top_y: float = FALLBACK_CAPPING_TOP_Y
var machine_max_x: float = FALLBACK_MACHINE_MAX_X
var masking: AABB = FALLBACK_MASKING
var customer_floor: AABB = FALLBACK_CUSTOMER_FLOOR
var mechanic_floor: AABB = FALLBACK_MECHANIC_FLOOR
var rear_wall: AABB = FALLBACK_REAR_WALL
## Inner faces of the building: left wall in the customer area and aisle, left wall of the machine
## room, right wall, front wall, rear wall.
var left_x: float = -2.6
var machine_room_left_x: float = -3.2
var right_x: float = 8.0
var front_z: float = FRONT_WALL_Z
var rear_z: float = -26.56589
## The neighbouring lanes' scenery roots (lane 2 first).
var neighbours: Array[Node3D] = []

var _wall_material: StandardMaterial3D = null
var _floor_material: StandardMaterial3D = null
var _carpet_material: StandardMaterial3D = null
var _dark_material: StandardMaterial3D = null


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	measure()
	_make_materials()
	_build_neighbours()
	_build_floors()
	_build_walls()
	_build_curtain_wall()
	_build_furniture()
	_build_lights()


## The building of the running scene, creating it under `parent` when there is none.
static func ensure(parent: Node) -> CenterBuilding:
	var existing: CenterBuilding = parent.get_tree().get_first_node_in_group(GROUP) as CenterBuilding
	if existing != null:
		return existing
	var building: CenterBuilding = CenterBuilding.new()
	building.name = "CenterBuilding"
	parent.add_child(building)
	return building


static func find(tree: SceneTree) -> CenterBuilding:
	return tree.get_first_node_in_group(GROUP) as CenterBuilding


## Reads the lane, the floors and the walls from the registered scene.
func measure() -> void:
	aisle = get_tree().get_first_node_in_group(ServiceAisle.GROUP) as ServiceAisle
	var approach: AABB = ComponentRegistry.world_aabb(&"lane.approach")
	if approach.size != Vector3.ZERO:
		approach_half_x = approach.end.x
	var gutter: AABB = ComponentRegistry.world_aabb(&"lane.gutter.02")
	if gutter.size != Vector3.ZERO:
		gutter_outer_x = gutter.end.x
	var capping: AABB = ComponentRegistry.world_aabb(&"lane.capping")
	if capping.size != Vector3.ZERO:
		capping_end_x = capping.end.x
		capping_top_y = capping.end.y
	var mask: AABB = ComponentRegistry.world_aabb(&"lane.masking_unit")
	if mask.size != Vector3.ZERO:
		masking = mask
	var machine: AABB = ComponentRegistry.world_aabb(&"pinsetter.assembly")
	if machine.size != Vector3.ZERO:
		machine_max_x = machine.end.x
	var customer: AABB = ServiceAisle.prop_aabb(&"customer_floor")
	if customer.size != Vector3.ZERO:
		customer_floor = customer
	var mechanic: AABB = ServiceAisle.prop_aabb(&"mechanic_floor")
	if mechanic.size != Vector3.ZERO:
		mechanic_floor = mechanic
	var wall: AABB = ServiceAisle.prop_aabb(&"mechanic_area_wall")
	if wall.size != Vector3.ZERO:
		rear_wall = wall
	left_x = aisle.outer_x if aisle != null else customer_floor.position.x
	machine_room_left_x = mechanic_floor.position.x
	rear_z = mechanic_floor.position.z
	right_x = float(NEIGHBOUR_LANES) * LANE_PITCH_M + machine_max_x + RIGHT_CLEARANCE_M


## Centre x of lane `number` (1 is the playable lane).
func lane_center_x(number: int) -> float:
	return float(number - 1) * LANE_PITCH_M


## The level of the walkable floor at (x, z) inside the building, for tests: customer level in
## front of the masking units, mechanic level in the machine room, the aisle's own slope.
func floor_level_at(x: float, z: float) -> float:
	if aisle != null and x < aisle.inner_x and x > left_x:
		return aisle.floor_height_at(z)
	if z > masking.position.z:
		return customer_floor.end.y
	return mechanic_floor.end.y


## The building's inside as a box (x, y and z extent), for tests.
func interior() -> AABB:
	var low: Vector3 = Vector3(machine_room_left_x, SAFETY_SLAB_TOP_Y, rear_z)
	return AABB(low, Vector3(right_x, CEILING_Y, front_z) - low)


# --- Neighbouring lanes -------------------------------------------------------------------------

func _build_neighbours() -> void:
	for number: int in range(2, NEIGHBOUR_LANES + 2):
		var root: Node3D = Node3D.new()
		root.name = "Lane%d" % number
		add_child(root)
		root.position = Vector3(lane_center_x(number), 0.0, 0.0)
		var lane: Node3D = _scenery("lane", root)
		# One rear walkway per lane pair (Track 2: half of a pair's walkway is drawn per lane), so the
		# even lanes' walkways would overlap their pair's.
		if number % 2 == 0:
			_free_component(lane, "lane.mechanic_walkway")
		_scenery("pinsetter", root)
		_add_pins(root)
		neighbours.append(root)


## An instance of a Track 2 model as scenery: untagged, static, its bodies on WORLD.
func _scenery(asset: String, parent: Node3D) -> Node3D:
	var packed: PackedScene = load("res://assets/models/%s.glb" % asset) as PackedScene
	var root: Node3D = packed.instantiate() as Node3D
	root.name = asset.capitalize().replace(" ", "")
	for node: Node in _subtree(root):
		if node is AnimationPlayer or node is AnimationTree:
			node.get_parent().remove_child(node)
			node.free()
	parent.add_child(root)
	for node: Node in _subtree(root):
		for key: StringName in node.get_meta_list():
			if key != &"extras":
				node.remove_meta(key)
		var body: CollisionObject3D = node as CollisionObject3D
		if body != null:
			body.collision_layer = PhysicsLayers.WORLD
			body.collision_mask = 0
	return root


## Ten standing pins on a scenery lane's spots (meshes only: nothing collides with them).
func _add_pins(lane_root: Node3D) -> void:
	var packed: PackedScene = load("res://assets/models/pin.glb") as PackedScene
	var headpin: Vector3 = Vector3(0.0, 0.0, -18.29753)
	var deck: Node3D = ComponentRegistry.node_of(&"lane.pin_deck")
	if deck != null:
		headpin = Vector3(0.0, deck.global_position.y, deck.global_position.z)
	for row: int in 4:
		for i: int in row + 1:
			var x: float = (float(i) - float(row) / 2.0) * PinDeck.SPOT_SPACING_M
			var pin: Node3D = packed.instantiate() as Node3D
			for node: Node in _subtree(pin):
				var body: CollisionObject3D = node as CollisionObject3D
				if body != null:
					body.collision_layer = 0
					body.collision_mask = 0
				for key: StringName in node.get_meta_list():
					node.remove_meta(key)
			pin.name = "Pin%d" % (lane_root.get_child_count())
			lane_root.add_child(pin)
			# The pin model stands along its +z axis (PinDeck places pins the same way).
			pin.transform = Transform3D(Basis(Vector3.RIGHT, -PI / 2.0), headpin + Vector3(x, 0.0, -float(row) * PinDeck.ROW_SPACING_M))


func _free_component(root: Node, component_id: String) -> void:
	for node: Node in _subtree(root):
		if not node.has_meta(&"extras"):
			continue
		var extras: Variant = node.get_meta(&"extras")
		if extras is Dictionary and str((extras as Dictionary).get("component_id", "")) == component_id:
			node.get_parent().remove_child(node)
			node.free()
			return


# --- Floors ---------------------------------------------------------------------------------------

func _build_floors() -> void:
	var top: float = customer_floor.end.y
	var mech_top: float = mechanic_floor.end.y
	var inner_x: float = aisle.inner_x if aisle != null else -0.92437
	var last_center: float = lane_center_x(NEIGHBOUR_LANES + 1)
	# Concourse: behind the customer floor, and beside it on the right.
	_floor("ConcourseFront", Rect2(left_x, customer_floor.end.z, right_x - left_x, front_z - customer_floor.end.z), top, _carpet_material)
	_floor("ConcourseRight", Rect2(customer_floor.end.x, customer_floor.position.z, right_x - customer_floor.end.x, customer_floor.size.z), top, _carpet_material)
	# Between the approaches (the foul line to the customer floor), at the approaches' level.
	var approach_z: float = 0.0
	var approach_len: float = customer_floor.position.z - approach_z
	_floor("ApproachGapLeft", Rect2(inner_x, approach_z, -approach_half_x - inner_x, approach_len), top, _floor_material)
	for number: int in range(1, NEIGHBOUR_LANES + 1):
		var from_x: float = lane_center_x(number) + approach_half_x
		var to_x: float = lane_center_x(number + 1) - approach_half_x
		_floor("ApproachGap%d" % number, Rect2(from_x, approach_z, to_x - from_x, approach_len), top, _floor_material)
	_floor("ApproachGapRight", Rect2(last_center + approach_half_x, approach_z, right_x - last_center - approach_half_x, approach_len), top, _floor_material)
	# Beside the lanes, from the masking units to the foul line: capping between lanes, the strip
	# by the aisle guard, the right side walkway.
	var lane_len: float = approach_z - masking.end.z
	_floor("LaneStripLeft", Rect2(inner_x, masking.end.z, -gutter_outer_x - inner_x, lane_len), top, _floor_material)
	for number: int in range(1, NEIGHBOUR_LANES + 1):
		var from_x: float = lane_center_x(number) + capping_end_x
		var to_x: float = lane_center_x(number + 1) - gutter_outer_x
		_floor("LaneDivider%d" % number, Rect2(from_x, masking.end.z, to_x - from_x, lane_len), capping_top_y, _floor_material)
	var walkway_x: float = last_center + capping_end_x
	_floor("SideWalkwayRight", Rect2(walkway_x, masking.end.z, right_x - walkway_x, lane_len), top, _carpet_material)
	# Machine room: the mechanic floor's continuation under the neighbours' machines and a bay
	# beside the last machine.
	_floor("MachineRoomRight", Rect2(mechanic_floor.end.x, rear_z, right_x - mechanic_floor.end.x, mechanic_floor.end.z - rear_z), mech_top, _floor_material)
	var bay_x: float = last_center + machine_max_x + 0.02
	_floor("MachineBayRight", Rect2(bay_x, mechanic_floor.end.z, right_x - bay_x, masking.position.z - mechanic_floor.end.z), mech_top, _floor_material)
	# Safety slab under everything.
	var whole: AABB = interior()
	_box("SafetySlab", AABB(Vector3(whole.position.x - WALL_M, SAFETY_SLAB_TOP_Y - SLAB_M, whole.position.z - WALL_M),
		Vector3(whole.size.x + 2.0 * WALL_M, SLAB_M, whole.size.z + 2.0 * WALL_M)), _dark_material)


## A floor slab whose top is at `top_y` over `area` (x, z).
func _floor(part: String, area: Rect2, top_y: float, material: StandardMaterial3D) -> void:
	if area.size.x <= 0.001 or area.size.y <= 0.001:
		return
	_box(part, AABB(Vector3(area.position.x, top_y - SLAB_M, area.position.y), Vector3(area.size.x, SLAB_M, area.size.y)), material)


# --- Walls and ceiling ----------------------------------------------------------------------------

func _build_walls() -> void:
	var bottom: float = mechanic_floor.position.y
	var height: float = CEILING_Y - bottom
	# Left: the aisle's side wall closes the aisle; this continues it along the concourse, and the
	# machine room's left wall meets it with a return wall at the mechanic floor's front.
	var aisle_front: float = aisle.front_z if aisle != null else customer_floor.position.z
	_box("WallLeftConcourse", AABB(Vector3(left_x - WALL_M, bottom, aisle_front), Vector3(WALL_M, height, front_z - aisle_front)), _wall_material)
	_box("WallLeftMachineRoom", AABB(Vector3(machine_room_left_x - WALL_M, bottom, rear_z), Vector3(WALL_M, height, mechanic_floor.end.z + WALL_M - rear_z)), _wall_material)
	_box("WallLeftReturn", AABB(Vector3(machine_room_left_x - WALL_M, bottom, mechanic_floor.end.z), Vector3(left_x - WALL_M - machine_room_left_x + WALL_M, height, WALL_M)), _wall_material)
	_box("WallRight", AABB(Vector3(right_x, bottom, rear_wall.position.z), Vector3(WALL_M, height, front_z + WALL_M - rear_wall.position.z)), _wall_material)
	_box("WallFront", AABB(Vector3(left_x - WALL_M, bottom, front_z), Vector3(right_x + WALL_M - left_x + WALL_M, height, WALL_M)), _wall_material)
	# Rear: Track 2's wall, raised to the ceiling and continued to the right wall.
	_box("WallRearTop", AABB(Vector3(rear_wall.position.x, rear_wall.end.y, rear_wall.position.z), Vector3(rear_wall.size.x, CEILING_Y - rear_wall.end.y, rear_wall.size.z)), _wall_material)
	_box("WallRearRight", AABB(Vector3(rear_wall.end.x, bottom, rear_wall.position.z), Vector3(right_x - rear_wall.end.x, height, rear_wall.size.z)), _wall_material)
	_box("Ceiling", AABB(Vector3(machine_room_left_x - WALL_M, CEILING_Y, rear_wall.position.z), Vector3(right_x + WALL_M - machine_room_left_x + WALL_M, SLAB_M, front_z + WALL_M - rear_wall.position.z)), _dark_material)
	# The entrance: double glass doors in the front wall (closed; scenery).
	var door_x: float = (customer_floor.end.x + right_x) * 0.5
	var glass: StandardMaterial3D = _material(Color(0.55, 0.7, 0.8, 0.35), 0.1)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	for side: float in [-1.0, 1.0]:
		var x0: float = door_x + (0.0 if side > 0.0 else -0.9)
		_visual("EntranceDoor%s" % ("R" if side > 0.0 else "L"), AABB(Vector3(x0 + 0.04, 0.0, front_z - 0.03), Vector3(0.82, 2.2, 0.02)), glass)
	_visual("EntranceFrame", AABB(Vector3(door_x - 0.98, 2.2, front_z - 0.05), Vector3(1.96, 0.12, 0.05)), _dark_material)
	_label("EntranceSign", "ENTRANCE", Vector3(door_x, 2.55, front_z - 0.06), PI, 64)


## The masking units continued across the building: pillars between them, a header above them.
func _build_curtain_wall() -> void:
	var z0: float = masking.position.z
	var depth: float = masking.size.z
	var top: float = customer_floor.end.y
	_box("CurtainHeader", AABB(Vector3(left_x, masking.end.y, z0), Vector3(right_x - left_x, CEILING_Y - masking.end.y, depth)), _wall_material)
	for number: int in range(1, NEIGHBOUR_LANES + 1):
		var from_x: float = lane_center_x(number) + masking.end.x
		var to_x: float = lane_center_x(number + 1) + masking.position.x
		_box("CurtainPillar%d" % number, AABB(Vector3(from_x, top, z0), Vector3(to_x - from_x, masking.end.y - top, depth)), _wall_material)
	var last_x: float = lane_center_x(NEIGHBOUR_LANES + 1) + masking.end.x
	_box("CurtainRight", AABB(Vector3(last_x, top, z0), Vector3(right_x - last_x, masking.end.y - top, depth)), _wall_material)
	for number: int in range(1, NEIGHBOUR_LANES + 2):
		_label("LaneNumber%d" % number, str(number), Vector3(lane_center_x(number) + masking.get_center().x, masking.end.y + 0.45, masking.end.z + 0.01), 0.0, 160)


# --- Furniture and lights -------------------------------------------------------------------------

func _build_furniture() -> void:
	var settee: AABB = _prop_or(&"bowler_settee", FALLBACK_SETTEE)
	var console: AABB = _prop_or(&"scoring_console", FALLBACK_CONSOLE)
	var monitor: AABB = _prop_or(&"scoring_monitor", FALLBACK_MONITOR)
	var upholstery: StandardMaterial3D = _material(Color(0.45, 0.1, 0.12), 0.8)
	var screen: StandardMaterial3D = _material(Color(0.05, 0.08, 0.14), 0.3)
	screen.emission_enabled = true
	screen.emission = Color(0.08, 0.16, 0.32)
	# The other pairs' settee, console and monitor, like the playable pair's (Track 2).
	for pair_first: int in range(3, NEIGHBOUR_LANES + 2, 2):
		var dx: float = lane_center_x(pair_first)
		_box("Settee%d" % pair_first, AABB(settee.position + Vector3(dx, 0.0, 0.0), Vector3(settee.size.x, 0.45, settee.size.z)), upholstery)
		_box("SetteeBack%d" % pair_first, AABB(settee.position + Vector3(dx, 0.45, settee.size.z - 0.15), Vector3(settee.size.x, settee.size.y - 0.45, 0.15)), upholstery)
		_box("Console%d" % pair_first, AABB(console.position + Vector3(dx, 0.0, 0.0), console.size), _dark_material)
		_visual("Monitor%d" % pair_first, AABB(monitor.position + Vector3(dx, 0.0, 0.0), monitor.size), screen)
		_label("MonitorText%d" % pair_first, "LANES %d - %d" % [pair_first, pair_first + 1], Vector3(monitor.get_center().x + dx, monitor.get_center().y, monitor.end.z + 0.01), 0.0, 72)
	# House ball rack on the left wall and a front counter on the right of the entrance.
	var rack: AABB = AABB(Vector3(left_x, 0.0, front_z - 3.2), Vector3(0.45, 1.1, 2.4))
	_box("HouseBallRack", rack, _material(Color(0.25, 0.25, 0.28), 0.6))
	var colors: Array[Color] = [Color(0.7, 0.1, 0.1), Color(0.1, 0.3, 0.75), Color(0.15, 0.55, 0.2), Color(0.5, 0.15, 0.6), Color(0.85, 0.55, 0.1), Color(0.1, 0.1, 0.1)]
	for i: int in colors.size():
		var ball: MeshInstance3D = MeshInstance3D.new()
		ball.name = "HouseBall%d" % i
		var sphere: SphereMesh = SphereMesh.new()
		sphere.radius = BowlingBall.RADIUS_M
		sphere.height = BowlingBall.RADIUS_M * 2.0
		sphere.material = _material(colors[i], 0.25)
		ball.mesh = sphere
		add_child(ball)
		ball.position = Vector3(rack.get_center().x, rack.end.y + BowlingBall.RADIUS_M, rack.position.z + 0.25 + float(i) * 0.37)
	var counter_x: float = (customer_floor.end.x + right_x) * 0.5 + 1.4
	_box("FrontCounter", AABB(Vector3(counter_x, 0.0, front_z - 1.6), Vector3(minf(2.0, right_x - counter_x - 0.1), 1.05, 0.6)), _material(Color(0.35, 0.22, 0.12), 0.5))
	# Two tables with stools on the concourse.
	for i: int in 2:
		var center: Vector3 = Vector3(customer_floor.get_center().x + 1.0 + float(i) * 2.2, 0.0, (customer_floor.end.z + front_z) * 0.5 - 0.3)
		_cylinder("Table%d" % i, center, 0.45, 0.75, _material(Color(0.6, 0.6, 0.62), 0.4))
		for k: int in 3:
			var angle: float = TAU * float(k) / 3.0
			_cylinder("Stool%d_%d" % [i, k], center + Vector3(cos(angle) * 0.75, 0.0, sin(angle) * 0.75), 0.18, 0.5, upholstery)


func _build_lights() -> void:
	var fixture: StandardMaterial3D = _material(Color(1.0, 0.97, 0.9), 0.5)
	fixture.emission_enabled = true
	fixture.emission = Color(1.0, 0.96, 0.88)
	fixture.emission_energy_multiplier = 1.5
	var spots: Array[Vector3] = []
	for x: float in [1.0, 4.0, 7.0]:
		spots.append(Vector3(x, CEILING_Y, 7.0))
		spots.append(Vector3(x, CEILING_Y, 11.5))
	for number: int in range(2, NEIGHBOUR_LANES + 2):
		for z: float in [2.0, -6.0, -13.0]:
			spots.append(Vector3(lane_center_x(number), CEILING_Y, z))
	spots.append(Vector3(-1.75, CEILING_Y, -8.0))
	for x: float in [-1.5, 2.5, 6.0]:
		spots.append(Vector3(x, CEILING_Y, -23.5))
	for i: int in spots.size():
		var at: Vector3 = spots[i]
		_visual("CeilingLight%d" % i, AABB(at + Vector3(-0.3, -0.04, -0.3), Vector3(0.6, 0.04, 0.6)), fixture)
		var lamp: OmniLight3D = OmniLight3D.new()
		lamp.name = "Lamp%d" % i
		lamp.position = at + Vector3(0.0, -0.4, 0.0)
		lamp.omni_range = 7.5
		lamp.light_energy = 0.9
		add_child(lamp)


# --- Geometry helpers -------------------------------------------------------------------------------

## A box with a matching WORLD collider.
func _box(part: String, box: AABB, material: StandardMaterial3D) -> StaticBody3D:
	var body: StaticBody3D = StaticBody3D.new()
	body.name = part
	body.collision_layer = PhysicsLayers.WORLD
	body.collision_mask = 0
	add_child(body)
	body.position = box.get_center()
	var shape: CollisionShape3D = CollisionShape3D.new()
	var box_shape: BoxShape3D = BoxShape3D.new()
	box_shape.size = box.size
	shape.shape = box_shape
	body.add_child(shape)
	var mesh_instance: MeshInstance3D = MeshInstance3D.new()
	mesh_instance.name = part + "Mesh"
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = box.size
	mesh.material = material
	mesh_instance.mesh = mesh
	body.add_child(mesh_instance)
	return body


## A box without a collider: only for parts out of reach or flush with a collider (door glass,
## frames, screens, light fixtures).
func _visual(part: String, box: AABB, material: StandardMaterial3D) -> MeshInstance3D:
	var mesh_instance: MeshInstance3D = MeshInstance3D.new()
	mesh_instance.name = part
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = box.size
	mesh.material = material
	mesh_instance.mesh = mesh
	add_child(mesh_instance)
	mesh_instance.position = box.get_center()
	return mesh_instance


func _cylinder(part: String, base: Vector3, radius: float, height: float, material: StandardMaterial3D) -> void:
	var body: StaticBody3D = StaticBody3D.new()
	body.name = part
	body.collision_layer = PhysicsLayers.WORLD
	body.collision_mask = 0
	add_child(body)
	body.position = base + Vector3(0.0, height * 0.5, 0.0)
	var shape: CollisionShape3D = CollisionShape3D.new()
	var cylinder_shape: CylinderShape3D = CylinderShape3D.new()
	cylinder_shape.radius = radius
	cylinder_shape.height = height
	shape.shape = cylinder_shape
	body.add_child(shape)
	var mesh_instance: MeshInstance3D = MeshInstance3D.new()
	var mesh: CylinderMesh = CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.material = material
	mesh_instance.mesh = mesh
	body.add_child(mesh_instance)


func _label(part: String, text: String, at: Vector3, yaw: float, size: int) -> void:
	var label: Label3D = Label3D.new()
	label.name = part
	label.text = text
	label.font_size = size
	label.pixel_size = 0.004
	label.modulate = Color(0.95, 0.92, 0.85)
	label.outline_size = 8
	add_child(label)
	label.position = at
	label.rotation = Vector3(0.0, yaw, 0.0)


func _make_materials() -> void:
	_wall_material = _material(Color(0.62, 0.58, 0.52), 0.9)
	_floor_material = _material(Color(0.33, 0.34, 0.36), 0.85)
	# The concourse carpet continues Track 2's customer floor.
	_carpet_material = _material(_prop_color(&"customer_floor", Color(0.36, 0.22, 0.45)), 0.95)
	_dark_material = _material(Color(0.12, 0.12, 0.14), 0.9)


func _prop_color(prop: StringName, fallback: Color) -> Color:
	var node: Node3D = ComponentRegistry.prop_node(prop)
	if node == null:
		return fallback
	var meshes: Array[Node] = node.find_children("*", "MeshInstance3D", true, false)
	if node is MeshInstance3D:
		meshes.append(node)
	for child: Node in meshes:
		var mesh: MeshInstance3D = child as MeshInstance3D
		var material: StandardMaterial3D = mesh.get_active_material(0) as StandardMaterial3D if mesh.mesh != null else null
		if material != null:
			return material.albedo_color
	return fallback


func _prop_or(prop: StringName, fallback: AABB) -> AABB:
	var box: AABB = ServiceAisle.prop_aabb(prop)
	return box if box.size != Vector3.ZERO else fallback


static func _material(color: Color, roughness: float) -> StandardMaterial3D:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = roughness
	return material


static func _subtree(root: Node) -> Array[Node]:
	var nodes: Array[Node] = [root]
	nodes.append_array(root.find_children("*", "", true, false))
	return nodes
