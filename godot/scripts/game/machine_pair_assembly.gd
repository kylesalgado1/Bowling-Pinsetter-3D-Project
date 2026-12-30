class_name MachinePairAssembly
extends RefCounted
## Mount a left and a right machine on two lane datums. Distances are in metres.
## See docs/GS_SERIES_REFERENCE.md. The animated odd GLB is the carrier of the
## pair equipment so its clip paths, pick colliders and asset metadata stay valid.
## Reflection applies only to handed subassemblies. Both motor banks stay left.

const PARTNER_SPACING_M: float = 1.860
const PAIR_PITCH_M: float = 3.520
const CHANNEL_X: float = PARTNER_SPACING_M * 0.5
## PinDeck distinguishes the moving belts from the turn wedges on the same assembly.
const SHARK_BELTS: StringName = &"SharkBelts"
const RIGHT_CONTROLS: Dictionary = {
	"nexgen.stop_run_switch": 360.0,
	"nexgen.reset_button": 167.0,
	"nexgen.set_button": 167.0,
}
var odd_number: int
var machines: Array[Node3D]
var equipment: Dictionary[StringName, Node3D] = {}


static func center(index: int) -> float:
	return floori(index * 0.5) * PAIR_PITCH_M + (PARTNER_SPACING_M if index % 2 else 0.0)


## Index only the roots, not the collision/lettering children with the same ID.
static func components(root: Node) -> Dictionary[StringName, Node3D]:
	var result: Dictionary[StringName, Node3D] = {}
	for node: Node in root.find_children("*", "Node3D", true, false):
		var extras: Dictionary = node.get_meta(&"extras", {})
		var id: StringName = StringName(extras.get("component_id", ""))
		if not id.is_empty() and not result.has(id):
			result[id] = node
	return result


## Donated switches have already been reparented. Remove the discarded
## subtree alone from both physical picking and registry resolution.
static func _retire(node: Node3D) -> void:
	ComponentRegistry.unregister_scene(node)
	node.free()


static func fit_lane(lane: Node3D, even: bool) -> void:
	var parts := components(lane)
	if even:
		# The left kickback must have the physical opening for the right lane.
		_reflect(parts[&"lane.pit"], lane.global_position.x)
		for id: StringName in [&"lane.mechanic_walkway", &"lane.capping", &"lane.ball_rack"]:
			_retire(parts[id])
	else:
		parts[&"lane.mechanic_walkway"].global_position.x = lane.global_position.x + CHANNEL_X
	# The hanging curtain is a separate rubber sheet in the lane asset.
	# Its lower edge leaves the transport band unobstructed. Approximate
	# flex by absorbing pin impacts, leaving the scored ball's path alone.
	var curtain := parts[&"lane.pit"].get_node("lane_pit__mesh_01") as MeshInstance3D
	var sheet := BoxShape3D.new()
	sheet.size = curtain.get_aabb().size
	var stop := _pin_contact(curtain, "PitCurtain", sheet)
	stop.position = curtain.get_aabb().get_center()
	stop.physics_material_override = PhysicsMaterial.new()
	stop.physics_material_override.absorbent = true
	stop.physics_material_override.bounce = 1.0


## These material-specific submeshes have no imported collider of their
## own. Pin contact follows the same local basis as the visible surface.
static func _pin_contact(surface: MeshInstance3D, label: String, geometry: Shape3D) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = label
	body.collision_layer = PhysicsLayers.PIN_CONTACT
	body.collision_mask = PhysicsLayers.LOOSE
	body.set_meta(ComponentRegistry.META_COMPONENT, ComponentRegistry.component_of(surface))
	var collider := CollisionShape3D.new()
	collider.shape = geometry
	body.add_child(collider)
	surface.add_child(body)
	return body


func assemble(number: int, left: Node3D, right: Node3D) -> void:
	odd_number = number
	machines = [left, right]
	var odd := components(left)
	var even := components(right)
	# The turn wedges and pulley shafts are already solid. Fit each
	# round belt from its own faces, preserving the gap around the fin
	# and the lower return flight (OSM Fig. 1-8).
	for parts: Dictionary in [odd, even]:
		var belts := parts[&"shark.assembly"].get_node("shark_assembly__mesh_01") as MeshInstance3D
		var loops := belts.mesh.create_trimesh_shape()
		loops.backface_collision = true
		_pin_contact(belts, SHARK_BELTS, loops)
	for id: StringName in [&"ball_accelerator.assembly", &"ball_return.transition_track", &"nexgen.assembly", &"safety_controller.assembly"]:
		equipment[id] = odd[id]
	# Preserve the second independent locking bolt before removing the redundant drive.
	even[&"ball_return.ball_door_solenoid"].reparent(even[&"ball_return.assembly"])
	for id: StringName in [&"ball_accelerator.assembly", &"ball_return.transition_track",
			&"wiring.ball_lift_cable", &"wiring.foul_optical_trigger_cable", &"safety_controller.assembly",
			&"power.main_cable", &"power.supply_connections"]:
		if is_instance_valid(even.get(id)):
			_retire(even[id])
	# The transport band drive stays on the left, including on even lanes.
	for id: StringName in [&"ball_return.ball_door", &"ball_return.ball_door_solenoid",
			&"ball_return.ball_cushion", &"ball_detector.assembly"]:
		_reflect(even[id], right.global_position.x)
	var shock_mount: Node3D = even[&"ball_return.assembly"].get_node("ball_return_assembly__mesh_01")
	_reflect(shock_mount, right.global_position.x)
	# Face the rear controls into the passage without reversing the lettering.
	var center_box: Vector3 = even[&"controls.rear_control_box"].global_position
	var opposite := center_box
	opposite.x = 2.0 * right.global_position.x - center_box.x
	var turn := Basis(Vector3.UP, PI)
	for id: StringName in [&"controls.rear_control_box", &"controls.mechanic_stop_switch"]:
		var control: Node3D = even[id]
		var pose := control.global_transform
		control.global_transform = Transform3D(turn * pose.basis, opposite + turn * (pose.origin - center_box))
	_mount_panel(odd, even)
	_label_cabinet(odd[&"safety_controller.assembly"])


func _label_cabinet(cabinet: Node3D) -> void:
	# The second cabinet stands between 02 and 03. Mark the pair it controls
	# on the 100 x 40 mm nameplate near the top of the door.
	var plate := Label3D.new()
	plate.name = "PowerPair"
	plate.text = "%02d / %02d" % [odd_number, odd_number + 1]
	plate.font_size = 48
	plate.pixel_size = 0.00054
	plate.outline_size = 0
	plate.position = Vector3(-0.04, 0.20, -0.072)
	plate.rotation.y = PI
	cabinet.add_child(plate)


func _mount_panel(odd: Dictionary, even: Dictionary) -> void:
	var panel: Node3D = odd[&"nexgen.assembly"]
	var donor: Node3D = even[&"nexgen.assembly"]
	# Static right-hand key caps, toggle and legends are replaced by actual
	# actuators from the donor. Use the same Fig 6-1 grid as nexgen.py.
	for suffix: String in ["03", "04", "05", "10"]:
		var detail: Node3D = panel.get_node("nexgen_assembly__mesh_" + suffix)
		detail.hide()
	for key: String in RIGHT_CONTROLS:
		var control: Node3D = even[key]
		var reference: Node3D = odd[key]
		control.name = "Right_" + key.replace(".", "_")
		control.reparent(panel)
		control.global_transform = reference.global_transform
		control.global_position.x += float(RIGHT_CONTROLS[key]) * 0.35 / 552.0
	# The even-side loom terminates in the original cable bundle on the front
	# crossmember. Carry it through a supported conduit to the right bank.
	_bridge_loom(panel, donor.global_position)
	_retire(donor)


static func _bridge_loom(panel: Node3D, tail: Vector3) -> void:
	var material: Material = CenterBuilding.Surfaces.part("frame_steel")
	var high := Vector3(tail.x, 2.54, tail.z - 0.14)
	var head := panel.global_position + Vector3(0.17, 0.10, 0.0)
	var bottom := tail + Vector3(0, 0.145, -0.08)
	var path := [head, head + Vector3(0.045, 0, -0.14), Vector3(head.x + 0.045, high.y, high.z),
		high, Vector3(high.x, bottom.y, high.z), bottom]
	for i: int in range(1, path.size()):
		var start: Vector3 = path[i - 1]
		var end: Vector3 = path[i]
		var run := MeshInstance3D.new()
		var pipe := CylinderMesh.new()
		pipe.height = start.distance_to(end) + 0.018
		pipe.top_radius = 0.017
		pipe.bottom_radius = pipe.top_radius
		pipe.radial_segments = 12
		pipe.material = material
		run.mesh = pipe
		run.name = "PairConduit%d" % i
		panel.get_parent().add_child(run)
		run.global_transform = Transform3D(Basis(Quaternion(Vector3.UP, (end - start).normalized())), start.lerp(end, 0.5))


static func _reflect(node: Node3D, axis_x: float) -> void:
	var pose := node.global_transform
	pose.origin.x = 2.0 * axis_x - pose.origin.x
	pose.basis = Basis.FLIP_X * pose.basis
	node.global_transform = pose
