//! How the rules read a text. People write the same word in many ways, so both the text and the
//! blocked words are made plain first. None of this takes longer than the text is long.

use std::collections::HashMap;

use unicode_normalization::{UnicodeNormalization, char::is_combining_mark};

use crate::text::is_invisible;

/// The longest entry in a list of blocked words.
const WORD_CHARS: usize = 100;
/// A star after fewer letters would find too much.
const LETTERS_BEFORE_STAR: usize = 3;

/// The endings of addresses that count as a link without `https://` in front. Only common ones
/// that are no word and no kind of file, because people forget the space after a full stop.
const ENDINGS: &[&str] = &[
    "app", "au", "biz", "br", "ca", "cc", "ch", "club", "cn", "com", "cz", "de", "dev", "dk",
    "edu", "eu", "fi", "fr", "gg", "gov", "icu", "info", "io", "jp", "ly", "net", "nl", "online",
    "org", "pl", "ru", "shop", "site", "store", "tv", "uk", "ws", "xyz",
];

/// A text as the rules read it: small letters without accents, and without signs that nobody
/// sees. Once more without the signs that format a text, because `b**a**d` reads as one word.
pub struct Plain {
    texts: Vec<String>,
}

impl Plain {
    pub fn new(text: &str) -> Self {
        let text = plain(&without_mentions(text));
        let is_format = |c| matches!(c, '*' | '_' | '~' | '|' | '`' | '\\');
        let unformatted = text.contains(is_format).then(|| text.replace(is_format, ""));
        Self { texts: [text].into_iter().chain(unformatted).collect() }
    }

    /// What two texts have in common that people would call the same. Empty for an empty one.
    pub fn gist(&self) -> String {
        let text = self.texts.last().map_or("", String::as_str);
        let parts = parts(text);
        // Something like a row of emoji has no words.
        if parts.is_empty() { text.split_whitespace().collect() } else { parts.join(" ") }
    }

    pub fn has_link(&self) -> bool {
        self.texts.iter().any(|text| has_link(text))
    }
}

/// Mentions are written `<@user id>`, and an id is no word.
fn without_mentions(text: &str) -> String {
    let mut pieces = text.split("<@");
    let mut kept = pieces.next().unwrap_or_default().to_owned();
    for piece in pieces {
        kept.push(' ');
        match piece.split_once('>') {
            Some((id, rest)) if id.parse::<uuid::Uuid>().is_ok() => kept.push_str(rest),
            _ => kept.push_str(piece),
        }
    }
    kept
}

fn plain(text: &str) -> String {
    text.nfkd()
        .flat_map(char::to_lowercase)
        .filter(|&c| !is_accent(c) && !is_invisible(c))
        .map(|c| match c {
            'ς' => 'σ',
            'ı' => 'i',
            c => c,
        })
        // Puts together again what is a letter of its own, as in Korean.
        .nfc()
        .collect()
}

/// Marks that a word can do without. Those that make another letter in Japanese or the scripts
/// of India are not among them.
fn is_accent(c: char) -> bool {
    matches!(c, '\u{300}'..='\u{36F}' | '\u{591}'..='\u{5BD}' | '\u{5BF}' | '\u{5C1}' | '\u{5C2}'
        | '\u{5C4}' | '\u{5C5}' | '\u{5C7}' | '\u{610}'..='\u{61A}' | '\u{640}'
        | '\u{64B}'..='\u{65F}' | '\u{670}' | '\u{6D6}'..='\u{6DC}' | '\u{1AB0}'..='\u{1AFF}'
        | '\u{1DC0}'..='\u{1DFF}' | '\u{200C}' | '\u{200D}' | '\u{20D0}'..='\u{20FF}'
        | '\u{FE0E}' | '\u{FE0F}' | '\u{FE20}'..='\u{FE2F}')
}

fn is_letter(c: char) -> bool {
    c.is_alphanumeric() || is_combining_mark(c)
}

/// Scripts that put no spaces between words: Thai, Lao, Burmese, Khmer, Japanese and Chinese.
/// Nobody can tell there where a word ends, so each sign counts as one.
fn stands_alone(c: char) -> bool {
    matches!(c, '\u{E00}'..='\u{EFF}' | '\u{1000}'..='\u{109F}' | '\u{1780}'..='\u{17FF}'
        | '\u{3040}'..='\u{30FF}' | '\u{31F0}'..='\u{31FF}' | '\u{3400}'..='\u{4DBF}'
        | '\u{4E00}'..='\u{9FFF}' | '\u{F900}'..='\u{FAFF}' | '\u{20000}'..='\u{3FFFF}')
}

/// The words of a plain text.
fn parts(text: &str) -> Vec<&str> {
    let mut parts = Vec::new();
    let mut from = None;
    for (at, c) in text.char_indices() {
        let is_part = is_letter(c);
        if is_part && !stands_alone(c) {
            from.get_or_insert(at);
            continue;
        }
        if let Some(from) = from.take() {
            parts.push(&text[from..at]);
        }
        if is_part {
            parts.push(&text[at..at + c.len_utf8()]);
        }
    }
    parts.extend(from.map(|from| &text[from..]));
    parts
}

/// An entry in the list of blocked words.
pub struct Word {
    parts: Vec<String>,
    /// It ended in a star, so the last part only has to start like this.
    finds_longer: bool,
}

impl Word {
    /// Says what is wrong with an entry that can't be used.
    pub fn read(typed: &str) -> Result<Self, &'static str> {
        if typed.chars().count() > WORD_CHARS {
            return Err("is longer than 100 characters");
        }
        let (text, mut finds_longer) = match typed.strip_suffix('*') {
            Some(text) => (text, true),
            None => (typed, false),
        };
        if text.contains('*') {
            return Err("has a star that is not at the end");
        }
        let text = plain(text);
        let parts: Vec<String> = parts(&text).into_iter().map(str::to_owned).collect();
        let Some(last) = parts.last() else { return Err("has no letters or digits") };
        if finds_longer {
            if text.ends_with(|c| !is_letter(c)) {
                return Err("has a star that is not right after a letter");
            }
            // Where no spaces are, what follows never matters.
            let alone = last.starts_with(stands_alone);
            let letters = if alone { text.chars().count() } else { last.chars().count() };
            if letters < LETTERS_BEFORE_STAR {
                return Err("needs at least 3 letters before the star");
            }
            finds_longer = !alone;
        }
        Ok(Self { parts, finds_longer })
    }

    /// Equal for those that find the same.
    pub fn key(&self) -> String {
        format!("{}{}", self.parts.join(" "), if self.finds_longer { "*" } else { "" })
    }
}

/// All blocked words of a server, as a tree with one part of them on each branch. So looking
/// through a text takes as long for a thousand of them as for one.
pub struct Words {
    branches: Vec<Branch>,
    /// How many bytes the longest part before a star has.
    longest_start: usize,
}

#[derive(Default)]
struct Branch {
    next: HashMap<String, usize>,
    /// The entry that ends here, by its number in the list.
    ends: Option<usize>,
    /// Those that end with a part before a star.
    starts: HashMap<String, usize>,
}

impl Words {
    /// Entries that can't be read are left out. None are stored.
    pub fn new(typed: &[String]) -> Self {
        let mut words = Self { branches: vec![Branch::default()], longest_start: 0 };
        for (number, typed) in typed.iter().enumerate() {
            if let Ok(word) = Word::read(typed) {
                words.add(number, word);
            }
        }
        words
    }

    fn add(&mut self, number: usize, mut word: Word) {
        let start = if word.finds_longer { word.parts.pop() } else { None };
        let mut at = 0;
        for part in word.parts {
            let new = self.branches.len();
            at = *self.branches[at].next.entry(part).or_insert(new);
            if at == new {
                self.branches.push(Branch::default());
            }
        }
        match start {
            Some(start) => {
                self.longest_start = self.longest_start.max(start.len());
                self.branches[at].starts.entry(start).or_insert(number);
            }
            None => {
                self.branches[at].ends.get_or_insert(number);
            }
        }
    }

    /// The number of the first entry that the text holds.
    pub fn find(&self, text: &Plain) -> Option<usize> {
        text.texts.iter().find_map(|text| {
            let parts = parts(text);
            (0..parts.len()).find_map(|from| self.find_at(&parts[from..]))
        })
    }

    fn find_at(&self, parts: &[&str]) -> Option<usize> {
        let mut at = &self.branches[0];
        for part in parts {
            if !at.starts.is_empty() {
                let ends = part.char_indices().map(|(at, c)| at + c.len_utf8());
                let mut starts = ends.take_while(|end| *end <= self.longest_start);
                let found = starts.find_map(|end| at.starts.get(&part[..end]));
                if found.is_some() {
                    return found.copied();
                }
            }
            at = &self.branches[*at.next.get(*part)?];
            if at.ends.is_some() {
                return at.ends;
            }
        }
        None
    }
}

/// Whether a plain text holds what an app shows as a link, or what people would type into a
/// browser.
fn has_link(text: &str) -> bool {
    let starts = |scheme: &str| {
        let mut rest = text.split(scheme).skip(1);
        rest.any(|rest| rest.starts_with(|c: char| !c.is_whitespace()))
    };
    if starts("http://") || starts("https://") {
        return true;
    }
    let is_inside = |c: char| is_letter(c) || matches!(c, '.' | '-' | '/' | '@' | '%');
    text.split(|c| !is_inside(c)).any(|piece| {
        let mut segments = piece.split('/').enumerate().peekable();
        while let Some((number, segment)) = segments.next() {
            let leads_on = number == 0 && segments.peek().is_some_and(|(_, next)| !next.is_empty());
            if is_site(segment, leads_on) {
                return true;
            }
        }
        false
    })
}

/// Whether this is the name of a website. `leads_on` is for one with a path behind it, which
/// can have any ending.
fn is_site(text: &str, leads_on: bool) -> bool {
    // An email address is none.
    if text.contains('@') {
        return false;
    }
    let labels: Vec<&str> = text.trim_matches(|c| !is_letter(c)).split('.').collect();
    let [.., before, ending] = labels[..] else { return false };
    if labels.iter().any(|label| label.is_empty() || label.contains('%')) {
        return false;
    }
    let could_be = ending.chars().count() >= 2 && !ending.starts_with(|c: char| c.is_numeric());
    could_be && (leads_on || labels[0] == "www" && before != "www" || ENDINGS.contains(&ending))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn finds(words: &[&str], text: &str) -> Option<usize> {
        let words: Vec<String> = words.iter().map(|word| (*word).to_owned()).collect();
        Words::new(&words).find(&Plain::new(text))
    }

    #[test]
    fn finds_a_word_however_it_is_written() {
        for text in [
            "darn",
            "oh DARN!",
            "dárn it",
            "d\u{200B}a\u{AD}rn",
            "ｄａｒｎ",
            "**d**arn",
            "`darn`",
            "||da||rn",
            "so_darn_slow",
            "first line\ndarn",
            "(darn)",
        ] {
            assert_eq!(finds(&["other", "Darn"], text), Some(1), "{text}");
        }
        // The other way round, too.
        assert!(finds(&["Café"], "a cafe").is_some());
        assert!(finds(&["ΟΔΟΣ"], "οδος").is_some());
    }

    #[test]
    fn leaves_harmless_words_alone() {
        for text in ["darning socks", "a d a r n", "", "...", "da rn"] {
            assert_eq!(finds(&["darn"], text), None, "{text}");
        }
        // An id is no word, and neither is a part of one.
        let id = uuid::Uuid::from_u128(0xabcd);
        assert_eq!(finds(&["abcd", "00000000abcd", "0000"], &format!("<@{id}>")), None);
        assert!(finds(&["abcd"], "<@abcd>").is_some());
    }

    #[test]
    fn finds_phrases_and_longer_words() {
        assert!(finds(&["free gold"], "get FREE, gold now").is_some());
        assert!(finds(&["free gold"], "free golden").is_none());
        assert!(finds(&["free gold"], "free the gold").is_none());
        assert!(finds(&["free gold*"], "free golden").is_some());
        assert!(finds(&["don't"], "don't").is_some());
        assert!(finds(&["scam*"], "scammers").is_some());
        assert!(finds(&["scam*"], "scam").is_some());
        assert!(finds(&["scam*"], "a sca").is_none());
        // A longer phrase that stops halfway doesn't hide a shorter one.
        assert_eq!(finds(&["a b c", "b"], "a b d"), Some(1));
        assert_eq!(finds(&["a b c", "b cat*", "a*"], "a b cats"), Some(1));
    }

    #[test]
    fn finds_words_in_scripts_without_spaces() {
        assert!(finds(&["詐欺"], "これは詐欺です").is_some());
        assert!(finds(&["詐欺"], "詐 and 欺る").is_none());
        assert!(finds(&["がく"], "かく").is_none());
        assert!(finds(&["바보"], "바보 같은").is_some());
        assert!(finds(&["바보"], "바보같은").is_none());
        assert!(finds(&["바보같*"], "바보같은").is_some());
    }

    #[test]
    fn says_what_is_wrong_with_an_entry() {
        for bad in ["", "  ", "!?", "*", "ab*", "a*b", "**abc", "the ab*", "abc *", "バ*"] {
            assert!(Word::read(bad).is_err(), "{bad}");
        }
        assert!(Word::read(&"a".repeat(101)).is_err());
        for good in ["a", "abc*", "the abc*", "42", "바보야*", "詐欺師*"] {
            assert!(Word::read(good).is_ok(), "{good}");
        }
        let key = |typed| Word::read(typed).map(|word| word.key()).unwrap();
        assert_eq!(key("Café!"), key("cafe"));
        assert_ne!(key("cafe*"), key("cafe"));
    }

    #[test]
    fn tells_links_from_other_text() {
        for link in [
            "https://example.org",
            "see HTTP://10.0.0.1:80/x",
            "www.example.museum",
            "wiki.example.org/netcode",
            "go to skins.example.net.",
            "(skins.example.net)",
            "[free](example.zip/x)",
            "skins**.**example.net",
            "ｓｋｉｎｓ.example.net",
            "either/example.com",
            "münchen.de",
            "example.com:8080",
        ] {
            assert!(Plain::new(link).has_link(), "{link}");
        }
        for text in [
            "hello.it works",
            "e.g. this",
            "version 1.2.3",
            "main.rs and notes.md",
            "src/main.rs",
            "1.5/2",
            "and/or",
            "wait...what",
            "https:// is a scheme",
            "ann@example.org",
            "www.",
            "",
        ] {
            assert!(!Plain::new(text).has_link(), "{text}");
        }
    }

    #[test]
    fn the_same_text_has_the_same_gist() {
        let gist = |text| Plain::new(text).gist();
        for same in ["buy  now", "Buy now!!!", "**buy** now", "búy\nnow"] {
            assert_eq!(gist(same), "buy now", "{same}");
        }
        assert_ne!(gist("buy now"), gist("buynow"));
        assert_eq!(gist("🎉 🎉"), gist("🎉🎉"));
        assert_ne!(gist("🎉"), gist("🎈"));
        assert_eq!(gist(" \n"), "");
    }

    /// Run with `--release -- --ignored --nocapture` for numbers that mean something.
    #[test]
    #[ignore = "only measures"]
    fn how_long_a_thousand_words_take() {
        let typed: Vec<String> = (0..1_000).map(|n| format!("blocked{n} phrase{n}*")).collect();
        let text = "a message that holds nothing blocked1 ".repeat(8_000 / 38);
        let short = "see you tonight at eight, I will bring the snacks";
        let time = |what: &str, work: &dyn Fn()| {
            let start = std::time::Instant::now();
            (0..1_000).for_each(|_| work());
            println!("{what}: {:?}", start.elapsed() / 1_000);
        };
        let words = Words::new(&typed);
        time("reading the list", &|| drop(std::hint::black_box(Words::new(&typed))));
        time("the longest message", &|| {
            assert_eq!(std::hint::black_box(words.find(&Plain::new(&text))), None);
        });
        time("a short message", &|| {
            assert_eq!(std::hint::black_box(words.find(&Plain::new(short))), None);
        });
    }
}
