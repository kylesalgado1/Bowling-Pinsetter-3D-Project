class_name GameSession
extends Node
## One game session (SPEC section 19 and 20): the mode, the assistance level, the scenario and the
## mode's rules, on top of the lane's LaneController.
##
## Shared architecture: every mode runs the same lane simulation, fault engine, diagnostics and
## repair validator. A mode only changes:
## - Free Bowling: the data's mode multiplier (0.0 in data/probabilities/default.json): no random
##   faults, no scenario, no incidents.
## - Bowling Center Operations: the data's probabilities (multiplier 1.0) plus customer incidents
##   (SessionIncidentSchedule, injected through LaneController.inject_incident).
## - Mechanic Training: the player picks a supported code (FaultEffects.supported_codes); it is
##   forced with LaneController.force_fault, so the core draws it on the next machine event.
## - Expert Challenge: a hidden supported scenario drawn from the session seed, the expert level,
##   and a timed repair scored by SessionChallenge (game data, not a Brunswick fact).
## - Sandbox: the data's probabilities plus SandboxTools (separate from the normal controls).
##
## Levels change only the assistance: Config.assistance_level and the reveal toggle. They never
## restart or touch the lane simulation, so the same seed and inputs give the same simulation at
## every level.
##
## Hidden data: the session never reads lane.sim. The Expert Challenge scenario code is kept here
## for the force and the save, but visible_state(), scenario_label() and session_started never
## carry it.
##
## Found by group "game_session". Needs a LaneController in the tree (LaneController.find).

## The session changed (started, restored, level changed, challenge progress).
signal session_changed()

const GROUP: StringName = &"game_session"
const STATE_VERSION: int = 1
const HIDDEN_SEED_SALT: String = "expert_challenge"
## The Expert Challenge always runs at this level (SPEC section 19: no auto reveal or highlighting).
const CHALLENGE_LEVEL: StringName = &"expert"
## Modes that run a scenario picked from the supported codes.
const SCENARIO_MODES: Array[StringName] = [Config.MODE_MECHANIC_TRAINING, Config.MODE_EXPERT_CHALLENGE]

var active: bool = false
var mode: StringName = Config.MODE_FREE_BOWLING
var level: StringName = &"beginner"
var seed_value: int = 0
## Expert Challenge state (null in every other mode).
var challenge: SessionChallenge = null
## Customer incidents (Bowling Center Operations only).
var incidents: SessionIncidentSchedule = null
## Sandbox tools (Sandbox only).
var sandbox: SandboxTools = null

## The scenario code (Mechanic Training: shown; Expert Challenge: hidden).
var _scenario: String = ""
## Bumped on every start/restore so a deferred incident of an older session is dropped.
var _generation: int = 0


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	EventBus.delivery_recorded.connect(_on_delivery_recorded)
	EventBus.fault_raised.connect(_on_fault_raised)
	EventBus.interaction_result.connect(_on_interaction_result)
	EventBus.verification_changed.connect(_on_verification_changed)


static func find(tree: SceneTree) -> GameSession:
	return tree.get_first_node_in_group(GROUP) as GameSession


func _process(delta: float) -> void:
	if challenge != null and challenge.running:
		challenge.tick(delta)


## Starts a session. Returns "" when started, else why it was refused (nothing changed then).
## `scenario`: Mechanic Training needs a supported code; Expert Challenge takes "" (drawn from the
## seed, hidden) or a supported code (still hidden); the other modes take "".
func start(new_mode: StringName, new_level: StringName, new_seed: int, scenario: String = "") -> String:
	var problem: String = check_start(new_mode, new_level, scenario)
	if not problem.is_empty():
		return problem
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null:
		return "no lane is running"
	var effective_level: StringName = CHALLENGE_LEVEL if new_mode == Config.MODE_EXPERT_CHALLENGE else new_level
	var picked: String = scenario
	if new_mode == Config.MODE_EXPERT_CHALLENGE and picked.is_empty():
		picked = pick_hidden_scenario(new_seed)
	_generation += 1
	Config.set_game_mode(new_mode)
	Config.set_assistance_level(effective_level)
	Config.rng_seed = new_seed
	lane.start_lane(new_seed, new_mode)
	if SCENARIO_MODES.has(new_mode) and not lane.force_fault(picked):
		# check_start accepted a supported code: the core refusing it is a broken invariant.
		push_error("GameSession: the core refused to force scenario %s" % picked)
	mode = new_mode
	level = effective_level
	seed_value = new_seed
	_scenario = picked if SCENARIO_MODES.has(new_mode) else ""
	incidents = SessionIncidentSchedule.new(new_seed) if new_mode == Config.MODE_CENTER_OPERATIONS else null
	challenge = SessionChallenge.new() if new_mode == Config.MODE_EXPERT_CHALLENGE else null
	sandbox = SandboxTools.new(lane) if new_mode == Config.MODE_SANDBOX else null
	active = true
	EventBus.session_started.emit(mode, level, scenario_label())
	session_changed.emit()
	return ""


## "" when start() would accept these arguments, else why not.
func check_start(new_mode: StringName, new_level: StringName, scenario: String = "") -> String:
	if not Config.modes().has(new_mode):
		return "unknown game mode '%s'" % new_mode
	if not Config.LEVELS.has(new_level):
		return "unknown assistance level '%s'" % new_level
	var supported: PackedStringArray = FaultEffects.supported_codes()
	if new_mode == Config.MODE_MECHANIC_TRAINING:
		if scenario.is_empty():
			return "pick a code to practise (%s)" % ", ".join(supported)
		if not supported.has(scenario):
			return "code %s is not supported yet; Mechanic Training offers %s" % [scenario, ", ".join(supported)]
	elif new_mode == Config.MODE_EXPERT_CHALLENGE:
		if supported.is_empty():
			return "no supported code to build a challenge from"
		if not scenario.is_empty() and not supported.has(scenario):
			return "code %s is not supported yet" % scenario
	elif not scenario.is_empty():
		return "%s has no scenario" % Config.MODE_TITLES.get(new_mode, String(new_mode))
	return ""


## The codes the player may pick in Mechanic Training.
static func training_codes() -> PackedStringArray:
	return FaultEffects.supported_codes()


## The Expert Challenge scenario for a seed (deterministic; only supported codes).
static func pick_hidden_scenario(seed_for: int) -> String:
	var supported: PackedStringArray = FaultEffects.supported_codes()
	if supported.is_empty():
		return ""
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = hash([seed_for, HIDDEN_SEED_SALT])
	return supported[rng.randi_range(0, supported.size() - 1)]


## Changes the assistance level only (never the simulation). Refused in the Expert Challenge,
## which always runs at the expert level.
func set_level(new_level: StringName) -> String:
	if not Config.LEVELS.has(new_level):
		return "unknown assistance level '%s'" % new_level
	if mode == Config.MODE_EXPERT_CHALLENGE and active and new_level != CHALLENGE_LEVEL:
		return "the Expert Challenge runs at the expert level"
	Config.set_assistance_level(new_level)
	level = new_level
	session_changed.emit()
	return ""


## The beginner-only reveal toggle (SPEC section 15).
func set_reveal_root_cause(on: bool) -> String:
	if on and Config.assistance_level != &"beginner":
		return "reveal is available at the beginner level only"
	Config.set_reveal_root_cause(on)
	session_changed.emit()
	return ""


## The scenario as the player may see it: the Mechanic Training code, else "".
func scenario_label() -> String:
	return _scenario if mode == Config.MODE_MECHANIC_TRAINING else ""


## True when the lane runs on sandbox-edited data (a save could not restore it faithfully).
func sandbox_override_active() -> bool:
	return sandbox != null and sandbox.applied


## Everything the HUD may show. Never the Expert Challenge scenario or an incident's cause.
func visible_state() -> Dictionary:
	return {
		"active": active,
		"mode": mode,
		"mode_title": str(Config.MODE_TITLES.get(mode, String(mode))),
		"level": level,
		"reveal_root_cause": Config.reveal_root_cause,
		"seed": seed_value,
		"scenario": scenario_label(),
		"scenario_hidden": mode == Config.MODE_EXPERT_CHALLENGE,
		"challenge": challenge.visible_state() if challenge != null else {},
		"incidents": incidents.visible_state() if incidents != null else {},
		"sandbox": sandbox != null,
	}


# --- Save / restore -------------------------------------------------------------------------------

func to_save() -> Dictionary:
	return {
		"version": STATE_VERSION,
		"active": active,
		"mode": String(mode),
		"level": String(level),
		"seed": str(seed_value),
		"scenario": _scenario,
		"challenge": challenge.to_dict() if challenge != null else null,
		"incidents": incidents.to_dict() if incidents != null else null,
	}


## "" when `state` is a valid to_save() result, else why not. Changes nothing.
static func check_save(state: Variant) -> String:
	if not (state is Dictionary):
		return "the session is not an object"
	var d: Dictionary = state
	if int(d.get("version", 0)) != STATE_VERSION:
		return "unknown session version %s" % str(d.get("version"))
	if not (d.get("active") is bool):
		return "session 'active' must be a boolean"
	var saved_mode: StringName = StringName(str(d.get("mode", "")))
	if not Config.modes().has(saved_mode):
		return "unknown game mode '%s'" % saved_mode
	if not Config.LEVELS.has(StringName(str(d.get("level", "")))):
		return "unknown assistance level '%s'" % str(d.get("level", ""))
	var seed_text: Variant = d.get("seed")
	if not (seed_text is String) or not (seed_text as String).is_valid_int():
		return "session 'seed' must be an integer string"
	var scenario: Variant = d.get("scenario")
	if not (scenario is String):
		return "session 'scenario' must be a string"
	if not (scenario as String).is_empty() and not FaultEffects.supported_codes().has(scenario as String):
		return "the saved scenario %s is not supported" % scenario
	if bool(d["active"]) and SCENARIO_MODES.has(saved_mode) and (scenario as String).is_empty():
		return "a %s session needs its scenario" % saved_mode
	# An active session carries its mode's state; an inactive one (no session started) may not.
	var needs_state: bool = bool(d["active"])
	if saved_mode == Config.MODE_EXPERT_CHALLENGE and (needs_state or d.get("challenge") != null):
		var challenge_problem: String = SessionChallenge.check_dict(d.get("challenge"))
		if not challenge_problem.is_empty():
			return challenge_problem
	if saved_mode == Config.MODE_CENTER_OPERATIONS and (needs_state or d.get("incidents") != null):
		var incidents_problem: String = SessionIncidentSchedule.check_dict(d.get("incidents"))
		if not incidents_problem.is_empty():
			return incidents_problem
	return ""


## Restores a checked session after LaneController.load_save rebuilt the lane (it already set
## Config's mode, level and reveal). Does not restart the lane. Returns "" or why not.
func restore(state: Dictionary) -> String:
	var problem: String = check_save(state)
	if not problem.is_empty():
		return problem
	_generation += 1
	active = bool(state["active"])
	mode = StringName(str(state["mode"]))
	level = StringName(str(state["level"]))
	seed_value = str(state["seed"]).to_int()
	_scenario = str(state["scenario"])
	var challenge_state: Variant = state.get("challenge")
	var incidents_state: Variant = state.get("incidents")
	challenge = SessionChallenge.from_dict(challenge_state as Dictionary) if mode == Config.MODE_EXPERT_CHALLENGE and challenge_state is Dictionary else null
	incidents = SessionIncidentSchedule.from_dict(incidents_state as Dictionary) if mode == Config.MODE_CENTER_OPERATIONS and incidents_state is Dictionary else null
	var lane: LaneController = LaneController.find(get_tree())
	sandbox = SandboxTools.new(lane) if mode == Config.MODE_SANDBOX else null
	Config.rng_seed = seed_value
	if Config.assistance_level != level:
		Config.set_assistance_level(level)
	EventBus.session_started.emit(mode, level, scenario_label())
	session_changed.emit()
	return ""


# --- EventBus listeners ---------------------------------------------------------------------------

func _on_delivery_recorded(_frame: int, _ball: int, _pinfall: int, _foul: bool, _next_mask: int, _game_over: bool) -> void:
	if not active or incidents == null:
		return
	var due: Dictionary = incidents.on_delivery()
	if not due.is_empty():
		# After the delivery's own signal handlers (the pinsetter cycle starts first).
		_inject_incident.call_deferred(due, _generation)


func _inject_incident(incident: Dictionary, generation: int) -> void:
	if generation != _generation or incidents == null:
		return
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null:
		return
	if lane.inject_incident(str(incident["code"]), str(incident["cause_id"]), int(incident["variant_index"])):
		incidents.mark_injected()
	else:
		incidents.mark_refused()
	session_changed.emit()


func _on_fault_raised(code: String) -> void:
	if active and challenge != null and not challenge.running and not challenge.completed:
		challenge.on_fault_raised(code)
		session_changed.emit()


func _on_interaction_result(_component_id: StringName, _interaction: StringName, allowed: bool, _reason: String) -> void:
	if active and challenge != null and challenge.running:
		challenge.on_interaction_result(allowed)
		session_changed.emit()


func _on_verification_changed(_code: String, status: StringName) -> void:
	if active and challenge != null and challenge.running:
		challenge.on_verification(status)
		session_changed.emit()
