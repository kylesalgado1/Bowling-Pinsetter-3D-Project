class_name SafetyBeamSensor
extends Node
## The GS-X safety photo sensor of the playable lane pair and the controller's interlock switches,
## as the scene reports them to the core (docs/EVENTS.md switch_changed; docs/adr/0006).
##
## - safety_controller.safety_photosensor: a sender and a receiver on the masking unit's back face
##   (bb_om_47_902005_gbr p.16 items 17, 18; Track 2 places them at the two outside ends of the pair's
##   masking, 3.377 m apart). The beam is the line between the two lenses. Every physics step a ray
##   along it looks for the walking player's body (PhysicsLayers.PLAYER). Expert reports the
##   crossing to the core. Intermediate records it without tripping the pair. Only
##   changes are reported. gameplay_assumption: the beam is tested against the player only. The
##   controller's muting of the photo sensors while the masking unit works (and so pins and balls
##   in the pit) is not modelled (ADR 0006), so a flying pin never trips it.
## - safety_controller.rear_door_interlock / masking_unit_interlock: no asset models the rear doors
##   or the masking unit's guard frame (assets/README.md "GS-X parts": deferred), so nothing in the
##   scene can open them; they stay at the core's default (closed). report_interlock() is the
##   scene's report for when those parts exist (and for tests).

const GROUP: StringName = &"safety_beam_sensor"
const PHOTOSENSOR: StringName = &"safety_controller.safety_photosensor"
const INTERLOCKS: Array[StringName] = [&"safety_controller.rear_door_interlock", &"safety_controller.masking_unit_interlock"]

## The beam's ends in world space (sender lens, receiver lens); equal when there is no sensor.
var first: int = 1
var sender: Vector3 = Vector3.ZERO
var receiver: Vector3 = Vector3.ZERO
## The last reading reported to the core (true = beam interrupted).
var interrupted: bool = false
var _occupied: bool = false
## Reports sent (for tests).
var reports: int = 0


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	measure()
	EventBus.lane_reset.connect(_on_lane_reset)


static func find(tree: SceneTree) -> SafetyBeamSensor:
	return tree.get_first_node_in_group(GROUP) as SafetyBeamSensor


## Finds the two lenses from the registered photo sensor (the sender is the component node, its
## origin on the lens; the receiver is its __mesh_01, facing it across the lane).
func measure() -> void:
	sender = Vector3.ZERO
	receiver = Vector3.ZERO
	var id := PHOTOSENSOR if first == 1 else ComponentRegistry.instance_id(PHOTOSENSOR, first)
	var node: Node3D = ComponentRegistry.node_of(id)
	if node == null:
		return
	sender = node.global_position
	for mesh: MeshInstance3D in ComponentRegistry.meshes_of(id):
		if mesh == node or not String(mesh.name).contains("__mesh_01") or mesh.mesh == null:
			continue
		var box: AABB = mesh.global_transform * mesh.get_aabb()
		var face_x: float = box.position.x if absf(box.position.x - sender.x) < absf(box.end.x - sender.x) else box.end.x
		receiver = Vector3(face_x, sender.y, sender.z)


func has_beam() -> bool:
	return sender.distance_to(receiver) > 0.1


func _physics_process(_delta: float) -> void:
	if not has_beam():
		return
	var lane := LaneController.find(get_tree())
	var occupied := beam_blocked()
	if occupied and not _occupied and lane.machine_pair(first).power.contactors_on:
		lane.note_safety_skip(first, "Crossed the front beam with pair power on.")
	_occupied = occupied
	# Re-evaluate on level changes even if the player stands still.
	var now := occupied and lane.enforces_safety()
	if now != interrupted:
		interrupted = now
		reports += 1
		lane.machine_input(first, &"switch_changed", {"component_id": PHOTOSENSOR, "closed": now})


## True when the player's body crosses the beam now.
func beam_blocked() -> bool:
	var viewport: Viewport = get_viewport()
	if viewport == null or viewport.world_3d == null or not has_beam():
		return false
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(sender, receiver, PhysicsLayers.PLAYER)
	query.hit_from_inside = true
	return not viewport.world_3d.direct_space_state.intersect_ray(query).is_empty()


## The scene's report of an interlock switch (closed = door closed / masking unit down).
func report_interlock(component_id: StringName, closed: bool) -> String:
	if not INTERLOCKS.has(component_id):
		return "%s is not an interlock switch" % component_id
	LaneController.find(get_tree()).machine_input(first, &"switch_changed", {"component_id": component_id, "closed": closed})
	return ""


## A new lane pair or a load: the last reading is the one the core now holds (a load replays the
## saved switch_changed inputs, so a save taken with the beam broken comes back with it broken; a new
## pair has none: clear). The next physics step reports the beam as it is now if that differs.
func _on_lane_reset() -> void:
	var lane: LaneController = LaneController.find(get_tree())
	interrupted = lane != null and lane.pair != null and lane.machine(first).sensors.snapshot().get(String(PHOTOSENSOR), "") == "closed"
	_occupied = interrupted
