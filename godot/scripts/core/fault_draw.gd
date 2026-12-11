class_name FaultDraw
extends RefCounted
## The full record of one FaultEngine evaluation (SPEC section 8). Hidden data: it stays inside the
## core (FaultEngine, DiagnosticEngine, tests) and is never sent to the assistant.

## &"random" (probability draw), &"forced" (developer force_next) or &"incident" (inject).
const ORIGIN_RANDOM: StringName = &"random"
const ORIGIN_FORCED: StringName = &"forced"
const ORIGIN_INCIDENT: StringName = &"incident"

## False when the evaluation failed (sum of p > 1, invalid config, ineligible forced code).
var ok: bool = true
## Why ok is false ("" when ok).
var error: String = ""
## The machine event that triggered the evaluation.
var event: StringName = &""
## Eligible codes, in data order.
var eligible: PackedStringArray = PackedStringArray()
## code -> clamped probability, for the eligible codes.
var p: Dictionary = {}
var p_sum: float = 0.0
var p_none: float = 1.0
## The uniform draw in [0, 1); -1.0 when no draw happened.
var u: float = -1.0
## Selected code, "" for none.
var code: String = ""
var cause_id: String = ""
## Index into FaultEffects variants of the cause; -1 when none.
var variant_index: int = -1
## True when the code came from force_next or inject rather than the probability draw.
var forced: bool = false
var origin: StringName = ORIGIN_RANDOM
## Eligibility reasons when a forced/injected code was refused.
var reasons: PackedStringArray = PackedStringArray()


func to_dict() -> Dictionary:
	var probabilities: Dictionary = {}
	var keys: Array = p.keys()
	keys.sort()
	for key: Variant in keys:
		probabilities[str(key)] = p[key]
	return {
		"cause_id": cause_id,
		"code": code,
		"eligible": Array(eligible),
		"error": error,
		"event": String(event),
		"forced": forced,
		"ok": ok,
		"origin": String(origin),
		"p": probabilities,
		"p_none": p_none,
		"p_sum": p_sum,
		"reasons": Array(reasons),
		"u": u,
		"variant_index": variant_index,
	}
