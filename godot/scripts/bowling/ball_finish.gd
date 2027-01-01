class_name BallFinish
extends RefCounted
## The look of one bowling ball. The colours are estimates, one pour for each weight. The cover
## setting decides how it is finished, and the C++ ball says where there is oil on it.

const COVER: Shader = preload("res://shaders/ball_cover.gdshader")
const HOLE := "ball_hole"
const MARK := "ball_mark"
## Must match gs::Skin in native/physics/ball_model.hpp.
const OIL_SIZE := Vector2i(256, 128)
const OIL_PERIOD_MS := 33

## Pigment, vein and pin for each weight in pounds.
const POURS: Dictionary[int, Array] = {
	6: [Color("b0567c"), Color("f0d9c4"), Color("5b1f38")],
	8: [Color("1d6b3a"), Color("b9cf6a"), Color("f0e6c8")],
	10: [Color("c4611a"), Color("5a1410"), Color("f0e6c8")],
	12: [Color("123f8f"), Color("8fc3d6"), Color("e9b23c")],
	14: [Color("4d1463"), Color("c97b4a"), Color("f0e6c8")],
	16: [Color("0d0e11"), Color("7d6a4c"), Color("c23b22")],
}
## Polish, pearl and strength of the veins for BowlingBall.COVERS.
const FINISHES: Array[Vector3] = [Vector3(0.80, 0.25, 0.55), Vector3(1.0, 0.8, 0.80), Vector3(0.12, 0.15, 0.95)]

## The ball hides the ceiling from the floor around it. For a sphere that touches the floor the
## hidden share at the distance d from the contact is (1 + (d / r)²)^-1.5. The hall's lamps throw no
## shadow of their own for the balls.
const SHADE_REACH := 2.6
const SHADE_STRENGTH := 0.95
const SHADE_DEPTH_M := 0.05

static var _shade_picture: ImageTexture = null

var _material := ShaderMaterial.new()
var _shade := Decal.new()
var _oil: ImageTexture = null
var _shown := 0
var _drawn_ms := 0
var _model: Node3D
var _rest: Transform3D
var _previous: Transform3D
var _current: Transform3D
var _tracking := false


func _init(root: Node3D, weight: int, cover: int) -> void:
	_model = root
	_rest = root.transform
	var pour: Array = POURS[weight]
	_material.shader = COVER
	_material.set_shader_parameter(&"base", pour[0])
	_material.set_shader_parameter(&"vein", pour[1])
	_material.set_shader_parameter(&"pin_color", pour[2])
	_material.set_shader_parameter(&"pour", Vector3(weight * 1.7, weight * 0.9, weight * 2.3))
	_material.set_shader_parameter(&"radius", BowlingBall.RADIUS_M)
	set_cover(cover)
	for mesh: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false) + ([root] if root is MeshInstance3D else []):
		# Coarse automatic LODs flatten the outline and break up the drilled rims on Low.
		mesh.lod_bias = 32.0
		for surface: int in mesh.mesh.get_surface_count():
			var original := mesh.mesh.surface_get_material(surface)
			if original != null and not original.resource_name.begins_with(HOLE) and not original.resource_name.begins_with(MARK):
				mesh.set_surface_override_material(surface, _material)


	_shade.top_level = true
	_shade.texture_albedo = _shade_texture()
	_shade.size = Vector3(2.0 * SHADE_REACH * BowlingBall.RADIUS_M, BowlingBall.RADIUS_M + SHADE_DEPTH_M, 2.0 * SHADE_REACH * BowlingBall.RADIUS_M)
	_shade.upper_fade = 0.01
	_shade.lower_fade = 0.25
	_shade.normal_fade = 0.6
	_shade.distance_fade_enabled = true
	_shade.distance_fade_begin = 18.0
	_shade.distance_fade_length = 6.0
	root.add_child(_shade)


## Remember consecutive physics poses. A new ball, a pickup from rest or a
## move across the room must start at its new position.
func sample(ball: BowlingBall) -> void:
	var pose := ball.global_transform
	_previous = _current if _tracking and _current.origin.distance_to(pose.origin) < BowlingBall.DIAMETER_M else pose
	_current = pose
	_tracking = not ball.freeze and not ball.sleeping


## Only the model and its upright shadow follow the render clock. A rack reset
## or a move between ticks takes effect immediately, even before the next sample.
func follow(ball: BowlingBall, fraction: float = 1.0) -> void:
	var pose := ball.global_transform
	if _tracking and not ball.freeze and not ball.sleeping and pose == _current and _previous != _current:
		pose = _previous.interpolate_with(_current, fraction)
		_model.global_transform = pose * _rest
	elif _model.transform != _rest:
		_model.transform = _rest
	_shade.global_transform = Transform3D(Basis.IDENTITY, pose.origin + Vector3.DOWN * _shade.size.y * 0.5)


## A ball that is held still, such as one under the sweep, keeps its shadow without a render clock.
func rest() -> void:
	_shade.top_level = false
	_shade.transform = _rest.affine_inverse() * Transform3D(Basis.IDENTITY, Vector3.DOWN * _shade.size.y * 0.5)


static func _shade_texture() -> ImageTexture:
	if _shade_picture == null:
		const SIDE := 128
		var image := Image.create_empty(SIDE, SIDE, true, Image.FORMAT_RGBA8)
		var edge := pow(1.0 + SHADE_REACH * SHADE_REACH, -1.5)
		for y: int in SIDE:
			for x: int in SIDE:
				var d := Vector2(x + 0.5, y + 0.5).distance_to(Vector2.ONE * SIDE * 0.5) / (SIDE * 0.5) * SHADE_REACH
				var hidden := maxf(0.0, pow(1.0 + d * d, -1.5) - edge) / (1.0 - edge)
				image.set_pixel(x, y, Color(0.0, 0.0, 0.0, hidden * SHADE_STRENGTH))
		image.generate_mipmaps()
		_shade_picture = ImageTexture.create_from_image(image)
	return _shade_picture


func set_cover(cover: int) -> void:
	var finish := FINISHES[cover]
	_material.set_shader_parameter(&"polish", finish.x)
	_material.set_shader_parameter(&"pearl", finish.y)
	_material.set_shader_parameter(&"veins", finish.z)


## Copies the oil from the C++ ball when it has changed, at most thirty times a second.
func show_oil(core: RefCounted) -> void:
	if core == null:
		return
	var changes: int = core.skin_changes()
	var now := Time.get_ticks_msec()
	if changes == _shown or now - _drawn_ms < OIL_PERIOD_MS:
		return
	_shown = changes
	_drawn_ms = now
	var image := Image.create_from_data(OIL_SIZE.x, OIL_SIZE.y, false, Image.FORMAT_R8, core.skin_image())
	if _oil == null:
		_oil = ImageTexture.create_from_image(image)
		_material.set_shader_parameter(&"oil", _oil)
	else:
		_oil.update(image)
