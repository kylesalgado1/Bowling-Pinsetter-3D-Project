extends RefCounted
## Mount the fixed station hardware on the edges of the drop slots.
## The original cross bridges, slider and lip were all in the pin's path.
## The retaining bow still spans the opening, but swings down to release.
const TIE := PinDeck.SPOT_SPACING_M * 0.25
const HINGE_X := 0.0645 # spindle in the gap between pin and green belt rail
# The 8 mm wide bar is 87 mm from its pivot (distributor.py).
# Its inner corner touches the belly a little to one side of center.
const CONTACT_X := 0.087 - 0.004 - HINGE_X
const PARK_Y := PinDeck.BELT_TOP + sqrt(PinDeck.PIN_RADIUS_M ** 2 - CONTACT_X ** 2)
const HINGE_Y := PinDeck.BELT_TOP - 0.003
static var _parts := {}
const SplitBow := preload("res://scripts/bowling/split_bow.gd")
var _bows: Array[SplitBow] = []


func mount(deck: PinDeck) -> void:
	if deck._station_points.size() != 10:
		return
	for spot: int in range(1, 11):
		var station := deck._part(StringName("distributor.pin_station.%02d" % spot)) as MeshInstance3D
		var bow := deck._part(StringName("distributor.retaining_bow.%02d" % spot)) as MeshInstance3D
		var lever := deck._part(StringName("table.pin_release_lever.%02d" % spot))
		var flap := deck._flaps[spot - 1]
		var hand := signf(bow.position.x)
		var feed := signf(flap.position.x)
		_fit(station, &"housing", hand)
		_fit(flap, &"flap", feed * (2.0 * TIE - HINGE_X) - flap.position.x)
		_fit(bow, &"bow", 0.0)
		deck.driver.mount_hinge(bow, Vector3(hand * HINGE_X, HINGE_Y - station.global_position.y, bow.position.z))
		deck.driver.mount_hinge(lever, Vector3(hand * (TIE - 0.007), lever.position.y, lever.position.z))
		_bows.append(SplitBow.new(deck, spot, bow, flap))
	for id: StringName in [&"distributor.guide_tab", &"distributor.pin_slider"]:
		_fit(deck._part(id) as MeshInstance3D, id, TIE)


func reset() -> void:
	for bow: SplitBow in _bows:
		bow.reset()


func step(delta: float) -> void:
	for bow: SplitBow in _bows:
		bow.step(delta)


## Share the revised mesh and its matching triangle collider across lanes.
static func _fit(part: MeshInstance3D, kind: StringName, offset: float) -> void:
	var shell := part.get_node(NodePath(String(part.name) + "__col")).get_child(0) as CollisionShape3D
	var id := [part.mesh.get_instance_id(), roundi(offset * 10000.0)]
	if not _parts.has(id):
		var mesh := _housing(offset, HINGE_Y - part.global_position.y) if kind == &"housing" else _side_mount(part.mesh, kind, offset)
		mesh.surface_set_material(0, part.mesh.surface_get_material(0))
		var shape := mesh.create_trimesh_shape()
		shape.backface_collision = (shell.shape as ConcavePolygonShape3D).backface_collision
		_parts[id] = [mesh, shape]
	part.mesh = _parts[id][0]
	shell.shape = _parts[id][1]


## The two rails replace the closed box, with the original length, lower
## edge and center. Keep the spindle supported at both ends of the bow.
static func _housing(hand: float, height: float) -> ArrayMesh:
	var steel := SurfaceTool.new()
	steel.begin(Mesh.PRIMITIVE_TRIANGLES)
	for side: int in [-1, 1]:
		var x := side * (TIE - 0.006)
		_box(steel, Vector3(x, -0.0175, 0), Vector3(0.008, 0.035, 0.38))
		for z: float in [-0.134, 0.13]:
			_box(steel, Vector3(x, 0.0, z), Vector3(0.012, 0.012, 0.030))
	for z: float in [-0.15, 0.17]:
		_box(steel, Vector3(hand * TIE, height * 0.5, z), Vector3(0.014, height, 0.010))
		_box(steel, Vector3(hand * (HINGE_X + 0.004), height, z), Vector3(0.012, 0.006, 0.014))
	return steel.commit()


static func _box(steel: SurfaceTool, center: Vector3, size: Vector3) -> void:
	var box := BoxMesh.new()
	box.size = size
	steel.append_from(box, 0, Transform3D(Basis.IDENTITY, center))


## All ten tabs share one mesh, as do the sliders. Shift each to its
## respective side rail. The ejector still rotates about the original
## transverse shaft, with its outboard length trimmed to the new post.
static func _side_mount(source: Mesh, kind: StringName, offset: float) -> ArrayMesh:
	var data := source.surface_get_arrays(0)
	var vertices: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
	for i: int in vertices.size():
		var x := vertices[i].x
		if kind == &"flap":
			vertices[i].x = offset + clampf(x, -0.012, 0.012) * 0.25
		elif kind == &"bow":
			# Fit the spindle and bevel gear within the 7.5 mm slot
			# without changing the reach of either arm or the short flap.
			if absf(x) < 0.012:
				var factor := 0.26 if absf(vertices[i].z + 0.121) < 0.004 else 0.5
				vertices[i].x *= factor
				vertices[i].y *= factor
		else:
			var axis := snappedf(x, PinDeck.SPOT_SPACING_M * 0.5)
			var scale_x := 0.35 if kind == &"distributor.guide_tab" else 0.75
			vertices[i].x = axis + offset + (x - axis) * scale_x
	data[Mesh.ARRAY_VERTEX] = vertices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
	return mesh
