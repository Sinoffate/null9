//! The made-up screen that must stay covered: squares in a pattern that no card has.
//!
//! The colors stay the same, so that even a faint rest of them shows. The brightness holds the
//! number of the picture, once in each row.

use livekit::webrtc::prelude::I420Buffer;

/// How many squares there are in a row. They are 40 pixels wide and high at the size below.
pub const COLUMNS: usize = 16;

pub const WIDTH: u32 = 640;
pub const HEIGHT: u32 = 360;

/// The two colors in U. Their mean is what `Viewer` in `common` takes for the shared picture.
const COLORS: [u8; 2] = [70, 10];
const LIGHTS: [u8; 2] = [60, 190];

/// The color of a square, 0 or 1. Every part that [`Seen`](super::judge::Seen) looks at has as
/// many of each, and no two rows next to each other are alike.
pub fn color(column: usize, row: usize) -> usize {
    // One bit for each column.
    const LINES: [u16; 3] = [0b0110_1001_0101_1100, 0b1010_0011_1001_0110, 0b1001_1100_0110_1010];
    usize::from(LINES[row % 3] >> column & 1)
}

/// The number is spread out, so that a row never has one brightness only for long.
const SPREAD: u16 = 0b0101_1010_0011_1100;

#[allow(dead_code)] // The tests only read them.
pub fn draw(number: u16) -> I420Buffer {
    let mut picture = I420Buffer::new(WIDTH, HEIGHT);
    let (y, u, v) = picture.data_mut();
    let square = WIDTH as usize / COLUMNS;
    for (i, light) in y.iter_mut().enumerate() {
        let column = i % WIDTH as usize / square;
        *light = LIGHTS[usize::from((number ^ SPREAD) >> column & 1)];
    }
    let (width, square) = (WIDTH as usize / 2, square / 2);
    for (i, shade) in u.iter_mut().enumerate() {
        *shade = COLORS[color(i % width / square, i / width / square)];
    }
    v.fill(128);
    picture
}

/// The number in one row, from the brightness of its squares. Nothing if they are not clearly
/// bright or dark.
#[allow(dead_code)] // The made-up screen only draws.
pub fn number(lights: [f64; COLUMNS]) -> Option<u16> {
    let mut number = 0;
    for (column, light) in lights.into_iter().enumerate() {
        match light {
            30.0..100.0 => {}
            150.0..220.0 => number |= 1 << column,
            _ => return None,
        }
    }
    Some(number ^ SPREAD)
}
