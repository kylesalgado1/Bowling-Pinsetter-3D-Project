class_name AssistantStream
extends Node
## One question on its way through the full assistant: it asks the ChatClient, fills the entry of the
## service log, says how far the answer is, and shows at once what the player has asked to see.
##
## If no statement has arrived when the answer fails, `fell_back` hands the question to the basic
## assistant, which works without a backend. What has been told so far is never thrown away.

signal fell_back(question: String, why: String)
## The entry is complete or broke off.
signal ended(entry: AnswerLog)
## The entry or the words of `stage` have changed.
signal moved

const SOURCE_WORDS: Dictionary[String, String] = {"manuals": "the manuals", "history": "the records", "live": "the live readings"}

var chat: ChatClient = null
var actions: AssistantActions = null
## The entry that is being written or was written last.
var entry: AnswerLog = null
## Questions the assistant proposes after its answer.
var follow_ups: PackedStringArray = PackedStringArray()
var _stage: String = ""
var _began_ms: int = 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	chat = ChatClient.find(get_tree())
	actions = AssistantActions.find(get_tree())
	if chat == null:
		return
	chat.told.connect(_on_told)
	chat.ended.connect(_on_ended)
	chat.dropped.connect(_on_dropped)


func is_ready() -> bool:
	return chat != null and chat.is_ready_to_ask()


func is_busy() -> bool:
	return chat != null and chat.busy


## Sends a question and begins its entry in `log_box`. False when the full assistant is not there.
func ask(question: String, context: Dictionary, lane: int, log_box: VBoxContainer, text_scale: float) -> bool:
	if chat == null or not chat.ask(question, context):
		return false
	follow_ups.clear()
	_stage = "Asking"
	_began_ms = Time.get_ticks_msec()
	entry = AnswerLog.begin(question, place(lane), text_scale)
	entry.lane = lane
	entry.set_meta(&"expert", Config.assistance_level == AssistanceFilter.LEVEL_EXPERT)
	log_box.add_child(entry)
	moved.emit()
	return true


func stop() -> void:
	if chat != null:
		chat.stop()


## "15:31  LANE 1"
static func place(lane: int) -> String:
	return "%s  LANE %d" % [Time.get_time_string_from_system().left(5), lane]


## "Reading 9 sources  ·  2.1 s"
func stage() -> String:
	return "%s  ·  %.1f s" % [_stage, (Time.get_ticks_msec() - _began_ms) / 1000.0]


func _on_told(event: StringName, data: Dictionary) -> void:
	match event:
		&"plan":
			_stage = _looking(data)
		&"evidence":
			var found: int = (data.get("items", []) as Array).size()
			_stage = "Reading %d source%s" % [found, "" if found == 1 else "s"]
		&"statement":
			_stage = "Checking each statement against its source"
		&"follow_up":
			follow_ups.append(str(data.get("text", "")))
	entry.tell(event, data)
	if event == &"action" and bool(data.get("asked", false)):
		_show(entry, data)
	moved.emit()


static func _looking(plan: Dictionary) -> String:
	var places: PackedStringArray = PackedStringArray()
	for source: Variant in plan.get("sources", []):
		if SOURCE_WORDS.has(str(source)):
			places.append(SOURCE_WORDS[str(source)])
	if places.is_empty():
		return "Looking it up"
	var lanes: Array = plan.get("lanes", [])
	return "Looking in %s%s" % [" and ".join(places), " of lane %d" % int(lanes[0]) if lanes.size() == 1 else ""]


func _on_ended(question: String, problem: String) -> void:
	var done: AnswerLog = entry
	if problem.is_empty():
		ended.emit(done)
	elif done.statements.is_empty() and problem != "stopped" and not ChatClient.CROWDED.values().has(problem):
		done.get_parent().remove_child(done)
		done.queue_free()
		entry = null
		fell_back.emit(question, problem)
	else:
		done.break_off(problem)
		ended.emit(done)
	moved.emit()


## The level, the session or the lane has changed. Nothing of the half answer may stay in sight.
func _on_dropped(_question: String, _reason: String) -> void:
	if entry != null and is_instance_valid(entry) and entry.outcome.is_empty():
		entry.queue_free()
		entry = null
	follow_ups.clear()
	moved.emit()


## Shows an action of an entry, or takes it back when it is shown.
func run_action(of: AnswerLog, action: Dictionary) -> void:
	if actions == null:
		return
	if actions.is_shown(action, of.lane):
		actions.take_back(action, of.lane)
	else:
		_show(of, action)


## What the question itself orders is only ever shown. That it is shown already is no reason to take it back.
func _show(of: AnswerLog, action: Dictionary) -> void:
	var problem: String = actions.show_action(action, of.lane, of.question) if actions != null else "nothing can be shown in this scene"
	if not problem.is_empty():
		of.note("Not shown: %s." % problem)
