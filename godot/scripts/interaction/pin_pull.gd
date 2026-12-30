extends RefCounted
## A mouse-controlled grip on a pin inside the ball return. The mouse only
## moves the point the hand pulls toward. HandGrab drives the real body there
## with the same limited force as a carried pin, so Jolt still decides whether
## a rail, a ball or the open panel holds it back.
const METRES_PER_PIXEL := 0.0025
const MAX_HAND_SPEED := 1.35
## How far past the opening the hand can draw the pin's centre, over the rear
## grating, and to either side once it is out. gameplay_assumption: about one
## forearm from a planted crouch.
const DRAW_OUT_M := 0.46
const ASIDE_M := 0.32
const LIFT_M := 0.09

var number: int
var service: AcceleratorJam
var body: RigidBody3D
var start: Vector3
var _hand: Vector3
var _out: float
var _pulling := false


func _init(from: AcceleratorJam, pin: RigidBody3D, center: Vector3) -> void:
	service = from
	body = pin
	number = from.owner_number()
	start = center
	_hand = center
	_out = from.inspection_rim().z - DRAW_OUT_M


## Both ends have passed the uprights beside the opening.
func clear(center: Vector3) -> bool:
	return center.z <= service.inspection_rim().z - Pin.HEIGHT_M * 0.5


func progress(center: Vector3) -> float:
	return clampf((start.z - center.z) / maxf(start.z - _out, 0.001), 0.0, 1.0)


func instruction(center: Vector3) -> String:
	if clear(center):
		return "The pin is out. Let go, or drag left or right to set it aside."
	return "Hold left mouse and drag down to slide the pin out."


func move(motion: Vector2, camera: Camera3D) -> void:
	if motion.is_zero_approx():
		return
	_pulling = true
	body.sleeping = false
	_hand.z = clampf(_hand.z - motion.y * METRES_PER_PIXEL, _out, maxf(_out, start.z))
	if clear(service.pin_center(body)):
		var axis := service.inspection_rim().x
		_hand.x = clampf(_hand.x + motion.x * signf(camera.global_basis.x.x) * METRES_PER_PIXEL, axis - ASIDE_M, axis + ASIDE_M)


## The pose to pull toward during this physics tick. Before the first mouse
## movement the hand only touches the pin and exerts nothing.
func target(current: Transform3D, delta: float) -> Transform3D:
	if not _pulling:
		return current
	# The steering keeps the pin lengthwise, under the belt and over the leaf.
	var next := service.pin_pull_grip(body, current, Vector3(_hand.x, 0.0, _hand.z))
	if clear(current.origin):
		next.origin = Vector3(_hand.x, LIFT_M, minf(_hand.z, service.inspection_rim().z - Pin.HEIGHT_M * 0.5))
	next.origin = current.origin + (next.origin - current.origin).limit_length(MAX_HAND_SPEED * delta)
	return next


func pulling() -> bool:
	return _pulling
