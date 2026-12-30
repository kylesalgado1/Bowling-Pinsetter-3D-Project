extends GutTest

const B := &"switch_cluster.switch_b"


func test_worn_switch_bounces_without_changing_the_cam_and_replay_reproduces_it() -> void:
	var pair := LanePair.new(CoreTestSupport.data(), 9, &"sandbox")
	var sim := pair.lane(0)
	pair.handle_event(0,&"field_service",{"id":String(B),"action":"worn"})
	pair.handle_event(0,&"switch_changed",{"component_id":B,"closed":true})
	assert_eq(sim.last_event_error, "")
	for interval: int in [7,1,4,6]:
		pair.advance_time_ms(interval)
		assert_true(sim.sensors.bare_contact(B))
		var expected := "closed" if interval in [1,6] else "open"
		assert_eq(sim.sensors.reading_for(B), expected)
		var replay := LanePair.replay(CoreTestSupport.data(),9,&"sandbox",sim.initial_state,pair.input_log)
		assert_eq(replay.lane(0).sensors.reading_for(B),expected)


func test_misalignment_and_welded_contact_survive_independent_service() -> void:
	var pair := LanePair.new(CoreTestSupport.data(), 71, &"sandbox")
	var branch := pair.lane(0).service
	for action: String in ["stuck_closed","misalign","unplug","new_terminal","connect"]:
		assert_eq(branch.apply(B,action),"")
	assert_true(branch.contact(B,false))
	for action: String in ["unplug","remove","replace","connect"]:
		assert_eq(branch.apply(B,action),"")
	assert_false(branch.contact(B,true))
	assert_eq(branch.offset(B),1)
	assert_eq(branch.apply(B,"closer"),"")
	assert_eq(branch.apply(B,"tighten"),"")
	assert_true(branch.contact(B,true))
	assert_false(branch.contact(B,false))
