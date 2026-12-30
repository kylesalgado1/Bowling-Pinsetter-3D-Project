class_name SaveService
extends Node
## Save slots (SPEC section 23: every scenario is reproducible from the seed and the event log).
##
## A slot is user://saves/slot_<n>.json:
##   {"format": FORMAT, "version": VERSION, "checksum": sha256 of the canonical body,
##    "body": {"saved_at_unix", "lane_seed", "lane": LaneController.to_save(), "session": ..., "ladders": ...}}
## The lane part is LaneController's own save (seed, mode, initial state, the GS-X lane pair's
## input log with its clock records, the EC chain phases, scored deliveries, assistance); the
## session part is GameSession.to_save() (mode, level, scenario, challenge stats, incident
## schedule) or, without a GameSession, the Config mode and level.
##
## Version 2 (2026-12-11): the lane is a LanePair and its log carries the clock (docs/adr/0005,
## 0006). A version 1 file (one lane, no clock, faults drawn on the older probability windows) is
## refused with that reason: replaying it on the pair would not rebuild the saved machine.
##
## Loading refuses, with a reason and without changing anything, a file that is not JSON, has
## another format or version, fails its checksum or holds a lane or session the game cannot
## rebuild. Everything is checked before LaneController.load_save runs. After a load the scene
## re-syncs through EventBus.lane_reset (BowlingLane.reset_physical, PinsetterView.reset_from_core).
##
## Hot keys: save_game (F5) saves slot 0, load_game (F8) loads slot 0 (Config input actions).
## Found by group "save_service".

## Emitted after every save attempt: error is "" when it was saved.
signal saved(slot: int, error: String)
## Emitted after every load attempt: error is "" when it was loaded.
signal loaded(slot: int, error: String)

const GROUP: StringName = &"save_service"
const FORMAT: String = "bowlingsim2027-save"
const VERSION: int = 2
const SLOT_COUNT: int = 10
const HOTKEY_SLOT: int = 0
const DEFAULT_DIR: String = "user://saves"

## Where the slot files live (tests point it elsewhere).
var save_dir: String = DEFAULT_DIR
## The result of the last save or load, for the HUD ("" before any).
var last_message: String = ""


func _enter_tree() -> void:
	add_to_group(GROUP)


static func find(tree: SceneTree) -> SaveService:
	return tree.get_first_node_in_group(GROUP) as SaveService


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"save_game"):
		save_slot(HOTKEY_SLOT)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"load_game"):
		load_slot(HOTKEY_SLOT)
		get_viewport().set_input_as_handled()


func slot_path(slot: int) -> String:
	return save_dir.path_join("slot_%d.json" % slot)


## Saves the lane and the session to a slot. Returns "" when saved, else why not.
func save_slot(slot: int) -> String:
	var problem: String = _save(slot)
	last_message = ("Saved to slot %d." % slot) if problem.is_empty() else ("Not saved: %s" % problem)
	saved.emit(slot, problem)
	return problem


## Loads a slot into the running lane and session. Returns "" when loaded, else why not (and then
## nothing changed).
func load_slot(slot: int) -> String:
	var problem: String = _load(slot)
	last_message = ("Loaded slot %d." % slot) if problem.is_empty() else ("Not loaded: %s" % problem)
	loaded.emit(slot, problem)
	return problem


## Every slot: {"slot", "exists", "ok", "reason", "mode", "level", "saved_at_unix"}.
func list_slots() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for slot: int in SLOT_COUNT:
		var info: Dictionary = {"slot": slot, "exists": false, "ok": false, "reason": "empty", "mode": "", "level": "", "saved_at_unix": 0.0}
		if FileAccess.file_exists(slot_path(slot)):
			info["exists"] = true
			var read: Dictionary = read_slot(slot)
			info["reason"] = str(read["error"])
			info["ok"] = str(read["error"]).is_empty()
			if bool(info["ok"]):
				var body: Dictionary = read["body"]
				var session: Dictionary = body["session"]
				info["mode"] = str(session.get("mode", ""))
				if info["mode"] == String(Config.MODE_MECHANIC_TRAINING):
					info["scenario"] = str(session.get("scenario", ""))
					if info["scenario"] == "BA":
						info["ba_target"] = int(session.get("ba_target", 0))
				info["level"] = str(session.get("level", ""))
				info["saved_at_unix"] = float(body.get("saved_at_unix", 0.0))
		result.append(info)
	return result


## Reads and checks a slot without loading it: {"error": String, "body": Dictionary}.
func read_slot(slot: int) -> Dictionary:
	var result: Dictionary = {"error": "", "body": {}}
	if slot < 0 or slot >= SLOT_COUNT:
		result["error"] = "slot %d does not exist (0 to %d)" % [slot, SLOT_COUNT - 1]
		return result
	var path: String = slot_path(slot)
	if not FileAccess.file_exists(path):
		result["error"] = "slot %d is empty" % slot
		return result
	var text: String = FileAccess.get_file_as_string(path)
	var json: JSON = JSON.new()
	if json.parse(text) != OK:
		result["error"] = "slot %d is corrupted (not JSON: %s at line %d)" % [slot, json.get_error_message(), json.get_error_line()]
		return result
	var problem: String = check_document(json.data)
	if not problem.is_empty():
		result["error"] = "slot %d: %s" % [slot, problem]
		return result
	result["body"] = (json.data as Dictionary)["body"]
	return result


## "" when `document` is a save this game can load, else why not. Changes nothing.
static func check_document(document: Variant) -> String:
	if not (document is Dictionary):
		return "the file is corrupted (not a save object)"
	var doc: Dictionary = document
	if str(doc.get("format", "")) != FORMAT:
		return "the file is not a BowlingSim2027 save"
	var version: Variant = doc.get("version")
	if (version is int or version is float) and int(version) == 1:
		return "this save was made by an older version of the game (save version 1: one lane, no GS-X lane pair, no clock) and cannot be rebuilt faithfully: start a new game"
	if not (version is int or version is float) or int(version) != VERSION:
		return "unknown save version %s (this game reads version %d)" % [str(version), VERSION]
	var body_value: Variant = doc.get("body")
	if not (body_value is Dictionary):
		return "the file is corrupted (no body)"
	var body: Dictionary = body_value
	if str(doc.get("checksum", "")) != checksum(body):
		return "the file is corrupted (checksum mismatch)"
	var lane_problem: String = check_lane(body.get("lane"), body.get("lane_seed"))
	if not lane_problem.is_empty():
		return lane_problem
	var session_value: Variant = body.get("session")
	var session_problem: String = GameSession.check_save(session_value)
	if not session_problem.is_empty():
		return session_problem
	var lane_block: Dictionary = body["lane"]
	if str((session_value as Dictionary)["mode"]) != str(lane_block["mode"]):
		return "the session mode and the lane mode differ"
	return RearLadder.check_save(body.get("ladders", {}))


## sha256 of the body as canonical JSON (sorted keys, the values as JSON parses them back).
static func checksum(body: Dictionary) -> String:
	var canonical: Variant = JSON.parse_string(JSON.stringify(body))
	return JSON.stringify(canonical, "", true).sha256_text()


## "" when LaneController.load_save can rebuild this lane save without refusing it, else why not.
static func check_lane(lane_value: Variant, seed_text: Variant) -> String:
	if not (lane_value is Dictionary):
		return "the lane state is missing"
	var lane: Dictionary = lane_value
	var shape: String = LaneController.check_save_shape(lane)
	if not shape.is_empty():
		return shape
	if not (seed_text is String) or not (seed_text as String).is_valid_int():
		return "the lane seed is missing"
	if not Config.modes().has(StringName(str(lane.get("mode", "")))):
		return "unknown game mode '%s'" % str(lane.get("mode", ""))
	var known_states: PackedStringArray = PackedStringArray()
	for state: Variant in Config.core_data().machine.get("states", []):
		if state is Dictionary:
			known_states.append(str((state as Dictionary).get("state_id", "")))
	if not known_states.has(str(lane.get("initial_state", ""))):
		return "unknown machine state '%s'" % str(lane.get("initial_state", ""))
	if not Config.LEVELS.has(StringName(str(lane.get("assistance_level", "")))):
		return "unknown assistance level '%s'" % str(lane.get("assistance_level", ""))
	if not (lane.get("reveal_root_cause") is bool):
		return "the reveal setting is missing"
	var deliveries_value: Variant = lane.get("deliveries")
	if not (deliveries_value is Array):
		return "the scored deliveries are missing"
	var scoring: Scoring = Scoring.new()
	for delivery: Variant in deliveries_value:
		if not (delivery is Dictionary):
			return "a scored delivery is corrupted"
		var d: Dictionary = delivery
		var before: Variant = d.get("before")
		var after: Variant = d.get("after")
		if not (before is int or before is float) or not (after is int or after is float) or not (d.get("foul") is bool):
			return "a scored delivery is corrupted"
		if not scoring.record_delivery(int(before), int(after), bool(d["foul"])):
			return "the scored deliveries do not form a valid game"
	return ""


func _save(slot: int) -> String:
	if slot < 0 or slot >= SLOT_COUNT:
		return "slot %d does not exist (0 to %d)" % [slot, SLOT_COUNT - 1]
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null:
		return "no lane is running"
	var session: GameSession = GameSession.find(get_tree())
	if session != null and session.sandbox_override_active():
		return "a lane running on edited sandbox data cannot be saved (the edits are not restorable)"
	var lane_save: Dictionary = lane.to_save()
	var body: Dictionary = {
		"saved_at_unix": Time.get_unix_time_from_system(),
		"lane_seed": str(int(lane_save.get("seed", 0))),
		"lane": lane_save,
		"ladders": RearLadder.save_all(get_tree()),
		"session": session.to_save() if session != null and session.active else _session_from_config(lane_save),
	}
	var document: Dictionary = {"format": FORMAT, "version": VERSION, "checksum": checksum(body), "body": body}
	var problem: String = check_document(JSON.parse_string(JSON.stringify(document)))
	if not problem.is_empty():
		return "the game state cannot be saved: %s" % problem
	if DirAccess.make_dir_recursive_absolute(save_dir) != OK:
		return "cannot create %s" % save_dir
	var path: String = slot_path(slot)
	var temp_path: String = path + ".tmp"
	var file: FileAccess = FileAccess.open(temp_path, FileAccess.WRITE)
	if file == null:
		return "cannot write %s (%s)" % [temp_path, error_string(FileAccess.get_open_error())]
	file.store_string(JSON.stringify(document, "\t"))
	file.close()
	if DirAccess.rename_absolute(temp_path, path) != OK:
		DirAccess.remove_absolute(temp_path)
		return "cannot write %s" % path
	return ""


func _load(slot: int) -> String:
	var read: Dictionary = read_slot(slot)
	if not str(read["error"]).is_empty():
		return str(read["error"])
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null:
		return "no lane is running"
	var body: Dictionary = read["body"]
	var ladders: Dictionary = body.get("ladders", {})
	var placement_error: String = RearLadder.check_placements(get_tree(), ladders)
	if not placement_error.is_empty():
		return placement_error
	var lane_save: Dictionary = (body["lane"] as Dictionary).duplicate(true)
	lane_save["seed"] = str(body["lane_seed"]).to_int()
	# JSON numbers come back as floats: hand LaneController the scored deliveries as ints again.
	var deliveries: Array = []
	for delivery: Variant in lane_save["deliveries"]:
		var d: Dictionary = delivery
		deliveries.append({"before": int(d["before"]), "after": int(d["after"]), "foul": bool(d["foul"])})
	lane_save["deliveries"] = deliveries
	var phases: Array = []
	for phase: Variant in lane_save["ec_phase_ms"]:
		phases.append(int(phase))
	lane_save["ec_phase_ms"] = phases
	if not lane.load_save(lane_save):
		return "slot %d: the lane state was refused" % slot
	var session: GameSession = GameSession.find(get_tree())
	if session != null:
		var problem: String = session.restore(body["session"] as Dictionary)
		if not problem.is_empty():
			# check_document already accepted it: a broken invariant.
			push_error("SaveService: the session was refused after the lane loaded: " + problem)
			return problem
	RearLadder.restore_all(get_tree(), ladders)
	return ""


## The session block when no GameSession runs a session: the lane's mode, Config's level, no
## scenario (an inactive session).
static func _session_from_config(lane_save: Dictionary) -> Dictionary:
	return {
		"version": GameSession.STATE_VERSION,
		"active": false,
		"mode": str(lane_save.get("mode", String(Config.game_mode))),
		"level": String(Config.assistance_level),
		"seed": str(int(lane_save.get("seed", 0))),
		"scenario": "",
		"challenge": null,
		"incidents": null,
	}
