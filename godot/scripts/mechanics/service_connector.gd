extends Node3D
## Socket + tethered plug mounted on the registered component. Base/fixed
## Nexgen connectors P1/P23 follow OSM 47-902735-000 figs 3-3/3-4. AS is
## the overload lead (2-26, GS-TS 6-12). Mount locations and all short
## leads, dimensions and contact layouts are gameplay assumptions.
##
## Each row is relative to the imported component's origin, in millimetres.
## Socket centre, outward normal, loom anchor and scale. The AS coupler
## sits on the rear beam in front of the terminal box, clear of the doors.
const Circuit := LaneSimulation.ServiceCircuit
const Geometry := preload("res://scripts/mechanics/connector_mesh.gd")
const AS_CABLE := Circuit.AS_LEAD
const P1 := Circuit.P1
const P23 := Circuit.P23
const MOUNTS := {
	AS_CABLE: [Vector3(55,-57,-259), Vector3.FORWARD, Vector3(44,0,-60), Vector3.ONE],
	P1: [Vector3(-15,0,0), Vector3.LEFT, Vector3(9,-48,-157), Vector3(1.0,0.48,0.8)],
	P23: [Vector3(15,0,0), Vector3.RIGHT, Vector3(47,18,-159), Vector3(0.8,0.42,0.8)],
	&"table.motor": [Vector3(-35,85,0), Vector3.LEFT, Vector3(0,164,0), Vector3.ONE],
	&"sweep.motor": [Vector3(-10,75,0), Vector3.LEFT, Vector3(0,146,0), Vector3.ONE],
	&"distributor.motor": [Vector3(-60,82,0), Vector3.LEFT, Vector3(-50,132,0), Vector3.ONE],
	&"sweep.release_solenoid": [Vector3(12,0,0), Vector3.RIGHT, Vector3(87,18,0), Vector3.ONE*0.61],
	&"table.tong_solenoid": [Vector3(-18,0,0), Vector3.LEFT, Vector3(0,-21,0), Vector3.ONE*0.61],
	&"table.switch_a": [Vector3(40,14,0), Vector3.RIGHT, Vector3(0,0,-96), Vector3.ONE*0.48],
	&"switch_cluster.switch_b": [Vector3(40,0,0), Vector3.RIGHT, Vector3(0,90,0), Vector3.ONE*0.48],
	&"switch_cluster.switch_c": [Vector3(40,0,0), Vector3.RIGHT, Vector3(0,65,0), Vector3.ONE*0.48],
	&"switch_cluster.switch_d": [Vector3(40,0,0), Vector3.RIGHT, Vector3(0,90,0), Vector3.ONE*0.48],
	&"sweep.switch_sm": [Vector3(10,0,0), Vector3.RIGHT, Vector3(0,81,0), Vector3.ONE*0.48],
	&"sweep.switch_g": [Vector3(-10,54,65), Vector3.BACK, Vector3(0,70,0), Vector3.ONE*0.48],
	&"table.switch_st": [Vector3(14,0,0), Vector3.RIGHT, Vector3(0,64,0), Vector3.ONE*0.48],
	&"tower.switch_oor": [Vector3(13,0,0), Vector3.RIGHT, Vector3(44,0,-18), Vector3.ONE*0.48],
	&"table.switch_ts1": [Vector3(-14,0,0), Vector3.LEFT, Vector3(-90,30,0), Vector3.ONE*0.48],
	&"tower.switch_ts2": [Vector3(23,0,0), Vector3.RIGHT, Vector3(0,70,0), Vector3.ONE*0.48],
	&"elevator.switch_ec": [Vector3(0,0,-17), Vector3.FORWARD, Vector3(-40,50,0), Vector3.ONE*0.48],
	Circuit.LIMITER: [Vector3(16,0,0), Vector3.RIGHT, Vector3(0,-7,26), Vector3.ONE*0.51],
	Circuit.SHARK: [Vector3(8,-2,-22), Vector3.FORWARD, Vector3(-26,-12,0), Vector3.ONE*0.55],
	&"shark.pin_count_switch": [Vector3(0,0,-20), Vector3.FORWARD, Vector3(0,86,0), Vector3.ONE*0.48],
}

var plug := Node3D.new()
var socket := MeshInstance3D.new()
var lead := MeshInstance3D.new()
var detached := false
var damaged := false
var _shell := MeshInstance3D.new()
var _id: StringName
var _anchor: Vector3
var _size: Vector3
var _contacts: int
var _state := ""
var _device: MeshInstance3D
var _motor_shells: Array[MeshInstance3D] = []

## Each mounted fitting follows its own rotating holder. The switch
## and coil seat on the outer trough wall, clear of the rack.
const HOLDER_SWITCH := [Vector3(58,-13,0), Vector3.RIGHT, Vector3(14,-5,2), Vector3.ONE*0.34]
const HOLDER_COIL := [Vector3(70,-6,54), Vector3.RIGHT, Vector3(12,4,4), Vector3.ONE*0.40]


func mount(id: StringName) -> void:
	name = "ServiceConnector"
	set_meta(ComponentRegistry.META_COMPONENT, String(id))
	_id = ComponentRegistry.base_id(id)
	var seat: Array
	if _id == Circuit.DOOR:
		# The GLB gives the moving bolt the component ID. The coil is
		# fixed 50 mm above it on the shared frame, facing the rear.
		var inward := 1 if ComponentRegistry.instance_lane(id) in [0, 1, 3] else -1
		seat = [Vector3(56.4 * inward,50,-21), Vector3.FORWARD, Vector3(0,70,-40), Vector3.ONE*0.48]
	elif _id in Circuit.HOLDER_SWITCHES:
		seat = HOLDER_SWITCH
	elif _id in Circuit.HOLDER_COILS:
		seat = HOLDER_COIL
	else:
		seat = MOUNTS[_id]
	var component := ComponentRegistry.node_of(id)
	component.add_child(self)
	if _id == Circuit.DOOR:
		top_level = true
	_device = component as MeshInstance3D
	if _id in Circuit.MOTORS:
		for child: Node in component.get_children():
			if child is MeshInstance3D and child.name != &"table_motor__mesh_02" and not child.has_meta(ComponentRegistry.META_COMPONENT):
				_motor_shells.append(child)
	if _id == AS_CABLE:
		var base := MeshInstance3D.new()
		base.mesh = Geometry.shoe()
		add_child(base)
		var label := Label3D.new()
		label.text = "AS"
		label.outline_size = 0
		label.position = Vector3(0.046,0,0.0007)
		label.pixel_size = 0.00045
		add_child(label)
	global_transform = Transform3D(Basis.looking_at(-seat[1]), component.global_position + seat[0] * 0.001)
	_anchor = global_basis.inverse() * ((seat[2] - seat[0]) * 0.001)
	_size = seat[3]
	_contacts = 4 if _id in [P1, P23] else (3 if String(_id).ends_with(".motor") else 2)
	plug.name = "Plug"
	add_child(plug)
	socket.name = "Receptacle"
	socket.mesh = Geometry.housing(true, _contacts)
	socket.scale = _size
	add_child(socket)
	_shell.name = "PlugShell"
	_shell.scale = _size
	plug.add_child(_shell)
	lead.name = "ServiceLead"
	add_child(lead)
	# Triangle picking avoids introducing any new bodies to the live
	# simulator, including Jolt's deterministic pin and ball broadphase.
	socket.add_to_group(ComponentRegistry.PICK_MESH_GROUP)


func show_state(circuit: Circuit, reconnect_by_hand: bool, broken_as: bool) -> void:
	detached = reconnect_by_hand or circuit.unplugged(_id)
	damaged = broken_as or circuit.has_defect(_id, "damage")
	var removed := circuit.has_defect(_id, "removed")
	var offset := circuit.offset(_id)
	var snapped := circuit.has_defect(_id, "break_terminal")
	var proud := circuit.has_defect(_id, "unseat")
	var key := "%s/%s/%s/%s/%s/%s/%d" % [_id, detached, damaged, removed, snapped, proud, offset]
	if _id == Circuit.DOOR:
		key += "/left" if _anchor.x > 0.0 else "/right"
	if key == _state:
		return
	_state = key
	# Leave the mounting, harness and plug available on a removed switch
	# or solenoid. Hiding the parent would hide every child fitting too.
	if _device != null:
		_device.transparency = 1.0 if removed else 0.0
	for shell: MeshInstance3D in _motor_shells:
		shell.transparency = 1.0 if removed else 0.0
	socket.visible = not removed
	socket.position.y = 0.003 * offset
	_shell.mesh = Geometry.housing(false, _contacts, snapped)
	if reconnect_by_hand and _shell.is_in_group(ComponentRegistry.PICK_MESH_GROUP):
		_shell.remove_from_group(ComponentRegistry.PICK_MESH_GROUP)
	elif not reconnect_by_hand and not _shell.is_in_group(ComponentRegistry.PICK_MESH_GROUP):
		_shell.add_to_group(ComponentRegistry.PICK_MESH_GROUP)
	var handle := plug.get_node_or_null("WorkHandle_connect")
	if handle != null and not reconnect_by_hand:
		handle.free()
	if handle == null and reconnect_by_hand:
		plug.add_child(StuckObject.work_handle(ComponentRegistry.component_of(self), &"connect", AABB(
			Vector3(-0.034,-0.024,-0.030), Vector3(0.068,0.048,0.060))))
	if detached:
		var hanging := Vector3(-0.004, -0.079, 0.068) if _id == AS_CABLE else Vector3(0,-0.065,0.048) * _size.z
		plug.transform = Transform3D(Basis(Vector3.UP, 2.5) * Basis(Vector3.RIGHT, -0.45), hanging)
	else:
		var depth := 0.035 if proud else 0.028
		plug.transform = Transform3D(Basis.IDENTITY, Vector3(0,socket.position.y,depth * _size.z))
	var exit := plug.transform * Vector3(0,0,0.028 * _size.z)
	lead.mesh = Geometry.lead(key, exit, plug.basis.z, _anchor, damaged, _size.z)
