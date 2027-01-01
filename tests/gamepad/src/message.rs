//! The only thing this program takes in: what a whole gamepad looks like at one moment.
//!
//! | Bytes | What |
//! | --- | --- |
//! | 0 | The version, always 1 |
//! | 1 and 2 | One bit for each button |
//! | 3 and 4 | Left and right trigger, 0 to 255 |
//! | 5 to 12 | Left stick across and down, right stick across and down, -32767 to 32767 |
//!
//! Numbers of two bytes start with the low one.

pub const SIZE: usize = 13;
const VERSION: u8 = 1;

// The first ten bits are the buttons in `pad::BUTTONS`, in that order.
pub const UP: u16 = 1 << 10;
pub const DOWN: u16 = 1 << 11;
pub const LEFT: u16 = 1 << 12;
pub const RIGHT: u16 = 1 << 13;
const ALL: u16 = (1 << 14) - 1;

/// The default is a gamepad that nobody touches.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct State {
    pub buttons: u16,
    pub triggers: [u8; 2],
    pub sticks: [i16; 4],
}

#[derive(Debug, PartialEq, Eq)]
pub enum Wrong {
    Size,
    Version,
    /// A button that does not exist.
    Button,
    /// Up with down, or left with right, which no real gamepad can do.
    Directions,
    Stick,
}

impl State {
    pub fn read(message: &[u8]) -> Result<Self, Wrong> {
        let message: &[u8; SIZE] = message.try_into().map_err(|_| Wrong::Size)?;
        let [version, low, high, left, right, sticks @ ..] = message;
        if *version != VERSION {
            return Err(Wrong::Version);
        }
        let buttons = u16::from_le_bytes([*low, *high]);
        if buttons & !ALL != 0 {
            return Err(Wrong::Button);
        }
        if buttons & (UP | DOWN) == UP | DOWN || buttons & (LEFT | RIGHT) == LEFT | RIGHT {
            return Err(Wrong::Directions);
        }
        let sticks: [i16; 4] =
            std::array::from_fn(|i| i16::from_le_bytes([sticks[2 * i], sticks[2 * i + 1]]));
        if sticks.contains(&i16::MIN) {
            return Err(Wrong::Stick);
        }
        Ok(Self { buttons, triggers: [*left, *right], sticks })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const RESTING: [u8; SIZE] = [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];

    fn with(changes: &[(usize, u8)]) -> [u8; SIZE] {
        let mut message = RESTING;
        for (at, value) in changes {
            message[*at] = *value;
        }
        message
    }

    #[test]
    fn reads_every_part() {
        assert_eq!(State::read(&RESTING), Ok(State::default()));
        let message = [1, 0x01, 0x04, 7, 255, 1, 0, 0xff, 0x7f, 0x01, 0x80, 0xff, 0xff];
        let state = State { buttons: 1 | UP, triggers: [7, 255], sticks: [1, 32767, -32767, -1] };
        assert_eq!(State::read(&message), Ok(state));
    }

    #[test]
    fn refuses_every_other_size() {
        for size in (0..64).filter(|size| *size != SIZE) {
            let mut message = vec![0; size];
            if let Some(first) = message.first_mut() {
                *first = 1;
            }
            assert_eq!(State::read(&message), Err(Wrong::Size), "{size}");
        }
    }

    #[test]
    fn refuses_every_other_version() {
        for version in (0..=255).filter(|version| *version != 1) {
            assert_eq!(State::read(&with(&[(0, version)])), Err(Wrong::Version));
        }
    }

    #[test]
    fn takes_only_buttons_that_a_real_gamepad_can_press() {
        for buttons in 0..=u16::MAX {
            let [low, high] = buttons.to_le_bytes();
            let opposed = [UP | DOWN, LEFT | RIGHT].iter().any(|both| buttons & both == *both);
            let expected = if buttons >= 1 << 14 {
                Err(Wrong::Button)
            } else if opposed {
                Err(Wrong::Directions)
            } else {
                Ok(State { buttons, ..State::default() })
            };
            assert_eq!(State::read(&with(&[(1, low), (2, high)])), expected);
        }
    }

    #[test]
    fn refuses_a_stick_beyond_its_edge() {
        for stick in 0..4 {
            assert_eq!(State::read(&with(&[(6 + 2 * stick, 0x80)])), Err(Wrong::Stick));
        }
    }
}
