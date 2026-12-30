//! What a viewer gets: finished rows, and the reader that checks them.
use alacritty_terminal::{
    Term,
    grid::Dimensions,
    index::{Column, Line},
    term::{TermMode, cell::{Cell, Flags}},
    vte::ansi::Color,
};

pub const MAX_COLS: usize = 300;
pub const MAX_ROWS: usize = 100;
const BOLD: u8 = 1;
const UNDER: u8 = 2;
const REVERSE: u8 = 4;

pub type Row = Vec<u8>;

fn color(out: &mut Vec<u8>, color: Color) {
    match color {
        Color::Named(name) => { out.push(0); out.push((name as usize).min(255) as u8) }
        Color::Indexed(i) => { out.push(1); out.push(i) }
        Color::Spec(c) => { out.push(2); out.extend([c.r, c.g, c.b]) }
    }
}

/// Characters that are not seen, or change where others are seen.
pub fn misleading(c: char) -> bool {
    c.is_control() || matches!(c as u32,
        0xAD | 0x34F | 0x61C | 0x115F | 0x1160 | 0x17B4 | 0x17B5 | 0x180B..=0x180F | 0x200B..=0x200F
        | 0x2028..=0x202E | 0x2060..=0x206F | 0x3164 | 0xFE00..=0xFE0E | 0xFEFF | 0xFFA0
        | 0xFFF0..=0xFFFB | 0x1BCA0..=0x1BCAF | 0x1D173..=0x1D17A | 0xE0000..=0xE0FFF | 0xE000..=0xF8FF
        | 0xF0000..=0x10FFFF)
}

/// One row as runs of equal style: fg, bg, flags, length, text.
pub fn row<T>(term: &Term<T>, line: i32) -> Row {
    let cells = &term.grid()[Line(line)];
    let mut last = 0;
    for c in 0..term.columns() {
        let cell = &cells[Column(c)];
        if cell.c != ' ' && cell.c != '\t' || cell.bg != Cell::default().bg || cell.flags.contains(Flags::INVERSE) { last = c + 1 }
    }
    let mut out = vec![];
    let mut run: Option<(Vec<u8>, String)> = None;
    for c in 0..last {
        let cell = &cells[Column(c)];
        if cell.flags.intersects(Flags::WIDE_CHAR_SPACER) { continue }
        let mut style = vec![];
        color(&mut style, cell.fg);
        color(&mut style, cell.bg);
        let mut flags = 0;
        if cell.flags.contains(Flags::BOLD) { flags |= BOLD }
        if cell.flags.intersects(Flags::ALL_UNDERLINES) { flags |= UNDER }
        if cell.flags.contains(Flags::INVERSE) { flags |= REVERSE }
        style.push(flags);
        if run.as_ref().is_none_or(|(s, _)| *s != style) {
            flush(&mut out, run.take());
            run = Some((style, String::new()));
        }
        let text = &mut run.as_mut().unwrap().1;
        // Hidden text (SGR 8) stays in the library's cells, so it has to go here.
        let hidden = cell.flags.contains(Flags::HIDDEN) || misleading(cell.c);
        text.push(if hidden { ' ' } else { cell.c });
        if !hidden {
            text.extend(cell.zerowidth().unwrap_or(&[]).iter().filter(|c| !misleading(**c)).take(4));
        }
    }
    flush(&mut out, run);
    out
}

fn flush(out: &mut Vec<u8>, run: Option<(Vec<u8>, String)>) {
    if let Some((style, text)) = run {
        out.extend(style);
        out.extend((text.len() as u16).to_le_bytes());
        out.extend(text.as_bytes());
    }
}

pub struct Screen { pub cols: u16, pub rows: Vec<Row>, pub cursor: (u8, u16, bool) }

pub fn screen<T>(term: &Term<T>) -> Screen {
    let p = term.grid().cursor.point;
    Screen {
        cols: term.columns() as u16,
        rows: (0..term.screen_lines() as i32).map(|l| row(term, l)).collect(),
        cursor: (p.line.0 as u8, p.column.0 as u16, term.mode().contains(TermMode::SHOW_CURSOR)),
    }
}

/// number, cols, rows, cursor, then (index, length, row)*, then lines that left.
pub fn message(number: u32, now: &Screen, before: Option<&Screen>, gone: &[Row]) -> Vec<u8> {
    let mut out = number.to_le_bytes().to_vec();
    out.extend(now.cols.to_le_bytes());
    out.push(now.rows.len() as u8);
    out.push(now.cursor.0);
    out.extend(now.cursor.1.to_le_bytes());
    out.push(now.cursor.2 as u8);
    let changed: Vec<_> = now.rows.iter().enumerate()
        .filter(|(i, r)| before.is_none_or(|b| b.rows.get(*i) != Some(r))).collect();
    out.push(changed.len() as u8);
    for (i, r) in changed {
        out.push(i as u8);
        out.extend((r.len() as u32).to_le_bytes());
        out.extend(r);
    }
    out.extend((gone.len() as u16).to_le_bytes());
    for r in gone { out.extend((r.len() as u32).to_le_bytes()); out.extend(r) }
    out
}

/// Checks everything. `None` drops the whole message.
pub fn read(mut m: &[u8]) -> Option<(u32, Vec<(u8, String)>, Vec<String>)> {
    fn take<'a>(m: &mut &'a [u8], n: usize) -> Option<&'a [u8]> {
        let (a, b) = m.split_at_checked(n)?;
        *m = b;
        Some(a)
    }
    fn u16_(m: &mut &[u8]) -> Option<usize> { Some(u16::from_le_bytes(take(m, 2)?.try_into().ok()?) as usize) }
    fn u32_(m: &mut &[u8]) -> Option<usize> { Some(u32::from_le_bytes(take(m, 4)?.try_into().ok()?) as usize) }
    fn text(mut r: &[u8], cols: usize) -> Option<String> {
        let mut all = String::new();
        let mut cells = 0;
        while !r.is_empty() {
            for _ in 0..2 {
                match take(&mut r, 1)?[0] { 0 | 1 => take(&mut r, 1)?, 2 => take(&mut r, 3)?, _ => return None };
            }
            if take(&mut r, 1)?[0] > 7 { return None }
            let n = u16_(&mut r)?;
            let t = std::str::from_utf8(take(&mut r, n)?).ok()?;
            let mut marks = 0;
            for c in t.chars() {
                if misleading(c) { return None }
                if unicode_mark(c) { marks += 1 } else { marks = 0; cells += 1 }
                if marks > 4 || cells > cols { return None }
            }
            all.push_str(t);
        }
        Some(all)
    }
    let m = &mut m;
    let number = u32_(m)? as u32;
    let (cols, rows) = (u16_(m)?, take(m, 1)?[0] as usize);
    if !(20..=MAX_COLS).contains(&cols) || !(5..=MAX_ROWS).contains(&rows) { return None }
    if take(m, 1)?[0] as usize >= rows || u16_(m)? > cols || take(m, 1)?[0] > 1 { return None }
    let mut changed = vec![];
    for _ in 0..take(m, 1)?[0] {
        let i = take(m, 1)?[0];
        if i as usize >= rows { return None }
        let n = u32_(m)?;
        changed.push((i, text(take(m, n)?, cols)?));
    }
    let mut gone = vec![];
    for _ in 0..u16_(m)? { let n = u32_(m)?; gone.push(text(take(m, n)?, cols)?) }
    // The rest is filling.
    m.iter().all(|b| *b == 0).then_some((number, changed, gone))
}

fn unicode_mark(c: char) -> bool {
    matches!(c as u32, 0x300..=0x36F | 0x483..=0x489 | 0x591..=0x5C7 | 0x610..=0x61A | 0x64B..=0x65F | 0x1AB0..=0x1AFF | 0x1DC0..=0x1DFF | 0x20D0..=0x20FF | 0xFE0F | 0xFE20..=0xFE2F)
}

pub fn fill(mut m: Vec<u8>) -> Option<Vec<u8>> {
    let to = [1, 4, 16, 60].into_iter().map(|k| k * 1024).find(|k| *k >= m.len())?;
    m.resize(to, 0);
    Some(m)
}
