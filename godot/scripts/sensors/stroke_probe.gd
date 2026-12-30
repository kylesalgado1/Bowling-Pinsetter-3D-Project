extends RefCounted
## Lane-local transducers for the three moving assemblies. Geometry is
## calibrated from the project's model. No elapsed times or fault codes
## enter the measurement. See docs/STROKE_FEEDBACK.md for approximations.

var _linkage: RefCounted
var _fingers_down := 0
var _cams: Array[Node3D] = []
var _home: Array[Quaternion] = []
var _tongs: Array[Node3D] = []
var _tong_open: Array[Quaternion] = []
var _fingers: Array[Node3D] = []
var _released: Array[Quaternion] = []
var _table: Node3D
var _crank: Node3D
var _guard: Node3D
var _table_home: float
var _crank_home: Quaternion
var _guard_home: Quaternion
var _guard_range: float
var _detect_range: float
var _set_range: float


func setup(rig: PinsetterView) -> void:
	_linkage = rig.driver.linkage
	for part: StringName in [&"switch_cluster.cam", &"switch_cluster.magnetic_activator"]:
		var cam := rig._rig_node(part)
		_cams.append(cam)
		_home.append(cam.quaternion)
	for spot: int in range(1, 11):
		var tong := rig._rig_node(StringName("table.spotting_tong.%02d" % spot))
		var finger := rig._rig_node(StringName("table.pinholder_switch_finger.%02d" % spot))
		_tongs.append(tong)
		_tong_open.append(tong.quaternion)
		_fingers.append(finger)
		_released.append(finger.quaternion)
	_table = rig._table_pivot()
	_crank = rig._rig_node(&"sweep.drive_shaft")
	_guard = rig._rig_node(&"sweep.board")
	_table_home = _table.position.y
	_crank_home = _crank.quaternion
	_guard_home = _guard.quaternion
	var record := ComponentRegistry.build_record(PinsetterView.ASSET)
	_guard_range = deg_to_rad(record.pivots["sweep.board"].travel.max)
	_set_range = record.pivots["table.assembly"].travel.max
	_detect_range = 0.0
	for key: Array in record.animations["table.assembly__lower_to_detect"]["keys"]:
		_detect_range = maxf(_detect_range, absf(key[1]))
	assert(_guard_range > 0.0 and _set_range > 0.0 and _detect_range > 0.0)


## Return travel from the waiting position in thousandths of stroke.
## Crank angle is unsigned, 0 at forward, 1000 at half a turn, 0 again
## when the sweep has returned. Keeping the peak distinguishes no motion
## from a full revolution even though both finish with SM closed.
func position(action: StringName) -> int:
	var travel: float
	match action:
		&"sweep_once":
			travel = _crank_home.angle_to(_crank.quaternion) / PI
		&"lower_guard", &"raise_waiting":
			travel = _guard_home.angle_to(_guard.quaternion) / _guard_range
		_:
			var span := _detect_range if action == &"lower_to_detect" else _set_range
			travel = (_table_home - _table.position.y) / span
	if _linkage != null:
		return _linkage.travel(travel, 1.0)
	return clampi(roundi(travel * 1000.0), 0, 2000)


## The magnetic activator and cam are separate pivot meshes. Shaft angle
## keeps advancing on the short-stroke plateau, independent of table height.
func rotate_cam(phase: int, detect: bool) -> void:
	var angle := (1.0 if detect else -1.0) * TAU * (phase % 1000) / 1000.0
	for i: int in _cams.size():
		_cams[i].quaternion = _home[i] * Quaternion(Vector3.RIGHT, angle)


## The rig uses ten tong pivots for the single ST rack. The virtual
## contact closes only when all are within one degree of fully open.
func tongs_open() -> bool:
	for i: int in _tongs.size():
		if _tong_open[i].angle_to(_tongs[i].quaternion) > deg_to_rad(1.0):
			return false
	return true


## At B the finger has about 5.4 degrees of usable travel in the rig.
## The halfway threshold is a simulator tolerance, not an adjustment.
func detector_mask() -> int:
	var mask := 0
	for i: int in _fingers.size():
		var displacement := _released[i].angle_to(_fingers[i].quaternion)
		var closed: bool = _linkage.contact(displacement, deg_to_rad(2.7), deg_to_rad(0.2),
			(_fingers_down & (1 << i)) != 0) if _linkage != null else displacement >= deg_to_rad(2.7)
		if closed:
			mask |= 1 << i
	_fingers_down = mask
	return mask
