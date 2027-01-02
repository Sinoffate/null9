//! Apps that cover the screen: while a window of one of them is open on it, nothing of the screen goes
//! out. These are the rules. capture/windows/guard.rs looks at the windows.

use std::sync::{Mutex, MutexGuard, PoisonError};
use std::time::{Duration, Instant};

use serde::Deserialize;

use crate::protocol::Report;

/// How long nothing goes out after the last sign of such an app. Windows fades windows out. In the
/// trial, tests/never_show, pictures still showed one after 400 milliseconds.
pub const REST: Duration = Duration::from_secs(1);

/// How many apps there may be.
pub const MOST: usize = 50;

/// The longest name of a file in Windows.
const LONGEST_NAME: usize = 255;

/// Programs of Windows that have windows for everything. With one of these, the share would be covered
/// all the time.
const NEVER: [&str; 2] = ["explorer.exe", "applicationframehost.exe"];

/// The longest name of an app, in UTF-16 units. The app shortens it to this, in covering_app.dart.
const LONGEST_WORDS: usize = 60;

/// An app that covers the screen.
#[derive(Clone, Debug, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct CoveringApp {
    /// The name of its program's file, and never a path: many programs move to another folder with each
    /// update, and would go out from then on.
    pub file: String,
    /// What the person calls it. It is only for the sign on their own screen.
    pub name: String,
}

/// The apps to look for, from the app to the thread that captures.
#[derive(Default)]
pub struct List(Mutex<Wishes>);

#[derive(Default)]
struct Wishes {
    apps: Vec<CoveringApp>,
    is_new: bool,
    try_again: bool,
}

impl List {
    /// Looks for these from now on.
    pub fn set(&self, apps: Vec<CoveringApp>) {
        let mut wishes = self.wishes();
        wishes.apps = apps;
        wishes.is_new = true;
    }

    /// The apps, if they changed since the last call.
    pub fn changed(&self) -> Option<Vec<CoveringApp>> {
        let mut wishes = self.wishes();
        std::mem::take(&mut wishes.is_new).then(|| wishes.apps.clone())
    }

    /// The person wants to go on after the check failed.
    pub fn try_again(&self) {
        self.wishes().try_again = true;
    }

    /// Whether the person wanted that since the last call.
    pub fn wants_again(&self) -> bool {
        std::mem::take(&mut self.wishes().try_again)
    }

    fn wishes(&self) -> MutexGuard<'_, Wishes> {
        self.0.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

/// What a source gets to look for the apps, and to say what it found.
pub struct Apps<'a> {
    pub list: &'a List,
    pub tell: &'a dyn Fn(Report),
}

/// Whether the app may ask for these.
pub fn make_sense(apps: &[CoveringApp]) -> bool {
    apps.len() <= MOST
        && apps.iter().all(|CoveringApp { file, name }| {
            !file.is_empty()
                && file.encode_utf16().count() <= LONGEST_NAME
                && !file.contains(['\\', '/', ':', '\0'])
                && !NEVER.contains(&file.to_lowercase().as_str())
                && name.encode_utf16().count() <= LONGEST_WORDS
                && !name.contains('\0')
        })
}

/// What the sign on the person's own screen says.
pub fn words_for(sign: Sign, apps: &[CoveringApp]) -> [String; 2] {
    let why = match sign {
        Sign::App(app) if let Some(app) = apps.get(app) => {
            format!("Because {} is open on the screen you share", app.name)
        }
        _ => "Because Windows does not say whose window is open on it".into(),
    };
    ["Viewers see the pause card".into(), why]
}

/// A reason to let nothing out.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Sign {
    /// A window of this app is on the screen, or was since the check before. It counts by its place in
    /// the list.
    App(usize),
    /// A window is there, and Windows does not say whose it is.
    Unknown,
}

/// The check did not work.
#[derive(Debug, PartialEq)]
pub struct Failed;

/// What Windows told about a window since the check before.
#[derive(Clone, Copy, Debug)]
pub struct Told {
    /// It moved, or came back from somewhere. Otherwise it only showed or hid.
    pub has_moved: bool,
    /// At the check before, it was open beside the shared screen.
    pub was_beside: bool,
    pub now: Now,
}

/// Where that window is now, even if it does not show.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Now {
    OnScreen,
    Beside,
    Gone,
}

impl Told {
    /// Whether the window may have been on the shared screen in between. Someone can work with such
    /// an app on another screen, and its menus come and go all the time.
    pub fn counts(self) -> bool {
        match self.now {
            Now::OnScreen => true,
            // A program can show its window first, and then move it to where it was last time.
            Now::Beside => self.has_moved && !self.was_beside,
            Now::Gone => self.has_moved || !self.was_beside,
        }
    }
}

/// Lets a picture out only if a check after it finds nothing, and nothing was found for a while.
#[derive(Debug, Default)]
pub struct Gate {
    state: State,
    told: Option<Hides>,
    /// The places in the list may mean other apps than what was told.
    is_list_new: bool,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
enum State {
    /// The pictures come from a capture that began when all was clean.
    #[default]
    Open,
    Held {
        sign: Sign,
        /// When there was a sign last, or may have been.
        last: Instant,
        /// Whether the check before found one. It may have been there until the next check.
        was_there: bool,
    },
    /// A check did not work. It takes the person to go on.
    Stopped,
}

/// Why nothing goes out.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Hides {
    Sign(Sign),
    Failed,
}

impl Gate {
    /// Looks, and says whether a picture from before that may go out.
    pub fn check(&mut self, look: impl FnOnce() -> Result<Option<Sign>, Failed>) -> bool {
        let found = look();
        // Only now. On a busy computer the look can take long, and the app can be there until its end.
        self.passes(found, Instant::now())
    }

    fn passes(&mut self, found: Result<Option<Sign>, Failed>, now: Instant) -> bool {
        self.state = match (found, self.state) {
            (Err(Failed), _) | (_, State::Stopped) => State::Stopped,
            (Ok(Some(sign)), _) => State::Held { sign, last: now, was_there: true },
            (Ok(None), State::Held { sign, was_there: true, .. }) => {
                State::Held { sign, last: now, was_there: false }
            }
            (Ok(None), state) => state,
        };
        self.state == State::Open
    }

    /// Goes on after a check that did not work, as if something had been there until now.
    pub fn try_again(&mut self, now: Instant) {
        if self.state == State::Stopped {
            self.state = State::Held { sign: Sign::Unknown, last: now, was_there: true };
        }
    }

    /// Whether the last check let pictures out.
    pub fn is_open(&self) -> bool {
        self.state == State::Open
    }

    /// Whether the rest is over, so that a new capture may begin. What the old one still has can be
    /// from before. Every picture of the new one still needs a check.
    pub fn is_over(&self, now: Instant) -> bool {
        matches!(self.state, State::Held { last, was_there: false, .. }
            if now.saturating_duration_since(last) >= REST)
    }

    /// The new capture has begun, and nothing is left of the old one.
    pub fn open(&mut self) {
        self.state = State::Open;
    }

    /// The list is another one from the next check on.
    pub fn list_changed(&mut self) {
        self.is_list_new = true;
    }

    /// What was found last, while nothing goes out because of it.
    pub fn sign(&self) -> Option<Sign> {
        match self.state {
            State::Held { sign, .. } => Some(sign),
            State::Open | State::Stopped => None,
        }
    }

    /// What to tell the app, if that changed. `is_out` says whether a picture went out just now.
    pub fn news(&mut self, is_out: bool) -> Option<Report> {
        let now = match self.state {
            State::Open => None,
            State::Held { sign, .. } => Some(Hides::Sign(sign)),
            State::Stopped => Some(Hides::Failed),
        };
        // Only what a check with the new list found has its place there.
        let is_found = matches!(self.state, State::Held { was_there: true, .. });
        let is_renamed = is_found && std::mem::take(&mut self.is_list_new);
        // The new capture has to show that it works first.
        if (now == self.told && !is_renamed) || (now.is_none() && !is_out) {
            return None;
        }
        self.told = now;
        Some(match now {
            None => Report::AppsGone,
            Some(Hides::Sign(Sign::App(app))) => Report::AppOpen { app: Some(app) },
            Some(Hides::Sign(Sign::Unknown)) => Report::AppOpen { app: None },
            Some(Hides::Failed) => Report::Unchecked,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const CLEAN: Result<Option<Sign>, Failed> = Ok(None);
    const MAIL: Result<Option<Sign>, Failed> = Ok(Some(Sign::App(1)));

    fn ms(count: u64) -> Duration {
        Duration::from_millis(count)
    }

    #[test]
    fn holds_every_picture_until_a_new_capture() {
        let (mut gate, start) = (Gate::default(), Instant::now());
        assert!(gate.passes(CLEAN, start));
        assert!(!gate.passes(MAIL, start + ms(16)));
        // It may have gone just before this check.
        assert!(!gate.passes(CLEAN, start + ms(500)));
        assert!(!gate.is_over(start + ms(1499)));
        assert!(gate.is_over(start + ms(1500)));
        // The old capture can still have a picture from before.
        assert!(!gate.passes(CLEAN, start + ms(1600)));
        gate.open();
        assert!(gate.passes(CLEAN, start + ms(1700)));
    }

    #[test]
    fn a_slow_look_does_not_shorten_the_rest() {
        let mut gate = Gate::default();
        assert!(!gate.check(|| MAIL));
        let mut gone = None;
        assert!(!gate.check(|| {
            std::thread::sleep(ms(50));
            gone = Some(Instant::now());
            CLEAN
        }));
        assert!(!gate.is_over(gone.unwrap() + REST - ms(1)));
    }

    #[test]
    fn rests_anew_after_each_sign() {
        let (mut gate, start) = (Gate::default(), Instant::now());
        for at in [0, 900, 1800] {
            assert!(!gate.passes(MAIL, start + ms(at)));
            assert!(!gate.is_over(start + ms(at + 5000)), "no check says that it is gone");
            assert!(!gate.passes(CLEAN, start + ms(at + 10)));
            assert!(!gate.is_over(start + ms(at + 900)));
        }
        assert!(gate.is_over(start + ms(2810)));
        // Another sign can come between the new capture and its first picture.
        gate.open();
        assert!(!gate.passes(Ok(Some(Sign::Unknown)), start + ms(2820)));
        assert!(!gate.passes(CLEAN, start + ms(2830)));
    }

    #[test]
    fn a_failed_check_stops_it_until_the_person_goes_on() {
        let (mut gate, start) = (Gate::default(), Instant::now());
        assert!(!gate.passes(Err(Failed), start));
        for at in [10, 20, 5000] {
            assert!(!gate.passes(CLEAN, start + ms(at)));
            assert!(!gate.is_over(start + ms(at)));
        }
        gate.try_again(start + ms(6000));
        assert!(!gate.is_over(start + ms(9000)), "there was no check yet");
        assert!(!gate.passes(CLEAN, start + ms(6010)));
        assert!(!gate.is_over(start + ms(7009)));
        assert!(gate.is_over(start + ms(7010)));
        assert!(!gate.passes(Err(Failed), start + ms(7020)));
        assert!(!gate.is_over(start + ms(9000)));
    }

    #[test]
    fn trying_again_changes_nothing_without_a_failed_check() {
        let (mut gate, start) = (Gate::default(), Instant::now());
        gate.try_again(start);
        assert!(gate.passes(CLEAN, start));
        assert!(!gate.passes(MAIL, start));
        assert!(!gate.passes(CLEAN, start));
        gate.try_again(start + ms(900));
        assert!(gate.is_over(start + ms(1000)));
    }

    #[test]
    fn says_again_what_is_open_when_the_list_changed() {
        let (mut gate, start) = (Gate::default(), Instant::now());
        gate.passes(MAIL, start);
        assert_eq!(gate.news(false), Some(Report::AppOpen { app: Some(1) }));
        gate.list_changed();
        // Nothing is there now, so the place is still one of the old list.
        gate.passes(CLEAN, start);
        assert_eq!(gate.news(false), None);
        // The same place, and another app.
        gate.passes(MAIL, start);
        assert_eq!(gate.news(false), Some(Report::AppOpen { app: Some(1) }));
        assert_eq!(gate.news(false), None);
    }

    #[test]
    fn tells_the_app_only_what_changed() {
        let (mut gate, start) = (Gate::default(), Instant::now());
        gate.passes(CLEAN, start);
        assert_eq!(gate.news(true), None);
        gate.passes(MAIL, start);
        assert_eq!(gate.news(false), Some(Report::AppOpen { app: Some(1) }));
        gate.passes(CLEAN, start);
        assert_eq!(gate.news(false), None);
        gate.passes(Ok(Some(Sign::Unknown)), start);
        assert_eq!(gate.news(false), Some(Report::AppOpen { app: None }));
        gate.open();
        assert_eq!(gate.news(false), None, "no picture came yet");
        gate.passes(CLEAN, start);
        assert_eq!(gate.news(true), Some(Report::AppsGone));
        assert_eq!(gate.news(true), None);
        gate.passes(Err(Failed), start);
        assert_eq!(gate.news(false), Some(Report::Unchecked));
    }

    #[test]
    fn what_happens_beside_the_screen_does_not_count() {
        let told = |has_moved, was_beside, now| Told { has_moved, was_beside, now }.counts();
        for (has_moved, was_beside) in [(false, false), (false, true), (true, false), (true, true)]
        {
            assert!(told(has_moved, was_beside, Now::OnScreen));
        }
        // A menu of a window on another screen.
        assert!(!told(false, false, Now::Beside));
        assert!(!told(true, true, Now::Beside));
        // It showed somewhere, and moved there.
        assert!(told(true, false, Now::Beside));
        // Nobody can say any more where it was.
        assert!(told(false, false, Now::Gone));
        assert!(told(true, true, Now::Gone));
        assert!(!told(false, true, Now::Gone));
    }

    fn app(file: &str) -> CoveringApp {
        CoveringApp { file: file.into(), name: "Mail & more".into() }
    }

    #[test]
    fn takes_only_names_of_files() {
        let take =
            |files: &[&str]| make_sense(&files.iter().map(|file| app(file)).collect::<Vec<_>>());
        assert!(take(&[]));
        assert!(take(&["Passwords.exe", "Почта.exe"]));
        for wrong in ["", "C:\\a.exe", "a/b.exe", "a:b", "Explorer.EXE", "ApplicationFrameHost.exe"]
        {
            assert!(!take(&["Passwords.exe", wrong]), "{wrong}");
        }
        assert!(!take(&[&"a".repeat(256)]));
        assert!(take(&["a.exe"; MOST]));
        assert!(!take(&["a.exe"; MOST + 1]));
        let long = CoveringApp { file: "a.exe".into(), name: "a".repeat(101) };
        assert!(!make_sense(&[long]));
    }

    #[test]
    fn the_sign_says_which_app_it_is() {
        let apps = [app("a.exe")];
        let [_, why] = words_for(Sign::App(0), &apps);
        assert_eq!(why, "Because Mail & more is open on the screen you share");
        let [_, why] = words_for(Sign::Unknown, &apps);
        assert!(why.contains("does not say"));
        assert_eq!(words_for(Sign::App(1), &apps)[1], why);
    }

    #[test]
    fn hands_over_each_wish_once() {
        let list = List::default();
        assert_eq!(list.changed(), None);
        list.set(vec![app("Mail.EXE")]);
        assert_eq!(list.changed(), Some(vec![app("Mail.EXE")]));
        assert_eq!(list.changed(), None);
        list.set(vec![]);
        assert_eq!(list.changed(), Some(vec![]));
        assert!(!list.wants_again());
        list.try_again();
        assert!(list.wants_again());
        assert!(!list.wants_again());
    }
}
