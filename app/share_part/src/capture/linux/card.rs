//! An encoder of the graphics card. card.cc does the work.

use std::ptr::{self, NonNull};
use std::slice;
use std::time::Duration;

use crate::capture::number_of;
use crate::protocol::{Encoder, Format};

// As in card.cc.
const YES: i32 = 0;
const NOT_NOW: i32 = 1;

#[repr(C)]
struct RawWanted {
    encoder: i32,
    width: i32,
    height: i32,
    frame_rate: i32,
    kbps: i32,
    preset: i32,
    format: i32,
}

#[repr(C)]
struct RawPlanes {
    y: *mut u8,
    uv: *mut u8,
    y_stride: i32,
    uv_stride: i32,
}

#[repr(C)]
struct RawFrame {
    data: *const u8,
    length: usize,
    time: i64,
}

#[repr(C)]
struct RawCard {
    _private: [u8; 0],
}

unsafe extern "C" {
    fn null9_card_open(wanted: *const RawWanted) -> *mut RawCard;
    fn null9_card_close(card: *mut RawCard);
    fn null9_card_target(card: *mut RawCard, planes: *mut RawPlanes) -> i32;
    fn null9_card_send(card: *mut RawCard, time: i64, is_key: bool) -> i32;
    fn null9_card_take(card: *mut RawCard, patience_us: i64, frame: *mut RawFrame) -> i32;
    fn null9_card_bitrate(card: *mut RawCard, kbps: i32) -> i32;
}

/// The encoder does not work any more. Only drop it.
#[derive(Debug, PartialEq)]
pub struct Failed;

/// What to encode. Both lengths are even.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Shape {
    pub size: (u32, u32),
    pub frame_rate: u32,
    pub format: Format,
}

/// Where to write a picture, as NV12.
pub struct Planes<'a> {
    pub y: &'a mut [u8],
    pub y_stride: u32,
    pub uv: &'a mut [u8],
    pub uv_stride: u32,
}

/// What encodes. The tests use a made-up one.
pub trait Card: Sized {
    /// `encoder` is one of a graphics card. None if it does not work here.
    fn open(encoder: Encoder, shape: Shape, kbps: u32, preset: u8) -> Option<Self>;

    /// Encodes what `draw` writes. False if the encoder can't keep up, and then the
    /// picture is left out.
    fn send(&mut self, time: i64, is_key: bool, draw: impl FnOnce(Planes)) -> Result<bool, Failed>;

    /// Gives the next frame that is done, with its time.
    fn take(&mut self, patience: Duration) -> Result<Option<(&[u8], i64)>, Failed>;

    /// False if it can't change that while it runs.
    fn set_bitrate(&mut self, kbps: u32) -> Result<bool, Failed>;
}

/// One from the driver.
pub struct DriverCard {
    raw: NonNull<RawCard>,
    height: u32,
}

// SAFETY: an encoder can be used from any thread, as long as it is one at a time. Only a borrow
// that nobody shares lets anyone use it here.
unsafe impl Send for DriverCard {}

fn number(value: u32) -> i32 {
    value.try_into().unwrap_or(i32::MAX)
}

fn answer(raw: i32) -> Result<bool, Failed> {
    match raw {
        YES => Ok(true),
        NOT_NOW => Ok(false),
        _ => Err(Failed),
    }
}

impl Card for DriverCard {
    fn open(encoder: Encoder, shape: Shape, kbps: u32, preset: u8) -> Option<Self> {
        let wanted = RawWanted {
            encoder: match encoder {
                Encoder::Nvenc => 1,
                Encoder::Card => 2,
                Encoder::Automatic | Encoder::Processor => return None,
            },
            width: number(shape.size.0),
            height: number(shape.size.1),
            frame_rate: number(shape.frame_rate),
            kbps: number(kbps),
            preset: preset.into(),
            format: number_of(shape.format),
        };
        // SAFETY: it only reads the settings, before it returns.
        let raw = NonNull::new(unsafe { null9_card_open(&raw const wanted) })?;
        Some(Self { raw, height: shape.size.1 })
    }

    fn send(&mut self, time: i64, is_key: bool, draw: impl FnOnce(Planes)) -> Result<bool, Failed> {
        let mut planes =
            RawPlanes { y: ptr::null_mut(), uv: ptr::null_mut(), y_stride: 0, uv_stride: 0 };
        // SAFETY: the card is open, and it only writes the planes before it returns.
        if !answer(unsafe { null9_card_target(self.raw.as_ptr(), &raw mut planes) })? {
            return Ok(false);
        }
        let y_stride = planes.y_stride.unsigned_abs();
        let uv_stride = planes.uv_stride.unsigned_abs();
        // SAFETY: the encoder made room for a picture of this height, which nobody else uses
        // until it is sent. The planes don't overlap.
        let (y, uv) = unsafe {
            (
                slice::from_raw_parts_mut(planes.y, y_stride as usize * self.height as usize),
                slice::from_raw_parts_mut(
                    planes.uv,
                    uv_stride as usize * (self.height / 2) as usize,
                ),
            )
        };
        draw(Planes { y, y_stride, uv, uv_stride });
        // SAFETY: the card is open, and the slices are gone.
        answer(unsafe { null9_card_send(self.raw.as_ptr(), time, is_key) })
    }

    fn take(&mut self, patience: Duration) -> Result<Option<(&[u8], i64)>, Failed> {
        let mut frame = RawFrame { data: ptr::null(), length: 0, time: 0 };
        let patience = patience.as_micros().try_into().unwrap_or(i64::MAX);
        // SAFETY: the card is open, and it only writes the frame before it returns.
        if !answer(unsafe { null9_card_take(self.raw.as_ptr(), patience, &raw mut frame) })? {
            return Ok(None);
        }
        if frame.length == 0 {
            return Err(Failed);
        }
        // SAFETY: there are that many bytes until the next call, and we stay borrowed until then.
        Ok(Some((unsafe { slice::from_raw_parts(frame.data, frame.length) }, frame.time)))
    }

    fn set_bitrate(&mut self, kbps: u32) -> Result<bool, Failed> {
        // SAFETY: the card is open.
        answer(unsafe { null9_card_bitrate(self.raw.as_ptr(), number(kbps)) })
    }
}

impl Drop for DriverCard {
    fn drop(&mut self) {
        // SAFETY: it is open, and nothing uses it any more.
        unsafe { null9_card_close(self.raw.as_ptr()) }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::rebuild::Rebuilder;

    /// GitHub's machines have no graphics card, so there this only tries to open one.
    #[test]
    fn encodes_wherever_there_is_a_card() {
        for encoder in [Encoder::Nvenc, Encoder::Card] {
            for format in [Format::H264, Format::H265, Format::Av1] {
                let shape = Shape { size: (640, 362), frame_rate: 60, format };
                let Some(mut card) = DriverCard::open(encoder, shape, 4000, 5) else {
                    println!("There is no {encoder:?} for {format:?}.");
                    continue;
                };
                assert_eq!(card.set_bitrate(3000), Ok(true));
                let mut rebuilder = Rebuilder::new(format);
                for i in 0..20 {
                    let sent = card.send(i * 1000, i == 9, |planes| {
                        planes.y.fill(50 + u8::try_from(i).unwrap());
                        planes.uv.fill(128);
                    });
                    assert_eq!(sent, Ok(true));
                    let (data, time) = card.take(Duration::from_secs(2)).unwrap().unwrap();
                    assert_eq!(time, i * 1000);
                    let frame = rebuilder.rebuild(data).ok().flatten().unwrap();
                    assert_eq!(frame.is_key, i == 0 || i == 9);
                }
                assert_eq!(card.take(Duration::ZERO), Ok(None));
            }
        }
    }
}
