class_name ShotGuide
extends Control
## A lane-space aiming guide projected through the active camera. It never determines a hit.
## Red and blue describe which adjustment is active, not whether a shot is good.

const MOVE: Color = Color("ff3544")
const CURVE: Color = Color("157fff")
const EDGE: Color = Color(0.025, 0.05, 0.09, 0.65)

var path: PackedVector3Array = PackedVector3Array()
var curve_mode: bool = false
var _bowler: Bowler = null
var _head_z: float = 0.0
var _dirty: bool = true


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)


func setup(bowler: Bowler, head_z: float) -> void:
	_bowler = bowler
	_head_z = head_z
	_dirty = true


func update_shot() -> void:
	_dirty = true


func _process(_delta: float) -> void:
	if not is_instance_valid(_bowler) or not _bowler.input_enabled or _bowler.ui_captured or not _bowler.can_throw():
		visible = false
		return
	var rig: CameraRig = CameraRig.find(get_tree())
	visible = rig == null or not rig.is_focusing()
	if not is_visible_in_tree():
		return
	if _dirty:
		curve_mode = _bowler.curve_mode
		path = _bowler.preview_path(_head_z)
		_dirty = false
	# The camera can move independently of the predicted path.
	queue_redraw()


func _draw() -> void:
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null or path.size() < 2:
		return
	var line: PackedVector2Array = PackedVector2Array()
	for point: Vector3 in path:
		if camera.is_position_behind(point):
			return
		line.append(camera.unproject_position(point))
	var tint: Color = CURVE if curve_mode else MOVE
	var scale_px: float = clampf(size.y / 720.0, 0.85, 2.0)
	var base: Vector2 = line[0]
	var end: Vector2 = line[-1]
	# The lateral rail follows the legal stance range. In curve mode show the initial tangent
	# as a dashed reference against the predicted hook.
	if not curve_mode:
		var left: Vector3 = Vector3(-Bowler.STANCE_LIMIT_M, path[0].y, path[0].z)
		var right: Vector3 = Vector3(Bowler.STANCE_LIMIT_M, path[0].y, path[0].z)
		draw_line(camera.unproject_position(left), camera.unproject_position(right), EDGE, 3.0 * scale_px, true)
	elif not is_zero_approx(_bowler.spin):
		var dir: Vector3 = _bowler.direction()
		var straight: Vector3 = path[0] + dir * ((path[-1].z - path[0].z) / dir.z)
		draw_dashed_line(base, camera.unproject_position(straight), EDGE, 1.7 * scale_px, 4.0 * scale_px)
	draw_polyline(line, EDGE, 5.5 * scale_px, true)
	draw_polyline(line, tint, 3.5 * scale_px, true)
	# White centre and chevrons stay legible over lane markings.
	draw_circle(base, 9.0 * scale_px, EDGE, true, -1.0, true)
	draw_circle(base, 7.5 * scale_px, tint, true, -1.0, true)
	draw_circle(base, 3.5 * scale_px, Color.WHITE, true, -1.0, true)
	for sign_x: float in [-1.0, 1.0]:
		var side: Vector2 = Vector2(sign_x * scale_px, 0.0)
		var rise: Vector2 = Vector2.UP * (5.5 * scale_px)
		var arrow: PackedVector2Array = PackedVector2Array([
			base + side * 16.0 + rise, base + side * 22.0, base + side * 16.0 - rise])
		draw_polyline(arrow, EDGE, 5.0 * scale_px, true)
		draw_polyline(arrow, tint, 3.2 * scale_px, true)
	# Stop at the lane edge when headed for a gutter.
	draw_circle(end, 3.5 * scale_px, EDGE, true, -1.0, true)
	draw_circle(end, 2.5 * scale_px, tint, true, -1.0, true)
