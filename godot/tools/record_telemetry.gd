extends Node
## A short scripted shift in the real hall, sent to a backend by the game's own telemetry client:
## cycles on all four lanes, two J1 stops on lane 1 (the first is repaired and restarted, the second
## stays open), a stop by hand on lane 3, a pause and a change of speed.
##
##     godot --headless --fixed-fps 120 --path godot res://tools/record_telemetry.tscn -- \
##         --url=http://127.0.0.1:8765 --truth=/folder/truth.json --events=/folder/events.jsonl
##
## The truth file holds what the game's recorder counted, so a test can compare the database with it.
## The faults come from the developer hook LaneController.inject_variant, not from the bowling.

const MAIN: PackedScene = preload("res://scenes/bowling_center/main.tscn")
const LIMIT_S: float = 45.0
## The slow motion of the physics inspector (F9). A clock that runs faster than 1 also makes each step
## of the physics coarser. The game has none, and the pins do not keep their places in the machine.
const SLOW: float = 0.25

var args: Dictionary[String, String] = {}
var center: BowlingCenter = null
var lane: LaneController = null
var lines: PackedStringArray = PackedStringArray()
var problems: PackedStringArray = PackedStringArray()


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var parts: PackedStringArray = arg.trim_prefix("--").split("=", true, 1)
		args[parts[0]] = parts[1] if parts.size() > 1 else ""
	_run.call_deferred()


func _run() -> void:
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	if args.has("url"):
		OS.set_environment(TelemetryClient.SWITCH, "1")
		Config.backend_url = args["url"]
	center = MAIN.instantiate() as BowlingCenter
	# This script goes on during the pause. The hall has to stand still, as in the game.
	center.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(center)
	await _seconds(0.5)
	center.telemetry.event_added.connect(func(event: Dictionary) -> void: lines.append(JSON.stringify(event)))
	UiRoot.find(get_tree()).close_all()
	_expect(center.session.start(Config.MODE_SANDBOX, &"beginner", 4201).is_empty(), "the session starts")
	lane = center.lane.controller
	await _seconds(1.0)
	for number: int in [1, 2, 3, 4, 1]:
		await _cycle(number)
	await _stop_and_repair()
	_pause(true)
	await get_tree().create_timer(0.3, true, false, true).timeout
	_pause(false)
	Engine.time_scale = SLOW
	await _cycle(2)
	Engine.time_scale = 1.0
	await _cycle(1)
	center.controls.operate(ComponentRegistry.instance_id(OperatorControls.STOP_RUN, 3))
	await _seconds(1.0)
	_expect(lane.inject_variant("J1", "ts1_switch_shorted"), "the second J1")
	await _until(func() -> bool: return lane.displayed_code(1) == "J1", "J1 shows again")
	await _seconds(1.5)
	await _finish()


func _cycle(number: int) -> void:
	var cycle: PinsetterCycle = center.lane.cycles[number - 1]
	var before: int = center.telemetry.lane(number).full_cycles
	center.lane.views[number - 1].manual_cycle = true
	cycle.run_cycle(1023, true, true)
	await _until(func() -> bool: return center.telemetry.lane(number).full_cycles > before, "a cycle of lane %d" % number)
	center.lane.views[number - 1].manual_cycle = false
	await _seconds(0.5)


func _stop_and_repair() -> void:
	_expect(lane.inject_variant("J1", "ts1_switch_shorted"), "the first J1")
	await _until(func() -> bool: return lane.displayed_code(1) == "J1", "J1 shows")
	await _seconds(2.0)
	center.controls.set_stop_run(false)
	await _seconds(0.5)
	_expect(lane.interact(&"table.switch_ts1", &"measure", &"ohmmeter").allowed, "the measurement")
	var repair: InteractionResult = lane.interact(&"table.switch_ts1", &"replace")
	_expect(repair.validated, "the repair (%s)" % repair.reason)
	await _seconds(0.5)
	center.controls.set_stop_run(true)
	await _seconds(0.5)
	center.controls.operate(OperatorControls.RESET)
	await _until(func() -> bool: return lane.verification_status(1) == &"passed", "the restart test")
	await _until(func() -> bool: return not center.lane.cycle.running, "the restart's cycle")
	await _seconds(0.5)


func _pause(on: bool) -> void:
	get_tree().paused = on
	process_mode = Node.PROCESS_MODE_ALWAYS


func _seconds(time: float) -> void:
	await get_tree().create_timer(time, false).timeout


func _until(done: Callable, what: String) -> void:
	var until: int = Engine.get_physics_frames() + roundi(LIMIT_S * Engine.physics_ticks_per_second / Engine.time_scale)
	while not done.call():
		if Engine.get_physics_frames() > until:
			_expect(false, what)
			return
		await get_tree().physics_frame


func _expect(ok: bool, what: String) -> void:
	if not ok:
		problems.append(what)
		print("GS_SHIFT missed: ", what)


func _finish() -> void:
	var truth: Dictionary = {"session": center.telemetry.session, "sim_ms": center.telemetry.now_ms(), "lanes": {}, "problems": problems}
	for number: int in range(1, TelemetryRecorder.LANES + 1):
		var record: TelemetryRecorder.LaneRecord = center.telemetry.lane(number)
		truth["lanes"][str(number)] = {
			"full_cycles": record.full_cycles, "mean_cycle_ms": center.telemetry.mean_cycle_ms(number), "stops": record.stops,
			"state": lane.machine_state(number), "display": lane.displayed_code(number), "case_open": lane.is_case_open(number),
			"contacts": record.edges.keys().reduce(func(all: Dictionary, id: StringName) -> Dictionary: all[id] = record.edges[id][-1][1]; return all, {}),
		}
	if args.has("url"):
		center.telemetry_client.look()
		var until: int = Time.get_ticks_msec() + 8000
		while Time.get_ticks_msec() < until and (int(center.telemetry_client.report()["waiting"]) > 0 or int(center.telemetry_client.report()["sent"]) == 0):
			await get_tree().process_frame
	truth["client"] = center.telemetry_client.report()
	if args.has("truth"):
		FileAccess.open(args["truth"], FileAccess.WRITE).store_string(JSON.stringify(truth, "\t"))
	if args.has("events"):
		FileAccess.open(args["events"], FileAccess.WRITE).store_string("\n".join(lines) + "\n")
	print("GS_SHIFT done, %d entries, %s" % [lines.size(), center.telemetry_client.report()])
	get_tree().quit(1 if not problems.is_empty() else 0)
