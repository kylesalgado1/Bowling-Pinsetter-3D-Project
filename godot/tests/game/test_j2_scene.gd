extends GutTest
## J2 (GS-TS-47-902739-000 p.6-12: "JAM SWITCH TS2 (TOWER) - This switch is made when the table is
## prevented from raising to its home position") on the real main scene. The core decides every
## state; the scene shows it (PinsetterView) and the hands act on it (HandGrab):
## - the wedged object (item 1) cleared by hand with real input: refused before isolation, pulled
##   out after the rear stop switch, TS2 opens, the table stays where it stopped until the restart,
##   then rises home and the paused cycle finishes;
## - every wedged object the manual names is visible, pressed between the table and the
##   distributor, and within arm's reach from the ramp beside the table;
## - the other causes (items 2 to 4): the TS-2 lever on its switch for the mechanical ones, nothing
##   for the wiring; the documented repair opens TS2 and the restart verifies;
## - the targets of the inspect, adjust and replace steps can be picked by sight.
## TS2 is never reported by the scene (no switch_changed): its reading is the core's.

const MAIN: String = "res://scenes/bowling_center/main.tscn"
const MAX_S: float = 40.0
const TABLE: StringName = &"table.assembly"
const TS2: StringName = &"tower.switch_ts2"

var center: BowlingCenter = null
var recorded: int = 0
var ready_count: int = 0


func before_each() -> void:
	# The deliveries of the first test scatter differently after other tests (physics_world.gd).
	TestPhysicsWorld.renew(self)
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	recorded = 0
	ready_count = 0
	EventBus.delivery_recorded.connect(_on_delivery)
	EventBus.ready_to_bowl.connect(_on_ready)
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	TestPhysicsWorld.load_tables(center.lane)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()


func after_each() -> void:
	for action: StringName in [&"interact", &"crouch"]:
		Input.action_release(action)
	EventBus.delivery_recorded.disconnect(_on_delivery)
	EventBus.ready_to_bowl.disconnect(_on_ready)
	center = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func _on_delivery(_f: int, _b: int, _p: int, _foul: bool, _m: int, _g: bool) -> void:
	recorded += 1


func _on_ready() -> void:
	ready_count += 1


## J2 forced on a ball: the wedged pin holds the table short of home and the lever on TS2. The grab
## is refused before isolation, works after the rear stop switch; TS2 opens and the lever swings
## back at once, the table waits for the restart, then rises home and bowling resumes.
func test_j2_wedged_pin_cleared_by_hand() -> void:
	assert_eq(center.session.set_level(&"expert"), "")
	var lane: LaneController = center.lane.controller
	var view: PinsetterView = center.lane.view
	var deck: PinDeck = center.lane.deck
	var interaction: InteractionSystem = _interaction()
	var hud: MechanicHud = UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud
	assert_true(center.lane.bowler.throw_ball(0.76))
	assert_true(await wait_until(func() -> bool: return recorded == 1, MAX_S, "first delivery"), "the first delivery was scored")
	assert_true(await wait_until(func() -> bool: return ready_count >= 1 and center.lane.ball_return.on_rack, MAX_S, "cycle"), "the pinsetter cycle finished")
	assert_true(lane.force_fault("J2", "wedged_object", 0))
	assert_true(center.lane.bowler.throw_ball(0.6))
	assert_true(await wait_until(func() -> bool: return lane.machine_state() == &"stopped_fault", MAX_S, "stopped"), "J2 stopped the machine")
	assert_eq(lane.displayed_code(), "J2")
	# J2 lands with the table at home: the jam forms on the table's next rise (PinsetterView).
	assert_true(await wait_until(func() -> bool: return view.jam_phase == PinsetterView.JAM_HELD, 8.0, "jam formed"), "the table stopped on the object")
	assert_true(await wait_until(func() -> bool: return view.ts2_lever_angle_deg() > 2.99, 3.0, "lever on TS2"), "the lever swings onto TS2 once the table is stopped")

	# What the core holds, shown: the pin, the table short of home, the lever on TS2.
	var stuck: Node3D = view.stuck_object(TABLE)
	assert_not_null(stuck, "the wedged pin is shown")
	assert_eq(str(stuck.get_meta(StuckObject.META_KIND, "")), "pin")
	assert_eq(lane.physical_field(TABLE, &"obstruction"), "pin")
	_assert_wedged(view, stuck, "pin")
	# A strike on the first delivery can leave holder 7 empty. Measure
	# contact with the actual supporting surface in either case.
	var stop_depth := view.table_depth()
	var support := view.bounds_of(PinsetterView.J2_HOLDER)
	var loaded := deck.holder_pin(PinsetterView.J2_HOLDER_POSITION)
	if loaded != null:
		support = PinsetterView._mesh_bounds(loaded)
	var wedge := stuck.global_transform * StuckObject.local_bounds(stuck)
	assert_almost_eq(wedge.position.y, support.end.y, 0.002, "the pin rests against the carriage load")
	assert_almost_eq(view.ts2_lever_angle_deg(), 3.0, 0.05, "the TS-2 lever is on its switch")
	assert_eq(lane.sensor_reading(TS2), "closed", "the CPU reads TS2 made")
	assert_eq(lane.reported_switch(TS2), "", "the scene never reports TS2")

	# Beside the table, crouched: the pin is under the dot, in reach; not isolated, the core refuses.
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	await _crouch_at_table_side(_center_of(stuck))
	var hit: Dictionary = interaction.hovered_hit
	assert_eq(HandGrab.kind_of(hit), HandGrab.KIND_STUCK, "the wedged pin is under the dot (%s)" % hit.get("collider"))
	assert_lte(interaction.hit_distance(hit), InteractionSystem.HAND_REACH_M, "within arm's reach")
	assert_string_contains(hud.prompt_label.text, "stuck pin")
	await _press(&"interact")
	assert_false(interaction.last_result.allowed, "refused while the machine is not isolated")
	assert_eq(interaction.last_result.reason_id, &"not_isolated")
	assert_eq(interaction.last_result.interaction, &"clear_obstruction")
	assert_eq(interaction.last_result.component_id, TABLE)
	assert_false(_hand().is_holding())
	assert_eq(view.stuck_object(TABLE), stuck, "the pin stays wedged")
	assert_true(view.table_held, "the table stays held")
	assert_eq(lane.sensor_reading(TS2), "closed")

	# The rear mechanic's stop switch, then the grab pulls the pin out.
	await _stand_up()
	var switch_box: AABB = ComponentRegistry.world_aabb(OperatorControls.MECHANIC_STOP)
	await _stand_facing(switch_box.get_center(), 0.5)
	assert_eq(interaction.hovered_hit.get("component_id", &""), OperatorControls.MECHANIC_STOP)
	await _press(&"interact")
	assert_true(interaction.perform_by_player(InteractionSystem.OPERATE_CONTROL).allowed)
	assert_true(lane.is_isolated(), "isolated by the rear stop switch")
	await _crouch_at_table_side(_center_of(stuck))
	assert_eq(HandGrab.kind_of(interaction.hovered_hit), HandGrab.KIND_STUCK)
	await _press(&"interact")
	assert_true(interaction.last_result.allowed and interaction.last_result.validated, interaction.last_result.reason)
	assert_true(_hand().is_holding(), "the wedged pin is in the hand")
	assert_eq(_hand().held_kind, HandGrab.KIND_LOOSE)
	assert_false(_hand().held is Pin, "a loose object, not one of the 22")
	assert_eq(deck.pins.size(), 22)
	assert_null(view.stuck_object(TABLE), "nothing is wedged any more")
	assert_eq(lane.physical_field(TABLE, &"obstruction"), "none")
	assert_eq(lane.sensor_reading(TS2), "open", "TS2 opens with the object out")
	assert_true(await wait_until(func() -> bool: return view.ts2_lever_angle_deg() < 0.01, 3.0, "lever back"), "the spring swings the lever back")
	assert_false(view.table_held)
	assert_true(view.table_blocked(), "the table waits for the machine to run")
	await wait_seconds(1.0)
	assert_almost_eq(view.table_depth(), stop_depth, 0.0005, "stopped, the table stays where the pin stopped it")
	await _press(&"interact")
	assert_false(_hand().is_holding(), "put down")
	await _stand_up()

	# Restart: rear switch on, STOP/RUN to RUN. The core verifies; the table rises home first, then
	# the paused cycle finishes and the next ball scores.
	await _stand_facing(switch_box.get_center(), 0.5)
	await _press(&"interact")
	assert_true(interaction.perform_by_player(InteractionSystem.OPERATE_CONTROL).allowed)
	assert_true(center.controls.mechanic_stop_switch_on())
	await _operate_stop_run_then_set()
	assert_eq(lane.machine_state(), &"running")
	assert_eq(lane.verification_status(), &"passed")
	assert_eq(lane.displayed_code(), "")
	assert_true(await wait_until(func() -> bool: return not view.table_blocked(), 5.0, "table home"), "the table rose home")
	assert_almost_eq(view.table_depth(), 0.0, 0.0005, "the table is at home")
	assert_true(await wait_until(func() -> bool: return not center.lane.cycle.running and center.lane.ball_return.on_rack, MAX_S, "resume"), "the paused cycle finished")
	_player().global_position = _player().bowler_spot()
	await wait_physics_frames(10)
	assert_eq(_player().set_role(PlayerController.ROLE_BOWLER), "")
	assert_true(center.lane.cycle.is_ready())
	assert_true(center.lane.bowler.throw_ball(0.8))
	assert_true(await wait_until(func() -> bool: return recorded == 3, MAX_S, "third delivery"), "the next ball scores")
	assert_eq(lane.machine_state(), &"running", "no J2 again")


## Every object the manual names (the wedged_object variants), applied by the core on a fresh lane:
## visible, pressed between the table and the distributor (the table held short by what it does
## not fit), the lever on TS2, and under the dot within arm's reach from the ramp beside the table.
func test_every_wedged_object_is_shown_and_within_hand_reach() -> void:
	var lane: LaneController = center.lane.controller
	var view: PinsetterView = center.lane.view
	var interaction: InteractionSystem = _interaction()
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	var variants: Array = FaultEffects.variants("J2", "wedged_object")
	assert_eq(variants.size(), 3)
	for i: int in variants.size():
		var kind: String = str(((variants[i] as Array)[0] as Dictionary)["value"])
		lane.start_lane(300 + i, Config.MODE_FREE_BOWLING)
		await wait_physics_frames(5)
		assert_true(lane.inject_incident("J2", "wedged_object", i), kind)
		assert_eq(lane.machine_state(), &"stopped_fault", kind)
		assert_eq(lane.displayed_code(), "J2", kind)
		assert_true(await wait_until(func() -> bool: return view.jam_phase == PinsetterView.JAM_HELD, 8.0, "jam formed"), "%s: the table stopped on the object" % kind)
		assert_true(await wait_until(func() -> bool: return view.ts2_lever_angle_deg() > 2.99, 3.0, "lever on TS2"), "%s: the lever swings onto TS2 once the table is stopped" % kind)
		var stuck: Node3D = view.stuck_object(TABLE)
		assert_not_null(stuck, "%s: shown" % kind)
		if stuck == null:
			continue
		assert_eq(str(stuck.get_meta(StuckObject.META_KIND, "")), kind)
		_assert_wedged(view, stuck, kind)
		assert_almost_eq(view.ts2_lever_angle_deg(), 3.0, 0.05, "%s: the lever is on TS2" % kind)
		assert_eq(lane.sensor_reading(TS2), "closed", kind)
		await _crouch_at_table_side(_center_of(stuck))
		var hit: Dictionary = interaction.hovered_hit
		assert_eq(HandGrab.kind_of(hit), HandGrab.KIND_STUCK, "%s: under the dot (%s)" % [kind, hit.get("collider")])
		assert_lte(interaction.hit_distance(hit), InteractionSystem.HAND_REACH_M, "%s: within arm's reach" % kind)
		gut.p("wedged %s: %.2f m from the eye, table %.3f m short of home" % [kind, interaction.hit_distance(hit), view.table_short_m])
		_assert_rack_steel_covers(_center_of(stuck), kind)
		await _stand_up()


## The crosshair passes the open side frame of the rack, never the drawn steel itself. Aim at
## the object through each nearby triangle of the rack, from 0.3 m outside it.
func _assert_rack_steel_covers(at: Vector3, kind: String) -> void:
	var covered := 0
	for rack: MeshInstance3D in ComponentRegistry.meshes_of(&"table.rack"):
		var faces := rack.mesh.get_faces()
		for i: int in range(0, faces.size(), 3):
			var a := rack.to_global(faces[i])
			var b := rack.to_global(faces[i + 1])
			var c := rack.to_global(faces[i + 2])
			var steel := (a + b + c) / 3.0
			var out := at.direction_to(steel)
			var face := (b - a).cross(c - a)
			# Leave out the far side, triangles seen edge on and slivers on the rim of a bolt head.
			if steel.distance_to(at) > 0.3 or absf(face.normalized().dot(out)) < 0.1 or face.length() < 4e-6:
				continue
			var hit := _interaction().pick(steel + out * 0.3, -out)
			if hit.get("component_id") == &"table.rack":
				covered += 1
			if HandGrab.kind_of(hit) == HandGrab.KIND_STUCK:
				assert_lt((hit.position as Vector3).distance_to(steel + out * 0.3), 0.3, "%s: taken through the steel at %s" % [kind, steel])
	assert_gt(covered, 0, "%s: some of the steel is in the way" % kind)


## Items 2 and 3 swing the lever onto TS2 with the table at home; item 4 (a short) moves nothing.
## The documented step opens TS2, the lever swings back, and the restart verifies.
func test_other_j2_causes_show_and_repair() -> void:
	var lane: LaneController = center.lane.controller
	var view: PinsetterView = center.lane.view
	var interaction: InteractionSystem = _interaction()
	var cases: Array = [
		["table_height", 0, "table.height_adjustment", &"inspect", &"adjust"],
		["table_height", 1, "table.angle_adjustment.01", &"inspect", &"adjust"],
		["table_height", 2, "table.angle_adjustment.02", &"inspect", &"adjust"],
		["ts2_spring", 0, "tower.ts2_spring", &"inspect", &"adjust"],
		["wiring", 0, "wiring.switch_ts2", &"measure", &"replace"],
	]
	var covered: Array = []
	for case: Array in cases:
		covered.append([case[0], case[1]])
	for cause_id: String in FaultEffects.cause_ids("J2"):
		for variant: int in FaultEffects.variants("J2", cause_id).size():
			if cause_id != "wedged_object":
				assert_has(covered, [cause_id, variant], "J2 %s/%d is covered" % [cause_id, variant])
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	for n: int in cases.size():
		var case: Array = cases[n]
		var label: String = "%s/%d" % [case[0], case[1]]
		var target: StringName = StringName(str(case[2]))
		var mechanical: bool = case[0] != "wiring"
		lane.start_lane(400 + n, Config.MODE_FREE_BOWLING)
		await wait_physics_frames(5)
		assert_true(lane.inject_incident("J2", str(case[0]), int(case[1])), label)
		assert_eq(lane.displayed_code(), "J2", label)
		await wait_seconds(1.2)
		assert_eq(lane.sensor_reading(TS2), "closed", label)
		assert_eq(lane.reported_switch(TS2), "", "%s: never reported by the scene" % label)
		assert_null(view.stuck_object(TABLE), "%s: nothing wedged" % label)
		assert_false(view.table_held, label)
		assert_almost_eq(view.table_depth(), 0.0, 0.0005, "%s: the table is at home" % label)
		assert_almost_eq(view.ts2_lever_angle_deg(), 3.0 if mechanical else 0.0, 0.05, "%s: the lever" % label)
		# RESET is not a repair.
		center.controls.operate(OperatorControls.RESET)
		await wait_physics_frames(5)
		assert_eq(lane.sensor_reading(TS2), "closed", "%s: still made after RESET" % label)
		# Isolate, diagnose, repair (the steps of data/repair_procedures/J2.json).
		center.controls.operate(OperatorControls.MECHANIC_STOP)
		assert_true(lane.is_isolated(), label)
		if case[3] == &"measure":
			var bench: Vector3 = ServiceAisle.prop_aabb(&"tool_multimeter").get_center()
			interaction.activate(interaction.pick(bench + Vector3.UP * 0.5, Vector3.DOWN))
			assert_eq(interaction.current_tool, &"ohmmeter", "%s: the ohmmeter from the bench" % label)
		var seen: InteractionResult = _perform(interaction, target, case[3])
		assert_true(seen.allowed, "%s: %s" % [label, seen.reason])
		assert_eq(lane.confirmed_root_cause(), {"code": "J2", "cause_id": case[0]}, label)
		assert_true(interaction.set_tool(InteractionSystem.NO_TOOL))
		var fixed: InteractionResult = _perform(interaction, target, case[4])
		assert_true(fixed.allowed and fixed.validated, "%s: %s" % [label, fixed.reason])
		assert_eq(lane.sensor_reading(TS2), "open", "%s: TS2 opens" % label)
		assert_true(await wait_until(func() -> bool: return view.ts2_lever_angle_deg() < 0.01, 3.0, "lever"), "%s: the lever is back" % label)
		assert_false(view.table_blocked(), "%s: the table was never held" % label)
		await _restart()
		assert_eq(lane.machine_state(), &"running", label)
		assert_eq(lane.verification_status(), &"passed", label)
		assert_eq(lane.displayed_code(), "", label)


## The J2 parts' reach (every repair step target and diagnostic target, selected with E and acted
## on through perform_by_player from spots reached by input, failing for any target no spot
## reaches) is test_procedure_reach.gd, driven from the data for every supported code (J1, J2 and
## the codes added later).


# --- Helpers ------------------------------------------------------------------------------------

## The object rests on what is under it and lies across the slot of station 7, against the frame on
## both sides: the table is held exactly the object's overlap with the gap short of home.
func _assert_wedged(view: PinsetterView, stuck: Node3D, label: String) -> void:
	assert_true(view.table_held, "%s: the table is held" % label)
	assert_gt(view.table_short_m, 0.02, "%s: visibly short of home" % label)
	assert_almost_eq(view.table_depth(), view.table_short_m, 0.0005, "%s: the carriage is where the object stops it" % label)
	var box: AABB = stuck.global_transform * StuckObject.local_bounds(stuck)
	var slot: Vector3 = view.deck.transfers.opening(PinsetterView.J2_HOLDER_POSITION)
	assert_true(box.position.x < slot.x and box.end.x > slot.x and box.position.z < slot.z and box.end.z > slot.z, "%s: across the slot" % label)
	assert_eq(_frame_sides(stuck, slot, 0.003), [true, true], "%s: a little higher and the frame is in the way on both sides" % label)
	assert_eq(_frame_sides(stuck, slot, -0.003), [false, false], "%s: a little lower and it is free" % label)


## Would the frame of the distributor touch the object on the left and the right of the slot, if the
## object lay this much higher?
func _frame_sides(stuck: Node3D, slot: Vector3, higher: float) -> Array[bool]:
	var parts: Dictionary[Shape3D, Transform3D] = {}
	if str(stuck.get_meta(StuckObject.META_KIND)) == "pin":
		# The solid sections of a pin. One hull around it would fill in the neck.
		for section: Shape3D in center.lane.deck.pins[0]._contact_shapes:
			parts[section] = (stuck.get_child(0) as Node3D).global_transform
	else:
		for mesh: MeshInstance3D in stuck.find_children("*", "MeshInstance3D", true, false):
			parts[mesh.mesh.create_convex_shape()] = mesh.global_transform
	var sides: Array[bool] = [false, false]
	var space := center.get_world_3d().direct_space_state
	for shape: Shape3D in parts:
		var query := PhysicsShapeQueryParameters3D.new()
		query.shape = shape
		query.transform = parts[shape].translated(Vector3.UP * higher)
		query.collision_mask = 0xffffffff
		var others: Array[RID] = []
		for hit: Dictionary in space.intersect_shape(query, 1024):
			if ComponentRegistry.component_of(hit.collider as Node) != &"distributor.assembly":
				others.append(hit.rid)
		query.exclude = others
		for contact: Vector3 in space.collide_shape(query, 32):
			sides[int(contact.x > slot.x)] = true
	return sides


## The restart by the player: the rear stop switch on (E on it from the walkway, perform_by_player),
## then STOP/RUN to RUN from the aisle (_operate_stop_run_then_set).
func _restart() -> void:
	var interaction: InteractionSystem = _interaction()
	if not center.controls.mechanic_stop_switch_on():
		await _stand_up()
		var switch_box: AABB = ComponentRegistry.world_aabb(OperatorControls.MECHANIC_STOP)
		await _stand_facing(switch_box.get_center(), 0.5)
		await _press(&"interact")
		assert_eq(interaction.selected_id, OperatorControls.MECHANIC_STOP, "the rear stop switch selected with E")
		assert_true(interaction.perform_by_player(InteractionSystem.OPERATE_CONTROL).allowed)
	await _operate_stop_run_then_set()


func _perform(interaction: InteractionSystem, id: StringName, kind: StringName) -> InteractionResult:
	assert_true(interaction.select(id), "selected %s" % id)
	return interaction.perform(kind)


func _player() -> PlayerController:
	return center.services["player"] as PlayerController


func _interaction() -> InteractionSystem:
	return center.services["interaction"] as InteractionSystem


func _hand() -> HandGrab:
	return center.services["hand"] as HandGrab


func _center_of(stuck: Node3D) -> Vector3:
	return stuck.global_transform * StuckObject.center_of(stuck)


## Puts the mechanic (test start) `distance` behind `target` (the walkway's side), on the floor,
## the view on it.
func _stand_facing(target: Vector3, distance: float) -> void:
	var player: PlayerController = _player()
	var feet: Vector3 = Vector3(target.x, target.y + 0.5, target.z - distance)
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(feet, feet + Vector3.DOWN * 3.0, PhysicsLayers.WORLD | PhysicsLayers.TABLE)
	var floor_hit: Dictionary = center.get_world_3d().direct_space_state.intersect_ray(query)
	if not floor_hit.is_empty():
		feet.y = (floor_hit["position"] as Vector3).y
	player.global_position = feet + Vector3.UP * 0.02
	player.velocity = Vector3.ZERO
	await wait_physics_frames(10)
	await _look_at(target)


func _look_at(target: Vector3) -> void:
	var player: PlayerController = _player()
	var to: Vector3 = target - player.eye.global_position
	player.set_look(atan2(-to.x, -to.z), atan2(to.y, Vector2(to.x, to.z).length()))
	await wait_physics_frames(3)
	await wait_process_frames(2)


## The ramp's spot beside the table (ServiceAisle.table_side_spot), crouched with the crouch action.
func _crouch_at_table_side(target: Vector3) -> void:
	var player: PlayerController = _player()
	var aisle: ServiceAisle = get_tree().get_first_node_in_group(ServiceAisle.GROUP) as ServiceAisle
	player.global_position = aisle.table_side_spot() + Vector3.UP * 0.02
	player.velocity = Vector3.ZERO
	Input.action_press(&"crouch")
	await wait_physics_frames(60)
	assert_true(player.is_crouched(), "crouched beside the table")
	await _look_at(target)


func _stand_up() -> void:
	Input.action_release(&"crouch")
	await wait_physics_frames(30)


func _press(action: StringName) -> void:
	var event: InputEventAction = InputEventAction.new()
	event.action = action
	event.pressed = true
	Input.parse_input_event(event)
	await wait_process_frames(2)
	var up: InputEventAction = InputEventAction.new()
	up.action = action
	up.pressed = false
	Input.parse_input_event(up)
	await wait_process_frames(2)


## The player switches to RUN from the aisle, then presses SET. The front
## switch is put under the dot (the view turns), E selects it, and it is operated with
## perform_by_player (operator controls: pointing range). Positions are only set at the step's
## start, one aisle spot after another until the switch is under the dot.
func _operate_stop_run_then_set() -> void:
	var interaction: InteractionSystem = _interaction()
	var player: PlayerController = _player()
	var aisle: ServiceAisle = get_tree().get_first_node_in_group(ServiceAisle.GROUP) as ServiceAisle
	var x: float = (aisle.outer_x + aisle.inner_x) * 0.5
	var picked: bool = false
	var z: float = aisle.ramp_start_z + 1.0
	while z > aisle.ramp_end_z and not picked:
		player.global_position = Vector3(x, aisle.floor_height_at(z) + 0.02, z)
		player.velocity = Vector3.ZERO
		await wait_physics_frames(10)
		var aim: Vector3 = MechanicAim.aim_point(interaction, player.eye.global_position, OperatorControls.STOP_RUN)
		if aim != Vector3.INF:
			await _look_at(aim)
			await _press(&"interact")
			picked = interaction.selected_id == OperatorControls.STOP_RUN
		z -= 0.5
	assert_true(picked, "STOP/RUN put under the dot from the aisle and selected with E")
	if center.controls.stop_run_at_run():
		assert_true(interaction.perform_by_player(InteractionSystem.OPERATE_CONTROL).allowed)
	assert_true(interaction.perform_by_player(InteractionSystem.OPERATE_CONTROL).allowed)
	assert_ne(center.lane.controller.machine_state(), &"running")
	assert_true(center.lane.view.driver.paused)
	assert_eq(center.controls.operate(OperatorControls.SET_PINS), "")
