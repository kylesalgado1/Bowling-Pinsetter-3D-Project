extends RefCounted
## The catwalk overhang leaves too little room to stand. Keep the normal
## crawl shoulder span but lie flat to pull across the plank. Dimensions
## and reach are gameplay assumptions, with the blade measured in scene.

const REACH := 0.95
const HEIGHT := 0.24
const EYE := 0.17
const LANDING := PlayerController.CRAWL_RADIUS + 0.012
const LIFT_INSET := 0.16
const CLEARANCE := 0.014
const DURATION := 1.12
## Walking normally ignores loose items. A crossing needs clear handholds
## and a landing, including space for the full crawl profile to unfold.
const ITEMS := PhysicsLayers.BALL | PhysicsLayers.PINS | PhysicsLayers.LOOSE

var rig: PinsetterView
var pose: Transform3D
var _mesh: Mesh
var _section: PackedVector3Array


## The sweep mesh includes legs and gutter adapters. Use the same central
## plank cross section as the guard sensor, transformed by the live hinge.
func _plank(board: MeshInstance3D) -> AABB:
	if board.mesh != _mesh:
		_mesh = board.mesh
		_section = MachineCodeVisuals._plank_section(board)
	var bounds := AABB(board.to_global(_section[0]), Vector3.ZERO)
	for vertex: Vector3 in _section:
		bounds = bounds.expand(board.to_global(vertex))
	return bounds


static func _moving(view: PinsetterView) -> bool:
	# A released drop travels under gravity even with the drive paused.
	if view.code_visuals.sweep_held() or view.driver.is_active(NexgenCycle.SWEEP, MotionDriver.PARK_GUARD):
		return true
	if not view.driver.paused:
		for motion: Dictionary in view.driver.active_motions():
			if motion.component_id == NexgenCycle.SWEEP:
				return true
	return false


func stationary() -> bool:
	return is_instance_valid(rig) and not _moving(rig) and rig.sweep_contact.global_transform.is_equal_approx(pose)


func offer(player: PlayerController) -> Dictionary:
	var index := player.nearest_machine_number() - 1
	if player.lane == null or index < 0 or index >= player.lane.views.size():
		return {}
	var view := player.lane.views[index]
	var feet := player.global_position
	if view.sweep_contact == null or view.deck == null or absf(feet.y - view.deck.deck_y) > 0.05:
		return {}
	var origin := view.sweep_contact.global_position
	if absf(feet.z - origin.z) > REACH + 0.65 or absf(feet.x - origin.x) > 0.51:
		return {}
	var board := view._rig_node(MachineCodeVisuals.BOARD) as MeshInstance3D
	var bar := _plank(board)
	var side := signf(feet.z - bar.get_center().z)
	if player.global_basis.z.z * side < 0.60 or absf(feet.z - bar.get_center().z) > REACH:
		return {}
	if bar.position.y - view.deck.deck_y > PlayerController.CRAWL_HEIGHT:
		return {} # The raised guard can be crawled under.
	if _moving(view):
		return {"blocked": "Wait for the sweep to stop"}
	if absf(feet.x - bar.get_center().x) > 0.33:
		return {"blocked": "Move toward the center of the sweep"}
	if player._hands_busy():
		return {"blocked": "Free both hands to cross the sweep"}
	var near_z := bar.end.z if side > 0.0 else bar.position.z
	var far_z := bar.position.z if side > 0.0 else bar.end.z
	var landing := Vector3(feet.x, view.deck.deck_y, far_z - side * LANDING)
	var ray := PhysicsRayQueryParameters3D.create(landing + Vector3.UP * 0.06, landing + Vector3.DOWN * 0.06, player.collision_mask, player._walk_exclude)
	var hit := player.get_world_3d().direct_space_state.intersect_ray(ray)
	if hit.is_empty() or (hit.normal as Vector3).y < 0.99:
		return {"blocked": "No level landing beyond the sweep"}
	landing = hit.position
	if not player._clear_profile(PlayerController.Stance.Mode.NORMAL, landing, PlayerController.CRAWL_HEIGHT, -1, ITEMS):
		return {"blocked": "Clear the landing beyond the sweep"}
	var brace := Vector3(feet.x, feet.y, near_z + side * LIFT_INSET)
	var rise := bar.end.y + CLEARANCE
	var plant := Vector3(feet.x, landing.y + 0.005, far_z - side * LIFT_INSET)
	var path := PackedVector3Array([feet, brace, Vector3(feet.x, rise, brace.z),
		Vector3(feet.x, rise, plant.z), plant, landing + Vector3.UP * 0.005])
	if not player._access_clear(path, PlayerController.Stance.Mode.NORMAL, HEIGHT, ITEMS):
		return {"blocked": "Clear the space over the sweep"}
	return {"path": path, "view": view}
