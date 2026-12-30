class_name AssistantActions
extends Node
## The only things an answer can make the game show: the approved registry, in the game's own hands.
##
## An action comes from the backend as a name and arguments. It is looked up here, never evaluated: the
## name must stand in ACTIONS, the arguments must be exactly the ones of that name, the part, lane or
## manual must exist, and the assistance level must allow it. The level is not decided here. Marks, the
## overlay and information cards become the assistant's older commands and pass
## AssistantCommandValidator and AssistantCommandRunner like every command before them.
##
## Every action changes what is on the screen and nothing else, and can be taken back in any order:
## an instrument, the chosen lane and the marks go back to what they were, unless the player has
## changed them since. Nothing here can reach a machine: the core is only read, through the same
## snapshot of the lane that the level allows the assistant to see.

## The page of a manual is wanted, or no longer wanted.
signal page_wanted(document_id: String, page: String)
signal page_closed
signal information_closed(component_id: StringName)
## What is shown has changed.
signal changed

const GROUP: StringName = &"assistant_actions"
## Name: {argument: kind}. The same names stand in backend/orchestrator/actions.py. Beside a part the
## lane may be left out: then it is the one the question was about.
const ACTIONS: Dictionary[String, Dictionary] = {
	"highlight_component": {"component_id": "part", "lane_id": "lane"},
	"highlight_sensor": {"sensor_id": "sensor", "lane_id": "lane"},
	"show_component_information": {"component_id": "part", "lane_id": "lane"},
	"open_lane_dashboard": {"lane_id": "lane"},
	"show_fault_history": {"lane_id": "lane"},
	"show_sensor_timeline": {"sensor_id": "sensor", "lane_id": "lane"},
	"show_cycle_timeline": {"lane_id": "lane"},
	"show_diagnostic_overlay": {"lane_id": "lane"},
	"open_manual_reference": {"document_id": "document", "page": "page"},
	"clear_highlights": {},
}
## The instrument that shows it (see Workstation).
const INSTRUMENTS: Dictionary[String, int] = {"open_lane_dashboard": 2, "show_fault_history": 6, "show_sensor_timeline": 5, "show_cycle_timeline": 7}
const MARKS: PackedStringArray = ["highlight_component", "highlight_sensor"]
const OVERLAY: String = "show_diagnostic_overlay"
const PAGE: String = "open_manual_reference"
const CARD: String = "show_component_information"
const LANES: int = 4
## How often what is shown is compared with what can still be seen.
const RECHECK_S: float = 0.25


## One thing that is shown now.
class Shown:
	var name: String = ""
	## The part, the contact or "document page" it is about.
	var about: String = ""
	var lane: int = 1
	## The marked meshes' ids, each on its own machine.
	var parts: PackedStringArray = PackedStringArray()
	## The error code an overlay belongs to.
	var code: String = ""
	## What an instrument looked like before and after: [size, chosen lane, what it puts first].
	var before: Array = []
	var after: Array = []


## True while an action runs through AssistantCommandRunner.
var running: bool = false
## In the order in which it was shown.
var _shown: Dictionary[String, Shown] = {}
var _since_check: float = 0.0


func _enter_tree() -> void:
	add_to_group(GROUP)
	if not Config.settings_changed.is_connected(_on_settings_changed):
		Config.settings_changed.connect(_on_settings_changed)


func _ready() -> void:
	set_process(false)


func _exit_tree() -> void:
	Config.settings_changed.disconnect(_on_settings_changed)


static func find(tree: SceneTree) -> AssistantActions:
	return tree.get_first_node_in_group(GROUP) as AssistantActions


# --- the checks ---------------------------------------------------------------------------------

## Why an action is not shown, "" when it may be. `lane` is the lane the question was about and
## `question` what the player asked: a part the player named may be pointed at on every level.
func refusal(action: Dictionary, lane: int, question: String) -> String:
	var name_: String = _text(action.get("name"))
	if not ACTIONS.has(name_):
		return "'%s' is not an approved action" % name_.left(40)
	if not action.get("arguments") is Dictionary:
		return "%s came without arguments" % name_
	var arguments: Dictionary = action["arguments"]
	var kinds: Dictionary = ACTIONS[name_]
	for argument: Variant in arguments:
		if not kinds.has(argument):
			return "%s takes no '%s'" % [name_, str(argument).left(40)]
	for argument: String in kinds:
		if not arguments.has(argument):
			if argument == "lane_id" and kinds.size() > 1:
				continue
			return "%s needs '%s'" % [name_, argument]
		var problem: String = _argument_problem(str(kinds[argument]), arguments[argument])
		if not problem.is_empty():
			return problem
	if name_ == PAGE:
		return ManualPage.refusal(str(arguments["document_id"]), str(arguments["page"]))
	if INSTRUMENTS.has(name_):
		return ""
	return _level_problem(name_, _about(arguments), _lane_of(arguments, lane), question)


static func _text(value: Variant) -> String:
	return str(value) if value is String or value is StringName else ""


func _argument_problem(kind: String, value: Variant) -> String:
	match kind:
		"lane":
			# JSON has one kind of number.
			if not (value is int or value is float) or not is_equal_approx(float(value), roundf(float(value))) or int(value) < 1 or int(value) > LANES:
				return "there is no lane %s" % str(value).left(40)
		"part", "sensor":
			if not value is String or not AssistantDataIndex.for_data(Config.core_data()).has_component(value):
				return "there is no part '%s'" % str(value).left(60)
			if kind == "sensor" and not _reads(str(value)):
				return "%s is not a contact the controller reads" % value
		"document", "page":
			if not value is String:
				return "%s is not a %s" % [str(value).left(40), kind]
	return ""


func _reads(contact: String) -> bool:
	var controller: LaneController = LaneController.find(get_tree())
	return controller != null and controller.sensor_readings(1).has(contact)


## 0 for what is no number: is_shown and take_back look for it among what is shown and find nothing.
static func _lane_of(arguments: Dictionary, lane: int) -> int:
	var value: Variant = arguments.get("lane_id", lane)
	return int(value) if value is int or value is float else 0


static func _about(arguments: Dictionary) -> String:
	if arguments.has("document_id"):
		return "%s %s" % [arguments["document_id"], arguments["page"]]
	return str(arguments.get("component_id", arguments.get("sensor_id", "")))


## The older command behind a mark, the overlay or a card.
static func _command(name_: String, parts: PackedStringArray) -> Dictionary:
	match name_:
		"highlight_component", "highlight_sensor":
			return {"type": "highlight", "component_ids": Array(parts), "role": String(HighlightService.ROLE_SELECTED)}
		OVERLAY:
			return {"type": "highlight", "component_ids": Array(parts), "role": String(HighlightService.ROLE_SUSPECTED)}
		CARD:
			return {"type": "show_info", "component_id": parts[0]}
	return {"type": "clear_highlights"}


## The rules of the assistance level, applied to the machine of the lane in question.
func _level_problem(name_: String, about: String, on: int, question: String) -> String:
	var controller: LaneController = LaneController.find(get_tree())
	var client: AssistantClient = get_tree().get_first_node_in_group(AssistantClient.GROUP) as AssistantClient
	if controller == null or client == null:
		return "no lane is running"
	var context: Dictionary = controller.context_snapshot(client.scene_of_question(), on)
	var policy: AssistantPolicy = AssistantPolicy.build(context, client.validator().index, question)
	var parts: PackedStringArray = PackedStringArray([about]) if not about.is_empty() else PackedStringArray()
	if name_ == OVERLAY:
		if not policy.perm("highlight_suspects"):
			return "at the %s level the assistant does not point at possible causes" % String(Config.assistance_level).capitalize()
		parts = _suspects(policy)
		if parts.is_empty():
			return "lane %d has no open case, so there are no possible causes to mark" % on
	elif MARKS.has(name_) and policy.may_point_at(about):
		# An expert gets no marks unasked (SPEC section 19). A part the player has named or looks at may
		# be marked, by the same rule that lets a card or the camera go there.
		return ""
	var checked: Dictionary = client.validator().validate_commands([_command(name_, parts)], context, question)
	return "" if (checked["rejected"] as Array).is_empty() else str(((checked["rejected"] as Array)[0] as Dictionary)["reason"])


## The parts of every cause the level lets the player see as possible, for a machine with an open case.
static func _suspects(policy: AssistantPolicy) -> PackedStringArray:
	return AssistantDataIndex._sorted_keys(policy.suspect_component_ids) if not policy.case_closed else PackedStringArray()


# --- showing and taking back --------------------------------------------------------------------

## Checks an action and shows it. What is shown already stays. Returns "" or why it is not shown.
func show_action(action: Dictionary, lane: int, question: String) -> String:
	var problem: String = refusal(action, lane, question)
	if problem.is_empty():
		problem = _show(str(action["name"]), action["arguments"], lane)
	if not problem.is_empty():
		print("AssistantActions: %s not shown: %s" % [str(action.get("name")).left(40), problem])
	return problem


func _show(name_: String, arguments: Dictionary, lane: int) -> String:
	var it: Shown = Shown.new()
	it.name = name_
	it.about = _about(arguments)
	it.lane = _lane_of(arguments, lane)
	var key: String = _key(name_, it.about, it.lane)
	if _shown.has(key):
		if name_ != CARD and _stands(_shown[key]):
			return ""
		# A card stands in the answer it was asked for, so it moves to the newest one. An instrument that has
		# been turned to something else since is opened anew, and still knows what was there at first.
		_undo(key)
	if INSTRUMENTS.has(name_):
		var station: Workstation = _station()
		if station == null:
			return "the instruments are not there"
		_open_instrument(station, it)
	elif name_ == PAGE:
		# There is one page at a time.
		closed(PAGE)
		page_wanted.emit(str(arguments["document_id"]), str(arguments["page"]))
	elif name_ == "clear_highlights":
		var problem: String = _run(_command(name_, PackedStringArray()))
		if not problem.is_empty():
			return problem
		for mark: String in _shown.keys():
			if _is_mark(_shown[mark]):
				_shown.erase(mark)
		changed.emit()
		return ""
	else:
		var problem: String = _show_parts(it)
		if not problem.is_empty():
			return problem
	_shown[key] = it
	if name_ == OVERLAY:
		# A part that was asked for keeps its own mark.
		_repaint(it.parts)
	set_process(true)
	changed.emit()
	return ""


## Marks a part or the possible causes, or opens the card of a part, on the machine of the lane.
func _show_parts(it: Shown) -> String:
	var wanted: PackedStringArray = PackedStringArray([it.about])
	if it.name == OVERLAY:
		var controller: LaneController = LaneController.find(get_tree())
		var client: AssistantClient = get_tree().get_first_node_in_group(AssistantClient.GROUP) as AssistantClient
		it.code = controller.case_code(it.lane)
		wanted = _suspects(AssistantPolicy.build(controller.context_snapshot(client.scene_of_question(), it.lane), client.validator().index))
	var mounted: PackedStringArray = PackedStringArray()
	for part: String in wanted:
		var there: StringName = ComponentRegistry.mounted_id(StringName(part), it.lane)
		if it.name == CARD or ComponentRegistry.has_component(there):
			mounted.append(String(there))
	if mounted.is_empty():
		return "%s has no shape of its own in the hall" % ComponentRegistry.display_name(StringName(it.about))
	var problem: String = _run(_command(it.name, mounted))
	if problem.is_empty():
		for part: String in mounted:
			var members: PackedStringArray = ComponentRegistry.members_of(StringName(part))
			it.parts.append_array(members if not members.is_empty() and it.name != CARD else PackedStringArray([part]))
	return problem


func is_shown(action: Dictionary, lane: int) -> bool:
	if _shown.is_empty() or not action.get("arguments") is Dictionary:
		return false
	var arguments: Dictionary = action["arguments"]
	var it: Shown = _shown.get(_key(str(action.get("name")), _about(arguments), _lane_of(arguments, lane)))
	return it != null and _stands(it)


## Whether it can still be seen. The case may have closed and taken its marks along, or the player has
## put the instrument away or turned it to another lane.
func _stands(it: Shown) -> bool:
	if INSTRUMENTS.has(it.name):
		var station: Workstation = _station()
		if station == null or (station.panels[INSTRUMENTS[it.name]] as StationPanel).shown == StationPanel.HIDDEN:
			return false
		return station.number() == it.lane and (station.panels[INSTRUMENTS[it.name]] as StationPanel).about == str(it.after[2])
	if _is_mark(it):
		return not it.parts.is_empty() and _marked().has(it.parts[0])
	return true


static func _is_mark(it: Shown) -> bool:
	return MARKS.has(it.name) or it.name == OVERLAY


## Every part that carries a mark of the assistant now, also one that the basic assistant has set.
func _marked() -> PackedStringArray:
	var service: HighlightService = HighlightService.find(get_tree())
	if service == null:
		return PackedStringArray()
	return service.ids_of(AssistantCommandRunner.SOURCE, HighlightService.ROLE_SELECTED) + service.ids_of(AssistantCommandRunner.SOURCE, HighlightService.ROLE_SUSPECTED) \
			+ service.ids_of(AssistantCommandRunner.SOURCE, HighlightService.ROLE_REPAIR_STEP)


## Takes one action back. What the player has changed since stays as the player left it.
func take_back(action: Dictionary, lane: int) -> void:
	if action.get("arguments") is Dictionary:
		var arguments: Dictionary = action["arguments"]
		take_back_keys(PackedStringArray([_key(str(action.get("name")), _about(arguments), _lane_of(arguments, lane))]))


## The keys come from shown_now.
func take_back_keys(keys: PackedStringArray) -> void:
	for key: String in keys:
		if _shown.has(key):
			_undo(key)
		elif key.is_empty():
			_repaint(_marks_of_the_basic_assistant())
	changed.emit()


func take_back_all() -> void:
	var keys: Array[String] = _shown.keys()
	keys.reverse()
	for key: String in keys:
		if _shown.has(key):
			_undo(key)
	_repaint(_marks_of_the_basic_assistant())
	changed.emit()


func _undo(key: String) -> void:
	var it: Shown = _shown[key]
	var later: Array[Shown] = []
	var keys: Array[String] = _shown.keys()
	for other: String in keys.slice(keys.find(key) + 1):
		later.append(_shown[other])
	_shown.erase(key)
	if INSTRUMENTS.has(it.name):
		_close_instrument(it, later)
	elif it.name == PAGE:
		page_closed.emit()
	elif it.name == CARD:
		information_closed.emit(StringName(it.parts[0]))
	else:
		_repaint(it.parts)


## Forgets a page or a card the player has closed.
func closed(name_: String) -> void:
	var before: int = _shown.size()
	for key: String in _shown.keys():
		if _shown[key].name == name_:
			_shown.erase(key)
	if _shown.size() != before:
		changed.emit()


# --- what is shown now --------------------------------------------------------------------------

## [{"keys", "words"}] of everything that can still be seen, the oldest first. Marks on several parts of
## one kind, such as the ten pin holders, are one thing.
func shown_now() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var marked: PackedStringArray = _marked()
	var kinds: Dictionary[String, PackedStringArray] = {}
	var places: Dictionary[String, int] = {}
	for key: String in _shown:
		var it: Shown = _shown[key]
		var family: String = PartNames.family(StringName(it.about)) if MARKS.has(it.name) else ""
		if not (not it.parts.is_empty() and marked.has(it.parts[0]) if _is_mark(it) else _stands(it)):
			continue
		if family.is_empty():
			result.append({"keys": PackedStringArray([key]), "words": words_of(it)})
			continue
		family += str(it.lane)
		kinds.get_or_add(family, PackedStringArray()).append(it.about)
		if not places.has(family):
			places[family] = result.size()
			result.append({"keys": PackedStringArray(), "words": ""})
		var one: Dictionary = result[places[family]]
		# A cast of a packed array is a copy.
		var keys: PackedStringArray = one["keys"]
		keys.append(key)
		one["keys"] = keys
		one["words"] = "%s, lane %d" % [PartNames.of_all(kinds[family]), it.lane]
	var others: int = _marks_of_the_basic_assistant().size()
	if others > 0:
		result.append({"keys": PackedStringArray([""]), "words": "%d marked part%s" % [others, "" if others == 1 else "s"]})
	return result


## The basic assistant marks parts with its own commands, which are not listed here one by one.
func _marks_of_the_basic_assistant() -> PackedStringArray:
	var others: PackedStringArray = PackedStringArray()
	for part: String in _marked():
		if not _shown.values().any(func(it: Shown) -> bool: return _is_mark(it) and it.parts.has(part)):
			others.append(part)
	return others


static func words_of(it: Shown) -> String:
	var part: String = PartNames.of(StringName(it.about))
	match it.name:
		"open_lane_dashboard":
			return "Readings, lane %d" % it.lane
		"show_fault_history":
			return "Stops, lane %d" % it.lane
		"show_cycle_timeline":
			return "Cycles, lane %d" % it.lane
		"show_sensor_timeline":
			return "%s over time, lane %d" % [part, it.lane]
		OVERLAY:
			return "Possible causes, lane %d" % it.lane
		PAGE:
			return "Page %s" % it.about.get_slice(" ", 1)
		CARD:
			return "Card: %s, lane %d" % [part, it.lane]
	return "%s, lane %d" % [part, it.lane]


## A part is marked once, by whichever name.
static func _key(name_: String, about: String, lane: int) -> String:
	return JSON.stringify(["mark" if MARKS.has(name_) else name_, about, lane if name_ != PAGE else 0])


# --- instruments --------------------------------------------------------------------------------

func _station() -> Workstation:
	var ui: UiRoot = UiRoot.find(get_tree())
	return ui.panel("workstation") as Workstation if ui != null else null


func _open_instrument(station: Workstation, it: Shown) -> void:
	var panel: StationPanel = station.panels[INSTRUMENTS[it.name]]
	it.before = [panel.shown, station.chosen_lane, panel.about]
	station.choose_lane(it.lane)
	station.put_first(panel, str({"show_sensor_timeline": it.about, "show_fault_history": "stops"}.get(it.name, "")))
	if panel.shown < StationPanel.PANEL:
		station.set_size_of(panel, StationPanel.PANEL)
	it.after = [panel.shown, station.chosen_lane, panel.about]


## A later action that has changed the same thing keeps it, and goes back to what was there before both.
func _close_instrument(it: Shown, later: Array[Shown]) -> void:
	var station: Workstation = _station()
	if station == null:
		return
	var panel: StationPanel = station.panels[INSTRUMENTS[it.name]]
	for what: int in 3:
		var heir: Shown = null
		for other: Shown in later:
			if INSTRUMENTS.has(other.name) and (what == 1 or other.name == it.name):
				heir = other
				break
		if heir != null:
			heir.before[what] = it.before[what]
		elif what == 0 and panel.shown == int(it.after[0]):
			station.set_size_of(panel, int(it.before[0]))
		elif what == 1 and station.chosen_lane == int(it.after[1]):
			station.choose_lane(int(it.before[1]))
		elif what == 2 and panel.about == str(it.after[2]):
			station.put_first(panel, str(it.before[2]))


# --- marks --------------------------------------------------------------------------------------

## Runs a command that has passed the checks, on the parts of its own machine.
func _run(command: Dictionary) -> String:
	var runner: AssistantCommandRunner = get_tree().get_first_node_in_group(AssistantCommandRunner.GROUP) as AssistantCommandRunner
	if runner == null:
		return "nothing can be shown in this scene"
	running = true
	var reason: String = str(runner.run([command])[0]["reason"])
	running = false
	return reason


## Gives each part the mark that what is still shown wants for it: a part that was asked for comes
## before a possible cause, and nothing means none.
func _repaint(parts: PackedStringArray) -> void:
	var service: HighlightService = HighlightService.find(get_tree())
	if service == null:
		return
	var wanted: Dictionary[StringName, bool] = {}
	for it: Shown in _shown.values():
		if _is_mark(it):
			for part: String in it.parts:
				wanted[StringName(part)] = it.name == OVERLAY and bool(wanted.get(StringName(part), true))
	for part: String in parts:
		var role: StringName = HighlightService.ROLE_NONE
		if wanted.has(StringName(part)):
			role = HighlightService.ROLE_SUSPECTED if wanted[StringName(part)] else HighlightService.ROLE_SELECTED
		service.apply(PackedStringArray([part]), role, AssistantCommandRunner.SOURCE)


func _process(delta: float) -> void:
	_since_check += delta
	if _since_check >= RECHECK_S:
		_since_check = 0.0
		_drop_what_is_gone()


## Marks that the service has cleared with their case or their level are forgotten. The possible causes
## go with the case they belong to. An instrument that the player has closed gives the lane back.
func _drop_what_is_gone() -> void:
	var before: int = _shown.size()
	var marked: PackedStringArray = _marked()
	for key: String in _shown.keys():
		if _is_mark(_shown[key]) and not (not _shown[key].parts.is_empty() and marked.has(_shown[key].parts[0])):
			_shown.erase(key)
	var controller: LaneController = LaneController.find(get_tree())
	var station: Workstation = _station()
	for key: String in _shown.keys():
		var it: Shown = _shown[key]
		if it.name == OVERLAY and (controller == null or not controller.is_case_open(it.lane) or controller.case_code(it.lane) != it.code):
			_undo(key)
		elif INSTRUMENTS.has(it.name) and station != null and (station.panels[INSTRUMENTS[it.name]] as StationPanel).shown == StationPanel.HIDDEN:
			_undo(key)
	if _shown.size() != before:
		changed.emit()
	set_process(not _shown.is_empty())


## The runner clears the marks when the level changes.
func _on_settings_changed() -> void:
	_drop_what_is_gone.call_deferred()
	changed.emit()
