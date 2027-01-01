class_name GameSession
extends Node
## One game session (SPEC section 19 and 20): the mode, the assistance level, the scenario and the
## mode's rules, on top of the lane's LaneController.
##
## Shared architecture: every mode runs the same lane simulation, fault engine, diagnostics and
## repair validator. A mode only changes:
## - Free Bowling: the data's mode multiplier (0.0 in data/probabilities/default.json): no random
##   faults, no scenario, no incidents.
## - Bowling Center Operations and Sandbox use the saved practice profile.
##   Until the first profile is applied they keep the original data settings
##   and, for Center Operations, the existing customer incident schedule.
## - Mechanic Training: one code with one of its causes (TrainingCauses), picked by the player
##   or drawn at random. A mechanic finds the machine stopped. A bowler meets most of the
##   problems on the next ball. A load request, a detector test, EL, EJ and BA start at once.
## - Expert Challenge: a hidden supported scenario drawn from the session seed, the expert level,
##   and a timed repair scored by SessionChallenge (game data, not a Brunswick fact).
## - Sandbox also makes SandboxTools available for explicit service scenarios.
##
## Levels select assistance and safety enforcement. Changing levels affects future actions
## without restarting the simulation or changing the physical switches.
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
## The exercise of a code whose start named no cause. The others leave it to the lane's seed.
const FIRST_EXERCISE := {"EJ": "pin_at_bottom", "EL": "pin_jam_at_shark_guides", "J1": "pin_in_table"}
## The BA exercises on the real ball return. Saved sessions hold these numbers.
const BA_PIN_JAM := 4
const BA_TWO_BALL_JAM := 5

const PracticeTraffic := preload("res://scripts/session/practice_traffic.gd")
const TrainingCauses := preload("res://scripts/session/training_causes.gd")
var profiles := FaultProfiles.new()
var active_profile: Dictionary = {}
var probability_seed := 0
var _traffic := PracticeTraffic.new()

var active: bool = false
var mode: StringName = Config.MODE_FREE_BOWLING
var level: StringName = &"beginner"
var seed_value: int = 0
## The lane save owns this setting because replay needs it before session restore.
var manual_timing: bool:
	get:
		var lane := LaneController.find(get_tree()) if is_inside_tree() else null
		return lane != null and lane.manual_timing
## Expert Challenge state (null in every other mode).
var challenge: SessionChallenge = null
## Customer incidents (Bowling Center Operations only).
var incidents: SessionIncidentSchedule = null
## Sandbox tools (Sandbox only).
var sandbox: SandboxTools = null

## The scenario code (Mechanic Training: shown; Expert Challenge: hidden).
var _scenario: String = ""
## Mechanic Training: the cause as the player picked it, TrainingCauses.RANDOM included. Which
## one Random drew stays in the lane. "" for a start that named no cause, and for an older save.
var cause := ""
## Draws the Random cause. Not the lane's generator, so a save replays the same problem.
var draws := RandomNumberGenerator.new()
## Bumped on every start/restore so a deferred incident of an older session is dropped.
var _generation: int = 0


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	draws.randomize()
	profiles.read_file(Config.fault_profiles_path)
	EventBus.delivery_recorded.connect(_on_delivery_recorded)
	EventBus.fault_raised.connect(_on_fault_raised)
	EventBus.interaction_result.connect(_on_interaction_result)
	EventBus.verification_changed.connect(_on_verification_changed)


static func find(tree: SceneTree) -> GameSession:
	return tree.get_first_node_in_group(GROUP) as GameSession


func _process(delta: float) -> void:
	if challenge != null and challenge.running:
		challenge.tick(delta)
		# Another repair can pass first. The clock then stops once the pin of
		# the accelerator fault is out and the machine runs again.
		var lane := LaneController.find(get_tree())
		if lane != null and challenge.code == "BA" and lane.verification_status() == DiagnosticEngine.STATUS_PASSED \
				and lane.machine_state() == &"running" and not lane.machine(1).pin_in_accelerator():
			challenge.on_verification(DiagnosticEngine.STATUS_PASSED)
			session_changed.emit()


## Starts a session. Returns "" when started, else why it was refused (nothing changed then).
## `scenario`: Mechanic Training needs a supported code; Expert Challenge takes "" (drawn from the
## seed, hidden) or a supported code (still hidden); the other modes take "".
## `new_cause`: one of TrainingCauses.ids(scenario) or RANDOM. Without one Mechanic Training
## stages the code's first exercise, and BA the one `target` names.
func start(new_mode: StringName, new_level: StringName, new_seed: int, scenario: String = "", as_mechanic: bool = false, target: int = 1, use_manual_timing: bool = false, new_cause: String = "") -> String:
	var problem: String = check_start(new_mode, new_level, scenario)
	if not problem.is_empty():
		return problem
	var training := new_mode == Config.MODE_MECHANIC_TRAINING
	if target < 1 or target > BA_TWO_BALL_JAM:
		return "Choose a BA exercise."
	if not new_cause.is_empty() and not (training and TrainingCauses.has(scenario, new_cause)):
		return "Choose one of the causes of this code."
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null:
		return "no lane is running"
	var choice := TrainingCauses.draw(scenario, draws) if new_cause == TrainingCauses.RANDOM else new_cause
	if scenario == "BA" and not choice.is_empty():
		target = TrainingCauses.ba_target(choice)
	if training and scenario == "BA" and target in [BA_PIN_JAM, BA_TWO_BALL_JAM] and _floor_scene() == null:
		return "This exercise needs a ball return."
	var effective_level: StringName = CHALLENGE_LEVEL if new_mode == Config.MODE_EXPERT_CHALLENGE else new_level
	var picked: String = scenario
	if new_mode == Config.MODE_EXPERT_CHALLENGE and picked.is_empty():
		picked = pick_hidden_scenario(new_seed)
	_generation += 1
	Config.set_game_mode(new_mode)
	Config.set_assistance_level(effective_level)
	Config.rng_seed = new_seed
	active_profile = {}
	lane.start_lane(new_seed, new_mode, &"running", null, use_manual_timing)
	mode = new_mode
	level = effective_level
	seed_value = new_seed
	_scenario = picked if SCENARIO_MODES.has(new_mode) else ""
	cause = TrainingCauses.of_ba_target(target) if training and scenario == "BA" and new_cause.is_empty() else new_cause
	incidents = SessionIncidentSchedule.new(new_seed) if new_mode == Config.MODE_CENTER_OPERATIONS else null
	challenge = SessionChallenge.new() if new_mode == Config.MODE_EXPERT_CHALLENGE else null
	sandbox = SandboxTools.new(lane) if new_mode == Config.MODE_SANDBOX else null
	active = true
	if sandbox != null:
		sandbox.restarted.connect(_sandbox_restarted)
	if mode in FaultProfiles.MODES and profiles.selected >= 0:
		_configure(lane, profiles.current())
	EventBus.session_started.emit(mode, level, scenario_label())
	# Install the challenge listener's state before generating the diagnostic
	# rack. Only the controller's fault_raised event starts its clock.
	if not _scenario.is_empty():
		if NexgenCycle.is_detector_test(_scenario):
			var problem_with_test := SandboxTools.run_detector_test(lane, _scenario)
			if not problem_with_test.is_empty():
				return problem_with_test
		elif training and _scenario == "BA" and target > 0:
			if target == BA_PIN_JAM:
				# Start with lane 01's delivery pressed against the pin.
				var floor_scene := _floor_scene()
				lane.block_return(1, "pin", false)
				floor_scene.ball_return.restore_waiting(1, {
					"delivery": true, "side": 0, "weight": floor_scene.ball.weight_lb, "progress": 0.0,
				})
				lane.accelerator.stage_pin(floor_scene.ball)
			elif target == BA_TWO_BALL_JAM:
				# Stage the older house ball at the drum, then lane 01's
				# delivery at the rear opening without scoring a throw.
				lane.block_return(1, "ball", false)
				lane.accelerator.lodge(_floor_scene().ball, true)
			else:
				# One physical ball starts a timed stall, including after a save.
				lane.block_return(2 if target == 2 else 1, "ball", target != 3)
		elif training:
			problem = _stage(lane, choice if not choice.is_empty() else FIRST_EXERCISE.get(_scenario, ""), as_mechanic)
			if not problem.is_empty():
				return problem
		# An empty holder needs no ball to be noticed. Anything else waits for the next one.
		elif not (lane.inject_incident(_scenario) if NexgenCycle.is_load(_scenario) else lane.force_fault(_scenario)):
			return "the controller refused to stage %s" % _scenario
	session_changed.emit()
	return ""


## Put the cause into the machine and let the controller find it. The mechanic has no ball to
## wait for. A load request and the EL, EJ and BA timers have never needed one either. An
## empty `choice` leaves the draw to the lane's seed.
func _stage(lane: LaneController, choice: String, as_mechanic: bool) -> String:
	var found := FaultEffects.find_variant(_scenario, choice)
	var cause_id: String = found.get("cause_id", "")
	var index: int = found.get("variant_index", -1)
	var at_once := as_mechanic or _scenario in ["BA", "EJ", "EL"] or NexgenCycle.is_load(_scenario)
	if not (lane.inject_incident(_scenario, cause_id, index) if at_once else lane.force_fault(_scenario, cause_id, index)):
		return "the controller refused to stage %s" % _scenario
	# The switches of a dead motor are fine until the machine tries to move.
	if at_once and NexgenCycle.is_cycle_code(_scenario) and lane.displayed_code().is_empty():
		return _floor_scene().request_set(1)
	return ""


func _floor_scene() -> BowlingLane:
	return get_tree().get_first_node_in_group(&"bowling_floor") as BowlingLane


func _physics_process(_delta: float) -> void:
	if not active or not active_profile.get("auto_cycle", false):
		return
	var floor_scene := _floor_scene()
	if floor_scene != null and floor_scene.controller.clock_running:
		_traffic.advance(floor_scene)


func _configure(lane: LaneController, profile: Dictionary) -> void:
	if active_profile.is_empty() or (profile.auto_cycle and not active_profile.auto_cycle):
		# Arming practice mid-session starts the stagger from now, even if
		# the previous profile has sat idle past all four start times.
		_traffic.reset(lane.clock_ms())
	if profile.fixed_seed:
		probability_seed = int(profile.seed)
	elif active_profile.is_empty() or active_profile.fixed_seed:
		var generator := RandomNumberGenerator.new()
		generator.randomize()
		probability_seed = generator.randi_range(0, FaultProfiles.MAX_SEED)
	active_profile = profile
	lane.configure_probabilities(active_profile, probability_seed)


func _sandbox_restarted() -> void:
	if mode == Config.MODE_SANDBOX and not active_profile.is_empty():
		var lane := LaneController.find(get_tree())
		_traffic.reset(lane.clock_ms())
		lane.configure_probabilities(active_profile, probability_seed)


func save_profile(draft: Dictionary) -> String:
	var problem := profiles.persist(Config.fault_profiles_path, draft)
	if problem.is_empty() and active and mode in FaultProfiles.MODES:
		_configure(LaneController.find(get_tree()), profiles.current())
	return problem


## A standard SET never samples a 50-series detector. Choose the diagnostic
## rack when that is the only exercise enabled for this lane.
func start_practice(number: int) -> String:
	if not active_profile.is_empty():
		var codes := FaultProfiles.rates_for(active_profile, number).keys()
		if not codes.is_empty() and codes.all(NexgenCycle.is_detector_test):
			return detector_test(number)
	return service_cycle(number)


func service_cycle(number: int) -> String:
	if active_profile.is_empty():
		return "Apply a profile in Center Operations or Sandbox first."
	return _traffic.cycle(_floor_scene(), number, false)


func detector_test(number: int) -> String:
	if active_profile.is_empty():
		return "Apply a profile in Center Operations or Sandbox first."
	return PracticeTraffic.detector_test(_floor_scene(), number)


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


## Changes assistance and safety for future interactions. Refused in the Expert Challenge,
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
		"manual_timing": manual_timing,
		"scenario": scenario_label(),
		"cause": cause,
		"scenario_hidden": mode == Config.MODE_EXPERT_CHALLENGE,
		"challenge": challenge.visible_state() if challenge != null else {},
		"incidents": incidents.visible_state() if incidents != null else {},
		"sandbox": sandbox != null,
	}


# --- Save / restore -------------------------------------------------------------------------------

func to_save() -> Dictionary:
	var state := {
		"version": STATE_VERSION,
		"active": active,
		"mode": String(mode),
		"level": String(level),
		"seed": str(seed_value),
		"scenario": _scenario,
		"challenge": challenge.to_dict() if challenge != null else null,
		"incidents": incidents.to_dict() if incidents != null else null,
	}
	if not cause.is_empty():
		state["cause"] = cause
	if not active_profile.is_empty():
		state["fault_profile"] = active_profile.duplicate(true)
		state["fault_seed"] = probability_seed
		state["traffic"] = _traffic.snapshot()
	return state


## The player's choice in a saved session. Before the cause buttons only BA had one.
static func saved_cause(state: Dictionary) -> String:
	if not state.has("cause") and state.get("mode") == String(Config.MODE_MECHANIC_TRAINING) and state.get("scenario") == "BA":
		return TrainingCauses.of_ba_target(int(state.get("ba_target", 0)))
	return str(state.get("cause", ""))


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
	if d.has("fault_profile"):
		if saved_mode not in FaultProfiles.MODES or not FaultProfiles.valid(d.fault_profile) or not PracticeTraffic.valid(d.get("traffic")):
			return "the saved probability profile is invalid"
		var saved_seed: Variant = d.get("fault_seed")
		if not (saved_seed is int or saved_seed is float) or int(saved_seed) != saved_seed or saved_seed < 0 or saved_seed > FaultProfiles.MAX_SEED:
			return "the saved probability seed is invalid"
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
	if d.has("ba_target"):
		var target: Variant = d.ba_target
		if saved_mode != Config.MODE_MECHANIC_TRAINING or scenario != "BA" or not (target is int or target is float) or not is_finite(target) or int(target) != target or target < 0 or target > BA_TWO_BALL_JAM:
			return "the saved BA exercise is invalid"
	if d.has("cause") and not (saved_mode == Config.MODE_MECHANIC_TRAINING and d.cause is String and TrainingCauses.has(scenario, d.cause)):
		return "the saved cause is invalid"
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
	cause = saved_cause(state)
	var challenge_state: Variant = state.get("challenge")
	var incidents_state: Variant = state.get("incidents")
	challenge = SessionChallenge.from_dict(challenge_state as Dictionary) if mode == Config.MODE_EXPERT_CHALLENGE and challenge_state is Dictionary else null
	incidents = SessionIncidentSchedule.from_dict(incidents_state as Dictionary) if mode == Config.MODE_CENTER_OPERATIONS and incidents_state is Dictionary else null
	var lane: LaneController = LaneController.find(get_tree())
	sandbox = SandboxTools.new(lane) if mode == Config.MODE_SANDBOX else null
	if sandbox != null:
		sandbox.restarted.connect(_sandbox_restarted)
	active_profile = state.get("fault_profile", {}).duplicate(true)
	probability_seed = int(state.get("fault_seed", 0))
	if not active_profile.is_empty():
		# Replay already restored the four streams and their diagnostic records.
		_traffic.reset(lane.clock_ms())
		_traffic.restore(state.traffic)
	Config.rng_seed = seed_value
	if Config.assistance_level != level:
		Config.set_assistance_level(level)
	EventBus.session_started.emit(mode, level, scenario_label())
	session_changed.emit()
	return ""


# --- EventBus listeners ---------------------------------------------------------------------------

func _on_delivery_recorded(_frame: int, _ball: int, _pinfall: int, _foul: bool, _next_mask: int, _game_over: bool) -> void:
	if not active or incidents == null or not active_profile.is_empty():
		return
	var due: Dictionary = incidents.on_delivery()
	if not due.is_empty():
		# After the delivery's own signal handlers (the pinsetter cycle starts first).
		_inject_incident.call_deferred(due, _generation)


func _inject_incident(incident: Dictionary, generation: int) -> void:
	if generation != _generation or incidents == null or not active_profile.is_empty():
		return
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null:
		return
	var accepted: bool = false
	if str(incident["code"]) == "BA":
		# A customer's object enters a cold return. The pair decides if
		# the resulting stall lasts long enough to trip protection.
		var object: String = str(incident["effect"]["value"])
		var id: StringName = &"ball_accelerator.assembly"
		if lane.machine_state() == &"running" and lane.physical_field(id, &"obstruction") == "none":
			lane.block_return(1, object)
			accepted = lane.physical_field(id, &"obstruction") == object
	else:
		accepted = lane.inject_incident(str(incident["code"]), str(incident["cause_id"]), int(incident["variant_index"]))
	if accepted:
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
		var lane := LaneController.find(get_tree())
		if status == DiagnosticEngine.STATUS_PASSED and challenge.code == "BA" and lane != null and lane.machine(1).pin_in_accelerator():
			return
		challenge.on_verification(status)
		session_changed.emit()
