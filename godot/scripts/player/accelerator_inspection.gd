extends "res://scripts/player/machine_inspection.gd"
## A mechanic leans over the rear lip. The body stays on the grating.
## The first part of the movement lines up with the channel. The rest
## passes under the cover, stopping short of the panel and any rear jam.
const ENTRY := 0.55
const LOOK_LIMIT := Vector2(0.65, 0.48)

var service: AcceleratorJam
var _offset := Vector2.ZERO
var _rim: Vector3
var _focus: Vector3


func _init(access: AcceleratorJam, eye: Camera3D) -> void:
	super(eye, access.inspection_lane(), ENTRY)
	service = access
	_rim = service.inspection_rim()
	_focus = service.inspection_target()
	# A jammed pin or a ball in the rear pocket can be closer than the hinge.
	_rim.z = minf(_rim.z, _focus.z - 0.44)


func available() -> bool:
	return is_instance_valid(service) and service.inspection_ready()


func look(motion: Vector2) -> void:
	_offset = (_offset - motion).clamp(-LOOK_LIMIT, LOOK_LIMIT)


func _apply(eye: Camera3D, delta: float) -> void:
	var lean := smoothstep(0.0, ENTRY, depth)
	var deeper := clampf((depth - ENTRY) / (1.0 - ENTRY), 0.0, 1.0)
	var origin := eye.get_parent_node_3d().global_transform * home
	var at := _rim + Vector3(0.0, -0.04, 0.28) * deeper
	_focus = _focus.lerp(service.inspection_target(), 1.0 - exp(-9.0 * delta))
	var pose := Transform3D(Basis.looking_at(_focus - at, Vector3.UP), at)
	pose.basis = pose.basis * Basis(Vector3.UP, _offset.x) * Basis(Vector3.RIGHT, _offset.y)
	eye.global_transform = origin.interpolate_with(pose, lean)
