//! In-process Godot adapter. One RefCounted instance per lane.
//! No threads, I/O, scene access or wall-clock time in the extension.
use crate::{
    Lane, Signals,
    cycle::{Cycle, Detection},
    display,
    state::{Action, Contacts, State},
    watchdogs::{Inputs, Timing},
};
use godot::prelude::*;

struct GsExtension;

// SAFETY: godot-rust generates the GDExtension entry point and owns class registration.
#[gdextension]
unsafe impl ExtensionLibrary for GsExtension {}

#[derive(GodotClass)]
#[class(base=RefCounted, init)]
struct GsLaneController {
    lane: Lane,
}

#[godot_api]
impl GsLaneController {
    #[func]
    fn configure(&mut self, initial: GString, manual: bool) -> bool {
        let Some(state) = State::parse(&initial.to_string()) else {
            return false;
        };
        self.lane = Lane {
            state,
            ..Default::default()
        };
        self.lane.timers.timing = if manual {
            Timing::Manual
        } else {
            Timing::Training
        };
        true
    }

    #[func]
    fn transition(
        &mut self,
        command: GString,
        pose: u8,
        ts1: bool,
        rear_stop: bool,
        interrupted: bool,
    ) -> GString {
        let action = match command.to_string().as_str() {
            "fault_raised" => Action::Fault,
            "stop" => Action::Stop,
            "run" => Action::Run,
            "retry" => Action::Retry,
            "retry_ts1" => Action::RetryTs1,
            "component_interacted" => Action::Clear,
            "controller_reset" => Action::Reset,
            "switch_changed" => Action::Contact,
            "diagnostic" => Action::EnterDiagnostics,
            "end_diagnostic" => Action::LeaveDiagnostics,
            "off" => Action::PowerLost,
            "restore" => Action::PowerRestored,
            _ => return GString::new(),
        };
        self.lane
            .transition(
                action,
                Contacts {
                    // Table 6-2 column order, a set bit means actuated.
                    a: pose & 1 != 0,
                    g: pose & 2 != 0,
                    sm: pose & 4 != 0,
                    st: pose & 8 != 0,
                    resume_table: pose & 16 != 0,
                    resume_sweep: pose & 32 != 0,
                    ts1,
                    rear_stop,
                    interrupted,
                },
            )
            .map(|s| GString::from(s.name()))
            .unwrap_or_default()
    }

    #[func]
    fn drive_relays(&self, axis: u8, reverse: bool) -> u8 {
        self.lane.drive_relays(axis, reverse)
    }

    #[func]
    fn distributor_on(&self) -> bool {
        self.lane.distributor_on()
    }

    #[func]
    fn shark_right(&self, pins_passed: i64) -> bool {
        Cycle::shark_right(pins_passed)
    }

    #[func]
    fn detection_plan(&self, mask: u16, manual_set: bool, first: bool, gutter: bool) -> GString {
        match Detection::plan(mask, manual_set, first, gutter) {
            Detection::Lift => "lift",
            Detection::CheckEmpty => "empty",
            Detection::Skip => "skip",
        }
        .into()
    }

    #[func]
    fn can_respot(&self, lift: bool, desired: u16, gripped: u16) -> bool {
        Detection::can_respot(lift, desired, gripped)
    }

    #[func]
    fn needs_live_test(&self, retry: bool, ec: bool, sample_ok: bool, checks_pass: bool) -> bool {
        self.lane.needs_live_test(retry, ec, sample_ok, checks_pass)
    }

    #[func]
    fn reverse_complete(&self, c_closed: bool, elapsed_ms: u16) -> bool {
        crate::motion::reverse_complete(c_closed, elapsed_ms)
    }

    #[func]
    fn live_contacts(&self, axis: u8, phase: u16, travel: u16) -> u16 {
        crate::motion::contacts(axis, phase, travel)
    }

    #[func]
    fn overdue_contact(&self, axis: u8, phase: u16, travel: u16) -> u8 {
        crate::motion::overdue(axis, phase, travel)
    }

    #[func]
    fn stroke_contacts(&self, excursion: i32, endpoint: i32) -> u8 {
        Cycle::stroke_contacts(excursion, endpoint)
    }

    #[func]
    fn sample_contact(&mut self, index: u8, expected: bool, closed: bool) -> bool {
        self.lane.cycle.sample(index, expected, closed)
    }

    #[func]
    fn clear_sample(&mut self) {
        self.lane.cycle = Cycle::default();
    }

    #[func]
    fn diagnose(&mut self, oor_at_b: bool, ts1: bool, ts2: bool, overload: bool) -> GString {
        let code = self.lane.diagnose(Signals {
            oor_at_b,
            ts1,
            ts2,
            overload,
        });
        GString::from(&display(code))
    }

    #[func]
    fn request_load(&mut self, spot: u8) {
        self.lane.timers.request(spot);
    }

    #[func]
    fn finish_load(&mut self, spot: u8) {
        self.lane.timers.finish(spot);
    }

    #[func]
    fn sample_inputs(
        &mut self,
        running: bool,
        count_closed: bool,
        distributor_commanded: bool,
        missed: u8,
    ) {
        // Holder level changes arrive via request_load/finish_load.
        self.lane.timers.sample(Inputs {
            running,
            count_closed,
            distributor_commanded,
            missed,
            loaded: 0,
        });
    }

    #[func]
    fn advance_ms(&mut self, ms: i64) -> bool {
        let elapsed = ms.max(0) as u64;
        self.lane.clock_ms = self.lane.clock_ms.saturating_add(elapsed);
        self.lane
            .timers
            .advance(elapsed.min(u32::MAX as u64) as u32)
    }

    #[func]
    fn deadline_ms(&self) -> i64 {
        self.lane
            .timers
            .next_deadline()
            .map(i64::from)
            .unwrap_or(-1)
    }

    #[func]
    fn ec_pulse(&mut self, turning: bool) -> bool {
        self.lane.timers.ec_pulse(turning)
    }

    #[func]
    fn elapsed_ms(&self, slot: u8) -> u32 {
        self.lane.timers.elapsed(slot as usize)
    }

    #[func]
    fn history(&self) -> Array<VarDictionary> {
        self.lane
            .history
            .iter()
            .map(|entry| {
                vdict! {
                    "clock_ms" => entry.clock_ms as i64,
                    "state" => entry.state.name(),
                    "indication" => display(entry.indication),
                }
            })
            .collect()
    }
}
