extends RefCounted
## The six cord pairs of the pin table on their shafts. Moves the imported shafts under the
## ends of the lanes, lays a plain rail under each loaded cord and draws the loops.
const Profile := preload("res://scripts/bowling/belt_profile.gd")
const Layout := preload("res://scripts/bowling/distributor_layout.gd")
const Metal := preload("res://scripts/bowling/sheet_metal.gd")
const STEPS := 16 # GsBelt::intervals
const RAIL_HALF := 0.008
const RAIL := Color("26282a")
## The short belt from the front shaft, which the motor turns, to the middle shaft.
const DRIVE_X := 0.0762
const DRIVE_PITCH := 0.050
const IDLER_GEAR := Vector3(0.0, 0.9050, -17.6570) # in mesh with the front gear, below the plates
static var _rails := {}


func mount(deck: PinDeck, _belt: MeshInstance3D) -> void:
	_move(deck, &"distributor.middle_shaft", Vector3(DRIVE_X, NAN, Layout.INNER_FRONT), Vector3.RIGHT)
	for run: int in [5, 6]:
		var ends := Layout.ends(run)
		var across := ends[0].direction_to(ends[1]).cross(Vector3.UP)
		for k: int in 2:
			var id := StringName("distributor.crossover_shaft.%02d" % ((run - 5) * 2 + k + 1))
			var at := ends[k]
			at.y -= Layout.TURN_R
			_move(deck, id, at, across)
	# The idler gear ran above the front shaft, in the way of a pin that turns there.
	_move(deck, &"distributor.idler_gear", IDLER_GEAR, Vector3.RIGHT)
	_lay_rails(deck)


## The shafts were drawn along x before their own turn, so aim x along the new axis.
static func _move(deck: PinDeck, id: StringName, at: Vector3, axis: Vector3) -> void:
	var shaft := deck._part(id)
	if is_nan(at.y):
		at.y = shaft.global_position.y
	at.x += deck._center_x
	var home := shaft.get_parent_node_3d().global_transform.affine_inverse() * at
	deck.driver.mount_hinge(shaft, home)
	if axis != Vector3.RIGHT:
		_aim(shaft as MeshInstance3D, axis if axis.x > 0.0 else -axis)


## Turn the steel, not the node. The shaft is centred on its origin, so the mean of one half lies on its axis.
static func _aim(shaft: MeshInstance3D, axis: Vector3) -> void:
	var old := Vector3.ZERO
	for p: Vector3 in shaft.mesh.get_faces():
		if p.x > 0.0:
			old += p
	old.y = 0.0
	var turn := Basis(Quaternion(old.normalized(), axis))
	var data := shaft.mesh.surface_get_arrays(0)
	for channel: int in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL]:
		var rows: PackedVector3Array = data[channel]
		for i: int in rows.size():
			rows[i] = turn * rows[i]
		data[channel] = rows
	data[Mesh.ARRAY_TANGENT] = null
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
	mesh.surface_set_material(0, shaft.mesh.surface_get_material(0))
	shaft.mesh = mesh
	for node: Node in shaft.find_children("*", "CollisionShape3D", true, false):
		var solid := node as CollisionShape3D
		var hull := solid.shape as ConvexPolygonShape3D
		if hull != null:
			var turned := ConvexPolygonShape3D.new()
			turned.points = Transform3D(turn, Vector3.ZERO) * hull.points
			solid.shape = turned


func _lay_rails(deck: PinDeck) -> void:
	var rail := deck._part(&"distributor.belt_rail") as MeshInstance3D
	var body := rail.get_child(0) as StaticBody3D
	var key := rail.mesh.get_instance_id()
	if not _rails.has(key):
		var metal := Metal.new()
		var origin := rail.global_position - Vector3.RIGHT * deck._center_x
		for run: int in range(1, 7):
			var ends := Layout.ends(run)
			var along := ends[0].direction_to(ends[1])
			var across := along.cross(Vector3.UP)
			var trim := Layout.radius(run) * 0.75
			var a := ends[0] + along * trim - origin
			var b := ends[1] - along * trim - origin
			for side: float in [-1.0, 1.0]:
				var shift := across * (side * Layout.gap(run))
				metal.wall(a + shift, b + shift, a.y - 0.026, a.y - 0.0135, RAIL, 2.0 * RAIL_HALF)
			# Ties under both rails hold their spacing.
			var length := a.distance_to(b)
			var ties := maxi(2, roundi(length / 0.22))
			for i: int in ties:
				var p := a.lerp(b, (i + 0.5) / ties) + Vector3.DOWN * 0.031
				metal.box(p, Vector3(2.0 * (Layout.gap(run) + RAIL_HALF), 0.010, 0.016), RAIL, Basis.looking_at(along))
		_rails[key] = [metal.finish(null, 0.0, 0.72), metal.shapes]
	rail.mesh = _rails[key][0]
	rail.set_surface_override_material(0, null)
	for old: Node in body.get_children():
		if old is CollisionShape3D:
			old.free()
	var pieces := Metal.new()
	pieces.shapes = _rails[key][1]
	pieces.mount(body)


## Paired centre lines on the shafts, at the same grid points as the contact strips.
func profile(belt: MeshInstance3D, deck: PinDeck) -> Profile:
	var result := Profile.new()
	var wheels := preload("res://scripts/bowling/belt_pulleys.gd").new()
	var origin := belt.global_position - Vector3.RIGHT * deck._center_x
	var y := Layout.INNER_TOP - Layout.INNER_R - origin.y
	var rear := Layout.REAR_Z - origin.z
	var drive := belt.to_local(deck._part(&"distributor.transport_drive").global_position)
	wheels.add(&"distributor.rear_shaft", Vector3(drive.x, y, rear), Vector3.RIGHT, 0.081, 15.0)
	for run: int in range(1, 7):
		var ends := Layout.ends(run)
		var along := ends[0].direction_to(ends[1])
		var across := along.cross(Vector3.UP)
		var pitch := Layout.radius(run) - Profile.CORD_R
		var down := Vector3.DOWN * Layout.radius(run) - origin
		for side: float in [-1.0, 1.0]:
			var shift := down + across * (side * Layout.gap(run))
			var path := PackedVector3Array()
			for i: int in STEPS + 1:
				path.append(ends[0].lerp(ends[1], float(i) / STEPS) + shift)
			result.cord(path, pitch)
			var groove := pitch - Profile.CORD_R
			match run:
				1:
					# The idlers run between the cords of the shark.
					wheels.add(&"distributor.assembly", path[0], Vector3.RIGHT, groove, 6.5)
					wheels.add(&"distributor.rear_shaft", Vector3(path[0].x, y, rear), Vector3.RIGHT, groove)
					wheels.add(&"distributor.middle_shaft", path[-1], Vector3.RIGHT, groove)
				2:
					wheels.add(&"distributor.rear_shaft", path[0], Vector3.RIGHT, groove)
					wheels.add(&"distributor.middle_shaft", path[-1], Vector3.RIGHT, groove)
				3, 4:
					wheels.add(&"distributor.assembly", path[0], Vector3.RIGHT, groove)
					wheels.add(&"distributor.rear_shaft", path[-1], Vector3.RIGHT, groove)
				_:
					var first := (run - 5) * 2 + 1
					wheels.add(StringName("distributor.crossover_shaft.%02d" % first), path[0], across, groove)
					wheels.add(StringName("distributor.crossover_shaft.%02d" % (first + 1)), path[-1], across, groove)
	var front := Vector3(DRIVE_X, y, belt.to_local(deck._part(&"distributor.pulley").global_position).z)
	var middle := Vector3(DRIVE_X, y, Layout.INNER_FRONT - origin.z)
	var link := PackedVector3Array([middle, front])
	result.cord(link, DRIVE_PITCH)
	wheels.add(&"distributor.pulley", front, Vector3.RIGHT, DRIVE_PITCH - Profile.CORD_R)
	wheels.add(&"distributor.middle_shaft", middle, Vector3.RIGHT, DRIVE_PITCH - Profile.CORD_R)
	wheels.fit(deck, belt)
	return result
