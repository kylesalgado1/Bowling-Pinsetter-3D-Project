extends Node
## Where the next ten pins are through one whole frame of bowling at machine 1: two real balls, a
## respot and a new rack. It checks on every physics tick what holds the waiting pins and whether that
## moves, and prints the result. With --film it also saves every picture, seen from the side with the
## near half of the machine cut away.
##
##     godot --path godot --fixed-fps 30 --minimized res://tools/capture_waiting_rack.tscn -- --out=/folder [--film]

const MAIN: PackedScene = preload("res://scenes/bowling_center/main.tscn")
const HOME_MM: float = 2.0
const LIMIT_S: float = 60.0

var out: String = ""
var film: bool = false
var aim: float = 0.9
var center: BowlingCenter = null
var deck: PinDeck = null
var cycle: PinsetterCycle = null
var table: Node3D = null
var picture: SubViewport = null
var home_y: float = 0.0
var now_s: float = 0.0
var lowest_table_mm: float = 0.0
var frames: int = 0
var times: Array[float] = []
var _rolling_until: float = -1.0
## Pin -> its place when the table left home.
var parked: Dictionary[Pin, Vector3] = {}
var largest_drop_mm: float = 0.0
var largest_shift_mm: float = 0.0
## Body -> [its place when first touched, its largest movement in mm, on the table].
var holding: Dictionary[Node3D, Array] = {}
var away: bool = false
var states: Dictionary[Pin, int] = {}
var waiting_at: Dictionary[Pin, Vector3] = {}
var drops: Array[Dictionary] = []
var sets: Array[Dictionary] = []
var rows: Array[Dictionary] = []
var _tilt: Dictionary[Pin, float] = {}


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
			DirAccess.make_dir_recursive_absolute(out)
		elif arg.begins_with("--aim="):
			aim = float(arg.trim_prefix("--aim="))
		elif arg == "--film":
			film = true
	process_physics_priority = 1000
	set_physics_process(false)
	_run.call_deferred()


func _run() -> void:
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	picture = SubViewport.new()
	picture.size = Vector2i(1280, 720)
	picture.audio_listener_enable_3d = false
	picture.msaa_3d = Viewport.MSAA_4X
	picture.render_target_update_mode = SubViewport.UPDATE_ALWAYS if film else SubViewport.UPDATE_DISABLED
	add_child(picture)
	if film:
		get_window().disable_3d = true
		RenderingServer.render_loop_enabled = false
	center = MAIN.instantiate() as BowlingCenter
	picture.add_child(center)
	for i: int in 3:
		await get_tree().physics_frame
	UiRoot.find(get_tree()).close_all()
	center.lane.controller.start_lane(4201, Config.MODE_FREE_BOWLING)
	for layer: Node in center.find_children("*", "CanvasLayer", true, false):
		(layer as CanvasLayer).visible = false
	if film:
		center.graphics.apply_preset(&"medium")
		var camera := Camera3D.new()
		picture.add_child(camera)
		camera.position = Vector3(-3.2, 1.28, -18.72)
		camera.look_at(Vector3(0.0, 0.80, -18.72))
		camera.fov = 27.0
		camera.near = 2.67
		camera.make_current()
	cycle = center.lane.cycle
	deck = cycle.deck
	table = deck._carriage
	await _seconds(2.5)
	home_y = table.global_position.y
	set_physics_process(true)
	center.lane.bowler.set_aim(aim)
	await _ball()
	await _ball()
	await _seconds(2.0)
	_report()


func _ball() -> void:
	var bowler: Bowler = center.lane.bowler
	await _until(func() -> bool: return bowler.can_throw() and not cycle.running and deck.rack_ready(), "the lane is ready")
	bowler.throw_ball(0.75)
	await _until(func() -> bool: return cycle.running, "the machine starts")
	await _until(func() -> bool: return not cycle.running, "the machine is done")


func _seconds(time: float) -> void:
	await get_tree().create_timer(time, false).timeout


func _until(done: Callable, what: String) -> void:
	var until: float = now_s + LIMIT_S
	while not done.call():
		if now_s > until:
			print("GS_RACK missed: ", what, " ", center.lane.controller.displayed_code())
			return
		await get_tree().physics_frame


func _physics_process(delta: float) -> void:
	now_s += delta
	var travel_mm: float = (table.global_position.y - home_y) * 1000.0
	lowest_table_mm = minf(lowest_table_mm, travel_mm)
	var was_away: bool = away
	away = travel_mm < -HOME_MM
	if away and not was_away:
		parked.clear()
		for pin: Pin in deck.pins:
			if pin.state == Pin.State.DISTRIBUTOR and pin.spot > 0 and pin.linear_velocity.length() < 0.05:
				parked[pin] = pin.global_position
	var waiting: int = 0
	var loaded: int = 0
	for pin: Pin in deck.pins:
		var before: int = states.get(pin, pin.state)
		states[pin] = pin.state
		if pin.state == Pin.State.DISTRIBUTOR and pin.spot > 0:
			waiting += 1
			if not away:
				waiting_at[pin] = pin.global_position if not deck.transfers._targets.has(pin.spot) else waiting_at.get(pin, pin.global_position)
			elif parked.has(pin):
				_watch_waiting(pin)
		if pin.state == Pin.State.HOLDER:
			loaded += 1
			_tilt[pin] = rad_to_deg(pin.global_basis.y.angle_to(Vector3.UP))
			if before == Pin.State.DISTRIBUTOR:
				var from: Vector3 = waiting_at.get(pin, pin.global_position)
				drops.append({"spot": pin.spot, "table_mm": travel_mm, "fell_mm": (from.y - pin.global_position.y) * 1000.0,
					"sideways_mm": (from.x - pin.global_position.x) * 1000.0, "lengthways_mm": (from.z - pin.global_position.z) * 1000.0, "lies_at_deg": _tilt[pin]})
		elif before == Pin.State.HOLDER:
			sets.append({"spot": pin.spot, "table_mm": travel_mm, "stands_at_deg": rad_to_deg(pin.global_basis.y.angle_to(Vector3.UP))})
	rows.append({"t": now_s, "table_mm": travel_mm, "waiting": waiting, "loaded": loaded})


func _watch_waiting(pin: Pin) -> void:
	var moved: Vector3 = pin.global_position - parked[pin]
	largest_drop_mm = maxf(largest_drop_mm, absf(moved.y) * 1000.0)
	largest_shift_mm = maxf(largest_shift_mm, Vector2(moved.x, moved.z).length() * 1000.0)
	for hit: Dictionary in pin.contacts_at(pin.global_transform, PhysicsLayers.WORLD | PhysicsLayers.PIN_CONTACT, 0.002):
		var body: Node3D = hit.collider as Node3D
		if body is Pin:
			continue
		if not holding.has(body):
			holding[body] = [body.global_position, 0.0, table.is_ancestor_of(body)]
		holding[body][1] = maxf(holding[body][1], (body.global_position - (holding[body][0] as Vector3)).length() * 1000.0)


## Only the machine's work is filmed, not the balls on their way.
func _process(delta: float) -> void:
	if not film:
		return
	# The tool draws for itself: the engine's own loop stops while the window is covered.
	RenderingServer.force_draw(false, delta)
	if cycle == null or not is_physics_processing():
		return
	if cycle.running:
		_rolling_until = now_s + 2.0
	if now_s < _rolling_until:
		picture.get_texture().get_image().save_jpg(out.path_join("%05d.jpg" % frames), 0.9)
		times.append(now_s)
		frames += 1


func _report() -> void:
	set_physics_process(false)
	var names: Dictionary[String, Array] = {}
	for body: Node3D in holding:
		var id: String = str(ComponentRegistry.component_of(body))
		var name_of: String = id if not id.is_empty() else str(body.name)
		if not names.has(name_of):
			names[name_of] = [0, 0.0, false]
		names[name_of][0] += 1
		names[name_of][1] = maxf(names[name_of][1], holding[body][1])
		names[name_of][2] = names[name_of][2] or holding[body][2]
	var result: Dictionary = {"lowest_table_mm": lowest_table_mm, "waiting_moved_up_or_down_mm": largest_drop_mm, "waiting_moved_aside_mm": largest_shift_mm,
		"holding": names, "drops": drops, "sets": sets, "frames": frames, "times": times, "rows": rows.filter(func(row: Dictionary) -> bool: return roundi(float(row["t"]) * 120.0) % 12 == 0)}
	FileAccess.open(out.path_join("waiting_rack.json"), FileAccess.WRITE).store_string(JSON.stringify(result, "\t"))
	print("GS_RACK done")
	get_tree().quit(0)
