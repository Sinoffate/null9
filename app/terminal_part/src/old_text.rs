//! Notices when Windows brings back text that the call was never shown.
//!
//! Windows draws what programs print on a screen of its own, and sends us only what changed
//! there. When a program that had the whole screen ends, Windows draws the text from before it
//! again. Older versions, such as Windows 10, don't say that this is what they do, and no
//! version says it for programs that use the older functions of Windows for this. It looks like
//! new output.
//!
//! But Windows then always draws every row, from the first to the last. So when rows are drawn
//! from the top, they are compared with those that were there while the call could not see them.
#![forbid(unsafe_code)]

use std::collections::HashSet;

/// How many different rows are kept of each kind.
const MOST_ROWS: usize = 20_000;
/// A piece of a row counts as well, because a new width breaks rows at other places. But it
/// must be this long, or every "}" would count.
const PIECE: usize = 3;

#[derive(Default)]
pub struct OldText {
    /// Rows that were on the screen while the call could not see it.
    hidden: HashSet<String>,
    /// There were more of them. This stays, because any of them can come back until the terminal
    /// closes. So the person is asked each time that unknown rows are drawn from the top.
    has_too_many: bool,
    /// Rows that the call has got.
    known: HashSet<String>,
    /// Rows that are not old, so that drawing the same screen again costs nothing. With both sets
    /// full, finding out takes up to 5 ms for each row.
    fine: HashSet<String>,
    /// Where the cursor is, if it has only gone on or down since it was at the very beginning.
    from_top: Option<usize>,
    /// The last row that was drawn that way since [`Self::drawn_rows`] was asked.
    last_drawn: Option<usize>,
}

impl OldText {
    /// Call it after each byte that was printed, with the row and column of the cursor.
    pub fn follow(&mut self, byte: u8, (row, column): (usize, usize), last_row: usize) {
        self.from_top = match self.from_top {
            _ if (row, column) == (0, 0) => Some(0),
            // Everything moves up now, so this is no longer the drawing of a screen.
            Some(from) if byte == b'\n' && from == last_row => None,
            Some(from) if row == from || row == from + 1 => {
                self.last_drawn = self.last_drawn.max(Some(row));
                Some(row)
            }
            _ => None,
        };
    }

    /// Call it when much was drawn at once, and nobody could follow the cursor.
    pub fn all_was_drawn(&mut self, last_row: usize) {
        self.last_drawn = Some(last_row);
        self.from_top = None;
    }

    /// How many rows, from the first, were drawn from the top since this was last asked.
    pub fn drawn_rows(&mut self) -> usize {
        self.last_drawn.take().map_or(0, |last| last + 1)
    }

    pub fn add_hidden(&mut self, row: &str) {
        if self.hidden.contains(row.trim()) || row.trim().is_empty() {
            return;
        }
        self.fine.clear();
        if self.hidden.len() < MOST_ROWS {
            self.hidden.insert(row.trim().to_owned());
        } else {
            self.has_too_many = true;
        }
    }

    pub fn add_known(&mut self, row: &str) {
        if !self.known.contains(row.trim()) {
            if self.known.len() == MOST_ROWS {
                // At worst, the person is asked once more.
                self.known.clear();
            }
            self.known.insert(row.trim().to_owned());
        }
    }

    /// Whether this row can be one that the call was never shown.
    pub fn is_old(&mut self, row: &str) -> bool {
        let row = row.trim();
        if row.is_empty() || self.fine.contains(row) {
            return false;
        }
        let is_old = self.can_be_old(row);
        if !is_old {
            if self.fine.len() == MOST_ROWS {
                self.fine.clear();
            }
            self.fine.insert(row.to_owned());
        }
        is_old
    }

    fn can_be_old(&self, row: &str) -> bool {
        // A piece of what the call has says nothing new. Rows also come in pieces.
        let is_known = |row: &str| {
            self.known.contains(row) || self.known.iter().any(|known| known.contains(row))
        };
        let is_part =
            |long: &str, short: &str| short.chars().count() >= PIECE && long.contains(short);
        let is_hidden = self.has_too_many
            || self.hidden.contains(row)
            || self
                .hidden
                .iter()
                .any(|old| (is_part(old, row) || is_part(row, old)) && !is_known(old));
        // This comes last, because it is seldom needed.
        is_hidden && !is_known(row)
    }
}

#[cfg(test)]
mod tests;
