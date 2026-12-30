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
## - Lane 1 hosts the player's deliveries. MachinePairAssembly fits the
##   handed pits, locking bolts and controls on both pairs. LaneController
##   owns four independent simulations with one accelerator link per pair.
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
## Every neighbouring lane's scenery root (its lane and machine models): a tool is never put down
## on them (HandGrab.put_down_refusal).
const SCENERY_GROUP: StringName = &"center_scenery"
## The playable lane's pair partner (LaneController.LANE_NUMBERS[PARTNER]).
const PARTNER_LANE: int = 2
const PARTNER_PARTS: Array[StringName] = [&"nexgen.stop_run_switch", &"nexgen.reset_button", &"nexgen.set_button", &"controls.mechanic_stop_switch", &"elevator.trouble_light"]
const PAIR_PITCH_M: float = MachinePairAssembly.PAIR_PITCH_M
const LANE_PITCH_M: float = PAIR_PITCH_M / 2.0
const PARTNER_SPACING_M: float = MachinePairAssembly.PARTNER_SPACING_M
const NEIGHBOUR_LANES: int = 3
const CEILING_Y: float = 4.45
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
## The partner lane's registered parts: component id -> its node in lane 2's machine.
var assemblies: Array[MachinePairAssembly] = []
var machines: Array[Node3D] = []
var pin_lights: Array[SpotLight3D] = []
var pin_strips: Array[MeshInstance3D] = []
## The two red lamps on each masking unit: first throw, second throw, mechanic or off.
var ball_lights: BallLights = null
var lighting: CenterLighting = null
var fitout: CenterFitout = null

const Finishes = preload("res://scripts/game/center_finishes.gd")
const Surfaces = preload("res://scripts/game/surface_library.gd")
var _finishes: Finishes
var _dark_material: StandardMaterial3D = null
var _scoreboard: Label3D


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
		# The two outside faces retain the full width of the imported frame.
		machine_max_x = -machine.position.x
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
	right_x = center_for_index(NEIGHBOUR_LANES) + machine_max_x + RIGHT_CLEARANCE_M


## Zero-based for the deck, safety lookup and scenery. The parent of the
## lane, its pins and the pinsetter gets one rigid transform.
static func center_for_index(index: int) -> float:
	return MachinePairAssembly.center(index)


static func nearest_index(x: float) -> int:
	for i: int in NEIGHBOUR_LANES:
		if x < (center_for_index(i) + center_for_index(i + 1)) * 0.5:
			return i
	return NEIGHBOUR_LANES


## One-based lane number, including the playable lane.
func lane_center_x(number: int) -> float:
	return center_for_index(number - 1)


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

## Gap N sits between lanes N and N + 1. Only gaps within a pair contain an accelerator.
static func shares_accelerator(gap: int) -> bool:
	return gap >= 1 and gap <= NEIGHBOUR_LANES and gap % 2 == 1


func _build_neighbours() -> void:
	for number: int in range(2, NEIGHBOUR_LANES + 2):
		var root: Node3D = Node3D.new()
		root.name = "Lane%d" % number
		root.position.x = lane_center_x(number)
		root.add_to_group(SCENERY_GROUP)
		add_child(root)
		var lane: Node3D = _auxiliary_asset("lane", root, number)
		_finishes.dress(lane)
		MachinePairAssembly.fit_lane(lane, number % 2 == 0)
		machines.append(_auxiliary_asset("pinsetter", root, number))
		neighbours.append(root)


## Complete each pair once the lane 01 animation paths have been bound.
func mount_pairs(playable: Node3D) -> void:
	machines.push_front(playable)
	for index: int in range(0, machines.size(), 2):
		var assembly := MachinePairAssembly.new()
		assembly.assemble(index + 1, machines[index], machines[index + 1])
		assemblies.append(assembly)
	# The registry and the guards are complete once every lane has been mounted.
	fitout.dress_machines.call_deferred()


func partner_node(component_id: StringName) -> Node3D:
	return ComponentRegistry.node_of(ComponentRegistry.instance_id(component_id, PARTNER_LANE))


## Register the unchanged glTF hierarchy before the shared equipment
## and right-hand panel controls move into place.
func _auxiliary_asset(asset: String, parent: Node3D, number: int) -> Node3D:
	var packed: PackedScene = load("res://assets/models/%s.glb" % asset) as PackedScene
	var root: Node3D = packed.instantiate() as Node3D
	root.name = asset.capitalize().replace(" ", "")
	Surfaces.dress(root)
	for node: Node in _subtree(root):
		if asset != "pinsetter" and (node is AnimationPlayer or node is AnimationTree):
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
	ComponentRegistry.register_scene(root, asset, true, number)
	return root


# --- Floors ---------------------------------------------------------------------------------------

func _build_floors() -> void:
	var top: float = customer_floor.end.y
	var mech_top: float = mechanic_floor.end.y
	var inner_x: float = aisle.inner_x if aisle != null else -0.92437
	var last_center: float = lane_center_x(NEIGHBOUR_LANES + 1)
	# Concourse: behind the customer floor, and beside it on the right.
	_floor("ConcourseFront", Rect2(left_x, customer_floor.end.z, right_x - left_x, front_z - customer_floor.end.z), top, _finishes.carpet)
	_floor("ConcourseRight", Rect2(customer_floor.end.x, customer_floor.position.z, right_x - customer_floor.end.x, customer_floor.size.z), top, _finishes.carpet)
	# Between the approaches (the foul line to the customer floor), at the approaches' level.
	var approach_z: float = 0.0
	var approach_len: float = customer_floor.position.z - approach_z
	_floor("ApproachGapLeft", Rect2(inner_x, approach_z, -approach_half_x - inner_x, approach_len), top, _finishes.maple)
	for number: int in range(1, NEIGHBOUR_LANES + 1):
		var from_x: float = lane_center_x(number) + approach_half_x
		var to_x: float = lane_center_x(number + 1) - approach_half_x
		if shares_accelerator(number):
			# The return runs below a flush panel and rises through the
			# opening under its hood. Do not cast a slab across that path.
			var axis := (from_x + to_x) * 0.5
			var rack := ComponentRegistry.node_of(ComponentRegistry.mounted_id(&"lane.ball_rack", number))
			var edge := rack.global_position.z
			_floor("ApronLeft%d" % number, Rect2(from_x, approach_z, axis - 0.11 - from_x, edge), top, _finishes.maple)
			_floor("ApronRight%d" % number, Rect2(axis + 0.11, approach_z, to_x - axis - 0.11, edge), top, _finishes.maple)
			_floor("ApronRear%d" % number, Rect2(from_x, edge, to_x - from_x, approach_len - edge), top, _finishes.maple)
		else:
			_floor("ApproachGap%d" % number, Rect2(from_x, approach_z, to_x - from_x, approach_len), top, _finishes.maple)
	_floor("ApproachGapRight", Rect2(last_center + approach_half_x, approach_z, right_x - last_center - approach_half_x, approach_len), top, _finishes.maple)
	# Beside the lanes, from the masking units to the foul line: capping between lanes, the strip
	# by the aisle guard, the right side walkway.
	var lane_len: float = approach_z - masking.end.z
	_floor("LaneStripLeft", Rect2(inner_x, masking.end.z, -gutter_outer_x - inner_x, lane_len), top, _finishes.capping)
	for number: int in range(1, NEIGHBOUR_LANES + 1):
		var from_x: float = lane_center_x(number) + gutter_outer_x
		if shares_accelerator(number):
			var cap_start: float = lane_center_x(number) + PARTNER_SPACING_M - capping_end_x
			_floor("ReturnEdge%d" % number, Rect2(from_x, masking.end.z, cap_start - from_x, lane_len), capping_top_y, _finishes.capping)
			from_x = lane_center_x(number) + capping_end_x
		var to_x: float = lane_center_x(number + 1) - gutter_outer_x
		_floor("LaneDivider%d" % number, Rect2(from_x, masking.end.z, to_x - from_x, lane_len), capping_top_y, _finishes.capping)
	var walkway_x: float = last_center + gutter_outer_x
	_floor("SideWalkwayRight", Rect2(walkway_x, masking.end.z, right_x - walkway_x, lane_len), top, _finishes.carpet)
	# Machine room: the mechanic floor's continuation under the neighbours' machines and a bay
	# beside the last machine.
	_floor("MachineRoomRight", Rect2(mechanic_floor.end.x, rear_z, right_x - mechanic_floor.end.x, mechanic_floor.end.z - rear_z), mech_top, _finishes.floor_material)
	# One continuous service floor below the pits and both junctions. Keep
	# the void above it between the mask and the catwalk clear for descent.
	var bay_x: float = -gutter_outer_x
	_floor("MachineBay", Rect2(bay_x, mechanic_floor.end.z, right_x - bay_x, masking.position.z - mechanic_floor.end.z), mech_top - 0.002, _finishes.floor_material)
	# Safety slab under everything.
	var whole: AABB = interior()
	_box("SafetySlab", AABB(Vector3(whole.position.x - WALL_M, SAFETY_SLAB_TOP_Y - SLAB_M, whole.position.z - WALL_M),
		Vector3(whole.size.x + 2.0 * WALL_M, SLAB_M, whole.size.z + 2.0 * WALL_M)), _dark_material)


## A floor slab whose top is at `top_y` over `area` (x, z).
func _floor(part: String, area: Rect2, top_y: float, material: Material) -> void:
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
	_box("WallLeftConcourse", AABB(Vector3(left_x - WALL_M, bottom, aisle_front), Vector3(WALL_M, height, front_z - aisle_front)), _finishes.wall)
	_box("WallLeftMachineRoom", AABB(Vector3(machine_room_left_x - WALL_M, bottom, rear_z), Vector3(WALL_M, height, mechanic_floor.end.z + WALL_M - rear_z)), _finishes.wall)
	_box("WallLeftReturn", AABB(Vector3(machine_room_left_x - WALL_M, bottom, mechanic_floor.end.z), Vector3(left_x - WALL_M - machine_room_left_x + WALL_M, height, WALL_M)), _finishes.wall)
	_box("WallRight", AABB(Vector3(right_x, bottom, rear_wall.position.z), Vector3(WALL_M, height, front_z + WALL_M - rear_wall.position.z)), _finishes.wall)
	_box("WallFront", AABB(Vector3(left_x - WALL_M, bottom, front_z), Vector3(right_x + WALL_M - left_x + WALL_M, height, WALL_M)), _finishes.wall)
	# Rear: Track 2's wall, raised to the ceiling and continued to the right wall.
	_box("WallRearTop", AABB(Vector3(rear_wall.position.x, rear_wall.end.y, rear_wall.position.z), Vector3(rear_wall.size.x, CEILING_Y - rear_wall.end.y, rear_wall.size.z)), _finishes.wall)
	_box("WallRearRight", AABB(Vector3(rear_wall.end.x, bottom, rear_wall.position.z), Vector3(right_x - rear_wall.end.x, height, rear_wall.size.z)), _finishes.wall)
	_box("Ceiling", AABB(Vector3(machine_room_left_x - WALL_M, CEILING_Y, rear_wall.position.z), Vector3(right_x + WALL_M - machine_room_left_x + WALL_M, SLAB_M, front_z + WALL_M - rear_wall.position.z)), _finishes.ceiling)
	# The entrance: double glass doors in the front wall (closed; scenery).
	var door_x: float = (customer_floor.end.x + right_x) * 0.5
	var glass: StandardMaterial3D = _material(Color(0.62, 0.65, 0.62, 0.30), 0.08)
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
	_box("CurtainHeader", AABB(Vector3(left_x, masking.end.y, z0), Vector3(right_x - left_x, CEILING_Y - masking.end.y, depth)), _finishes.header)
	for number: int in range(1, NEIGHBOUR_LANES + 1):
		var from_x: float = lane_center_x(number) + masking.end.x
		var to_x: float = lane_center_x(number + 1) + masking.position.x
		_box("CurtainPillar%d" % number, AABB(Vector3(from_x, top, z0), Vector3(to_x - from_x, masking.end.y - top, depth)), _finishes.header)
	var last_x: float = lane_center_x(NEIGHBOUR_LANES + 1) + masking.end.x
	_box("CurtainRight", AABB(Vector3(last_x, top, z0), Vector3(right_x - last_x, masking.end.y - top, depth)), _finishes.header)


# --- Furniture and lights -------------------------------------------------------------------------

func _build_furniture() -> void:
	var settee: AABB = _prop_or(&"bowler_settee", FALLBACK_SETTEE)
	var console: AABB = _prop_or(&"scoring_console", FALLBACK_CONSOLE)
	var monitor: AABB = _prop_or(&"scoring_monitor", FALLBACK_MONITOR)
	var upholstery: Material = _finishes.upholstery
	var screen: StandardMaterial3D = Finishes.luminous(Color("16181a"), 0.5)
	screen.roughness = 0.42
	var face: Vector3 = Vector3(monitor.get_center().x, monitor.position.y + 0.35, monitor.end.z + 0.008)
	var body: Vector3 = Vector3(monitor.size.x, 0.70, 0.10)
	for first: int in range(1, NEIGHBOUR_LANES + 2, 2):
		var at: Vector3 = face + Vector3.RIGHT * lane_center_x(first)
		var rod_height: float = CEILING_Y - at.y - 0.34
		_trim("MonitorSupport", Vector3(at.x, CEILING_Y - rod_height * 0.5, at.z - 0.05), Vector3(0.045, rod_height, 0.045), _dark_material)
		if first != 1:
			_trim("Monitor", at - Vector3.BACK * 0.06, body, _dark_material)
		_trim("MonitorFace", at, Vector3(1.16, 0.62, 0.008), screen)
		_sign("DisplayTitle", "LANES    %02d    /    %02d" % [first, first + 1], at + Vector3(0.0, 0.159, 0.01), 0, 27, Color("b8ad93"))
		_trim("DisplayRule", at + Vector3(0.0, 0.066, 0.005), Vector3(1.04, 0.004, 0.002), Finishes.luminous(Color("8a3a2d"), 0.9))
		var line: Label3D = _label("DisplayText", "OPEN BOWLING", at + Vector3(0.0, -0.088, 0.01), 0, 29)
		line.outline_size = 0
		if first == 1:
			_scoreboard = line
	EventBus.delivery_recorded.connect(_update_scoreboard.unbind(6))
	EventBus.game_started.connect(_update_scoreboard)
	EventBus.lane_reset.connect(_update_scoreboard)
	_update_scoreboard()
	# The other pairs' settee, console and monitor, like the playable pair's (Track 2).
	for pair_first: int in range(3, NEIGHBOUR_LANES + 2, 2):
		var dx: float = lane_center_x(pair_first)
		_box("Settee%d" % pair_first, AABB(settee.position + Vector3(dx, 0.0, 0.0), Vector3(settee.size.x, 0.45, settee.size.z)), upholstery)
		_box("SetteeBack%d" % pair_first, AABB(settee.position + Vector3(dx, 0.45, settee.size.z - 0.15), Vector3(settee.size.x, settee.size.y - 0.45, 0.15)), upholstery)
		_box("Console%d" % pair_first, AABB(console.position + Vector3(dx, 0.0, 0.0), console.size), _dark_material)
	# House ball rack on the left wall and a front counter on the right of the entrance.
	var rack: AABB = AABB(Vector3(left_x, 0.0, front_z - 3.2), Vector3(0.45, 1.1, 2.4))
	_box("HouseBallRack", rack, _finishes.cabinet)
	var colors: Array[Color] = [Color("7a1f1a"), Color("1d2c44"), Color("24402e"), Color("141416"), Color("8a4a18"), Color("55575a")]
	for i: int in colors.size():
		var ball: MeshInstance3D = MeshInstance3D.new()
		ball.name = "HouseBall%d" % i
		var sphere: SphereMesh = SphereMesh.new()
		sphere.radius = BowlingBall.RADIUS_M
		sphere.height = BowlingBall.RADIUS_M * 2.0
		sphere.material = _polished(colors[i])
		ball.mesh = sphere
		add_child(ball)
		ball.position = Vector3(rack.get_center().x, rack.end.y + BowlingBall.RADIUS_M, rack.position.z + 0.25 + float(i) * 0.37)
	var counter_x: float = (customer_floor.end.x + right_x) * 0.5 + 1.4
	_box("FrontCounter", AABB(Vector3(counter_x, 0.0, front_z - 1.6), Vector3(minf(2.0, right_x - counter_x - 0.1), 1.05, 0.6)), _finishes.cabinet)
	# Two tables with stools on the concourse.
	for i: int in 2:
		var center: Vector3 = Vector3(customer_floor.get_center().x + 1.0 + float(i) * 2.2, 0.0, (customer_floor.end.z + front_z) * 0.5 - 0.3)
		_cylinder("Table%d" % i, center, 0.45, 0.75, _finishes.cabinet)
		for k: int in 3:
			var angle: float = TAU * float(k) / 3.0
			_cylinder("Stool%d_%d" % [i, k], center + Vector3(cos(angle) * 0.75, 0.0, sin(angle) * 0.75), 0.18, 0.5, upholstery)


func _update_scoreboard() -> void:
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null or lane.scoring == null:
		return
	var label: String = "FINAL" if lane.scoring.is_complete() else "FRAME  %02d" % lane.scoring.current_frame()
	_scoreboard.text = "%s     •     %03d" % [label, lane.scoring.total()]


func dress_pins(deck: PinDeck) -> void:
	_finishes.dress(deck)


## Keep the deck light, its luminous strip and its reflected light in sync. The
## four strips share a material, so darken just this one with a local override.
func set_pin_light(number: int, lit: bool) -> void:
	var index := number - 1
	if pin_lights[index].visible == lit:
		return
	pin_lights[index].visible = lit
	pin_strips[index].material_override = null if lit else _dark_material
	_finishes.set_pin_light(index, lit)


## The masking wall's fittings, the lamp over each rack of pins, and then every other light and sign.
func _build_lights() -> void:
	var ice: StandardMaterial3D = Finishes.luminous(Color("fff4e2"), 2.4)
	var lane_z: float = masking.end.z
	var middle_x: float = (right_x + left_x) * 0.5
	var width: float = right_x - left_x
	_trim("Fascia", Vector3(middle_x, masking.end.y + 0.06, lane_z + 0.04), Vector3(width, 0.13, 0.10), _finishes.structure)
	if aisle != null:
		var mid: float = lane_z + (customer_floor.position.z - lane_z) * 0.5
		_trim("AisleCap", Vector3(aisle.inner_x - 0.02, ServiceAisle.GUARD_HEIGHT_M, mid), Vector3(0.06, 0.021, customer_floor.position.z - lane_z), _finishes.rail)
		_box("AccessHeader", AABB(Vector3(aisle.outer_x, 2.08, lane_z), Vector3(masking.position.x - aisle.outer_x, 0.32, 0.08)), _finishes.structure)
	var lamp_places: Array[Vector3] = []
	# The bottom right corner of the panel, a hand's width in from the pillar and clear of the luminous strip.
	var lamp_corner := Vector2(masking.end.x - 0.06 - BallLights.HUNG_M.x * 0.5, masking.position.y + 0.095 + BallLights.HUNG_M.y * 0.5)
	for number: int in range(1, NEIGHBOUR_LANES + 2):
		var x: float = lane_center_x(number)
		lamp_places.append(Vector3(x + lamp_corner.x, lamp_corner.y, lane_z))
		var strip := _trim("DeckStrip", Vector3(x + masking.get_center().x, masking.position.y + 0.035, lane_z + 0.008), Vector3(masking.size.x - 0.05, 0.035, 0.014), ice)
		pin_strips.append(strip)
		_trim("CappingInlay", Vector3(x + 0.81, capping_top_y + 0.001, lane_z * 0.5), Vector3(0.012, 0.002, -lane_z), _finishes.rail)
		# A low, shadowed light keeps the feet of the pins in contact with the deck.
		var deck_light: SpotLight3D = _key(Vector3(x, 0.52, -17.64), Vector3(x, 0.11, -18.66), Color("fff6ea"), 0.9)
		deck_light.spot_range = 2.2
		deck_light.spot_angle = 43.0
		deck_light.shadow_bias = 0.022
		deck_light.light_specular = 0.1
		pin_lights.append(deck_light)
	ball_lights = BallLights.new()
	add_child(ball_lights)
	ball_lights.build(lamp_places)
	for index: int in 10:
		_trim("CeilingBeam", Vector3(middle_x, CEILING_Y - 0.09, 13.45 - float(index) * 4.3), Vector3(width, 0.18, 0.10), _finishes.structure)
	lighting = CenterLighting.new()
	add_child(lighting)
	lighting.build(self)
	fitout = CenterFitout.new()
	add_child(fitout)
	fitout.build(self)


func structure() -> Material:
	return _finishes.structure


func _key(at: Vector3, target: Vector3, tint: Color, power: float) -> SpotLight3D:
	var lamp: SpotLight3D = SpotLight3D.new()
	lamp.position = at
	lamp.light_color = tint
	lamp.light_energy = power
	lamp.spot_range = 7.5
	lamp.spot_angle = 51.0
	lamp.spot_angle_attenuation = 0.7
	lamp.shadow_enabled = true
	lamp.shadow_bias = 0.04
	lamp.shadow_blur = 1.6
	add_child(lamp)
	lamp.look_at(target)
	return lamp


func _trim(part: String, center: Vector3, size: Vector3, material: Material) -> MeshInstance3D:
	var detail: MeshInstance3D = _visual(part, AABB(center - size * 0.5, size), material)
	detail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return detail


func _sign(part: String, text: String, at: Vector3, yaw: float, size: int, tint: Color) -> void:
	var sign: Label3D = _label(part, text, at, yaw, size)
	sign.outline_size = 0
	sign.modulate = tint
	sign.shaded = false


# --- Geometry helpers -------------------------------------------------------------------------------

## A box with a matching WORLD collider.
func _box(part: String, box: AABB, material: Material) -> StaticBody3D:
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
func _visual(part: String, box: AABB, material: Material) -> MeshInstance3D:
	var mesh_instance: MeshInstance3D = MeshInstance3D.new()
	mesh_instance.name = part
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = box.size
	mesh.material = material
	mesh_instance.mesh = mesh
	add_child(mesh_instance)
	mesh_instance.position = box.get_center()
	return mesh_instance


func _cylinder(part: String, base: Vector3, radius: float, height: float, material: Material) -> void:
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


func _label(part: String, text: String, at: Vector3, yaw: float, size: int) -> Label3D:
	var label: Label3D = Label3D.new()
	label.name = part
	label.font = CenterFitout.BOLD_FACE
	label.text = text
	label.font_size = size
	label.pixel_size = 0.004
	label.modulate = Color(0.95, 0.92, 0.85)
	label.outline_size = 8
	add_child(label)
	label.position = at
	label.rotation = Vector3(0.0, yaw, 0.0)
	return label


func _make_materials() -> void:
	_finishes = Finishes.new(masking)
	_dark_material = Finishes.solid(Color("222325"), 0.82)
	var lane: BowlingLane = get_parent() as BowlingLane
	if lane != null:
		_finishes.dress(lane.lane_root)
		_finishes.dress(lane.environment_root)
	if aisle != null:
		for mesh: MeshInstance3D in aisle.find_children("*", "MeshInstance3D", true, false):
			match String(mesh.get_parent().name):
				"AisleGuard", "CatwalkSill": mesh.material_override = _finishes.guard
				"AisleSideWall": mesh.material_override = _finishes.wall
				"AisleRamp", "AisleFloor": mesh.material_override = _finishes.floor_material


func _prop_or(prop: StringName, fallback: AABB) -> AABB:
	var box: AABB = ServiceAisle.prop_aabb(prop)
	return box if box.size != Vector3.ZERO else fallback


## Urethane balls are polished: a hard, clear coat over the colour.
static func _polished(color: Color) -> StandardMaterial3D:
	var material: StandardMaterial3D = _material(color, 0.35)
	material.clearcoat_enabled = true
	material.clearcoat = 1.0
	material.clearcoat_roughness = 0.04
	return material


static func _material(color: Color, roughness: float) -> StandardMaterial3D:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = roughness
	return material


static func _subtree(root: Node) -> Array[Node]:
	var nodes: Array[Node] = [root]
	nodes.append_array(root.find_children("*", "", true, false))
	return nodes
