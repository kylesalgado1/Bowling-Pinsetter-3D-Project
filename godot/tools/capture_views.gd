extends Node
## Renders the real main scene in a window and saves PNGs of the views a player sees, for a human
## (or a reviewer) to look at: nothing here is asserted. Run from the repo root:
##
##   "$(godot/tools/setup.sh | tail -n1)" --path godot --resolution 1280x720 \
##     res://tools/capture_views.tscn -- <output dir>
##
## (A scene, not --script: autoloads are not visible to a --script SceneTree at compile time.)
##
## Views: the bowler on the approach, the ball rolling, the pins after the hit, a J1 stop, the
## mechanic life-size on the walkway, the aiming dot and prompt on the J1 stuck pin (with the
## stop-first warning), the part selected (neutral outline), the confirmed cause (red) after the
## inspect, the close-up, the exploded view, the stuck pin pulled out by hand (gloved hands holding
## it), the verified repair (green), the rear ladder, its platform and the view from the machine's
## frame, a J2 stop (the table held short of home by the object wedged under the distributor, the
## dot on it, the TS-2 lever on its switch, the object pulled out by hand, the table home after the
## restart, and the broken part and tool variants), every interface panel that exists (assistant, Nexgen, action menu, main menu), and the
## building, and the GS-X lane pair (30_-37_): the Safety Power Controller powered, off with the
## lockout device, the Nexgen displays dark, PF after the restart, and a BA stopping both lanes of
## the pair (both Nexgen displays, each trouble light; the camera cannot frame both lights at once:
## it is pulled in front of the machine room walls). Pass "pair" after the output dir to render
## only the pair views. The mechanic stands where a player can stand (physics on, on a floor, crouched with the
## crouch action where the shot needs it); only the start of each view is set.

const MAIN: String = "res://scenes/bowling_center/main.tscn"

var _out: String = ""
var _center: BowlingCenter = null
var _shots: int = 0


func _ready() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	_out = args[0] if args.size() > 0 else OS.get_user_data_dir().path_join("captures")
	DirAccess.make_dir_recursive_absolute(_out)
	_run.call_deferred()


func _run() -> void:
	await _frames(2)
	ComponentRegistry.clear()
	_center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child(_center)
	await _frames(20)
	await _shot("00_start")
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null:
		ui.close_all()
	if OS.get_cmdline_user_args().has("pair"):
		await _pair_views()
		print("capture_views: %d images in %s" % [_shots, _out])
		get_tree().quit(0)
		return
	await _frames(10)
	await _shot("01_bowler_view")
	var lane: LaneController = _center.lane.controller
	_center.lane.bowler.set_aim(-1.0)
	_center.lane.bowler.throw_ball(0.75)
	await _seconds(1.2)
	await _shot("02_ball_rolling")
	await _seconds(2.0)
	await _shot("03_pins_hit")
	await _wait(func() -> bool: return _center.lane.cycle.is_ready() and _center.lane.ball_return.on_rack, 40.0)
	lane.force_fault("J1", "foreign_object", 0)
	_center.lane.bowler.throw_ball(0.6)
	await _wait(func() -> bool: return lane.machine_state() == &"stopped_fault", 40.0)
	await _seconds(1.0)
	await _shot("04_stopped_J1")
	_toggle_panel("nexgen_panel")
	await _frames(5)
	await _shot("05_nexgen_panel")
	_toggle_panel("nexgen_panel")
	var player: PlayerController = _center.services["player"] as PlayerController
	var interaction: InteractionSystem = _center.services["interaction"] as InteractionSystem
	var rig: CameraRig = _center.services["camera"] as CameraRig
	player.set_role(PlayerController.ROLE_MECHANIC)
	var aisle: ServiceAisle = get_tree().get_first_node_in_group(ServiceAisle.GROUP) as ServiceAisle
	var walkway: AABB = ComponentRegistry.world_aabb(&"lane.mechanic_walkway")
	var view: PinsetterView = _center.lane.view
	var stuck: Node3D = view.stuck_object(&"table.swing_shaft")
	var stuck_at: Vector3 = stuck.global_transform * StuckObject.center_of(stuck) if stuck != null else ComponentRegistry.world_aabb(&"table.swing_shaft").get_center()
	# Life size on the walkway behind the machine, eye level.
	await _stand(player, Vector3(walkway.get_center().x - 0.4, walkway.end.y, walkway.get_center().z), Vector3(0.0, 1.0, -19.5), false)
	await _shot("06_mechanic_view")
	# The Nexgen box from the aisle beside the machine's front, selected (neutral outline).
	var nexgen: Vector3 = ComponentRegistry.world_aabb(&"nexgen.assembly").get_center()
	await _stand(player, Vector3(aisle.inner_x - 0.35, aisle.floor_height_at(nexgen.z + 0.5), nexgen.z + 0.5), nexgen, false)
	interaction.select(&"nexgen.assembly")
	await _frames(5)
	await _shot("06b_selected_nexgen")
	# Beside the table, crouched: the dot on the stuck pin, its prompt, and the stop-first warning.
	await _stand(player, aisle.table_side_spot(), stuck_at, true)
	await _shot("06c_dot_on_stuck_pin")
	_center.controls.operate(OperatorControls.MECHANIC_STOP)
	interaction.select(&"table.swing_shaft")
	await _frames(5)
	await _shot("07_selected_outline")
	interaction.perform(&"inspect")
	await _frames(5)
	await _shot("08_confirmed_red")
	rig.focus_on(&"table.swing_shaft")
	await _seconds(1.5)
	await _shot("09_close_up")
	var menu_ev: InputEventAction = InputEventAction.new()
	menu_ev.action = &"action_menu"
	menu_ev.pressed = true
	Input.parse_input_event(menu_ev)
	await _frames(5)
	await _shot("10_action_menu")
	if ui != null:
		ui.close_all()
	rig.release_focus()
	interaction.select(&"table.assembly")
	interaction.toggle_exploded_view()
	await _seconds(1.0)
	await _shot("11_exploded")
	interaction.toggle_exploded_view()
	# The repair by hand: the grab is clear_obstruction on the swing shaft (the core decides).
	await _stand(player, aisle.table_side_spot(), stuck_at, true)
	var hand: HandGrab = _center.services["hand"] as HandGrab
	var why: String = hand.grab(interaction.hovered_hit)
	print("capture_views: grab stuck pin: '%s' result allowed=%s validated=%s holding=%s" % [why, interaction.last_result.allowed if interaction.last_result != null else false, interaction.last_result.validated if interaction.last_result != null else false, hand.is_holding()])
	Input.action_release(&"crouch")
	await _seconds(0.8)
	player.set_look(player.yaw + 0.5, -0.15)
	await _seconds(0.6)
	await _shot("11b_holding_stuck_pin")
	hand.drop()
	# The TS1 arm drops once the object is out; restart only after TS1 reports open.
	await _wait(func() -> bool: return lane.reported_switch(&"table.switch_ts1") == "open", 5.0)
	_center.controls.operate(OperatorControls.MECHANIC_STOP)
	if _center.controls.stop_run_at_run():
		_center.controls.set_stop_run(false)
	_center.controls.set_stop_run(true)
	await _seconds(0.5)
	await _shot("12_verified")
	_toggle_panel("assistant_panel")
	await _frames(5)
	await _shot("13_assistant_panel")
	var pause: InputEventAction = InputEventAction.new()
	pause.action = &"pause_menu"
	pause.pressed = true
	Input.parse_input_event(pause)
	await _frames(5)
	await _shot("14_main_menu")
	await _ladder_views()
	await _j2_views()
	await _pair_views()
	await _building_views()
	print("capture_views: %d images in %s" % [_shots, _out])
	get_tree().quit(0)


## The building (CenterBuilding): the hall from the concourse, from the right side, the service
## aisle and the machine room behind the four machines.
func _building_views() -> void:
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null:
		ui.close_all()
	if ui != null and ui.panel("assistant_panel") != null and bool(ui.panel("assistant_panel").get("expanded")):
		_toggle_panel("assistant_panel")
	var player: PlayerController = _center.services["player"] as PlayerController
	player.set_role(PlayerController.ROLE_MECHANIC)
	Input.action_release(&"crouch")
	player.set_physics_process(false)
	var aisle_x: float = -1.76
	var aisle: ServiceAisle = get_tree().get_first_node_in_group(ServiceAisle.GROUP) as ServiceAisle
	if aisle != null:
		aisle_x = (aisle.outer_x + aisle.inner_x) * 0.5
	var views: Array[Array] = [
		["15_house_concourse", Vector3(3.0, 0.0, 13.3), 0.0, -0.12],
		["16_house_right_side", Vector3(7.5, 0.0, 9.0), deg_to_rad(28.0), -0.1],
		["17_service_aisle", Vector3(aisle_x, 0.0, 4.0), 0.0, -0.05],
		["18_machine_room", Vector3(7.2, -0.4318, -26.1), deg_to_rad(140.0), -0.02],
		["19_lane_end_masking", Vector3(0.0, 0.0, -2.0), 0.0, 0.05],
	]
	for view: Array in views:
		player.global_position = view[1] as Vector3
		player.set_look(float(view[2]), float(view[3]))
		await _frames(6)
		await _shot(str(view[0]))


## The GS-X lane pair and its Safety Power Controller (docs/adr/0005, 0006). Every state comes
## from the core through world controls (OperatorControls); the views are the close-up camera
## (CameraRig.focus_on, pulled in front of anything in the way) from the mechanic floor.
func _pair_views() -> void:
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null:
		ui.close_all()
	var lane: LaneController = _center.lane.controller
	var player: PlayerController = _center.services["player"] as PlayerController
	var controls: OperatorControls = _center.controls
	player.set_role(PlayerController.ROLE_MECHANIC)
	lane.start_lane(Config.rng_seed, Config.MODE_FREE_BOWLING)
	await _frames(10)
	var controller: AABB = ComponentRegistry.world_aabb(&"safety_controller.assembly")
	await _stand(player, Vector3(controller.get_center().x + 0.9, -0.4318, controller.get_center().z), controller.get_center(), false)
	print("capture_views: safety controller at %s" % controller.get_center())
	# The HUD's centre dot and prompt would sit on the display: hidden for these close-ups.
	_set_mechanic_hud_visible(false)
	await _close_up(&"safety_controller.assembly", PI, 0.15, 1.0)
	await _shot("30_safety_controller_powered")
	controls.operate(OperatorControls.MAIN_POWER)
	controls.toggle_lockout()
	await _frames(10)
	await _shot("31_safety_controller_off_locked_out")
	var displays: Array[StringName] = [&"nexgen.diagnostic_display", &"nexgen.diagnostic_display@2"]
	await _close_up(displays[0], 0.0, 0.8, 1.6)
	await _shot("32_nexgen_dark_without_power")
	controls.toggle_lockout()
	controls.operate(OperatorControls.MAIN_POWER)
	await _close_up(&"safety_controller.assembly", PI, 0.15, 1.0)
	await _shot("33_safety_controller_restart_photosensors_led")
	var beam: SafetyBeamSensor = SafetyBeamSensor.find(get_tree())
	print("capture_views: photosensor restart '%s' (beam %s -> %s interrupted=%s)" % [controls.operate(OperatorControls.PHOTOSENSOR_RESTART), beam.sender, beam.receiver, beam.interrupted])
	await _frames(6)
	await _shot("33b_safety_controller_ready_for_restart_led")
	print("capture_views: restart '%s'" % controls.operate(OperatorControls.SAFETY_RESTART))
	await _frames(6)
	await _shot("33c_safety_controller_power_on_led")
	await _close_up(displays[0], 0.0, 0.8, 1.6)
	await _shot("34_nexgen_pf_after_restart")
	controls.set_stop_run(false)
	controls.set_stop_run(true)
	controls.set_partner_stop_run(false)
	controls.set_partner_stop_run(true)
	await _frames(6)
	# BA: an object in the shared ball accelerator stops both pinsetters of the pair.
	lane.inject_variant("BA", "ball_in_accelerator")
	await _seconds(0.3)
	for i: int in 2:
		await _close_up(displays[i], 0.0, 0.8, 1.6)
		await _shot("35_ba_lane_%d_nexgen" % (i + 1))
	var lights: Array[StringName] = [&"elevator.trouble_light", &"elevator.trouble_light@2"]
	print("capture_views: trouble lights at %s and %s" % [ComponentRegistry.world_aabb(lights[0]).get_center(), ComponentRegistry.world_aabb(lights[1]).get_center()])
	# The lights flash (LanePairView, 1 Hz): each shot waits for the lit half.
	var view: LanePairView = LanePairView.find(get_tree())
	for i: int in 2:
		await _close_up(lights[i], PI, 0.35, 3.0)
		await _wait(func() -> bool: return view.trouble_light_lit(i), 2.0)
		await _shot("36_ba_lane_%d_trouble_light" % (i + 1))
	await _close_up(lights[0], PI * 0.92, 0.85, 5.0)
	await _wait(func() -> bool: return view.trouble_light_lit(0), 2.0)
	await _shot("37_ba_lane_1_machine_from_above")
	var rig: CameraRig = _center.services["camera"] as CameraRig
	rig.release_focus()
	_set_mechanic_hud_visible(true)
	await _seconds(0.8)
	print("capture_views: pair views: lane 1 '%s' lane 2 '%s'" % [lane.displayed_code(), lane.partner_displayed_code()])


func _set_mechanic_hud_visible(on: bool) -> void:
	for node: Node in get_tree().root.find_children("*", "", true, false):
		if node is MechanicHud:
			(node as CanvasItem).visible = on


## The close-up camera on `id` from (yaw, pitch) at `zoom` times the framing distance.
func _close_up(id: StringName, yaw: float, pitch: float, zoom: float) -> void:
	var rig: CameraRig = _center.services["camera"] as CameraRig
	if not rig.focus_on(id):
		push_error("capture_views: cannot focus %s" % id)
		return
	rig.orbit_yaw = yaw
	rig.orbit_pitch = pitch
	rig.zoom = zoom
	await _seconds(1.2)


## A floor spot (a floor, not the machine's frame: below FLOOR_MAX_Y) from which the eye at
## standing height sees `id` itself (the ray lands on it), the nearest of 16 directions at 0.6 to
## 2.4 m; else a spot `distance` m behind it on the mechanic floor.
func _standing_spot(player: PlayerController, id: StringName, distance: float) -> Vector3:
	var interaction: InteractionSystem = _center.services["interaction"] as InteractionSystem
	var box: AABB = ComponentRegistry.world_aabb(id)
	var center: Vector3 = box.get_center()
	var space: PhysicsDirectSpaceState3D = player.get_world_3d().direct_space_state
	var eye_height: float = 1.6
	for reach: float in [0.6, 0.9, 1.2, 1.6, 2.0, 2.4]:
		for k: int in 16:
			var angle: float = TAU * float(k) / 16.0
			var probe: Vector3 = center + Vector3(sin(angle), 0.0, cos(angle)) * reach
			var down: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(Vector3(probe.x, 0.3, probe.z), Vector3(probe.x, -1.0, probe.z), PhysicsLayers.WORLD)
			var floor_hit: Dictionary = space.intersect_ray(down)
			if floor_hit.is_empty() or (floor_hit["position"] as Vector3).y > 0.05:
				continue
			var feet: Vector3 = floor_hit["position"] as Vector3
			var eye: Vector3 = feet + Vector3.UP * eye_height
			var hit: Dictionary = interaction.pick(eye, center - eye, reach + 2.5)
			if hit.get("component_id", &"") == id:
				return feet
	return Vector3(center.x, -0.4318, center.z - distance)


## The rear ladder from the walkway, its platform, and the view from the pinsetter frame's top rail
## (the spots the climb in test_mechanic_body reaches by input).
func _ladder_views() -> void:
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null:
		ui.close_all()
	if ui != null and ui.panel("assistant_panel") != null and bool(ui.panel("assistant_panel").get("expanded")):
		_toggle_panel("assistant_panel")
	var player: PlayerController = _center.services["player"] as PlayerController
	player.set_role(PlayerController.ROLE_MECHANIC)
	var ladder: RearLadder = get_tree().get_first_node_in_group(RearLadder.GROUP) as RearLadder
	if ladder == null:
		return
	var walkway: AABB = ComponentRegistry.world_aabb(&"lane.mechanic_walkway")
	await _stand(player, Vector3(walkway.position.x + 0.5, walkway.end.y, walkway.position.z + 0.3), ladder.top_center() + Vector3(0.0, -0.4, -0.6), false)
	await _shot("20_rear_ladder")
	await _stand(player, ladder.top_center(), Vector3(0.0, 1.2, -18.5), false)
	await _shot("21_ladder_platform")
	var frame: AABB = ComponentRegistry.world_aabb(&"pinsetter.assembly")
	await _stand(player, Vector3(frame.end.x - 0.1, frame.end.y, frame.position.z + 0.12), Vector3(0.0, 0.6, -18.6), false)
	await _shot("22_on_the_frame")
	# Inside the stopped machine, on the distributor, crouched: the access spot the reach test
	# (tests/game/test_procedure_reach.gd) walks to from the frame's rail; the TS-2 spring and the
	# table's Angle adjustments are within arm's reach there.
	var interaction: InteractionSystem = _center.services["interaction"] as InteractionSystem
	var stopped_here: bool = _center.controls.mechanic_stop_switch_on()
	if stopped_here:
		_center.controls.operate(OperatorControls.MECHANIC_STOP)
	await _stand(player, Vector3(-0.07, 1.1, -19.12), ComponentRegistry.world_aabb(&"tower.ts2_spring").get_center(), true)
	await _look_at_visible(player, interaction, &"tower.ts2_spring")
	print("capture_views: inside the machine at %s, eye %s, crouched %s" % [player.global_position, player.eye.global_position, player.is_crouched()])
	await _shot("22b_inside_machine_ts2_spring")
	await _look_at_visible(player, interaction, &"table.angle_adjustment.01")
	await _shot("22c_inside_machine_angle_adjustment")
	Input.action_release(&"crouch")
	if stopped_here:
		_center.controls.operate(OperatorControls.MECHANIC_STOP)
		if _center.controls.stop_run_at_run():
			_center.controls.set_stop_run(false)
		_center.controls.set_stop_run(true)


## J2 (item 1 of the manual's TS2 table, the core's wedged_object): a ball, the stop, the table held
## short of home with the pin pressed against distributor pin station 7, the dot on it from beside
## the table, the TS-2 lever on its switch from the frame's top, the pin pulled out by hand after the
## rear stop switch, and the table home after the restart.
func _j2_views() -> void:
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null:
		ui.close_all()
	var lane: LaneController = _center.lane.controller
	var view: PinsetterView = _center.lane.view
	var player: PlayerController = _center.services["player"] as PlayerController
	var interaction: InteractionSystem = _center.services["interaction"] as InteractionSystem
	var hand: HandGrab = _center.services["hand"] as HandGrab
	var aisle: ServiceAisle = get_tree().get_first_node_in_group(ServiceAisle.GROUP) as ServiceAisle
	Input.action_release(&"crouch")
	player.set_physics_process(true)
	player.global_position = player.bowler_spot()
	player.velocity = Vector3.ZERO
	await _frames(10)
	player.set_role(PlayerController.ROLE_BOWLER)
	await _wait(func() -> bool: return lane.machine_state() == &"running" and _center.lane.cycle.is_ready() and _center.lane.ball_return.on_rack, 60.0)
	lane.force_fault("J2", "wedged_object", 0)
	_center.lane.bowler.throw_ball(0.6)
	await _wait(func() -> bool: return lane.machine_state() == &"stopped_fault", 40.0)
	# J2 lands with the table at home: the jam forms on the table's next rise (PinsetterView).
	await _wait(func() -> bool: return view.jam_phase == PinsetterView.JAM_RISING, 8.0)
	await _frames(6)
	await _shot("23a_j2_bowler_view_while_the_jam_forms")
	await _wait(func() -> bool: return view.jam_phase == PinsetterView.JAM_HELD, 8.0)
	await _seconds(0.5)
	await _shot("23_stopped_J2")
	player.set_role(PlayerController.ROLE_MECHANIC)
	var station: AABB = ComponentRegistry.world_aabb(PinsetterView.J2_STATION)
	var stuck: Node3D = view.stuck_object(&"table.assembly")
	var stuck_at: Vector3 = stuck.global_transform * StuckObject.center_of(stuck) if stuck != null else station.get_center()
	var side: Vector3 = aisle.table_side_spot()
	var gap_view: Vector3 = Vector3(station.position.x - 0.05, station.position.y - 0.06, station.get_center().z)
	print("capture_views: J2 table held=%s short=%.3f depth=%.3f lever=%.2f deg TS2=%s" % [view.table_held, view.table_short_m, view.table_depth(), view.ts2_lever_angle_deg(), lane.sensor_reading(&"tower.switch_ts2")])
	# Beside the table, crouched a step toward the walkway: the table held short of home, the pin
	# pressed between it and the distributor.
	await _stand(player, Vector3(side.x, side.y, side.z - 0.35), gap_view, true)
	await _shot("24_j2_table_short_of_home")
	await _stand(player, side, stuck_at, true)
	await _shot("25_j2_dot_on_wedged_pin")
	# The TS-2 lever on its switch, from the frame's top (the ladder's climb), the dot on it.
	var frame: AABB = ComponentRegistry.world_aabb(&"pinsetter.assembly")
	var top: Vector3 = Vector3(0.6, frame.end.y, -19.2)
	await _stand(player, top, ComponentRegistry.world_aabb(&"tower.ts2_lever").get_center(), true)
	await _look_at_visible(player, interaction, &"tower.ts2_lever")
	await _shot("26_j2_ts2_lever_on_switch")
	# Isolated at the rear stop switch, the pin pulled out by hand: TS2 opens, the lever swings back.
	_center.controls.operate(OperatorControls.MECHANIC_STOP)
	await _stand(player, side, stuck_at, true)
	var why: String = hand.grab(interaction.hovered_hit)
	print("capture_views: J2 grab '%s' allowed=%s validated=%s holding=%s TS2=%s" % [why, interaction.last_result.allowed if interaction.last_result != null else false, interaction.last_result.validated if interaction.last_result != null else false, hand.is_holding(), lane.sensor_reading(&"tower.switch_ts2")])
	await _seconds(0.6)
	await _shot("27_j2_holding_wedged_pin")
	hand.drop()
	await _seconds(0.5)
	await _stand(player, top, ComponentRegistry.world_aabb(&"tower.ts2_lever").get_center(), true)
	await _look_at_visible(player, interaction, &"tower.ts2_lever")
	print("capture_views: J2 lever %.2f deg after the grab" % view.ts2_lever_angle_deg())
	await _shot("28_j2_ts2_lever_back")
	_center.controls.operate(OperatorControls.MECHANIC_STOP)
	if _center.controls.stop_run_at_run():
		_center.controls.set_stop_run(false)
	_center.controls.set_stop_run(true)
	await _wait(func() -> bool: return not view.table_blocked(), 5.0)
	print("capture_views: J2 after restart state=%s verification=%s depth=%.4f" % [lane.machine_state(), lane.verification_status(), view.table_depth()])
	await _stand(player, Vector3(side.x, side.y, side.z - 0.35), gap_view, true)
	await _shot("29_j2_table_home")
	# The other wedged objects the manual names (a broken part, a tool), each on a fresh lane.
	for variant: int in [1, 2]:
		lane.start_lane(700 + variant, Config.MODE_FREE_BOWLING)
		await _frames(10)
		lane.inject_incident("J2", "wedged_object", variant)
		await _seconds(1.5)
		var other: Node3D = view.stuck_object(&"table.assembly")
		var other_at: Vector3 = other.global_transform * StuckObject.center_of(other) if other != null else station.get_center()
		await _stand(player, side, other_at, true)
		await _shot("30_j2_wedged_%s" % (str(other.get_meta(StuckObject.META_KIND, "")) if other != null else "none"))
	Input.action_release(&"crouch")


## Turns the view onto the nearest point of `id` the eye can see (the dot then rests on it).
func _look_at_visible(player: PlayerController, interaction: InteractionSystem, id: StringName) -> void:
	var box: AABB = ComponentRegistry.world_aabb(id)
	var eye: Vector3 = player.eye.global_position
	var best: Vector3 = Vector3.INF
	for i: int in 4:
		for j: int in 6:
			for k: int in 4:
				var point: Vector3 = box.position + box.size * Vector3((float(i) + 0.5) / 4.0, (float(j) + 0.5) / 6.0, (float(k) + 0.5) / 4.0)
				var pick: Dictionary = interaction.pick(eye, point - eye)
				if pick.get("component_id", &"") == id:
					var at: Vector3 = pick["position"] as Vector3
					if best == Vector3.INF or eye.distance_to(at) < eye.distance_to(best):
						best = at
	if best == Vector3.INF:
		return
	var to: Vector3 = best - eye
	player.set_look(atan2(-to.x, -to.z), atan2(to.y, Vector2(to.x, to.z).length()))
	await _frames(8)


## Puts the mechanic at `feet` (physics on: it settles on the floor there), crouched with the crouch
## action or standing, and turns the view onto `target`.
func _stand(player: PlayerController, feet: Vector3, target: Vector3, crouch: bool) -> void:
	player.set_physics_process(true)
	if crouch:
		Input.action_press(&"crouch")
	else:
		Input.action_release(&"crouch")
	player.global_position = feet + Vector3.UP * 0.03
	player.velocity = Vector3.ZERO
	await _seconds(0.7)
	var to: Vector3 = target - player.eye.global_position
	player.set_look(atan2(-to.x, -to.z), atan2(to.y, Vector2(to.x, to.z).length()))
	await _frames(8)


func _toggle_panel(panel_name: String) -> void:
	var ui: UiRoot = UiRoot.find(get_tree())
	var node: Control = ui.panel(panel_name) if ui != null else null
	if node == null:
		return
	if node.has_method(&"toggle"):
		node.call(&"toggle")
	else:
		node.visible = not node.visible


func _shot(label: String) -> void:
	await RenderingServer.frame_post_draw
	var lane: LaneController = _center.lane.controller if _center != null and _center.lane != null else null
	if lane != null:
		var highlight: HighlightService = _center.services.get("highlight") as HighlightService
		print("capture_views: %s state=%s code='%s' isolated=%s verification=%s case_open=%s shaft=%s" % [label, lane.machine_state(), lane.displayed_code(), lane.is_isolated(), lane.verification_status(), lane.is_case_open(), highlight.role_of(&"table.swing_shaft") if highlight != null else &"?"])
	var image: Image = get_viewport().get_texture().get_image()
	var path: String = _out.path_join("%s.png" % label)
	if image.save_png(path) == OK:
		_shots += 1
	else:
		push_error("capture_views: cannot write " + path)


func _frames(count: int) -> void:
	for i: int in count:
		await get_tree().process_frame


func _seconds(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _wait(condition: Callable, timeout_s: float) -> void:
	var waited: float = 0.0
	while not bool(condition.call()) and waited < timeout_s:
		await get_tree().create_timer(0.1).timeout
		waited += 0.1
