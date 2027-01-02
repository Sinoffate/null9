//! What of the screen may go out, if the person who shares chose only a part of it.
//!
//! They draw a frame on a picture of their screen. Nothing from outside it may ever leave this
//! computer, so whenever we can't be sure where the frame is, nothing goes out.

use livekit::webrtc::prelude::{I420Buffer, VideoBuffer};
use serde::Deserialize;

use crate::cover::copy;
use crate::zoom::Pixels;

/// Larger than any screen. Sums of two such numbers still fit.
const LONGEST: u32 = 1 << 16;

/// A part of a screen of a certain size, in its pixels.
#[derive(Clone, Copy, Debug, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Area {
    pub left: u32,
    pub top: u32,
    pub width: u32,
    pub height: u32,
    /// The width and height of the screen that the person saw when they drew the frame. On a screen of
    /// another size, it would be somewhere else.
    pub of: (u32, u32),
}

impl Area {
    /// Two pixels share one color across and down. If an edge were between them, the color of a
    /// pixel outside would get in.
    pub fn makes_sense(self) -> bool {
        let Self { left, top, width, height, of } = self;
        let is_in = |from: u32, length: u32, whole: u32| {
            [from, length].iter().all(|number| *number <= LONGEST && number.is_multiple_of(2))
                // An encoder can't make a picture smaller than this.
                && length >= 16
                && from + length <= whole
        };
        is_in(left, width, of.0) && is_in(top, height, of.1)
    }

    pub fn size(self) -> (u32, u32) {
        (self.width, self.height)
    }
}

/// How much of what is captured may go out.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub enum Scope {
    /// All of it. The person chose that.
    #[default]
    Whole,
    /// Nothing, because the person has not drawn the frame yet, or the screen changed.
    Nothing,
    /// Only this.
    Part(Area),
}

impl Scope {
    /// What may go out of a picture of this size. Everything that captures has to ask this for
    /// each picture, because the screen can change at any time.
    pub fn within(self, size: (u32, u32)) -> Option<Pixels> {
        match self {
            Self::Whole => Some(Pixels { left: 0, top: 0, size }),
            Self::Part(area) if area.of == size => {
                Some(Pixels { left: area.left, top: area.top, size: area.size() })
            }
            Self::Part(_) | Self::Nothing => None,
        }
    }

    /// What may go out of this picture, and nothing else in it.
    pub fn cut(self, picture: I420Buffer) -> Option<I420Buffer> {
        let size = (picture.width(), picture.height());
        let part = self.within(size)?;
        if part.size == size {
            return Some(picture);
        }
        let mut cut = I420Buffer::new(part.size.0, part.size.1);
        let (from, strides) = (picture.data(), picture.strides());
        let (to_strides, to) = (cut.strides(), cut.data_mut());
        for (from, stride, to, to_stride, scale) in [
            (from.0, strides.0, to.0, to_strides.0, 1),
            (from.1, strides.1, to.1, to_strides.1, 2),
            (from.2, strides.2, to.2, to_strides.2, 2),
        ] {
            let (left, top) = (part.left / scale, part.top / scale);
            let from = &from[(top * stride + left) as usize..];
            copy(from, stride, to, to_stride, (0, 0), (part.size.0 / scale, part.size.1 / scale));
        }
        Some(cut)
    }

    /// Where a point of the whole screen is in what goes out, if it is in there. Both count from
    /// 0 to 1 across and down.
    pub fn place(self, (across, down): (f64, f64)) -> Option<(f64, f64)> {
        let Self::Part(area) = self else { return Some((across, down)) };
        let of = |at: f64, from: u32, length: u32, whole: u32| {
            let at = (at * f64::from(whole) - f64::from(from)) / f64::from(length);
            (0.0..=1.0).contains(&at).then_some(at)
        };
        Some((
            of(across, area.left, area.width, area.of.0)?,
            of(down, area.top, area.height, area.of.1)?,
        ))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const AREA: Area = Area { left: 320, top: 180, width: 1280, height: 720, of: (1920, 1080) };

    #[test]
    fn is_even_and_inside_the_screen() {
        assert!(AREA.makes_sense());
        assert!(Area { left: 640, top: 360, ..AREA }.makes_sense());
        // The screen itself can have any size.
        assert!(Area { of: (1601, 901), ..AREA }.makes_sense());
        for wrong in [
            Area { left: 321, ..AREA },
            Area { top: 181, ..AREA },
            Area { width: 1279, ..AREA },
            Area { height: 719, ..AREA },
            Area { left: 642, ..AREA },
            Area { top: 362, ..AREA },
            Area { width: 0, ..AREA },
            Area { height: 14, ..AREA },
            Area { left: u32::MAX - 1, ..AREA },
            Area { width: u32::MAX - 1, of: (u32::MAX, u32::MAX), ..AREA },
        ] {
            assert!(!wrong.makes_sense(), "{wrong:?}");
        }
    }

    #[test]
    fn lets_nothing_out_of_a_screen_of_another_size() {
        let size = (1920, 1080);
        let all = Pixels { left: 0, top: 0, size };
        assert_eq!(Scope::Whole.within(size), Some(all));
        assert_eq!(Scope::Nothing.within(size), None);
        let part = Pixels { left: 320, top: 180, size: (1280, 720) };
        assert_eq!(Scope::Part(AREA).within(size), Some(part));
        for other in [(1920, 1200), (2560, 1080), (1080, 1920), (1280, 720)] {
            assert_eq!(Scope::Part(AREA).within(other), None);
        }
    }

    #[test]
    fn cuts_out_every_dot_of_it_and_no_other() {
        let area = Area { left: 14, top: 6, width: 32, height: 18, of: (61, 35) };
        let mut picture = I420Buffer::new(61, 35);
        let strides = picture.strides();
        let (y, u, v) = picture.data_mut();
        [&mut *y, &mut *u, &mut *v].into_iter().for_each(|plane| plane.fill(255));
        for (plane, stride, scale) in [(y, strides.0, 1), (u, strides.1, 2), (v, strides.2, 2)] {
            for down in 6 / scale..24 / scale {
                for across in 14 / scale..46 / scale {
                    plane[(down * stride + across) as usize] = (down + across) as u8;
                }
            }
        }
        let cut = Scope::Part(area).cut(picture).unwrap();
        assert_eq!((cut.width(), cut.height()), (32, 18));
        let (strides, planes) = (cut.strides(), cut.data());
        for (plane, stride, scale) in
            [(planes.0, strides.0, 1), (planes.1, strides.1, 2), (planes.2, strides.2, 2)]
        {
            for down in 0..18 / scale {
                for across in 0..32 / scale {
                    let expected = (down + 6 / scale + across + 14 / scale) as u8;
                    assert_eq!(plane[(down * stride + across) as usize], expected);
                }
            }
        }
        assert!(Scope::Part(area).cut(I420Buffer::new(61, 36)).is_none());
        assert!(Scope::Nothing.cut(I420Buffer::new(61, 35)).is_none());
    }

    #[test]
    fn knows_where_the_mouse_is_in_it() {
        assert_eq!(Scope::Whole.place((0.2, 0.9)), Some((0.2, 0.9)));
        let (across, down) = Scope::Part(AREA).place((0.5, 0.5)).unwrap();
        assert!((across - 0.5).abs() < 1e-9 && (down - 0.5).abs() < 1e-9);
        for outside in [(0.1, 0.5), (0.9, 0.5), (0.5, 0.1), (0.5, 0.9)] {
            assert_eq!(Scope::Part(AREA).place(outside), None);
        }
    }
}
