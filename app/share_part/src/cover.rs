//! What viewers see instead of the screen while a share is covered. People call it the pause card.

use livekit::webrtc::native::yuv_helper;
use livekit::webrtc::prelude::{I420Buffer, VideoBuffer};

/// What captured pictures and frames of a graphics card show. The share only lets the ones
/// through that show what it wants now, so an old one can never go out late.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Mark {
    /// Counts how often the share was covered or uncovered.
    pub turn: u64,
    /// The cover, and nothing of the screen.
    pub is_cover: bool,
}

/// A color, with a picture in the middle if the app gave one. The app draws words into that.
#[derive(Debug)]
pub struct Cover {
    color: [u8; 3],
    picture: Option<Pixels>,
}

/// A picture with four bytes for each pixel: red, green, blue, and one that means nothing.
#[derive(Debug)]
struct Pixels {
    size: (u32, u32),
    data: Vec<u8>,
}

impl Pixels {
    fn to_i420(&self) -> I420Buffer {
        let (width, height) = self.size;
        let mut picture = I420Buffer::new(width, height);
        let (stride_y, stride_u, stride_v) = picture.strides();
        let (y, u, v) = picture.data_mut();
        // The library names the bytes from the last to the first.
        yuv_helper::abgr_to_i420(
            &self.data,
            width * 4,
            y,
            stride_y,
            u,
            stride_u,
            v,
            stride_v,
            width.cast_signed(),
            height.cast_signed(),
        );
        picture
    }
}

impl Cover {
    /// The picture has a size and as many bytes as [`bytes_of`] says.
    pub fn new(color: [u8; 3], picture: Option<((u32, u32), Vec<u8>)>) -> Self {
        let picture = picture.map(|(size, data)| {
            assert_eq!(data.len(), bytes_of(size));
            Pixels { size, data }
        });
        Self { color, picture }
    }

    /// Draws it for a share of this size.
    pub fn draw(&self, (width, height): (u32, u32)) -> I420Buffer {
        let [red, green, blue] = self.color;
        let color = Pixels { size: (2, 2), data: [red, green, blue, 255].repeat(4) }.to_i420();
        let mut drawn = I420Buffer::new(width, height);
        let (to_y, to_u, to_v) = drawn.data_mut();
        let (y, u, v) = color.data();
        to_y.fill(y[0]);
        to_u.fill(u[0]);
        to_v.fill(v[0]);
        if let Some(picture) = &self.picture
            && width >= 2
            && height >= 2
        {
            put_in_the_middle(&mut picture.to_i420(), &mut drawn);
        }
        drawn
    }

    /// The same with four bytes for each pixel, blue first, as a capture gives it.
    pub fn draw_as_captured(&self, size: (u32, u32)) -> Vec<u8> {
        let drawn = self.draw(size);
        let (y, u, v) = drawn.data();
        let (stride_y, stride_u, stride_v) = drawn.strides();
        let mut data = vec![0; bytes_of(size)];
        yuv_helper::i420_to_argb(
            y,
            stride_y,
            u,
            stride_u,
            v,
            stride_v,
            &mut data,
            size.0 * 4,
            size.0.cast_signed(),
            size.1.cast_signed(),
        );
        data
    }
}

/// How many bytes a picture of this size has.
pub fn bytes_of((width, height): (u32, u32)) -> usize {
    width as usize * height as usize * 4
}

/// Puts the whole picture on the other one, as large as it fits. It keeps its shape.
fn put_in_the_middle(picture: &mut I420Buffer, on: &mut I420Buffer) {
    let (width, height) = fit((picture.width(), picture.height()), (on.width(), on.height()));
    let scaled = picture.scale(width.cast_signed(), height.cast_signed());
    // Two pixels share one color, so everything has to be even.
    let across = ((on.width() - width) / 2) & !1;
    let down = ((on.height() - height) / 2) & !1;
    let (from, from_strides) = (scaled.data(), scaled.strides());
    let strides = on.strides();
    let to = on.data_mut();
    copy(from.0, from_strides.0, to.0, strides.0, (across, down), (width, height));
    let (place, size) = ((across / 2, down / 2), (width / 2, height / 2));
    copy(from.1, from_strides.1, to.1, strides.1, place, size);
    copy(from.2, from_strides.2, to.2, strides.2, place, size);
}

/// The largest even size with this shape that fits into `room`, which is at least 2 x 2.
fn fit((width, height): (u32, u32), room: (u32, u32)) -> (u32, u32) {
    let scale = (f64::from(room.0) / f64::from(width)).min(f64::from(room.1) / f64::from(height));
    let of = |length: u32, most: u32| {
        ((f64::from(length) * scale).round() as u32 & !1).clamp(2, most & !1)
    };
    (of(width, room.0), of(height, room.1))
}

pub fn copy(
    from: &[u8],
    from_stride: u32,
    to: &mut [u8],
    to_stride: u32,
    (across, down): (u32, u32),
    (width, height): (u32, u32),
) {
    let rows = to.chunks_mut(to_stride as usize).skip(down as usize);
    for (from, to) in from.chunks(from_stride as usize).zip(rows).take(height as usize) {
        to[across as usize..][..width as usize].copy_from_slice(&from[..width as usize]);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const RED: [u8; 3] = [255, 0, 0];

    /// The color of a pixel that was drawn: red, green, blue.
    fn color_at(cover: &Cover, size: (u32, u32), (x, y): (u32, u32)) -> [u8; 3] {
        let data = cover.draw_as_captured(size);
        let pixel = &data[bytes_of((size.0, y)) + x as usize * 4..][..3];
        [pixel[2], pixel[1], pixel[0]]
    }

    fn is_near(one: [u8; 3], other: [u8; 3]) -> bool {
        one.into_iter().zip(other).all(|(one, other)| one.abs_diff(other) <= 5)
    }

    #[test]
    fn fills_every_size_with_the_color() {
        let color = [200, 60, 30];
        let cover = Cover::new(color, None);
        for size in [(1920, 1080), (641, 359), (2, 2), (1, 1)] {
            for at in [(0, 0), (size.0 - 1, size.1 - 1), (size.0 / 2, size.1 / 2)] {
                let drawn = color_at(&cover, size, at);
                assert!(is_near(drawn, color), "{drawn:?} at {at:?} of {size:?}");
            }
        }
    }

    #[test]
    fn puts_the_picture_in_the_middle_and_keeps_its_shape() {
        // Blue, twice as wide as high.
        let picture = ((64, 32), [0, 0, 255, 0].repeat(64 * 32));
        let cover = Cover::new(RED, Some(picture));
        let blue = [0, 0, 255];
        for (size, at, color) in [
            // Above and below it is the color.
            ((640, 480), (320, 70), RED),
            ((640, 480), (320, 90), blue),
            ((640, 480), (320, 390), blue),
            ((640, 480), (320, 410), RED),
            ((640, 480), (0, 240), blue),
            ((640, 480), (639, 240), blue),
            // Here it is at the sides.
            ((900, 300), (140, 150), RED),
            ((900, 300), (160, 150), blue),
            ((900, 300), (740, 150), blue),
            ((900, 300), (760, 150), RED),
        ] {
            let drawn = color_at(&cover, size, at);
            assert!(is_near(drawn, color), "{drawn:?} at {at:?} of {size:?}");
        }
    }

    #[test]
    fn draws_any_picture_for_any_share() {
        let sizes = [(1, 1), (1, 900), (900, 1), (3, 5), (321, 181), (640, 360)];
        for picture in sizes {
            let cover = Cover::new(RED, Some((picture, vec![0; bytes_of(picture)])));
            for size in sizes {
                let drawn = cover.draw(size);
                assert_eq!((drawn.width(), drawn.height()), size);
            }
        }
    }
}
