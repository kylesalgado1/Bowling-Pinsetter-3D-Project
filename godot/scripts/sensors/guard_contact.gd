extends RefCounted
## Sweep guard drop, OSM 2-7 and GS-TS 6-11. The hinge is a one-degree
## constraint. Check the next position before driving the body through a
## pin or ball. The small compliance and dwell are simulation estimates.

const DWELL_S := 0.12
const STEP_S := 1.0 / 240.0
const SKIN_M := 0.0015

var held_s := 0.0
var contact_center := Vector3.ZERO
## Keep the actual blocking body for the mechanic's locator, including
## a service pin or loose object that came from another machine.
var contact_body: RigidBody3D
var _rig: PinsetterView
var _lane: LaneController
var _board: MeshInstance3D
var _query := PhysicsShapeQueryParameters3D.new()
var _check_at := -1.0
var _closed := false


func setup(rig: PinsetterView, lane: LaneController) -> void:
	_rig = rig
	_lane = lane
	_board = rig._rig_node(&"sweep.board") as MeshInstance3D
	# Extrude only the actual centre plank. The gap between the legs is
	# open. A convex hull around the whole assembly would block that gap.
	var points := PackedVector3Array()
	for point: Vector3 in MachineCodeVisuals._plank_section(_board):
		for side: float in [-1.0, 1.0]:
			points.append(point + Vector3.RIGHT * side * 0.53)
	var hull := ConvexPolygonShape3D.new()
	hull.points = points
	hull.margin = 0.0005
	_query.shape = hull
	_query.margin = SKIN_M
	_query.collision_mask = PhysicsLayers.PINS | PhysicsLayers.BALL | PhysicsLayers.LOOSE | PhysicsLayers.HELD_PIN


func reset() -> void:
	_closed = false
	held_s = 0.0
	_check_at = -1.0
	contact_body = null


## Include the loose bodies within a small working clearance of the
## actual plank. A pin can have several convex shapes but only one mass.
func swept_mass() -> float:
	_query.transform = _board.global_transform
	_query.margin = 0.018
	var hits := _board.get_world_3d().direct_space_state.intersect_shape(_query, 32)
	_query.margin = SKIN_M
	var seen := {}
	var kg := 0.0
	for hit: Dictionary in hits:
		var body := hit.collider as RigidBody3D
		if body != null and not seen.has(body):
			seen[body] = true
			kg += body.mass
	return kg


func _blocked(clips: PackedStringArray, at: float) -> bool:
	var local := _rig.driver.rest_transform(_board)
	local.basis = _rig.driver.hinge_at(_board, clips, at)
	_query.transform = _board.get_parent_node_3d().global_transform * local
	for hit: Dictionary in _board.get_world_3d().direct_space_state.intersect_shape(_query, 8):
		var body := hit.collider as RigidBody3D
		if body == null or body.is_queued_for_deletion():
			continue
		contact_center = body.global_position
		contact_body = body
		# The hinge stops just short of penetration. A sleeping ball
		# under it may never see this constraint in its Jolt contacts.
		if body is BowlingBall:
			body.struck_sweep = true
		return true
	contact_body = null
	return false


func _edge(blocked: bool) -> void:
	if blocked == _closed:
		return
	_closed = blocked
	_lane.machine_input(_rig.number, &"motion_blocked", {
		"component_id": NexgenCycle.SWEEP, "blocker_id": &"", "guard_resisted": blocked})


## Check the remaining arc against the actual bodies. A reload also
## needs the last unobstructed hinge time to restore the parked blade.
func recheck() -> float:
	if not _lane.machine(_rig.number).service.conducts(&"sweep.release_solenoid"):
		return 0.0
	var clips := _rig.driver.clips_of_motion(NexgenCycle.SWEEP, &"lower_guard")
	var end := _rig.driver.duration_of(clips)
	var at := maxf(0.0, _rig.driver.motion_time(NexgenCycle.SWEEP, &"lower_guard"))
	_closed = true
	while at < end:
		var probe := minf(at + STEP_S, end)
		if _blocked(clips, probe):
			_check_at = probe
			return at
		at = probe
	_edge(false)
	reset()
	return -1.0


func still_blocked(clips: PackedStringArray) -> bool:
	if not _closed:
		return false
	if _blocked(clips, _check_at):
		return true
	_edge(false)
	reset()
	return false


func limit(motion: Dictionary, target: float, delta: float) -> float:
	var current := float(motion.time)
	# A gravity drop on another fault is constrained by the same blade,
	# but does not command a G test while the machine is already stopped.
	var parking: bool = motion.action == MachineCodeVisuals.PARK_GUARD
	# No release force, so the latch holds the blade at its upper stop.
	# Once it has fallen the coil is no longer needed.
	if not parking and current == 0.0 and not _lane.machine(_rig.number).service.conducts(&"sweep.release_solenoid"):
		held_s += delta
		if held_s >= DWELL_S and not _closed:
			_rig._on_shaft_sample(motion, false)
			_edge(true)
		return current
	# At impact the angular velocity is zero. A new free-flight step may
	# be shorter than the clearance probe, so test the retained contact
	# before advancing. The hinge can restart only when that point clears.
	if not parking and _check_at >= current:
		if _blocked(motion.clips, _check_at):
			held_s += delta
			if held_s >= DWELL_S:
				motion.gravity = true
				_edge(true)
			return current
		_edge(false)
		reset()
	if target <= current:
		if not parking:
			still_blocked(motion.clips)
		return current
	var free := current
	while free < target:
		var probe := minf(target, free + STEP_S)
		if _blocked(motion.clips, probe):
			if parking:
				return free
			_check_at = probe
			held_s += delta
			if held_s >= DWELL_S:
				motion.gravity = true
				_edge(true)
			return free
		free = probe
	if not parking:
		_edge(false)
		held_s = 0.0
	return target
