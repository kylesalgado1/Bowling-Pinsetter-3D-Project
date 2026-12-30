extends RefCounted
## External service parts on the original drive geometry. Each bearing
## stays internal to the motor. The brake's end cap and pulley belt are
## visible. A failed belt drapes over its upper pulley until removed.
## Hanging shape and end positions are gameplay assumptions. The rigid
## assembly collision and service mounting points stay on the machine.

var _belt: MeshInstance3D
var _cap: Node3D
var _remnant: MeshInstance3D
var _pulley: Vector3
var _distributor: bool
var _previous := -1


func _init(view: PinsetterView, motor: StringName) -> void:
	var mount := view._rig_node(motor)
	_distributor = motor == &"distributor.motor"
	if not _distributor:
		_cap = view._rig_node(StringName(String(motor) + "_brake"))
	match motor:
		&"table.motor":
			_belt = mount.get_node("table_motor__mesh_02")
		&"sweep.motor":
			_belt = view._rig_node(&"sweep.drive_belt")
		&"distributor.motor":
			_belt = view._rig_node(&"distributor.motor_belt")
	var box := _belt.global_transform * _belt.get_aabb()
	_pulley = mount.global_position
	_pulley.x = box.get_center().x
	if _distributor:
		# The distributor belt runs up from the motor to a double idler.
		_pulley.y = box.end.y - 0.046
		_pulley.z = _belt.global_position.z


func sync(condition: MotionDriver.Condition) -> void:
	var state := int(condition.belt_removed) + 2 * int(condition.belt_broken) + 4 * int(condition.brake_removed)
	if state == _previous:
		return
	_previous = state
	_belt.visible = not condition.belt_removed and not condition.belt_broken
	if _cap != null:
		_cap.visible = not condition.brake_removed
	if condition.belt_broken and not condition.belt_removed and _remnant == null:
		_remnant = MeshInstance3D.new()
		_remnant.name = "OpenBelt"
		_remnant.mesh = _hanging_belt(0.043 if _distributor else 0.033)
		_remnant.set_meta(ComponentRegistry.META_COMPONENT, ComponentRegistry.component_of(_belt))
		_belt.get_parent().add_child(_remnant)
		_remnant.global_position = _pulley
		_remnant.add_to_group(ComponentRegistry.PICK_MESH_GROUP)
	if _remnant != null:
		_remnant.visible = condition.belt_broken and not condition.belt_removed


static func _hanging_belt(radius: float) -> ArrayMesh:
	# The two open ends are unequal lengths. One twists clear of
	# the lower wheel, the other rests against the drive frame.
	var path := PackedVector3Array([Vector3(-0.016,-0.31,-radius),Vector3(0,-0.09,-radius)])
	for i: int in 19:
		var angle := i * PI / 18.0
		path.append(Vector3(0,sin(angle),-cos(angle)) * radius)
	path.append(Vector3(0,-0.11,radius))
	path.append(Vector3(-0.02,-0.22,radius + 0.036))
	var shape := SurfaceTool.new()
	shape.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i: int in path.size():
		var along := path[maxi(i-1,0)].direction_to(path[mini(i+1,path.size()-1)])
		var normal := along.cross(Vector3.RIGHT).normalized() * 0.003
		for corner: Vector2 in [Vector2(-1,-1), Vector2(-1,1), Vector2(1,1), Vector2(1,-1)]:
			shape.add_vertex(path[i] + Vector3.RIGHT * corner.x * 0.005 + normal * corner.y)
		if i == 0:
			continue
		for j: int in 4:
			var a := 4*i + j
			var b := 4*i + (j+1) % 4
			for index: int in [a-4,a,b-4,b-4,a,b]:
				shape.add_index(index)
	shape.generate_normals()
	var rubber := StandardMaterial3D.new()
	rubber.albedo_color = Color("282328")
	rubber.roughness = 0.95
	rubber.cull_mode = BaseMaterial3D.CULL_DISABLED
	shape.set_material(rubber)
	return shape.commit()
