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
	ServiceAisle.ensure(self)
	# Walls, ceiling, every reachable floor and the neighbouring lanes (gameplay_assumption).
	CenterBuilding.ensure(self)
	view = PinsetterView.new()
	view.name = "Pinsetter"
	add_child(view)
	ball = BowlingBall.create(14)
	add_child(ball)
	_configure_ball()
	deck = PinDeck.new()
	deck.name = "PinDeck"
	add_child(deck)
	deck.setup(view.driver, ball)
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
	EventBus.lane_reset.connect(reset_physical)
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
