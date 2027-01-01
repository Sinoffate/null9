//! Checks that a file is nothing but a GIF. It reads the outline of the file and never decodes
//! it. The app takes notes and everything else out before it sends one.

/// What the app opens as a picture that moves, about 1080p.
const MAX_PIXELS: u32 = 2_100_000;
const MAX_FRAMES: usize = 1000;

/// Whether every part of the file is one we know, and the picture is not too large.
pub fn is_plain(file: &[u8]) -> bool {
    check(file).is_some()
}

fn check(file: &[u8]) -> Option<()> {
    let mut rest = file.strip_prefix(b"GIF89a").or_else(|| file.strip_prefix(b"GIF87a"))?;
    let screen = take(&mut rest, 7)?;
    let (width, height) = (number(screen, 0)?, number(screen, 2)?);
    if width == 0 || height == 0 || width * height > MAX_PIXELS {
        return None;
    }
    skip_colors(&mut rest, screen[4])?;
    let mut frames = 0;
    loop {
        match take(&mut rest, 1)? {
            // How long a frame stays, or how often all of it repeats.
            [0x21] => match take(&mut rest, 2)? {
                [0xF9, 4] => {
                    take(&mut rest, 4)?;
                    end(&mut rest)?;
                }
                [0xFF, 11] if take(&mut rest, 11)? == b"NETSCAPE2.0" => {
                    if take(&mut rest, 2)? != [3, 1] {
                        return None;
                    }
                    take(&mut rest, 2)?;
                    end(&mut rest)?;
                }
                _ => return None,
            },
            [0x2C] => {
                let frame = take(&mut rest, 9)?;
                // A decoder would make the picture larger for a frame that does not fit.
                let fits = number(frame, 0)? + number(frame, 4)? <= width
                    && number(frame, 2)? + number(frame, 6)? <= height;
                frames += 1;
                if !fits || frames > MAX_FRAMES {
                    return None;
                }
                skip_colors(&mut rest, frame[8])?;
                // The width of the first code, then blocks that each begin with their length.
                take(&mut rest, 1)?;
                while let size @ 1.. = take(&mut rest, 1)?[0] {
                    take(&mut rest, size.into())?;
                }
            }
            [0x3B] => return (frames > 0 && rest.is_empty()).then_some(()),
            _ => return None,
        }
    }
}

fn take<'a>(rest: &mut &'a [u8], size: usize) -> Option<&'a [u8]> {
    let (taken, after) = rest.split_at_checked(size)?;
    *rest = after;
    Some(taken)
}

fn number(data: &[u8], at: usize) -> Option<u32> {
    Some(u16::from_le_bytes(*data.get(at..)?.first_chunk()?).into())
}

/// The table of colors that these settings announce, if any.
fn skip_colors(rest: &mut &[u8], settings: u8) -> Option<()> {
    if settings & 0x80 != 0 {
        take(rest, 3 << ((settings & 7) + 1))?;
    }
    Some(())
}

fn end(rest: &mut &[u8]) -> Option<()> {
    (take(rest, 1)? == [0]).then_some(())
}

#[cfg(test)]
mod tests {
    use super::*;

    const HEAD: &[u8] = b"GIF89a\x02\x00\x02\x00\x80\x00\x00\x00\x00\x00\xff\xff\xff";
    const REPEAT: &[u8] = b"\x21\xff\x0bNETSCAPE2.0\x03\x01\x00\x00\x00";
    const TIME: &[u8] = b"\x21\xf9\x04\x00\x0a\x00\x00\x00";
    const FRAME: &[u8] = b"\x2c\x00\x00\x00\x00\x02\x00\x02\x00\x00\x02\x02\x44\x01\x00";
    const END: &[u8] = b"\x3b";

    #[test]
    fn takes_a_gif_and_nothing_beside_it() {
        let whole = [HEAD, REPEAT, TIME, FRAME, TIME, FRAME, END].concat();
        assert!(is_plain(&whole));
        assert!(is_plain(&[HEAD, FRAME, END].concat()));
        for cut in 0..whole.len() {
            assert!(!is_plain(&whole[..cut]), "{cut}");
        }
        let comment = b"\x21\xfe\x04home\x00";
        let other_app = b"\x21\xff\x0bXMP DataXMP\x01x\x00";
        let text = b"\x21\x01\x0c\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00";
        for bad in [
            [HEAD, comment, FRAME, END].concat(),
            [HEAD, other_app, FRAME, END].concat(),
            [HEAD, text, FRAME, END].concat(),
            [HEAD, END].concat(),
            [&whole[..], b"<script>"].concat(),
            [&whole[..], &whole].concat(),
        ] {
            assert!(!is_plain(&bad));
        }
    }

    #[test]
    fn refuses_what_is_too_large_to_open() {
        let sized = |width: u16, height: u16| {
            let mut file = [HEAD, FRAME, END].concat();
            file[6..8].copy_from_slice(&width.to_le_bytes());
            file[8..10].copy_from_slice(&height.to_le_bytes());
            is_plain(&file)
        };
        assert!(sized(1920, 1080));
        assert!(!sized(1920, 1200) && !sized(u16::MAX, u16::MAX) && !sized(0, 2));
        // Smaller than its frame.
        assert!(!sized(1, 2) && !sized(2, 1));
        let frames = |count| is_plain(&[HEAD, &FRAME.repeat(count), END].concat());
        assert!(frames(MAX_FRAMES) && !frames(MAX_FRAMES + 1));
    }
}
