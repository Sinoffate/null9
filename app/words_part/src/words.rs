//! Reads the words with Tesseract, and leaves out what is none.

use std::{
    ffi::{CString, c_char, c_void},
    slice,
};

use words_part::{MOST_PIXELS, MOST_TEXT, languages::LANGUAGES, plain, wire::Picture};

/// Small letters are easier to read twice as large. A picture with many pixels grows less, for
/// the memory and the time.
const LARGER: f32 = 2.0;
const MOST_LARGE_PIXELS: usize = MOST_PIXELS * 2;

/// Leaves, bricks and icons look like short words. So these only count if Tesseract is sure,
/// in percent. In 8 pictures of games this took 57 wrong words down to 13, and no right one.
const SHORT: usize = 3;
const SURE: f32 = 60.0;

#[repr(C)]
struct Data {
    name: *const c_char,
    data: *const u8,
    size: usize,
}

type Word = extern "C" fn(*mut c_void, *const c_char, usize, f32, bool);

unsafe extern "C" {
    fn null9_be_silent();
    fn null9_load(given: *const Data, count: usize) -> bool;
    fn null9_read(
        pixels: *const u8,
        width: i32,
        height: i32,
        scale: f32,
        word: Word,
        to: *mut c_void,
    ) -> bool;
}

/// Call this before a picture arrives.
pub fn be_silent() {
    // SAFETY: it only changes settings.
    unsafe { null9_be_silent() };
}

/// Gets ready to read English and this one, which can be English too. False if that fails.
pub fn load(language: u8) -> bool {
    let mut wanted = vec![&LANGUAGES[0]];
    if language != 0 {
        let Some(other) = LANGUAGES.get(usize::from(language)) else { return false };
        wanted.push(other);
    }
    let names: Vec<CString> =
        wanted.iter().filter_map(|language| CString::new(language.name).ok()).collect();
    let given: Vec<Data> = names
        .iter()
        .zip(&wanted)
        .map(|(name, language)| Data {
            name: name.as_ptr(),
            data: language.data.as_ptr(),
            size: language.data.len(),
        })
        .collect();
    // SAFETY: Tesseract copies all of it before the call is over.
    unsafe { null9_load(given.as_ptr(), given.len()) }
}

/// The words of a picture, after [`load`]. `None` if anything went wrong.
pub fn read(picture: &Picture) -> Option<String> {
    let pixels = picture.pixels.len();
    if pixels != picture.width as usize * picture.height as usize {
        return None;
    }
    let scale = LARGER.min((MOST_LARGE_PIXELS as f32 / pixels as f32).sqrt());
    let mut words = Words::default();
    // SAFETY: there are as many pixels as the sizes say, which are far from the largest `i32`.
    // Everything stays until the call is over, and `take` gets `words` back.
    let done = unsafe {
        null9_read(
            picture.pixels.as_ptr(),
            picture.width as i32,
            picture.height as i32,
            scale,
            take,
            (&raw mut words).cast(),
        )
    };
    done.then_some(words.text)
}

extern "C" fn take(to: *mut c_void, text: *const c_char, size: usize, sure: f32, first: bool) {
    // SAFETY: `read` gave us its words, which nobody else uses now, and the text has this size.
    let (words, text) =
        unsafe { (&mut *to.cast::<Words>(), slice::from_raw_parts(text.cast::<u8>(), size)) };
    words.add(text, sure, first);
}

#[derive(Default)]
struct Words {
    text: String,
    characters: usize,
    /// A line has begun, but none of its words counted yet.
    is_new_line: bool,
    is_full: bool,
}

impl Words {
    fn add(&mut self, word: &[u8], sure: f32, starts_line: bool) {
        self.is_new_line |= starts_line;
        let Ok(word) = std::str::from_utf8(word) else { return };
        let word = word.trim();
        if self.is_full || !counts(word, sure) {
            return;
        }
        let size = word.chars().count() + 1;
        if self.characters + size > MOST_TEXT {
            // Whole words only, and none from further down.
            self.is_full = true;
            return;
        }
        if !self.text.is_empty() {
            self.text.push(if self.is_new_line { '\n' } else { ' ' });
        }
        self.text.push_str(word);
        self.characters += size;
        self.is_new_line = false;
    }
}

fn counts(word: &str, sure: f32) -> bool {
    if word.chars().any(|c| plain::is_not_plain(c) || c.is_whitespace()) {
        return false;
    }
    let letters = word.chars().filter(|c| c.is_alphanumeric()).count();
    // The words of China, Japan and Korea are short.
    let is_east_asian = word.chars().any(|c| c.is_alphanumeric() && c >= '\u{1100}');
    letters > SHORT || (letters > 0 && (is_east_asian || sure >= SURE))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn words(of: &[(&str, f32, bool)]) -> String {
        let mut words = Words::default();
        for (word, sure, first) in of {
            words.add(word.as_bytes(), *sure, *first);
        }
        words.text
    }

    #[test]
    fn lines_stay_lines() {
        let read = [("Play", 90., true), ("Dota", 90., false), ("Watch", 90., true)];
        assert_eq!(words(&read), "Play Dota\nWatch");
        // Also when the first word of one does not count.
        let read = [("Play", 90., true), ("fe", 20., true), ("Watch", 90., false)];
        assert_eq!(words(&read), "Play\nWatch");
    }

    #[test]
    fn short_words_have_to_be_sure() {
        assert_eq!(words(&[("gun", 95., true), ("wgn", 40., false)]), "gun");
        assert_eq!(words(&[("$2.49", 59., true), ("Heroes", 20., false)]), "Heroes");
        assert_eq!(words(&[("日本", 30., true)]), "日本");
    }

    #[test]
    fn what_is_no_word_is_left_out() {
        let read = [("—|", 99., true), ("  ", 99., true), ("safe\u{202E}exe", 99., true)];
        assert_eq!(words(&read), "");
        assert_eq!(words(&[("next\nline", 99., true)]), "");
        let mut broken = Words::default();
        broken.add(b"word\xFF", 99., true);
        assert_eq!(broken.text, "");
    }

    #[test]
    fn a_long_text_ends_at_a_whole_word() {
        let mut words = Words::default();
        for _ in 0..MOST_TEXT {
            words.add("straße".as_bytes(), 90., false);
        }
        words.add(b"longer", 90., true);
        words.add(b"up", 90., true);
        assert!(words.text.chars().count() <= MOST_TEXT);
        assert!(words.text.chars().count() >= MOST_TEXT - 7);
        assert!(words.text.ends_with("straße"));
    }
}
