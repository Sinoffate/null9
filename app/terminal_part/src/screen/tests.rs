use super::*;
use crate::picture::Cell;

const SIZE: Size = Size { columns: 40, rows: 6 };

fn text(row: &Row) -> String {
    row.iter().map(Cell::text).collect()
}

impl Screen {
    fn see(&mut self, side: Side, is_whole: bool) -> Option<Picture> {
        let bytes = self.picture(side, is_whole)?;
        Some(picture::read(&bytes).expect("our own picture is fine"))
    }

    /// All text of the next picture for the call.
    fn call_sees(&mut self) -> String {
        let picture = self.see(Side::Call, false).unwrap_or_default();
        let rows = picture.lines.iter().chain(picture.rows.iter().map(|(_, row)| row));
        rows.map(text).collect::<Vec<_>>().join("|")
    }
}

fn shown() -> Screen {
    let mut screen = Screen::new(SIZE);
    screen.show(false);
    screen
}

#[test]
fn only_what_changed_goes_out_and_only_once() {
    let mut screen = shown();
    screen.print(b"one\r\ntwo\r\n");
    let first = screen.see(Side::Call, false).unwrap();
    assert!(first.is_whole);
    assert_eq!((first.number, first.rows.len(), first.cursor), (1, 6, Some((2, 0))));
    assert_eq!(screen.see(Side::Call, false), None);

    screen.print(b"three");
    let next = screen.see(Side::Call, false).unwrap();
    assert!(!next.is_whole);
    assert_eq!((next.number, next.rows.len(), next.cursor), (2, 1, Some((2, 5))));
    assert_eq!(text(&next.rows[0].1), "three");

    // Printed again, but nothing is different.
    screen.print(b"\rthree");
    assert_eq!(screen.see(Side::Call, false), None);
    screen.print(b"\x1b[?25l");
    assert_eq!(screen.see(Side::Call, false).unwrap().cursor, None);
    assert!(screen.see(Side::Call, true).unwrap().is_whole);
    // The other side has a count of its own.
    assert_eq!(screen.see(Side::Window, false).unwrap().number, 1);
}

#[test]
fn lines_that_leave_at_the_top_arrive_once_and_in_order() {
    let mut screen = shown();
    for side in [Side::Call, Side::Window] {
        screen.see(side, false);
    }
    let mut all = vec![];
    for round in 0..5 {
        for line in 0..10 {
            screen.print(format!("line {round}{line}\r\n").as_bytes());
        }
        let picture = screen.see(Side::Call, false).unwrap();
        assert_eq!(picture.first_line as usize, all.len());
        all.extend(picture.lines.iter().map(text));
    }
    let expected: Vec<_> = (0..45).map(|n| format!("line {n:02}")).collect();
    assert_eq!(all, expected);
    let own: Vec<_> = screen.see(Side::Window, false).unwrap().lines.iter().map(text).collect();
    assert_eq!(own, expected);
}

#[test]
fn a_flood_leaves_a_gap_for_the_call_and_none_for_the_window() {
    let mut screen = shown();
    for side in [Side::Call, Side::Window] {
        screen.see(side, false);
    }
    for n in 0..1900 {
        screen.print(format!("{n:<39}\r\n").as_bytes());
    }
    let call = screen.see(Side::Call, false).unwrap();
    assert_eq!(call.first_line, 1, "it only says that something is missing");
    assert_eq!(text(call.lines.last().unwrap()).trim(), "1894");
    let next = call.first_line + call.lines.len() as u32;
    screen.print(b"\r\n\r\n");
    assert_eq!(screen.see(Side::Call, false).unwrap().first_line, next);

    let mut count = 0;
    while let Some(picture) = screen.see(Side::Window, false) {
        assert_eq!(picture.first_line, count);
        count += picture.lines.len() as u32;
    }
    assert_eq!(count, 1897);

    // More than anyone keeps.
    for _ in 0..5000 {
        screen.print(b"y\r\n");
    }
    assert_eq!(screen.see(Side::Window, false).unwrap().first_line, count + 1);
}

#[test]
fn nothing_goes_to_the_call_before_it_is_shown_or_after_it_is_hidden() {
    let mut screen = Screen::new(SIZE);
    screen.print(b"SECRET");
    assert_eq!(screen.see(Side::Call, false), None);
    assert_eq!(screen.see(Side::Call, true), None);
    screen.show(false);
    assert!(screen.see(Side::Call, false).is_some());
    screen.hide();
    screen.print(b"SECRET");
    assert_eq!(screen.see(Side::Call, true), None);
    assert!(screen.see(Side::Window, false).is_some());
}

#[test]
fn lines_that_went_by_while_hidden_never_go_out() {
    for empty in [false, true] {
        let mut screen = shown();
        screen.print(b"before\r\n");
        screen.see(Side::Call, false);
        screen.hide();
        screen.print(b"SECRET\r\n".repeat(20).as_slice());
        screen.print(b"now\r\n".repeat(6).as_slice());
        screen.show(empty);
        let first = screen.see(Side::Call, false).unwrap();
        assert!(first.is_whole && first.lines.is_empty());
        assert_eq!(first.first_line, 1, "it doesn't say how many went by");
        assert_eq!(first.rows.iter().all(|(_, row)| row.is_empty()), empty);
        screen.print(b"after\r\n".repeat(20).as_slice());
        let seen = screen.call_sees();
        assert!(seen.contains("after") && !seen.contains("SECRET"), "{seen}");
    }
}

#[test]
fn an_empty_start_brings_back_nothing() {
    let mut screen = Screen::new(SIZE);
    screen.print(b"SECRET\r\nSECRET");
    screen.show(true);
    let first = screen.see(Side::Call, false).unwrap();
    assert_eq!((first.cursor, first.lines.len()), (Some((0, 0)), 0));
    assert!(first.rows.iter().all(|(_, row)| row.is_empty()));
    screen.resize(Size { columns: 60, rows: 20 });
    // Windows draws its own copy again, so there the person is asked again.
    assert_eq!(screen.was_hidden(), cfg!(windows));
    assert!(!screen.call_sees().contains("SECRET"));
}

#[test]
fn what_is_under_a_whole_screen_program_is_asked_about_when_it_ends() {
    for empty in [false, true] {
        let mut screen = shown();
        screen.hide();
        screen.print(b"SECRET\r\n".repeat(20).as_slice());
        screen.print(b"\x1b[?1049h\x1b[Hprogram");
        screen.show(empty);
        assert_eq!(screen.call_sees().contains("program"), !empty);
        screen.resize(Size { columns: 50, rows: 10 });
        if screen.was_hidden() {
            assert!(cfg!(windows) && empty);
            continue;
        }
        assert!(!screen.call_sees().contains("SECRET"));
        // It ends and starts again at once: nobody saw what is under it.
        screen.print(b"\x1b[?1049lSECRET\x1b[?1049h\x1b[Hagain");
        assert!(!screen.was_hidden());
        assert!(!screen.call_sees().contains("SECRET"));
        screen.print(b"\x1b[?1049l$ ");
        assert!(screen.was_hidden() && !screen.was_hidden());
        assert_eq!(screen.see(Side::Call, true), None);
        // The person looked at it, and agreed.
        screen.show(false);
        let first = screen.see(Side::Call, false).unwrap();
        assert!(first.lines.is_empty() && first.rows.iter().any(|(_, row)| text(row) == "SECRET"));
    }
}

#[test]
fn a_whole_screen_program_that_starts_later_needs_no_question() {
    let mut screen = shown();
    screen.print(b"seen\r\n\x1b[?1049h\x1b[Hprogram");
    assert!(screen.call_sees().contains("program"));
    screen.print(b"\x1b[?1049l");
    assert!(!screen.was_hidden());
    assert!(screen.call_sees().contains("seen"));
}

#[test]
fn what_a_program_holds_back_counts_as_printed_when_it_was() {
    let mut screen = shown();
    screen.hide();
    screen.print(b"\x1b[?2026h");
    screen.print(b"SECRET\r\n".repeat(20).as_slice());
    assert!(screen.waits_until().is_some());
    screen.show(true);
    screen.print(b"after");
    screen.end_wait();
    let seen = screen.call_sees();
    assert!(seen.contains("after") && !seen.contains("SECRET"), "{seen}");
}

#[test]
fn looks_and_wide_characters_arrive() {
    let mut screen = shown();
    screen.print(
        "\x1b[1;4;7;31;44mA\x1b[0m\x1b[38;5;200mB\x1b[48;2;1;2;3mC\x1b[0m你e\u{301}x".as_bytes(),
    );
    let row = screen.see(Side::Call, false).unwrap().rows[0].1.clone();
    assert_eq!(text(&row), "ABC你e\u{301}x");
    let a = Style {
        text: Color::Table(1),
        behind: Color::Table(4),
        bold: true,
        underlined: true,
        reversed: true,
    };
    assert_eq!(row[0].style, a);
    assert_eq!(row[1].style, Style { text: Color::Table(200), ..Style::default() });
    assert_eq!(row[2].style.behind, Color::Own([1, 2, 3]));
    assert_eq!(row.iter().map(Cell::columns).collect::<Vec<_>>(), [1, 1, 1, 2, 1, 1]);
}

#[test]
fn hidden_text_is_not_in_a_picture() {
    let mut screen = shown();
    screen.print(b"a\x1b[8mSECRET\x1b[0mb \x1b[30;40mSECRET\x1b[0m\x1b[31;41mSECRET");
    let seen = screen.call_sees();
    assert!(seen.starts_with("a      b"), "{seen:?}");
    assert!(!seen.contains("SECRET"), "{seen:?}");
}

#[test]
fn a_new_size_sends_every_row() {
    let mut screen = shown();
    screen.print(b"text\r\n".repeat(20).as_slice());
    screen.see(Side::Call, false);
    for size in [Size { columns: 300, rows: 100 }, Size { columns: 20, rows: 5 }, SIZE] {
        screen.resize(size);
        let picture = screen.see(Side::Call, false).unwrap();
        assert!(picture.is_whole);
        assert_eq!((picture.columns, picture.height), (size.columns, size.rows));
    }
}

#[test]
fn lines_from_before_a_smaller_size_still_arrive() {
    let mut screen = shown();
    screen.see(Side::Call, false);
    screen.print(b"wide ".repeat(8 * 10).as_slice());
    screen.resize(Size { columns: 20, rows: 5 });
    let picture = screen.see(Side::Call, false).unwrap();
    assert!(picture.lines.iter().any(|line| line.len() > 20));
}

/// Random output, sizes and questions. Every picture must pass the reader, and must build the
/// same screen as one with every row.
#[test]
fn pictures_of_any_output_add_up() {
    let parts: [&[u8]; 24] = [
        b"text ",
        b"\r\n",
        b"\x1b[H",
        b"\x1b[2J",
        b"\x1b[3J",
        b"\x1b[?1049h",
        b"\x1b[?1049l",
        b"\x1b[31m",
        b"\x1b[7m",
        b"\x1b[0m",
        b"\x1b[5;30H",
        b"\x1b[2K",
        b"\x1b[3L",
        b"\x1b[3M",
        b"\x1b[2;4r",
        b"\x1bM",
        b"\x1bc",
        b"\x1b[8m",
        "你好".as_bytes(),
        "e\u{301}\u{200d}".as_bytes(),
        b"\x1b[38;2;9;9;9;48;2;9;9;9m",
        b"\x1b[?2026h",
        b"\x1b[?2026l",
        b"\xff\x9b\x00\t",
    ];
    let mut seed = 1_234_567_891_011_u64;
    let mut random = |below: usize| {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        (seed % below as u64) as usize
    };
    let mut screen = shown();
    let mut built: Vec<Row> = vec![];
    for round in 0..20_000 {
        for _ in 0..random(12) {
            screen.print(parts[random(parts.len())]);
        }
        if random(50) == 0 {
            screen.resize(Size { columns: 20 + random(60) as u16, rows: 5 + random(20) as u8 });
        }
        if screen.was_hidden() {
            screen.show(random(2) == 0);
        }
        if let Some(picture) = screen.see(Side::Call, false) {
            if picture.is_whole {
                built = vec![vec![]; picture.height.into()];
            }
            for (place, row) in picture.rows {
                built[usize::from(place)] = row;
            }
        }
        if random(20) == 0 {
            let whole = screen.see(Side::Call, true).unwrap();
            let rows: Vec<Row> = whole.rows.into_iter().map(|(_, row)| row).collect();
            assert_eq!(built, rows, "round {round}");
        }
    }
}
