//! Looks for a message that breaks the reader, or that gets something past it. The app of a viewer
//! reads everything that comes from the person who shares with it.
//!
//! See "Build and test it" in the README of the terminal part.
#![no_main]

use libfuzzer_sys::fuzz_target;
use null9_terminal_picture::{COLUMNS, Cell, LINES, LONGEST, MARKS, Message, ROWS, read_message};
use null9_terminal_picture::{NORMAL_BEHIND, NORMAL_TEXT};

fuzz_target!(|message: &[u8]| {
    let Some(Message::Picture(picture)) = read_message(message) else { return };
    assert!(message.len() <= LONGEST);
    assert!(COLUMNS.contains(&picture.columns) && ROWS.contains(&picture.height));
    assert!(picture.lines.len() <= LINES);
    if let Some((row, column)) = picture.cursor {
        assert!(row < picture.height && column < picture.columns);
    }
    assert!(picture.rows.len() <= usize::from(picture.height));
    assert!(picture.rows.iter().all(|(place, _)| *place < picture.height));
    for (_, row) in &picture.rows {
        assert!(row.iter().map(Cell::columns).sum::<u16>() <= picture.columns);
    }
    // Lines can be from before the terminal got narrower.
    for row in &picture.lines {
        assert!(row.iter().map(Cell::columns).sum::<u16>() <= *COLUMNS.end());
    }
    for cell in picture.lines.iter().flatten().chain(picture.rows.iter().flat_map(|(_, row)| row)) {
        let text = cell.text();
        assert!(text.chars().count() <= 1 + MARKS);
        assert!(!text.chars().any(char::is_control), "{text:?}");
        assert!(
            !text.chars().any(|c| matches!(c, '\u{200b}'..='\u{200f}' | '\u{202a}'..='\u{202e}'
            | '\u{2060}'..='\u{206f}' | '\u{feff}' | '\u{e0000}'..='\u{e0fff}')),
            "{text:?}"
        );
        // Nobody could see it, but it would be copied.
        let style = cell.style;
        if style.text.rgb(NORMAL_TEXT) == style.behind.rgb(NORMAL_BEHIND) {
            assert!(text.chars().all(|c| c == ' '), "{text:?} is hidden");
        }
    }
});
