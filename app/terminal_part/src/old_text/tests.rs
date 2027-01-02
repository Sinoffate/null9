use super::*;

#[test]
fn a_row_that_was_fine_is_looked_at_again_after_another_pause() {
    let mut text = OldText::default();
    text.add_hidden("first secret");
    assert!(text.is_old("first secret"));
    assert!(text.is_old("a first secret in a longer row"));
    assert!(!text.is_old("second secret"));
    text.add_hidden("second secret");
    assert!(text.is_old("second secret"));
    text.add_known("second secret");
    assert!(!text.is_old("second secret"));
    assert!(text.is_old("first secret"));
}

#[test]
fn asks_about_every_unknown_row_once_there_were_too_many() {
    let mut text = OldText::default();
    for number in 0..MOST_ROWS {
        text.add_hidden(&format!("row {number}."));
    }
    assert!(!text.is_old("something new"));
    text.add_hidden("one more");
    assert!(text.is_old("something new"));
    text.add_known("something new");
    assert!(!text.is_old("something new"));
}
