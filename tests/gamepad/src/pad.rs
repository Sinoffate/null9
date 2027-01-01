//! The made-up gamepad, through the Linux kernel's `uinput`.

use std::fs::File;
use std::io::{self, Write};
use std::os::fd::AsRawFd;

use crate::message::{DOWN, LEFT, RIGHT, State, UP};

// From linux/input-event-codes.h and linux/uinput.h.
const EV_SYN: u16 = 0;
const EV_KEY: u16 = 1;
const EV_ABS: u16 = 3;
const BUS_VIRTUAL: u16 = 6;
const HAT_ACROSS: u16 = 0x10;
const HAT_DOWN: u16 = 0x11;
const TRIGGERS: [u16; 2] = [0x02, 0x05];
const STICKS: [u16; 4] = [0x00, 0x01, 0x03, 0x04];
const UI_DEV_CREATE: libc::Ioctl = libc::_IO(b'U' as u32, 1);
const UI_DEV_SETUP: libc::Ioctl = libc::_IOW::<libc::uinput_setup>(b'U' as u32, 3);
const UI_ABS_SETUP: libc::Ioctl = libc::_IOW::<libc::uinput_abs_setup>(b'U' as u32, 4);
const UI_SET_EVBIT: libc::Ioctl = libc::_IOW::<libc::c_int>(b'U' as u32, 100);
const UI_SET_KEYBIT: libc::Ioctl = libc::_IOW::<libc::c_int>(b'U' as u32, 101);

/// A, B, X, Y, left and right shoulder, back, start, left and right stick pressed in.
///
/// X is `BTN_NORTH` and Y is `BTN_WEST`, as Linux's own driver for Xbox gamepads has it and SDL
/// expects it. The middle button is left out on purpose, because Steam opens its windows with it.
pub const BUTTONS: [u16; 10] =
    [0x130, 0x131, 0x133, 0x134, 0x136, 0x137, 0x13a, 0x13b, 0x13d, 0x13e];

const NAME: &[u8] = b"Null9 passed controller";
const EVENTS: usize = BUTTONS.len() + 2 + TRIGGERS.len() + STICKS.len() + 1;

pub struct Pad {
    uinput: File,
}

impl Pad {
    /// Everything about the gamepad is fixed here. Nothing in a message can change it.
    pub fn new(uinput: File) -> io::Result<Self> {
        set(&uinput, UI_SET_EVBIT, EV_KEY)?;
        for button in BUTTONS {
            set(&uinput, UI_SET_KEYBIT, button)?;
        }
        set(&uinput, UI_SET_EVBIT, EV_ABS)?;
        for hat in [HAT_ACROSS, HAT_DOWN] {
            axis(&uinput, hat, -1, 1)?;
        }
        for trigger in TRIGGERS {
            axis(&uinput, trigger, 0, 255)?;
        }
        for stick in STICKS {
            axis(&uinput, stick, -32767, 32767)?;
        }

        // SAFETY: the structure is only numbers, so all zeros are valid.
        let mut setup: libc::uinput_setup = unsafe { std::mem::zeroed() };
        setup.id.bustype = BUS_VIRTUAL;
        setup.id.version = 1;
        for (to, from) in setup.name.iter_mut().zip(NAME) {
            *to = *from as libc::c_char;
        }
        // SAFETY: UI_DEV_SETUP reads one `uinput_setup`, which lives through the call.
        check(unsafe { libc::ioctl(uinput.as_raw_fd(), UI_DEV_SETUP, &raw const setup) })?;
        // SAFETY: UI_DEV_CREATE takes nothing.
        check(unsafe { libc::ioctl(uinput.as_raw_fd(), UI_DEV_CREATE) })?;
        Ok(Self { uinput })
    }

    /// Shows one state to the games. The kernel passes on only what changed.
    pub fn show(&mut self, state: &State) -> io::Result<()> {
        self.uinput.write_all(&events(state))
    }
}

fn set(uinput: &File, what: libc::Ioctl, value: u16) -> io::Result<()> {
    // SAFETY: these two requests take a plain number.
    check(unsafe { libc::ioctl(uinput.as_raw_fd(), what, libc::c_int::from(value)) })
}

fn axis(uinput: &File, code: u16, minimum: i32, maximum: i32) -> io::Result<()> {
    // SAFETY: the structure is only numbers, so all zeros are valid.
    let mut setup: libc::uinput_abs_setup = unsafe { std::mem::zeroed() };
    setup.code = code;
    setup.absinfo.minimum = minimum;
    setup.absinfo.maximum = maximum;
    // SAFETY: UI_ABS_SETUP reads one `uinput_abs_setup`, which lives through the call.
    check(unsafe { libc::ioctl(uinput.as_raw_fd(), UI_ABS_SETUP, &raw const setup) })
}

fn check(result: libc::c_int) -> io::Result<()> {
    if result < 0 { Err(io::Error::last_os_error()) } else { Ok(()) }
}

/// The bytes of `struct input_event`, whose time the kernel fills in itself.
const EVENT: usize = size_of::<libc::input_event>();

fn events(state: &State) -> [u8; EVENTS * EVENT] {
    let held = |bit: u16| i32::from(state.buttons & bit != 0);
    let buttons = BUTTONS.iter().enumerate().map(|(i, code)| (EV_KEY, *code, held(1 << i)));
    let hats =
        [(EV_ABS, HAT_ACROSS, held(RIGHT) - held(LEFT)), (EV_ABS, HAT_DOWN, held(DOWN) - held(UP))];
    let triggers = TRIGGERS.iter().zip(state.triggers).map(|(c, v)| (EV_ABS, *c, v.into()));
    let sticks = STICKS.iter().zip(state.sticks).map(|(c, v)| (EV_ABS, *c, v.into()));
    let all = buttons.chain(hats).chain(triggers).chain(sticks).chain([(EV_SYN, 0, 0)]);

    let mut bytes = [0; EVENTS * EVENT];
    for (event, (kind, code, value)) in bytes.as_chunks_mut::<EVENT>().0.iter_mut().zip(all) {
        let end = &mut event[EVENT - 8..];
        end[..2].copy_from_slice(&u16::to_ne_bytes(kind));
        end[2..4].copy_from_slice(&code.to_ne_bytes());
        end[4..].copy_from_slice(&i32::to_ne_bytes(value));
    }
    bytes
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn has_no_key_of_a_keyboard_or_mouse() {
        // BTN_GAMEPAD to BTN_THUMBR. Keyboards end below, and mice are at 0x110 to 0x117.
        assert!(BUTTONS.iter().all(|code| (0x130..=0x13e).contains(code)));
    }

    #[test]
    fn a_resting_gamepad_lets_go_of_everything() {
        let bytes = events(&State::default());
        let values: Vec<_> = bytes.chunks(EVENT).map(|event| &event[EVENT - 4..]).collect();
        assert_eq!(values, vec![[0; 4]; EVENTS]);
        // The last one tells the games that the state is complete.
        assert_eq!(bytes[bytes.len() - 8..], [0; 8]);
        assert_ne!(bytes[bytes.len() - EVENT - 8..][..8], [0; 8]);
    }
}
