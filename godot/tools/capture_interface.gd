extends Node
## Pictures of the interface over the real game, for the documentation and for checking a layout.
## The whole game runs inside a sub-viewport of the wanted size, so the picture does not depend on the
## window or on the desktop's scaling.
##
##     godot --path godot --minimized res://tools/capture_interface.tscn -- --out=/folder \
##         --size=1920x1080 --shots="title;bowler;mechanic;mechanic:mechanic_details"
##
## A shot is "<start>:<step>,<step>…". The start is title, bowler or mechanic. A step is an input action to
## press, "panel=<script name>" to call open() on a panel, "wait=<seconds>", "fault=<code>",
## "cycles=<lane numbers, 124 for three of them>" to run a machine cycle there and wait for it, "begin=<lane
## numbers>" to start one and go on, "show=<action>/<argument>/<argument>" for an approved action of the assistant,
## "call=<panel>.<method>", "key=<key name>" or "hold=<action>" for an action the game polls. "ask=<question>"
## asks the assistant and waits for the whole answer, "asking=<question>/<seconds>" only waits that long;
## "part=<component id>" is what "this" means in it, "page=<document>/<page>" opens a page of a manual,
## "lane=<number>" is the lane it is asked about, "width=<units>" the width of its panel, "letters=<scale>"
## the size of its letters. "stand=<x>/<z>" puts the mechanic on the floor there and "look=<yaw>/<pitch>" turns the
## view, in degrees. "level=<beginner, intermediate or expert>" sets the assistance level. With a backend at BOWLINGSIM_BACKEND_URL and BOWLINGSIM_TELEMETRY=1 the full
## assistant answers. "name=" gives the picture its file name.

const MAIN: PackedScene = preload("res://scenes/bowling_center/main.tscn")

var args: Dictionary[String, String] = {}
var picture: SubViewport = null
var center: BowlingCenter = null


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var parts: PackedStringArray = arg.trim_prefix("--").split("=", true, 1)
		args[parts[0]] = parts[1] if parts.size() > 1 else ""
	DirAccess.make_dir_recursive_absolute(args["out"])
	get_window().disable_3d = true
	# The tool draws each frame itself: the engine's own loop stops while the window is covered.
	RenderingServer.render_loop_enabled = false
	_run.call_deferred()


func _process(delta: float) -> void:
	# The mechanic's captured mouse would take the pointer from whoever sits at the computer.
	if Input.mouse_mode != Input.MOUSE_MODE_VISIBLE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	RenderingServer.force_draw(false, delta)


func _run() -> void:
	for shot: String in args.get("shots", "title").split(";", false):
		await _take(shot)
	print("GS_INTERFACE done")
	get_tree().quit(0)


func _take(shot: String) -> void:
	var colon: int = shot.find(":")
	var start: String = shot if colon < 0 else shot.left(colon)
	var steps: PackedStringArray = PackedStringArray() if colon < 0 else shot.substr(colon + 1).split(",", false)
	await _open_game(start)
	var title: String = shot.validate_filename().replace(":", "_").replace(",", "_").replace("=", "_").replace(" ", "")
	for step: String in steps:
		var pair: PackedStringArray = step.split("=", true, 1)
		if pair.size() == 1:
			await _press(StringName(step))
			continue
		match pair[0]:
			"wait":
				await _wait(float(pair[1]))
			"name":
				title = pair[1]
			"panel":
				_ui().panel(pair[1]).call(&"open")
			"call":
				_ui().panel(pair[1].get_slice(".", 0)).call(StringName(pair[1].get_slice(".", 1)))
			"key":
				await _tap(OS.find_keycode_from_string(pair[1]))
			"hold":
				# "Just pressed" lasts one frame, so the press has to come before that frame's scripts.
				await get_tree().process_frame
				Input.action_press(pair[1])
				await get_tree().process_frame
				Input.action_release(pair[1])
			"fault":
				await _stop_with(pair[1])
			"cycles":
				await _cycles(pair[1])
			"begin":
				_begin(pair[1])
			"show":
				_show(pair[1].split("/"))
			"ask":
				await _ask(pair[1], 100.0)
			"asking":
				await _ask(pair[1].get_slice("/", 0), float(pair[1].get_slice("/", 1)))
			"page":
				(_ui().panel("assistant_panel") as AssistantPanel).open_page(pair[1].get_slice("/", 0), pair[1].get_slice("/", 1))
			"level":
				Config.set_assistance_level(StringName(pair[1]))
			"lane":
				(_ui().panel("workstation") as Workstation).choose_lane(int(pair[1]))
			"letters":
				(_ui().panel("assistant_panel") as AssistantPanel)._set_scale(float(pair[1]))
			"width":
				(_ui().panel("assistant_panel") as AssistantPanel).set_body_width(float(pair[1]))
			"part":
				(_ui().panel("assistant_panel") as AssistantPanel).picker.picked.emit(StringName(pair[1]))
			"stand":
				var spot: PackedFloat64Array = pair[1].split_floats("/")
				(center.services["player"] as PlayerController).global_position = Vector3(spot[0], 1.0, spot[1])
				await _wait(1.0)
			"look":
				var angles: PackedFloat64Array = pair[1].split_floats("/")
				(center.services["player"] as PlayerController).set_look(deg_to_rad(angles[0]), deg_to_rad(angles[1]))
	await _wait(0.6)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	picture.get_texture().get_image().save_png(args["out"].path_join(title + ".png"))
	print("GS_INTERFACE ", title)


func _open_game(start: String) -> void:
	if picture != null:
		picture.queue_free()
		await get_tree().process_frame
		await get_tree().process_frame
		ComponentRegistry.clear()
	picture = SubViewport.new()
	var size: PackedStringArray = args.get("size", "1920x1080").split("x")
	picture.size = Vector2i(int(size[0]), int(size[1]))
	# The same rule as the window's stretch: 720 units high (or 1280 wide), whatever the picture's size.
	var shrink: float = minf(picture.size.x / 1280.0, picture.size.y / 720.0)
	picture.size_2d_override = Vector2i(Vector2(picture.size) / shrink)
	picture.size_2d_override_stretch = true
	picture.gui_embed_subwindows = true
	picture.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	picture.audio_listener_enable_3d = false
	add_child(picture)
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	center = MAIN.instantiate() as BowlingCenter
	picture.add_child(center)
	await _wait(1.2)
	if args.has("preset"):
		center.graphics.apply_preset(args["preset"])
	if start == "title":
		return
	_ui().close_all()
	if start == "mechanic":
		center.session.start(Config.MODE_SANDBOX, &"beginner", 4201)
		await _wait(0.4)
		(_ui().panel("main_menu") as MainMenu).enter_service_aisle()
	await _wait(1.0)


func _stop_with(code: String) -> void:
	var lane: LaneController = center.lane.controller
	if not lane.force_fault(code):
		push_warning("Fault %s was refused: %s" % [code, lane.sim.faults.last_error])
	center.lane.cycle.run_cycle(1023, true, true)
	var waited: float = 0.0
	while lane.displayed_code().is_empty() and waited < 60.0:
		await _wait(0.25)
		waited += 0.25


func _begin(lanes: String) -> void:
	for digit: String in lanes:
		center.lane.views[int(digit) - 1].manual_cycle = true
		center.lane.cycles[int(digit) - 1].run_cycle(1023, true, true)


## The arguments stand in the order in which the registry names them.
func _show(words: PackedStringArray) -> void:
	var arguments: Dictionary[String, Variant] = {}
	var kinds: Dictionary = AssistantActions.ACTIONS[words[0]]
	for i: int in words.size() - 1:
		var argument: String = kinds.keys()[i]
		arguments[argument] = int(words[i + 1]) if kinds[argument] == "lane" else words[i + 1]
	var problem: String = AssistantActions.find(get_tree()).show_action({"name": words[0], "arguments": arguments}, 1, "")
	if not problem.is_empty():
		print("GS_INTERFACE not shown: ", problem)


func _cycles(lanes: String) -> void:
	_begin(lanes)
	await _wait(1.0)
	while center.lane.cycles.any(func(cycle: PinsetterCycle) -> bool: return cycle.running):
		await _wait(0.25)
	for digit: String in lanes:
		center.lane.views[int(digit) - 1].manual_cycle = false


func _ask(question: String, seconds: float) -> void:
	var assistant: AssistantPanel = _ui().panel("assistant_panel") as AssistantPanel
	assistant.set_expanded(true)
	# The link to the backend takes a moment after the start of a game.
	for _try: int in 20:
		if assistant.stream.is_ready():
			break
		await _wait(0.25)
	assistant.ask(question)
	while assistant.is_busy() and seconds > 0.0:
		await _wait(0.1)
		seconds -= 0.1


func _ui() -> UiRoot:
	return UiRoot.find(get_tree())


func _press(action: StringName) -> void:
	for down: bool in [true, false]:
		var event := InputEventAction.new()
		event.action = action
		event.pressed = down
		picture.push_input(event)
		await get_tree().process_frame


func _tap(code: Key) -> void:
	for down: bool in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = code
		event.keycode = code
		event.pressed = down
		picture.push_input(event)
		await get_tree().process_frame


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds, true, false, true).timeout
