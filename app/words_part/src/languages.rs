//! The data of each language is a part of this program. So nothing else can ever be loaded.

/// A language that we can read next to English.
pub struct Language {
    /// Its name in Tesseract.
    pub name: &'static str,
    /// Its name in the settings of the system.
    tag: &'static str,
    pub data: &'static [u8],
}

macro_rules! language {
    ($name:literal, $tag:literal) => {
        Language {
            name: $name,
            tag: $tag,
            data: include_bytes!(concat!(env!("OUT_DIR"), "/", $name, ".traineddata")),
        }
    };
}

/// English comes first. `build.rs` gets their data and checks its hash.
pub static LANGUAGES: [Language; 10] = [
    language!("eng", "en"),
    language!("chi_sim", "zh"),
    language!("deu", "de"),
    language!("fra", "fr"),
    language!("ita", "it"),
    language!("jpn", "ja"),
    language!("kor", "ko"),
    language!("por", "pt"),
    language!("rus", "ru"),
    language!("spa", "es"),
];

/// The place of the system's language in [`LANGUAGES`], or 0, which is English, for one that we
/// don't have. `tag` is what the system says, such as "de_AT.UTF-8", "pt-BR" or "zh-Hans-CN".
pub fn find(tag: &str) -> u8 {
    let tag = tag.to_ascii_lowercase();
    let mut parts = tag.split(['-', '_', '.', '@']);
    let first = parts.next().unwrap_or_default();
    // We only have the simplified letters of Chinese.
    if first == "zh" && parts.any(|part| ["hant", "tw", "hk", "mo"].contains(&part)) {
        return 0;
    }
    LANGUAGES.iter().position(|language| language.tag == first).unwrap_or(0) as u8
}

#[cfg(test)]
mod tests {
    use super::*;

    fn name(tag: &str) -> &str {
        LANGUAGES[usize::from(find(tag))].name
    }

    #[test]
    fn finds_what_systems_say() {
        assert_eq!(name("de_AT.UTF-8"), "deu");
        assert_eq!(name("pt-BR"), "por");
        assert_eq!(name("JA"), "jpn");
        assert_eq!(name("zh-Hans-CN"), "chi_sim");
        assert_eq!(name("zh_CN"), "chi_sim");
    }

    #[test]
    fn reads_english_for_all_others() {
        for tag in ["en-US", "", "C", "nl", "zh_TW", "zh-Hant-HK", "../deu", "deu", "🦀"] {
            assert_eq!(name(tag), "eng", "{tag}");
        }
    }
}
