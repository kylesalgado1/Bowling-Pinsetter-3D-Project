class_name MachineCodeVisuals
extends Node
## What EJ and BA leave in the machine, shown from the core's component conditions (the core
## decides every one; this node only shows them and gives the hands something to grab). Owned by
## PinsetterView (sync_from_core / reset / component_state_changed).
##
## EJ (GS-TS-47-902739-000 p.6-12, EJ items 1-2; GS-X OM bb_om_47_902005_gbr p.38):
## - pin_at_top_bracket: elevator.top_bracket obstruction "pin". A pin lying across the top of the
##   elevator's front opening, pressed up under the top bracket between it and the lifting run
##   (Track 2: the bracket spans the top of the front opening under the top cover; the pin is
##   reached over the distributor, and seen from behind through the chains once the guard is off).
##   The manual part is OM p.38 step 3a ("Check for pins jammed in the elevator") and step 4
##   (remove the cause). That the pin sticks against the top bracket (the gray bracket with the
##   green circle sticker) is field_experience (Kyle): no manual page names that bracket or a
##   sticker (data/documentation/fault_facts.json elevator_top_bracket; EJ.json
##   clear_pin_at_top_bracket). Grabbing it is clear_obstruction on elevator.top_bracket.
## - pin_at_bottom: elevator.assembly obstruction "pin". A pin lying across the bottom of the
##   elevator above its lower gear; grabbing it is clear_obstruction on elevator.assembly.
##   Where each pin lies is gameplay_assumption: no manual page names the top bracket (it is Kyle's
##   field_experience, see above), and OM p.38 says only "pins jammed in the elevator".
## - flipped_shovel: ElevatorDrive; the rear guard: ElevatorRearGuard.
## BA (p.6-12, BA items 1-2):
## - ball_in_accelerator uses real BowlingBall bodies managed by AcceleratorJam.
## - pin_in_accelerator sits near the rear of the channel (gameplay_assumption),
##   grabbing it is clear_obstruction on ball_accelerator.assembly.
## - as_cable_disconnected: ball_accelerator.as_cable connection_status "disconnected". The cable's
##   plug at the accelerator's terminal box end (Track 2: "AS cable from the accelerator terminal box
##   to the right-hand face of the Nexgen box") is shown pulled out of its socket and hanging, with a
##   work handle: grabbing it is "connect" on the cable, decided by the core. Which end comes loose
##   is gameplay_assumption (the manual says only "disconnected").
## - as_cable_broken: electrical "open_circuit". A visible break near the plug (the two cut ends,
##   gameplay_assumption); the repair is the core's "replace" on the cable (inspect it first).

const TOP_BRACKET: StringName = &"elevator.top_bracket"
const ELEVATOR: StringName = &"elevator.assembly"
const ACCELERATOR: StringName = &"ball_accelerator.assembly"
const AS_CABLE: StringName = &"ball_accelerator.as_cable"
## Over the top bracket, toward the elevator's chain (metres, gameplay_assumption).
## Under the bracket, between it and the lifting run (metres, gameplay_assumption).
const TOP_PIN_BELOW_M: float = 0.045
const TOP_PIN_BACK_M: float = 0.035
## The bottom pin: over the elevator's lower gear (metres above the assembly's lowest point).
const BOTTOM_PIN_ABOVE_M: float = 0.24
## In the accelerator: from its rear end (metres).
const ACCELERATOR_FROM_REAR_M: float = 0.15
## The plug: a box this size at the cable's accelerator end, hanging this far below its socket.
const PLUG_SIZE: Vector3 = Vector3(0.05, 0.035, 0.07)
const PLUG_DROP_M: float = 0.16
## Blender-frame fallback of the cable's accelerator end (build record objects origin).
const FALLBACK_SOCKET: Vector3 = Vector3(0.929, 0.295, -19.95753)

var _view: PinsetterView = null
var _plug: Node3D = null
var _break: Node3D = null


func setup(view: PinsetterView) -> void:
	_view = view


func reset() -> void:
	sync_from_core()


func sync_from_core() -> void:
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null:
		return
	for id: StringName in [TOP_BRACKET, ELEVATOR, ACCELERATOR]:
		_show_obstruction(id, lane.physical_field(id, ComponentStore.FIELD_OBSTRUCTION))
	_show_cable(str(lane.physical_field(AS_CABLE, ComponentStore.FIELD_CONNECTION)), str(lane.physical_field(AS_CABLE, ComponentStore.FIELD_ELECTRICAL)))


func on_component_state(id: StringName, field: StringName, value: Variant) -> void:
	if field == ComponentStore.FIELD_OBSTRUCTION and id in [TOP_BRACKET, ELEVATOR, ACCELERATOR]:
		_show_obstruction(id, value)
	elif id == AS_CABLE and (field == ComponentStore.FIELD_CONNECTION or field == ComponentStore.FIELD_ELECTRICAL):
		sync_from_core()


## The AS cable's plug shown out of its socket (null while connected).
func unplugged_plug() -> Node3D:
	return _plug if _plug != null and is_instance_valid(_plug) else null


func cable_break() -> Node3D:
	return _break if _break != null and is_instance_valid(_break) else null


func _show_obstruction(id: StringName, value: Variant) -> void:
	var kind: String = "none" if value == null else str(value)
	if kind == "none" or kind.is_empty() or (id == ACCELERATOR and kind == "ball"):
		if _view.stuck_object(id) != null:
			_view.remove_stuck_object(id)
		return
	if _view.stuck_object(id) != null and str(_view.stuck_object(id).get_meta(StuckObject.META_KIND, "")) == kind:
		return
	var node: Node3D = ComponentRegistry.node_of(id)
	if node == null:
		return
	var at: Vector3 = Vector3.ZERO
	match id:
		TOP_BRACKET:
			var bracket: AABB = ComponentRegistry.world_aabb(TOP_BRACKET)
			at = Vector3(bracket.get_center().x, bracket.position.y - TOP_PIN_BELOW_M, bracket.position.z - TOP_PIN_BACK_M)
		ELEVATOR:
			var elevator: AABB = ComponentRegistry.world_aabb(&"elevator.shovel")
			if elevator.size == Vector3.ZERO:
				elevator = ComponentRegistry.world_aabb(ELEVATOR)
			at = Vector3(elevator.get_center().x, elevator.position.y + BOTTOM_PIN_ABOVE_M, elevator.get_center().z)
		ACCELERATOR:
			var channel: AABB = ComponentRegistry.world_aabb(ACCELERATOR)
			var radius: float = 0.03
			at = Vector3(channel.get_center().x, channel.position.y + 0.12 + radius, channel.position.z + ACCELERATOR_FROM_REAR_M)
	# Pins in the accelerator lie along its channel (Z), the others across the elevator (X).
	var basis: Basis = Basis(Vector3.UP, PI / 2.0) if id == ACCELERATOR else Basis.IDENTITY
	var placement: Transform3D = node.global_transform.affine_inverse() * Transform3D(basis, at)
	_view.show_stuck_object(id, kind, &"clear_obstruction", placement, null, StuckObject.LAYOUT_CENTERED)


func _show_cable(connection: String, electrical: String) -> void:
	var unplugged: bool = connection == "disconnected"
	var broken: bool = electrical == "open_circuit"
	if not unplugged and unplugged_plug() != null:
		_plug.queue_free()
		_plug = null
	if not broken and cable_break() != null:
		_break.queue_free()
		_break = null
	var cable: Node3D = ComponentRegistry.node_of(AS_CABLE)
	if cable == null:
		return
	var socket: Vector3 = cable.global_position if cable.global_position != Vector3.ZERO else FALLBACK_SOCKET
	if unplugged and unplugged_plug() == null:
		_plug = Node3D.new()
		_plug.name = "AsCablePlugUnplugged"
		_plug.set_meta(ComponentRegistry.META_COMPONENT, String(AS_CABLE))
		cable.add_child(_plug)
		# Hanging toward the box's open rear end (Track 2's ball box has no rear wall).
		_plug.global_transform = Transform3D(Basis(Vector3.RIGHT, -0.5), socket + Vector3(0.0, -PLUG_DROP_M, -0.12))
		_plug.add_child(_box(PLUG_SIZE, Vector3.ZERO, Color(0.08, 0.08, 0.09)))
		# The pins of the plug, bright so the open end reads.
		_plug.add_child(_box(Vector3(0.03, 0.012, 0.01), Vector3(0.0, 0.0, -PLUG_SIZE.z * 0.5 - 0.005), Color(0.8, 0.65, 0.2)))
		# The lead from the plug up to where the cable runs.
		_plug.add_child(_box(Vector3(0.012, PLUG_DROP_M + 0.04, 0.012), Vector3(0.0, (PLUG_DROP_M + 0.04) * 0.5, PLUG_SIZE.z * 0.5), Color(0.45, 0.46, 0.48)))
		_plug.add_child(StuckObject.work_handle(AS_CABLE, &"connect", AABB(-PLUG_SIZE * 0.5 - Vector3.ONE * 0.03, PLUG_SIZE + Vector3.ONE * 0.06)))
	if broken and cable_break() == null:
		_break = Node3D.new()
		_break.name = "AsCableBreak"
		cable.add_child(_break)
		_break.global_position = socket + Vector3(-0.08, 0.02, 0.25)
		# Two frayed ends with a gap between (copper showing).
		_break.add_child(_box(Vector3(0.014, 0.014, 0.05), Vector3(0.0, 0.0, -0.045), Color(0.45, 0.46, 0.48)))
		_break.add_child(_box(Vector3(0.014, 0.014, 0.05), Vector3(0.0, -0.01, 0.045), Color(0.45, 0.46, 0.48)))
		_break.add_child(_box(Vector3(0.008, 0.008, 0.012), Vector3(0.0, 0.0, -0.014), Color(0.85, 0.45, 0.2)))
		_break.add_child(_box(Vector3(0.008, 0.008, 0.012), Vector3(0.0, -0.01, 0.014), Color(0.85, 0.45, 0.2)))


static func _box(size: Vector3, at: Vector3, color: Color) -> MeshInstance3D:
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = size
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.6
	mesh.material = material
	var instance: MeshInstance3D = MeshInstance3D.new()
	instance.mesh = mesh
	instance.position = at
	return instance
