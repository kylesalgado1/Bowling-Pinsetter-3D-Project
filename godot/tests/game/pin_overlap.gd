extends RefCounted
## How deep a pin sits in the bodies around it. Solid parts touch. Jolt lets
## a contact overlap by its slop and pushes back beyond that.
const SLOP := "physics/jolt_physics_3d/simulation/penetration_slop"
## What may be left over the slop. Jolt takes out a few percent of the rest at each step, so a pin
## that still moves, or that falls asleep first, sits a little deeper. In trials that was 0.11 mm.
const LEFT_M := 0.00025
## A mesh answers with one hit for each triangle, in no order. Ask for enough
## of them that the deepest one and every other body are in the answer.
const HITS := 1024


static func allowed() -> float:
	return float(ProjectSettings.get_setting(SLOP)) + LEFT_M


## Depth in metres for each body that the pin overlaps where it is now. The
## one-piece envelope fills in the neck. `exact` measures the three solid
## sections that Jolt collides instead.
static func depths(pin: Pin, mask: int, exact: bool = false) -> Dictionary[CollisionObject3D, float]:
	var hull := pin.get_child(0) as CollisionShape3D
	var result: Dictionary[CollisionObject3D, float] = {}
	if not exact:
		_measure(pin, hull.shape, hull.transform, mask, result)
		return result
	for section: Shape3D in pin._contact_shapes:
		_measure(pin, section, Transform3D.IDENTITY, mask, result)
	return result


static func _measure(pin: Pin, shape: Shape3D, offset: Transform3D, mask: int, result: Dictionary[CollisionObject3D, float]) -> void:
	var space := pin.get_world_3d().direct_space_state
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.transform = pin.global_transform * offset
	query.collision_mask = mask
	query.exclude = [pin.get_rid()]
	var bodies: Dictionary[RID, CollisionObject3D] = {}
	for hit: Dictionary in space.intersect_shape(query, HITS):
		bodies[hit.rid] = hit.collider
	for body: RID in bodies:
		var others: Array[RID] = [pin.get_rid()]
		for other: RID in bodies:
			if other != body:
				others.append(other)
		query.exclude = others
		var pairs := space.collide_shape(query, HITS)
		for i: int in range(0, pairs.size(), 2):
			var depth := pairs[i].distance_to(pairs[i + 1])
			result[bodies[body]] = maxf(result.get(bodies[body], 0.0), depth)
