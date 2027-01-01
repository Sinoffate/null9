//! Rebuilds each H.264 frame from the few parts that a viewer needs.
//!
//! The media library leaves everything before the first slice of a frame unencrypted. OBS puts
//! a text about its encoder there, and other parts could hold more. So only parameter sets
//! and slices go on, in that order.

/// More than any real encoder needs for the parameter sets of one frame.
const LONGEST_SETS: usize = 512;

/// More than a whole second at the highest bitrate that a server can allow.
const LONGEST_FRAME: usize = 16 * 1024 * 1024;

const SLICE: u8 = 1;
const KEY_SLICE: u8 = 5;
const SEQUENCE: u8 = 7;
const PICTURE: u8 = 8;

#[derive(Debug, PartialEq)]
pub struct Frame {
    pub data: Vec<u8>,
    /// Whether a viewer can start with it.
    pub is_key: bool,
}

/// Why a stream can't be used at all.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Unsupported;

/// Rebuilds the frames of one stream.
#[derive(Default)]
pub struct Rebuilder {
    /// The last parameter sets, for encoders that send them only once.
    sequence: Vec<u8>,
    picture: Vec<u8>,
    /// The size of the picture, once a key frame has said it.
    pub size: Option<(u32, u32)>,
}

impl Rebuilder {
    /// What goes on of a frame. Nothing if it has no picture, or is damaged.
    pub fn rebuild(&mut self, frame: &[u8]) -> Result<Option<Frame>, Unsupported> {
        if frame.len() > LONGEST_FRAME {
            return Ok(None);
        }
        let (mut sequence, mut picture) = (Vec::new(), Vec::new());
        let mut slices = Vec::new();
        for unit in units(frame) {
            match unit[0] & 31 {
                SEQUENCE => sequence = with_start(unit),
                // There can be more than one.
                PICTURE => picture.extend(with_start(unit)),
                SLICE | KEY_SLICE if unit.len() > 2 => slices.push(unit),
                _ => {}
            }
        }
        if sequence.len() + picture.len() > LONGEST_SETS {
            return Ok(None);
        }
        if !sequence.is_empty() {
            let Some(size) = size(&sequence[4..])? else { return Ok(None) };
            self.size = Some(size);
            self.sequence = sequence;
        }
        if !picture.is_empty() {
            self.picture = picture;
        }
        if slices.is_empty() {
            return Ok(None);
        }
        let is_key = slices.iter().all(|unit| unit[0] & 31 == KEY_SLICE);
        let mut data = Vec::with_capacity(frame.len() + LONGEST_SETS);
        if is_key {
            if self.sequence.is_empty() || self.picture.is_empty() {
                return Ok(None);
            }
            data.extend(&self.sequence);
            data.extend(&self.picture);
        }
        for unit in slices {
            data.extend([0, 0, 0, 1]);
            data.extend(unit);
        }
        Ok(Some(Frame { data, is_key }))
    }
}

pub(crate) fn with_start(unit: &[u8]) -> Vec<u8> {
    [&[0, 0, 0, 1], unit].concat()
}

/// The parts of a frame, none of them empty. Each one begins after the bytes 0, 0, 1, as the
/// media library and every decoder see it.
pub(crate) fn units(frame: &[u8]) -> impl Iterator<Item = &[u8]> {
    let mut rest = next_start(frame).map(|(_, after)| &frame[after..]);
    std::iter::from_fn(move || {
        let unit = rest?;
        let end = match next_start(unit) {
            Some((before, after)) => {
                rest = Some(&unit[after..]);
                before
            }
            None => {
                rest = None;
                unit.len()
            }
        };
        // Zeros before the next start belong to no unit.
        let end = unit[..end].iter().rposition(|byte| *byte != 0).map_or(0, |last| last + 1);
        Some(&unit[..end])
    })
    .filter(|unit| !unit.is_empty())
}

/// Where the next start is, and where it ends.
fn next_start(data: &[u8]) -> Option<(usize, usize)> {
    data.windows(3).position(|bytes| bytes == [0, 0, 1]).map(|at| (at, at + 3))
}

/// The width and height in a sequence parameter set (H.264, 7.3.2.1.1). Nothing if it is damaged.
fn size(unit: &[u8]) -> Result<Option<(u32, u32)>, Unsupported> {
    let mut bits = Bits::new(unit.get(1..).unwrap_or_default());
    match read_size(&mut bits) {
        Some(Err(Unsupported)) => Err(Unsupported),
        Some(Ok(size)) => Ok(Some(size)),
        None => Ok(None),
    }
}

fn read_size(bits: &mut Bits) -> Option<Result<(u32, u32), Unsupported>> {
    let profile = bits.take(8)?;
    bits.take(16)?; // Constraints and level.
    bits.number()?; // Its own number.
    if [100, 110, 122, 244, 44, 83, 86, 118, 128].contains(&profile) {
        let color = bits.number()?;
        let depths = (color == 1).then(|| Some((bits.number()?, bits.number()?)));
        // Not every viewer can decode anything but 4:2:0 with 8 bits.
        if depths != Some(Some((0, 0))) {
            return depths.is_none_or(|depths| depths.is_some()).then_some(Err(Unsupported));
        }
        bits.take(1)?;
        if bits.take(1)? == 1 {
            for list in 0..8 {
                if bits.take(1)? == 1 {
                    skip_scaling(bits, if list < 6 { 16 } else { 64 })?;
                }
            }
        }
    }
    bits.number()?;
    match bits.number()? {
        0 => {
            bits.number()?;
        }
        1 => {
            bits.take(1)?;
            bits.number()?;
            bits.number()?;
            let count = bits.number()?;
            if count > 255 {
                return None;
            }
            for _ in 0..count {
                bits.number()?;
            }
        }
        _ => {}
    }
    bits.number()?;
    bits.take(1)?;
    let columns = bits.number()?.checked_add(1)?;
    let rows = bits.number()?.checked_add(1)?;
    let whole_frames = bits.take(1)?;
    if whole_frames == 0 {
        bits.take(1)?;
    }
    bits.take(1)?;
    // 16 pixels each, and a row can stand for two.
    let mut width = columns.checked_mul(16)?;
    let mut height = rows.checked_mul(16 * (2 - whole_frames))?;
    if bits.take(1)? == 1 {
        let mut cut = |unit: u32| bits.number()?.checked_add(bits.number()?)?.checked_mul(unit);
        width = width.checked_sub(cut(2)?)?;
        height = height.checked_sub(cut(2 * (2 - whole_frames))?)?;
    }
    ((16..=16384).contains(&width) && (16..=16384).contains(&height)).then_some(Ok((width, height)))
}

fn skip_scaling(bits: &mut Bits, count: u32) -> Option<()> {
    let (mut last, mut next) = (8_i64, 8_i64);
    for _ in 0..count {
        if next != 0 {
            let number = i64::from(bits.number()?);
            let change = if number % 2 == 0 { -(number / 2) } else { (number + 1) / 2 };
            next = (last + change).rem_euclid(256);
        }
        if next != 0 {
            last = next;
        }
    }
    Some(())
}

/// Reads bits, without the 3 that encoders put after two zeros.
struct Bits {
    data: Vec<u8>,
    at: usize,
}

impl Bits {
    fn new(unit: &[u8]) -> Self {
        let mut data = Vec::with_capacity(unit.len());
        let mut zeros = 0;
        for byte in unit {
            if zeros >= 2 && *byte == 3 {
                zeros = 0;
                continue;
            }
            zeros = if *byte == 0 { zeros + 1 } else { 0 };
            data.push(*byte);
        }
        Self { data, at: 0 }
    }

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

    /// A number whose length depends on its size ("ue(v)").
    fn number(&mut self) -> Option<u32> {
        let mut zeros = 0;
        while self.take(1)? == 0 {
            zeros += 1;
            if zeros > 31 {
                return None;
            }
        }
        Some((1 << zeros) - 1 + self.take(zeros)?)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // From x264 through ffmpeg: 1920x1080 with the High profile, and 640x360 with Baseline.
    const HIGH: &[u8] = &HIGH_1080;
    const BASELINE: &[u8] = &BASELINE_360;
    include!("h264_samples.rs");

    const SETS: &[u8] = &[0x68, 0xce, 0x38, 0x80];

    fn frame(units: &[&[u8]]) -> Vec<u8> {
        units.iter().flat_map(|unit| with_start(unit)).collect()
    }

    fn started() -> Rebuilder {
        let mut rebuilder = Rebuilder::default();
        rebuilder.rebuild(&frame(&[HIGH, SETS, &[0x65, 1, 2, 3]])).unwrap().unwrap();
        rebuilder
    }

    #[test]
    fn leaves_out_everything_but_parameter_sets_and_slices() {
        let mut rebuilder = Rebuilder::default();
        let slice: &[u8] = &[0x65, 0x88, 0x84, 0x21];
        let secret = |kind: u8| [&[kind], b"secret".as_slice()].concat();
        let hidden: Vec<_> = (0..32).filter(|kind| ![1, 5, 7, 8].contains(kind)).collect();
        let mut units: Vec<Vec<u8>> = hidden.iter().map(|kind| secret(*kind)).collect();
        units.extend([HIGH.into(), SETS.into()]);
        units.extend(hidden.iter().map(|kind| secret(*kind | 0x60)));
        units.push(slice.into());
        units.extend(hidden.iter().map(|kind| secret(*kind)));
        let units: Vec<_> = units.iter().map(Vec::as_slice).collect();
        let built = rebuilder.rebuild(&frame(&units)).unwrap().unwrap();
        assert_eq!(built, Frame { data: frame(&[HIGH, SETS, slice]), is_key: true });
    }

    #[test]
    fn puts_parameter_sets_first() {
        let slice: &[u8] = &[0x65, 0x88, 0x84, 0x21];
        let built = Rebuilder::default().rebuild(&frame(&[slice, SETS, HIGH])).unwrap().unwrap();
        assert_eq!(built.data, frame(&[HIGH, SETS, slice]));
    }

    #[test]
    fn finds_units_that_hide_inside_others() {
        // A decoder and the media library would see a unit of kind 6 here.
        let slice = [0x61, 9, 9, 9, 0, 0, 1, 6, b's', 0, 0, 0, 1, 0x61, 8, 8];
        let built = started().rebuild(&frame(&[&slice])).unwrap().unwrap();
        assert_eq!(built.data, frame(&[&[0x61, 9, 9, 9], &[0x61, 8, 8]]));
        assert!(!built.is_key);
    }

    #[test]
    fn drops_what_has_no_picture() {
        let mut rebuilder = started();
        for data in [
            &[][..],
            &[0, 0, 0, 1],
            &[0, 0, 1, 0x65],
            b"no start at all",
            &frame(&[&[6, 1, 2]]),
            &frame(&[HIGH, SETS]),
        ] {
            assert_eq!(rebuilder.rebuild(data), Ok(None), "{data:?}");
        }
    }

    #[test]
    fn remembers_parameter_sets_for_later_key_frames() {
        let slice: &[u8] = &[0x65, 7, 7, 7];
        assert_eq!(Rebuilder::default().rebuild(&frame(&[slice])), Ok(None));
        let built = started().rebuild(&frame(&[slice])).unwrap().unwrap();
        assert_eq!(built, Frame { data: frame(&[HIGH, SETS, slice]), is_key: true });
        // Other frames don't need them.
        let slice: &[u8] = &[0x41, 7, 7, 7];
        let built = started().rebuild(&frame(&[HIGH, SETS, slice])).unwrap().unwrap();
        assert_eq!(built, Frame { data: frame(&[slice]), is_key: false });
    }

    #[test]
    fn a_frame_with_old_slices_is_no_key_frame() {
        let built = started().rebuild(&frame(&[&[0x65, 1, 2], &[0x41, 1, 2]])).unwrap().unwrap();
        assert!(!built.is_key);
    }

    #[test]
    fn drops_long_parameter_sets() {
        let long = [SETS, &[7; LONGEST_SETS]].concat();
        let slice: &[u8] = &[0x65, 7, 7, 7];
        assert_eq!(Rebuilder::default().rebuild(&frame(&[HIGH, &long, slice])), Ok(None));
    }

    #[test]
    fn reads_the_size() {
        assert_eq!(size(HIGH), Ok(Some((1920, 1080))));
        assert_eq!(size(BASELINE), Ok(Some((640, 360))));
        assert_eq!(size(&HIGH_10_BIT), Err(Unsupported));
        assert_eq!(size(&HIGH_444), Err(Unsupported));
    }

    #[test]
    fn survives_damage() {
        for unit in [HIGH, BASELINE, &HIGH_10_BIT, &HIGH_444] {
            for length in 0..unit.len() {
                let _ = size(&unit[..length]);
            }
            for at in 0..unit.len() * 8 {
                let mut damaged = unit.to_vec();
                damaged[at / 8] ^= 1 << (at % 8);
                if let Ok(Some((width, height))) = size(&damaged) {
                    assert!(width <= 16384 && height <= 16384);
                }
            }
        }
        assert_eq!(size(&[0; 100]), Ok(None));
    }
}
