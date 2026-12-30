//! GS service 47-902735-000, 6-5 and 6-8 through 6-12.
//! A latched request represents a physically empty holder. STOP resets
//! elapsed drive time, never the request. Only an observed load cancels it.
pub const LOADS: usize = 10;
pub const COUNT: usize = 10;
pub const ELEVATOR: usize = 11;
pub const DETECTOR: usize = 12;
const SLOTS: usize = 13;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Timing {
    #[default]
    Training,
    Manual,
}

#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
pub struct Inputs {
    pub running: bool,
    pub count_closed: bool,
    pub distributor_commanded: bool,
    /// First expected standing position with no switch change in enabled diagnostics.
    pub missed: u8,
    /// Bit zero is holder 1. Set bits have a confirmed closed contact.
    pub loaded: u16,
}

#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub struct Watchdogs {
    pub timing: Timing,
    pub requested: u16,
    pub missed: u8,
    armed: u16,
    elapsed: [u32; SLOTS],
}

impl Watchdogs {
    pub fn request(&mut self, spot: u8) {
        if (1..=10).contains(&spot) {
            self.requested |= 1 << (spot - 1);
        }
    }

    pub fn finish(&mut self, spot: u8) {
        if (1..=10).contains(&spot) {
            let idx = (spot - 1) as usize;
            self.requested &= !(1 << idx);
            self.armed &= !(1 << idx);
            self.elapsed[idx] = 0;
        }
    }

    pub fn sample(&mut self, inputs: Inputs) {
        self.requested &= !inputs.loaded;
        let missed = if inputs.missed <= 10 {
            inputs.missed
        } else {
            0
        };
        if self.missed != missed {
            self.elapsed[DETECTOR] = 0;
            self.missed = missed;
        }
        // Machine Cycling diagnostics has a separate enable from normal distribution.
        self.armed = u16::from(missed != 0) << DETECTOR;
        if inputs.running {
            self.armed |= self.requested
                | (u16::from(inputs.count_closed) << COUNT)
                | (u16::from(inputs.distributor_commanded) << ELEVATOR);
        }
        for i in 0..SLOTS {
            if !self.armed(i) {
                self.elapsed[i] = 0;
            }
        }
    }

    pub fn ec_pulse(&mut self, turning: bool) -> bool {
        if turning && self.armed(ELEVATOR) {
            self.elapsed[ELEVATOR] = 0;
            return true;
        }
        false
    }

    pub fn elapsed(&self, i: usize) -> u32 {
        self.elapsed.get(i).copied().unwrap_or(0)
    }

    pub fn armed(&self, i: usize) -> bool {
        i < SLOTS && self.armed & (1 << i) != 0
    }

    pub fn tripped(&self, i: usize) -> bool {
        self.armed(i) && self.elapsed[i] >= self.limit(i)
    }

    fn limit(&self, i: usize) -> u32 {
        match (i, self.timing) {
            (COUNT, _) => 5_000,
            (ELEVATOR, _) => 6_000,
            // No delay is specified for 50-59. Sample immediately in manual mode.
            (DETECTOR, Timing::Manual) => 0,
            (_, Timing::Manual) => 90_000,
            (_, Timing::Training) => 40_000,
        }
    }

    pub fn next_deadline(&self) -> Option<u32> {
        (0..SLOTS)
            .filter(|&i| self.armed(i) && !self.tripped(i))
            .map(|i| self.limit(i) - self.elapsed[i])
            .min()
    }

    /// The pair scheduler splits advances at the first deadline, then resamples.
    pub fn advance(&mut self, ms: u32) -> bool {
        let mut expired = false;
        for i in 0..SLOTS {
            if self.armed(i) && !self.tripped(i) {
                self.elapsed[i] = self.elapsed[i].saturating_add(ms).min(self.limit(i));
                expired |= self.tripped(i);
            }
        }
        expired
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn interrupted_load_and_contact_bounce_reset_only_their_own_time() {
        let mut w = Watchdogs::default();
        let mut input = Inputs {
            running: true,
            count_closed: true,
            ..Inputs::default()
        };
        w.request(4);
        w.sample(input);
        w.advance(4_999);
        assert_eq!(w.next_deadline(), Some(1));
        input.count_closed = false;
        w.sample(input);
        assert_eq!(w.elapsed(COUNT), 0);
        assert_eq!(w.elapsed(3), 4_999);
        input.running = false;
        w.sample(input);
        assert_eq!(w.requested, 8);
        assert_eq!(w.elapsed(3), 0);
        assert_eq!(w.next_deadline(), None);
    }
}
