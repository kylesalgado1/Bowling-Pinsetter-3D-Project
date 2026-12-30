extends RefCounted
## Equivalent output shaft. Brunswick OSM 47-902735-000 (January 2018),
## 1-32 and 2-25/26: both drives have brakes. A de-energized table locks.
## The sweep brake arrests rotation. Reflected inertia, reduction, efficiency,
## load arm, drag, brake torque and slip are explicit simulation estimates.
const Condition := preload("res://scripts/mechanics/drive_condition.gd")
const HP_W := 745.7
const EFFICIENCY := 0.78
const MAX_STEP_S := 1.0 / 480.0
const G := 9.81
## Clip durations include acceleration and the normal ten-pin load.
## A small unloaded speed reserve keeps a healthy cycle on that cadence.
const NO_LOAD_RESERVE := 1.025
## Assumed constant fraction of rated output torque during sweep braking.
const SWEEP_BRAKE_RATIO := 0.8

var native := GsPhysics.create(&"GsDrive")
var motor_rpm := 0.0
var rpm := 0.0
var torque_nm := 0.0
var drag_nm := 0.0
var payload_kg := 0.0
var slip := 0.0
## running tracks a commanded stroke. Power, rotation and a jam are
## independently observable while the command remains active.
var running := false
var powered := false
var braking := false
var jammed := false
var brake_nm := 0.0
var reaction_nm := 0.0
var motor := ""
var wear := 0.0
var _omega := 0.0
var _rated := 0.0
var _capacity := 0.0
var _inertia := 0.0


func engage(sweep: bool, period: float, condition: float) -> void:
	brake()
	running = true
	powered = true
	motor = "Sweep" if sweep else "Table"
	wear = clampf(condition, 0.0, 1.0)
	# A revolution of the equivalent output shaft spans one stroke.
	_rated = TAU * NO_LOAD_RESERVE / maxf(period, 0.2)
	_capacity = (0.25 if sweep else 0.5) * HP_W * EFFICIENCY / _rated
	_inertia = 0.32 if sweep else 0.65


func brake() -> void:
	motor_rpm = 0.0
	running = false
	powered = false
	braking = false
	jammed = false
	brake_nm = 0.0
	reaction_nm = 0.0
	_omega = 0.0
	rpm = 0.0
	drag_nm = 0.0
	torque_nm = 0.0
	payload_kg = 0.0
	slip = 0.0


## One uncommitted turn of an independent probe. No current, wear or
## time accrues on the mounted motor during a restart check.
func test_start(mass_kg: float, condition: Condition, ccw: bool = false) -> bool:
	if condition != null and not condition.available(ccw):
		return false
	if native != null:
		return _native_step(1.0 / 120.0, mass_kg, true, false, condition, ccw, false) > 0.0
	return _step(1.0 / 120.0, mass_kg, true, false, condition) > 0.0


func _native_step(dt: float, mass: float, supplied: bool, blocked: bool, condition: Condition, ccw: bool, commit: bool) -> float:
	if condition != null:
		blocked = blocked or (condition.linkage_bound and not condition.uncoupled())
		condition.sync_native(native)
	payload_kg = maxf(0.0, mass)
	var axis: PackedFloat64Array = native.travel(dt, motor == "Sweep", _rated, _omega,
		payload_kg, wear, supplied, blocked, ccw, condition != null)
	if condition != null and commit:
		condition.accept_native(native.health())
		wear = condition.wear
	_omega = axis[1]
	rpm = _omega * 60.0 / TAU
	torque_nm = axis[2]
	drag_nm = axis[3]
	slip = axis[4]
	brake_nm = axis[5]
	reaction_nm = axis[6]
	powered = axis[7] > 0
	braking = axis[8] > 0
	jammed = axis[9] > 0
	motor_rpm = axis[10]
	return axis[0]


## Integrate motor torque minus load about the output shaft, then convert
## shaft travel into the position sampled on the imported linkage curve.
func travel(delta: float, mass_kg: float, energized: bool = true, locked: bool = false, condition: Condition = null, ccw: bool = false) -> float:
	if not running or delta <= 0.0:
		return 0.0
	if native != null:
		return _native_step(delta, mass_kg, energized, locked, condition, ccw, true)
	if condition == null:
		return _step(delta, mass_kg, energized, locked)
	# Integrate health on the torque clock. A protection opening or a
	# bearing seizure affects the very next substep, including a reversal.
	var left := delta
	var elapsed := 0.0
	while left > 1.0e-12:
		var dt := minf(left, MAX_STEP_S)
		wear = condition.wear
		var supplied := energized and condition.available(ccw) and not condition.constrained()
		# Speed and torque above the belt can differ from those at the
		# mechanism. With no transmission, a free motor draws idle current.
		elapsed += _step(dt, mass_kg, supplied, locked, condition)
		if supplied and condition.uncoupled():
			# Even a stuck motor cannot hold the sweep through a split belt.
			if condition.locked():
				condition.load_step(dt, 1.0, 0.0, 0.0, ccw)
			else:
				slip = 1.0
				condition.load_step(dt, 0.05, 0.99, slip, ccw)
		elif supplied:
			if condition.brake_stuck:
				braking = true
				brake_nm = reaction_nm
			condition.load_step(dt, torque_nm / _capacity, _omega / _rated, slip, ccw)
		else:
			condition.rest(dt)
		left -= dt
	return elapsed


func _step(delta: float, mass_kg: float, energized: bool, locked: bool, condition: Condition = null) -> float:
	var coupled := condition == null or not condition.uncoupled()
	powered = energized and coupled
	braking = not energized and coupled
	jammed = locked or (condition != null and coupled and condition.locked())
	brake_nm = 0.0
	reaction_nm = 0.0
	var sweep := motor == "Sweep"
	payload_kg = maxf(0.0, mass_kg)
	var arm := 0.16 if sweep else 0.095
	var load := G * payload_kg * arm * (0.28 if sweep else 1.0)
	var moment := _inertia + payload_kg * arm * arm
	var loss := 0.08 + 0.42 * wear
	if condition != null and coupled:
		loss += condition.belt_drag()
	if jammed:
		# Rigid stop. The restraint takes the available starting torque
		# after the ordinary load. With no current there is no drive thrust.
		_omega = 0.0
		rpm = 0.0
		slip = 0.0
		torque_nm = _capacity if powered else 0.0
		drag_nm = load + _capacity * loss
		reaction_nm = maxf(0.0, torque_nm - drag_nm)
		drag_nm += reaction_nm
		return 0.0
	if not powered:
		torque_nm = 0.0
		slip = 0.0
		if not sweep:
			_omega = 0.0
			rpm = 0.0
			# The simulator retains the table pose on lost transmission.
			# Only a coupled brake supplies an actual reaction torque.
			brake_nm = load if coupled else 0.0
			drag_nm = load
			return 0.0
		return _brake_sweep(delta, moment, load + _capacity * loss)
	var elapsed := 0.0
	var left := delta
	var belt_slip := condition.extra_slip() if condition != null else 0.0
	while left > 0.0:
		var dt := minf(left, MAX_STEP_S)
		var fraction := _omega / _rated
		drag_nm = load + _capacity * (loss + 0.035 * fraction)
		# Torque decreases near governed speed. A resistant shaft
		# slips under load, a stopped shaft cannot reverse the motor.
		torque_nm = _capacity * clampf(0.115 + 6.0 * (1.0 - fraction), 0.0, 1.0)
		slip = clampf(wear * (0.10 + 0.12 * drag_nm / _capacity), 0.0, 0.35) + belt_slip
		var previous := _omega
		_omega = clampf(_omega + (torque_nm - drag_nm) * dt / moment, 0.0, _rated)
		elapsed += (previous + _omega) * 0.5 * NO_LOAD_RESERVE / _rated * (1.0 - slip) * dt
		left -= dt
	rpm = _omega * 60.0 / TAU
	return elapsed


## Integrate only until first rest. The short runout results from inertia
## against an applied brake. An uncoupled sweep has only passive resistance.
func _brake_sweep(delta: float, moment: float, resistance: float) -> float:
	if _omega == 0.0:
		drag_nm = 0.0
		return 0.0
	brake_nm = _capacity * SWEEP_BRAKE_RATIO if braking else 0.0
	drag_nm = resistance + brake_nm
	var deceleration := drag_nm / moment
	var stop_s := _omega / deceleration
	var start := _omega
	_omega = 0.0 if delta >= stop_s else start - deceleration * delta
	rpm = _omega * 60.0 / TAU
	return (start + _omega) * 0.5 * NO_LOAD_RESERVE / _rated * minf(delta, stop_s)
