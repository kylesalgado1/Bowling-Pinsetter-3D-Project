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
var ball: BowlingBall = null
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
	controller = LaneController.find(get_tree())
	if controller == null:
		controller = LaneController.new()
		controller.name = "LaneController"
		add_child(controller)
	lane_root = _instance_glb("lane")
	environment_root = _instance_glb("environment")
	# The walkable route from the approach to the mechanic area (the GLBs leave none; ServiceAisle
	# is modelled geometry, gameplay_assumption).
	var aisle: ServiceAisle = ServiceAisle.ensure(self)
	# Walls, ceiling, every reachable floor and the neighbouring lanes (gameplay_assumption).
	CenterBuilding.ensure(self)
	view = PinsetterView.new()
	view.name = "Pinsetter"
	add_child(view)
	aisle.catwalk.build_passages()
	ball = BowlingBall.create(14)
	add_child(ball)
	_configure_ball()
	deck = PinDeck.new()
	deck.name = "PinDeck"
	add_child(deck)
	deck.setup(view.driver, ball)
	view.deck = deck
	sensors = LaneSensors.new()
	sensors.name = "LaneSensors"
	add_child(sensors)
	sensors.setup()
	ball_return = BallReturn.new()
	ball_return.name = "BallReturn"
	add_child(ball_return)
	ball_return.setup(ball, view.driver)
	cycle = PinsetterCycle.new()
	cycle.name = "PinsetterCycle"
	add_child(cycle)
	cycle.setup(view, deck)
	bowler = Bowler.new()
	bowler.name = "Bowler"
	add_child(bowler)
	bowler.setup(ball, ball_return)
	# No throw after the tenth frame (Scoring would refuse it), premature or not; no throw while the
	# pinsetter cycles unless premature deliveries are allowed (Center Operations).
	bowler.game_check = func() -> bool: return not controller.scoring.is_complete()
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
	EventBus.lane_reset.connect(reset_physical)
	var accelerator: AcceleratorJam = AcceleratorJam.new()
	accelerator.name = "AcceleratorJam"
	add_child(accelerator)
	accelerator.setup(self)
	lane_ready.emit()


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
	deck.reset_all(standing)
	ball_return.put_on_rack()
	bowler.allow_premature = Config.game_mode == Config.MODE_CENTER_OPERATIONS


func _instance_glb(asset: String) -> Node3D:
	var packed: PackedScene = load("res://assets/models/%s.glb" % asset) as PackedScene
	var root: Node3D = packed.instantiate() as Node3D
	root.name = asset.capitalize().replace(" ", "")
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
		_add_rolling_surface(surface)


## Jolt can deflect the fast ball upward off the leading edge of each GLB slab, even though
## their tops are flush. Cover the approach centre, lane and deck with one continuous box for
## the ball. Keep the wider approach and all original component colliders for other bodies.
func _add_rolling_surface(surface: AABB) -> void:
	var bounds: AABB = surface.merge(ComponentRegistry.world_aabb(&"lane.pin_deck"))
	bounds.size.z = ComponentRegistry.world_aabb(&"lane.approach").end.z - bounds.position.z
	var floor_body: StaticBody3D = StaticBody3D.new()
	floor_body.name = "RollingSurface"
	floor_body.collision_layer = PhysicsLayers.ROLLING_SURFACE
	floor_body.collision_mask = PhysicsLayers.BALL
	var collision: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = bounds.size
	collision.shape = box
	floor_body.add_child(collision)
	add_child(floor_body)
	floor_body.global_position = bounds.get_center()
	ball.collision_mask |= PhysicsLayers.ROLLING_SURFACE
	for id: StringName in [&"lane.playing_surface", &"lane.pin_deck"]:
		var component: Node3D = ComponentRegistry.node_of(id)
		for slab: Node in component.find_children("*", "StaticBody3D", true, false):
			ball.add_collision_exception_with(slab as StaticBody3D)
