//! Draws the mouse. The desktop sends it beside the picture, because zooming has to know where
//! it is. Then it is missing in the picture itself.

use livekit::webrtc::desktop_capturer::MouseLooks;

use crate::cover::bytes_of;
use crate::zoom::Pixels;

/// The mouse as the desktop last told of it.
#[derive(Default)]
pub struct Mouse {
    looks: Option<MouseLooks>,
    /// The pixel that it points at. Nothing while it is hidden or somewhere else.
    place: Option<(i32, i32)>,
}

impl Mouse {
    /// Takes in what the capture knows. It tells of the looks only when they change.
    pub fn is_now(&mut self, place: Option<(i32, i32)>, looks: Option<MouseLooks>) {
        if let Some(looks) = looks {
            // Some desktops hide the mouse with a picture that shows nothing. One that isn't as long
            // as its size says would be read beyond its end.
            let (width, height) = looks.size;
            let is_whole = looks.pixels.len() as u64 == u64::from(width) * u64::from(height) * 4;
            let is_seen = is_whole && looks.pixels.iter().any(|value| *value != 0);
            self.looks = is_seen.then_some(looks);
        }
        self.place = place.filter(|_| self.looks.is_some());
    }

    /// Where it is in this part of the picture, from 0 to 1, if it is in there.
    pub fn place_in(&self, part: Pixels) -> Option<(f64, f64)> {
        let (x, y) = self.place?;
        let (width, height) = part.size;
        let of = |at: i32, from: u32, length: u32| {
            let at = at.checked_sub_unsigned(from)?;
            let at = u32::try_from(at).ok().filter(|at| *at < length)?;
            Some((f64::from(at) + 0.5) / f64::from(length))
        };
        Some((of(x, part.left, width)?, of(y, part.top, height)?))
    }

    /// What to draw on a picture that begins at this pixel of the captured one.
    pub fn from(&self, (left, top): (u32, u32)) -> Option<Drawn<'_>> {
        let ((x, y), looks) = (self.place?, self.looks.as_ref()?);
        let left = x.checked_sub(looks.tip.0)?.checked_sub_unsigned(left)?;
        let top = y.checked_sub(looks.tip.1)?.checked_sub_unsigned(top)?;
        Some(Drawn { looks, left, top })
    }
}

/// A mouse, and where its picture begins.
#[derive(Clone, Copy)]
pub struct Drawn<'a> {
    looks: &'a MouseLooks,
    left: i32,
    top: i32,
}

/// A piece of a picture with the mouse drawn on it. It begins at an even pixel, because two pixels
/// share one color in what goes out.
pub struct Piece {
    pub left: u32,
    pub top: u32,
    pub size: (u32, u32),
    /// Without gaps, blue first.
    pub data: Vec<u8>,
}

impl Drawn<'_> {
    /// The piece of this picture that the mouse is on. Nothing if it is outside.
    pub fn on(self, data: &[u8], stride: u32, size: (u32, u32)) -> Option<Piece> {
        let ends = |from: i32, length: u32, most: u32| {
            let end = u32::try_from(from.checked_add_unsigned(length)?).ok()?;
            let (from, end) = (u32::try_from(from).unwrap_or(0) & !1, end.next_multiple_of(2));
            let end = end.min(most);
            (from < end).then_some((from, end))
        };
        let (left, right) = ends(self.left, self.looks.size.0, size.0)?;
        let (top, bottom) = ends(self.top, self.looks.size.1, size.1)?;
        let size = (right - left, bottom - top);
        let mut piece = Vec::with_capacity(bytes_of(size));
        for y in top..bottom {
            let from = y as usize * stride as usize + left as usize * 4;
            piece.extend_from_slice(&data[from..][..size.0 as usize * 4]);
            let to = piece.len() - size.0 as usize * 4;
            self.blend(y, left, &mut piece[to..]);
        }
        Some(Piece { left, top, size, data: piece })
    }

    /// Draws its line that falls on line `y` of the picture. `line` is that one, from `left` on.
    fn blend(self, y: u32, left: u32, line: &mut [u8]) {
        let (across, down) = self.looks.size;
        let Ok(row) = u32::try_from(i64::from(y) - i64::from(self.top)) else { return };
        if row >= down {
            return;
        }
        let row = &self.looks.pixels[bytes_of((across, row))..][..across as usize * 4];
        // Either the mouse or the line begins first.
        let apart = i64::from(self.left) - i64::from(left);
        let skip = |pixels: i64| usize::try_from(pixels).unwrap_or(0);
        let pixels = row.as_chunks::<4>().0.iter().skip(skip(-apart));
        for (mouse, pixel) in pixels.zip(line.as_chunks_mut::<4>().0.iter_mut().skip(skip(apart))) {
            let rest = 255 - u32::from(mouse[3]);
            for (value, to) in mouse.iter().zip(pixel) {
                let behind = (u32::from(*to) * rest + 127) / 255;
                *to = u8::try_from(u32::from(*value) + behind).unwrap_or(255);
            }
        }
    }
}

#[cfg(test)]
pub(super) mod tests {
    use super::*;

    /// A mouse of this size in one color: blue, green, red, and how solid it is.
    pub fn looks(size: (u32, u32), tip: (i32, i32), color: [u8; 4]) -> MouseLooks {
        MouseLooks { size, tip, pixels: color.repeat((size.0 * size.1) as usize) }
    }

    fn at(place: (i32, i32), looks: MouseLooks) -> Mouse {
        let mut mouse = Mouse::default();
        mouse.is_now(Some(place), Some(looks));
        mouse
    }

    const SOLID: [u8; 4] = [10, 20, 30, 255];

    /// Draws it on a gray picture, and gives the pixels that are not gray any more.
    fn drawn(mouse: &Mouse, size: (u32, u32)) -> Vec<(u32, u32)> {
        // The lines are longer than the picture.
        let stride = size.0 * 4 + 12;
        let data = vec![100; stride as usize * size.1 as usize];
        let Some(piece) = mouse.from((0, 0)).and_then(|drawn| drawn.on(&data, stride, size)) else {
            return vec![];
        };
        assert_eq!((piece.left % 2, piece.top % 2), (0, 0));
        assert!(piece.left + piece.size.0 <= size.0 && piece.top + piece.size.1 <= size.1);
        assert_eq!(piece.data.len(), bytes_of(piece.size));
        let pixels =
            piece.data.as_chunks::<4>().0.iter().enumerate().filter(|(_, pixel)| pixel[0] != 100);
        let place = |at: usize| {
            let at = at as u32;
            (piece.left + at % piece.size.0, piece.top + at / piece.size.0)
        };
        pixels.map(|(at, _)| place(at)).collect()
    }

    #[test]
    fn draws_the_tip_where_the_mouse_points() {
        let mouse = at((21, 11), looks((3, 2), (1, 1), SOLID));
        let expected = [(20, 10), (21, 10), (22, 10), (20, 11), (21, 11), (22, 11)];
        assert_eq!(drawn(&mouse, (41, 31)), expected);
    }

    #[test]
    fn draws_what_fits_at_every_edge() {
        let looks = || looks((4, 4), (2, 2), SOLID);
        assert_eq!(drawn(&at((0, 0), looks()), (41, 31)), [(0, 0), (1, 0), (0, 1), (1, 1)]);
        assert_eq!(
            drawn(&at((40, 30), looks()), (41, 31)),
            [
                (38, 28),
                (39, 28),
                (40, 28),
                (38, 29),
                (39, 29),
                (40, 29),
                (38, 30),
                (39, 30),
                (40, 30)
            ]
        );
        for outside in [(-3, 5), (5, -3), (43, 5), (5, 33), (i32::MIN, i32::MAX)] {
            assert_eq!(drawn(&at(outside, looks()), (41, 31)), []);
        }
    }

    #[test]
    fn lets_the_picture_through_where_the_mouse_is_not_solid() {
        // Half a white, multiplied already, and a shadow.
        for (color, value) in [([128, 128, 128, 128], 178), ([0, 0, 0, 51], 80), (SOLID, 10)] {
            let mouse = at((0, 0), looks((1, 1), (0, 0), color));
            let piece = mouse.from((0, 0)).unwrap().on(&[100; 16], 8, (2, 2)).unwrap();
            assert_eq!(piece.data[0], value);
            assert_eq!(piece.data[4..], [100; 12]);
        }
    }

    #[test]
    fn counts_from_the_part_that_goes_out() {
        let mouse = at((21, 11), looks((1, 1), (0, 0), SOLID));
        let piece = mouse.from((20, 10)).unwrap().on(&[100; 16], 8, (2, 2)).unwrap();
        assert_eq!(piece.data[12..], [10, 20, 30, 255]);
        assert!(mouse.from((22, 10)).unwrap().on(&[100; 16], 8, (2, 2)).is_none());
    }

    #[test]
    fn is_nowhere_while_it_can_not_be_seen() {
        let size = Pixels { left: 0, top: 0, size: (200, 100) };
        let mut mouse = at((20, 50), looks((8, 8), (0, 0), SOLID));
        assert_eq!(mouse.place_in(size), Some((0.1025, 0.505)));
        mouse.is_now(Some((199, 99)), None);
        assert!(mouse.place_in(size).is_some() && mouse.from((0, 0)).is_some());
        // Seen from a part, it is somewhere else.
        mouse.is_now(Some((120, 60)), None);
        let part = Pixels { left: 100, top: 50, size: (40, 20) };
        assert_eq!(mouse.place_in(part), Some((0.5125, 0.525)));
        for outside in [(99, 60), (140, 60), (120, 49), (120, 70)] {
            mouse.is_now(Some(outside), None);
            assert_eq!(mouse.place_in(part), None);
        }
        for outside in [(200, 50), (20, 100), (-1, 50)] {
            mouse.is_now(Some(outside), None);
            assert_eq!(mouse.place_in(size), None);
        }
        mouse.is_now(None, None);
        assert!(mouse.place_in(size).is_none() && mouse.from((0, 0)).is_none());
        // A game hides it with a picture that shows nothing, and it stays hidden.
        mouse.is_now(Some((20, 50)), Some(looks((8, 8), (0, 0), [0; 4])));
        mouse.is_now(Some((21, 50)), None);
        assert!(mouse.place_in(size).is_none() && mouse.from((0, 0)).is_none());
        mouse.is_now(Some((21, 50)), Some(looks((8, 8), (0, 0), SOLID)));
        assert!(mouse.place_in(size).is_some());
    }

    #[test]
    fn is_not_drawn_from_too_few_pixels() {
        let short = MouseLooks { size: (8, 9), ..looks((8, 8), (0, 0), SOLID) };
        assert!(at((20, 50), short).from((0, 0)).is_none());
    }
}
