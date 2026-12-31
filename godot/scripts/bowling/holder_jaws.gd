extends RefCounted
const Link := preload("res://scripts/mechanics/shaft_link.gd")
const Layout := preload("res://scripts/bowling/distributor_layout.gd")
## One spring-loaded pair per holder. The red solenoid opens both arms.
## The pads squeeze independently on spring return. The carrier continues
## to support the pin on the saddle while the holder swings to plumb.

# Imported shaft and steel dimensions from tools/blender/pinsetter/table.py.
const POST := Vector3(0.052, 0.070, -0.055)
const STEEL := 0.021
const FACING := 0.0065 # estimated resilient pad
const WIDTH := STEEL + FACING
const SIZE := Vector3(WIDTH, 0.016, 0.012)
const OBSTACLES := PhysicsLayers.LOOSE | PhysicsLayers.HELD_PIN | PhysicsLayers.BALL | PhysicsLayers.PINS
const SLIP_OUT := 0.012 # estimated travel toward the head before the end of the pad
static var _stripped := {} # Reuse holder steel and matching collision across all four rigs.
static var _pad: BoxMesh
var _pairs: Array[RefCounted] = [null]
var _arms: Array[Node3D] = []
var _loads: Array[Pin] = [null]
var _checks: Array[Callable] = [Callable()]
var _heights := PackedFloat32Array([0.0]) # where the pads closed on the pin, above its sole
var _radii := PackedFloat32Array([0.0])
var _requested := 0
var _attaching: Dictionary[int, Pin] = {}
var _query: PhysicsShapeQueryParameters3D
var _deck: PinDeck


func _init(deck: PinDeck) -> void:
	_deck = deck


func jaw(position: int) -> RefCounted:
	return _pairs[position] if position > 0 and position < _pairs.size() else null


func setup() -> void:
	for spot: int in range(1, 11):
		var holder := _deck._holders[spot] as MeshInstance3D
		preload("res://scripts/bowling/holder_saddle.gd").mount(_deck, holder, _deck._holder_offsets[spot], Layout.SLOT_HAND[spot])
		var pair := GsPhysics.create(&"GsJaws")
		if pair == null:
			continue
		_pairs.append(pair)
		_loads.append(null)
		_checks.append(_fits.bind(spot))
		_heights.append(_deck._holder_offsets[spot].origin.z - POST.z)
		_radii.append(Pin.outline(_heights[spot]).x)
		_separate_steel(holder)
		for side: int in 2:
			_arms.append(_mount(holder, side))
	_query = PhysicsShapeQueryParameters3D.new()
	var box := BoxShape3D.new()
	box.size = SIZE
	_query.shape = box
	_query.margin = 0.00025
	_query.collision_mask = OBSTACLES


func reset() -> void:
	_requested = 0
	_attaching.clear()
	_loads.fill(null)
	for spot: int in range(1, _pairs.size()):
		_pairs[spot].reset(0.0, 0.0)
		_pose(spot)


func loaded(spot: int, pin: Pin, initial: bool) -> void:
	var pair := jaw(spot)
	if pair == null:
		return
	_attaching.erase(spot)
	_loads[spot] = pin
	_heights[spot] = _pad_height(pin, spot)
	if initial:
		pair.reset(_radii[spot], 0.0)
		_pose(spot)
	pin.holder_jaws = pair


func energize(spot: int) -> void:
	_requested |= 1 << (spot - 1)


## Keep the same pin on the stationary cradle until the return springs
## actually squeeze it. A single jaw at contact does not retain the load.
func can_capture(spot: int, pin: Pin) -> bool:
	var neck := _neck(pin, spot)
	var holder := _deck._holders[spot]
	var sole := holder.to_local(pin.global_position) - _deck._holder_offsets[spot].origin
	return absf(neck.z - POST.z) < SIZE.z * 0.5 and absf(neck.y - POST.y) < SIZE.y * 0.5 \
		and absf(neck.x) < 0.012 and absf(sole.x) < 0.009 and absf(sole.y) < 0.007


func close_on(spot: int, pin: Pin) -> void:
	_requested &= ~(1 << (spot - 1))
	_attaching[spot] = pin


func step(delta: float) -> void:
	if _query == null or _deck.driver.paused:
		_requested = 0
		return
	for spot: int in range(1, _pairs.size()):
		var pair := _pairs[spot]
		var pin := _loads[spot]
		if pin != null and pin.holder_jaws != pair:
			_loads[spot] = null
			pin = null
		if pin == null and _attaching.has(spot):
			pin = _attaching[spot]
			if pin != _deck.transfers.incoming(spot):
				_attaching.erase(spot)
				pin = null
			elif not can_capture(spot, pin):
				# An interrupted drop stays in the bow while the table
				# descends. The springs cannot grip a pin left above them.
				pin = null
		var radius := _radii[spot] if pin != null else 0.0
		var opening := (_requested & (1 << (spot - 1))) != 0
		var offset := 0.0
		var height := _heights[spot]
		if pin != null:
			offset = _neck(pin, spot).x
			if pin.state == Pin.State.HOLDER:
				# The pads close on the slope under the head. A pin that slides
				# toward its sole pulls that slope in and spreads them.
				height += pin.holder_slip()
				var outline := Pin.outline(height)
				radius = outline.x
				pin.neck_slope = outline.y
			else:
				# It can have landed a little along from its place, where the neck is thinner. The
				# springs push it to the middle until both pads touch it there.
				radius = Pin.outline(_pad_height(pin, spot)).x
		if pair.advance(delta, opening, radius, offset, _checks[spot]):
			_pose(spot)
		if pin == null or opening:
			continue
		if pin.state == Pin.State.HOLDER:
			# Toward the sole the whole head has to pass between the pads.
			if height >= Pin.HEAD_HEIGHT_M or pin.holder_slip() <= -SLIP_OUT:
				pin._drop_from_support()
		elif not pair.gripped():
			# Only a spring actually touching the neck can exert force.
			# A blocked arm contributes no pressure and cannot latch it.
			var pressure: float = pair.force_n(0) - pair.force_n(1)
			if pressure != 0.0:
				var arm := pin.global_basis.y * (_deck._holder_offsets[spot].origin.z - POST.z)
				pin.apply_force(_deck._holders[spot].global_basis.x * pressure, arm)
	_requested = 0


func _pose(spot: int) -> void:
	for side: int in 2:
		var arm := _arms[(spot - 1) * 2 + side] as Link
		arm.seat.basis = Basis(Vector3.UP, _pairs[spot].rotation(side))


## How far above the sole of this pin the pads meet it.
func _pad_height(pin: Pin, spot: int) -> float:
	return pin.to_local(_deck._holders[spot].to_global(Vector3(0.0, POST.y, POST.z))).y


func _neck(pin: Pin, spot: int) -> Vector3:
	var neck := _deck._holder_offsets[spot].origin.z - POST.z
	return _deck._holders[spot].to_local(pin.global_position + pin.global_basis.y * neck)


static func _pivot(side: int) -> Vector3:
	return Vector3(-POST.x if side == 0 else POST.x, POST.y, POST.z)


func _fits(side: int, angle: float, spot: int) -> bool:
	var local := Transform3D(Basis(Vector3.UP, angle), _pivot(side))
	local.origin += local.basis.x * ((1.0 if side == 0 else -1.0) * WIDTH * 0.5)
	_query.transform = _deck._holders[spot].global_transform * local
	# The incoming load is constrained by its measured profile, not an
	# obstacle to itself. A loose or hand-held second pin still blocks.
	var hits := _deck.get_world_3d().direct_space_state.intersect_shape(_query, 8)
	for hit: Dictionary in hits:
		var other := hit.collider as Pin
		if other == null:
			return false
		if other.state == Pin.State.DECK and not (other.collision_mask & PhysicsLayers.TABLE):
			continue # scoring pins skip the table until the return stroke clears
		if _deck.transfers.incoming(spot) == other:
			var neck := _neck(other, spot)
			if other == _attaching.get(spot) and absf(neck.y - POST.y) <= SIZE.y * 0.5:
				continue # the native profile stop limits this contact
			# A stroke can interrupt the last millimetres of the drop.
			# On returning home the pads may already touch the waiting
			# pin. Allow separation from that pin as each pad swings out.
			if absf(neck.x) < _radii[spot] and absf(angle) > absf(_pairs[spot].rotation(side)):
				continue
		return false
	return true


## Remove only the two fixed rectangular gripper arms. Keep their posts,
## stationary gearboxes, original steel and matching triangle collision.
static func _arm_vertex(p: Vector3) -> bool:
	return absf(absf(p.x) - 0.0415) < 0.0106 and absf(p.y - POST.y) < 0.0081 and absf(p.z - POST.z) < 0.0061


static func _separate_steel(holder: MeshInstance3D) -> void:
	var shell := holder.get_node(NodePath(String(holder.name) + "__col")).get_child(0) as CollisionShape3D
	var id := holder.mesh.get_instance_id()
	if not _stripped.has(id):
		var data := holder.mesh.surface_get_arrays(0)
		var vertices: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
		var indices: PackedInt32Array = data[Mesh.ARRAY_INDEX]
		var kept := PackedInt32Array()
		for i: int in range(0, indices.size(), 3):
			if _arm_vertex(vertices[indices[i]]) and _arm_vertex(vertices[indices[i + 1]]) and _arm_vertex(vertices[indices[i + 2]]):
				continue
			kept.append(indices[i])
			kept.append(indices[i + 1])
			kept.append(indices[i + 2])
		var steel := ArrayMesh.new()
		data[Mesh.ARRAY_INDEX] = kept
		steel.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
		steel.surface_set_material(0, holder.mesh.surface_get_material(0))
		var shape := steel.create_trimesh_shape()
		shape.backface_collision = (shell.shape as ConcavePolygonShape3D).backface_collision
		_stripped[id] = [steel, shape]
	holder.mesh = _stripped[id][0]
	shell.shape = _stripped[id][1]


static func _mount(holder: MeshInstance3D, side: int) -> Node3D:
	var sign_x := 1.0 if side == 0 else -1.0
	var arm := Link.new()
	arm.name = "GripperLeft" if side == 0 else "GripperRight"
	arm.position = _pivot(side)
	arm.collision_layer = PhysicsLayers.TABLE
	arm.collision_mask = 0
	arm.set_meta(ComponentRegistry.META_COMPONENT, ComponentRegistry.component_of(holder))
	holder.add_child(arm)
	arm.install(0.24, 0.00042, arm.transform)
	var shape := BoxShape3D.new()
	shape.size = SIZE
	var collider := CollisionShape3D.new()
	collider.shape = shape
	collider.position.x = sign_x * WIDTH * 0.5
	arm.add_child(collider)
	var body := MeshInstance3D.new()
	var steel := BoxMesh.new()
	steel.size = Vector3(STEEL, SIZE.y, SIZE.z)
	steel.material = holder.get_active_material(0)
	body.mesh = steel
	body.position.x = sign_x * STEEL * 0.5
	arm.add_child(body)
	if _pad == null:
		_pad = BoxMesh.new()
		_pad.size = Vector3(FACING, SIZE.y + 0.0004, SIZE.z + 0.0004)
		var rubber := StandardMaterial3D.new()
		rubber.albedo_color = Color("2b2b2a")
		rubber.roughness = 0.91
		_pad.material = rubber
	var pad := MeshInstance3D.new()
	pad.mesh = _pad
	pad.position.x = sign_x * (STEEL + FACING * 0.5)
	arm.add_child(pad)
	return arm
