use super::*;

fn cells(text: &str, style: Style) -> Row {
    text.chars().map(|c| Cell::new(c, &[], false, style)).collect()
}

fn own(r: u8, g: u8, b: u8) -> Color {
    Color::Own([r, g, b])
}

/// Every cell of a screen of this size, with nothing in common with the one before it.
fn colorful(columns: u16, height: u8, cell: impl Fn(u16, u8) -> Cell) -> Picture {
    Picture {
        is_whole: true,
        columns,
        height,
        rows: (0..height).map(|y| (y, (0..columns).map(|x| cell(x, y)).collect())).collect(),
        ..Picture::default()
    }
}

fn round_trip(mut picture: Picture) -> Picture {
    let (mut bytes, _) = write(&mut picture, &[], Lines::Newest);
    fill(&mut bytes);
    assert!(LENGTHS.contains(&bytes.len()));
    read(&bytes).expect("our own picture is fine")
}

fn small() -> Picture {
    let red = Style { text: Color::Table(1), bold: true, ..Style::default() };
    let odd = Style { behind: own(1, 2, 3), underlined: true, reversed: true, ..Style::default() };
    let mut row = cells("ls -l", red);
    row.extend(cells("  odd", odd));
    row.push(Cell::new('e', &['\u{301}', '\u{302}'], false, red));
    row.push(Cell::new('你', &[], true, Style::default()));
    Picture {
        number: 7,
        columns: 80,
        height: 24,
        cursor: Some((23, 79)),
        first_line: 12,
        rows: vec![(0, vec![]), (5, row)],
        ..Picture::default()
    }
}

#[test]
fn a_picture_arrives_as_it_was() {
    let picture = small();
    assert_eq!(round_trip(picture.clone()), picture);

    let mut with_lines = picture.clone();
    let line = cells("gone", Style::default());
    let (bytes, count) = write(&mut with_lines, &[write_row(&line).as_slice(); 3], Lines::Newest);
    assert_eq!(count, 3);
    let read = read(&bytes).unwrap();
    assert_eq!(read.lines, vec![line; 3]);
    assert_eq!((read.first_line, read.rows), (12, picture.rows));
}

#[test]
fn nothing_unseen_or_misleading_goes_out() {
    for c in [
        '\u{1b}',
        '\u{7f}',
        '\u{9b}',
        '\t',
        '\u{a0}',
        '\u{ad}',
        '\u{200b}',
        '\u{200d}',
        '\u{202e}',
        '\u{2066}',
        '\u{2028}',
        '\u{2800}',
        '\u{3000}',
        '\u{3164}',
        '\u{fe0f}',
        '\u{feff}',
        '\u{e000}',
        '\u{e0041}',
        '\u{10ffff}',
        '\u{13430}',
        '\u{1343f}',
        '\u{fdd0}',
        '\u{ffff}',
        '\u{1fffe}',
        '\u{301}',
    ] {
        assert_eq!(Cell::new(c, &['\u{301}'], false, Style::default()).text(), " ", "{c:?}");
    }
    let marks = ['\u{200b}', '\u{301}', 'x', '\u{302}', '\u{303}', '\u{304}', '\u{305}'];
    let text = Cell::new('a', &marks, false, Style::default()).text();
    assert_eq!(text, "a\u{301}\u{302}\u{303}\u{304}");
}

#[test]
fn text_in_the_color_behind_it_goes_out_as_spaces() {
    for (text, behind) in [
        (Color::Table(1), Color::Table(1)),
        (own(0, 0, 0), Color::Table(16)),
        (Color::Own(NORMAL_BEHIND), Color::Normal),
        (Color::Normal, Color::Own(NORMAL_TEXT)),
        (Color::Table(255), own(238, 238, 238)),
        (Color::Table(196), own(255, 0, 0)),
    ] {
        for reversed in [false, true] {
            let style = Style { text, behind, reversed, ..Style::default() };
            assert_eq!(Cell::new('x', &['\u{301}'], false, style).text(), " ", "{style:?}");
        }
    }
    let seen = Style { behind: Color::Table(1), ..Style::default() };
    assert_eq!(Cell::new('x', &[], false, seen).text(), "x");
}

#[test]
fn a_huge_picture_loses_colors_then_looks_then_rows() {
    // Two shades each, which become the same one of the first 16.
    let shades = colorful(150, 60, |x, _| {
        let shade = 60 + (x % 2) as u8;
        Cell::new('x', &[], false, Style { text: own(shade, shade, shade), ..Style::default() })
    });
    let read = round_trip(shades);
    assert_eq!(read.left, Left::Colors);
    assert_eq!(read.rows[59].1.len(), 150);

    let colors = colorful(300, 100, |x, y| {
        let style =
            Style { text: own(x as u8, y, 9), behind: own(y, x as u8, 99), ..Style::default() };
        Cell::new('x', &['\u{301}'], false, style)
    });
    let read = round_trip(colors);
    assert_eq!(read.left, Left::Looks);
    assert_eq!(read.rows.len(), 100);
    assert_eq!(read.rows[50].1[200].text(), "x");

    let long = colorful(300, 100, |_, _| Cell::new('𝒳', &[], false, Style::default()));
    let read = round_trip(long);
    assert_eq!(read.left, Left::Rows);
    assert_eq!(read.rows.len(), 100);
    assert!(read.rows[0].1.is_empty());
    assert_eq!(read.rows[99].1.len(), 300);
    assert!(read.rows.iter().filter(|(_, row)| !row.is_empty()).count() >= 49);
}

#[test]
fn text_stays_hidden_when_fewer_colors_make_it_visible_or_the_same() {
    // Almost the same colors: seen before, but not after they became one.
    let picture = colorful(300, 100, |x, y| {
        let shade = (x % 3) as u8;
        let is_secret = y == 0 && x < 6;
        let style = if is_secret {
            Style { text: own(5, 5, 5), behind: own(5, 5, 5), ..Style::default() }
        } else {
            Style { text: own(shade, 0, 0), behind: own(3, 3, 3), ..Style::default() }
        };
        Cell::new(if is_secret { 'S' } else { 'x' }, &[], false, style)
    });
    let read = round_trip(picture);
    assert_eq!(read.left, Left::Colors);
    let text: String = read.rows.iter().flat_map(|(_, row)| row).map(Cell::text).collect();
    assert!(!text.contains('S') && !text.contains('x'), "{:?}", &text[..20]);

    // Without any colors, what was hidden stays a space.
    let picture = colorful(300, 100, |x, _| {
        let color = Color::Table((x % 8) as u8);
        let behind = if x < 10 { color } else { Color::Table((x % 8) as u8 + 8) };
        Cell::new(
            if x < 10 { 'S' } else { 'x' },
            &[],
            false,
            Style { text: color, behind, ..Style::default() },
        )
    });
    let read = round_trip(picture);
    assert_eq!(read.left, Left::Looks);
    let text: String = read.rows.iter().flat_map(|(_, row)| row).map(Cell::text).collect();
    assert!(!text.contains('S') && text.contains('x'));
}

#[test]
fn lines_for_the_call_do_not_make_a_busy_picture_longer() {
    let line = write_row(&cells(&"y".repeat(78), Style::default()));
    let lines = vec![line.as_slice(); 1500];
    let mut few = small();
    let (bytes, count) = write(&mut few, &lines[..100], Lines::Newest);
    assert_eq!((count, few.first_line), (100, 12), "all of a few go along");
    assert!(bytes.len() <= A_LOT);

    let mut many = small();
    let (bytes, count) = write(&mut many, &lines, Lines::Newest);
    assert!((1..15).contains(&count) && bytes.len() <= 1024);
    assert_eq!(many.first_line, 13, "a gap says that some are missing");

    let mut own_window = small();
    let (bytes, count) = write(&mut own_window, &lines, Lines::OldestFirst);
    assert!(count > 600 && bytes.len() <= LONGEST);
    assert_eq!(own_window.first_line, 12);
}

/// One wrong value each, at its place in [`small`].
#[test]
fn a_wrong_value_drops_the_whole_picture() {
    let (good, _) = write(&mut small(), &[], Lines::Newest);
    assert!(read(&good).is_some());
    for (at, value) in [
        (0, 2),     // The kind.
        (5, 2),     // Neither whole nor not.
        (5, 1),     // Whole, but without some rows.
        (6, 4),     // What was left out.
        (7, 19),    // Columns.
        (8, 2),     // Columns.
        (9, 4),     // Rows.
        (9, 101),   // Rows.
        (10, 24),   // The cursor.
        (11, 80),   // The cursor.
        (13, 0),    // A cursor that doesn't show has no place.
        (13, 2),    // The cursor.
        (18, 1),    // A line that isn't there.
        (19, 255),  // Too many lines.
        (20, 25),   // Too many rows.
        (21, 24),   // The place of a row.
        (21, 5),    // Twice the same row.
        (24, 0),    // The rows are out of order.
        (27, 32),   // Flags.
        (28, 3),    // A color.
        (31, 0),    // A run without text.
        (33, 27),   // A control character.
        (33, 0xff), // Not UTF-8.
    ] {
        let mut wrong = good.clone();
        assert_ne!(wrong[at], value, "place {at}");
        wrong[at] = value;
        assert_eq!(read(&wrong), None, "place {at}, value {value}");
    }
    assert_eq!(read(&[]), None);
    for length in 0..good.len() {
        assert_eq!(read(&good[..length]), None);
    }
    assert_eq!(read(&[good.as_slice(), &[1]].concat()), None, "something after the end");
    let mut long = good;
    long.resize(LONGEST, 0);
    assert!(read(&long).is_some());
    long.push(0);
    assert_eq!(read(&long), None, "too long");
}

#[test]
fn a_changed_program_gets_nothing_past_the_reader() {
    let picture = |cells: Row, columns| {
        let picture = Picture { columns, height: 5, rows: vec![(0, cells)], ..Picture::default() };
        write(&mut picture.clone(), &[], Lines::Newest).0
    };
    let raw =
        |c, marks: &[char], wide| Cell { c, marks: marks.into(), style: Style::default(), wide };
    assert!(read(&picture(vec![raw('a', &[], false); 20], 20)).is_some());
    for (what, row) in [
        ("too many columns", vec![raw('a', &[], false); 21]),
        ("too many wide ones", vec![raw('你', &[], true); 11]),
        ("invisible", vec![raw('\u{200b}', &[], false)]),
        ("turned", vec![raw('\u{202e}', &[], false)]),
        ("another space", vec![raw('\u{a0}', &[], false)]),
        ("a mark alone", vec![raw('\u{301}', &[], false)]),
        ("a wide one as a narrow one", vec![raw('你', &[], false)]),
        ("a narrow one as a wide one", vec![raw('a', &[], true)]),
        ("five marks", vec![raw('a', &['\u{301}'; 5], false)]),
        ("letters as marks", vec![raw('a', &['b'], false)]),
        ("an invisible mark", vec![raw('a', &['\u{200d}'], false)]),
        ("a mark on a space", vec![raw(' ', &['\u{301}'], false)]),
    ] {
        assert_eq!(read(&picture(row, 20)), None, "{what}");
    }
    let style = Style { text: Color::Table(1), behind: Color::Table(1), ..Style::default() };
    let hidden = Cell { c: 'a', marks: vec![], style, wide: false };
    assert_eq!(read(&picture(vec![hidden], 20)), None, "hidden text");
}

#[test]
fn damaged_pictures_are_refused_or_still_a_screen() {
    let mut picture = small();
    let line = write_row(&small().rows[1].1);
    let (good, _) = write(&mut picture, &[line.as_slice(); 5], Lines::Newest);
    let mut seed = 88_172_645_463_325_252_u64;
    let mut random = |below: usize| {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        (seed % below as u64) as usize
    };
    let mut still_fine = 0;
    for _ in 0..300_000 {
        let mut damaged = good.clone();
        for _ in 0..=random(4) {
            let at = random(damaged.len());
            damaged[at] = random(256) as u8;
        }
        if random(4) == 0 {
            damaged.truncate(random(damaged.len()));
        }
        let Some(read) = read(&damaged) else { continue };
        still_fine += 1;
        assert!(COLUMNS.contains(&read.columns) && ROWS.contains(&read.height));
        assert!(read.rows.iter().all(|(place, _)| *place < read.height));
        for row in read.lines.iter().chain(read.rows.iter().map(|(_, row)| row)) {
            assert!(row.iter().map(Cell::columns).sum::<u16>() <= read.columns);
            for cell in row {
                assert!(cell.marks.len() <= MARKS && cell.text().chars().all(can_show));
            }
        }
    }
    assert!(still_fine > 0);
    // And something with no sense at all.
    for _ in 0..100_000 {
        let mut noise: Vec<u8> = (0..random(200)).map(|_| random(256) as u8).collect();
        if let Some(first) = noise.first_mut() {
            *first = PICTURE;
        }
        read(&noise);
    }
}

#[test]
fn a_pause_is_no_picture_and_as_long_as_a_small_one() {
    let pause = paused();
    assert_eq!(pause.len(), LENGTHS[0]);
    assert_eq!(read_message(&pause), Some(Message::Paused));
    assert_eq!(read(&pause), None);
    let (picture, _) = write(&mut small(), &[], Lines::Newest);
    assert_eq!(read_message(&picture), read(&picture).map(Message::Picture));
    for wrong in [&[][..], &[2, 1], &[3], &[0]] {
        assert_eq!(read_message(wrong), None);
    }
    let mut long = pause;
    long.resize(LONGEST + 1, 0);
    assert_eq!(read_message(&long), None);
}
