extends "res://tools/trace_simulation.gd"
## The recorded scenario of tools/trace_simulation.gd while somebody talks with the assistant. It follows the
## lines that a test writes into a file, and prints a line "GS_TALK {…}" for everything that happens, so the
## test can break the backend, the database or the model at the right moment (tests/integration/test_failures.py):
##
##   godot --headless --fixed-fps 120 --path godot res://tools/trace_talk.tscn -- --commands=lines.txt --out=trace.json
##
##   ask <question>     sends the question from the panel, after the answer to the one before
##   page <manual>/<n>  opens a page, as a press on its stamp in the answer does
##   pause, resume      holds the machines and lets them go on
##   level <name>       changes the assistance level
##   session            begins a new session. The recording then differs from one without it
##
## The recording must be the same as that of a run in which nobody asks and nothing breaks. The game goes no faster
## than a real one here, so there is time to talk.

const TALK: String = "GS_TALK "

var follower: Follower = null


func _ready() -> void:
	super()
	follower = Follower.new()
	follower.hall = hall
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--commands="):
			follower.path = arg.trim_prefix("--commands=")
	add_child(follower)


## Goes on while the tree is paused, as the panel does.
class Follower extends Node:
	var hall: BowlingCenter = null
	var path: String = ""
	var _panel: AssistantPanel = null
	var _done: int = 0
	var _waits: bool = false
	var _asked_ms: int = 0
	var _linked: bool = false
	var _last_us: int = 0
	var _longest_us: int = 0
	## Who gave the last answer: the full assistant ("part": it broke off), the basic one, or nobody.
	var _by: String = ""
	var _page: String = ""
	var _began_ms: int = 0
	var _ticks: int = 0

	func _ready() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS
		_began_ms = Time.get_ticks_msec()
		_panel = UiRoot.find(get_tree()).panel("assistant_panel") as AssistantPanel
		_panel.set_expanded(true)
		hall.chat.told.connect(func(event: StringName, data: Dictionary) -> void:
			var short: Dictionary = {"told": String(event)}
			for key: String in ["code", "text", "name", "kind", "arguments", "asked"]:
				if data.has(key):
					short[key] = data[key]
			_say(short))
		hall.chat.dropped.connect(func(question: String, reason: String) -> void: _say({"dropped": question, "why": reason}))

	func _process(_delta: float) -> void:
		if _last_us > 0:
			_longest_us = maxi(_longest_us, Time.get_ticks_usec() - _last_us)
		var linked: bool = hall.telemetry_client.is_connected_to_backend()
		if linked != _linked:
			_linked = linked
			_say({"link": linked})
		if _waits and not _panel.is_busy():
			_waits = false
			_say_answer()
		if not _page.is_empty() and not _panel.page.outcome.is_empty():
			_say({"page": _page, "outcome": _panel.page.outcome})
			_page = ""
		_next()
		_ticks += 1
		var early_ms: int = _began_ms + roundi(_ticks * 1000.0 / HZ) - Time.get_ticks_msec()
		if early_ms > 0:
			OS.delay_msec(early_ms)
		_last_us = Time.get_ticks_usec()

	func _next() -> void:
		var file: FileAccess = FileAccess.open(path, FileAccess.READ)
		if file == null:
			return
		var lines: PackedStringArray = file.get_as_text().split("\n")
		# A line counts when it has ended.
		if _done >= lines.size() - 1:
			return
		var line: String = lines[_done]
		var order: String = line.get_slice(" ", 0)
		var words: String = line.trim_prefix(order).strip_edges()
		if order == "ask" and _waits:
			return
		_done += 1
		match order:
			"ask":
				if _by.is_empty():
					_listen()
				_by = "nobody"
				_asked_ms = Time.get_ticks_msec()
				_longest_us = 0
				_panel.ask(words)
				_waits = true
			"page":
				_page = words
				_panel.open_page(words.get_slice("/", 0), words.get_slice("/", 1))
			"pause", "resume":
				get_tree().paused = order == "pause"
			"level":
				Config.set_assistance_level(StringName(words))
			"session":
				_say({"session": hall.session.start(Config.MODE_SANDBOX, &"beginner", SEED_VALUE)})
		_say({"did": line, "paused": get_tree().paused})

	func _listen() -> void:
		_panel.stream.ended.connect(func(entry: AnswerLog) -> void: _by = "full" if entry.outcome == "done" else "part")
		_panel.stream.fell_back.connect(func(_question: String, why: String) -> void: _say({"fell_back": why}))
		_panel.client_node().answered.connect(func(_answer: Dictionary) -> void: _by = "basic")

	## The last answer that stands in the panel.
	func _say_answer() -> void:
		var last: Dictionary = {}
		for entry: Dictionary in _panel.entries:
			if entry["kind"] in ["answer", "refused", "dropped"]:
				last = entry
		var written: AnswerLog = _panel.stream.entry
		_say({"answer": str(last.get("text", "")), "kind": str(last.get("kind", "")), "by": _by, "provider": str(last.get("provider", "")),
			"outcome": written.outcome if written != null and is_instance_valid(written) else "", "ms": Time.get_ticks_msec() - _asked_ms,
			"longest_frame_ms": _longest_us / 1000.0, "shown": hall.actions.shown_now().size()})

	func _say(what: Dictionary) -> void:
		what["tick"] = Engine.get_physics_frames()
		print(TALK, JSON.stringify(what))
