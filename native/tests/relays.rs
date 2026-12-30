use gs_controller::{Lane, motion, state::State};

#[test]
fn the_cpu_selects_one_feed_and_interlocks_remove_both() {
    let mut lane = Lane::default();
    assert_eq!(lane.drive_relays(motion::SET, false), 1);
    assert_eq!(lane.drive_relays(motion::DETECT, false), 3);
    assert_eq!(lane.drive_relays(motion::DETECT, true), 1);
    assert_eq!(lane.drive_relays(motion::SET, true), 3);
    assert_eq!(lane.drive_relays(motion::SWEEP, false), 1);
    assert_eq!(lane.drive_relays(motion::SWEEP, true), 0);
    assert_eq!(lane.drive_relays(motion::GUARD, false), 0);
    assert_eq!(lane.drive_relays(255, false), 0);
    for state in [
        State::Off,
        State::Stopped,
        State::Fault,
        State::PowerFailure,
        State::Invalid(3),
    ] {
        lane.state = state;
        for axis in 0..=motion::LIFT {
            assert_eq!(lane.drive_relays(axis, false), 0);
            assert_eq!(lane.drive_relays(axis, true), 0);
        }
    }
}
