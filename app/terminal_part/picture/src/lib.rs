//! What the app and the viewers get: finished rows of characters. This is the format, with the
//! reader that checks every value. Whoever reads must trust nothing in it.
//!
//! All numbers are little-endian:
//!
//! | Bytes | What |
//! | --- | --- |
//! | 1 | 1, for a picture |
//! | 4 | A number that goes up by one. A gap means that a picture is missing |
//! | 1 | 1 if all rows are in it, 0 if only those that changed |
//! | 1 | What had to be left out, see [`Left`] |
//! | 2, 1 | Columns and rows of the terminal |
//! | 1, 2, 1 | Column of the cursor after its row, then 1 if it shows. All 0 if not |
//! | 4 | The number of the first line that left at the top. A gap means that lines are missing |
//! | 2, and the lines | How many left, and then each as a row. They can be wider than the terminal is now |
//! | 1, and the rows | How many rows follow, and then for each its place and the row |
//! | Rest | Zeros, so that the length says less |
//!
//! A row is the number of its runs in 2 bytes, and then the runs. What is not in it is empty. A
//! run is one byte of flags, the two colors, the length of its text in 2 bytes, and the text.
//! A color is 0 for the normal one, 1 and a place in the table, or 2 and red, green and blue.

use unicode_width::UnicodeWidthChar;

pub const COLUMNS: std::ops::RangeInclusive<u16> = 20..=300;
pub const ROWS: std::ops::RangeInclusive<u8> = 5..=100;
/// How many lines that left at the top anyone keeps.
pub const LINES: usize = 2000;
/// How many marks, such as accents, one character may have.
pub const MARKS: usize = 4;
/// No picture is longer than this many bytes.
pub const LONGEST: usize = 60 * 1024;
/// Pictures for the call are filled up to one of these.
const LENGTHS: [usize; 5] = [1024, 4 * 1024, 8 * 1024, 16 * 1024, LONGEST];
/// Up to this length, all lines go along to the call.
const A_LOT: usize = 16 * 1024;
/// Bytes before the lines and rows, with their two counts.
const HEAD: usize = 21;

const PICTURE: u8 = 1;
const PAUSED: u8 = 2;

const BOLD: u8 = 1;
const UNDERLINED: u8 = 2;
const REVERSED: u8 = 4;
/// Each character takes two columns.
const WIDE: u8 = 8;
/// The run is a single character with marks on it.
const MARKED: u8 = 16;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Color {
    /// That of normal text, or what is behind it.
    #[default]
    Normal,
    /// One of the 256 that every terminal has.
    Table(u8),
    Own([u8; 3]),
}

/// The colors that programs mean by the first 16 numbers. Everyone must draw with exactly
/// these. Otherwise a text could have the color behind it on another screen only.
pub const TABLE: [[u8; 3]; 16] = [
    [0, 0, 0],
    [205, 49, 49],
    [13, 188, 121],
    [229, 229, 16],
    [36, 114, 200],
    [188, 63, 188],
    [17, 168, 205],
    [204, 204, 204],
    [102, 102, 102],
    [241, 76, 76],
    [35, 209, 139],
    [245, 245, 67],
    [59, 142, 234],
    [214, 112, 214],
    [41, 184, 219],
    [255, 255, 255],
];
pub const NORMAL_TEXT: [u8; 3] = [234, 243, 240];
pub const NORMAL_BEHIND: [u8; 3] = [12, 17, 19];

impl Color {
    /// The color to draw. `normal` is one of the two above.
    pub fn rgb(self, normal: [u8; 3]) -> [u8; 3] {
        match self {
            Color::Normal => normal,
            Color::Own(rgb) => rgb,
            Color::Table(i @ 0..16) => TABLE[usize::from(i)],
            Color::Table(i @ 16..232) => {
                let level = |n: u8| if n == 0 { 0 } else { 55 + 40 * n };
                let i = i - 16;
                [level(i / 36), level(i / 6 % 6), level(i % 6)]
            }
            Color::Table(i) => [8 + 10 * (i - 232); 3],
        }
    }

    /// The most similar one of the first 16.
    fn simpler(self) -> Color {
        if self == Color::Normal {
            return self;
        }
        let [r, g, b] = self.rgb(NORMAL_TEXT);
        let distance = |to: &[u8; 3]| -> u32 {
            [r, g, b].iter().zip(to).map(|(a, b)| u32::from(a.abs_diff(*b)).pow(2)).sum()
        };
        let nearest = (0..16).min_by_key(|i| distance(&TABLE[usize::from(*i)]));
        Color::Table(nearest.unwrap_or(0))
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Style {
    pub text: Color,
    pub behind: Color,
    pub bold: bool,
    pub underlined: bool,
    /// The two colors change places.
    pub reversed: bool,
}

impl Style {
    fn hides_text(&self) -> bool {
        self.text.rgb(NORMAL_TEXT) == self.behind.rgb(NORMAL_BEHIND)
    }
}

/// One character, with its marks, in one or two columns.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Cell {
    c: char,
    marks: Vec<char>,
    pub style: Style,
    wide: bool,
}

impl Cell {
    /// Takes out what nobody can see, and what misleads.
    pub fn new(c: char, marks: &[char], wide: bool, style: Style) -> Cell {
        let mut cell = Cell { c, marks: vec![], style, wide };
        if can_show(c) && c != ' ' && !is_mark(c) {
            let marks = marks.iter().copied().filter(|c| can_show(*c) && is_mark(*c));
            cell.marks = marks.take(MARKS).collect();
        } else {
            cell.c = ' ';
        }
        cell.hide_if_unseen();
        cell
    }

    pub fn text(&self) -> String {
        std::iter::once(self.c).chain(self.marks.iter().copied()).collect()
    }

    pub fn has_marks(&self) -> bool {
        !self.marks.is_empty()
    }

    pub fn columns(&self) -> u16 {
        if self.wide { 2 } else { 1 }
    }

    fn hide_if_unseen(&mut self) {
        if self.style.hides_text() {
            self.c = ' ';
            self.marks.clear();
        }
    }

    fn is_empty(&self) -> bool {
        self.c == ' '
            && self.style.behind == Color::Normal
            && !self.style.underlined
            && !self.style.reversed
    }

    fn flags(&self) -> u8 {
        let flag = |is_on, flag| if is_on { flag } else { 0 };
        flag(self.style.bold, BOLD)
            | flag(self.style.underlined, UNDERLINED)
            | flag(self.style.reversed, REVERSED)
            | flag(self.wide, WIDE)
            | flag(!self.marks.is_empty(), MARKED)
    }
}

/// Whether a character is seen as itself. Everything else becomes a space, also those that
/// only look like one, so that what someone copies is what they saw.
fn can_show(c: char) -> bool {
    if c == ' ' {
        return true;
    }
    !(c.is_control()
        || c.is_whitespace()
        || matches!(c as u32,
            // They join, turn or hide others, or fill a place without being seen.
            0xAD | 0x34F | 0x61C | 0x115F..=0x1160 | 0x17B4..=0x17B5 | 0x180B..=0x180F
            | 0x200B..=0x200F | 0x2028..=0x202E | 0x2060..=0x206F | 0x2800 | 0x3164
            | 0xFE00..=0xFE0F | 0xFEFF | 0xFFA0 | 0xFFF0..=0xFFFB | 0x16FE4
            | 0x13430..=0x1343F | 0x1BCA0..=0x1BCAF | 0x1D159 | 0x1D173..=0x1D17A | 0xE0000..=0xE0FFF
            // Every font shows something else here, or nothing.
            | 0xE000..=0xF8FF | 0xF0000..=0x10FFFF
            // These will never be characters.
            | 0xFDD0..=0xFDEF)
        || c as u32 & 0xFFFE == 0xFFFE)
}

fn is_mark(c: char) -> bool {
    c.width() == Some(0)
}

pub type Row = Vec<Cell>;

/// Leaves out what is empty at the end.
pub fn trim(row: &mut Row) {
    while row.last().is_some_and(Cell::is_empty) {
        row.pop();
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, PartialOrd, Ord)]
pub enum Left {
    #[default]
    Nothing,
    /// All colors became the nearest of the first 16.
    Colors,
    /// There are no colors, marks, bold or underlined characters.
    Looks,
    /// And rows at the top are empty.
    Rows,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Picture {
    pub number: u32,
    pub is_whole: bool,
    pub left: Left,
    pub columns: u16,
    pub height: u8,
    /// Its row and column, if it shows.
    pub cursor: Option<(u8, u16)>,
    /// The number of the first of `lines`, or of the next one if there are none.
    pub first_line: u32,
    pub lines: Vec<Row>,
    pub rows: Vec<(u8, Row)>,
}

fn put_color(out: &mut Vec<u8>, color: Color) {
    match color {
        Color::Normal => out.push(0),
        Color::Table(i) => out.extend([1, i]),
        Color::Own([r, g, b]) => out.extend([2, r, g, b]),
    }
}

pub fn write_row(row: &Row) -> Vec<u8> {
    let mut out = vec![0, 0];
    let mut runs = 0_u16;
    let mut rest = row.as_slice();
    while let Some(first) = rest.first() {
        let is_alone = !first.marks.is_empty();
        let count = if is_alone {
            1
        } else {
            let same = |cell: &&Cell| cell.flags() == first.flags() && cell.style == first.style;
            rest.iter().take_while(same).count()
        };
        let (run, after) = rest.split_at(count);
        rest = after;
        runs += 1;
        out.push(first.flags());
        put_color(&mut out, first.style.text);
        put_color(&mut out, first.style.behind);
        let text: Vec<u8> = run.iter().flat_map(|cell| cell.text().into_bytes()).collect();
        // At most 300 characters of 4 bytes, or one with its marks.
        out.extend((text.len() as u16).to_le_bytes());
        out.extend(text);
    }
    out[..2].copy_from_slice(&runs.to_le_bytes());
    out
}

/// Writes a picture that is never too long. If it would be, it says what it left out. The
/// `lines` are finished rows, from [`write_row`]. It returns how many of them go along.
pub fn write(picture: &mut Picture, lines: &[&[u8]], how: Lines) -> (Vec<u8>, usize) {
    let (left, rows) = fit(&picture.rows);
    picture.left = left;
    let length = HEAD + rows.iter().map(|(_, row)| 1 + row.len()).sum::<usize>();
    let all: usize = lines.iter().map(|line| line.len()).sum();
    let limit = match how {
        Lines::OldestFirst => LONGEST,
        Lines::Newest if length + all <= A_LOT => A_LOT,
        Lines::Newest => filled(length),
    };
    let mut room = limit.saturating_sub(length);
    let fits = |line: &&&[u8]| {
        let does = line.len() <= room;
        room = room.saturating_sub(line.len());
        does
    };
    let lines = match how {
        Lines::OldestFirst => &lines[..lines.iter().take_while(fits).count()],
        Lines::Newest => {
            let count = lines.iter().rev().take_while(fits).count();
            if count < lines.len() {
                picture.first_line = picture.first_line.wrapping_add(1);
            }
            &lines[lines.len() - count..]
        }
    };

    let mut out = Vec::with_capacity(length + all);
    out.push(PICTURE);
    out.extend(picture.number.to_le_bytes());
    out.extend([picture.is_whole.into(), left as u8]);
    out.extend(picture.columns.to_le_bytes());
    out.push(picture.height);
    let (row, column) = picture.cursor.unwrap_or_default();
    out.push(row);
    out.extend(column.to_le_bytes());
    out.push(picture.cursor.is_some().into());
    out.extend(picture.first_line.to_le_bytes());
    out.extend((lines.len() as u16).to_le_bytes());
    for line in lines {
        out.extend(*line);
    }
    out.push(rows.len() as u8);
    for (place, row) in rows {
        out.push(place);
        out.extend(row);
    }
    (out, lines.len())
}

/// How many of the lines that left at the top go along.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Lines {
    /// For the window of the person who shares: what doesn't fit comes with the next picture.
    OldestFirst,
    /// For the call: all, if that is not much. A program that prints without end would fill
    /// every picture with lines that nobody can read, and then fewer pictures fit into what may
    /// be sent. So then only those that make the picture no longer after filling it up. The
    /// others are missing.
    Newest,
}

/// The rows as bytes, with as much left out as it takes.
fn fit(rows: &[(u8, Row)]) -> (Left, Vec<(u8, Vec<u8>)>) {
    let write_all = |rows: &[(u8, Row)]| -> Vec<(u8, Vec<u8>)> {
        rows.iter().map(|(place, row)| (*place, write_row(row))).collect()
    };
    let length =
        |rows: &[(u8, Vec<u8>)]| HEAD + rows.iter().map(|(_, row)| 1 + row.len()).sum::<usize>();
    let mut written = write_all(rows);
    if length(&written) <= LONGEST {
        return (Left::Nothing, written);
    }
    let mut rows = rows.to_vec();
    for left in [Left::Colors, Left::Looks] {
        for (_, row) in &mut rows {
            for cell in row.iter_mut() {
                if left == Left::Colors {
                    cell.style.text = cell.style.text.simpler();
                    cell.style.behind = cell.style.behind.simpler();
                    // Two different colors can be the same now.
                    cell.hide_if_unseen();
                } else {
                    cell.style = Style::default();
                    cell.marks.clear();
                }
            }
            trim(row);
        }
        written = write_all(&rows);
        if length(&written) <= LONGEST {
            return (left, written);
        }
    }
    let mut over = length(&written) - LONGEST;
    for (_, row) in &mut written {
        if over == 0 {
            break;
        }
        // The new row still has the 2 bytes that say it has no runs.
        over = over.saturating_sub(row.len() - 2);
        *row = vec![0, 0];
    }
    (Left::Rows, written)
}

/// The length that a message of this length gets.
fn filled(length: usize) -> usize {
    LENGTHS.into_iter().find(|to| *to >= length).unwrap_or(LONGEST)
}

/// What the sharer's app sends to the call.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Message {
    Picture(Picture),
    /// The person who shares has made a pause. The last picture stays.
    Paused,
}

/// Says that there is a pause. It is as long as the smallest picture.
pub fn paused() -> Vec<u8> {
    let mut message = vec![PAUSED];
    fill(&mut message);
    message
}

/// Reads what the sharer's app sent, or nothing at all if any value in it is wrong.
pub fn read_message(bytes: &[u8]) -> Option<Message> {
    match bytes.split_first()? {
        (&PAUSED, rest) if bytes.len() <= LONGEST && rest.iter().all(|byte| *byte == 0) => {
            Some(Message::Paused)
        }
        _ => read(bytes).map(Message::Picture),
    }
}

/// Fills a picture up, so that its length says less.
pub fn fill(picture: &mut Vec<u8>) {
    picture.resize(filled(picture.len()), 0);
}

/// Reads a picture, or nothing at all if any value in it is wrong.
pub fn read(bytes: &[u8]) -> Option<Picture> {
    if bytes.len() > LONGEST {
        return None;
    }
    let mut rest = Reader(bytes);
    if rest.byte()? != PICTURE {
        return None;
    }
    let number = rest.long()?;
    let is_whole = rest.yes_or_no()?;
    let left = match rest.byte()? {
        0 => Left::Nothing,
        1 => Left::Colors,
        2 => Left::Looks,
        3 => Left::Rows,
        _ => return None,
    };
    let columns = rest.short()?;
    let height = rest.byte()?;
    if !COLUMNS.contains(&columns) || !ROWS.contains(&height) {
        return None;
    }
    let place = (rest.byte()?, rest.short()?);
    let cursor = match rest.yes_or_no()? {
        true if place.0 < height && place.1 < columns => Some(place),
        false if place == (0, 0) => None,
        _ => return None,
    };
    let first_line = rest.long()?;
    let count = usize::from(rest.short()?);
    if count > LINES {
        return None;
    }
    let lines = (0..count).map(|_| rest.row(*COLUMNS.end())).collect::<Option<_>>()?;
    let count = rest.byte()?;
    if count > height || (is_whole && count != height) {
        return None;
    }
    let mut rows: Vec<(u8, Row)> = vec![];
    for _ in 0..count {
        let place = rest.byte()?;
        if place >= height || rows.last().is_some_and(|(last, _)| *last >= place) {
            return None;
        }
        rows.push((place, rest.row(columns)?));
    }
    let is_filling = rest.0.iter().all(|byte| *byte == 0);
    is_filling.then_some(Picture {
        number,
        is_whole,
        left,
        columns,
        height,
        cursor,
        first_line,
        lines,
        rows,
    })
}

struct Reader<'a>(&'a [u8]);

impl<'a> Reader<'a> {
    fn take(&mut self, count: usize) -> Option<&'a [u8]> {
        let (taken, rest) = self.0.split_at_checked(count)?;
        self.0 = rest;
        Some(taken)
    }

    fn array<const N: usize>(&mut self) -> Option<[u8; N]> {
        self.take(N)?.try_into().ok()
    }

    fn byte(&mut self) -> Option<u8> {
        self.array::<1>().map(|[byte]| byte)
    }

    fn short(&mut self) -> Option<u16> {
        self.array().map(u16::from_le_bytes)
    }

    fn long(&mut self) -> Option<u32> {
        self.array().map(u32::from_le_bytes)
    }

    fn yes_or_no(&mut self) -> Option<bool> {
        match self.byte()? {
            0 => Some(false),
            1 => Some(true),
            _ => None,
        }
    }

    fn color(&mut self) -> Option<Color> {
        match self.byte()? {
            0 => Some(Color::Normal),
            1 => self.byte().map(Color::Table),
            2 => self.array().map(Color::Own),
            _ => None,
        }
    }

    fn row(&mut self, columns: u16) -> Option<Row> {
        let mut row = vec![];
        let mut used = 0;
        for _ in 0..self.short()? {
            let flags = self.byte()?;
            if flags >= MARKED * 2 {
                return None;
            }
            let has = |flag| flags & flag != 0;
            let style = Style {
                text: self.color()?,
                behind: self.color()?,
                bold: has(BOLD),
                underlined: has(UNDERLINED),
                reversed: has(REVERSED),
            };
            let length = self.short()?;
            let text = str::from_utf8(self.take(length.into())?).ok()?;
            let mut characters = text.chars();
            let first = characters.next()?;
            let mut add = |c: char, marks: Vec<char>| {
                let cell = Cell { c, marks, style, wide: has(WIDE) };
                used += cell.columns();
                let is_fine = used <= columns
                    && can_show(c)
                    && !is_mark(c)
                    // A hidden one leaves a wide space.
                    && (c == ' ' || has(WIDE) == (c.width() == Some(2)))
                    && (c == ' ' || !style.hides_text());
                is_fine.then(|| row.push(cell))
            };
            if has(MARKED) {
                let marks: Vec<char> = characters.collect();
                let are_marks = marks.iter().all(|c| can_show(*c) && is_mark(*c));
                if !(1..=MARKS).contains(&marks.len()) || !are_marks || first == ' ' {
                    return None;
                }
                add(first, marks)?;
            } else {
                add(first, vec![])?;
                for c in characters {
                    add(c, vec![])?;
                }
            }
        }
        Some(row)
    }
}

#[cfg(test)]
mod tests;
