class_name InteractionServices
extends RefCounted
## Adds the mechanic-mode scene services of Track 3 deliverables 4 to 6 next to a lane:
## HighlightService, CameraRig, PlayerController (with the ServiceAisle route), InteractionSystem,
## ComponentStateView, ExplodedView and DemonstrationService. Each is found by its group, so a
## scene may also add them one by one; this keeps the order right (the rig's camera is current,
## the player knows its lane).


## Installs every service under `parent` (the game scene root, beside `lane`). Returns them by
## name: {"highlight", "camera", "player", "interaction", "state_view", "exploded", "demonstration"}.
static func install(parent: Node, lane: BowlingLane) -> Dictionary:
	var highlight: HighlightService = HighlightService.new()
	highlight.name = "HighlightService"
	parent.add_child(highlight)
	var rig: CameraRig = CameraRig.new()
	rig.name = "CameraRig"
	parent.add_child(rig)
	var player: PlayerController = PlayerController.new()
	player.name = "Player"
	player.lane = lane
	parent.add_child(player)
	rig.follow_target = player.eye
	var interaction: InteractionSystem = InteractionSystem.new()
	interaction.name = "InteractionSystem"
	parent.add_child(interaction)
	var state_view: ComponentStateView = ComponentStateView.new()
	state_view.name = "ComponentStateView"
	parent.add_child(state_view)
	var exploded: ExplodedView = ExplodedView.new()
	exploded.name = "ExplodedView"
	parent.add_child(exploded)
	var demonstration: DemonstrationService = DemonstrationService.new()
	demonstration.name = "DemonstrationService"
	parent.add_child(demonstration)
	return {
		"highlight": highlight,
		"camera": rig,
		"player": player,
		"interaction": interaction,
		"state_view": state_view,
		"exploded": exploded,
		"demonstration": demonstration,
	}
