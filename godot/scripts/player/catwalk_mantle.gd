extends RefCounted
## The front lip is reachable from the lane. Plan a tucked climb in the
## existing opening. Input, posture, gravity and collision stay on the player.

const DURATION: float = 1.05
const BRACE_END: float = 0.22
const LIFT_END: float = 0.64
const STEP_END: float = 0.92
const TOE_CLEARANCE: float = 0.032
const HAND_SPAN: float = 0.36


static func in_opening(deck: ServiceAisle.Catwalk, feet: Vector3) -> bool:
	return feet.z >= deck.FRONT_Z and feet.z < deck.mask_z and deck.over_span(feet.x) \
		and feet.y >= deck.floor_y - PlayerController.Stance.DEPTH and feet.y < deck.DECK_Y - PlayerController.MANTLE_MIN_M


## The crosshair may land just inside the tread or on its 52 mm edge.
## Never take a control, part or carried item's interaction.
static func offer(player: PlayerController, deck: ServiceAisle.Catwalk, hit: Dictionary) -> Dictionary:
	var feet: Vector3 = player.global_position
	if not in_opening(deck, feet) or hit.get("collider") != deck:
		return {}
	var grip: Vector3 = Vector3(feet.x, deck.DECK_Y, deck.FRONT_Z)
	var aim: Vector3 = hit["position"]
	if aim.z < deck.FRONT_Z - deck.WIDTH * 0.6 or absf(aim.x - grip.x) > HAND_SPAN or aim.y < grip.y - deck.THICKNESS - 0.002:
		return {}
	var reach: float = PlayerController.MANTLE_REACH_M
	var shoulders: Vector3 = feet + Vector3.UP * (PlayerController.CROUCH_HEIGHT - PlayerController.Stance.DEPTH)
	if grip.y - feet.y > PlayerController.CAPSULE_HEIGHT or shoulders.distance_to(grip) > reach:
		return {}
	var index: int = CenterBuilding.nearest_index(feet.x)
	var controller: LaneController = player.lane.controller
	if index < LaneController.LANE_NUMBERS.size() and not controller.pair.lane(index).safety.is_isolated():
		return {"blocked": "Stop lane %02d before climbing up" % (index + 1)}
	var space: PhysicsDirectSpaceState3D = player.get_world_3d().direct_space_state
	var landing: Vector3 = Vector3(feet.x, deck.DECK_Y + 0.006, deck.ladder_z)
	# Check both handholds and both feet against the actual deck. A ray from
	# above also rejects an item left on top of the lip.
	for side: float in [-1.0, 1.0]:
		var palm: Vector3 = grip + Vector3(side * HAND_SPAN * 0.5, 0.0, -0.024)
		if not _on_plate(space, deck, palm) or not _on_plate(space, deck, landing + Vector3.RIGHT * side * 0.11):
			return {"blocked": "Clear the catwalk edge before climbing"}
	var brace: Vector3 = Vector3(feet.x, feet.y + 0.008, grip.z + PlayerController.Stance.DEPTH * 0.65)
	var lift: Vector3 = Vector3(feet.x, grip.y + TOE_CLEARANCE, brace.z)
	var step: Vector3 = Vector3(feet.x, lift.y, landing.z)
	var path: PackedVector3Array = PackedVector3Array([feet, brace, lift, step, landing])
	if not player._access_clear(path, PlayerController.Stance.Mode.CATWALK, PlayerController.CROUCH_HEIGHT):
		return {"blocked": "Move into clear space between the panel and the edge"}
	return {"path": path, "grip": grip}


static func _on_plate(space: PhysicsDirectSpaceState3D, deck: ServiceAisle.Catwalk, at: Vector3) -> bool:
	var ray: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
		at + Vector3.UP * 0.10, at - Vector3.UP * 0.015, PhysicsLayers.INTERACTION_MASK)
	var hit: Dictionary = space.intersect_ray(ray)
	return hit.get("collider") == deck and absf((hit["position"] as Vector3).y - deck.DECK_Y) < 0.003


## Time the grip, pull, weight transfer and foot plant independently. Each
## segment follows the same line that the preflight shape sweep checked.
static func point_at(path: PackedVector3Array, t: float) -> Vector3:
	if t < BRACE_END:
		return path[0].lerp(path[1], smoothstep(0.0, BRACE_END, t))
	if t < LIFT_END:
		return path[1].lerp(path[2], smoothstep(BRACE_END, LIFT_END, t))
	if t < STEP_END:
		return path[2].lerp(path[3], smoothstep(LIFT_END, STEP_END, t))
	return path[3].lerp(path[4], smoothstep(STEP_END, 1.0, t))
