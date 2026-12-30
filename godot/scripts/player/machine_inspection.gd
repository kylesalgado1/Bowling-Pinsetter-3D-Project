@abstract
extends RefCounted
## First-person service views leave the mechanic's feet planted. Movement
## changes the lean instead of walking, and the hand follows the same eye.
const SPEED := 1.35

var lane_number: int
var home: Transform3D
var depth := 0.0
var _entry: float
var _entering := true


func _init(eye: Camera3D, number: int, entry: float) -> void:
	home = eye.transform
	lane_number = number
	_entry = entry


@abstract func available() -> bool
@abstract func look(motion: Vector2) -> void
@abstract func _apply(eye: Camera3D, delta: float) -> void


func advance(eye: Camera3D, delta: float, travel: float) -> void:
	if not is_zero_approx(travel):
		_entering = false
	if _entering:
		depth = move_toward(depth, _entry, SPEED * delta)
		_entering = depth < _entry
	else:
		depth = clampf(depth + travel * SPEED * delta, 0.0, 1.0)
	_apply(eye, delta)
