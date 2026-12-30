class_name LaneSensors
extends Node3D
## The lane's physical detectors (docs/EVENTS.md "Physics -> core"), built as trigger volumes at
## the registered parts' places:
## - foul line: the bowler's sliding foot crossing the foul line during a delivery -> foul_detected;
## - gutters: the ball's centre inside a gutter channel -> gutter_entered(side);
## - ball detector: the photocell beam to its reflector (GS-TS p.6-14: a photocell with
##   reflector) broken by the ball -> ball_detected.
## Each fires at most once per delivery. A delivery is open from ball_released to pins_settled.
## Volume sizes are gameplay_assumption; their places come from the registry nodes.

const EYE := &"ball_detector.photocell"
const BEAM_THICKNESS_M: float = 0.01

var _delivery_open: bool = false
var _foul_sent: bool = false
var _gutter_sent: bool = false
var _in_beam := false
var _ball_seen: bool = false
var _foul_area: Area3D = null
var _delivery_ball: BowlingBall


func setup() -> void:
	var floor_scene := get_parent() as BowlingLane
	if floor_scene != null:
		_delivery_ball = floor_scene.ball
	_build_foul_line()
	_build_gutter(&"lane.gutter.01", &"left")
	_build_gutter(&"lane.gutter.02", &"right")
	_build_ball_detector()
	EventBus.ball_released.connect(_on_ball_released)
	EventBus.pins_settled.connect(_on_pins_settled)


func delivery_open() -> bool:
	return _delivery_open


func _on_ball_released(_ball_id: StringName, _weight_lb: float) -> void:
	_delivery_open = true
	_foul_sent = false
	_gutter_sent = false
	_ball_seen = false
	# A foot already over the line at the release (it slid over during the approach) is a foul too.
	if _foul_area != null and not _foul_area.get_overlapping_bodies().is_empty():
		_on_foul_body(null)


func _on_pins_settled(_mask: int) -> void:
	_delivery_open = false


func _build_foul_line() -> void:
	var line: Node3D = ComponentRegistry.node_of(&"lane.foul_line")
	var z: float = line.global_position.z if line != null else 0.0
	# Beyond the line on the lane side: lane and gutters, from the line to 3 m down the lane.
	var area: Area3D = _area("FoulLineSensor", Vector3(0.0, 1.1, z - 0.0095 - 1.5), Vector3(1.6, 2.2, 3.0))
	area.collision_mask = PhysicsLayers.FOOT
	area.body_entered.connect(_on_foul_body)
	_foul_area = area


func _on_foul_body(_body: Node3D) -> void:
	if _delivery_open and not _foul_sent:
		_foul_sent = true
		EventBus.foul_detected.emit()


func _build_gutter(id: StringName, side: StringName) -> void:
	var box: AABB = ComponentRegistry.world_aabb(id)
	if box.size == Vector3.ZERO:
		push_error("LaneSensors: %s is not registered" % id)
		return
	# Only the channel: a ball whose centre is out past the lane edge.
	var inner_x: float = 0.56
	var x_min: float = maxf(box.position.x, inner_x) if side == &"right" else box.position.x
	var x_max: float = box.end.x if side == &"right" else minf(box.end.x, -inner_x)
	var center: Vector3 = Vector3((x_min + x_max) / 2.0, 0.05, box.get_center().z)
	var area: Area3D = _area("GutterSensor_%s" % side, center, Vector3(absf(x_max - x_min), 0.3, box.size.z))
	area.collision_mask = PhysicsLayers.BALL
	area.body_entered.connect(_on_gutter_body.bind(side))


func _on_gutter_body(body: Node3D, side: StringName) -> void:
	if body == _delivery_ball and _delivery_open and not _gutter_sent:
		_gutter_sent = true
		EventBus.gutter_entered.emit(side)


func _build_ball_detector() -> void:
	var cell: Node3D = ComponentRegistry.node_of(EYE)
	var reflector: Node3D = ComponentRegistry.node_of(&"ball_detector.reflector")
	if cell == null or reflector == null:
		push_error("LaneSensors: ball detector parts are not registered")
		return
	var a: Vector3 = cell.global_position
	var b: Vector3 = reflector.global_position
	var center: Vector3 = (a + b) / 2.0
	var area: Area3D = _area("BallDetectorBeam", center, Vector3(absf(a.x - b.x), BEAM_THICKNESS_M, BEAM_THICKNESS_M))
	area.collision_mask = PhysicsLayers.BALL
	area.body_entered.connect(_on_beam_body)
	area.body_exited.connect(_on_beam_clear)


func _on_beam_body(body: Node3D) -> void:
	if body != _delivery_ball or not _delivery_open:
		return
	# Preserve the interrupted beam level independently of the one-shot
	# delivery edge. A rebound can break the beam a second time.
	_in_beam = true
	EventBus.switch_changed.emit(EYE, true)
	if not _ball_seen:
		_ball_seen = true
		EventBus.ball_detected.emit()


func _on_beam_clear(body: Node3D) -> void:
	if body == _delivery_ball and _in_beam:
		_in_beam = false
		EventBus.switch_changed.emit(EYE, false)


func _area(area_name: String, center: Vector3, size: Vector3) -> Area3D:
	var area: Area3D = Area3D.new()
	area.name = area_name
	area.collision_layer = PhysicsLayers.SENSORS
	area.monitorable = false
	var shape: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = size
	shape.shape = box
	area.add_child(shape)
	add_child(area)
	area.global_position = center
	return area
