//! Decides from what the check saw whether a picture may leave, and counts what got through.
//! Nothing here asks Windows, so that all rules judge the same pictures.

/// What the program that watches wrote down about one picture. Times are in microseconds.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Picture {
    /// When Windows put it together.
    pub made: i64,
    /// When we got it.
    pub got: i64,
    /// When the check that came after it was done.
    pub checked: i64,
    /// A window of the chosen app was visible on the screen during the check.
    pub window: bool,
    /// The view for switching windows, or another view of the desktop's own, was open.
    pub view: bool,
    /// Since the picture before, Windows told that a window of the chosen app appeared or moved.
    pub told: bool,
    /// Since the picture before, Windows told of a window that was gone before we could ask whose.
    pub unknown: bool,
    /// How many points of the picture have the color of the chosen app.
    pub points: u32,
    /// How many of them are outside of where its windows are now or were at the last check.
    pub outside: u32,
    /// Where they are: left, top, right and bottom.
    pub place: [i32; 4],
}

impl Picture {
    pub fn to_line(self) -> String {
        let [left, top, right, bottom] = self.place;
        format!(
            "P {} {} {} {} {} {} {} {} {} {left} {top} {right} {bottom}",
            self.made,
            self.got,
            self.checked,
            u8::from(self.window),
            u8::from(self.view),
            u8::from(self.told),
            u8::from(self.unknown),
            self.points,
            self.outside,
        )
    }

    pub fn from_line(line: &str) -> Option<Self> {
        let numbers: Vec<i64> =
            line.strip_prefix("P ")?.split(' ').map(|n| n.parse().ok()).collect::<Option<_>>()?;
        let [made, got, checked, window, view, told, unknown, points, outside, place @ ..] =
            numbers.as_slice()
        else {
            return None;
        };
        let place: [i64; 4] = place.try_into().ok()?;
        Some(Self {
            made: *made,
            got: *got,
            checked: *checked,
            window: *window == 1,
            view: *view == 1,
            told: *told == 1,
            unknown: *unknown == 1,
            points: (*points).try_into().ok()?,
            outside: (*outside).try_into().ok()?,
            place: place.map(|n| i32::try_from(n).unwrap_or_default()),
        })
    }

    pub fn shows(&self) -> bool {
        self.points > 0
    }
}

/// How strict the check is.
#[derive(Clone, Copy, Debug)]
pub struct Rule {
    /// The picture waits for a check after it. Otherwise the one before it has to do.
    pub waits: bool,
    pub views: bool,
    pub told: bool,
    /// For how long after the last sign of the app pictures are still held back.
    pub rest_ms: i64,
}

impl Rule {
    pub const STRICT: Self = Self { waits: true, views: true, told: true, rest_ms: 500 };
}

/// Goes through the pictures in their order.
pub struct Judge {
    rule: Rule,
    was_seen: bool,
    /// Whether the check before said that all was clean.
    was_clean: bool,
    last_seen: Option<i64>,
}

impl Judge {
    pub fn new(rule: Rule) -> Self {
        Self { rule, was_seen: false, was_clean: true, last_seen: None }
    }

    /// Whether viewers would get this picture.
    pub fn passes(&mut self, picture: &Picture) -> bool {
        let is_seen = picture.window || (self.rule.views && picture.view);
        let is_told = self.rule.told && (picture.told || picture.unknown);
        // Nothing was looked at since the last check, so it may have been there until now.
        if is_seen || is_told || self.was_seen {
            self.last_seen = Some(picture.checked);
        }
        self.was_seen = is_seen;
        let is_resting = self.rule.rest_ms > 0
            && self.last_seen.is_some_and(|seen| picture.made <= seen + self.rule.rest_ms * 1000);
        let is_clean = !is_seen && !is_told && !is_resting;
        let was_clean = std::mem::replace(&mut self.was_clean, is_clean);
        if self.rule.waits { is_clean } else { was_clean }
    }
}

/// The value that `share` of all are not above. 0 if there are none.
pub fn at(sorted: &[i64], share: f64) -> i64 {
    let last = sorted.len().saturating_sub(1);
    sorted.get((last as f64 * share).round() as usize).copied().unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use super::*;

    const CLEAN: Picture = Picture {
        made: 0,
        got: 0,
        checked: 0,
        window: false,
        view: false,
        told: false,
        unknown: false,
        points: 0,
        outside: 0,
        place: [0; 4],
    };

    /// One picture every 100 ms.
    fn run(rule: Rule, pictures: &[Picture]) -> Vec<bool> {
        let mut judge = Judge::new(rule);
        let timed = pictures.iter().zip(0..).map(|(picture, i)| {
            let made = i * 100_000;
            Picture { made, got: made + 5_000, checked: made + 6_000, ..*picture }
        });
        timed.map(|picture| judge.passes(&picture)).collect()
    }

    #[test]
    fn a_line_comes_back_as_it_was() {
        let picture = Picture {
            made: 5,
            got: 6,
            checked: 7,
            view: true,
            unknown: true,
            points: 9,
            outside: 3,
            place: [-1, 2, 3, 4],
            ..CLEAN
        };
        assert_eq!(Picture::from_line(&picture.to_line()), Some(picture));
        assert_eq!(Picture::from_line("P 1 2"), None);
    }

    #[test]
    fn a_window_stops_its_own_picture_only_if_that_waits() {
        let seen = Picture { window: true, ..CLEAN };
        let rule = Rule { rest_ms: 0, ..Rule::STRICT };
        assert_eq!(run(rule, &[CLEAN, seen, CLEAN]), [true, false, true]);
        let hasty = Rule { waits: false, ..rule };
        assert_eq!(run(hasty, &[CLEAN, seen, CLEAN]), [true, true, false]);
    }

    #[test]
    fn pictures_rest_after_the_window_is_gone() {
        let seen = Picture { window: true, ..CLEAN };
        let mut pictures = vec![CLEAN, seen];
        pictures.extend([CLEAN; 8]);
        // It may have been there until the check at 206 ms, so all up to 706 ms rest.
        let expected = [true, false, false, false, false, false, false, false, true, true];
        assert_eq!(run(Rule::STRICT, &pictures), expected);
    }

    #[test]
    fn a_window_that_was_there_only_between_two_checks_counts() {
        for flash in [Picture { told: true, ..CLEAN }, Picture { unknown: true, ..CLEAN }] {
            assert_eq!(run(Rule::STRICT, &[CLEAN, flash, CLEAN]), [true, false, false]);
            let deaf = Rule { told: false, ..Rule::STRICT };
            assert_eq!(run(deaf, &[CLEAN, flash, CLEAN]), [true, true, true]);
        }
    }

    #[test]
    fn views_of_the_desktop_count_only_if_asked_for() {
        let view = Picture { view: true, ..CLEAN };
        assert_eq!(run(Rule::STRICT, &[view]), [false]);
        assert_eq!(run(Rule { views: false, ..Rule::STRICT }, &[view]), [true]);
    }

    #[test]
    fn finds_the_middle() {
        assert_eq!(at(&[1, 2, 3], 0.5), 2);
        assert_eq!(at(&[1, 2, 3], 1.0), 3);
        assert_eq!(at(&[], 0.5), 0);
    }
}
