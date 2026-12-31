//! The rules of four in a row: who plays, whose turn it is and who won. Knows nothing of calls
//! or connections.

use std::{
    collections::HashSet,
    time::{Duration, Instant},
};

use serde::Serialize;
use uuid::Uuid;

use crate::error::{Error, Result, invalid};

const COLUMNS: usize = 7;
const ROWS: usize = 6;
/// How long the place of someone who left is kept for them.
const KEPT: Duration = Duration::from_secs(60);

/// Whose piece it is. The first is whoever asked for the game, or took their place.
#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Side {
    First,
    Second,
}

/// Both count from 0, the rows from below.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize)]
pub struct Cell {
    column: usize,
    row: usize,
}

/// Names people, because someone else can take their place afterwards.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(tag = "how", rename_all = "snake_case")]
pub enum Over {
    /// With all that is in a line. These are more than four if one piece finished two lines.
    Won {
        user_id: Uuid,
        cells: Vec<Cell>,
    },
    /// The board is full, and nobody won.
    Full,
    GaveUp {
        user_id: Uuid,
        winner_id: Uuid,
    },
}

#[derive(Clone, Debug)]
struct Place {
    user_id: Uuid,
    /// Since when they are not in the call.
    gone: Option<Instant>,
}

#[derive(Clone, Debug)]
pub struct Four {
    /// By side.
    places: [Option<Place>; 2],
    /// The pieces in each, from below.
    columns: [Vec<Side>; COLUMNS],
    starts: Side,
    last: Option<Cell>,
    over: Option<Over>,
}

/// All of a game. Everyone in the call may see it.
#[derive(Debug, Serialize)]
pub struct Shown {
    /// By side. One is free before someone presses "Play", or when someone was gone for too long.
    places: [Option<ShownPlace>; 2],
    columns: [Vec<Side>; COLUMNS],
    /// `None` while the game waits for someone to take a place, and when it is over.
    turn: Option<Side>,
    last: Option<Cell>,
    over: Option<Over>,
}

#[derive(Debug, Serialize)]
struct ShownPlace {
    user_id: Uuid,
    /// How long it is still kept for them, if they are gone.
    kept_seconds: Option<u64>,
}

impl Side {
    fn other(self) -> Self {
        match self {
            Self::First => Self::Second,
            Self::Second => Self::First,
        }
    }
}

impl Place {
    /// They were gone for too long.
    fn is_free(&self, now: Instant) -> bool {
        self.gone.is_some_and(|gone| now.saturating_duration_since(gone) >= KEPT)
    }
}

impl Four {
    /// The other place is for whoever takes it first.
    pub fn ask(user_id: Uuid) -> Self {
        Self {
            places: [Some(Place { user_id, gone: None }), None],
            columns: Default::default(),
            starts: Side::First,
            last: None,
            over: None,
        }
    }

    /// Takes a free place, and goes on with the pieces that are there.
    pub fn sit(&mut self, user_id: Uuid, now: Instant) -> Result<()> {
        // A refusal must not free a place, because then nobody would be told.
        if self.places.iter().flatten().any(|p| p.user_id == user_id && !p.is_free(now)) {
            return Err(Error::Conflict("You already play."));
        }
        if self.places.iter().flatten().filter(|place| !place.is_free(now)).count() == 2 {
            return Err(Error::Conflict("Someone else has that place."));
        }
        self.free_places(now);
        if let Some(free) = self.places.iter_mut().find(|place| place.is_none()) {
            *free = Some(Place { user_id, gone: None });
        }
        Ok(())
    }

    /// Lets a piece fall into a column, counted from 0.
    pub fn drop(&mut self, user_id: Uuid, column: usize) -> Result<()> {
        let side = self.side_of(user_id)?;
        self.require_running()?;
        if self.turn() != Some(side) {
            return Err(Error::Conflict("It is not your turn."));
        }
        let Some(pieces) = self.columns.get_mut(column) else {
            return invalid(format!("There are {COLUMNS} columns."));
        };
        if pieces.len() == ROWS {
            return Err(Error::Conflict("This column is full. Pick another one."));
        }
        pieces.push(side);
        let cell = Cell { column, row: pieces.len() - 1 };
        self.last = Some(cell);
        let cells = self.lines_through(cell, side);
        if !cells.is_empty() {
            self.over = Some(Over::Won { user_id, cells });
        } else if self.columns.iter().all(|pieces| pieces.len() == ROWS) {
            self.over = Some(Over::Full);
        }
        Ok(())
    }

    pub fn give_up(&mut self, user_id: Uuid) -> Result<()> {
        self.side_of(user_id)?;
        let [first, second] = self.require_running()?;
        let winner_id = if user_id == first { second } else { first };
        self.over = Some(Over::GaveUp { user_id, winner_id });
        Ok(())
    }

    /// A new game in the same places. This time the other one begins.
    pub fn again(&mut self, user_id: Uuid) -> Result<()> {
        self.side_of(user_id)?;
        if self.over.is_none() {
            return Err(Error::Conflict("This game is not over yet."));
        }
        self.columns = Default::default();
        self.starts = self.starts.other();
        self.last = None;
        self.over = None;
        Ok(())
    }

    /// Notices who is in the call now. Answers whether that changed anything.
    pub fn follow(&mut self, here: &HashSet<Uuid>, now: Instant) -> bool {
        let mut changed = false;
        for place in self.places.iter_mut().flatten() {
            let is_gone = !here.contains(&place.user_id);
            if is_gone != place.gone.is_some() {
                place.gone = is_gone.then_some(now);
                changed = true;
            }
        }
        self.free_places(now) || changed
    }

    pub fn seen(&self, now: Instant) -> Shown {
        let place = |place: &Place| ShownPlace {
            user_id: place.user_id,
            kept_seconds: place
                .gone
                .map(|gone| (gone + KEPT).saturating_duration_since(now).as_secs()),
        };
        Shown {
            places: self.places.each_ref().map(|one| one.as_ref().map(place)),
            columns: self.columns.clone(),
            turn: self.require_running().ok().and_then(|_| self.turn()),
            last: self.last,
            over: self.over.clone(),
        }
    }

    fn free_places(&mut self, now: Instant) -> bool {
        let mut changed = false;
        for place in &mut self.places {
            changed |= place.take_if(|place| place.is_free(now)).is_some();
        }
        changed
    }

    fn side_of(&self, user_id: Uuid) -> Result<Side> {
        let has = |place: &Option<Place>| place.as_ref().is_some_and(|p| p.user_id == user_id);
        match self.places.each_ref().map(has) {
            [true, _] => Ok(Side::First),
            [_, true] => Ok(Side::Second),
            _ => Err(Error::Forbidden("You don't play in this game.")),
        }
    }

    /// Answers who plays.
    fn require_running(&self) -> Result<[Uuid; 2]> {
        match &self.places {
            _ if self.over.is_some() => Err(Error::Conflict("This game is over.")),
            [Some(first), Some(second)] => Ok([first.user_id, second.user_id]),
            _ => Err(Error::Conflict("Nobody plays against you yet.")),
        }
    }

    /// Whose turn it is by the pieces alone.
    fn turn(&self) -> Option<Side> {
        let pieces: usize = self.columns.iter().map(Vec::len).sum();
        Some(if pieces.is_multiple_of(2) { self.starts } else { self.starts.other() })
    }

    /// Every line of four or more that this piece is part of. Each cell is there once.
    fn lines_through(&self, cell: Cell, side: Side) -> Vec<Cell> {
        let mut all = Vec::new();
        for (right, up) in [(1, 0), (0, 1), (1, 1), (1, -1)] {
            let walk = |direction: isize| {
                (1..)
                    .map(move |steps| direction * steps)
                    .map_while(move |steps| {
                        let column = cell.column.checked_add_signed(right * steps)?;
                        Some(Cell { column, row: cell.row.checked_add_signed(up * steps)? })
                    })
                    .take_while(|to| {
                        self.columns.get(to.column).and_then(|c| c.get(to.row)) == Some(&side)
                    })
            };
            let line: Vec<Cell> = walk(1).chain(walk(-1)).collect();
            if line.len() >= 3 {
                all.extend(line);
            }
        }
        if !all.is_empty() {
            all.push(cell);
        }
        all
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Scene {
        game: Four,
        start: Instant,
        ann: Uuid,
        bob: Uuid,
        cat: Uuid,
    }

    /// Ann asks, and Bob plays against her. Cat watches.
    fn scene() -> Scene {
        let mut s = asked();
        s.game.sit(s.bob, s.start).unwrap();
        s
    }

    fn asked() -> Scene {
        let [ann, bob, cat] = [(); 3].map(|()| Uuid::new_v4());
        let start = Instant::now();
        Scene { game: Four::ask(ann), start, ann, bob, cat }
    }

    impl Scene {
        /// Ann begins, and they take turns.
        fn play(&mut self, columns: &[usize]) {
            for (turn, column) in columns.iter().enumerate() {
                let who = if turn % 2 == 0 { self.ann } else { self.bob };
                self.game.drop(who, *column).unwrap();
            }
        }

        fn at(&self, second: u64) -> Instant {
            self.start + Duration::from_secs(second)
        }

        fn follow(&mut self, here: &[Uuid], second: u64) -> bool {
            self.game.follow(&here.iter().copied().collect(), self.at(second))
        }

        fn see(&self) -> Shown {
            self.game.seen(self.start)
        }

        /// Who has a place.
        fn places(&self) -> [Option<Uuid>; 2] {
            self.see().places.map(|place| place.map(|place| place.user_id))
        }
    }

    fn is_conflict(result: Result<()>) -> bool {
        matches!(result, Err(Error::Conflict(_)))
    }

    #[test]
    fn the_first_to_press_play_gets_the_other_side() {
        let mut s = asked();
        assert_eq!(s.places(), [Some(s.ann), None]);
        assert_eq!(s.see().turn, None);
        assert!(is_conflict(s.game.drop(s.ann, 3)));
        assert!(is_conflict(s.game.sit(s.ann, s.start)));
        s.game.sit(s.bob, s.start).unwrap();
        assert!(is_conflict(s.game.sit(s.cat, s.start)));
        assert_eq!(s.places(), [Some(s.ann), Some(s.bob)]);
        assert_eq!(s.see().turn, Some(Side::First));
    }

    #[test]
    fn they_take_turns_and_pieces_fall_down() {
        let mut s = scene();
        assert!(is_conflict(s.game.drop(s.bob, 3)));
        s.game.drop(s.ann, 3).unwrap();
        assert_eq!(s.see().turn, Some(Side::Second));
        assert!(is_conflict(s.game.drop(s.ann, 3)));
        s.game.drop(s.bob, 3).unwrap();
        let shown = s.see();
        assert_eq!(shown.columns[3], [Side::First, Side::Second]);
        assert_eq!(shown.columns.iter().flatten().count(), 2);
        assert_eq!(shown.last, Some(Cell { column: 3, row: 1 }));
        assert_eq!(shown.turn, Some(Side::First));
    }

    #[test]
    fn whoever_watches_cannot_move() {
        let mut s = scene();
        assert!(matches!(s.game.drop(s.cat, 0), Err(Error::Forbidden(_))));
        assert!(matches!(s.game.give_up(s.cat), Err(Error::Forbidden(_))));
        s.play(&[0, 1, 0, 1, 0, 1, 0]);
        assert!(matches!(s.game.again(s.cat), Err(Error::Forbidden(_))));
    }

    #[test]
    fn a_refused_move_changes_nothing() {
        let mut s = scene();
        s.play(&[0, 0, 0, 0, 0, 0]);
        assert!(is_conflict(s.game.drop(s.ann, 0)));
        for column in [7, usize::MAX] {
            assert!(matches!(s.game.drop(s.ann, column), Err(Error::Invalid(_))));
        }
        let shown = s.see();
        assert_eq!((shown.columns[0].len(), shown.turn), (6, Some(Side::First)));
    }

    fn cells(cells: &[(usize, usize)]) -> HashSet<Cell> {
        cells.iter().map(|&(column, row)| Cell { column, row }).collect()
    }

    #[test]
    fn four_in_every_direction_win() {
        for (columns, line) in [
            (&[0, 1, 0, 1, 0, 1, 0][..], [(0, 0), (0, 1), (0, 2), (0, 3)]),
            // The piece in the middle comes last.
            (&[3, 3, 4, 4, 6, 6, 5], [(3, 0), (4, 0), (5, 0), (6, 0)]),
            (&[3, 4, 4, 5, 5, 6, 5, 6, 6, 0, 6], [(3, 0), (4, 1), (5, 2), (6, 3)]),
            (&[3, 2, 2, 1, 1, 0, 1, 0, 0, 6, 0], [(3, 0), (2, 1), (1, 2), (0, 3)]),
        ] {
            let mut s = scene();
            s.play(&columns[..columns.len() - 1]);
            assert_eq!(s.see().over, None, "{columns:?}");
            s.game.drop(s.ann, columns[columns.len() - 1]).unwrap();
            let shown = s.see();
            let Some(Over::Won { user_id, cells: won }) = shown.over else {
                panic!("nobody won with {columns:?}");
            };
            assert_eq!(user_id, s.ann);
            assert_eq!(won.len(), 4);
            assert_eq!(won.into_iter().collect::<HashSet<_>>(), cells(&line));
            assert_eq!(shown.turn, None);
            assert!(is_conflict(s.game.drop(s.bob, 5)));
            assert!(is_conflict(s.game.give_up(s.bob)));
        }
    }

    #[test]
    fn a_line_does_not_go_on_at_the_other_edge() {
        let mut s = scene();
        // Ann has 5 and 6 at the bottom, and 0 and 1 above it.
        s.play(&[5, 0, 6, 1, 0, 3, 1]);
        assert_eq!(s.see().over, None);
    }

    #[test]
    fn a_piece_can_finish_two_lines() {
        let mut s = scene();
        // Ann has three on each side of column 3.
        s.play(&[0, 0, 1, 1, 2, 2, 4, 4, 5, 5, 6, 6, 3]);
        let Some(Over::Won { cells: won, .. }) = s.see().over else { panic!("nobody won") };
        assert_eq!(won.len(), 7);
        assert_eq!(won.into_iter().collect::<HashSet<_>>().len(), 7);
    }

    #[test]
    fn nobody_wins_when_the_board_is_full() {
        let mut s = scene();
        // Columns in pairs that never line up.
        let mut columns = Vec::new();
        for pair in [[0, 1], [2, 3], [4, 5]] {
            for [a, b] in [[0, 1], [0, 1], [1, 0], [1, 0], [0, 1], [0, 1]] {
                columns.extend([pair[a], pair[b]]);
            }
        }
        columns.extend([6; 6]);
        s.play(&columns[..41]);
        assert_eq!(s.see().over, None);
        s.game.drop(s.bob, 6).unwrap();
        assert_eq!(s.see().over, Some(Over::Full));
        assert_eq!(s.see().turn, None);
    }

    #[test]
    fn whoever_gives_up_loses_at_once() {
        let mut s = asked();
        assert!(is_conflict(s.game.give_up(s.ann)));
        s.game.sit(s.bob, s.start).unwrap();
        // Also when it is not their turn.
        s.game.give_up(s.bob).unwrap();
        assert_eq!(s.see().over, Some(Over::GaveUp { user_id: s.bob, winner_id: s.ann }));
    }

    #[test]
    fn the_other_one_begins_the_next_game() {
        let mut s = scene();
        assert!(is_conflict(s.game.again(s.ann)));
        s.play(&[0, 1, 0, 1, 0, 1, 0]);
        s.game.again(s.ann).unwrap();
        let shown = s.see();
        assert_eq!((shown.over, shown.last, shown.turn), (None, None, Some(Side::Second)));
        assert_eq!(shown.columns.iter().flatten().count(), 0);
        s.game.drop(s.bob, 2).unwrap();
        assert_eq!(s.see().columns[2], [Side::Second]);
        s.game.give_up(s.ann).unwrap();
        s.game.again(s.bob).unwrap();
        assert_eq!(s.see().turn, Some(Side::First));
    }

    #[test]
    fn a_place_is_kept_for_a_minute() {
        let mut s = scene();
        let (ann, bob, cat) = (s.ann, s.bob, s.cat);
        s.play(&[3]);
        assert!(!s.follow(&[ann, bob, cat], 5));
        assert!(s.follow(&[ann, cat], 10));
        assert!(!s.follow(&[ann, cat], 11));
        let away = |s: &Scene, second| {
            s.game.seen(s.at(second)).places[1].as_ref().and_then(|place| place.kept_seconds)
        };
        assert_eq!(away(&s, 28), Some(42));
        assert!(is_conflict(s.game.sit(cat, s.at(69))));
        // Back in time, and gone again: the minute starts anew.
        assert!(s.follow(&[ann, bob, cat], 69));
        assert_eq!(away(&s, 69), None);
        assert!(s.follow(&[ann, cat], 100));
        assert!(!s.follow(&[ann, cat], 159));
        assert_eq!(s.places(), [Some(ann), Some(bob)]);
        assert!(s.follow(&[ann, cat], 160));
        assert_eq!(s.places(), [Some(ann), None]);
    }

    #[test]
    fn someone_else_goes_on_from_there() {
        let mut s = scene();
        let (ann, bob, cat) = (s.ann, s.bob, s.cat);
        s.play(&[3, 4]);
        s.follow(&[bob, cat], 10);
        s.follow(&[bob, cat], 70);
        assert_eq!(s.see().turn, None);
        assert!(is_conflict(s.game.give_up(bob)));
        s.game.sit(cat, s.at(71)).unwrap();
        assert_eq!(s.places(), [Some(cat), Some(bob)]);
        assert_eq!(s.see().columns.iter().flatten().count(), 2);
        assert!(matches!(s.game.drop(ann, 0), Err(Error::Forbidden(_))));
        s.game.drop(cat, 0).unwrap();
        assert_eq!(s.see().columns[0], [Side::First]);
    }

    /// Nobody may have looked since the minute was over.
    #[test]
    fn a_free_place_can_be_taken_at_once() {
        let mut s = scene();
        s.follow(&[s.ann, s.cat], 10);
        s.game.sit(s.cat, s.at(70)).unwrap();
        assert_eq!(s.places(), [Some(s.ann), Some(s.cat)]);
    }

    /// Whoever hears of changes from `follow` would otherwise never learn of this one.
    #[test]
    fn a_refused_press_frees_no_place() {
        let mut s = scene();
        s.follow(&[s.ann, s.cat], 10);
        assert!(is_conflict(s.game.sit(s.ann, s.at(70))));
        assert!(s.follow(&[s.ann, s.cat], 70));
        assert_eq!(s.places(), [Some(s.ann), None]);
    }

    #[test]
    fn who_won_stays_known_when_they_leave() {
        let mut s = scene();
        s.play(&[0, 1, 0, 1, 0, 1, 0]);
        s.follow(&[s.bob, s.cat], 10);
        s.follow(&[s.bob, s.cat], 70);
        s.game.sit(s.cat, s.at(71)).unwrap();
        assert!(matches!(s.see().over, Some(Over::Won { user_id, .. }) if user_id == s.ann));
        s.game.again(s.cat).unwrap();
        assert_eq!(s.see().turn, Some(Side::Second));
    }
}
