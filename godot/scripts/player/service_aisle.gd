class_name ServiceAisle
extends Node3D
## The walkable route from the bowlers' area to the mechanic area behind the pinsetter
## (SPEC sections 10 and 11: the mechanic walks to the rear of the same lane).
##
## Track 2's environment has the customer floor in front of the approach (top at the approach
## level) and the mechanic floor behind the pinsetter (0.43 m lower), but nothing between them
## beside the lane: the lane, pit and pinsetter fill the space between the kickbacks, and the side
## of the lane is open to below the floor. So the route is modelled here as real scene geometry,
## every part a visible mesh with a matching WORLD collider (no invisible shortcut, no teleport):
## - a service aisle floor on the left of the lane (the ball return and ball rack are on the
##   right), from the customer floor's edge to past the masking unit;
## - a ramp down to the mechanic floor (about 8 degrees);
## - a guard panel between the aisle and the lane, so the aisle is not a way onto the lane;
## - the building's side wall along the aisle's outer edge, up to the ceiling (CenterBuilding
##   closes the rest of the building).
## Its whole layout is gameplay_assumption: the GS manuals do not describe the building.
## Sizes are read from the registered scene (customer_floor and mechanic_floor props, the lane and
## pinsetter components) with the Track 2 build-record values as fallbacks.

const GROUP: StringName = &"service_aisle"
const Catwalk = preload("res://scripts/player/service_catwalk.gd")
## Clearance between the aisle and the lane / pinsetter (metres).
const LANE_CLEARANCE_M: float = 0.06
const SLAB_THICKNESS_M: float = 0.1
## Horizontal length of the ramp (metres).
const RAMP_RUN_M: float = 3.0
## How far the ramp reaches over the mechanic floor's edge (metres).
const RAMP_OVERLAP_M: float = 0.15
const GUARD_HEIGHT_M: float = 1.0
const GUARD_THICKNESS_M: float = 0.04
const SIDE_WALL_HEIGHT_M: float = 2.6
const SIDE_WALL_THICKNESS_M: float = 0.12
## Fallbacks: the Track 2 build records (environment.json, lane.json, pinsetter.json) in Godot's
## frame (x, z_blender, -y_blender).
const FALLBACK_FLOOR_TOP: float = 0.0
const FALLBACK_FRONT_Z: float = 4.92014
const FALLBACK_OUTER_X: float = -2.6
const FALLBACK_MECHANIC_TOP: float = -0.4318
const FALLBACK_MECHANIC_FRONT_Z: float = -20.27
const FALLBACK_LANE_MIN_X: float = -0.86437
const FALLBACK_SWING_SHAFT_Z: float = -19.159
## How far the table-side spot stands behind the swing shaft's line (toward the walkway).
const TABLE_SIDE_BACK_M: float = 0.04

var floor_top_y: float = FALLBACK_FLOOR_TOP
var front_z: float = FALLBACK_FRONT_Z
var outer_x: float = FALLBACK_OUTER_X
var inner_x: float = FALLBACK_LANE_MIN_X - LANE_CLEARANCE_M
var mechanic_top_y: float = FALLBACK_MECHANIC_TOP
var mechanic_front_z: float = FALLBACK_MECHANIC_FRONT_Z
var ramp_start_z: float = 0.0
var ramp_end_z: float = 0.0
var catwalk: Catwalk = null


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	measure()
	_build()
	catwalk = Catwalk.new()
	catwalk.name = "ServiceCatwalk"
	add_child(catwalk)
	catwalk.build(self)


## The aisle of the running scene, creating it under `parent` when there is none.
static func ensure(parent: Node) -> ServiceAisle:
	var existing: ServiceAisle = parent.get_tree().get_first_node_in_group(GROUP) as ServiceAisle
	if existing != null:
		return existing
	var aisle: ServiceAisle = ServiceAisle.new()
	aisle.name = "ServiceAisle"
	parent.add_child(aisle)
	return aisle


## Reads the floors and the lane's left extent from the registered scene.
func measure() -> void:
	var customer: AABB = prop_aabb(&"customer_floor")
	if customer.size != Vector3.ZERO:
		floor_top_y = customer.end.y
		front_z = customer.position.z
		outer_x = customer.position.x
	var mechanic: AABB = prop_aabb(&"mechanic_floor")
	if mechanic.size != Vector3.ZERO:
		mechanic_top_y = mechanic.end.y
		mechanic_front_z = mechanic.end.z
	var lane_min_x: float = INF
	for id: String in ComponentRegistry.ids():
		var asset: String = ComponentRegistry.asset_of(StringName(id))
		if asset != "lane" and asset != "pinsetter":
			continue
		for mesh: MeshInstance3D in ComponentRegistry.meshes_of(StringName(id)):
			if not mesh.is_inside_tree() or mesh.mesh == null:
				continue
			var box: AABB = mesh.global_transform * mesh.get_aabb()
			# Only what stands beside the aisle: the rear walkway (lane.mechanic_walkway) lies on the
			# mechanic floor behind the machine, wider than the lane.
			if box.end.z < mechanic_front_z:
				continue
			lane_min_x = minf(lane_min_x, box.position.x)
	if lane_min_x == INF:
		lane_min_x = FALLBACK_LANE_MIN_X
	inner_x = lane_min_x - LANE_CLEARANCE_M
	ramp_end_z = mechanic_front_z - RAMP_OVERLAP_M
	ramp_start_z = mechanic_front_z + RAMP_RUN_M


## Top of the walkable surface at a z inside the aisle (tests and the player use it).
func floor_height_at(z: float) -> float:
	if z >= ramp_start_z:
		return floor_top_y
	if z <= ramp_end_z:
		return mechanic_top_y
	var t: float = (ramp_start_z - z) / (ramp_start_z - ramp_end_z)
	return lerpf(floor_top_y, mechanic_top_y, t)


## Where a mechanic stands to reach into the table from outside the machine: on the ramp against
## its inner edge, level with the swing shaft (crouched, the eye is within arm's reach of the
## shaft's left (TS1) end, where a J1 stuck object sits). gameplay_assumption: measured on the
## scene's geometry, not a manual position.
func table_side_spot() -> Vector3:
	var shaft: AABB = ComponentRegistry.world_aabb(&"table.swing_shaft")
	var z: float = (shaft.get_center().z if shaft.size != Vector3.ZERO else FALLBACK_SWING_SHAFT_Z) - TABLE_SIDE_BACK_M
	return Vector3(inner_x - PlayerController.CAPSULE_RADIUS + 0.04, floor_height_at(z), z)


## The aisle's walkable footprint (x from outer to inner edge, z from the ramp's foot to the
## front edge), for tests.
func footprint() -> Rect2:
	return Rect2(outer_x, ramp_end_z, inner_x - outer_x, front_z - ramp_end_z)


func _build() -> void:
	var width: float = inner_x - outer_x
	var center_x: float = (inner_x + outer_x) * 0.5
	var floor_material: StandardMaterial3D = _material(Color(0.33, 0.34, 0.36), 0.85)
	var guard_material: StandardMaterial3D = _material(Color(0.55, 0.57, 0.60), 0.5)
	# Aisle floor: from the customer floor's edge to the top of the ramp.
	var slab_length: float = front_z - ramp_start_z
	_add_box("AisleFloor", Vector3(width, SLAB_THICKNESS_M, slab_length),
		Transform3D(Basis.IDENTITY, Vector3(center_x, floor_top_y - SLAB_THICKNESS_M * 0.5, (front_z + ramp_start_z) * 0.5)), floor_material)
	# Ramp: its top surface runs from (ramp_start_z, floor_top_y) to (ramp_end_z, mechanic_top_y).
	var run: float = ramp_start_z - ramp_end_z
	var drop: float = floor_top_y - mechanic_top_y
	var slope: float = atan2(drop, run)
	var length: float = sqrt(run * run + drop * drop)
	var normal: Vector3 = Vector3(0.0, cos(slope), -sin(slope))
	var top_mid: Vector3 = Vector3(center_x, (floor_top_y + mechanic_top_y) * 0.5, (ramp_start_z + ramp_end_z) * 0.5)
	_add_box("AisleRamp", Vector3(width, SLAB_THICKNESS_M, length),
		Transform3D(Basis(Vector3.RIGHT, -slope), top_mid - normal * SLAB_THICKNESS_M * 0.5), floor_material)
	# At the ramp end the divider supports the tread instead of projecting through it.
	var mask: AABB = ComponentRegistry.world_aabb(&"lane.masking_unit")
	var divider_end: float = mask.position.z if mask.size != Vector3.ZERO else CenterBuilding.FALLBACK_MASKING.position.z
	_guard(ramp_start_z, divider_end, Catwalk.DECK_Y - Catwalk.THICKNESS - floor_top_y, "CatwalkSill", guard_material)
	_guard(divider_end, front_z, GUARD_HEIGHT_M, "AisleGuard", guard_material)
	# Side wall along the outer edge, from the mechanic floor up, the whole aisle and ramp long.
	var wall_bottom: float = mechanic_top_y
	var wall_top: float = maxf(floor_top_y + SIDE_WALL_HEIGHT_M, CenterBuilding.CEILING_Y)
	var wall_length: float = front_z - ramp_end_z
	_add_box("AisleSideWall", Vector3(SIDE_WALL_THICKNESS_M, wall_top - wall_bottom, wall_length),
		Transform3D(Basis.IDENTITY, Vector3(outer_x - SIDE_WALL_THICKNESS_M * 0.5, (wall_top + wall_bottom) * 0.5, (front_z + ramp_end_z) * 0.5)), _material(Color(0.78, 0.76, 0.72), 0.9))


func _guard(start: float, end: float, height: float, part_name: String, material: StandardMaterial3D) -> void:
	var at: Vector3 = Vector3(inner_x - GUARD_THICKNESS_M * 0.5, floor_top_y + height * 0.5, (start + end) * 0.5)
	_add_box(part_name, Vector3(GUARD_THICKNESS_M, height, end - start), Transform3D(Basis.IDENTITY, at), material)


func _add_box(part_name: String, size: Vector3, xform: Transform3D, material: StandardMaterial3D) -> StaticBody3D:
	var body: StaticBody3D = StaticBody3D.new()
	body.name = part_name
	body.collision_layer = PhysicsLayers.WORLD
	body.collision_mask = 0
	add_child(body)
	body.global_transform = xform
	var shape: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	var mesh_instance: MeshInstance3D = MeshInstance3D.new()
	mesh_instance.name = part_name + "Mesh"
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = size
	mesh.material = material
	mesh_instance.mesh = mesh
	body.add_child(mesh_instance)
	return body


static func _material(color: Color, roughness: float) -> StandardMaterial3D:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = roughness
	return material


static func prop_aabb(prop: StringName) -> AABB:
	var node: Node3D = ComponentRegistry.prop_node(prop)
	if node == null or not node.is_inside_tree():
		return AABB()
	var have: bool = false
	var box: AABB = AABB()
	var meshes: Array[Node] = node.find_children("*", "MeshInstance3D", true, false)
	if node is MeshInstance3D:
		meshes.append(node)
	for child: Node in meshes:
		var mesh: MeshInstance3D = child as MeshInstance3D
		if mesh.mesh == null or ComponentRegistry.prop_of(mesh) != prop:
			continue
		var world: AABB = mesh.global_transform * mesh.get_aabb()
		box = world if not have else box.merge(world)
		have = true
	return box
