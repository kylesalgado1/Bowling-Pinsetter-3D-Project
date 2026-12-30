extends GutTest
## ExplodedView (SPEC section 12): refused while the machine runs; shows the assembly's members
## offset outward as visual copies; never moves a real part (transforms, colliders and the TS1
## reading stay the same); collapse restores everything exactly; closes when the machine moves.

const Bow := preload("res://scripts/bowling/split_bow.gd")

var lane: BowlingLane = null
var holder: Node3D = null
var services: Dictionary = {}


func before_each() -> void:
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	ComponentRegistry.clear()
	lane = BowlingLane.new()
	add_child_autofree(lane)
	await wait_physics_frames(3)
	holder = Node3D.new()
	add_child_autofree(holder)
	services = InteractionServices.install(holder, lane)
	await wait_physics_frames(2)


func after_each() -> void:
	lane = null
	holder = null
	services = {}
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _exploded() -> ExplodedView:
	return services["exploded"]


## Every Node3D of the pinsetter: global transform; every mesh: transparency.
func _snapshot() -> Dictionary:
	var transforms: Dictionary = {}
	var fades: Dictionary = {}
	for node: Node in lane.view.glb_root.find_children("*", "Node3D", true, false):
		var spatial: Node3D = node as Node3D
		transforms[spatial] = spatial.global_transform
		if spatial is MeshInstance3D:
			fades[spatial] = (spatial as MeshInstance3D).transparency
	return {"transforms": transforms, "fades": fades}


func _assert_same_transforms(before: Dictionary, label: String) -> void:
	var transforms: Dictionary = before["transforms"]
	var moved: PackedStringArray = PackedStringArray()
	for node: Variant in transforms:
		if not (node as Node3D).global_transform.is_equal_approx(transforms[node] as Transform3D):
			moved.append(String((node as Node3D).name))
	assert_eq(moved.size(), 0, "%s: no real part moved %s" % [label, moved])


func test_refused_while_the_machine_runs() -> void:
	var view: ExplodedView = _exploded()
	watch_signals(view)
	assert_eq(lane.controller.machine_state(), &"running")
	var reason: String = view.explode(&"table.assembly")
	assert_ne(reason, "")
	assert_string_contains(reason, "running")
	assert_false(view.is_active())
	assert_signal_emitted(view, "exploded_refused")


func test_explode_shows_offset_copies_and_restores_exactly() -> void:
	var view: ExplodedView = _exploded()
	assert_true(lane.controller.inject_incident("J1", "foreign_object", 0))
	# The snapshot includes the pair's shared pulley. J1 alone leaves
	# its partner supplying power (OSM 2-26).
	assert_true(lane.controller.pair.link.energized())
	lane.controller.machine_input(2, &"stop_run_changed", {"run": false})
	assert_false(lane.controller.pair.link.energized())
	# The jam pose takes its clip's hold time to settle (PinsetterView.JAM_HOLD_TIME).
	await wait_seconds(1.5)
	assert_true(await wait_until(func() -> bool: return lane.controller.pair.link.drum_rpm == 0.0, 3.5))
	# Ten pins wait on the distributor (docs/adr/0007) and press their ejector flaps to the
	# stop. There the springs never come fully to rest (split_bow.gd, step). The swing of about
	# 0.01 degrees is invisible, but it is a movement to this comparison. Lock the spindle
	# of every flap, so that only the view itself could still move a part.
	var bows: Array = lane.deck.transfers._stations._bows
	assert_eq(bows.size(), 10)
	for bow: Bow in bows:
		bow.feeler.freeze = true
	await wait_physics_frames(2)
	var before: Dictionary = _snapshot()
	await wait_physics_frames(10)
	_assert_same_transforms(before, "control: the stopped machine holds still")
	var ts1: String = lane.controller.reported_switch(&"table.switch_ts1")
	assert_eq(view.explode(&"table.assembly"), "")
	assert_true(view.is_active())
	assert_eq(view.assembly_id, &"table.assembly")
	assert_gt(view.member_ids.size(), 5)
	var center: Vector3 = ComponentRegistry.world_aabb(&"table.assembly").get_center()
	for member: String in view.member_ids:
		var real: Node3D = ComponentRegistry.node_of(StringName(member))
		var copy: Node3D = view.copy_of(StringName(member))
		assert_not_null(copy, member)
		var offset: Vector3 = view.offset_of(StringName(member))
		assert_gt(offset.length(), 0.1, "%s moves out" % member)
		assert_true(copy.global_position.is_equal_approx(real.global_position + offset), member)
		assert_eq(copy.find_children("*", "CollisionObject3D", true, false).size(), 0, "%s copy has no collider" % member)
		assert_false(copy.has_meta(ComponentRegistry.META_COMPONENT), "%s copy is not a component" % member)
		for mesh: Node in real.find_children("*", "MeshInstance3D", true, false):
			assert_gte((mesh as MeshInstance3D).transparency, ExplodedView.FADE - 0.001)
	# Outward from the assembly's centre (members whose centre is the assembly's get a fixed fan).
	var shaft_box: AABB = ComponentRegistry.world_aabb(&"table.swing_shaft")
	if view.member_ids.has("table.swing_shaft") and shaft_box.get_center().distance_to(center) > 0.05:
		assert_gt(view.offset_of(&"table.swing_shaft").dot(shaft_box.get_center() - center), 0.0)
	await wait_physics_frames(10)
	_assert_same_transforms(before, "while exploded")
	assert_eq(lane.controller.reported_switch(&"table.switch_ts1"), ts1, "the TS1 reading did not change")
	# A copy can be picked: the ray toward it selects its member.
	var member_id: StringName = StringName(view.member_ids[0])
	# A fitted part can have its imported animation pivot outside the mesh.
	# Aim at the rendered surface bounds even when the copy root is the mesh.
	var aim_copy: Node3D = view.copy_of(member_id)
	var meshes: Array[Node] = aim_copy.find_children("*", "MeshInstance3D", true, false)
	if aim_copy is MeshInstance3D:
		meshes.push_front(aim_copy)
	assert_false(meshes.is_empty())
	var target: Vector3 = aim_copy.global_position
	for node: Node in meshes:
		var mesh: MeshInstance3D = node as MeshInstance3D
		target = (mesh.global_transform * mesh.get_aabb()).get_center()
		break
	var origin: Vector3 = target + Vector3(0.0, 0.0, 30.0)
	var picked: Dictionary = view.pick(origin, target - origin, 40.0)
	assert_false(picked.is_empty(), "the ray hits a copy")
	# Collapse: copies gone, fading and transforms exactly as before.
	var copies: Array[Node3D] = []
	for member: String in view.member_ids:
		copies.append(view.copy_of(StringName(member)))
	view.collapse()
	assert_false(view.is_active())
	await wait_physics_frames(2)
	for copy: Node3D in copies:
		assert_false(is_instance_valid(copy), "copy freed")
	var fades: Dictionary = before["fades"]
	var changed: int = 0
	for mesh: Variant in fades:
		if not is_equal_approx((mesh as MeshInstance3D).transparency, float(fades[mesh])):
			changed += 1
	assert_eq(changed, 0, "every mesh's transparency restored")
	_assert_same_transforms(before, "after collapse")


func test_selection_explodes_its_assembly_and_closes_when_the_machine_moves() -> void:
	var view: ExplodedView = _exploded()
	var system: InteractionSystem = services["interaction"]
	EventBus.stop_run_changed.emit(false)
	assert_eq(lane.controller.machine_state(), &"stopped_by_operator")
	assert_eq(system.toggle_exploded_view(), "select an assembly first")
	assert_true(system.select(&"table.swing_shaft"))
	assert_eq(system.toggle_exploded_view(), "")
	assert_eq(view.assembly_id, &"table.assembly", "a part explodes its assembly")
	EventBus.stop_run_changed.emit(true)
	assert_eq(lane.controller.machine_state(), &"stopped_by_operator")
	var controls := OperatorControls.new()
	add_child_autofree(controls)
	assert_eq(controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(lane.controller.machine_state(), &"running")
	assert_false(view.is_active(), "the view closes when the machine runs")
