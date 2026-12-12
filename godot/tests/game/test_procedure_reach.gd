extends GutTest
## Every documented target of every supported error code (FaultEffects.supported_codes(): the
## repair steps of data/repair_procedures/<code>.json and the components of the code's diagnostic
## procedure in data/error_codes) can be put under the dot, selected with E and acted on through
## InteractionSystem.perform_by_player from a spot the mechanic reaches by real input, at the
## approved arm's reach (InteractionSystem.HAND_REACH_M, 1.1 m from the eye).
##
## Nothing here names a target: they come from the data, so a code added later (EL, EJ, BA) is
## covered automatically, and a documented target no spot reaches FAILS, with its best distance.
## The spots are routes the player walks, climbs, crouches and crawls along (move, jump, crouch and
## crawl input, mouse look); positions are set only at a route's start. The machine is stopped first
## with both stop switches (GS-TS-47-902739-000 p.6-3). This test measures reach only: OM
## 47-902005-GBR p.29 also requires the main power locked off before work areas 3 to 5, which is the
## core's safety rule (SafetyState), not checked here. Every route into the machine also comes back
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
## A target is done at the first spot where E selects it and the core is asked (perform_by_player
## not refused for reach); "nearest" is the smallest pick distance seen from any spot, so the margin
## to HAND_REACH_M shows even when the first success was a close one.
## Codes whose repair needs the main power locked out (EJ, GS-X OM p.38 step 1) also check the
## GS-X Safety Power Controller's face controls (SAFETY_FACE_CONTROLS): they are not in the data's
## targets, but the mechanic must reach them to lock out and restart.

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
	_key(KEY_Z, false)
	await wait_physics_frames(1)
	ComponentRegistry.clear()


static func _codes() -> Array:
	var codes: Array = []
	for code: String in FaultEffects.supported_codes():
		codes.append(code)
	return codes


func test_every_documented_target_is_reachable_by_input(code: Variant = use_parameters(_codes())) -> void:
	_collect_targets(str(code))
	assert_gt(targets.size(), 0, "%s documents targets" % code)
	var controls: OperatorControls = center.controls
	controls.operate(OperatorControls.MECHANIC_STOP)
	controls.operate(OperatorControls.STOP_RUN)
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	await _route_walkway()
	await _route_aisle()
	await _route_inside()
	await _route_accelerator()
	await _route_ladder_moved()
	await _route_electronics()
	var keys: Array = targets.keys()
	keys.sort()
	for key: Variant in keys:
		var target: Dictionary = targets[key]
		if bool(target["done"]):
			gut.p("%s %s: %s from %s (pick %.3f m; nearest %.3f m from %s)" % [code, target["id"], target["interaction"], target["where"], float(target["best"]), float(target["nearest"]), target["nearest_where"]])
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
## "inspect" by hand (gameplay_assumption: OperatorControls does not operate them yet).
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
	targets[key] = {"id": id, "interaction": interaction, "aim_ids": aim_ids, "presses": presses, "done": false, "best": INF, "bounds": INF, "where": "nowhere", "why": "never under the dot", "nearest": INF, "nearest_where": "nowhere"}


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
	for z: float in [-17.6, -18.2, -19.35]:
		await _walk_to(side.x, z)
		await _check("aisle crouched z %.2f" % z)
	# Beside the shark: pressed against the guard panel (the capsule's own inner limit, not the
	# table-side spot's x).
	for z: float in [-19.57, -19.77]:
		await _walk_to(side.x, z)
		await _walk_to(aisle.inner_x + 0.2, z, 2.0)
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
	await _up_the_ladder(ladder, walkway)
	var rail: Vector3 = Vector3(frame.end.x - 0.04, frame.end.y, frame.position.z + 0.25)
	# Aim just past the rear corner of the frame from the level ladder landing.
	# This lets the whole capsule clear the upright during the mantle.
	player.set_look(PI / 2.0 + 0.4, 0.0)
	await wait_physics_frames(2)
	await _tap(&"jump")
	await wait_physics_frames(120)
	assert_gt(player.global_position.y, frame.end.y - 0.05, "up on the frame rail (%s)" % player.global_position)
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
		_key(KEY_C, true)
		await wait_physics_frames(40)
		await _check("inside the machine at (%.2f, %.2f, %.2f), crouched" % [player.global_position.x, player.global_position.y, player.global_position.z])
		# Lying on the distributor (Work Area 5, OM p.34), then up to a crouch again.
		await _crawl_toggle(true)
		await _check("inside the machine at (%.2f, %.2f, %.2f), lying on the distributor" % [player.global_position.x, player.global_position.y, player.global_position.z])
		await _crawl_toggle(false)
		_key(KEY_C, false)
		await wait_physics_frames(10)
	await _climb_out(rail, ladder, walkway)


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
		_key(KEY_C, true)
		await wait_physics_frames(40)
		await _check("walkway's end x %.2f crouched (ladder moved)" % x)
		await _crawl_toggle(true)
		await _check("behind the accelerator at floor level x %.2f" % x)
		await _crawl_toggle(false)
		_key(KEY_C, false)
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
	for z: float in [-19.4, -19.1, -18.95, front]:
		assert_true(await _walk_to(ladder.center_x(), z))
		_key(KEY_C, true)
		await wait_physics_frames(40)
		await _check("over the accelerator at %s" % player.global_position)
		await _crawl_toggle(true)
		await _check("lying on the service floor at %s" % player.global_position)
		await _crawl_toggle(false)
		_key(KEY_C, false)
		await wait_physics_frames(30)
	await _down_the_ladder(ladder, walkway)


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
	_key(KEY_C, true)
	await wait_physics_frames(40)
	await _walk_to(x, masking.end.z - 0.2, 2.0)
	assert_gt(player.global_position.z, masking.end.z, "a crouched body stops at the masking unit too (%s)" % player.global_position)
	await _crawl_toggle(true)
	assert_true(await _walk_to(x, deck.ladder_z, CRAWL_WALK_S), "reach the underside of the catwalk")
	assert_lt(player.global_position.z, masking.position.z - 0.3, "crawled under the masking unit (%s)" % player.global_position)
	assert_lt(player.global_position.z, ServiceAisle.Catwalk.FRONT_Z, "under the tread")
	_key(KEY_Z, true)
	await wait_physics_frames(2)
	_key(KEY_Z, false)
	assert_true(player.is_prone(), "cannot get up through the catwalk")
	await _walk_to(x, masking.end.z + 0.35, CRAWL_WALK_S)
	await _crawl_toggle(false)
	_key(KEY_C, false)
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
const INSIDE_SPOTS: Array[Vector2] = [Vector2(0.15, -19.15), Vector2(0.25, -19.3), Vector2(0.0, -19.6)]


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
			# Done: only the nearest pick is kept (no second interaction with the core).
			for done_id: StringName in target["aim_ids"]:
				var done_distance: float = MechanicAim.pick_distance(interaction, eye, done_id)
				if done_distance < float(target["nearest"]):
					target["nearest"] = done_distance
					target["nearest_where"] = where
			continue
		var box: AABB = ComponentRegistry.world_aabb(target["id"] as StringName)
		target["bounds"] = minf(float(target["bounds"]), eye.distance_to(eye.clamp(box.position, box.end)))
		var aim_id: StringName = &""
		var distance: float = INF
		for candidate_id: StringName in target["aim_ids"]:
			var candidate_distance: float = MechanicAim.pick_distance(interaction, eye, candidate_id)
			if candidate_distance < distance:
				aim_id = candidate_id
				distance = candidate_distance
		if aim_id.is_empty():
			continue
		if distance < float(target["best"]):
			target["best"] = distance
			target["where"] = where
		if distance < float(target["nearest"]):
			target["nearest"] = distance
			target["nearest_where"] = where
		var id: StringName = target["id"]
		var sight: bool = OperatorControls.is_remote_operable(id) or InteractionSystem.is_display(id)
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
		target["where"] = where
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


## Z (the crawl toggle) pressed and released: lies down from a crouch (`prone` true) or gets up to
## a crouch; asserts it happened.
func _crawl_toggle(prone: bool) -> void:
	_key(KEY_Z, true)
	await wait_physics_frames(2)
	_key(KEY_Z, false)
	await wait_physics_frames(40)
	assert_eq(_player().is_prone(), prone, "%s (%s) at %s" % ["lying down to crawl" if prone else "up from the crawl", _player().crawl_refusal, _player().global_position])


func _key(code: Key, pressed: bool) -> void:
	var event: InputEventKey = InputEventKey.new()
	event.physical_keycode = code
	event.keycode = code
	event.pressed = pressed
	Input.parse_input_event(event)
