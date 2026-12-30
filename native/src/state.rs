//! Virtual CPU. State names and allowed transitions are checked against
//! data/machine_states.json at the integration boundary.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum State {
    #[default]
    Running,
    Fault,
    Stopped,
    Clearing,
    Invalid(u8),
    Diagnostics,
    Off,
    PowerFailure,
    // Registry phase labels are accepted in older initial-state snapshots.
    // They have no independent transitions in machine_states.json.
    WaitingForBall,
    ReadyToSweep,
    TableLowered,
    TableHome,
}

#[derive(Clone, Copy, Debug)]
pub enum Action {
    Fault,
    Stop,
    Clear,
    Reset,
    Run,
    Retry,
    RetryTs1,
    Contact,
    EnterDiagnostics,
    LeaveDiagnostics,
    PowerLost,
    PowerRestored,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Contacts {
    pub a: bool,
    pub g: bool,
    pub sm: bool,
    pub st: bool,
    pub ts1: bool,
    pub rear_stop: bool,
    pub interrupted: bool,
    pub resume_table: bool,
    pub resume_sweep: bool,
}

impl Contacts {
    /// 47-902735-000 p. 6-6, Table 6-2. Other poses have no 90-series code.
    pub fn invalid(self) -> Option<u8> {
        if self.sm || (self.a && self.g) {
            return None;
        }
        Some(u8::from(!self.a) + u8::from(self.g) + 3 * u8::from(!self.st))
    }
}

impl State {
    pub fn name(self) -> &'static str {
        match self {
            Self::Running => "running",
            Self::Stopped => "stopped_by_operator",
            Self::Fault => "stopped_fault",
            Self::Clearing => "clearing",
            Self::Diagnostics => "machine_cycling_diagnostics",
            Self::Off => "powered_off",
            Self::PowerFailure => "power_failure",
            Self::WaitingForBall => "waiting_for_ball",
            Self::ReadyToSweep => "ready_to_sweep",
            Self::TableLowered => "table_lowered",
            Self::TableHome => "table_home",
            Self::Invalid(i) => [
                "invalid_0",
                "invalid_1",
                "invalid_2",
                "invalid_3",
                "invalid_4",
                "invalid_5",
            ]
            .get(i as usize)
            .copied()
            .unwrap_or(""),
        }
    }

    pub fn parse(name: &str) -> Option<Self> {
        [
            Self::Running,
            Self::Stopped,
            Self::Fault,
            Self::Clearing,
            Self::Diagnostics,
            Self::Off,
            Self::PowerFailure,
            Self::WaitingForBall,
            Self::ReadyToSweep,
            Self::TableLowered,
            Self::TableHome,
        ]
        .into_iter()
        .chain((0..6).map(Self::Invalid))
        .find(|s| s.name() == name)
    }

    /// STOP/RUN acknowledgement of PF and physical interlocks are qualified
    /// by the input adapter. A key is never allowed to bypass the home guard.
    pub fn next(self, action: Action, c: Contacts) -> Option<Self> {
        match (self, action) {
            (
                Self::WaitingForBall | Self::ReadyToSweep | Self::TableLowered | Self::TableHome,
                _,
            ) => None,
            (Self::Off, Action::PowerLost) => None,
            (_, Action::PowerLost) => Some(Self::Off),
            (Self::Off, Action::PowerRestored) => Some(Self::PowerFailure),
            (Self::Running | Self::Diagnostics, Action::Fault) => Some(Self::Fault),
            (Self::Running, Action::Stop) => Some(Self::Stopped),
            (Self::Fault, Action::Stop | Action::Clear) => Some(Self::Clearing),
            (Self::Fault, Action::Reset) => Some(Self::Fault),
            (Self::Invalid(row), Action::Contact) if c.invalid() != Some(row) => {
                Some(Self::Clearing)
            }
            (Self::Stopped, Action::EnterDiagnostics) if !c.rear_stop => Some(Self::Diagnostics),
            (Self::Diagnostics, Action::LeaveDiagnostics) => Some(Self::Stopped),
            (Self::Fault, Action::RetryTs1) if c.ts1 => None,
            (Self::Fault, Action::Retry | Action::RetryTs1)
            | (
                Self::Clearing | Self::Stopped | Self::PowerFailure,
                Action::Run | Action::Retry | Action::RetryTs1,
            ) => {
                // Only the interrupted axis can be away from home. An unrelated
                // drive or invalid clearing pose still requires the normal guards.
                let resume =
                    !c.interrupted && ((c.resume_table && c.sm) || (c.resume_sweep && c.a));
                if (c.a && c.sm) || resume {
                    (!c.rear_stop).then_some(Self::Running)
                } else if self == Self::Clearing || c.interrupted {
                    c.invalid().map(Self::Invalid)
                } else {
                    None
                }
            }
            _ => None,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn all_restart_poses() {
        let mut observed = [0; 6];
        for bits in 0..16 {
            let c = Contacts {
                a: bits & 1 != 0,
                g: bits & 2 != 0,
                sm: bits & 4 != 0,
                st: bits & 8 != 0,
                ..Default::default()
            };
            match State::Clearing.next(Action::Run, c) {
                Some(State::Invalid(row)) => {
                    assert!(!c.sm);
                    observed[row as usize] += 1;
                }
                Some(State::Running) => assert!(c.sm && c.a),
                None => assert!(!c.sm && c.a && c.g || c.sm && !c.a),
                other => panic!("{other:?}"),
            }
        }
        assert_eq!(observed, [1; 6]);
    }
}
