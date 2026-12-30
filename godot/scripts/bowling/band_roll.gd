extends RefCounted
## The moving sheet drives the pin forward and turns it about its long
## axis. Keep the committed spin and pitch with this pin across handoffs.
const BELLY := Pin.PROFILE[5]
const HEAD := Pin.PROFILE[14]
const BODY := Vector4(Pin.MASS_KG, Pin.MOMENTS.y, Pin.MOMENTS.x, Pin.COG_HEIGHT_M)
const REST_TILT := atan((BELLY.y - HEAD.y) / (HEAD.x - BELLY.x))
const ARM := Pin.COG_HEIGHT_M - BELLY.x
const PITCH_INERTIA := Pin.MOMENTS.x + Pin.MASS_KG * (ARM * ARM + BELLY.y * BELLY.y)
## GsReturn.pin_roll output in radians, metres, seconds and newtons.
enum { PHASE, SPIN, TILT, PITCH_RATE, TRAVEL, SPEED, DRAG, SIDE_STEP }

static var _profile := PackedVector2Array(Pin.PROFILE)
var phase := 0.0
var spin := 0.0
var tilt := 0.0
var _pitch_rate := 0.0
var drag_n := 0.0
## Angular displacement and rate about the vertical through the mass centre.
var yaw := Vector2.ZERO


func _init(incoming_spin: float) -> void:
	spin = incoming_spin


func stop() -> void:
	yaw.y = 0.0
	spin = 0.0
	_pitch_rate = 0.0
	drag_n = 0.0


## A blocked trial can be re-solved against the stop without spending a
## second tick of torque. Motion contains belt speed, pin speed and gap.
func trial(solver: RefCounted, axis: Basis, motion: Vector3, friction: float, gravity: float,
		delta: float, lifting := false) -> PackedFloat64Array:
	return solver.pin_roll(Vector4(phase, spin, tilt, _pitch_rate), BODY, motion,
		Vector3(friction, Pin.BOUNCE, gravity), _profile, axis.y.x, delta, lifting)


func commit(state: PackedFloat64Array) -> void:
	phase = state[PHASE]
	spin = state[SPIN]
	tilt = state[TILT]
	_pitch_rate = state[PITCH_RATE]
	drag_n = state[DRAG]


static func orientation(axis: Basis, angle: float, pitch: float) -> Basis:
	var tipped := Basis(axis.y.cross(Vector3.DOWN).normalized(), pitch) * axis
	return tipped * Basis(Vector3.UP, angle)


func angular_velocity(axis: Vector3, solver: RefCounted = null) -> Vector3:
	if solver != null:
		return solver.band_spin(axis, spin, _pitch_rate, yaw.y)
	return axis * spin + Vector3.UP * yaw.y


func fallback(axis: Basis, slip: float, gravity: float, delta: float) -> Basis:
	var target_spin := signf(axis.y.x) * slip / BELLY.y
	var torque := Pin.FRICTION * Pin.MASS_KG * gravity * BELLY.y
	var old := spin
	spin = move_toward(spin, target_spin, torque / Pin.MOMENTS.y * delta)
	phase = wrapf(phase + 0.5 * (old + spin) * delta, -PI, PI)
	# Gravity lowers the head until both contact rings share the load.
	if tilt < REST_TILT or _pitch_rate < 0.0:
		_pitch_rate += Pin.MASS_KG * gravity * ARM / PITCH_INERTIA * delta
		tilt += _pitch_rate * delta
		if tilt >= REST_TILT:
			tilt = REST_TILT
			_pitch_rate = -_pitch_rate * Pin.BOUNCE if _pitch_rate > 0.65 else 0.0
	return orientation(axis, phase, tilt)
