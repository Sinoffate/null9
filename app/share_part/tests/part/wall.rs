//! A made-up screen that moves everywhere. Each place has a brightness of its own, so that a picture
//! tells which places it shows.

use livekit::webrtc::prelude::I420Buffer;

/// How large each of the two frames is.
#[allow(dead_code)] // The made-up screen only draws.
pub const FRAME: (u32, u32) = (320, 180);
/// Where the first one begins, and where it is moved to.
pub const FIRST: (u32, u32) = (40, 30);
pub const SECOND: (u32, u32) = (280, 120);

/// What is only in the first frame, and only in the second one. Both change a little all the time.
pub const IN_FIRST: u8 = 50;
pub const IN_SECOND: u8 = 90;
/// What comes into the first frame while the share is covered, so that the person moves the frame.
pub const SECRET: u8 = 140;
/// Everything else.
pub const OUTSIDE: u8 = 200;
/// How much each of them changes.
pub const MOVES_BY: u8 = 16;

/// `has_secret` from the moment that the share was covered.
#[allow(dead_code)] // The tests only look.
pub fn draw((width, height): (u32, u32), number: u32, has_secret: bool) -> I420Buffer {
    let mut picture = I420Buffer::new(width, height);
    let (stride, _, _) = picture.strides();
    let (y, u, v) = picture.data_mut();
    let is_in = |(left, top): (u32, u32), (across, down): (u32, u32)| {
        (left..left + 320).contains(&across) && (top..top + 180).contains(&down)
    };
    for (down, line) in (0..).zip(y.chunks_mut(stride as usize)) {
        for (across, light) in (0..).zip(line) {
            let at = (across, down);
            let least = match () {
                // The frames overlap, and the overlap belongs to the second one.
                () if is_in(SECOND, at) => IN_SECOND,
                () if is_in(FIRST, at) && has_secret => SECRET,
                () if is_in(FIRST, at) => IN_FIRST,
                () => OUTSIDE,
            };
            *light = least + ((across / 16 + down / 16 + number) % 4) as u8 * (MOVES_BY / 4);
        }
    }
    // What `Viewer` in `common` takes for the shared picture.
    u.fill(40);
    v.fill(128);
    picture
}

/// How bright a window of an app is that must not go out.
#[allow(dead_code)] // Only tests/apps.rs has one.
pub const APP: u8 = 250;

/// Draws that window in the middle.
#[allow(dead_code)]
pub fn show_app(picture: &mut I420Buffer) {
    let (stride, _, _) = picture.strides();
    let (y, _, _) = picture.data_mut();
    for line in y.chunks_mut(stride as usize).skip(100).take(100) {
        line[200..400].fill(APP);
    }
}
