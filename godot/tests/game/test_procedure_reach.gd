extends GutTest
## Every documented target of every supported error code (FaultEffects.supported_codes(): the
## repair steps of data/repair_procedures/<code>.json and the components of the code's diagnostic
## procedure in data/error_codes) can be selected with E, using F on the mounting
## for hardware behind the visible part, and acted on through
## InteractionSystem.perform_by_player from a spot the mechanic reaches by real input, at the
## approved arm's reach (InteractionSystem.HAND_REACH_M, 1.1 m from the eye).
##
## Nothing here names a target: they come from the data, so a code added later is
## covered automatically, and a documented target no spot reaches FAILS, with its best distance.
## The spots are routes the player walks, climbs, crouches and crawls along (move, jump, crouch and
## crawl input, mouse look); positions are set only at a route's start. The machine is stopped first
## with both stop switches. This test measures in-game reach. OM 47-902005-GBR p.29 describes
## separate requirements for real equipment in work areas 3 to 5.
## Every route into the machine also comes back
## out via the rear ladder, the service aisle or the opening under the masking unit. The
## routes follow the work areas of GS-X OM p.29: the floor behind the machine (Area 1), the ball
## accelerator platform reached from the ladder (Area 2, p.31), the distributor inside the machine
## (Area 5, p.34), and the standing platform at the electronics (Area 3, p.32). The aisle ladder,
## catwalk and crawl route under the mask are gameplay assumptions. The real masking unit lifts
## (OM p.36). The game has a fixed one.
## One route carries the ladder off its home place (RearLadder, HandGrab KIND_CARRY) and tries
## from the walkway's end it stood on, behind the ball accelerator's open rear end. In front of the
## machine the Nexgen box's front cover (NexgenCover) is taken off by hand first: with it on,
## nothing inside the box is under the dot.
## Deduplicate by target and interaction, keeping all source codes in the report.
## A target is done at the first spot where input selects it and perform_by_player
## reaches it. Skip subsequent observations once it has been exercised.
## Keep testing the optional power controls referenced by documented
## procedures (EJ, GS-X OM p.38 step 1) even when using STOP in the game.

const MAIN: String = "res://scenes/bowling_center/main.tscn"
const ACTIONS: Array[StringName] = [&"move_forward", &"move_back", &"move_left", &"move_right", &"jump", &"crouch", &"crawl", &"interact"]
const WALK_S: float = 8.0
## A crawl leg is slow (PlayerController.CRAWL_SPEED).
const CRAWL_WALK_S: float = 12.0

var center: BowlingCenter = null
## target key "<id>|<interaction>" -> {"id", "interaction", "aim_id", "presses", "done", "best", "where", "why"}
var targets: Dictionary = {}


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	targets = {}


func after_each() -> void:
	for action: StringName in ACTIONS:
		Input.action_release(action)
	_key(KEY_C, false)
	await wait_physics_frames(1)
	ComponentRegistry.clear()


var _code: String


func test_fittings_belong_to_the_visible_station_and_machine() -> void:
	var plate: StringName = ComponentRegistry.instance_id(&"table.pin_detector_plate.07", 4)
	assert_eq(ActionMenu.fittings_for(plate), [
		ComponentRegistry.instance_id(&"table.pinholder_solenoid.07", 4),
		ComponentRegistry.instance_id(&"table.pinholder_switch.07", 4)])
	assert_true(ActionMenu.fittings_for(&"table.assembly").is_empty())
	assert_true(ActionMenu.fittings_for(NexgenCover.ASSEMBLY).is_empty())
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	var aisle: ServiceAisle = CenterBuilding.find(get_tree()).aisle
	var x: float = aisle.inner_x - PlayerController.CAPSULE_RADIUS - 0.05
	await _start_at(Vector3(x, aisle.floor_top_y, -17.6), 0.0)
	var interaction := InteractionSystem.find(get_tree())
	var menu: ActionMenu = (UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud).action_menu
	var point: Vector3 = MechanicAim.aim_point(interaction, _player().eye.global_position, &"sweep.release", InteractionSystem.HAND_REACH_M)
	assert_true(point.is_finite())
	if not point.is_finite():
		return
	await _look_at(point)
	await _press(&"interact")
	assert_eq(interaction.selected_id, &"sweep.release")
	for level: StringName in [&"beginner", &"intermediate"]:
		assert_eq(center.session.set_level(level), "")
		await _press(&"action_menu")
		assert_true(menu.fittings.is_visible_in_tree(), String(level))
		menu.close()
	assert_eq(center.session.set_level(&"expert"), "")
	await _press(&"action_menu")
	assert_true(menu.visible)
	assert_false(menu.fittings.visible, "no access while running")
	menu.close()
	assert_eq(center.controls.operate(OperatorControls.MECHANIC_STOP), "")
	await _press(&"action_menu")
	assert_true(menu.fittings.is_visible_in_tree())
	assert_eq(menu.fittings.item_count, 3)
	if menu.fittings.item_count != 3:
		return
	assert_eq(menu.fittings.get_item_metadata(1), &"sweep.release_solenoid")
	assert_eq(menu.fittings.get_item_metadata(2), NexgenCycle.G)
	assert_eq(center.controls.operate(OperatorControls.MECHANIC_STOP), "")
	menu.fittings.item_selected.emit(1)
	assert_eq(interaction.selected_id, &"sweep.release", "rechecks live isolation before selection")
	assert_false(menu.visible)
	assert_eq(center.controls.operate(OperatorControls.MECHANIC_STOP), "")
	await _start_at(_player().bowler_spot(), 0.0)
	assert_eq(center.session.set_level(&"beginner"), "")
	await _press(&"action_menu")
	assert_true(menu.visible)
	assert_false(menu.fittings.visible, "selection retained from across the room grants no access")
	menu.close()


## A clear line to the mounting alone is insufficient when a pin is
## jammed. Reproduce each staged blockage and hit the pin's own collider.
func test_stuck_pin_comes_out_by_hand_at_stop_with_nexgen_powered(code: Variant = use_parameters([
		"P0", "75", "01", "02", "03", "04", "05", "06", "07", "08", "09", "10"])) -> void:
	var lane := center.lane.controller
	lane.clock_running = false
	assert_eq(center.session.start(Config.MODE_MECHANIC_TRAINING, &"expert", 180, code), "")
	lane.machine_input(1, &"ball_detected")
	if NexgenCycle.is_load(code):
		# Expire the load timer with the elevator still sending EC pulses.
		for i: int in 8:
			lane.pair.advance_time_ms(5000)
			for number: int in [1, 2]:
				lane.machine_input(number, &"elevator_pulsed")
	await wait_physics_frames(3)
	assert_eq(lane.displayed_code(), code)
	var step: Dictionary = lane.procedures(code)[0]["steps"][0]
	var target := StringName(step["target_component_id"])
	var stuck := center.lane.view.stuck_object(target)
	assert_not_null(stuck)
	if stuck == null:
		return
	var player := _player()
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	center.controls.set_stop_run(false)
	assert_true(lane.nexgen_powered())
	assert_eq(lane.partner_machine_state(),&"running")
	if NexgenCycle.is_load(code):
		var ladder := RearLadder.for_gap(get_tree(), 1)
		var walk := ComponentRegistry.world_aabb(&"lane.mechanic_walkway")
		await _start_at(ladder.foot_approach(), PI)
		var rail: Vector3 = await _onto_frame(ladder, walk)
		assert_true(await _walk_to(rail.x, rail.z))
		assert_true(await _walk_to(INSIDE_SPOTS[0].x, INSIDE_SPOTS[0].y))
		await wait_physics_frames(30)
	else:
		# P0 and 75 leave the guard across the lane. Approach from the side.
		var aisle := CenterBuilding.find(get_tree()).aisle
		await _start_at(Vector3(aisle.table_side_spot().x, aisle.floor_top_y, -17.7), 0.0)
	await _tap_c()
	await wait_physics_frames(40)
	await _crawl_toggle(true)
	await _look_at(stuck.global_transform * StuckObject.local_bounds(stuck).get_center())
	var interaction := InteractionSystem.find(get_tree())
	var hit := interaction.pick_from_camera()
	assert_eq(HandGrab.kind_of(hit), HandGrab.KIND_STUCK)
	assert_eq(hit.get("component_id"), target)
	assert_lte(interaction.hit_distance(hit), InteractionSystem.HAND_REACH_M)
	assert_eq(center.lane.view.stuck_object(target), stuck)
	assert_true(interaction.select(target))
	assert_true(interaction.perform_by_player(&"inspect").allowed)
	await _press(&"interact")
	assert_true(interaction.last_result.validated, interaction.last_result.reason)
	assert_eq(lane.physical_field(target, &"obstruction"), "none")
	assert_null(center.lane.view.stuck_object(target))
	assert_eq(HandGrab.find(get_tree()).held_kind, HandGrab.KIND_LOOSE)


func test_every_documented_target_is_reachable_by_input() -> void:
	for code: String in FaultEffects.supported_codes():
		_code = code
		_collect_targets(code)
		assert_true(targets.values().any(func(t: Dictionary) -> bool: return code in t.codes), "%s documents targets" % code)
	# Index the live menu links by target, without duplicating the mounting rules.
	for anchor: String in Config.core_data().components:
		for part: StringName in ActionMenu.fittings_for(anchor):
			for target: Dictionary in targets.values():
				if target.id == part:
					target.mounts.append(StringName(anchor))
	var controls: OperatorControls = center.controls
	controls.operate(OperatorControls.MECHANIC_STOP)
	controls.operate(OperatorControls.STOP_RUN)
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	await _route_walkway()
	await _route_aisle()
	await _route_pindeck()
	await _route_inside()
	await _route_accelerator()
	await _route_ladder_moved()
	await _route_electronics()
	var keys: Array = targets.keys()
	keys.sort()
	for key: Variant in keys:
		var target: Dictionary = targets[key]
		var code: String = ",".join(target.codes)
		if bool(target["done"]):
			gut.p("%s %s: %s from %s (pick %.3f m)" % [code, target["id"], target["interaction"], target["where"], float(target["best"])])
		assert_true(bool(target["done"]), "%s: %s (%s) is not reachable by input at arm's reach %.1f m: best pick distance %.3f m from %s, nearest bounds %.3f m from any spot; %s" % [code, target["id"], target["interaction"], InteractionSystem.HAND_REACH_M, float(target["best"]), target["where"], float(target["bounds"]), String(target["why"]) + String(target.get("note", ""))])


# --- Targets from the data ------------------------------------------------------------------------

func _collect_targets(code: String) -> void:
	var data: CoreData = Config.core_data()
	for procedure: Variant in data.procedures.get(code, []):
		for step: Variant in (procedure as Dictionary).get("steps", []):
			var entry: Dictionary = step
			_add_target(StringName(str(entry.get("target_component_id", ""))), StringName(str(entry.get("interaction_type", "inspect"))))
	var error: Dictionary = data.error_codes.get(code, {})
	for step: Variant in error.get("diagnostic_procedure", []):
		if not step is Dictionary:
			continue
		for id: Variant in (step as Dictionary).get("component_ids", []):
			var component: StringName = StringName(str(id))
			# A diagnostic step on an operator control is operating it (stop the pinsetter).
			_add_target(component, InteractionSystem.OPERATE_CONTROL if OperatorControls.is_operable(component) else &"inspect")
	if _needs_lockout(code):
		for control: StringName in SAFETY_FACE_CONTROLS:
			if ComponentRegistry.has_component(control):
				_add_target(control, &"inspect")


## The GS-X Safety Power Controller's face controls (bb_om_47_902005_gbr p.15-16: main power switch
## item 8, restart button item 2, emergency stop item 3, photosensor restart item 14), checked as
## "inspect" by hand to avoid cycling power in a test of reach.
const SAFETY_FACE_CONTROLS: Array[StringName] = [&"safety_controller.main_power_switch", &"safety_controller.restart_button", &"safety_controller.emergency_stop_button", &"safety_controller.photosensor_restart_button"]


func _needs_lockout(code: String) -> bool:
	for procedure: Variant in Config.core_data().procedures.get(code, []):
		if JSON.stringify((procedure as Dictionary).get("safety_prerequisites", [])).contains("main_power_locked_out"):
			return true
	return false


func _add_target(id: StringName, interaction: StringName) -> void:
	if id.is_empty():
		return
	var key: String = "%s|%s" % [id, interaction]
	if targets.has(key):
		if _code not in targets[key].codes:
			targets[key].codes.append(_code)
		return
	# An assembly with no geometry of its own is selected by E on one of its parts, then E again.
	var aim_ids: Array[StringName] = [id]
	var presses: int = 1
	if ComponentRegistry.meshes_of(id).is_empty():
		presses = 2
		aim_ids = []
		var keys: Array = Config.core_data().components.keys()
		keys.sort()
		for key_child: Variant in keys:
			var child: Dictionary = Config.core_data().components[key_child]
			if str(child.get("parent_id", "")) == String(id) and not ComponentRegistry.meshes_of(StringName(str(key_child))).is_empty():
				aim_ids.append(StringName(str(key_child)))
	targets[key] = {"id": id, "interaction": interaction, "aim_ids": aim_ids, "mounts": [], "presses": presses, "done": false, "best": INF, "bounds": INF, "where": "nowhere", "why": "never under the dot", "codes": [_code]}


# --- Routes (real input) --------------------------------------------------------------------------

## The rear walkway: walk along it and try from a few spots.
func _route_walkway() -> void:
	var walkway: AABB = ComponentRegistry.world_aabb(&"lane.mechanic_walkway")
	var z: float = walkway.get_center().z
	await _start_at(Vector3(walkway.get_center().x - 0.6, walkway.end.y, z), 0.0)
	for x: float in [-0.6, -0.2, 0.2, 0.6]:
		await _walk_to(x, z + 0.25)
		await _check("walkway x %.1f" % x)


## The service aisle: down the ramp beside the machine, standing and crouched, to the table side.
func _route_aisle() -> void:
	var aisle: ServiceAisle = get_tree().get_first_node_in_group(ServiceAisle.GROUP) as ServiceAisle
	var x: float = aisle.inner_x - PlayerController.CAPSULE_RADIUS - 0.05
	var side: Vector3 = aisle.table_side_spot()
	# Pass the end of the catwalk before moving up against the machine.
	var aisle_x: float = (aisle.outer_x + aisle.inner_x) * 0.5
	await _start_at(Vector3(aisle_x, aisle.floor_top_y, aisle.catwalk.FRONT_Z + 0.5), 0.0)
	assert_true(await _walk_to(aisle_x, -17.7), "the ladder leaves a clear path to the ramp")
	await _walk_to(x, -17.6)
	await _check("aisle beside the distributor")
	await _walk_to(side.x, side.z)
	await _check("table side, standing")
	_key(KEY_C, true)
	await wait_physics_frames(40)
	await _check("table side, crouched")
	for z: float in [-17.6, -17.83, -18.2, -19.35]:
		await _walk_to(side.x, z)
		await _check("aisle crouched z %.2f" % z)
	# Beside the shark: pressed against the guard panel (the capsule's own inner limit, not the
	# table-side spot's x).
	for z: float in [-19.57, -19.77]:
		await _walk_to(side.x, z)
		await _walk_to(aisle.inner_x - PlayerController.CAPSULE_RADIUS + 0.02, z, 2.0)
		await _check("aisle crouched against the guard panel z %.2f (x %.3f)" % [z, _player().global_position.x])
	_key(KEY_C, false)
	await wait_physics_frames(40)


## Into the stopped machine: walkway, rear ladder, platform, jump onto the frame rail, walk in and
## drop onto the distributor, crouch, and try from spots inside.
func _route_inside() -> void:
	var player: PlayerController = _player()
	var ladder: RearLadder = get_tree().get_first_node_in_group(RearLadder.GROUP) as RearLadder
	var walkway: AABB = ComponentRegistry.world_aabb(&"lane.mechanic_walkway")
	var frame: AABB = ComponentRegistry.world_aabb(&"pinsetter.assembly")
	await _start_at(Vector3(walkway.get_center().x - 0.6, walkway.end.y, walkway.get_center().z), 0.0)
	var rail: Vector3 = await _onto_frame(ladder, walkway)
	await _check("frame rail")
	# The sideways stance lands on the rear crossbar. Reach its corner before
	# turning along the rail, otherwise the diagonal drops onto the distributor.
	assert_true(await _walk_to(rail.x, rail.z), "reach the corner of the frame")
	assert_true(await _walk_to(rail.x, frame.end.z - 0.35), "follow the frame to the front")
	await _check("frame rail, front")
	assert_true(await _walk_to(rail.x, rail.z), "return along the frame")
	for spot: Vector2 in INSIDE_SPOTS:
		await _walk_to(spot.x, spot.y)
		await wait_physics_frames(30)
		await _tap_c()
		await wait_physics_frames(40)
		await _check("inside the machine at (%.2f, %.2f, %.2f), crouched" % [player.global_position.x, player.global_position.y, player.global_position.z])
		# Lying on the distributor (Work Area 5, OM p.34), then up again.
		await _crawl_toggle(true)
		await _check("inside the machine at (%.2f, %.2f, %.2f), lying on the distributor" % [player.global_position.x, player.global_position.y, player.global_position.z])
		await _crawl_toggle(false)
		await wait_physics_frames(10)
	await _climb_out(rail, ladder, walkway)


func _onto_frame(ladder: RearLadder, walkway: AABB) -> Vector3:
	await _up_the_ladder(ladder, walkway)
	var frame := ComponentRegistry.world_aabb(&"pinsetter.assembly")
	# Aim just past the corner so the capsule clears the rear upright.
	_player().set_look(PI / 2.0 + 0.4, 0.0)
	await wait_physics_frames(2)
	await _tap(&"jump")
	await wait_physics_frames(120)
	assert_gt(_player().global_position.y, frame.end.y - 0.05, "up on the frame rail")
	return Vector3(frame.end.x - 0.04, frame.end.y, frame.position.z + 0.25)


## Walk around the rear stop switch to the ladder and climb onto the level service floor.
func _up_the_ladder(ladder: RearLadder, walkway: AABB) -> void:
	var player: PlayerController = _player()
	var foot: Vector3 = ladder.foot_approach()
	await _walk_to(foot.x, walkway.get_center().z)
	await _walk_to(foot.x, foot.z)
	player.set_look(PI, 0.0)
	await wait_physics_frames(3)
	await _tap(&"jump")
	assert_true(player.is_climbing())
	await wait_physics_frames(220)
	assert_almost_eq(player.global_position.y, ladder.platform_top_y(), 0.025, "on the maintenance platform")
	await _tap(Config.TOGGLE_SIDEWAYS)
	assert_true(player.is_sideways())


func _down_the_ladder(ladder: RearLadder, walkway: AABB) -> void:
	var player: PlayerController = _player()
	var top: Vector3 = ladder.top_center()
	await _walk_to(top.x, top.z)
	player.set_look(0.0, 0.0)
	await wait_physics_frames(3)
	await _tap(&"jump")
	assert_true(player.is_climbing())
	await wait_physics_frames(220)
	assert_almost_eq(player.global_position.y, walkway.end.y, 0.05, "back on the walkway")


func _climb_out(rail: Vector3, ladder: RearLadder, walkway: AABB) -> void:
	var player: PlayerController = _player()
	var frame: AABB = ComponentRegistry.world_aabb(&"pinsetter.assembly")
	await wait_physics_frames(40)
	await _walk_to(rail.x - 0.45, player.global_position.z)
	# Face the rail (+x) and jump: the climb takes the player onto its top.
	player.set_look(-PI / 2.0, 0.0)
	await wait_physics_frames(2)
	await _tap(&"jump")
	await wait_physics_frames(150)
	assert_gt(player.global_position.y, frame.end.y - 0.05, "climbed back onto the frame rail from inside (%s)" % player.global_position)
	await _walk_to(rail.x, rail.z)
	# The frame is higher than the short landing behind the accelerator. Crouch to
	# slow the approach and release forward a step early so momentum carries us
	# onto the landing instead of over the ladder into the rear aisle.
	_key(KEY_C, true)
	await wait_physics_frames(40)
	var edge: Vector3 = rail.lerp(ladder.top_center(), 0.8)
	assert_true(await _walk_to(edge.x, edge.z), "reached the rear corner of the rail")
	await wait_physics_frames(60)
	assert_almost_eq(player.global_position.y, ladder.platform_top_y(), 0.025, "landed on the passage")
	_key(KEY_C, false)
	await wait_physics_frames(40)
	await _down_the_ladder(ladder, walkway)


## The ladder carried off its home place (real input: E on it, turn, E to set it down on the
## mechanic floor behind the walkway), then the walkway's end where it stood, behind the ball
## accelerator's open rear end, standing and crouched.
func _route_ladder_moved() -> void:
	var player: PlayerController = _player()
	var ladder: RearLadder = get_tree().get_first_node_in_group(RearLadder.GROUP) as RearLadder
	var interaction: InteractionSystem = center.services["interaction"] as InteractionSystem
	var hand: HandGrab = center.services["hand"] as HandGrab
	var walkway: AABB = ComponentRegistry.world_aabb(&"lane.mechanic_walkway")
	var foot: Vector3 = ladder.foot_approach()
	await _start_at(Vector3(foot.x - 0.6, walkway.end.y, walkway.get_center().z), PI)
	await _walk_to(foot.x, foot.z)
	await _look_at(ladder.placement_grip())
	interaction.select(&"")
	await _press(&"interact")
	assert_eq(hand.held_kind, HandGrab.KIND_CARRY, "the ladder picked up (%s / %s)" % [hand.last_refusal, interaction.last_blocked_reason])
	await _walk_to(-0.6, walkway.get_center().z - 0.1)
	player.set_look(0.0, 0.0)
	await wait_physics_frames(5)
	await _press(&"interact")
	assert_false(hand.is_holding(), "the ladder set down (%s)" % hand.last_refusal)
	# Standing at the channel mouth, leave room for the capsule under the platform lip.
	var behind: float = ladder.front_z - PlayerController.CAPSULE_RADIUS - 0.01
	for x: float in [0.95, 0.75, 1.15]:
		await _walk_to(x, behind)
		await _check("walkway's end x %.2f (ladder moved)" % x)
		await _tap_c()
		await wait_physics_frames(40)
		await _check("walkway's end x %.2f crouched (ladder moved)" % x)
		await _crawl_toggle(true)
		await _check("behind the accelerator at floor level x %.2f" % x)
		await _crawl_toggle(false)
		await wait_physics_frames(30)


## Look into the accelerator from the service passage above it. After taking
## the ladder away (_route_ladder_moved), also try from floor level at its mouth.
func _route_accelerator() -> void:
	var player: PlayerController = _player()
	var ladder: RearLadder = RearLadder.for_gap(get_tree(), 1)
	var walkway: AABB = ComponentRegistry.world_aabb(&"lane.mechanic_walkway")
	await _start_at(Vector3(walkway.get_center().x - 0.6, walkway.end.y, walkway.get_center().z), 0.0)
	await _up_the_ladder(ladder, walkway)
	# Follow the channel to the front of the platform, where the cable rises to the box.
	var front: float = ServiceAisle.Catwalk.REAR_Z - 0.12
	for z: float in [-19.4, -19.1, -18.95, -18.77, -18.53, -18.35, -18.13, front]:
		assert_true(await _walk_to(ladder.center_x(), z))
		await _check("standing over accelerator at %s" % player.global_position)
		await _tap_c()
		await wait_physics_frames(40)
		await _check("over the accelerator at %s" % player.global_position)
		await _crawl_toggle(true)
		await _check("lying on the service floor at %s" % player.global_position)
		await _crawl_toggle(false)
		await wait_physics_frames(30)
	await _down_the_ladder(ladder, walkway)


## Area 4. Crawl under the mask to inspect the pin holders and the
## detector plates from below, then back out by the same route.
func _route_pindeck() -> void:
	var mask: AABB = ComponentRegistry.world_aabb(&"lane.masking_unit")
	for x: float in [0.0, -0.42, 0.42]:
		await _start_at(Vector3(x, 0.0, mask.end.z + 0.45), 0.0)
		await _tap_c()
		await wait_physics_frames(35)
		await _crawl_toggle(true)
		for z: float in [-17.50, -17.95, -18.30, -18.50, -18.65, -18.825, -19.0, -19.17]:
			var arrived: bool = await _walk_to(x, z, 4.0)
			await _check("under the table at %s" % _player().global_position)
			if not arrived:
				break
		assert_true(await _walk_to(x, mask.end.z + 0.45, CRAWL_WALK_S), "crawl out")
		await _crawl_toggle(false)
		await wait_physics_frames(35)


## The mask stops a standing or crouched mechanic. The lane still has room for the mechanic
## to crawl under both the mask and the lowered deck and return the same way.
func test_crawl_under_mask_and_catwalk_and_return_to_lane() -> void:
	var player: PlayerController = _player()
	center.controls.operate(OperatorControls.MECHANIC_STOP)
	center.controls.operate(OperatorControls.STOP_RUN)
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	var beam: SafetyBeamSensor = SafetyBeamSensor.find(get_tree())
	var masking: AABB = ComponentRegistry.world_aabb(&"lane.masking_unit")
	var box: AABB = NexgenCover.find(get_tree()).mount_aabb()
	var x: float = box.get_center().x + 0.05
	var deck: ServiceAisle.Catwalk = CenterBuilding.find(get_tree()).aisle.catwalk
	var reports: int = beam.reports
	await _start_at(player.bowler_spot(), 0.0)
	await _walk_to(x, masking.end.z + 0.1, 12.0)
	assert_gt(player.global_position.z, masking.end.z, "a standing body stops at the masking unit (%s)" % player.global_position)
	await _tap_c()
	await wait_physics_frames(40)
	await _walk_to(x, masking.end.z - 0.2, 2.0)
	assert_gt(player.global_position.z, masking.end.z, "a crouched body stops at the masking unit too (%s)" % player.global_position)
	await _crawl_toggle(true)
	assert_true(await _walk_to(x, deck.ladder_z, CRAWL_WALK_S), "reach the underside of the catwalk")
	assert_lt(player.global_position.z, masking.position.z - 0.3, "crawled under the masking unit (%s)" % player.global_position)
	assert_lt(player.global_position.z, ServiceAisle.Catwalk.FRONT_Z, "under the tread")
	await _tap_c()
	assert_true(player.is_prone(), "cannot get up through the catwalk")
	await _walk_to(x, masking.end.z + 0.35, CRAWL_WALK_S)
	await _crawl_toggle(false)
	await wait_physics_frames(40)
	assert_false(player.is_crouched(), "standing on the lane again (%s)" % player.global_position)
	gut.p("front route: the safety photo sensor's reading changed %d times (beam %.3f m above the lane, crawling body %.2f m high)" % [beam.reports - reports, beam.sender.y, PlayerController.CRAWL_HEIGHT])


## Climb from the service aisle to the standing platform at the electronics (OM p.32, Area 3).
## Lay the front cover next to the box, reach the components, reinstall it and return to the aisle.
func _route_electronics() -> void:
	var player: PlayerController = _player()
	var hand: HandGrab = center.services["hand"] as HandGrab
	var interaction: InteractionSystem = center.services["interaction"] as InteractionSystem
	var cover: NexgenCover = NexgenCover.find(get_tree())
	var aisle: ServiceAisle = CenterBuilding.find(get_tree()).aisle
	var deck: ServiceAisle.Catwalk = aisle.catwalk
	var foot_x: float = deck.ladder_x - 0.46
	var box: AABB = cover.mount_aabb()
	var x: float = box.get_center().x + 0.05
	var front_z: float = deck.ladder_z
	await _start_at(Vector3(foot_x, aisle.floor_top_y, deck.ladder_z), -PI / 2.0)
	await _tap(&"jump")
	assert_true(player.is_climbing(), "climb from the service aisle")
	await wait_physics_frames(120)
	assert_almost_eq(player.global_position.y, deck.DECK_Y, 0.025, "on the catwalk")
	await _tap(Config.TOGGLE_SIDEWAYS)
	assert_true(player.is_sideways())
	for side_x: float in [-0.62, -0.35, -0.05]:
		assert_true(await _walk_to(side_x, front_z))
		_key(KEY_C, true)
		await wait_physics_frames(40)
		await _check("on catwalk at %s" % player.global_position)
		_key(KEY_C, false)
		await wait_physics_frames(40)
		await _check("standing on catwalk at %s" % player.global_position)
	assert_true(await _walk_to(x, front_z), "walk along the catwalk to the Nexgen box")
	_key(KEY_C, true)
	await wait_physics_frames(40)
	# With the cover on: no target inside the box (behind the cover, below its top edge) is under the dot.
	var inside: AABB = ComponentRegistry.world_aabb(NexgenCover.ASSEMBLY)
	inside = AABB(Vector3(box.position.x, box.position.y, inside.position.z), Vector3(box.size.x, box.size.y - 0.01, box.position.z - inside.position.z))
	for key: Variant in targets:
		var target: Dictionary = targets[key]
		if bool(target["done"]) or not inside.encloses(ComponentRegistry.world_aabb(target["id"] as StringName)):
			continue
		for aim_id: StringName in target["aim_ids"]:
			assert_eq(MechanicAim.pick_distance(interaction, player.eye.global_position, aim_id), INF, "%s is behind the Nexgen box's front cover: not under the dot while it is on" % aim_id)
	await _look_at(box.get_center())
	assert_eq(HandGrab.kind_of(interaction.pick_from_camera()), HandGrab.KIND_CARRY, "the dot is on the Nexgen front cover")
	await _press(&"interact")
	assert_eq(hand.held_kind, HandGrab.KIND_CARRY, "the cover taken off by hand (%s)" % hand.last_refusal)
	player.set_look(PI / 2.0, -0.6)
	await wait_physics_frames(5)
	await _press(&"interact")
	assert_false(hand.is_holding(), "the cover laid on the catwalk (%s)" % hand.last_refusal)
	assert_eq(cover.place, NexgenCover.Place.LOOSE, "the cover is off the box")
	await _check("in front of the machine, crouched (Nexgen cover off)")
	_key(KEY_C, false)
	await wait_physics_frames(40)
	await _check("in front of the machine, standing (Nexgen cover off)")
	# The cover back on: step up to where it lies, crouch (it is on the floor, beyond a standing
	# arm's reach), E on it; back in front of the box, E aimed at the box.
	var lying: Vector3 = cover.cover.global_transform * cover.cover.get_aabb().get_center()
	var toward: Vector2 = Vector2(lying.x - player.global_position.x, lying.z - player.global_position.z)
	var short: Vector2 = Vector2(lying.x, lying.z) - toward.normalized() * 0.4
	await _walk_to(short.x, short.y, 3.0)
	_key(KEY_C, true)
	await wait_physics_frames(40)
	await _look_at(lying)
	await _press(&"interact")
	assert_eq(hand.held_kind, HandGrab.KIND_CARRY, "the cover picked up again (%s / %s)" % [hand.last_refusal, interaction.last_blocked_reason])
	await _walk_to(x, front_z, 3.0)
	await _look_at(box.get_center())
	await _press(&"interact")
	assert_true(cover.is_mounted(), "the cover back on the box (%s / %s)" % [hand.last_refusal, interaction.last_blocked_reason])
	_key(KEY_C, false)
	await wait_physics_frames(40)
	assert_true(await _walk_to(foot_x, deck.ladder_z), "step back down into the aisle")
	await wait_physics_frames(40)
	assert_almost_eq(player.global_position.y, aisle.floor_top_y, 0.025, "back on the aisle floor")


## Spots inside the machine (x, z) the route walks to, in order (gameplay_assumption: measured on
## the scene's geometry, pockets on the distributor beside the table's adjustments and the TS-2
## lever).
const INSIDE_SPOTS: Array[Vector2] = [
	Vector2(0.15, -19.15), Vector2(0.25, -19.3), Vector2(0.0, -19.6)]


# --- Trying the targets from where the player is --------------------------------------------------

func _check(where: String) -> void:
	var interaction: InteractionSystem = center.services["interaction"] as InteractionSystem
	var player: PlayerController = _player()
	var keys: Array = targets.keys()
	keys.sort()
	for key: Variant in keys:
		var target: Dictionary = targets[key]
		var eye: Vector3 = player.eye.global_position
		if bool(target["done"]):
			continue
		var id: StringName = target["id"]
		var sight: bool = OperatorControls.is_remote_operable(id) or InteractionSystem.is_display(id)
		var box: AABB = ComponentRegistry.world_aabb(id)
		var lower_bound: float = eye.distance_to(eye.clamp(box.position, box.end))
		target["bounds"] = minf(float(target["bounds"]), lower_bound)
		if not sight and lower_bound > InteractionSystem.HAND_REACH_M:
			continue
		var aim_id: StringName = &""
		var distance: float = INF
		for candidate_id: StringName in target["aim_ids"]:
			var candidate_distance: float = MechanicAim.pick_distance(interaction, eye, candidate_id)
			if candidate_distance < distance:
				aim_id = candidate_id
				distance = candidate_distance
		var via_mount: bool = false
		if distance > InteractionSystem.HAND_REACH_M:
			for mount: StringName in target.mounts:
				var d: float = MechanicAim.pick_distance(interaction, eye, mount)
				if d <= InteractionSystem.HAND_REACH_M:
					distance = d
					aim_id = mount
					via_mount = true
					break
		if aim_id.is_empty():
			continue
		if distance < float(target["best"]):
			target["best"] = distance
			target["where"] = where
		if not sight and distance > InteractionSystem.HAND_REACH_M:
			target["why"] = "in view, beyond arm's reach from every spot reached"
			continue
		# Turn the view until the camera's own ray is on the part (as a player nudges the mouse).
		for point: Vector3 in MechanicAim.aim_points(interaction, eye, aim_id):
			await _look_at(point)
			if interaction.pick_from_camera().get("component_id", &"") == aim_id:
				break
		interaction.select(&"")
		for i: int in int(target["presses"]):
			await _press(&"interact")
		if via_mount and interaction.selected_id == aim_id:
			await _press(&"action_menu")
			var menu: ActionMenu = (UiRoot.find(get_tree()).panel("mechanic_hud") as MechanicHud).action_menu
			if menu.fittings.is_visible_in_tree():
				for index: int in menu.fittings.item_count:
					if menu.fittings.get_item_metadata(index) == id:
						menu.fittings.select(index)
						menu.fittings.item_selected.emit(index)
						break
			menu.close()
		if interaction.selected_id != id:
			target["why"] = "E selected '%s' at %s" % [interaction.selected_id, where]
			continue
		var kind: StringName = target["interaction"]
		var result: InteractionResult = interaction.perform_by_player(kind)
		if result.reason_id == InteractionSystem.OUT_OF_REACH:
			target["why"] = result.reason
			continue
		if kind == InteractionSystem.OPERATE_CONTROL:
			# Put the stop back as it was (the machine stays stopped by the other switch).
			interaction.perform_by_player(kind)
		target["done"] = true
		target["where"] = where + (" via " + String(aim_id) if via_mount else "")
		target["best"] = distance


# --- Input helpers --------------------------------------------------------------------------------

func _player() -> PlayerController:
	return center.services["player"] as PlayerController


func _start_at(feet: Vector3, yaw: float) -> void:
	var player: PlayerController = _player()
	player.global_position = feet + Vector3.UP * 0.05
	player.velocity = Vector3.ZERO
	player.set_look(yaw, 0.0)
	await wait_physics_frames(30)


## Walks toward (x, z) by turning to it (mouse look) and holding move_forward (at most `limit_s`).
func _walk_to(x: float, z: float, limit_s: float = WALK_S) -> bool:
	var player: PlayerController = _player()
	Input.action_press(&"move_forward")
	for i: int in int(limit_s * 120.0):
		var offset: Vector2 = Vector2(x - player.global_position.x, z - player.global_position.z)
		if offset.length() < 0.06:
			Input.action_release(&"move_forward")
			await wait_physics_frames(20)
			return true
		player.set_look(atan2(-offset.x, -offset.y), player.pitch)
		await wait_physics_frames(1)
	Input.action_release(&"move_forward")
	gut.p("did not arrive at (%.2f, %.2f): at %s" % [x, z, player.global_position])
	return false


func _look_at(target: Vector3) -> void:
	var player: PlayerController = _player()
	var to: Vector3 = target - player.eye.global_position
	player.set_look(atan2(-to.x, -to.z), atan2(to.y, Vector2(to.x, to.z).length()))
	await wait_physics_frames(3)


func _tap(action: StringName) -> void:
	Input.action_press(action)
	await wait_physics_frames(2)
	Input.action_release(action)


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


func _tap_c() -> void:
	_key(KEY_C, true)
	await wait_physics_frames(2)
	_key(KEY_C, false)
	await wait_physics_frames(2)


## The second C enters crawl and the third gets back up if there's room.
func _crawl_toggle(prone: bool) -> void:
	await _tap_c()
	await wait_physics_frames(40)
	assert_eq(_player().is_prone(), prone, "%s (%s) at %s" % ["lying down to crawl" if prone else "up from the crawl", _player().crawl_refusal, _player().global_position])


func _key(code: Key, pressed: bool) -> void:
	var event: InputEventKey = InputEventKey.new()
	event.physical_keycode = code
	event.keycode = code
	event.pressed = pressed
	Input.parse_input_event(event)
