class_name MechanicAim
extends RefCounted
## Test support: where on a component the mechanic can put the dot from where the eye is, the way
## a player moves the dot over a part until it is the one under the dot. Samples points in the
## component's world bounds and keeps those whose view ray (InteractionSystem.pick, the game's own
## ray) lands on that component itself (not an object stuck at it); the nearest such point wins.
## No positions are changed.

const STEPS: int = 6
## A point is preferred when rays this far off it (radians, up/down/left/right) still land on the
## part: the dot is a screen pixel, so a point on a part's very edge may miss by a hair.
const STEADY_RAD: float = 0.006


## The point to turn the view to so the dot lands on `component_id` nearest to `eye` (a sample
## inside its bounds whose ray lands on it, not the grazing hit point itself), or Vector3.INF when
## none does within `reach` (the hit point's distance, as InteractionSystem.hit_distance).
## pick_distance gives that hit's distance.
## Hits that E would grab instead of select (a stuck object, a part's work handle, a carriable).
const GRAB_KINDS: Array[StringName] = [HandGrab.KIND_STUCK, HandGrab.KIND_WORK, HandGrab.KIND_CARRY]


static func aim_point(interaction: InteractionSystem, eye: Vector3, component_id: StringName, reach: float = InteractionSystem.POINT_RANGE_M) -> Vector3:
	var best: Vector3 = Vector3.INF
	var best_distance: float = INF
	var steady: bool = false
	for target: Vector3 in _samples(ComponentRegistry.world_aabb(component_id)):
		var hit: Dictionary = interaction.pick(eye, target - eye, reach)
		if hit.is_empty() or StringName(hit.get("component_id", &"")) != component_id:
			continue
		# An object stuck at the part carries its id, but E on it is a grab, not a selection.
		if HandGrab.kind_of(hit) in GRAB_KINDS:
			continue
		var distance: float = eye.distance_to(hit["position"] as Vector3)
		var is_steady: bool = _steady(interaction, eye, target, component_id, reach)
		if (is_steady and not steady) or (is_steady == steady and distance < best_distance):
			best_distance = distance
			best = target
			steady = is_steady
	return best


static func _steady(interaction: InteractionSystem, eye: Vector3, target: Vector3, component_id: StringName, reach: float) -> bool:
	var direction: Vector3 = (target - eye).normalized()
	var side: Vector3 = direction.cross(Vector3.UP).normalized()
	if side == Vector3.ZERO:
		side = Vector3.RIGHT
	var up: Vector3 = side.cross(direction).normalized()
	for offset: Vector3 in [side, -side, up, -up]:
		var hit: Dictionary = interaction.pick(eye, direction + offset * STEADY_RAD, reach)
		if StringName(hit.get("component_id", &"")) != component_id or HandGrab.kind_of(hit) in GRAB_KINDS:
			return false
	return true


## Every point to turn the view to so the dot lands on `component_id` (as aim_point), steady ones
## first, then nearest first: a test turns to the next one when the camera's own ray misses (the eye
## still settling after a crouch, a part's edge).
static func aim_points(interaction: InteractionSystem, eye: Vector3, component_id: StringName, reach: float = InteractionSystem.POINT_RANGE_M) -> Array[Vector3]:
	var scored: Array[Vector4] = []
	for target: Vector3 in _samples(ComponentRegistry.world_aabb(component_id)):
		var hit: Dictionary = interaction.pick(eye, target - eye, reach)
		if hit.is_empty() or StringName(hit.get("component_id", &"")) != component_id or HandGrab.kind_of(hit) in GRAB_KINDS:
			continue
		var distance: float = eye.distance_to(hit["position"] as Vector3)
		var rank: float = distance + (0.0 if _steady(interaction, eye, target, component_id, reach) else 100.0)
		scored.append(Vector4(target.x, target.y, target.z, rank))
	scored.sort_custom(func(a: Vector4, b: Vector4) -> bool: return a.w < b.w)
	var result: Array[Vector3] = []
	for entry: Vector4 in scored:
		result.append(Vector3(entry.x, entry.y, entry.z))
	return result


## The nearest pick distance to `component_id` from `eye` (INF when the ray never lands on it).
static func pick_distance(interaction: InteractionSystem, eye: Vector3, component_id: StringName) -> float:
	var best: float = INF
	for target: Vector3 in _samples(ComponentRegistry.world_aabb(component_id)):
		var hit: Dictionary = interaction.pick(eye, target - eye)
		if hit.is_empty() or StringName(hit.get("component_id", &"")) != component_id or HandGrab.kind_of(hit) in GRAB_KINDS:
			continue
		best = minf(best, eye.distance_to(hit["position"] as Vector3))
	return best


static func _samples(box: AABB) -> Array[Vector3]:
	var points: Array[Vector3] = [box.get_center()]
	if box.size == Vector3.ZERO:
		return points
	for i: int in range(STEPS + 1):
		for j: int in range(STEPS + 1):
			for k: int in range(STEPS + 1):
				var f: Vector3 = Vector3(float(i), float(j), float(k)) / float(STEPS)
				# Just inside the bounds, so a ray aimed at a face point lands on the part.
				points.append(box.position + box.size * (f * 0.96 + Vector3.ONE * 0.02))
	return points
