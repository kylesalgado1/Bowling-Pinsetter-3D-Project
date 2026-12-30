extends RefCounted
## What the measuring tools let the assistant show: ten pin holders on lane 2, the sweep motor and the jam
## switch TS1 on every lane, one switch over time and one machine cycle. More than an answer ever shows at once.


static func wanted() -> Array[Dictionary]:
	var actions: Array[Dictionary] = []
	for n: int in range(1, 11):
		actions.append({"name": "highlight_component", "arguments": {"component_id": "table.pinholder.%02d" % n, "lane_id": 2}})
	for lane: int in range(1, 5):
		actions.append({"name": "highlight_component", "arguments": {"component_id": "sweep.motor", "lane_id": lane}})
		actions.append({"name": "highlight_sensor", "arguments": {"sensor_id": "table.switch_ts1", "lane_id": lane}})
	actions.append({"name": "show_sensor_timeline", "arguments": {"sensor_id": "sweep.switch_sm", "lane_id": 1}})
	actions.append({"name": "show_cycle_timeline", "arguments": {"lane_id": 1}})
	return actions
