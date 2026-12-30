extends RefCounted
## Mount a test or maintenance load already clear of the tipping bead.
## Normal operation detects the actual crossing in ShovelLoad.
static func from_shovel(deck: PinDeck, pin: Pin, entry: Dictionary) -> void:
	pin.detach(Pin.State.PATH)
	deck._leave_shovel(pin, entry)
