extends RefCounted
## The ramp and upper turn wedges constrain the two handovers. In between,
## the original pin balances on the travelling steel as a Jolt rigid body.
const MID := Vector3.UP * (Pin.HEIGHT_M * 0.5)
# The guide roller begins tipping 68 mm below the cam centre line.
const CAM_LENGTH := 0.068
const HALF_WIDTH := 0.225
const BEAD := 0.073


## The chain only moves the steel. A stopped motor leaves the pin free
## to settle, take an impact, fall away or roll over a tipped bead.
static func ride(deck: PinDeck, pin: Pin, entry: Dictionary, s: float, delta: float) -> void:
	var lift := deck._lift
	var current: float = entry.lift_s
	var cam := deck._tip_at - CAM_LENGTH
	var roll: PinDeck.BandRoll = entry.roll
	var advance := lift.pin_center(s) - lift.pin_center(current)
	var center := pin.to_global(MID)
	var tray: Node3D = lift._shovels[entry.tray - 1].node
	var frame: Basis = lift._flights[entry.tray - 1].global_basis
	var relative := frame.inverse() * (center - tray.global_position)
	# A knocked-off pin keeps its world pose and velocities. Give up
	# the link immediately so it cannot be carried through the frame.
	if relative.y < 0.0 or relative.z > BEAD + PinDeck.PIN_RADIUS_M or relative.z < -PinDeck.PIN_RADIUS_M \
			or absf(relative.x) > HALF_WIDTH:
		deck._on_path.erase(pin)
		pin.fall_from_shovel()
		return
	# A restrained object can still interrupt EC. Unrestrained contacts
	# between the pin and its own pan are handled by the physics engine.
	var sweep := pin.global_transform.translated(advance)
	for hit: Dictionary in pin.contacts_at(sweep, PinDeck.FEED_MASK):
		var held := hit.collider as RigidBody3D
		if held == null or not held.freeze:
			continue
		deck.elevator_contact.resist(pin, sweep, held)
		if deck.elevator_contact.blocking_body() != null:
			return
	roll.spin = pin.angular_velocity.dot(pin.global_basis.y)
	roll.phase = wrapf(roll.phase + roll.spin * delta, -PI, PI)
	entry.lift_s = s
	if s >= cam:
		# Release is a crossing of the actual bead, not a time or a
		# pose on the cam. A slow roller can hang on through the tip.
		var belly := pin.to_global(Vector3.UP * Pin.PROFILE[5].x)
		if (belly - tray.global_position).dot(frame.z) >= BEAD + 0.008:
			deck._leave_shovel(pin, entry)
