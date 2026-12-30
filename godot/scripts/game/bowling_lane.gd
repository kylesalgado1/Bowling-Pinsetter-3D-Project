class_name BowlingLane
extends Node3D
## One lane of the bowling centre, assembled from Track 2's GLBs (lane, environment, pinsetter)
## and wired to the core through a LaneController (SPEC sections 4 to 6):
## the bowler throws a physical ball; lane sensors, the pin deck and the pinsetter view report
## machine events; the pinsetter cycle moves the machine between balls; the ball return brings the
## ball back to the rack.
##
## Every GLB shares one world frame (Track 2: the foul line at z = 0, the lane toward -z), so the
## parts are placed without offsets. Their places are read from the registry, never node paths.

signal lane_ready()

var controller: LaneController = null
var lane_root: Node3D = null
var environment_root: Node3D = null
var view: PinsetterView = null
var views: Array[PinsetterView] = []
var cycles: Array[PinsetterCycle] = []
var ball: BowlingBall = null
var _rolling_slabs: Array[StaticBody3D] = []
var deck: PinDeck = null
var sensors: LaneSensors = null
var ball_return: BallReturn = null
var cycle: PinsetterCycle = null
var bowler: Bowler = null
## The pair's displays, trouble lights and Safety Power Controller in the world (LanePairView).
var pair_view: LanePairView = null
## The GS-X safety photo sensor's beam and the interlocks (SafetyBeamSensor).
var beam: SafetyBeamSensor = null


func _ready() -> void:
	add_to_group(&"bowling_floor")
	controller = LaneController.find(get_tree())
	if controller == null:
		controller = LaneController.new()
		controller.name = "LaneController"
		add_child(controller)
	lane_root = _instance_glb("lane")
	MachinePairAssembly.fit_lane(lane_root, false)
	environment_root = _instance_glb("environment")
	# The walkable route from the approach to the mechanic area (the GLBs leave none; ServiceAisle
	# is modelled geometry, gameplay_assumption).
	var aisle: ServiceAisle = ServiceAisle.ensure(self)
	# Walls, ceiling, every reachable floor and the neighbouring lanes (gameplay_assumption).
	var building := CenterBuilding.ensure(self)
	view = PinsetterView.new()
	view.name = "Pinsetter"
	add_child(view)
	building.mount_pairs(view.glb_root)
	aisle.catwalk.build_passages()
	ball = BowlingBall.create(14)
	add_child(ball)
	_configure_ball()
	deck = PinDeck.new()
	deck.name = "PinDeck"
	add_child(deck)
	deck.setup(view.driver, ball, view.elevator)
	view.deck = deck
	views.append(view)
	for number: int in range(2, 5):
		var service := ServicePinsetter.new()
		service.name = "Pinsetter%02d" % number
		service.number = number
		service.glb_root = building.machines[number - 1]
		service.controller = controller
		add_child(service)
		views.append(service)
	sensors = LaneSensors.new()
	sensors.name = "LaneSensors"
	add_child(sensors)
	sensors.setup()
	ball_return = BallReturn.new()
	ball_return.name = "BallReturn"
	add_child(ball_return)
	ball_return.setup(ball, view.driver)
	for rig: PinsetterView in views:
		building.dress_pins(rig.deck)
		var machine_cycle := PinsetterCycle.new()
		machine_cycle.name = "PinsetterCycle%02d" % rig.number
		add_child(machine_cycle)
		machine_cycle.setup(rig, rig.deck)
		cycles.append(machine_cycle)
	cycle = cycles[0]
	bowler = Bowler.new()
	bowler.name = "Bowler"
	add_child(bowler)
	bowler.setup(ball, ball_return)
	# Center Operations permits premature deliveries during a cycle or an
	# operator stop. Keep the diagnostic rack intact while it is under
	# observation, and block throws through RESET until the case closes.
	bowler.game_check = func() -> bool:
		return not controller.scoring.is_complete() and not controller.is_case_open() \
			and controller.machine_state() != &"machine_cycling_diagnostics"
	bowler.ready_check = cycle.is_ready
	bowler.allow_premature = Config.game_mode == Config.MODE_CENTER_OPERATIONS
	# What stood on the deck when the ball was released (LaneController._on_pins_settled).
	controller.deck_mask_provider = deck.standing_mask
	# The GS-X lane pair in the world: both lanes' displays and trouble lights, the controller's
	# LEDs and controls, and its photo sensor beam (docs/adr/0006).
	pair_view = LanePairView.new()
	pair_view.name = "LanePairView"
	add_child(pair_view)
	beam = SafetyBeamSensor.new()
	beam.name = "SafetyBeamSensor"
	add_child(beam)
	var far_panel := LanePairView.new()
	far_panel.first = 3
	far_panel.name = "LanePairView34"
	add_child(far_panel)
	var far_beam := SafetyBeamSensor.new()
	far_beam.first = 3
	far_beam.name = "SafetyBeam34"
	add_child(far_beam)
	EventBus.lane_reset.connect(reset_physical)
	for first: int in [1, 3]:
		var accelerator := AcceleratorJam.new()
		accelerator.name = "AcceleratorJam" if first == 1 else "AcceleratorJam34"
		add_child(accelerator)
		accelerator.setup(self, first)
	lane_ready.emit()


## OSM 2-7. SET recalls the last leave. A full ten on RESET is a
## simulator choice. Both keys use the same unscored physical cycle.
func request_set(number: int, full_rack: bool = false, restarting: bool = false) -> String:
	if number < 1 or number > cycles.size():
		return "Choose a lane from 01 to 04."
	var machine := cycles[number - 1]
	if not controller.accepts_rack_request(number):
		return "Lane %02d · %s" % [number, controller.set_blocker(number)]
	if machine.running:
		return "Lane %02d is already cycling." % number
	if not machine.is_ready(restarting or not full_rack):
		return "Lane %02d is busy." % number
	if delivery_in_progress(number):
		return "Wait for the ball to return."
	# After a scored delivery the scorer knows the exact positions, even
	# if a pin subsequently fell or a mechanic already cleared the deck.
	if number == 1 and controller.scoring.is_complete():
		machine.last_pattern = PinsetterCycle.FULL_RACK
	elif number == 1 and controller.scoring.expected_standing_mask() != PinsetterCycle.FULL_RACK:
		machine.last_pattern = controller.scoring.expected_standing_mask()
	else:
		machine.remember_leave(machine.deck.standing_mask())
	machine.set_pattern(PinsetterCycle.FULL_RACK if full_rack else machine.last_pattern)
	return ""


## A dead ball can obstruct the next drop. Let SET/RESET try the stroke
## and let the G switch report the result. A new throw still needs a ball.
func delivery_in_progress(number: int) -> bool:
	return number == 1 and (bowler.delivering or (not ball_return.on_rack and not ball_return.dead_on_lane()))


## Every physical part to its start: the pins the next ball expects, the ball on the rack. The
## machine goes home and shows the core's root conditions again (PinsetterView.reset_from_core,
## also on lane_reset).
func reset_physical() -> void:
	if cycle == null:
		return
	cycle.abort()
	bowler.cancel()
	# A completed game: the game-over cycle always ends on a full rack (PinsetterCycle), whatever
	# the last ball left standing.
	var standing: int = 1023
	if controller.scoring != null and not controller.scoring.is_complete():
		standing = controller.scoring.expected_standing_mask()
	deck.restore_rack(standing)
	ball_return.put_on_rack()
	bowler.allow_premature = Config.game_mode == Config.MODE_CENTER_OPERATIONS


func _instance_glb(asset: String) -> Node3D:
	var packed: PackedScene = load("res://assets/models/%s.glb" % asset) as PackedScene
	var root: Node3D = packed.instantiate() as Node3D
	root.name = asset.capitalize().replace(" ", "")
	CenterBuilding.Surfaces.dress(root)
	add_child(root)
	ComponentRegistry.register_scene(root, asset)
	ComponentRegistry.add_pick_colliders(root)
	return root


## The ball's lane model reads the lane surface, width, foul line and pit edge from the lane.
func _configure_ball() -> void:
	var line: Node3D = ComponentRegistry.node_of(&"lane.foul_line")
	if line != null:
		ball.foul_line_z = line.global_position.z
	var pit: Node3D = ComponentRegistry.node_of(&"lane.pit")
	if pit != null:
		ball.pit_edge_z = pit.global_position.z
	var surface: AABB = ComponentRegistry.world_aabb(&"lane.playing_surface")
	if surface.size != Vector3.ZERO:
		ball.lane_surface_y = surface.end.y
		ball.lane_half_width = surface.size.x / 2.0
		for index: int in CenterBuilding.NEIGHBOUR_LANES + 1:
			_add_rolling_surface(index + 1)
		use_rolling_surface(ball)
		_add_gutter_leads()


## The imported sweep adapters have a square face 44 mm above the
## trough. Give each a visible tapered approach so the ball rolls up
## to it. The contact plate also supports loose pins. Length and
## thickness are gameplay approximations. The plate starts below the
## gutter floor and ends at lane height, just above the exposed edge.
func _add_gutter_leads() -> void:
	const RUN := 0.85
	const THICKNESS := 0.006
	var block := ComponentRegistry.world_aabb(&"lane.gutter_adapter_block")
	if block.size == Vector3.ZERO:
		return
	var rise := ball.lane_surface_y - block.position.y + THICKNESS
	var incline := Basis(Vector3.RIGHT, atan2(rise, RUN))
	var shape := BoxShape3D.new()
	shape.size = Vector3(block.end.x - ball.lane_half_width - 0.008, THICKNESS, Vector2(RUN, rise).length())
	shape.margin = 0.001
	var plate := BoxMesh.new()
	plate.size = shape.size
	var adapter := ComponentRegistry.node_of(&"lane.gutter_adapter_block") as MeshInstance3D
	if adapter != null:
		plate.material = adapter.get_active_material(0)
	for index: int in CenterBuilding.NEIGHBOUR_LANES + 1:
		for side: float in [-1.0, 1.0]:
			var body := StaticBody3D.new()
			body.name = "GutterLead%d%s" % [index + 1, "L" if side < 0.0 else "R"]
			body.collision_layer = PhysicsLayers.WORLD
			body.collision_mask = 0
			var contact := CollisionShape3D.new()
			contact.shape = shape
			body.add_child(contact)
			var visible_plate := MeshInstance3D.new()
			visible_plate.mesh = plate
			body.add_child(visible_plate)
			add_child(body)
			var x := CenterBuilding.center_for_index(index) + side * (block.end.x + ball.lane_half_width) * 0.5
			var lip := Vector3(x, ball.lane_surface_y, block.end.z)
			body.global_transform = Transform3D(incline, lip - incline * Vector3(0.0, THICKNESS, -shape.size.z) * 0.5)


## Jolt can deflect the fast ball upward off the leading edge of each GLB slab, even though
## their tops are flush. Cover the approach centre, lane and deck with one continuous box for
## the ball. Keep the wider approach and all original component colliders for other bodies.
func _add_rolling_surface(number: int) -> void:
	var boards := ComponentRegistry.mounted_id(&"lane.playing_surface", number)
	var pin_deck := ComponentRegistry.mounted_id(&"lane.pin_deck", number)
	var approach := ComponentRegistry.mounted_id(&"lane.approach", number)
	var bounds := ComponentRegistry.world_aabb(boards).merge(ComponentRegistry.world_aabb(pin_deck))
	bounds.size.z = ComponentRegistry.world_aabb(approach).end.z - bounds.position.z
	var floor_body: StaticBody3D = StaticBody3D.new()
	floor_body.name = "RollingSurface" if number == 1 else "RollingSurface%02d" % number
	# The ball integrates the board-specific oil traction at its contact
	# patch. Keep Jolt friction active for all other pairs of materials.
	floor_body.physics_material_override = PhysicsMaterial.new()
	floor_body.physics_material_override.friction = 0.0
	floor_body.collision_layer = PhysicsLayers.ROLLING_SURFACE
	floor_body.collision_mask = PhysicsLayers.BALL
	var collision: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = bounds.size
	collision.shape = box
	floor_body.add_child(collision)
	add_child(floor_body)
	floor_body.global_position = bounds.get_center()
	for id: StringName in [boards, pin_deck]:
		var component := ComponentRegistry.node_of(id)
		for slab: Node in component.find_children("*", "StaticBody3D", true, false):
			_rolling_slabs.append(slab as StaticBody3D)


## One continuous collider per lane, shared by the delivery and any other
## loose house balls. Only the bodies need slab exceptions on entry.
func use_rolling_surface(body: BowlingBall) -> void:
	body.collision_mask |= PhysicsLayers.ROLLING_SURFACE
	for slab: StaticBody3D in _rolling_slabs:
		body.add_collision_exception_with(slab)
