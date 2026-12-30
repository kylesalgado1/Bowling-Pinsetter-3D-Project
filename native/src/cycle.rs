//! Contacts in NexgenCycle.CONTACTS order A, B, C, D, SM, G, ST, OOR.
//! The first failed edge survives until a new test stroke. A missing OOR
//! is sampled separately at B (P0), never treated as an invented code 77.
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
pub struct Cycle {
    pub failed: Option<(u8, bool)>,
}

impl Cycle {
    /// OSM 1-14 five-pin repeat (L R L L R). The rig starts on the
    /// last position so its first command moves the idle fin to the right.
    pub fn shark_right(pins_passed: i64) -> bool {
        pins_passed > 0 && matches!(pins_passed % 5, 1 | 3)
    }

    /// Normalized measured travel, per mille. These windows describe the
    /// game's rig and are not Brunswick cam dwell specifications.
    pub fn stroke_contacts(excursion: i32, endpoint: i32) -> u8 {
        u8::from(excursion > 20)
            | (u8::from(endpoint <= 20) << 1)
            | (u8::from(excursion >= 980) << 2)
            | (u8::from(endpoint >= 980) << 3)
            | (u8::from(excursion >= 600) << 4)
            | (u8::from(excursion >= 600 && endpoint <= 600) << 5)
    }

    pub fn sample(&mut self, index: u8, expected: bool, closed: bool) -> bool {
        if index > 7 || expected == closed {
            return false;
        }
        self.failed.get_or_insert((index, expected));
        true
    }

    pub fn fault(&self, oor_at_b: bool) -> Option<u8> {
        match self.failed {
            Some((7, true)) => Some(super::P0),
            Some((index, true)) => Some(70 + index),
            Some((index, false)) => Some(60 + index),
            None if oor_at_b => Some(super::P0),
            None => None,
        }
    }
}

/// Virtual cycle planning. The deck supplies a standing mask and, after
/// pickup, the subset physically captured. A lost grip requires fresh pins.
#[derive(Debug, PartialEq, Eq)]
pub enum Detection {
    Skip,
    CheckEmpty,
    Lift,
}

impl Detection {
    pub fn plan(mask: u16, manual_set: bool, detect_first: bool, gutter: bool) -> Self {
        if gutter || (!manual_set && mask != 0 && mask != 1023) {
            Self::Lift
        } else if detect_first {
            Self::CheckEmpty
        } else {
            Self::Skip
        }
    }

    pub fn can_respot(lift: bool, desired: u16, gripped: u16) -> bool {
        lift && desired & !gripped == 0
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shark_uses_six_left_and_four_right_stations() {
        assert!(!Cycle::shark_right(0));
        let pattern = [false, true, false, false, true];
        for cycle in 0..10 {
            assert_eq!(
                pattern,
                std::array::from_fn(|i| Cycle::shark_right(2 + 5 * cycle + i as i64))
            );
        }
    }

    #[test]
    fn inferred_windows_are_inclusive() {
        for (distance, end, bits) in [
            (20, 20, 2),
            (21, 21, 1),
            (599, 0, 3),
            (600, 600, 49),
            (979, 601, 17),
            (980, 980, 29),
            (1000, 0, 55),
        ] {
            assert_eq!(Cycle::stroke_contacts(distance, end), bits);
        }
    }
}
