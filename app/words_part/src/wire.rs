//! What goes through the pipes: from the app to this program, and from there to the locked one.

use std::io::{self, Read, Write};

use crate::{LONGEST_SIDE, MOST_PIXELS, MOST_TEXT, languages};

/// The first byte from the locked program. It gets nothing before it.
pub const LOCKED: u8 = b'L';
/// Then comes this and the words, if all went well.
pub const DONE: u8 = 0;
pub const FAILED: u8 = 1;

/// The most bytes in an answer. A character has up to four.
const LARGEST_ANSWER: usize = MOST_TEXT * 4;
/// The longest name of a language that a system has.
const LONGEST_TAG: usize = 64;

/// A grey picture.
pub struct Picture {
    pub width: u32,
    pub height: u32,
    /// A byte for each pixel, row after row.
    pub pixels: Vec<u8>,
}

impl Picture {
    /// From the app: the length of the system's language and its name, then as in [`Self::read`].
    /// The number is the language's place in [`languages::LANGUAGES`].
    pub fn read_from_app(from: &mut impl Read) -> io::Result<(u8, Self)> {
        let mut tag = vec![0; usize::from(read_byte(from)?)];
        if tag.len() > LONGEST_TAG {
            return Err(io::ErrorKind::InvalidData.into());
        }
        from.read_exact(&mut tag)?;
        let language = languages::find(&String::from_utf8_lossy(&tag));
        Ok((language, Self::read(from)?))
    }

    pub fn write(&self, to: &mut impl Write) -> io::Result<()> {
        to.write_all(&self.width.to_le_bytes())?;
        to.write_all(&self.height.to_le_bytes())?;
        to.write_all(&self.pixels)?;
        to.flush()
    }

    /// Two sizes, then the pixels.
    pub fn read(from: &mut impl Read) -> io::Result<Self> {
        let (width, height) = read_sizes(from)?;
        let mut pixels = vec![0; width as usize * height as usize];
        from.read_exact(&mut pixels)?;
        Ok(Self { width, height, pixels })
    }
}

/// Refuses a wrong size before there is any memory for it.
fn read_sizes(from: &mut impl Read) -> io::Result<(u32, u32)> {
    let (width, height) = (read_number(from)?, read_number(from)?);
    let sides = 1..=LONGEST_SIDE;
    if sides.contains(&width)
        && sides.contains(&height)
        && width as usize * height as usize <= MOST_PIXELS
    {
        Ok((width, height))
    } else {
        Err(io::ErrorKind::InvalidData.into())
    }
}

fn read_number(from: &mut impl Read) -> io::Result<u32> {
    let mut number = [0; 4];
    from.read_exact(&mut number)?;
    Ok(u32::from_le_bytes(number))
}

pub fn read_byte(from: &mut impl Read) -> io::Result<u8> {
    let mut byte = [0];
    from.read_exact(&mut byte)?;
    Ok(byte[0])
}

pub fn write_words(to: &mut impl Write, words: &str) -> io::Result<()> {
    let size = u32::try_from(words.len()).map_err(|_| io::ErrorKind::InvalidInput)?;
    to.write_all(&size.to_le_bytes())?;
    to.write_all(words.as_bytes())?;
    to.flush()
}

/// Reads an answer, and nothing of it if it says that it is too long.
pub fn read_words(from: &mut impl Read) -> io::Result<Vec<u8>> {
    let size = read_number(from)? as usize;
    if size > LARGEST_ANSWER {
        return Err(io::ErrorKind::InvalidData.into());
    }
    let mut words = vec![0; size];
    from.read_exact(&mut words)?;
    Ok(words)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn from_app(width: u32, height: u32, tag: &[u8], pixels: usize) -> Vec<u8> {
        let mut bytes = vec![tag.len() as u8];
        bytes.extend(tag);
        bytes.extend([width.to_le_bytes(), height.to_le_bytes()].concat());
        bytes.resize(bytes.len() + pixels, 7);
        bytes
    }

    #[test]
    fn a_picture_arrives_as_it_was_sent() {
        let bytes = from_app(3, 2, b"de_AT.UTF-8", 6);
        let (language, picture) = Picture::read_from_app(&mut &bytes[..]).unwrap();
        assert_eq!(languages::LANGUAGES[usize::from(language)].name, "deu");
        let mut sent = Vec::new();
        picture.write(&mut sent).unwrap();
        let arrived = Picture::read(&mut &sent[..]).unwrap();
        assert_eq!((arrived.width, arrived.height), (3, 2));
        assert_eq!(arrived.pixels, [7; 6]);
    }

    #[test]
    fn a_picture_that_lies_about_its_size_is_refused() {
        let most = MOST_PIXELS as u32;
        for (width, height, pixels) in [
            (0, 5, 0),
            (5, 0, 0),
            (u32::MAX, u32::MAX, 10),
            (LONGEST_SIDE + 1, 1, LONGEST_SIDE as usize + 1),
            (LONGEST_SIDE, most / LONGEST_SIDE + 1, 10),
            (3, 2, 5),
        ] {
            let bytes = from_app(width, height, b"en", pixels);
            assert!(Picture::read_from_app(&mut &bytes[..]).is_err(), "{width}x{height}");
        }
    }

    #[test]
    fn a_language_with_an_endless_name_is_refused() {
        let long = from_app(1, 1, &[b'a'; LONGEST_TAG + 1], 1);
        assert!(Picture::read_from_app(&mut &long[..]).is_err());
    }

    #[test]
    fn an_answer_that_is_too_long_is_refused() {
        let mut answer = (LARGEST_ANSWER as u32 + 1).to_le_bytes().to_vec();
        answer.resize(LARGEST_ANSWER + 5, b'a');
        assert!(read_words(&mut &answer[..]).is_err());
    }
}
