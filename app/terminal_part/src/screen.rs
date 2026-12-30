//! The screen that a program draws, and what each side has seen of it.
#![forbid(unsafe_code)]

use std::collections::VecDeque;
use std::time::Instant;

use alacritty_terminal::Term;
use alacritty_terminal::grid::Dimensions;
use alacritty_terminal::index::{Column, Line};
use alacritty_terminal::term::cell::{Cell as TermCell, Flags};
use alacritty_terminal::term::{Config, Osc52, TermMode};
use alacritty_terminal::vte::ansi::{self, Handler, Processor};

use crate::answers::Answers;
use crate::picture::{self, Cell, Color, LINES, Lines, Picture, Row, Style};
use crate::protocol::{Side, Size};

impl Dimensions for Size {
    fn total_lines(&self) -> usize {
        self.screen_lines()
    }

    fn screen_lines(&self) -> usize {
        self.rows.into()
    }

    fn columns(&self) -> usize {
        self.columns.into()
    }
}

pub struct Screen {
    term: Term<Answers>,
    parser: Processor,
    answers: Answers,
    /// Lines that left at the top, as finished rows. `None` stands for lines that are missing.
    log: VecDeque<Option<Vec<u8>>>,
    /// How many ever left the log at its beginning.
    log_start: u64,
    window: Seen,
    call: Seen,
    /// Whether the call may see it, and what could then come back.
    shown: Option<Shown>,
    /// Whether that ended by itself, and the app doesn't know yet.
    is_news: bool,
}

#[derive(Clone, Copy)]
struct Shown {
    /// A program had the whole screen. When that ends, the text from before it comes back, and
    /// the person was never shown it.
    under_program: bool,
    /// On Windows, the system keeps a screen of its own. We can't empty that one, and it draws
    /// everything again when the size changes, or when a program gives the whole screen back.
    system_has_more: bool,
}

/// What one side has seen.
#[derive(Default)]
struct Seen {
    last: Option<Picture>,
    number: u32,
    /// The next line of the log, counted from the first ever.
    line: u64,
    /// The number of that line for this side. It does not say how many are missing, because
    /// that would tell the call how much went by during a pause.
    line_number: u32,
    /// Whether something may have changed since.
    is_old: bool,
}

impl Screen {
    pub fn new(size: Size) -> Screen {
        let answers = Answers::default();
        let config = Config {
            scrolling_history: LINES,
            // By default, a program may set the clipboard.
            osc52: Osc52::Disabled,
            kitty_keyboard: false,
            ..Config::default()
        };
        Screen {
            term: Term::new(config, &size, answers.clone()),
            parser: Processor::new(),
            answers,
            log: VecDeque::new(),
            log_start: 0,
            window: Seen { is_old: true, ..Seen::default() },
            call: Seen { is_old: true, ..Seen::default() },
            shown: None,
            is_news: false,
        }
    }

    pub fn mode(&self) -> TermMode {
        *self.term.mode()
    }

    /// Answers for the program that runs, which it gets as if they were typed.
    pub fn take_answers(&self) -> Vec<u8> {
        self.answers.take()
    }

    /// Takes what a program printed.
    pub fn print(&mut self, bytes: &[u8]) {
        if bytes.is_empty() {
            return;
        }
        let had_whole_screen = self.has_whole_screen();
        self.parser.advance(&mut self.term, bytes);
        self.after_print(had_whole_screen);
    }

    /// When to call [`Self::end_wait`]. A program can ask that nobody sees a half-drawn screen.
    pub fn waits_until(&self) -> Option<Instant> {
        self.parser.sync_timeout().sync_timeout()
    }

    /// Shows what a program held back.
    pub fn end_wait(&mut self) {
        let had_whole_screen = self.has_whole_screen();
        self.parser.stop_sync(&mut self.term);
        self.after_print(had_whole_screen);
    }

    fn after_print(&mut self, had_whole_screen: bool) {
        self.mark_old();
        let gave_it_back = had_whole_screen && !self.has_whole_screen();
        self.hide_if(|shown| {
            // It can also have been given back and taken again just now. Then the screen from
            // before was not in any picture, and still isn't.
            gave_it_back && (shown.under_program || shown.system_has_more)
        });
    }

    pub fn resize(&mut self, size: Size) {
        if (size.columns(), size.screen_lines()) == (self.term.columns(), self.term.screen_lines())
        {
            return;
        }
        // Otherwise lines could come back from there, and leave a second time.
        self.collect_lines();
        self.term.resize(size);
        self.mark_old();
        self.hide_if(|shown| shown.system_has_more);
    }

    fn has_whole_screen(&self) -> bool {
        self.term.mode().contains(TermMode::ALT_SCREEN)
    }

    fn mark_old(&mut self) {
        self.window.is_old = true;
        self.call.is_old = true;
    }

    fn hide_if(&mut self, must: impl Fn(Shown) -> bool) {
        if self.shown.is_some_and(must) {
            self.shown = None;
            self.is_news = true;
        }
    }

    /// Whether the call may no longer see the screen since the last time this was asked,
    /// because something could come back that the person was not shown.
    pub fn was_hidden(&mut self) -> bool {
        std::mem::take(&mut self.is_news)
    }

    /// The call may see the screen from now on, and nothing that left it before.
    pub fn show(&mut self, empty: bool) {
        // What was printed up to now counts as before.
        self.parser.stop_sync(&mut self.term);
        if empty {
            self.term.clear_screen(ansi::ClearMode::All);
            self.term.goto(0, 0);
        }
        self.collect_lines();
        self.call.last = None;
        let end = self.log_start + self.log.len() as u64;
        if self.call.line != end {
            self.call.line = end;
            self.call.line_number = self.call.line_number.wrapping_add(1);
        }
        self.shown = Some(Shown {
            under_program: self.has_whole_screen(),
            system_has_more: empty && cfg!(windows),
        });
        self.mark_old();
    }

    pub fn hide(&mut self) {
        self.shown = None;
    }

    /// Moves the lines that left at the top from the library to the log.
    fn collect_lines(&mut self) {
        // The library keeps none for a program with the whole screen. Those from before it are
        // out of reach until it ends.
        if self.has_whole_screen() {
            return;
        }
        let count = self.term.history_size();
        if count == LINES {
            // It dropped older ones, or was about to.
            self.log.push_back(None);
        }
        for line in 1..=count {
            let row = read_row(&self.term, line as i32 - count as i32 - 1);
            self.log.push_back(Some(picture::write_row(&row)));
        }
        self.term.grid_mut().clear_history();
        while self.log.len() > LINES {
            self.log.pop_front();
            self.log_start += 1;
        }
    }

    /// The next picture for one side, if there is something new. Nothing for the call unless
    /// it may see the screen.
    pub fn picture(&mut self, side: Side, is_whole: bool) -> Option<Vec<u8>> {
        if side == Side::Call && self.shown.is_none() {
            return None;
        }
        let seen = match side {
            Side::Window => &self.window,
            Side::Call => &self.call,
        };
        if !is_whole && !seen.is_old {
            return None;
        }
        self.collect_lines();
        let mut now = self.look();
        let seen = match side {
            Side::Window => &mut self.window,
            Side::Call => &mut self.call,
        };
        seen.is_old = false;

        // Lines before a gap are of no use, so only those after the last one go along.
        let from = seen.line.saturating_sub(self.log_start) as usize;
        let mut lines: Vec<&[u8]> = vec![];
        let mut is_missing = seen.line < self.log_start;
        for line in self.log.range(from..) {
            match line {
                Some(row) => lines.push(row),
                None => {
                    lines.clear();
                    is_missing = true;
                }
            }
        }
        let end = self.log_start + self.log.len() as u64;

        let last = seen
            .last
            .as_ref()
            .filter(|last| !is_whole && (last.columns, last.height) == (now.columns, now.height));
        let mut changed = now.clone();
        changed.is_whole = last.is_none();
        if let Some(last) = last {
            changed.rows.retain(|(place, row)| last.rows[usize::from(*place)].1 != *row);
            if changed.rows.is_empty() && last.cursor == now.cursor && seen.line == end {
                return None;
            }
        }
        seen.number = seen.number.wrapping_add(1);
        changed.number = seen.number;
        changed.first_line = seen.line_number.wrapping_add(is_missing.into());
        let how = match side {
            Side::Window => Lines::OldestFirst,
            Side::Call => Lines::Newest,
        };
        let (mut bytes, count) = picture::write(&mut changed, &lines, how);
        if side == Side::Call {
            picture::fill(&mut bytes);
            seen.line = end;
        } else {
            let still_to_come = lines.len() - count;
            seen.line = end - still_to_come as u64;
            seen.is_old = still_to_come > 0;
        }
        seen.line_number = changed.first_line.wrapping_add(count as u32);
        now.number = 0;
        seen.last = Some(now);
        Some(bytes)
    }

    fn look(&self) -> Picture {
        let place = self.term.grid().cursor.point;
        let shows = self.term.mode().contains(TermMode::SHOW_CURSOR);
        let height = self.term.screen_lines() as u8;
        Picture {
            columns: self.term.columns() as u16,
            height,
            cursor: shows.then_some((place.line.0 as u8, place.column.0 as u16)),
            rows: (0..height).map(|row| (row, read_row(&self.term, row.into()))).collect(),
            ..Picture::default()
        }
    }
}

fn read_row(term: &Term<Answers>, line: i32) -> Row {
    let cells = &term.grid()[Line(line)];
    let columns = term.columns();
    let mut row = vec![];
    let mut column = 0;
    while column < columns {
        let cell = &cells[Column(column)];
        // Its other half must be there. Half a character shows as a space.
        let is_wide = cell.flags.contains(Flags::WIDE_CHAR)
            && column + 1 < columns
            && cells[Column(column + 1)].flags.contains(Flags::WIDE_CHAR_SPACER);
        let is_half = !is_wide
            && cell.flags.intersects(
                Flags::WIDE_CHAR | Flags::WIDE_CHAR_SPACER | Flags::LEADING_WIDE_CHAR_SPACER,
            );
        let c = if is_half || cell.flags.contains(Flags::HIDDEN) { ' ' } else { cell.c };
        row.push(Cell::new(c, cell.zerowidth().unwrap_or(&[]), is_wide, style(cell)));
        column += if is_wide { 2 } else { 1 };
    }
    picture::trim(&mut row);
    row
}

fn style(cell: &TermCell) -> Style {
    Style {
        text: color(cell.fg),
        behind: color(cell.bg),
        bold: cell.flags.contains(Flags::BOLD),
        underlined: cell.flags.intersects(Flags::ALL_UNDERLINES),
        reversed: cell.flags.contains(Flags::INVERSE),
    }
}

/// Programs can also change what the numbers mean. We leave that out, so that everyone sees
/// the same colors.
fn color(color: ansi::Color) -> Color {
    match color {
        ansi::Color::Named(name) if (name as usize) < 16 => Color::Table(name as u8),
        ansi::Color::Named(_) => Color::Normal,
        ansi::Color::Indexed(i) => Color::Table(i),
        ansi::Color::Spec(rgb) => Color::Own([rgb.r, rgb.g, rgb.b]),
    }
}

#[cfg(test)]
mod tests;
