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
##   to NEIGHBOUR_LANES + 1 stand to its right: copies of Track 2's lane and pinsetter models at
##   rest, with their component and prop tags and their animations removed, so the interaction
##   ray, the registry, the sensors and the highlights never see them. They have no ball, no cycle
##   and no physical pins (their pins are meshes without bodies).
## - Lane 2 is the playable lane's GS-X pair partner (docs/adr/0005, 0006): LaneController's
##   LanePair simulates it. Its Nexgen STOP/RUN switch, RESET button, diagnostic display and
##   trouble light (PARTNER_PARTS) are registered as scene instances (ComponentRegistry
##   .register_instance, "<id>@2") so the player can operate and read them; the rest of its
##   machine stays scenery. Lanes 3 and 4 are the next pair, scenery only (not simulated).
## - Each odd lane owns the accelerator on its right. Scenery copies on even lanes
##   omit that accelerator, its leads and its outlet track, keeping their own pits.
## - One Safety Power Controller serves a lane pair (bb_om_47_902005_gbr p.12, p.15) and its beam
##   spans the pair: the pinsetter model carries one, so the copies on the even lanes free theirs
##   (safety_controller.assembly with the LEDs, buttons, photosensor restart box and photo sensor
##   housings, all under it in the sidecar). The odd lanes keep it: lane 1's is the playable pair's
##   (gameplay_assumption for the odd lane, from OM p.16 item 14: the photosensor restart button is
##   "typically located on the back of the odd lane pinsetter").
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
## The partner machine's parts the player operates or reads (see the header).
const PARTNER_PARTS: Array[StringName] = [&"nexgen.stop_run_switch", &"nexgen.reset_button", &"nexgen.diagnostic_display", &"elevator.trouble_light"]
const SAFETY_CONTROLLER: String = "safety_controller.assembly"
## Fixed building bays. From the rear aisle +X points left. A pair's odd
## lane stays on its bay datum, and the even lane moves towards it.
const LANE_PITCH_M: float = 2.0
const PAIR_PITCH_M: float = 2.0 * LANE_PITCH_M
## The odd pit floor ends 1.14 m from centre. At 1.94 m the opposite
## kickback (0.7886 m from centre) clears it by just over 11 mm.
const PARTNER_SPACING_M: float = 1.94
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
var partner_parts: Dictionary = {}

const Finishes = preload("res://scripts/game/center_finishes.gd")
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
	right_x = float(NEIGHBOUR_LANES) * LANE_PITCH_M + machine_max_x + RIGHT_CLEARANCE_M


## Zero-based for the deck, safety lookup and scenery. The parent of the
## lane, its pins and the pinsetter gets one rigid transform.
static func center_for_index(index: int) -> float:
	return floori(index * 0.5) * PAIR_PITCH_M + (PARTNER_SPACING_M if index % 2 else 0.0)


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
		var lane: Node3D = _scenery("lane", root)
		_finishes.dress(lane)
		# One rear walkway per lane pair (Track 2: half of a pair's walkway is drawn per lane), so the
		# even lanes' walkways would overlap their pair's.
		if number % 2 == 0:
			_free_component(lane, "lane.mechanic_walkway")
		var machine: Node3D = _scenery("pinsetter", root)
		if shares_accelerator(number - 1):
			_free_component(machine, SAFETY_CONTROLLER)
			# The GLB models an odd lane. Its AS cable and collision bodies are children
			# of the accelerator. The motor lead and track rods are siblings under
			# ball_return.assembly, along with the lane-specific pit and door we keep.
			_free_component(machine, "ball_accelerator.assembly")
			_free_component(machine, "wiring.ball_lift_cable")
			_free_component(machine, "ball_return.transition_track")
		preload("res://scripts/player/passage_fit.gd").apply(machine, number)
		if number == PARTNER_LANE:
			_register_partner(machine)
		_add_pins(root)
		neighbours.append(root)


## Registers the partner machine's PARTNER_PARTS as scene instances on a layer the interaction ray
## reads (their bodies are on WORLD, in PhysicsLayers.INTERACTION_MASK).
func _register_partner(machine: Node3D) -> void:
	partner_parts.clear()
	for node: Node in _subtree(machine):
		var id: String = _extras_id(node)
		if id.is_empty() or not PARTNER_PARTS.has(StringName(id)) or partner_parts.has(id) or not (node is Node3D):
			continue
		if not _is_component_node(node, id):
			continue
		var instance: StringName = ComponentRegistry.register_instance(node as Node3D, StringName(id), PARTNER_LANE)
		if not instance.is_empty():
			partner_parts[id] = node


## The partner machine's node of a component (null when it has none).
func partner_node(component_id: StringName) -> Node3D:
	var node: Variant = partner_parts.get(String(component_id))
	return node as Node3D if node is Node3D and is_instance_valid(node) else null


static func _extras_id(node: Node) -> String:
	if not node.has_meta(&"extras"):
		return ""
	var extras: Variant = node.get_meta(&"extras")
	return str((extras as Dictionary).get("component_id", "")) if extras is Dictionary else ""


## True for a component's own node (not one of its __col / __mesh_NN children, which carry the
## same extras): its parent names another component or none.
static func _is_component_node(node: Node, id: String) -> bool:
	var parent: Node = node.get_parent()
	return parent == null or _extras_id(parent) != id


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
			Pin.keep_stripes_visible(pin)
			# glTF import has already rotated the pin into Godot's Y-up frame.
			pin.position = headpin + Vector3(x, 0.0, -float(row) * PinDeck.ROW_SPACING_M)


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
	_floor("ConcourseFront", Rect2(left_x, customer_floor.end.z, right_x - left_x, front_z - customer_floor.end.z), top, _finishes.carpet)
	_floor("ConcourseRight", Rect2(customer_floor.end.x, customer_floor.position.z, right_x - customer_floor.end.x, customer_floor.size.z), top, _finishes.carpet)
	# Between the approaches (the foul line to the customer floor), at the approaches' level.
	var approach_z: float = 0.0
	var approach_len: float = customer_floor.position.z - approach_z
	_floor("ApproachGapLeft", Rect2(inner_x, approach_z, -approach_half_x - inner_x, approach_len), top, _finishes.maple)
	for number: int in range(1, NEIGHBOUR_LANES + 1):
		var from_x: float = lane_center_x(number) + approach_half_x
		var to_x: float = lane_center_x(number + 1) - approach_half_x
		_floor("ApproachGap%d" % number, Rect2(from_x, approach_z, to_x - from_x, approach_len), top, _finishes.maple)
	_floor("ApproachGapRight", Rect2(last_center + approach_half_x, approach_z, right_x - last_center - approach_half_x, approach_len), top, _finishes.maple)
	# Beside the lanes, from the masking units to the foul line: capping between lanes, the strip
	# by the aisle guard, the right side walkway.
	var lane_len: float = approach_z - masking.end.z
	_floor("LaneStripLeft", Rect2(inner_x, masking.end.z, -gutter_outer_x - inner_x, lane_len), top, _finishes.capping)
	for number: int in range(1, NEIGHBOUR_LANES + 1):
		var from_x: float = lane_center_x(number) + capping_end_x
		var to_x: float = lane_center_x(number + 1) - gutter_outer_x
		_floor("LaneDivider%d" % number, Rect2(from_x, masking.end.z, to_x - from_x, lane_len), capping_top_y, _finishes.capping)
	var walkway_x: float = last_center + capping_end_x
	_floor("SideWalkwayRight", Rect2(walkway_x, masking.end.z, right_x - walkway_x, lane_len), top, _finishes.carpet)
	# Machine room: the mechanic floor's continuation under the neighbours' machines and a bay
	# beside the last machine.
	_floor("MachineRoomRight", Rect2(mechanic_floor.end.x, rear_z, right_x - mechanic_floor.end.x, mechanic_floor.end.z - rear_z), mech_top, _finishes.floor_material)
	var bay_x: float = last_center + machine_max_x + 0.02
	_floor("MachineBayRight", Rect2(bay_x, mechanic_floor.end.z, right_x - bay_x, masking.position.z - mechanic_floor.end.z), mech_top, _finishes.floor_material)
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
	_box("CurtainHeader", AABB(Vector3(left_x, masking.end.y, z0), Vector3(right_x - left_x, CEILING_Y - masking.end.y, depth)), _finishes.header)
	for number: int in range(1, NEIGHBOUR_LANES + 1):
		var from_x: float = lane_center_x(number) + masking.end.x
		var to_x: float = lane_center_x(number + 1) + masking.position.x
		_box("CurtainPillar%d" % number, AABB(Vector3(from_x, top, z0), Vector3(to_x - from_x, masking.end.y - top, depth)), _finishes.header)
	var last_x: float = lane_center_x(NEIGHBOUR_LANES + 1) + masking.end.x
	_box("CurtainRight", AABB(Vector3(last_x, top, z0), Vector3(right_x - last_x, masking.end.y - top, depth)), _finishes.header)
	for number: int in range(1, NEIGHBOUR_LANES + 2):
		_sign("LaneNumber%d" % number, str(number), Vector3(lane_center_x(number) + masking.get_center().x, masking.get_center().y, masking.end.z + 0.012), 0.0, 180, Color("fff2d2"))


# --- Furniture and lights -------------------------------------------------------------------------

func _build_furniture() -> void:
	var settee: AABB = _prop_or(&"bowler_settee", FALLBACK_SETTEE)
	var console: AABB = _prop_or(&"scoring_console", FALLBACK_CONSOLE)
	var monitor: AABB = _prop_or(&"scoring_monitor", FALLBACK_MONITOR)
	var upholstery: StandardMaterial3D = _material(Color("87422e"), 0.8)
	var screen: StandardMaterial3D = Finishes.luminous(Color("092536"), 0.6)
	var face: Vector3 = Vector3(monitor.get_center().x, monitor.position.y + 0.35, monitor.end.z + 0.008)
	var body: Vector3 = Vector3(monitor.size.x, 0.70, 0.10)
	for first: int in range(1, NEIGHBOUR_LANES + 2, 2):
		var at: Vector3 = face + Vector3.RIGHT * lane_center_x(first)
		var rod_height: float = CEILING_Y - at.y - 0.34
		_trim("MonitorSupport", Vector3(at.x, CEILING_Y - rod_height * 0.5, at.z - 0.05), Vector3(0.045, rod_height, 0.045), _dark_material)
		if first != 1:
			_trim("Monitor", at - Vector3.BACK * 0.06, body, _dark_material)
		_trim("MonitorFace", at, Vector3(1.16, 0.62, 0.008), screen)
		_sign("DisplayTitle", "LANES    %02d    /    %02d" % [first, first + 1], at + Vector3(0.0, 0.159, 0.01), 0, 27, Color("60e7db"))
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


func _update_scoreboard() -> void:
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null or lane.scoring == null:
		return
	var label: String = "FINAL" if lane.scoring.is_complete() else "FRAME  %02d" % lane.scoring.current_frame()
	_scoreboard.text = "%s     •     %03d" % [label, lane.scoring.total()]


## Linear diffusers over the approaches and the lanes, pools of warm and cool light,
## a key over the shop and individual lights inside the four pin openings.
func _build_lights() -> void:
	var ivory: StandardMaterial3D = Finishes.luminous(Color("ffe2ab"), 2.4)
	var ice: StandardMaterial3D = Finishes.luminous(Color("d2f3ff"), 2.2)
	var aqua: StandardMaterial3D = Finishes.luminous(Color("3ad7ce"), 2.2)
	var shell: StandardMaterial3D = Finishes.solid(Color("273444"), 0.4, 0.35)
	var lane_z: float = masking.end.z
	var lane_depth: float = customer_floor.position.z - lane_z
	var mid: float = lane_z + lane_depth * 0.5
	var width: float = right_x - left_x
	var middle_x: float = (right_x + left_x) * 0.5
	# The masking wall is set back behind the illuminated fascia.
	_trim("Fascia", Vector3(middle_x, masking.end.y + 0.06, lane_z + 0.04), Vector3(width, 0.13, 0.10), shell)
	_trim("FasciaLiner", Vector3(middle_x, masking.end.y + 0.055, lane_z + 0.098), Vector3(width, 0.036, 0.012), ivory)
	_trim("LaneHeader", Vector3(middle_x, 3.43, lane_z + 0.045), Vector3(width, 0.045, 0.07), aqua)
	for x: float in [left_x + 0.025, right_x - 0.025]:
		_trim("WallWash", Vector3(x, 3.34, mid + 3.8), Vector3(0.04, 0.065, lane_depth + 7.6), ivory)
		_trim("Wainscot", Vector3(x, 1.30, mid + 3.8), Vector3(0.035, 0.024, lane_depth + 7.6), aqua)
	if aisle != null:
		_trim("AisleCap", Vector3(aisle.inner_x - 0.02, ServiceAisle.GUARD_HEIGHT_M, mid), Vector3(0.06, 0.021, lane_depth), shell)
		_trim("AisleRibbon", Vector3(aisle.inner_x + 0.003, 0.94, mid), Vector3(0.008, 0.018, lane_depth), aqua)
		var sx: float = (aisle.outer_x + aisle.inner_x) * 0.5
		_box("AccessHeader", AABB(Vector3(aisle.outer_x, 2.08, lane_z), Vector3(masking.position.x - aisle.outer_x, 0.32, 0.08)), shell)
		_sign("ServiceSign", "SERVICE   ↑", Vector3(sx, 2.24, lane_z + 0.09), 0.0, 46, Color("ffbd5d"))
		_sign("AisleSign", "←   MACHINE ROOM", Vector3(aisle.outer_x + 0.015, 1.92, 3.75), PI * 0.5, 48, Color("fff2d9"))
	# Lane centres and capping meet the four real pin openings.
	for number: int in range(1, NEIGHBOUR_LANES + 2):
		var x: float = lane_center_x(number)
		_trim("DeckStrip", Vector3(x + masking.get_center().x, masking.position.y + 0.035, lane_z + 0.008), Vector3(masking.size.x - 0.05, 0.035, 0.014), ice)
		_trim("CappingInlay", Vector3(x + 0.81, capping_top_y + 0.001, lane_z * 0.5), Vector3(0.012, 0.002, -lane_z), shell)
		# A low, shadowed light keeps the feet of the pins in contact with the deck.
		var deck_light: SpotLight3D = _key(Vector3(x, 0.52, -17.64), Vector3(x, 0.11, -18.66), Color("f5f9ff"), 0.60)
		deck_light.spot_range = 2.2
		deck_light.spot_angle = 43.0
		deck_light.shadow_bias = 0.022
		deck_light.light_specular = 0.1
		for z: float in [2.7, -1.6, -5.9, -10.2, -14.5]:
			var p: Vector3 = Vector3(x, CEILING_Y - 0.08, z)
			_trim("Track", p, Vector3(0.31, 0.12, 3.55), shell)
			_trim("Diffuser", p - Vector3.UP * 0.066, Vector3(0.15, 0.02, 3.46), ivory)
	# Cross members carry the fixtures across the entire ceiling.
	for index: int in 10:
		var z: float = 13.45 - float(index) * 4.3
		_trim("CeilingBeam", Vector3(middle_x, CEILING_Y - 0.09, z), Vector3(width, 0.18, 0.10), shell)
	for x: float in [0.0, 3.0, 6.0]:
		for z: float in [2.6, -3.4, -9.4, -14.6]:
			_lamp(Vector3(x, 3.5, z), Color("ffe1b5"), 1.05, 7.2)
	for z: float in [-0.2, -6.5, -13.0]:
		for x: float in [left_x + 0.66, right_x - 0.66]:
			_lamp(Vector3(x, 2.91, z), Color("73cde1"), 0.48, 4.9)
	for x: float in [-1.35, 2.48, 6.1]:
		for z: float in [7.35, 11.5, -18.6, -22.4, -25.5]:
			var p: Vector3 = Vector3(x, CEILING_Y - 0.19, z)
			_trim("Pendant", p, Vector3(1.96, 0.12, 0.44), shell)
			_trim("Downlight", p - Vector3.UP * 0.07, Vector3(1.82, 0.025, 0.31), ice if z < 0 else ivory)
			_lamp(p - Vector3.UP * 0.55, Color("d9ebff") if z < 0 else Color("ffdda7"), 1.12, 6.7)
	# Shadowed key lights give the rails, machine and furniture a sense of depth.
	_key(Vector3(0.6, 3.92, -22.8), Vector3(0, 0.8, -19.95), Color("fff1d8"), 2.4)
	_key(Vector3(4.7, 3.92, -21.3), Vector3(4.6, 0.0, -20.1), Color("e3f1ff"), 1.8)
	_key(Vector3(1.8, 3.92, 7.2), Vector3(1.2, 0.0, 5.5), Color("ffe8c9"), 1.4)
	_lamp(Vector3(-1.43, 1.43, -19.32), Color("ffebc9"), 0.75, 3.6)
	_lamp(Vector3(0.55, 1.13, -22.55), Color("e2f3ff"), 0.48, 3.9)
	_build_service_detail(shell, ice)


func _build_service_detail(shell: StandardMaterial3D, ice: StandardMaterial3D) -> void:
	var steel: StandardMaterial3D = Finishes.solid(Color("85919a"), 0.31, 0.45)
	var line: float = rear_z + 0.06
	# Utility pipework and supports on the rear wall above the benches.
	for height: float in [2.87, 3.02]:
		_trim("UtilityConduit", Vector3(2.4, height, line), Vector3(11.1, 0.052, 0.065), steel)
	for index: int in 8:
		_trim("Support", Vector3(-2.85 + 1.5 * index, 2.95, line), Vector3(0.046, 0.42, 0.10), shell)
	_trim("TaskLight", Vector3(0, 1.86, line + 0.12), Vector3(1.73, 0.085, 0.31), shell)
	_trim("TaskStrip", Vector3(0, 1.81, line + 0.12), Vector3(1.59, 0.024, 0.19), ice)
	_lamp(Vector3(0.04, 1.65, line + 0.39), Color("ffe8cd"), 0.65, 2.3)
	_sign("Tools", "WORKBENCH", Vector3(0, 1.45, line), 0, 43, Color("162833"))
	_sign("Bays", "SERVICE    /    01    +    02", Vector3(4.8, 1.86, line), 0, 65, Color("162833"))
	for number: int in range(1, NEIGHBOUR_LANES + 2):
		var x: float = lane_center_x(number)
		# Suspended lane numbers visible when looking back from the machine floor.
		_trim("BayTag", Vector3(x, 3.26, -19.1), Vector3(0.8, 0.48, 0.055), shell)
		_trim("TagStem", Vector3(x, (CEILING_Y + 3.5) * 0.5, -19.1), Vector3(0.033, CEILING_Y - 3.5, 0.033), steel)
		_sign("BayNumber", "%02d" % number, Vector3(x, 3.26, -19.137), PI, 94, Color("ffca77"))


func _lamp(at: Vector3, tint: Color, power: float, reach: float) -> void:
	var lamp: OmniLight3D = OmniLight3D.new()
	lamp.position = at
	lamp.light_color = tint
	lamp.light_energy = power
	lamp.omni_range = reach
	lamp.light_specular = 0.0 if reach < 2.0 else 0.23
	add_child(lamp)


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


func _trim(part: String, center: Vector3, size: Vector3, material: Material) -> void:
	var detail: MeshInstance3D = _visual(part, AABB(center - size * 0.5, size), material)
	detail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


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
	_finishes = Finishes.new(masking, LANE_PITCH_M, CEILING_Y)
	_dark_material = Finishes.solid(Color("152231"), 0.82)
	var lane: BowlingLane = get_parent() as BowlingLane
	if lane != null:
		_finishes.dress(lane.lane_root)
		_finishes.dress(lane.environment_root)
	if aisle != null:
		for mesh: MeshInstance3D in aisle.find_children("*", "MeshInstance3D", true, false):
			match String(mesh.get_parent().name):
				"AisleGuard": mesh.material_override = _finishes.guard
				"AisleSideWall": mesh.material_override = _finishes.wall
				"AisleRamp", "AisleFloor": mesh.material_override = _finishes.floor_material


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
