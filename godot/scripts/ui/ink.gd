class_name Ink
extends RefCounted
## Shapes for drawings that are repeated while the game runs: discs, rings, outlines, ribbons, marks.
##
## Godot's own circles, polylines, outlined rectangles and flat style boxes make a new vertex buffer
## every time they are drawn, and a frame that does so waits until the graphics chip has finished the
## frame before it. Measured in the finished hall that is 5.6 ms a frame, a fall from about 115 to 50
## frames per second, no matter how small the shape is. Filled rectangles, lines, quads and pictures
## need no buffer, so everything here is made of those. tests/game/test_ink.gd keeps it that way.

## Width of the soft edge, in logical pixels.
const SOFT: float = 0.8
## Radii of the stored discs and rings, in pixels of the stored picture, and the largest one shown.
const STORED: Array[int] = [4, 8, 16, 32, 64, 128]
const LARGEST: float = 110.0
## Half of the opening between two quarters of a sight, as an angle.
const OPENING: float = 0.26
## Calls that make a buffer. A script that draws again and again must not contain them.
const COSTLY: Array[String] = ["draw_circle(", "draw_arc(", "draw_polyline(", "draw_polyline_colors(", "draw_polygon(",
	"draw_colored_polygon(", "draw_multiline(", "draw_multiline_colors(", "draw_dashed_line(", "draw_style_box(", "draw_mesh(", ", false, "]

## By size, width of the line in quarters of a pixel (0 for a disc) and whether it is a sight.
static var _pictures: Dictionary[Vector3i, ImageTexture] = {}


static func disc(on: CanvasItem, at: Vector2, radius: float, color: Color) -> void:
	if radius <= LARGEST:
		_stamp(on, at, radius, 0.0, color)
		return
	var left: PackedVector2Array = PackedVector2Array()
	var right: PackedVector2Array = PackedVector2Array()
	for i: int in 33:
		var turn: Vector2 = Vector2.from_angle(PI * i / 32.0 - PI * 0.5) * radius
		left.append(at + Vector2(-turn.x, turn.y))
		right.append(at + turn)
	strip(on, left, right, color)
	arc(on, at, radius, 0.0, TAU, color, 1.0)


## A circle line. `radius` runs to the middle of the line.
static func ring(on: CanvasItem, at: Vector2, radius: float, color: Color, width: float) -> void:
	if radius > LARGEST:
		arc(on, at, radius, 0.0, TAU, color, width)
	else:
		_stamp(on, at, radius + width * 0.5, width, color)


## A ring in four quarters around a place, for marks that move with the picture. Eight arcs would do the
## same with 200 times as many calls.
static func sight(on: CanvasItem, at: Vector2, radius: float, color: Color, width: float) -> void:
	_stamp(on, at, radius + width * 0.5, width, color, true)


static func arc(on: CanvasItem, at: Vector2, radius: float, from: float, to: float, color: Color, width: float) -> void:
	var steps: int = clampi(ceili(absf(to - from) * sqrt(radius) * 1.6), 3, 96)
	var points: PackedVector2Array = PackedVector2Array()
	for i: int in steps + 1:
		points.append(at + Vector2.from_angle(lerpf(from, to, float(i) / steps)) * radius)
	ribbon(on, points, color, width)


## The outline of a rectangle, its line centred on the edge like draw_rect's.
static func outline(on: CanvasItem, box: Rect2, color: Color, width: float = 1.0) -> void:
	var out: Rect2 = box.grow(width * 0.5)
	var inner: float = out.size.y - 2.0 * width
	on.draw_rect(Rect2(out.position, Vector2(out.size.x, width)), color)
	on.draw_rect(Rect2(out.position.x, out.end.y - width, out.size.x, width), color)
	on.draw_rect(Rect2(out.position.x, out.position.y + width, width, inner), color)
	on.draw_rect(Rect2(out.end.x - width, out.position.y + width, width, inner), color)


## A filled rectangle with a line just inside its edge.
static func plate(on: CanvasItem, box: Rect2, ground: Color, edge: Color, width: float = 1.0) -> void:
	on.draw_rect(box, ground)
	outline(on, box.grow(-width * 0.5), edge, width)


## A line through all points with mitred joints and soft edges.
static func ribbon(on: CanvasItem, points: PackedVector2Array, color: Color, width: float) -> void:
	var count: int = points.size()
	if count < 2:
		return
	var solid: float = maxf(0.0, width * 0.5 - SOFT * 0.5)
	var clear: Color = Color(color, 0.0)
	var strength: Color = Color(color, color.a * minf(1.0, width / SOFT))
	var body: PackedColorArray = PackedColorArray([strength, strength, strength, strength])
	var fade: PackedColorArray = PackedColorArray([strength, strength, clear, clear])
	var none: PackedVector2Array = PackedVector2Array()
	var closed: bool = count > 2 and points[0].is_equal_approx(points[-1])
	var last: Vector2 = Vector2.ZERO
	for i: int in count:
		var before: Vector2 = points[i - 1] if i > 0 else (points[-2] if closed else points[0])
		var after: Vector2 = points[i + 1] if i < count - 1 else (points[1] if closed else points[-1])
		var first: Vector2 = (points[i] - before).normalized()
		var second: Vector2 = (after - points[i]).normalized()
		var side: Vector2 = (first + second).normalized().orthogonal() if first + second != Vector2.ZERO else second.orthogonal()
		side *= minf(2.0, 1.0 / maxf(0.35, side.dot((second if second != Vector2.ZERO else first).orthogonal())))
		if i > 0:
			var a: Vector2 = points[i - 1]
			var b: Vector2 = points[i]
			if solid > 0.0:
				on.draw_primitive(PackedVector2Array([a + last * solid, b + side * solid, b - side * solid, a - last * solid]), body, none)
			on.draw_primitive(PackedVector2Array([a + last * solid, b + side * solid, b + side * (solid + SOFT), a + last * (solid + SOFT)]), fade, none)
			on.draw_primitive(PackedVector2Array([a - last * solid, b - side * solid, b - side * (solid + SOFT), a - last * (solid + SOFT)]), fade, none)
		last = side


## A chart line of many points: one soft line for each piece.
static func trace(on: CanvasItem, points: PackedVector2Array, color: Color, width: float) -> void:
	for i: int in range(1, points.size()):
		on.draw_line(points[i - 1], points[i], color, width, true)


static func dashes(on: CanvasItem, from: Vector2, to: Vector2, color: Color, width: float, dash: float) -> void:
	var length: float = from.distance_to(to)
	var way: Vector2 = (to - from).normalized()
	var at: float = 0.0
	while at < length:
		on.draw_line(from + way * at, from + way * minf(at + dash, length), color, width)
		at += dash * 2.0


## A filled convex shape with soft edges, its points in order around it.
static func shape(on: CanvasItem, points: PackedVector2Array, color: Color) -> void:
	var none: PackedVector2Array = PackedVector2Array()
	var solid: PackedColorArray = PackedColorArray([color])
	for i: int in range(1, points.size() - 1, 2):
		if i + 2 < points.size():
			on.draw_primitive(PackedVector2Array([points[0], points[i], points[i + 1], points[i + 2]]), solid, none)
		else:
			on.draw_primitive(PackedVector2Array([points[0], points[i], points[i + 1]]), solid, none)
	var middle: Vector2 = Vector2.ZERO
	for point: Vector2 in points:
		middle += point / points.size()
	var fade: PackedColorArray = PackedColorArray([color, color, Color(color, 0.0), Color(color, 0.0)])
	for i: int in points.size():
		var a: Vector2 = points[i]
		var b: Vector2 = points[(i + 1) % points.size()]
		on.draw_primitive(PackedVector2Array([a, b, b + (b - middle).normalized() * SOFT, a + (a - middle).normalized() * SOFT]), fade, none)


## A shape given by its left and its right edge, from top to bottom.
static func strip(on: CanvasItem, left: PackedVector2Array, right: PackedVector2Array, color: Color) -> void:
	var solid: PackedColorArray = PackedColorArray([color])
	for i: int in range(1, left.size()):
		on.draw_primitive(PackedVector2Array([left[i - 1], right[i - 1], right[i], left[i]]), solid, PackedVector2Array())


## Discs, rings and sights are stored once as pictures, a little larger than they are shown.
static func _stamp(on: CanvasItem, at: Vector2, radius: float, width: float, color: Color, quarters: bool = false) -> void:
	var size: int = STORED[-1]
	for each: int in STORED:
		if each >= radius * 1.5:
			size = each
			break
	var line: int = maxi(4, roundi(4.0 * width * size / radius)) if width > 0.0 else 0
	var half: Vector2 = Vector2.ONE * radius * (size + 1.0) / size
	on.draw_texture_rect(_picture(Vector3i(size, line, int(quarters))), Rect2(at - half, half * 2.0), false, color)


## One quarter is worked out, and only from the line's inner edge on. The others are its mirror images.
static func _picture(key: Vector3i) -> ImageTexture:
	if _pictures.has(key):
		return _pictures[key]
	var half: int = key.x + 1
	var inner: float = key.x - key.y * 0.25
	var quarter: Image = Image.create_empty(half, half, false, Image.FORMAT_LA8)
	quarter.fill(Color(1.0, 1.0, 1.0, 1.0 if key.y == 0 else 0.0))
	for y: int in half:
		var first: int = maxi(0, floori(sqrt(maxf(0.0, (inner - 1.0) ** 2 - (y + 0.5) ** 2))) - 1)
		var last: int = half if key.y == 0 else mini(half, ceili(sqrt(maxf(0.0, (key.x + 1.0) ** 2 - (y + 0.5) ** 2))) + 1)
		for x: int in range(first, last):
			var from_middle: Vector2 = Vector2(x + 0.5, y + 0.5)
			var out: float = from_middle.length()
			var alpha: float = clampf(key.x + 0.5 - out, 0.0, 1.0)
			if key.y > 0:
				alpha *= clampf(out - inner + 0.5, 0.0, 1.0)
			if key.z > 0 and alpha > 0.0:
				var turn: float = from_middle.angle()
				alpha *= clampf((minf(turn, PI * 0.5 - turn) - OPENING) * out + 0.5, 0.0, 1.0)
			quarter.set_pixel(x, y, Color(1.0, 1.0, 1.0, alpha))
	var whole: Image = Image.create_empty(half * 2, half * 2, false, Image.FORMAT_LA8)
	for corner: Vector2i in [Vector2i(1, 1), Vector2i(0, 1), Vector2i(0, 0), Vector2i(1, 0)]:
		whole.blit_rect(quarter, Rect2i(0, 0, half, half), corner * half)
		if corner.x == corner.y:
			quarter.flip_x()
		else:
			quarter.flip_y()
	_pictures[key] = ImageTexture.create_from_image(whole)
	return _pictures[key]
