//! Deterministic, strictly virtual GS-X lane control. All time comes from simulation inputs.
pub mod cycle;
#[cfg(feature = "extension")]
mod extension;
pub mod motion;
pub mod state;
pub mod watchdogs;

use cycle::Cycle;
use state::{Action, Contacts, State};
use std::collections::VecDeque;
use watchdogs::{COUNT, DETECTOR, ELEVATOR, LOADS, Watchdogs};

// Internal discriminants, never exported as numeric Brunswick codes.
pub const P0: u8 = 100;
pub const EL: u8 = 101;
pub const EJ: u8 = 102;
pub const J1: u8 = 103;
pub const J2: u8 = 104;
pub const BA: u8 = 105;
pub const PF: u8 = 106;

pub fn display(code: u8) -> String {
    match code {
        P0 => "P0",
        EL => "EL",
        EJ => "EJ",
        J1 => "J1",
        J2 => "J2",
        BA => "BA",
        PF => "PF",
        1..=10 | 50..=67 | 70..=76 | 90..=95 => return format!("{code:02}"),
        _ => "",
    }
    .to_owned()
}

#[derive(Debug, Clone, Copy, Default)]
pub struct Signals {
    pub oor_at_b: bool,
    pub ts1: bool,
    pub ts2: bool,
    pub overload: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Entry {
    pub clock_ms: u64,
    pub state: State,
    pub indication: u8,
}

#[derive(Default, Clone, Debug, PartialEq, Eq)]
pub struct Lane {
    pub state: State,
    pub cycle: Cycle,
    pub timers: Watchdogs,
    pub clock_ms: u64,
    pub history: VecDeque<Entry>,
    last_reading: u8,
}

impl Lane {
    pub fn advance(&mut self, ms: u32) -> bool {
        self.clock_ms = self.clock_ms.saturating_add(ms as u64);
        self.timers.advance(ms)
    }

    /// Relay outputs for a requested measured stroke. Bits 0/1 are power
    /// and CCW. A reverse request can change the table feed only.
    pub fn drive_relays(&self, axis: u8, reverse: bool) -> u8 {
        let enabled = matches!(
            self.state,
            State::Running
                | State::Diagnostics
                | State::WaitingForBall
                | State::ReadyToSweep
                | State::TableLowered
                | State::TableHome
        );
        if !enabled {
            return 0;
        }
        match axis {
            motion::DETECT | motion::SET => {
                1 | (u8::from((axis == motion::DETECT) != reverse) << 1)
            }
            motion::SWEEP | motion::LIFT if !reverse => 1,
            _ => 0,
        }
    }

    pub fn distributor_on(&self) -> bool {
        self.state == State::Running
    }

    // Simultaneous faults use stable registry precedence. There is no
    // scenario, probability, requested display or repair input to this function.
    pub fn diagnose(&mut self, s: Signals) -> u8 {
        self.last_reading = self.cycle.fault(s.oor_at_b).unwrap_or_else(|| {
            if self.timers.tripped(DETECTOR) {
                50 + self.timers.missed % 10
            } else if let Some(i) = (0..LOADS).find(|&i| self.timers.tripped(i)) {
                1 + i as u8
            } else if self.timers.tripped(COUNT) {
                EL
            } else if self.timers.tripped(ELEVATOR) {
                EJ
            } else if s.ts1 {
                J1
            } else if s.ts2 {
                J2
            } else if s.overload {
                BA
            } else {
                0
            }
        });
        self.last_reading
    }

    pub fn transition(&mut self, action: Action, contacts: Contacts) -> Option<State> {
        self.state = self.state.next(action, contacts)?;
        let indication = match self.state {
            State::PowerFailure => PF,
            State::Invalid(row) => 90 + row,
            State::Fault => self.last_reading,
            _ => 0,
        };
        if !matches!(action, Action::Reset) {
            if self.history.len() == 256 {
                self.history.pop_front();
            }
            self.history.push_back(Entry {
                clock_ms: self.clock_ms,
                state: self.state,
                indication,
            });
        }
        Some(self.state)
    }
}

impl Lane {
    /// Policy for testing a repaired mechanism under drive. The procedure
    /// validator handles isolation and tools. Here the CPU only sees the
    /// quality of the sample and whether a live EC edge is still needed.
    pub fn needs_live_test(
        &self,
        retry: bool,
        ec: bool,
        sample_ok: bool,
        checks_pass: bool,
    ) -> bool {
        if self.timers.timing == watchdogs::Timing::Manual {
            ec || !sample_ok || !checks_pass
        } else {
            retry && (!sample_ok || !checks_pass)
        }
    }
}
