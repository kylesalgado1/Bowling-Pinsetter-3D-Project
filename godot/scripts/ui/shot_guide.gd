class_name ShotGuide
extends Control
## A lane-space aiming guide projected through the active camera. It never determines a hit.
## The house paints name the active adjustment, oxblood to move and green to curve. Neither says
## whether a shot is good, and neither is one of the interface's status colours.

const MOVE: Color = Color("93301f")
const CURVE: Color = Color("235c4b")
const EDGE: Color = Color(0.09, 0.09, 0.1, 0.65)

var path: PackedVector3Array = PackedVector3Array()
var curve_mode: bool = false
var _bowler: Bowler = null
var _head_z: float = 0.0
var _dirty: bool = true
## What the last drawing was seen from. Standing still, the guide does not have to be drawn again.
var _view: Array = []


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
	# The camera can move independently of the predicted path.
	var camera: Camera3D = get_viewport().get_camera_3d()
	var view: Array = [camera.get_camera_transform(), camera.get_camera_projection(), size] if camera != null else []
	if _dirty or view != _view:
		_view = view
		queue_redraw()
	_dirty = false


func _draw() -> void:
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null or path.size() < 2:
		return
	var scale_px: float = clampf(size.y / 720.0, 0.85, 2.0)
	# Points that fall together far down the lane add nothing to the line.
	var line: PackedVector2Array = PackedVector2Array()
	for i: int in path.size():
		if camera.is_position_behind(path[i]):
			return
		var spot: Vector2 = camera.unproject_position(path[i])
		if line.is_empty() or i == path.size() - 1 or spot.distance_squared_to(line[-1]) > 36.0 * scale_px * scale_px:
			line.append(spot)
	var tint: Color = CURVE if curve_mode else MOVE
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
		Ink.dashes(self, base, camera.unproject_position(straight), EDGE, 1.7 * scale_px, 4.0 * scale_px)
	Ink.ribbon(self, line, EDGE, 5.5 * scale_px)
	Ink.ribbon(self, line, tint, 3.5 * scale_px)
	# White centre and chevrons stay legible over lane markings.
	Ink.disc(self, base, 9.0 * scale_px, EDGE)
	Ink.disc(self, base, 7.5 * scale_px, tint)
	Ink.disc(self, base, 3.5 * scale_px, UiTheme.TEXT_COLOR)
	for sign_x: float in [-1.0, 1.0]:
		var side: Vector2 = Vector2(sign_x * scale_px, 0.0)
		var rise: Vector2 = Vector2.UP * (5.5 * scale_px)
		var arrow: PackedVector2Array = PackedVector2Array([
			base + side * 16.0 + rise, base + side * 22.0, base + side * 16.0 - rise])
		Ink.ribbon(self, arrow, EDGE, 5.0 * scale_px)
		Ink.ribbon(self, arrow, tint, 3.2 * scale_px)
	# Stop at the lane edge when headed for a gutter.
	Ink.disc(self, end, 3.5 * scale_px, EDGE)
	Ink.disc(self, end, 2.5 * scale_px, tint)
