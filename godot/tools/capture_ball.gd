extends Node
## Pictures of the bowling balls in the real hall: every weight, every cover, and a hook ball during and
## after a throw with the oil that it took from the lane.
##
##     godot --path godot --disable-vsync res://tools/capture_ball.tscn -- --out=/folder [--preset=high]

const MAIN: PackedScene = preload("res://scenes/bowling_center/main.tscn")

var out: String = OS.get_user_data_dir().path_join("captures")
var preset: StringName = &"high"
var center: BowlingCenter = null
var picture: SubViewport = null
var camera: Camera3D = null


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
		elif arg.begins_with("--preset="):
			preset = StringName(arg.trim_prefix("--preset="))
	DirAccess.make_dir_recursive_absolute(out)
	_run.call_deferred()


func _run() -> void:
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	picture = SubViewport.new()
	picture.size = Vector2i(1920, 1080)
	picture.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(picture)
	center = MAIN.instantiate() as BowlingCenter
	picture.add_child(center)
	await _frames(20)
	UiRoot.find(get_tree()).close_all()
	for layer: Node in center.find_children("*", "CanvasLayer", true, false):
		(layer as CanvasLayer).visible = false
	center.graphics.apply_preset(preset)
	camera = Camera3D.new()
	camera.near = 0.02
	picture.add_child(camera)
	camera.make_current()
	await _frames(90)
	await _row()
	await _throw()
	get_tree().quit()


func _row() -> void:
	var balls: Array[BowlingBall] = []
	for i: int in 6:
		var ball := BowlingBall.create(BowlingBall.WEIGHTS_LB[i])
		ball.freeze = true
		center.add_child(ball)
		ball.global_position = Vector3(-0.625 + 0.25 * i, BowlingBall.RADIUS_M, 1.2)
		ball.global_basis = Basis.from_euler(Vector3(0.75, 0.35 * (i - 2.5) * -0.5, 0.0))
		balls.append(ball)
	await _frames(3)
	for cover: int in BowlingBall.COVERS.size():
		for ball: BowlingBall in balls:
			ball.set_cover(cover)
		_look(Vector3(0.0, 0.55, 2.35), Vector3(0.0, 0.08, 1.2), 42.0)
		await _save("weights_cover_%d" % cover)
	_look(Vector3(0.37, 0.42, 1.55), Vector3(0.375, 0.13, 1.2), 34.0)
	for angle: int in 4:
		balls[4].global_basis = Basis(Vector3.UP, angle * PI / 2.0) * Basis.from_euler(Vector3(0.9, 0.0, 0.0))
		await _save("close_%d" % angle)
	for ball: BowlingBall in balls:
		ball.queue_free()


func _throw() -> void:
	var bowler := center.lane.bowler
	var ball := center.lane.ball
	ball.set_weight(int(OS.get_environment("BALL")) if OS.has_environment("BALL") else 12)
	ball.set_cover(2)
	bowler.set_rev_rate(330.0)
	bowler.set_axis_rotation(-32.0)
	bowler.set_stance(0.40, Bowler.START_DEFAULT_M)
	await _frames(5)
	bowler.throw_ball(0.75)
	for mark: float in [-3.0, -12.0, -17.0]:
		while ball.global_position.z > mark:
			await get_tree().physics_frame
		ball._finish.follow(ball)
		_look(ball.global_position + Vector3(0.25, 0.22, 0.42), ball.global_position, 40.0)
		await _save("lane_%d" % int(-mark))
	if ball._finish._oil != null:
		ball._finish._oil.get_image().save_png(out.path_join("oil_map.png"))
	var waited := 0
	while not center.lane.ball_return.on_rack and waited < 6000:
		waited += 1
		await get_tree().physics_frame
	# Turn the ball so that its track faces the camera. Only the pictures do this.
	ball.freeze = true
	ball.global_basis = Basis(Vector3.RIGHT, 0.5) * Basis(Vector3.UP, PI)
	await _frames(3)
	for angle: int in 3:
		var around := Vector3(0.0, 0.30, 0.42).rotated(Vector3.UP, angle * 1.2 - 1.2)
		_look(ball.global_position + around, ball.global_position, 34.0)
		await _save("rack_%d" % angle)


func _look(from: Vector3, to: Vector3, fov: float) -> void:
	camera.fov = fov
	camera.look_at_from_position(from, to)


func _save(name_: String) -> void:
	var tree := get_tree()
	tree.paused = true
	for i: int in 3:
		RenderingServer.force_draw()
		await tree.process_frame
	RenderingServer.force_draw()
	picture.get_texture().get_image().save_png(out.path_join(name_ + ".png"))
	tree.paused = false


func _frames(count: int) -> void:
	for i: int in count:
		await get_tree().process_frame
