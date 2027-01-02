//! Finds names that are easy to mistake for each other.

use unicode_normalization::UnicodeNormalization;
use unicode_security::confusable_detection::skeleton;

// The app has the same rules, in `call-keys/bridge/src/names.rs`. A test compares the two.

/// What a name looks like, without case, spaces, accents and the difference between
/// letters that look alike. Two names look alike if they share a shape. A name that shows
/// nothing has none.
///
/// Which letters look alike comes from Unicode's own list, in its technical standard 39.
/// This is for warnings only: names that share no shape can still be mistaken.
pub fn name_shapes(name: &str) -> Vec<String> {
    let name: String = name.nfkd().filter(|&c| !is_unseen(c)).collect();
    // The list goes by case, so a letter can look like another one before or after it is
    // made small. A capital I looks like a small L, and its small letter does not.
    let mut shapes = vec![shape(&name), shape(&skeleton(&name).collect::<String>())];
    shapes.dedup();
    shapes.retain(|shape| !shape.is_empty());
    shapes
}

fn shape(name: &str) -> String {
    skeleton(&name.to_lowercase())
        .filter(|&c| !is_unseen(c))
        .map(|c| if c == 'i' { 'l' } else { c })
        .collect()
}

fn is_unseen(c: char) -> bool {
    // Accents, and the Braille sign without dots, which does not count as a space.
    c.is_whitespace() || matches!(c, '\u{300}'..='\u{36f}' | '\u{2800}')
}

#[cfg(test)]
mod tests {
    #[test]
    fn the_rules_are_those_of_the_app() {
        let rules = |source: &'static str| {
            let start = source.find("pub fn name_shapes").unwrap();
            let end = source.find("#[cfg(test)]").unwrap();
            &source[start..end]
        };
        let apps = include_str!("../../call-keys/bridge/src/names.rs");
        assert_eq!(rules(include_str!("names.rs")), rules(apps));
    }
}
