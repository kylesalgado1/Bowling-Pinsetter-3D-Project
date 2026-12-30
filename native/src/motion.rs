//! Inferred cam windows, per mille of integrated output-shaft travel.
//! Service 47-902735-000 pp. 2-4, 2-9, 2-12 and 4-11 establish order,
//! not the angular widths. The cam can turn while the table is on its limiter.
pub const DETECT: u8 = 0;
pub const SET: u8 = 1;
pub const SWEEP: u8 = 2;
pub const GUARD: u8 = 3;
pub const LIFT: u8 = 4;
const A: u16 = 1;
const B: u16 = 2;
const C: u16 = 4;
const D: u16 = 8;
const SM: u16 = 16;
const G: u16 = 32;
const OOR: u16 = 128;
const TONG_CHECK: u16 = 256;

/// A-D, SM, G and OOR use the CONTACTS bit order. Bit 8 asks for an
/// independent tong position check. Only contacts on this axis are valid.
pub fn contacts(axis: u8, phase: u16, travel: u16) -> u16 {
    match axis {
        DETECT | SET => {
            let mut result = if travel <= 20 { A } else { 0 };
            let detect = axis == DETECT;
            if detect && travel >= 980 {
                result |= OOR;
            }
            // Service 4-11. The tong solenoid releases at D on
            // detection and at B on the clockwise return.
            let tong_end = if detect { 540 } else { 730 };
            if phase >= tong_end {
                result |= TONG_CHECK;
            }
            result
                | match (detect, phase) {
                    (true, 420..460) | (false, 730..770) => B,
                    (_, 480..520) => C,
                    (true, 540..580) | (false, 230..270) => D,
                    _ => 0,
                }
        }
        SWEEP if travel <= 20 => SM,
        GUARD | LIFT if travel >= 980 => G,
        _ => 0,
    }
}

/// Low three bits select a contact. Bit 3 requests a closed sample.
/// A stopped shaft inside a window owes the opening edge, while a
/// stationary shaft between windows owes the next closing edge.
pub fn overdue(axis: u8, phase: u16, travel: u16) -> u8 {
    let mask = contacts(axis, phase, travel);
    match axis {
        SWEEP => {
            if mask & SM != 0 && phase < 500 {
                4
            } else {
                12
            }
        }
        GUARD => 13,
        LIFT => 5,
        _ if mask & A != 0 && phase < 500 => 0,
        _ if mask & B != 0 => 1,
        _ if mask & C != 0 => 2,
        _ if mask & D != 0 => 3,
        DETECT if phase < 420 => 9,
        SET if phase < 230 => 11,
        _ if phase < 480 => 10,
        DETECT if phase < 540 => 11,
        SET if phase < 730 => 9,
        _ => 8,
    }
}

/// 47-902735-000 pp. 2-13 and 2-14. A missed C is bounded by
/// 1.5 seconds of commanded reverse motion, excluding operator pauses.
pub fn reverse_complete(c_closed: bool, elapsed_ms: u16) -> bool {
    c_closed || elapsed_ms >= 1500
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_cam_edge_is_directional_and_inclusive_at_entry() {
        for (axis, windows) in [
            (DETECT, [(420, B), (480, C), (540, D)]),
            (SET, [(230, D), (480, C), (730, B)]),
        ] {
            for (start, bit) in windows {
                let index = bit.trailing_zeros() as u8;
                for (phase, closed) in [
                    (start - 1, false),
                    (start, true),
                    (start + 39, true),
                    (start + 40, false),
                ] {
                    assert_eq!(contacts(axis, phase, 1000) & bit != 0, closed);
                }
                assert_eq!(overdue(axis, start - 1, 1000), 8 + index);
                assert_eq!(overdue(axis, start, 1000), index);
            }
        }
    }

    #[test]
    fn reverse_stops_on_c_or_the_timer() {
        assert!(!reverse_complete(false, 1499));
        assert!(reverse_complete(false, 1500));
        assert!(reverse_complete(true, 0));
    }

    #[test]
    fn carrier_and_crank_are_independent() {
        assert_eq!(contacts(DETECT, 420, 800), B);
        assert_eq!(contacts(DETECT, 420, 980), OOR | B);
        assert_eq!(overdue(SET, 0, 0), 0);
        assert_eq!(overdue(SET, 850, 430), 8);
        assert_eq!(overdue(SWEEP, 0, 0), 4);
        assert_eq!(overdue(SWEEP, 500, 1000), 12);
        assert_eq!(overdue(LIFT, 50, 1000), 5);
        assert_eq!(contacts(GUARD, 999, 979), 0);
        assert_eq!(contacts(GUARD, 999, 980), G);
    }
}
