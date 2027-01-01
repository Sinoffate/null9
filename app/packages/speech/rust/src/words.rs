//! Turns any text into plain English letters for Flite.
//!
//! Flite is old C code, and the text can come from other people. Some numbers make it read
//! outside its memory, so numbers and signs become words here. It only ever gets letters,
//! spaces and `. , ! ? ; : ' -`, in short pieces.

use unicode_normalization::UnicodeNormalization;

/// The most letters in one piece. Flite holds all of a piece in memory while it works.
const PIECE: usize = 300;
/// Longer than any word that people say.
const WORD: usize = 40;

const SMALL: [&str; 20] = [
    "zero",
    "one",
    "two",
    "three",
    "four",
    "five",
    "six",
    "seven",
    "eight",
    "nine",
    "ten",
    "eleven",
    "twelve",
    "thirteen",
    "fourteen",
    "fifteen",
    "sixteen",
    "seventeen",
    "eighteen",
    "nineteen",
];
const TENS: [&str; 10] =
    ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"];

/// What to say, in order. Empty if there is nothing that Flite can say.
pub(crate) fn pieces(text: &str) -> Vec<String> {
    cut(&plain(text))
}

fn plain(text: &str) -> String {
    let letters: Vec<char> = text.nfkd().collect();
    let mut plain = String::new();
    let mut money = None;
    let mut at = 0;
    while at < letters.len() {
        let letter = letters[at];
        if letter.is_ascii_digit() {
            let (words, used) = number(&letters[at..]);
            plain.push(' ');
            plain.push_str(&words);
            plain.push(' ');
            if let Some(name) = money.take() {
                plain.push_str(name);
                plain.push(' ');
            }
            at += used;
            continue;
        }
        at += 1;
        let number_next = letters.get(at).is_some_and(char::is_ascii_digit);
        let word = match letter {
            'a'..='z' | 'A'..='Z' | '.' | ',' | '!' | '?' | ';' | ':' | '\'' | '-' => {
                plain.push(letter);
                continue;
            }
            // The accents that belong to the letters before them.
            '\u{300}'..='\u{36f}' => continue,
            '‘' | '’' => "'",
            '–' | '—' => ", ",
            'ß' => "ss",
            'æ' | 'Æ' => "ae",
            'œ' | 'Œ' => "oe",
            'ø' | 'Ø' => "o",
            'ł' | 'Ł' => "l",
            'đ' | 'Đ' | 'ð' | 'Ð' => "d",
            'þ' | 'Þ' => "th",
            'ı' => "i",
            '&' => " and ",
            '%' => " percent ",
            '@' => " at ",
            '+' => " plus ",
            '=' => " equals ",
            '$' | '€' | '£' => {
                let name = match letter {
                    '$' => "dollars",
                    '€' => "euros",
                    _ => "pounds",
                };
                if number_next {
                    money = Some(name);
                }
                " "
            }
            _ => " ",
        };
        plain.push_str(word);
    }
    plain
}

/// The number that these start with as words, and how many of them it took.
fn number(letters: &[char]) -> (String, usize) {
    let digits_from =
        |from: usize| letters[from..].iter().take_while(|letter| letter.is_ascii_digit()).count();
    let mut end = digits_from(0);
    let mut whole: String = letters[..end].iter().collect();
    // As in 1,000,000.
    while end <= 3 * whole.len() && letters.get(end) == Some(&',') && digits_from(end + 1) == 3 {
        if whole.len() > 9 || (whole.len() == end && end > 3) {
            break;
        }
        whole.extend(&letters[end + 1..end + 4]);
        end += 4;
    }
    let mut words = match whole.parse::<u64>() {
        // Such as a phone number, or the 05 in 12:05.
        _ if whole.len() > 12 || (whole.len() > 1 && whole.starts_with('0')) => spelled(&whole),
        // The years, as people say them.
        Ok(year @ 1100..=1999) if whole.len() == end && year % 100 > 9 => {
            format!("{} {}", counted(year / 100), counted(year % 100))
        }
        Ok(value) => counted(value),
        Err(_) => spelled(&whole),
    };
    if letters.get(end) == Some(&'.') && digits_from(end + 1) > 0 {
        let after = digits_from(end + 1);
        let digits: String = letters[end + 1..end + 1 + after].iter().collect();
        words = format!("{words} point {}", spelled(&digits));
        end += 1 + after;
    } else if let Some(ending) = letters.get(end..end + 2)
        && !letters.get(end + 2).is_some_and(char::is_ascii_alphanumeric)
        && ["st", "nd", "rd", "th"].iter().any(|known| known.chars().eq(ending.iter().copied()))
    {
        words = placed(&words);
        end += 2;
    }
    (words, end)
}

/// Such as "four two" for 42.
fn spelled(digits: &str) -> String {
    let words: Vec<_> = digits.bytes().map(|digit| SMALL[usize::from(digit - b'0')]).collect();
    words.join(" ")
}

/// Such as "forty two" for 42.
fn counted(value: u64) -> String {
    let rest = |value: u64| if value == 0 { String::new() } else { format!(" {}", counted(value)) };
    match value {
        0..20 => SMALL[value as usize].into(),
        20..100 => format!("{}{}", TENS[value as usize / 10], rest(value % 10)),
        100..1000 => format!("{} hundred{}", counted(value / 100), rest(value % 100)),
        _ => {
            let (size, name) = match value {
                1_000_000_000.. => (1_000_000_000, "billion"),
                1_000_000.. => (1_000_000, "million"),
                _ => (1000, "thousand"),
            };
            format!("{} {name}{}", counted(value / size), rest(value % size))
        }
    }
}

/// Such as "forty second" for "forty two".
fn placed(words: &str) -> String {
    let (start, last) = words.rsplit_once(' ').map_or(("", words), |(start, last)| (start, last));
    let last = match last {
        "one" => "first".into(),
        "two" => "second".into(),
        "three" => "third".into(),
        "five" => "fifth".into(),
        "eight" => "eighth".into(),
        "nine" => "ninth".into(),
        "twelve" => "twelfth".into(),
        _ => match last.strip_suffix('y') {
            Some(tens) => format!("{tens}ieth"),
            None => format!("{last}th"),
        },
    };
    format!("{start} {last}").trim_start().into()
}

/// Cuts plain text at the end of a sentence if it can, or else between words.
fn cut(plain: &str) -> Vec<String> {
    let mut pieces = Vec::new();
    let mut piece = String::new();
    // Up to the end of the last sentence in the piece.
    let mut sentence = 0;
    for word in plain.split_ascii_whitespace() {
        // Plain text has only letters of one byte.
        for word in word.as_bytes().chunks(WORD) {
            while piece.len() + 1 + word.len() > PIECE {
                let end = if sentence > 0 { sentence } else { piece.len() };
                let left = piece.split_off(end).trim_start().to_string();
                pieces.push(std::mem::replace(&mut piece, left));
                sentence = 0;
            }
            if !piece.is_empty() {
                piece.push(' ');
            }
            piece.extend(word.iter().map(|letter| char::from(*letter)));
            if piece.ends_with(['.', '!', '?']) {
                sentence = piece.len();
            }
        }
    }
    pieces.push(piece);
    pieces.retain(|piece| piece.contains(|letter: char| letter.is_ascii_alphabetic()));
    pieces
}

#[cfg(test)]
mod tests {
    use super::*;

    fn said(text: &str) -> String {
        pieces(text).join("|")
    }

    #[test]
    fn keeps_plain_text() {
        let text = "Don't go left, it's a trap! Ok? Well-known: yes; no.";
        assert_eq!(said(text), text);
    }

    #[test]
    fn says_numbers() {
        for (text, words) in [
            ("0", "zero"),
            ("42 hp", "forty two hp"),
            ("B2", "B two"),
            ("100", "one hundred"),
            ("9000", "nine thousand"),
            ("1,234,567", "one million two hundred thirty four thousand five hundred sixty seven"),
            ("1,2,3", "one , two , three"),
            ("3000000001", "three billion one"),
            ("1999", "nineteen ninety nine"),
            ("2026", "two thousand twenty six"),
            ("12:05", "twelve : zero five"),
            ("99.9%", "ninety nine point nine percent"),
            ("$5", "five dollars"),
            ("$1,000.50.77", "one thousand point five zero dollars . seventy seven"),
            ("1st 2nd 3rd 12th 20th 21st", "first second third twelfth twentieth twenty first"),
            ("1234567890123", "one two three four five six seven eight nine zero one two three"),
        ] {
            assert_eq!(said(text), words, "{text}");
        }
    }

    #[test]
    fn takes_accents_and_signs_off() {
        assert_eq!(said("Über café, naïve straße"), "Uber cafe, naive strasse");
        assert_eq!(said("it’s “here” & now"), "it's here and now");
        assert_eq!(said("ﬁne ② <b>x</b> %s%n"), "fine two b x b percent s percent n");
        assert_eq!(said("🎉 привет 你好 ... "), "");
        assert_eq!(said(""), "");
    }

    #[test]
    fn cuts_long_text() {
        let sentence = "Watch the door on the left. ";
        let many = pieces(&sentence.repeat(50));
        assert!(many.iter().all(|piece| piece.ends_with("left.")));
        assert_eq!(many.join(" "), sentence.repeat(50).trim());

        // What is left after a sentence can be nearly a whole piece itself.
        let short_first = format!("Hi. {}{}", "abcdefghi ".repeat(29), "b".repeat(WORD));
        let many = pieces(&short_first);
        assert!(many.iter().all(|piece| piece.len() <= PIECE));
        assert_eq!(many.join(" "), short_first);

        let mut nasty = "a".repeat(5000);
        nasty += &"7".repeat(5000);
        nasty += &"1,000".repeat(1000);
        nasty += &"-".repeat(1000);
        for piece in pieces(&nasty) {
            assert!(piece.len() <= PIECE);
            assert!(piece.split(' ').all(|word| word.len() <= WORD));
        }
    }

    #[test]
    fn lets_nothing_else_through() {
        let every: String = (0..=u32::from(char::MAX)).filter_map(char::from_u32).collect();
        for piece in pieces(&every) {
            assert!(
                piece
                    .chars()
                    .all(|letter| { letter.is_ascii_alphabetic() || " .,!?;:'-".contains(letter) })
            );
        }
    }
}
