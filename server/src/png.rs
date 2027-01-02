//! Checks that a picture is exactly what the Null9 app makes: a small PNG, still or moving,
//! or a larger still one for a theme, with nothing in it but the picture. It reads the outline
//! of the file and never decodes it.

/// A still picture is this wide and high, in pixels.
pub const STILL: u32 = 256;
/// Smaller, because there are many of them in a file.
pub const MOVING: u32 = 128;
pub const MAX_FRAMES: u32 = 100;
/// Each frame stays for at least this long, or a picture could keep a device busy.
const MIN_MILLISECONDS: u32 = 40;

/// A sticker has at most this many pixels on a side.
pub const STICKER: u32 = 320;

/// The picture in a theme has at most this many pixels on a side.
pub const BACKDROP: u32 = 1600;

const START: &[u8] = b"\x89PNG\r\n\x1a\n";

/// Whether every part of the file is one we know, in its place and within the limits.
pub fn is_ours(file: &[u8]) -> bool {
    check(file, STILL).is_some()
}

/// The same for an emoji, where a still one is as small as one that moves.
pub fn is_emoji(file: &[u8]) -> bool {
    check(file, MOVING).is_some()
}

/// The same for a sticker, which has any shape, and the same limit when it moves.
pub fn is_sticker(file: &[u8]) -> bool {
    check_sizes(file, |width, height, _| {
        [width, height].iter().all(|side| (1..=STICKER).contains(side))
    })
    .is_some()
}

/// The same for the picture in a theme. It has no opacity, and never moves.
pub fn is_backdrop(file: &[u8]) -> bool {
    check_backdrop(file).is_some()
}

fn check_backdrop(file: &[u8]) -> Option<()> {
    let mut rest = file.strip_prefix(START)?;
    let header = part(&mut rest)?;
    let (width, height) = (number(header.data, 0)?, number(header.data, 4)?);
    let fits = [width, height].iter().all(|side| (1..=BACKDROP).contains(side));
    // 8 bits each of red, green and blue, not interlaced.
    let is_plain = header.data.get(8..)? == [8, 2, 0, 0, 0];
    if header.kind != b"IHDR" || !fits || !is_plain {
        return None;
    }
    let next = part(&mut rest)?;
    let last = after_all(b"IDAT", next, &mut rest)?;
    ends(&last, rest)
}

struct Part<'a> {
    kind: &'a [u8],
    data: &'a [u8],
}

/// Reads one part and moves `rest` past it. Leaves its checksum to whoever draws it.
fn part<'a>(rest: &mut &'a [u8]) -> Option<Part<'a>> {
    let (size, after) = rest.split_first_chunk()?;
    let (kind, after) = after.split_at_checked(4)?;
    let (data, after) = after.split_at_checked(u32::from_be_bytes(*size) as usize)?;
    *rest = after.get(4..)?;
    Some(Part { kind, data })
}

fn number(data: &[u8], at: usize) -> Option<u32> {
    Some(u32::from_be_bytes(*data.get(at..)?.first_chunk()?))
}

fn short(data: &[u8], at: usize) -> Option<u32> {
    Some(u16::from_be_bytes(*data.get(at..)?.first_chunk()?).into())
}

fn check(file: &[u8], still: u32) -> Option<()> {
    check_sizes(file, |width, height, moves| {
        width == height && width == if moves { MOVING } else { still }
    })
}

/// `fits` gets the width, the height, and whether it moves.
fn check_sizes(file: &[u8], fits: impl Fn(u32, u32, bool) -> bool) -> Option<()> {
    let mut rest = file.strip_prefix(START)?;
    let header = part(&mut rest)?;
    let (width, height) = (number(header.data, 0)?, number(header.data, 4)?);
    // 8 bits each of red, green, blue and opacity, not interlaced.
    let is_plain = header.data.get(8..)? == [8, 6, 0, 0, 0];
    if header.kind != b"IHDR" || !is_plain {
        return None;
    }
    let mut next = part(&mut rest)?;
    if next.kind != b"acTL" {
        if !fits(width, height, false) {
            return None;
        }
        next = after_all(b"IDAT", next, &mut rest)?;
        return ends(&next, rest);
    }

    let frames = number(next.data, 0)?;
    if !fits(width, height, true) || next.data.len() != 8 || !(2..=MAX_FRAMES).contains(&frames) {
        return None;
    }
    // Every part of a frame has the next number, apart from the picture data of the first.
    let mut count = 0;
    let mut numbered = |part: &Part| {
        let is_next = number(part.data, 0) == Some(count);
        count += 1;
        is_next.then_some(())
    };
    next = part(&mut rest)?;
    for frame in 0..frames {
        numbered(&next)?;
        check_frame(&next, (width, height), frame == 0)?;
        next = part(&mut rest)?;
        if frame == 0 {
            next = after_all(b"IDAT", next, &mut rest)?;
            continue;
        }
        let mut found = false;
        while next.kind == b"fdAT" {
            numbered(&next)?;
            found = true;
            next = part(&mut rest)?;
        }
        found.then_some(())?;
    }
    ends(&next, rest)
}

/// Passes over one or more parts of this kind, and returns the one after them.
fn after_all<'a>(kind: &[u8], mut next: Part<'a>, rest: &mut &'a [u8]) -> Option<Part<'a>> {
    if next.kind != kind {
        return None;
    }
    while next.kind == kind {
        next = part(rest)?;
    }
    Some(next)
}

/// Whether this is the last part, with nothing hidden after it.
fn ends(last: &Part, rest: &[u8]) -> Option<()> {
    (last.kind == b"IEND" && last.data.is_empty() && rest.is_empty()).then_some(())
}

/// Checks where a frame goes and how long it stays.
fn check_frame(frame: &Part, whole: (u32, u32), is_first: bool) -> Option<()> {
    let data = frame.data;
    if frame.kind != b"fcTL" || data.len() != 26 {
        return None;
    }
    let (width, height) = (number(data, 4)?, number(data, 8)?);
    let (left, top) = (number(data, 12)?, number(data, 16)?);
    let fits = |size: u32, from: u32, all: u32| {
        size > 0 && from.checked_add(size).is_some_and(|end| end <= all)
    };
    let is_whole = (width, height) == whole;
    let (time, per_second) = (short(data, 20)?, short(data, 22)?);
    // Zero stands for a hundred.
    let per_second = if per_second == 0 { 100 } else { per_second };
    let is_fine = fits(width, left, whole.0)
        && fits(height, top, whole.1)
        && (is_whole || !is_first)
        && time * 1000 >= MIN_MILLISECONDS * per_second
        && data[24] <= 2
        && data[25] <= 1;
    is_fine.then_some(())
}

#[cfg(test)]
pub mod tests {
    use super::*;

    fn part(kind: &[u8; 4], data: &[u8]) -> Vec<u8> {
        let size = (data.len() as u32).to_be_bytes();
        [&size, kind.as_slice(), data, &[0; 4]].concat()
    }

    fn numbers(all: &[u32]) -> Vec<u8> {
        all.iter().flat_map(|n| n.to_be_bytes()).collect()
    }

    fn header(width: u32, height: u32) -> Vec<u8> {
        part(b"IHDR", &[numbers(&[width, height]), vec![8, 6, 0, 0, 0]].concat())
    }

    fn file(parts: &[Vec<u8>]) -> Vec<u8> {
        [START, &parts.concat()].concat()
    }

    fn backdrop_header(width: u32, height: u32, rest: [u8; 5]) -> Vec<u8> {
        part(b"IHDR", &[numbers(&[width, height]), rest.to_vec()].concat())
    }

    pub fn backdrop(width: u32, height: u32) -> Vec<u8> {
        let header = backdrop_header(width, height, [8, 2, 0, 0, 0]);
        file(&[header, part(b"IDAT", b"x"), part(b"IDAT", b"y"), end()])
    }

    fn end() -> Vec<u8> {
        part(b"IEND", b"")
    }

    fn still() -> Vec<Vec<u8>> {
        vec![header(STILL, STILL), part(b"IDAT", b"x"), part(b"IDAT", b"y"), end()]
    }

    /// Where a frame is, and its time as a fraction of a second.
    fn frame(count: u32, place: [u32; 4], time: [u16; 2]) -> Vec<u8> {
        let mut data = numbers(&[count, place[0], place[1], place[2], place[3]]);
        data.extend(time.iter().flat_map(|n| n.to_be_bytes()));
        data.extend([0, 1]);
        part(b"fcTL", &data)
    }

    fn more(count: u32) -> Vec<u8> {
        part(b"fdAT", &numbers(&[count, 7]))
    }

    fn moving() -> Vec<Vec<u8>> {
        vec![
            header(MOVING, MOVING),
            part(b"acTL", &numbers(&[2, 0])),
            frame(0, [MOVING, MOVING, 0, 0], [40, 1000]),
            part(b"IDAT", b"x"),
            frame(1, [10, 20, 118, 108], [4, 0]),
            more(2),
            more(3),
            end(),
        ]
    }

    /// `parts` with the one at `at` replaced.
    fn with(mut parts: Vec<Vec<u8>>, at: usize, part: Vec<u8>) -> Vec<u8> {
        parts[at] = part;
        file(&parts)
    }

    #[test]
    fn what_the_app_makes_is_accepted() {
        assert!(is_ours(&file(&still())));
        assert!(is_ours(&file(&moving())));
    }

    #[test]
    fn an_emoji_is_small_even_when_it_is_still() {
        let small = with(still(), 0, header(MOVING, MOVING));
        assert!(is_emoji(&small) && !is_ours(&small));
        assert!(is_emoji(&file(&moving())));
        assert!(!is_emoji(&file(&still())));
        assert!(!is_emoji(&backdrop(MOVING, MOVING)));
        assert!(!is_emoji(&[small.as_slice(), b"x"].concat()));
    }

    #[test]
    fn a_sticker_has_any_shape_up_to_a_size() {
        let sized = |width, height| with(still(), 0, header(width, height));
        for (width, height) in [(1, 1), (320, 200), (90, 320), (320, 320)] {
            assert!(is_sticker(&sized(width, height)), "{width} x {height}");
        }
        for (width, height) in [(0, 9), (9, 0), (321, 9), (9, 321), (u32::MAX, u32::MAX)] {
            assert!(!is_sticker(&sized(width, height)), "{width} x {height}");
        }
        let moves = |width, height, frame_height| {
            let mut parts = moving();
            parts[0] = header(width, height);
            parts[2] = frame(0, [width, frame_height, 0, 0], [40, 1000]);
            file(&parts)
        };
        assert!(is_sticker(&moves(320, 200, 200)));
        assert!(!is_sticker(&moves(320, 200, 201)) && !is_sticker(&moves(321, 200, 200)));
        // The second frame reaches down to 128.
        assert!(!is_sticker(&moves(320, 127, 127)));
        assert!(!is_sticker(&[sized(9, 9).as_slice(), b"x"].concat()));
        assert!(!is_sticker(&with(still(), 1, part(b"tEXt", b"at home"))));
        assert!(!is_sticker(&backdrop(9, 9)));
    }

    #[test]
    fn a_file_that_is_cut_off_or_goes_on_is_refused() {
        for whole in [file(&still()), file(&moving())] {
            for size in 0..whole.len() {
                assert!(!is_ours(&whole[..size]), "{size}");
            }
            assert!(!is_ours(&[whole.as_slice(), b"x"].concat()));
        }
    }

    #[test]
    fn a_still_picture_has_one_size_and_nothing_extra() {
        let place = part(b"eXIf", b"at home");
        for bad in [
            with(still(), 0, header(STILL, STILL + 1)),
            with(still(), 0, header(MOVING, MOVING)),
            with(still(), 0, header(u32::MAX, u32::MAX)),
            // Interlaced.
            with(still(), 0, part(b"IHDR", &[numbers(&[256, 256]), vec![8, 6, 0, 0, 1]].concat())),
            with(still(), 1, place.clone()),
            with(still(), 2, place),
            with(still(), 2, more(0)),
            with(still(), 3, part(b"IEND", b"x")),
            file(&[header(STILL, STILL), end()]),
            b"GIF89a".to_vec(),
        ] {
            assert!(!is_ours(&bad), "{bad:?}");
        }
    }

    #[test]
    fn a_backdrop_is_a_still_picture_with_nothing_extra() {
        for (width, height) in [(1, 1), (1600, 900), (900, 1600), (1600, 1600)] {
            assert!(is_backdrop(&backdrop(width, height)));
            assert!(!is_ours(&backdrop(width, height)));
        }
        for (width, height) in [(0, 9), (9, 0), (1601, 9), (9, 1601), (u32::MAX, u32::MAX)] {
            assert!(!is_backdrop(&backdrop(width, height)), "{width} x {height}");
        }
        let whole = backdrop(16, 9);
        for size in 0..whole.len() {
            assert!(!is_backdrop(&whole[..size]), "{size}");
        }
        assert!(!is_backdrop(&[whole.as_slice(), b"x"].concat()));
        let dots = part(b"IDAT", b"x");
        let kind = |rest| backdrop_header(16, 9, rest);
        let fine = kind([8, 2, 0, 0, 0]);
        for bad in [
            file(&still()),
            file(&moving()),
            // With opacity, with 16 bits, interlaced.
            file(&[kind([8, 6, 0, 0, 0]), dots.clone(), end()]),
            file(&[kind([16, 2, 0, 0, 0]), dots.clone(), end()]),
            file(&[kind([8, 2, 0, 0, 1]), dots.clone(), end()]),
            file(&[fine.clone(), end()]),
            file(&[fine.clone(), part(b"eXIf", b"at home"), dots.clone(), end()]),
            file(&[fine.clone(), dots.clone(), part(b"tEXt", b"at home"), end()]),
            file(&[fine, dots, part(b"IEND", b"x")]),
        ] {
            assert!(!is_backdrop(&bad), "{bad:?}");
        }
    }

    #[test]
    fn a_moving_picture_keeps_to_the_limits() {
        let all = [MOVING, MOVING, 0, 0];
        for bad in [
            with(moving(), 0, header(STILL, STILL)),
            with(moving(), 1, part(b"acTL", &numbers(&[1, 0]))),
            with(moving(), 1, part(b"acTL", &numbers(&[3, 0]))),
            with(moving(), 1, part(b"acTL", &numbers(&[MAX_FRAMES + 1, 0]))),
            // The first frame has to cover everything.
            with(moving(), 2, frame(0, [10, 20, 0, 0], [4, 100])),
            // Too short, and no time at all.
            with(moving(), 2, frame(0, all, [39, 1000])),
            with(moving(), 2, frame(0, all, [0, 0])),
            // Out of order.
            with(moving(), 4, frame(2, all, [4, 100])),
            with(moving(), 6, more(2)),
            // Outside the picture, or empty.
            with(moving(), 4, frame(1, [10, 20, 119, 108], [4, 100])),
            with(moving(), 4, frame(1, [10, 20, u32::MAX, 0], [4, 100])),
            with(moving(), 4, frame(1, [0, 20, 0, 0], [4, 100])),
            with(moving(), 5, part(b"tEXt", b"at home")),
            with(moving(), 6, part(b"IDAT", b"x")),
        ] {
            assert!(!is_ours(&bad), "{bad:?}");
        }
    }
}
