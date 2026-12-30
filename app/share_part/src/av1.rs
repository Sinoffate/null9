//! Rebuilds each AV1 frame from the few parts that a viewer needs.
//!
//! An encoder can add texts and numbers of its own. So only the header of the video and the
//! picture go on. Viewers let nothing else through either: see `Gate` in
//! `../native/av1_frames/av1_frames.h`. Numbers in brackets are sections of the AV1
//! specification.

use crate::obs::h264::{Frame, Unsupported};

/// More than any real encoder needs for the header of a video.
const LONGEST_HEADER: usize = 64;

/// More than a whole second at the highest bitrate that a server can allow.
const LONGEST_FRAME: usize = 16 * 1024 * 1024;

/// What viewers let through.
const LONGEST_SIDE: u32 = 4096;
const MOST_PIXELS: u32 = 4096 * 2304;

const VIDEO: u8 = 1;
const FRAME_HEADER: u8 = 3;
const TILES: u8 = 4;
const FRAME: u8 = 6;

/// Rebuilds the frames of one stream.
#[derive(Default)]
pub struct Rebuilder {
    /// The last header of the video, for encoders that send it only once.
    video: Vec<u8>,
    /// The size of the picture, once a key frame has said it.
    pub size: Option<(u32, u32)>,
}

impl Rebuilder {
    /// What goes on of a frame. Nothing if it has no picture, or is damaged.
    pub fn rebuild(&mut self, frame: &[u8]) -> Result<Option<Frame>, Unsupported> {
        if frame.len() > LONGEST_FRAME {
            return Ok(None);
        }
        let Some(units) = units(frame) else { return Ok(None) };
        let mut picture = Vec::new();
        let mut kind_of_frame = None;
        for (kind, unit) in units {
            match kind {
                VIDEO if unit.len() > LONGEST_HEADER => return Ok(None),
                VIDEO => {
                    let Some(size) = size(unit)? else { return Ok(None) };
                    self.size = Some(size);
                    self.video = with_start(kind, unit);
                }
                FRAME | FRAME_HEADER => {
                    let Some(first) = unit.first() else { return Ok(None) };
                    // Each frame is shown at once and alone (5.9.2). Viewers drop any other.
                    let is_key = match first >> 4 {
                        0b0001 => true,
                        0b0011 => false,
                        _ => return Err(Unsupported),
                    };
                    if kind_of_frame.replace(is_key).is_some() {
                        return Err(Unsupported);
                    }
                    picture.extend(with_start(kind, unit));
                }
                TILES => picture.extend(with_start(kind, unit)),
                _ => {}
            }
        }
        let Some(is_key) = kind_of_frame else { return Ok(None) };
        if self.video.is_empty() {
            return Ok(None);
        }
        let data = if is_key { [self.video.as_slice(), &picture].concat() } else { picture };
        Ok(Some(Frame { data, is_key }))
    }
}

/// A unit with its kind and length in front (5.3).
fn with_start(kind: u8, unit: &[u8]) -> Vec<u8> {
    let mut data = Vec::with_capacity(unit.len() + 6);
    data.push(kind << 3 | 2);
    let mut length = unit.len();
    while length > 127 {
        data.push((length & 127) as u8 | 128);
        length >>= 7;
    }
    data.push(length as u8);
    data.extend(unit);
    data
}

/// The kinds and insides of a frame's units. Nothing if one is damaged, or belongs to a layer.
fn units(frame: &[u8]) -> Option<Vec<(u8, &[u8])>> {
    let mut units = Vec::new();
    let mut rest = frame;
    while let [first, after @ ..] = rest {
        // Only the bit that says that a length follows.
        if first & 0b1000_0111 != 0b010 {
            return None;
        }
        let (length, after) = length(after)?;
        let (unit, after) = after.split_at_checked(length)?;
        units.push((first >> 3, unit));
        rest = after;
    }
    Some(units)
}

/// A length (4.10.5), and what comes after it.
fn length(data: &[u8]) -> Option<(usize, &[u8])> {
    let mut length = 0;
    for (at, byte) in data.iter().enumerate().take(4) {
        length |= usize::from(byte & 127) << (7 * at);
        if byte & 128 == 0 {
            return Some((length, &data[at + 1..]));
        }
    }
    None
}

/// The width and height in the header of a video (5.5.1). Nothing if it is damaged.
fn size(unit: &[u8]) -> Result<Option<(u32, u32)>, Unsupported> {
    read_size(&mut Bits { data: unit, at: 0 }).transpose()
}

fn read_size(bits: &mut Bits) -> Option<Result<(u32, u32), Unsupported>> {
    // The main profile, no single picture, no times for a decoder's buffer.
    if (bits.take(3)?, bits.take(2)?, bits.take(1)?) != (0, 0, 0) {
        return Some(Err(Unsupported));
    }
    let has_delay = bits.take(1)? == 1;
    // One operating point, for the only layer.
    if (bits.take(5)?, bits.take(12)?) != (0, 0) {
        return Some(Err(Unsupported));
    }
    if bits.take(5)? > 7 {
        bits.take(1)?;
    }
    if has_delay && bits.take(1)? == 1 {
        bits.take(4)?;
    }
    let (width_bits, height_bits) = (bits.take(4)? + 1, bits.take(4)? + 1);
    let (width, height) = (bits.take(width_bits)? + 1, bits.take(height_bits)? + 1);
    let is_small = width <= LONGEST_SIDE && height <= LONGEST_SIDE && width * height <= MOST_PIXELS;
    // No numbers for frames.
    if !is_small || bits.take(1)? != 0 {
        return Some(Err(Unsupported));
    }
    bits.take(7)?; // Ways to guess from this picture and others.
    let has_order = bits.take(1)? == 1;
    if has_order {
        bits.take(2)?;
    }
    let has_screen_tools = bits.take(1)? == 1 || bits.take(1)? == 1;
    if has_screen_tools && bits.take(1)? == 0 {
        bits.take(1)?;
    }
    if has_order {
        bits.take(3)?;
    }
    bits.take(3)?; // Larger pictures from smaller ones, and two filters.
    // 8 bits, and not only gray (5.5.2).
    if bits.take(2)? != 0 {
        return Some(Err(Unsupported));
    }
    // These three mean full colors, without saying so.
    let has_colors = bits.take(1)? == 1;
    if has_colors && (bits.take(8)?, bits.take(8)?, bits.take(8)?) == (1, 13, 0) {
        return Some(Err(Unsupported));
    }
    bits.take(5)?; // The range, where the colors are, separate steps for them, and film grain.
    Some(Ok((width, height)))
}

struct Bits<'a> {
    data: &'a [u8],
    at: usize,
}

impl Bits<'_> {
    /// The next bits as a number, 32 at most.
    fn take(&mut self, count: u32) -> Option<u32> {
        let mut value = 0;
        for _ in 0..count {
            let byte = self.data.get(self.at / 8)?;
            value = value << 1 | u32::from(byte >> (7 - self.at % 8) & 1);
            self.at += 1;
        }
        Some(value)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const DELIMITER: u8 = 2;

    macro_rules! sample {
        ($name:literal) => {
            include_bytes!(concat!("../../native/av1_frames/samples/", $name, ".obu"))
        };
    }

    const GOOD: [&[u8]; 3] = [sample!("good_libaom"), sample!("good_svt"), sample!("good_rav1e")];

    /// The frames of a file, each with the unit that marks its beginning.
    fn frames(file: &[u8]) -> Vec<Vec<u8>> {
        let mut frames: Vec<Vec<u8>> = Vec::new();
        for (kind, unit) in units(file).unwrap() {
            if kind == DELIMITER {
                frames.push(Vec::new());
            }
            frames.last_mut().unwrap().extend(with_start(kind, unit));
        }
        assert!(frames.len() > 1);
        frames
    }

    #[test]
    fn passes_on_what_encoders_make() {
        for file in GOOD {
            let mut rebuilder = Rebuilder::default();
            for (at, frame) in frames(file).iter().enumerate() {
                let built = rebuilder.rebuild(frame).unwrap().unwrap();
                assert_eq!(built.is_key, at == 0);
                // Without the mark at the beginning.
                assert_eq!(built.data, frame[2..]);
            }
            assert_eq!(rebuilder.size, Some((128, 72)));
        }
    }

    #[test]
    fn leaves_out_everything_but_the_video_and_its_picture() {
        for file in GOOD {
            let frame = &frames(file)[0];
            let clean = Rebuilder::default().rebuild(frame).unwrap().unwrap();
            let secrets: Vec<u8> = (0..16)
                .filter(|kind| ![VIDEO, FRAME_HEADER, TILES, FRAME].contains(kind))
                .flat_map(|kind| with_start(kind, b"secret"))
                .collect();
            let mut full = secrets.clone();
            for (kind, unit) in units(frame).unwrap() {
                full.extend(with_start(kind, unit));
                full.extend(&secrets);
            }
            assert_eq!(Rebuilder::default().rebuild(&full), Ok(Some(clean)));
        }
    }

    #[test]
    fn remembers_the_video_for_later_key_frames() {
        let frame = &frames(GOOD[0])[0];
        let mut rebuilder = Rebuilder::default();
        let whole = rebuilder.rebuild(frame).unwrap().unwrap();
        let picture: Vec<u8> = units(frame)
            .unwrap()
            .into_iter()
            .filter(|(kind, _)| *kind != VIDEO)
            .flat_map(|(kind, unit)| with_start(kind, unit))
            .collect();
        assert_eq!(rebuilder.rebuild(&picture), Ok(Some(whole)));
        assert_eq!(Rebuilder::default().rebuild(&picture), Ok(None));
    }

    #[test]
    fn refuses_what_viewers_do_not_let_through() {
        for file in [
            sample!("bad_ten_bits").as_slice(),
            sample!("bad_full_colors"),
            sample!("bad_gray"),
            sample!("bad_too_wide"),
        ] {
            assert_eq!(Rebuilder::default().rebuild(&frames(file)[0]), Err(Unsupported));
        }
        let mut rebuilder = Rebuilder::default();
        let hidden = frames(sample!("bad_hidden_frames"));
        assert!(hidden.iter().any(|frame| rebuilder.rebuild(frame) == Err(Unsupported)));
    }

    #[test]
    fn drops_damaged_frames() {
        for file in GOOD {
            let frame = &frames(file)[0];
            for length in 0..frame.len() {
                assert_eq!(Rebuilder::default().rebuild(&frame[..length]), Ok(None), "{length}");
            }
        }
    }
}
