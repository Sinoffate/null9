use super::*;

const SIZE: Size = Size { columns: 40, rows: 6 };

impl Screen {
    fn see(&mut self, side: Side, is_whole: bool) -> Option<Picture> {
        let bytes = self.picture(side, is_whole)?;
        Some(picture::read(&bytes).expect("our own picture is fine"))
    }

    /// The person agrees to what is there, or to an empty start.
    fn go_on(&mut self, empty: bool) {
        let start = if empty {
            Start::Empty
        } else {
            let look = picture::read(&self.look()).expect("our own picture is fine");
            assert!(look.is_whole && look.lines.is_empty());
            Start::LookedAt(look.number)
        };
        assert!(self.show(start));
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
    screen.go_on(false);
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
    screen.go_on(false);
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
        screen.go_on(empty);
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
    screen.go_on(true);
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
        screen.go_on(empty);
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
        screen.go_on(false);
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
    screen.go_on(true);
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
            screen.go_on(random(2) == 0);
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

#[test]
fn only_the_picture_that_the_person_agreed_to_goes_out() {
    let mut screen = Screen::new(SIZE);
    screen.print(b"$ ");
    let looked_at = |screen: &mut Screen| picture::read(&screen.look()).unwrap().number;
    let first = looked_at(&mut screen);
    assert_eq!(screen.see(Side::Call, true), None, "looking shows nothing to the call");
    screen.print(b"SECRET");
    assert!(!screen.show(Start::LookedAt(first)));
    assert_eq!(screen.see(Side::Call, true), None);
    // It was asked about once, so the number is of no use now, even if all is as before.
    screen.print(b"\r\x1b[2K$ ");
    assert!(!screen.show(Start::LookedAt(first)));

    let second = looked_at(&mut screen);
    assert!(!screen.show(Start::LookedAt(first)), "another picture than the last");
    let third = looked_at(&mut screen);
    assert_eq!((second, third), (first + 1, first + 2));
    screen.resize(Size { columns: 50, rows: 6 });
    assert!(!screen.show(Start::LookedAt(third)));

    // What went by while the person looked is left out.
    let fourth = looked_at(&mut screen);
    screen.print(b"\x1b[2J\x1b[H");
    screen.print(b"SECRET\r\n".repeat(20).as_slice());
    screen.print(b"\x1b[2J\x1b[H$ ");
    assert!(screen.show(Start::LookedAt(fourth)));
    assert!(!screen.call_sees().contains("SECRET"));
}

/// What Windows Server 2022 sent, word for word, for a program with the whole screen, and for
/// its end. Here the terminal has 6 rows.
const ALL_EMPTY: &str =
    "\x1b[?25l\x1b[H\x1b[K\r\n\x1b[K\r\n\x1b[K\r\n\x1b[K\r\n\x1b[K\r\n\x1b[K\x1b[H\x1b[?25h";
const PROGRAM_STARTS: &str = "\x1b[2J\x1b[?25lEDITOR\x1b[K\r\n\x1b[K\r\n\x1b[K\r\n\x1b[K\r\n\x1b[K\r\n\x1b[K\x1b[1;7H\x1b[?25h";
const PROGRAM_ENDS: &str = "\x1b[?25l\x1b[HOLD ONE\x1b[K\r\nOLD TWO\x1b[K\r\nSECRET\x1b[K\r\n\x1b[K\r\n\x1b[K\r\n\x1b[K\x1b[4;1H\x1b[?25h";

fn on_windows() -> Screen {
    let mut screen = Screen::new(SIZE);
    screen.old_text = Some(OldText::default());
    screen
}

#[test]
fn old_text_that_windows_brings_back_without_a_word_is_asked_about() {
    // The answer can come in any two pieces.
    for cut in 0..=PROGRAM_ENDS.len() {
        for empty in [false, true] {
            let mut screen = on_windows();
            screen.go_on(false);
            screen.print(b"OLD ONE\r\nOLD TWO\r\n");
            screen.see(Side::Call, false);
            screen.hide();
            screen.print(b"SECRET\r\n");
            screen.print(ALL_EMPTY.as_bytes());
            screen.print(PROGRAM_STARTS.as_bytes());
            screen.go_on(empty);
            assert_eq!(screen.call_sees().contains("EDITOR"), !empty);
            let (first, second) = PROGRAM_ENDS.split_at(cut);
            screen.print(first.as_bytes());
            let seen = screen.call_sees();
            // One letter could be anything.
            let is_leak = |seen: &str| seen.contains("SEC");
            assert!(!is_leak(&seen), "{cut}: {seen}");
            screen.print(second.as_bytes());
            assert!(!is_leak(&screen.call_sees()), "{cut}");
            assert!(screen.was_hidden(), "{cut}");
            // The person agrees. After that, the same text is nothing new.
            screen.go_on(false);
            assert!(screen.call_sees().contains("SECRET"));
            screen.print(ALL_EMPTY.as_bytes());
            screen.print(PROGRAM_STARTS.as_bytes());
            screen.print(PROGRAM_ENDS.as_bytes());
            // After an empty start, nobody has seen the program yet.
            assert_eq!(screen.was_hidden(), empty);
        }
    }
}

#[test]
fn old_text_is_noticed_after_another_width_and_in_one_step() {
    for (hidden, back) in [
        ("the password is SECRET\r\n", "\x1b[Hthe password\x1b[K\r\nis SECRET\x1b[K\r\n"),
        ("the password\r\nis SECRET\r\n", "\x1b[H\x1b[K\r\nthe password is SECRET\r\n"),
        ("SECRET\r\n", "\x1b[?2026h\x1b[3;1HSECRET\x1b[?2026l"),
    ] {
        let mut screen = on_windows();
        screen.print(hidden.as_bytes());
        screen.print(b"\x1b[2J\x1b[Hprogram");
        screen.go_on(false);
        screen.print(back.as_bytes());
        assert!(screen.was_hidden(), "{back:?}");
        assert_eq!(screen.see(Side::Call, true), None);
    }
}

#[test]
fn on_windows_nobody_is_asked_about_new_or_known_text() {
    let mut screen = on_windows();
    screen.print(b"Welcome\r\nPS> ");
    screen.go_on(false);
    screen.see(Side::Call, false);
    screen.hide();
    screen.print(b"\r\x1b[KPS> login\r\nSECRET\r\nPS> ");
    screen.print(b"\x1b[2J\x1b[HPS> ");
    screen.go_on(false);
    screen.see(Side::Call, false);
    for output in [
        "dir\r\n",
        "a file\r\nanother file\r\n",
        "\x1b[2J\x1b[H",
        PROGRAM_STARTS,
        "\x1b[Hpage 2\x1b[K\r\none\x1b[K\r\ntwo\x1b[K\r\nthree\x1b[K\r\nfour\x1b[K\r\nfive\x1b[K",
        "\x1b[HWelcome\x1b[K\r\nPS> \x1b[K\r\n\x1b[K\r\n\x1b[K\r\n\x1b[K\r\n\x1b[K",
        "many\r\nmore\r\nlines\r\nthat\r\nleave\r\nat\r\nthe\r\ntop\r\n",
    ] {
        screen.print(output.as_bytes());
        screen.see(Side::Call, false);
        assert!(!screen.was_hidden(), "{output:?}");
    }
}

#[test]
fn a_piece_of_what_the_call_has_is_nothing_new() {
    let mut screen = on_windows();
    screen.print(b"All work and");
    screen.print(b" no play");
    screen.go_on(false);
    screen.see(Side::Call, false);
    // The rest is still on its way.
    screen.print(b"\x1b[2J\x1b[HAll work a");
    assert!(!screen.was_hidden());
}
