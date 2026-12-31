extends Node
## Render the actual top run at unit aspect. Isolate the cord by cropping
## the view in X and hiding the rest of the machine, including the pin.
## Run with a renderer and pass the destination directory after --.
const Layout := preload("res://scripts/bowling/distributor_layout.gd")
const LAYER := 1 << 19
const HEIGHT := 0.06
var folder := "user://belt_review"
var hall: BowlingLane
var gauge: Line2D


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	if not OS.get_cmdline_user_args().is_empty():
		folder = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(folder)
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	hall = BowlingLane.new()
	add_child(hall)
	# The section uses a dedicated environment. Keep the hall lights
	# out of its rendering pass.
	for lamp: Node in hall.find_children("*", "Light3D", true, false):
		(lamp as Light3D).visible = false
	await _frames(40)
	var deck := hall.views[0].deck
	if deck.belts.solver == null or DisplayServer.get_name() == "headless":
		push_error("Belt review needs native physics and a rendering device")
		get_tree().quit(1)
		return
	# Measure the actual tangent on the outboard cord of the first run, the left inner lane.
	var mesh := deck._part(&"distributor.belt") as MeshInstance3D
	var target := Vector3(Layout.LANES[1] - Layout.GAP, PinDeck.BELT_TOP, -18.72)
	var point := target
	var best := INF
	for p: Vector3 in deck.belts._feed_mesh._rest:
		var world := mesh.to_global(p)
		var error := world.distance_to(target)
		if error < best:
			best = error
			point = world
	# As in the loaded-cord test, isolate this rubber from nearby
	# station steel so the pin's weight is carried by the cord alone.
	const CORD_LAYER := 1 << 30
	var cord := mesh.get_node("CordRun1") as StaticBody3D
	cord.collision_layer |= CORD_LAYER
	var pin := deck.pins[1]
	var along := Basis(Vector3.RIGHT, -PI * 0.5)
	var bearing := point + Vector3.UP * (PinDeck.PIN_RADIUS_M + 0.004)
	pin.spot = 0
	pin.release_at(Transform3D(along, bearing - along.y * (Pin.HEIGHT_M * 0.5)), Pin.State.DISTRIBUTOR)
	pin.collision_layer = 0
	pin.collision_mask = CORD_LAYER
	await _frames(12)
	await get_tree().process_frame
	mesh.layers = LAYER
	var camera := Camera3D.new()
	camera.cull_mask = LAYER
	camera.environment = Environment.new()
	camera.environment.background_mode = Environment.BG_COLOR
	camera.environment.background_color = Color("263344")
	camera.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	camera.environment.ambient_light_color = Color.WHITE
	camera.environment.ambient_light_energy = 1.6
	hall.add_child(camera)
	camera.set_orthogonal(HEIGHT, 0.018, 0.062)
	camera.global_position = point + Vector3(-0.04, -0.006, 0.0)
	camera.look_at(camera.global_position + Vector3.RIGHT, Vector3.UP)
	camera.make_current()
	var size := get_viewport().get_visible_rect().size
	var y := camera.unproject_position(point).y
	var color := Color("91ebdc")
	_line([Vector2(0, y), Vector2(size.x, y)], color)
	var base := Vector2(size.x - 48.0, size.y - 44.0)
	var scale := Vector2.LEFT * size.y * 0.01 / HEIGHT
	_line([base + scale - Vector2(0, 10), base + scale, base, base - Vector2(0, 10)], color)
	_label("10 mm", base + scale * 0.5 - Vector2(33, 43), 20, color)
	gauge = _line([], Color.WHITE)
	_label("LANE 1    /    DISTRIBUTOR    /    INNER CORD", Vector2(48, 38), 18, color)
	_label("Pulley tangent", Vector2(48, y - 38), 19, color)
	_label("Side section    •    Pin hidden for measurement", Vector2(48, size.y - 68), 20, Color.WHITE)
	var title := _label("", Vector2(46, 74), 38, Color.WHITE)
	var reading := _label("", Vector2(48, 138), 23, Color.WHITE)
	if not pin.get_colliding_bodies().has(cord):
		push_error("The pin must bear on the measured run")
		get_tree().quit(1)
		return
	title.text = "Pin on the belt"
	var loaded := await _shot(mesh, deck, point, reading, "01-loaded")
	await _frames(60)
	await get_tree().process_frame
	if pin.to_global(Vector3.UP * Pin.HEIGHT_M).z <= point.z:
		push_error("The pin has not cleared the probe")
		get_tree().quit(1)
		return
	title.text = "Pin rolled clear"
	var empty := await _shot(mesh, deck, point, reading, "02-empty")
	get_tree().quit(0 if loaded > empty and empty > 0.0 else 1)


func _line(points: PackedVector2Array, tint: Color) -> Line2D:
	var line := Line2D.new()
	line.points = points
	line.width = 2
	line.default_color = tint
	add_child(line)
	return line


func _label(content: String, at: Vector2, size: int, tint: Color) -> Label:
	var label := Label.new()
	label.text = content
	label.position = at
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", tint)
	add_child(label)
	return label


func _shot(mesh: MeshInstance3D, deck: PinDeck, point: Vector3, label: Label, name: String) -> float:
	var sample := deck.belts.reading(point, false)
	label.text = "Deflection %.2f mm     •     Tension %.2f N" % [sample.x * 1000.0, sample.y]
	var camera := get_viewport().get_camera_3d()
	var a := camera.unproject_position(point)
	var b := camera.unproject_position(point + Vector3.DOWN * sample.x)
	gauge.points = PackedVector2Array([a - Vector2(8, 0), a + Vector2(8, 0), a, b, b - Vector2(8, 0), b + Vector2(8, 0)])
	await RenderingServer.frame_post_draw
	# Check a vertex read back from the actual display surface.
	var top := -INF
	var vertices: PackedVector3Array = mesh.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	for p: Vector3 in vertices:
		p += mesh.global_position
		if absf(p.x - point.x) < 0.008 and absf(p.z - point.z) < 0.0001:
			top = maxf(p.y, top)
	var deflection := point.y - top
	var ray := PhysicsRayQueryParameters3D.create(point + Vector3.UP * 0.004, point + Vector3.DOWN * 0.015, PhysicsLayers.WORLD)
	var hit := deck.get_world_3d().direct_space_state.intersect_ray(ray)
	if hit.is_empty() or ComponentRegistry.component_of(hit.collider) != &"distributor.belt":
		push_error("Missing distributor collision at " + name)
		return -1.0
	var contact: float = point.y - hit.position.y
	print(name, " mesh ", deflection * 1000, " mm    collision ", contact * 1000, " mm    cord centre ", sample.x * 1000, " mm")
	var path := folder.path_join(name + ".png")
	if absf(sample.x - deflection) > 0.000005 or absf(contact - deflection) > 0.00005 \
			or get_viewport().get_texture().get_image().save_png(path) != OK:
		push_error("Unable to verify belt geometry or save " + path)
		return -1.0
	return deflection


func _frames(n: int) -> void:
	for i: int in n:
		await get_tree().physics_frame
