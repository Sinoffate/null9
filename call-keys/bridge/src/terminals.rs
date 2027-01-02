//! What the app can draw of a shared terminal. `null9-terminal-picture` checks every value;
//! this only puts it into a form that is easy to draw.
#![forbid(unsafe_code)]

use flutter_rust_bridge::frb;
use null9_terminal_picture::{
    self as picture, Cell, Left, NORMAL_BEHIND, NORMAL_TEXT, Picture, Row, Style,
};

/// What came of a message from the one who shares.
pub struct TerminalNews {
    pub kind: TerminalNewsKind,
    /// Only for [`TerminalNewsKind::Picture`].
    pub picture: Option<TerminalPicture>,
}

pub enum TerminalNewsKind {
    Picture,
    Paused,
    /// It can be opened once the commit for a later epoch has come. Keep it for a moment.
    Early,
    /// Its keys are gone.
    Late,
    /// Nobody but the one who shares can have sent it, and a value in it is wrong.
    Wrong,
    /// Damaged, sent twice, or not from the one who shares.
    Unopened,
}

/// What had to be left out so that a large screen fits.
pub enum TerminalLeft {
    Nothing,
    Colors,
    Looks,
    Rows,
}

pub struct TerminalPicture {
    /// Goes up by one. A gap means that a picture is missing.
    pub number: u32,
    /// Whether every row is in it, or only those that changed.
    pub is_whole: bool,
    pub left: TerminalLeft,
    pub columns: u16,
    pub height: u8,
    /// Only if it shows.
    pub cursor: Option<TerminalPlace>,
    /// The number of the first line in `lines`. A gap means that lines are missing.
    pub first_line: u32,
    /// Lines that left at the top. They can be wider than the terminal is now.
    pub lines: Vec<Vec<TerminalRun>>,
    pub rows: Vec<TerminalRow>,
}

pub struct TerminalPlace {
    pub row: u8,
    pub column: u16,
}

pub struct TerminalRow {
    pub place: u8,
    pub runs: Vec<TerminalRun>,
}

/// Characters that look the same. What is not in a row is empty.
pub struct TerminalRun {
    pub text: String,
    /// How many columns all of it takes.
    pub columns: u16,
    /// Whether each character takes two of them.
    pub is_wide: bool,
    /// A single character with marks on it.
    pub is_marked: bool,
    /// `0xRRGGBB`, as for all colors. They are drawn exactly like this, or text could have
    /// the color behind it on one screen only.
    pub color: u32,
    pub behind: u32,
    pub bold: bool,
    pub underlined: bool,
}

/// Checks and reads a picture from the program of our own terminal.
#[frb(sync)]
pub fn read_terminal_picture(bytes: Vec<u8>) -> Option<TerminalPicture> {
    picture::read(&bytes).map(TerminalPicture::from)
}

/// The color of normal text, and the one behind it.
#[frb(sync)]
pub fn terminal_colors() -> (u32, u32) {
    (number(NORMAL_TEXT), number(NORMAL_BEHIND))
}

impl From<TerminalNewsKind> for TerminalNews {
    fn from(kind: TerminalNewsKind) -> Self {
        Self { kind, picture: None }
    }
}

impl From<Picture> for TerminalPicture {
    fn from(from: Picture) -> Self {
        Self {
            number: from.number,
            is_whole: from.is_whole,
            left: match from.left {
                Left::Nothing => TerminalLeft::Nothing,
                Left::Colors => TerminalLeft::Colors,
                Left::Looks => TerminalLeft::Looks,
                Left::Rows => TerminalLeft::Rows,
            },
            columns: from.columns,
            height: from.height,
            cursor: from.cursor.map(|(row, column)| TerminalPlace { row, column }),
            first_line: from.first_line,
            lines: from.lines.iter().map(runs).collect(),
            rows: from
                .rows
                .iter()
                .map(|(place, row)| TerminalRow { place: *place, runs: runs(row) })
                .collect(),
        }
    }
}

fn runs(row: &Row) -> Vec<TerminalRun> {
    let is_same = |one: &Cell, next: &Cell| {
        one.style == next.style
            && one.columns() == next.columns()
            && !one.has_marks()
            && !next.has_marks()
    };
    row.chunk_by(is_same).filter_map(run).collect()
}

fn run(cells: &[Cell]) -> Option<TerminalRun> {
    let first = cells.first()?;
    let Style { text, behind, bold, underlined, reversed } = first.style;
    let (text, behind) = (number(text.rgb(NORMAL_TEXT)), number(behind.rgb(NORMAL_BEHIND)));
    let (color, behind) = if reversed { (behind, text) } else { (text, behind) };
    Some(TerminalRun {
        text: cells.iter().map(Cell::text).collect(),
        columns: cells.iter().map(Cell::columns).sum(),
        is_wide: first.columns() == 2,
        is_marked: first.has_marks(),
        color,
        behind,
        bold,
        underlined,
    })
}

fn number([red, green, blue]: [u8; 3]) -> u32 {
    u32::from_be_bytes([0, red, green, blue])
}

#[cfg(test)]
mod tests {
    use super::*;
    use null9_terminal_picture::Color;

    #[test]
    fn cells_that_look_the_same_become_one_run() {
        let red = Style { text: Color::Own([255, 0, 1]), ..Style::default() };
        let turned = Style { reversed: true, bold: true, ..red };
        let cell = |c, marks: &[char], wide, style| Cell::new(c, marks, wide, style);
        let row = vec![
            cell('a', &[], false, red),
            cell('b', &[], false, red),
            cell('e', &['\u{301}'], false, red),
            cell('e', &['\u{301}'], false, red),
            cell('你', &[], true, red),
            cell('好', &[], true, red),
            cell(' ', &[], false, turned),
        ];
        let seen: Vec<_> = runs(&row)
            .into_iter()
            .map(|run| (run.text, run.columns, run.is_wide, run.is_marked))
            .collect();
        let expected = [
            ("ab", 2, false, false),
            ("e\u{301}", 1, false, true),
            ("e\u{301}", 1, false, true),
            ("你好", 4, true, false),
            (" ", 1, false, false),
        ];
        assert_eq!(
            seen,
            expected.map(|(text, columns, wide, marked)| (text.into(), columns, wide, marked))
        );
        let last = runs(&row).pop().unwrap();
        assert_eq!((last.color, last.behind, last.bold), (0x0c_1113, 0xff_0001, true));
    }
}
