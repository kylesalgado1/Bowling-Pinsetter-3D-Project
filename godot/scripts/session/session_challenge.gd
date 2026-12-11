class_name SessionChallenge
extends RefCounted
## The Expert Challenge's timed repair (SPEC section 20: "unknown fault; track diagnostic accuracy,
## completion, and safety compliance").
##
## Everything here is game data, not a Brunswick fact. It only counts what the core already
## decided, from the EventBus:
## - the clock starts when the core raises the first fault (fault_raised) and stops when the core
##   reports verification passed for the case (verification_changed);
## - safety compliance: every interaction the core blocked (interaction_result, allowed = false);
## - diagnostic accuracy: every failed verification (a restart with the fault still there).
## Nothing here decides whether a repair worked: RepairValidator does, through LaneController.
##
## Score (gameplay_assumption): BASE_SCORE - SECOND_PENALTY per second - BLOCKED_PENALTY per
## blocked action - FAILED_PENALTY per failed verification, never below 0; 0 until completed.

const BASE_SCORE: int = 1000
const SECOND_PENALTY: float = 1.0
const BLOCKED_PENALTY: int = 50
const FAILED_PENALTY: int = 150
const STATE_VERSION: int = 1

## The clock runs (the fault is showing, the repair is not verified yet).
var running: bool = false
var completed: bool = false
var elapsed_s: float = 0.0
var blocked_actions: int = 0
var failed_verifications: int = 0
## The code the controller displayed when the clock started (visible on the Nexgen display).
var code: String = ""


func on_fault_raised(raised_code: String) -> void:
	if running or completed:
		return
	running = true
	code = raised_code


func on_interaction_result(allowed: bool) -> void:
	if running and not allowed:
		blocked_actions += 1


func on_verification(status: StringName) -> void:
	if not running:
		return
	if status == &"failed":
		failed_verifications += 1
	elif status == &"passed":
		running = false
		completed = true


func tick(delta: float) -> void:
	if running:
		elapsed_s += delta


func score() -> int:
	if not completed:
		return 0
	var value: float = float(BASE_SCORE) - elapsed_s * SECOND_PENALTY - float(blocked_actions * BLOCKED_PENALTY) - float(failed_verifications * FAILED_PENALTY)
	return maxi(0, roundi(value))


## What the HUD may show (nothing hidden: the code is the displayed one).
func visible_state() -> Dictionary:
	return {
		"running": running,
		"completed": completed,
		"elapsed_s": elapsed_s,
		"blocked_actions": blocked_actions,
		"failed_verifications": failed_verifications,
		"code": code,
		"score": score(),
	}


func to_dict() -> Dictionary:
	return {
		"version": STATE_VERSION,
		"running": running,
		"completed": completed,
		"elapsed_s": elapsed_s,
		"blocked_actions": blocked_actions,
		"failed_verifications": failed_verifications,
		"code": code,
	}


## "" when `state` is a valid to_dict() result, else why not.
static func check_dict(state: Variant) -> String:
	if not (state is Dictionary):
		return "the challenge state is not an object"
	var d: Dictionary = state
	if int(d.get("version", 0)) != STATE_VERSION:
		return "unknown challenge state version %s" % str(d.get("version"))
	for key: String in ["running", "completed"]:
		if not (d.get(key) is bool):
			return "challenge '%s' must be a boolean" % key
	for key: String in ["elapsed_s", "blocked_actions", "failed_verifications"]:
		var value: Variant = d.get(key)
		if not (value is int or value is float) or float(value) < 0.0:
			return "challenge '%s' must be a number >= 0" % key
	if not (d.get("code") is String):
		return "challenge 'code' must be a string"
	return ""


static func from_dict(state: Dictionary) -> SessionChallenge:
	var challenge: SessionChallenge = SessionChallenge.new()
	challenge.running = bool(state["running"])
	challenge.completed = bool(state["completed"])
	challenge.elapsed_s = float(state["elapsed_s"])
	challenge.blocked_actions = int(state["blocked_actions"])
	challenge.failed_verifications = int(state["failed_verifications"])
	challenge.code = str(state["code"])
	return challenge
