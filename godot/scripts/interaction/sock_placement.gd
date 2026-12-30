extends RefCounted
## The hand sweeps the held pin to the closest sleeve and releases it to gravity.

const LooseReturn := preload("res://scripts/bowling/loose_sock_return.gd")
const MIDDLE := Vector3.UP * Pin.HEIGHT_M * 0.5
const BLOCKED := "Sock chute blocked. Move the pin clear or try the other side."
const FAR := "Move closer to the sock chute above the transport band."
const ABOVE_BELT := PinDeck.BELT_TOP + PinDeck.PIN_RADIUS_M * 2.0 + Pin.HEIGHT_M * 0.5

var deck: PinDeck
var number: int
var side: float
var target: Transform3D
var _stall := 0.0


## No camera hit required. A service prop can use any nearby machine.
## An inventory pin always stays with its own deck.
static func nearest(item: Node3D, hall: BowlingLane, eye: Vector3) -> Dictionary:
	if hall == null:
		return {}
	var best := InteractionSystem.MACHINE_PIN_REACH_M
	var offer := {}
	for rig: PinsetterView in hall.views:
		if rig.deck == null or (item is Pin and item.get_parent() != rig.deck):
			continue
		for sign_x: float in [-1.0, 1.0]:
			var entry := rig.deck.sock_entry(sign_x)
			if entry == Transform3D.IDENTITY:
				continue
			var grip := entry.translated_local(MIDDLE)
			var distance := eye.distance_to(grip.origin)
			if distance < best:
				offer = {"deck": rig.deck, "number": rig.number, "side": sign_x, "target": grip}
				best = distance
	return offer


func begin(offer: Dictionary, body: RigidBody3D) -> bool:
	deck = offer.deck
	number = offer.number
	side = offer.side
	target = offer.target
	return deck.sock_available(body as Pin, side) if body is Pin else LooseReturn.available(body, deck, side)


## Stay level while turning above the opening. A high carry can descend
## toward the clearance for one fallen pin on the belt during the reach.
## Lower grips rely on the hand's contact sweeps to slide past obstacles.
func next_goal(current: Transform3D) -> Transform3D:
	var goal := target
	var across := (target.origin - current.origin).slide(Vector3.UP)
	if across.length() > 0.002 or current.basis.y.angle_to(target.basis.y) > 0.006:
		goal.origin.y = clampf(current.origin.y, target.origin.y, ABOVE_BELT)
	return goal


func obstructed(current: Transform3D, next: Transform3D, delta: float) -> bool:
	if current.is_equal_approx(next):
		_stall += delta
	else:
		_stall = 0.0
	return _stall >= 0.18


func release(body: RigidBody3D, layer: int, mask: int) -> bool:
	if body is Pin:
		return deck.feed_sock(body as Pin, side)
	body.collision_layer = layer
	body.collision_mask = mask
	if LooseReturn.start(body, deck, side):
		return true
	body.collision_layer = PhysicsLayers.HELD_PIN
	body.collision_mask = Pin.SERVICE_MASK
	return false
