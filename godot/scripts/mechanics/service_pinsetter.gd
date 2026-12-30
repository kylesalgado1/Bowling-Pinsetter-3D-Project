class_name ServicePinsetter
extends PinsetterView
## A machine already mounted by MachinePairAssembly. It uses the same
## physical drive, switches and service handles as the scored machine.

var controller: LaneController
var parts: Dictionary[StringName, Node3D]


func _ready() -> void:
	parts = MachinePairAssembly.components(glb_root)
	var players := glb_root.find_children("*", "AnimationPlayer", true, false)
	driver = MotionDriver.new()
	driver.name = "MotionDriver"
	add_child(driver)
	driver.setup(glb_root, players[0] as AnimationPlayer, _read_json(SIDECAR_PATH), true)
	# MotionDriver now owns the required clips. Only one clock may move the rig.
	players[0].free()
	_bind_mechanics(controller.machine_view(1))
	deck = PinDeck.new()
	deck.name = "PinDeck"
	add_child(deck)
	deck.setup(driver, null, elevator, number, parts)
	driver.paused = not machine_moves(controller.machine(number).state())


func reset_from_core() -> void:
	super.reset_from_core()
	deck.reset_all()
