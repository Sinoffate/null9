//! `||Text between bars||` in a message, which the app covers until someone presses it. The
//! app finds it in the same way, in `app/lib/message_body/spoilers.dart`.

use std::collections::HashMap;

/// What stands in place of a spoiler where nobody can open it.
pub const HIDDEN: &str = "[Spoiler]";

/// `text` with "[Spoiler]" in place of each one.
pub fn hide(text: &str) -> String {
    let mut shown = String::with_capacity(text.len());
    let mut done = 0;
    for (start, end) in find(text) {
        shown.push_str(&text[done..start]);
        shown.push_str(HIDDEN);
        done = end;
    }
    shown + &text[done..]
}

/// Where each spoiler starts and ends, with its bars. Bars in code count for nothing, but
/// code between bars is covered.
fn find(text: &str) -> Vec<(usize, usize)> {
    let bytes = text.as_bytes();
    let mut found = Vec::new();
    let mut open: Option<usize> = None;
    let mut dead_ends = DeadEnds::default();
    let mut at = 0;
    while at < bytes.len() {
        at = match bytes[at] {
            b'\\' if bytes.get(at + 1).is_some_and(u8::is_ascii_punctuation) => at + 2,
            b'`' | b'~' => after_code(text, at, open, &mut dead_ends),
            b'|' if bytes.get(at + 1) == Some(&b'|') => {
                open = match open {
                    Some(start) if !text[start + 2..at].trim().is_empty() => {
                        found.push((start, at + 2));
                        None
                    }
                    _ => Some(at),
                };
                at + 2
            }
            _ => at + 1,
        };
    }
    found
}

/// How many of the byte at `at` stand there in a row.
fn run(text: &str, at: usize) -> usize {
    let bytes = text.as_bytes();
    bytes[at..].iter().take_while(|byte| **byte == bytes[at]).count()
}

/// What was searched for in vain, so that nothing is searched twice.
#[derive(Default)]
struct DeadEnds {
    /// Up to where no backticks of a length follow.
    backticks: HashMap<usize, usize>,
    /// The fewest of a sign that open a block of code that never ends.
    fences: HashMap<u8, usize>,
}

/// Where the code ends that starts at `at`, or only these signs if none does. `open` is where
/// the bars are that may start a spoiler. Behind them, a block of code can also start right after
/// the bars and end right before the next ones, and one without an end is no code. Otherwise
/// it would show what someone wanted to hide.
fn after_code(text: &str, at: usize, open: Option<usize>, dead_ends: &mut DeadEnds) -> usize {
    let bytes = text.as_bytes();
    let length = run(text, at);
    let inside = at + length;
    let line = text[..at].rfind('\n').map_or(0, |end| end + 1);
    // In a quote or a list too.
    let before = match open {
        Some(bars) if bars >= line => [&text[line..bars], &text[bars + 2..at]],
        _ => [&text[line..at], ""],
    };
    let starts_line = before.concat().bytes().all(|byte| b" \t>-*.)0123456789".contains(&byte));
    let info = text[inside..].lines().next().unwrap_or_default();
    let never_ends = open.is_some()
        && (info.contains("||")
            || dead_ends.fences.get(&bytes[at]).is_some_and(|fewest| length >= *fewest));
    if length >= 3 && starts_line && (bytes[at] == b'~' || !info.contains('`')) {
        if never_ends {
            return inside;
        }
        let mut end = inside;
        for (index, line) in text[inside..].split_inclusive('\n').enumerate() {
            let marks = line.trim_start_matches([' ', '\t', '>']);
            let rest = marks.trim_start_matches(char::from(bytes[at]));
            if index > 0 && marks.len() - rest.len() >= length {
                if rest.trim().is_empty() {
                    return end + line.len();
                }
                if open.is_some() && rest.starts_with("||") {
                    return end + line.len() - rest.len();
                }
            }
            end += line.len();
        }
        if open.is_none() {
            return end;
        }
        dead_ends.fences.insert(bytes[at], length);
        return inside;
    }
    if bytes[at] == b'~' || dead_ends.backticks.get(&length).is_some_and(|end| at < *end) {
        return inside;
    }
    let mut next = inside;
    while next < bytes.len() {
        if bytes[next] == b'`' {
            let other = run(text, next);
            next += other;
            if other == length {
                return next;
            }
        } else if bytes[next] == b'\n' && {
            let line = text[next + 1..].split('\n').next().unwrap_or_default();
            line.trim().is_empty()
        } {
            // Code within a line goes no further than its paragraph.
            break;
        } else {
            next += 1;
        }
    }
    dead_ends.backticks.insert(length, next);
    inside
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The app's tests read the same file.
    #[test]
    fn finds_what_the_app_covers() {
        let cases: Vec<(String, String)> =
            serde_json::from_str(include_str!("spoilers.json")).unwrap();
        for (text, hidden) in cases {
            assert_eq!(hide(&text), hidden, "{text:?}");
        }
    }

    #[test]
    fn a_message_built_to_be_slow_is_not() {
        let runs: String = (1..125).map(|n| "`".repeat(n) + " ").collect();
        let fences = "||a\n".to_owned() + &"```a\n".repeat(1600);
        for text in ["||".repeat(4000), "`a``b".repeat(1600), runs, "```\n".repeat(2000), fences] {
            let start = std::time::Instant::now();
            hide(&text);
            assert!(start.elapsed().as_millis() < 200);
        }
    }
}
