use gs_controller::{
    BA, EJ, EL, J1, J2, Lane, PF, Signals,
    cycle::{Cycle, Detection},
    display,
    state::{Action, Contacts, State},
    watchdogs::{Inputs, Timing},
};

const HOME: Contacts = Contacts {
    a: true,
    sm: true,
    g: false,
    st: true,
    ts1: false,
    rear_stop: false,
    interrupted: false,
    resume_table: false,
    resume_sweep: false,
};

#[test]
fn every_holder_and_diagnostic_position_has_its_own_identity() {
    for timing in [Timing::Manual, Timing::Training] {
        let limit = if timing == Timing::Manual {
            90_000
        } else {
            40_000
        };
        for spot in 1..=10 {
            let mut lane = Lane::default();
            lane.timers.timing = timing;
            let mut inputs = Inputs {
                running: true,
                ..Default::default()
            };
            lane.timers.request(spot);
            lane.timers.sample(inputs);
            lane.advance(limit - 1);
            lane.timers.request(spot);
            assert_eq!(lane.diagnose(Signals::default()), 0);
            assert_eq!(lane.timers.next_deadline(), Some(1));
            lane.advance(1);
            assert_eq!(
                display(lane.diagnose(Signals::default())),
                format!("{spot:02}")
            );
            inputs.loaded = 1 << (spot - 1);
            lane.timers.sample(inputs);
            assert_eq!(lane.diagnose(Signals::default()), 0);
            inputs.missed = spot;
            lane.timers.sample(inputs);
            if timing == Timing::Training {
                lane.advance(39_999);
                lane.timers.sample(inputs);
                assert_eq!(lane.diagnose(Signals::default()), 0);
                lane.advance(1);
            }
            assert_eq!(lane.diagnose(Signals::default()), 50 + spot % 10);
            inputs.missed = 0;
            lane.timers.sample(inputs);
            assert_eq!(lane.diagnose(Signals::default()), 0);
        }
    }
}

#[test]
fn first_bad_edge_retained_until_a_complete_retest() {
    let mut lane = Lane::default();
    for contact in 0..8 {
        for made in [false, true] {
            lane.cycle = Cycle::default();
            assert!(!lane.cycle.sample(contact, made, made));
            assert!(lane.cycle.sample(contact, made, !made));
            lane.cycle.sample(0, true, false);
            let code = display(lane.diagnose(Signals::default()));
            if contact == 7 && made {
                assert_eq!(code, "P0");
            } else {
                assert_eq!(code, ((if made { 70 } else { 60 }) + contact).to_string());
            }
        }
    }
}

#[test]
fn pulse_rejection_stop_reset_and_power_failure() {
    let mut lane = Lane::default();
    let drive = Inputs {
        running: true,
        distributor_commanded: true,
        ..Default::default()
    };
    lane.timers.sample(drive);
    lane.advance(5_999);
    assert!(lane.timers.ec_pulse(true));
    lane.advance(5_999);
    assert!(!lane.timers.ec_pulse(false));
    assert_eq!(lane.diagnose(Signals::default()), 0);
    lane.advance(1);
    assert_eq!(lane.diagnose(Signals::default()), EJ);
    assert_eq!(lane.transition(Action::Fault, HOME), Some(State::Fault));
    assert_eq!(lane.history.back().unwrap().indication, EJ);
    assert!(!lane.distributor_on());
    lane.timers.sample(Inputs::default());
    assert_eq!(lane.transition(Action::Reset, HOME), Some(State::Fault));
    assert_eq!(
        lane.transition(
            Action::Retry,
            Contacts {
                rear_stop: true,
                ..HOME
            }
        ),
        None
    );
    assert_eq!(lane.transition(Action::Retry, HOME), Some(State::Running));
    lane.timers.sample(Inputs {
        count_closed: true,
        ..drive
    });
    lane.advance(4_999);
    assert_eq!(lane.diagnose(Signals::default()), 0);
    lane.advance(1);
    assert_eq!(lane.diagnose(Signals::default()), EL);
    lane.transition(Action::PowerLost, HOME);
    assert_eq!(lane.transition(Action::Run, HOME), None);
    assert_eq!(
        lane.transition(Action::PowerRestored, HOME),
        Some(State::PowerFailure)
    );
    assert_eq!(lane.history.back().unwrap().indication, PF);
}

#[test]
fn isolate_four_lanes_and_share_only_the_sampled_overload() {
    let mut lanes: [Lane; 4] = Default::default();
    for (i, lane) in lanes.iter_mut().enumerate() {
        let signals = Signals {
            ts1: i == 0,
            ts2: i == 1,
            overload: i >= 2,
            ..Default::default()
        };
        assert_eq!(lane.diagnose(signals), [J1, J2, BA, BA][i]);
        lane.transition(Action::Fault, HOME);
    }
    lanes[2].transition(Action::Stop, HOME);
    assert_eq!(lanes[2].history.len(), 2);
    assert_eq!(lanes[3].history.len(), 1);
    assert_eq!(lanes[2].diagnose(Signals::default()), 0);
}

#[test]
fn grip_loss_changes_cycle_and_manual_repair_needs_fresh_evidence() {
    assert_eq!(Detection::plan(4, false, true, false), Detection::Lift);
    assert_eq!(
        Detection::plan(1023, false, true, false),
        Detection::CheckEmpty
    );
    assert_eq!(Detection::plan(4, true, false, false), Detection::Skip);
    assert!(Detection::can_respot(true, 5, 5));
    assert!(!Detection::can_respot(true, 5, 1));
    let mut lane = Lane::default();
    lane.timers.timing = Timing::Manual;
    assert!(lane.needs_live_test(false, true, true, true));
    assert!(lane.needs_live_test(false, false, false, true));
    assert!(!lane.needs_live_test(false, false, true, true));
}

#[test]
fn a_paused_command_does_not_override_the_other_axis_or_interlocks() {
    let mut c = Contacts { a: false, ..HOME };
    assert_eq!(State::Stopped.next(Action::Run, c), None);
    c.resume_table = true;
    assert_eq!(State::Stopped.next(Action::Run, c), Some(State::Running));
    c.rear_stop = true;
    assert_eq!(State::Stopped.next(Action::Run, c), None);
    c.rear_stop = false;
    c.sm = false;
    assert_eq!(State::Stopped.next(Action::Run, c), None);
    c.a = true;
    c.resume_table = false;
    c.resume_sweep = true;
    assert_eq!(State::Fault.next(Action::Retry, c), Some(State::Running));
}
