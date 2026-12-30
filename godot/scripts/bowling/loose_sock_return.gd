extends RefCounted
## A pin pulled from a staged obstruction is a centred service prop.
## Release it at the mouth of the same physical sleeve as inventory pins.
## Gravity and wall contacts carry it down without a PinDeck reservation.

const CENTER := Vector3.UP * (Pin.HEIGHT_M * 0.5)


static func available(body: RigidBody3D, deck: PinDeck, side: float) -> bool:
	if not is_instance_valid(body) or not body.is_inside_tree() or not is_instance_valid(deck):
		return false
	if not body.is_in_group(StuckObject.DEBRIS_GROUP) or body.get_meta(StuckObject.META_KIND, "") != "pin":
		return false
	var entry := deck.sock_entry(side)
	return entry != Transform3D.IDENTITY and _fits(body, entry.translated_local(CENTER))


static func start(body: RigidBody3D, deck: PinDeck, side: float) -> bool:
	if not available(body, deck, side) or body.collision_layer != PhysicsLayers.LOOSE:
		return false
	if not body.freeze and not body.is_in_group(HandGrab.GRIPPED):
		return false
	if not Pin.at_sock(body.global_transform, deck.sock_entry(side).translated_local(CENTER)):
		return false
	body.freeze = false
	body.sleeping = false
	body.collision_mask |= PhysicsLayers.PIN_CONTACT
	return true


## Debris has the three contact sections of Pin.fit_body, with no extra
## sweep envelope. Only check clearance at the hand's release point.
static func _fits(body: RigidBody3D, pose: Transform3D) -> bool:
	var query := PhysicsShapeQueryParameters3D.new()
	query.collision_mask = Pin.SERVICE_MASK
	query.exclude = [body.get_rid()]
	var space := body.get_world_3d().direct_space_state
	for child: Node in body.get_children():
		var section := child as CollisionShape3D
		if section == null or section.disabled:
			continue
		query.shape = section.shape
		query.transform = pose * section.transform
		if not space.intersect_shape(query, 1).is_empty():
			return false
	return true
