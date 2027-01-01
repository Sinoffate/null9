//! Sign-ins that are on their way. Only in memory, so they end with a restart.

use std::{
    collections::HashMap,
    sync::{Mutex, MutexGuard},
    time::{Duration, Instant},
};

use sha2::{Digest, Sha256};
use time::OffsetDateTime;
use uuid::Uuid;

use super::service::{Secrets, SignIn};
use crate::{auth, challenges::Purpose};

const MOST: usize = 1_000;
/// From the start to the press on the page.
const IN_THE_BROWSER: Duration = Duration::from_secs(10 * 60);
const FOR_THE_TICKET: Duration = Duration::from_secs(60);
/// For whatever the person still has to give. It never starts again.
const FOR_THE_REST: Duration = Duration::from_secs(5 * 60);

/// Compared as hashes, so that the time it takes says nothing about how much of a guess is
/// right.
pub type Hash = [u8; 32];

pub fn hash(secret: &str) -> Hash {
    Sha256::digest(secret).into()
}

/// The two ways back to an app. A whole address is never taken from anyone.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Back {
    /// Where the app listens on the person's own device.
    Port(u16),
    /// The app's own link.
    Android,
}

/// What the app asked for when it started.
#[derive(Clone)]
pub struct Asked {
    /// Signing in, or what a session wants to do.
    pub purpose: Purpose,
    /// Whose account it is about. `None` for signing in, where nobody knows yet.
    pub username: Option<String>,
    /// What the app called its device. Whoever started this chose it.
    pub device_name: String,
    pub back: Back,
    /// Of the secret that only the app has.
    pub secret_hash: Hash,
}

struct Attempt {
    asked: Asked,
    started_at: OffsetDateTime,
    until: Instant,
    stage: Stage,
}

enum Stage {
    /// The browser is at the login service.
    Away(Secrets),
    /// The browser shows the page with the button. The hash is of what the page and the cookie
    /// hold.
    OnPage(Secrets, String, Hash),
    /// Someone pressed, and the tokens are being fetched.
    Pressed,
    /// The browser took the ticket to the app.
    Ticket(Hash, SignIn),
    /// The app has handed in the ticket, but something from the person is missing.
    Open(SignIn),
    /// A request of the app is using it.
    Used,
}

/// What the page in the browser shows.
pub struct Page {
    pub asked: Asked,
    /// For the page and the cookie.
    pub value: String,
}

/// What is needed to go on after the press.
pub struct Pressed {
    pub id: Uuid,
    pub purpose: Purpose,
    pub back: Back,
    pub started_at: OffsetDateTime,
    pub code: String,
    pub secrets: Secrets,
}

#[derive(Default)]
pub struct Attempts(Mutex<HashMap<Uuid, Attempt>>);

/// A finished sign-in in the hands of one request. It goes back if the request ends without
/// using it up, so that the person can send what was missing.
pub struct Held<'a> {
    attempts: &'a Attempts,
    id: Uuid,
    pub device_name: String,
    sign_in: Option<SignIn>,
}

impl Held<'_> {
    pub fn sign_in(&self) -> &SignIn {
        self.sign_in.as_ref().expect("it is there until it is used up")
    }

    pub fn use_up(mut self) -> SignIn {
        self.attempts.lock().remove(&self.id);
        self.sign_in.take().expect("it is there until it is used up")
    }
}

impl Drop for Held<'_> {
    fn drop(&mut self) {
        if let Some(sign_in) = self.sign_in.take()
            && let Some(attempt) = self.attempts.lock().get_mut(&self.id)
        {
            attempt.stage = Stage::Open(sign_in);
        }
    }
}

impl Attempts {
    fn lock(&self) -> MutexGuard<'_, HashMap<Uuid, Attempt>> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// `None` if too many are waiting.
    pub fn start(&self, asked: Asked, secrets: Secrets, now: Instant) -> Option<Uuid> {
        let mut all = self.lock();
        all.retain(|_, attempt| now < attempt.until);
        if all.len() >= MOST {
            return None;
        }
        let id = Uuid::new_v4();
        let started_at = OffsetDateTime::now_utc();
        let stage = Stage::Away(secrets);
        all.insert(id, Attempt { asked, started_at, until: now + IN_THE_BROWSER, stage });
        Some(id)
    }

    /// Whether this session waits for a person who proves anew who they are.
    pub fn is_waiting(&self, session_id: Uuid, now: Instant) -> bool {
        self.lock().values().any(|attempt| {
            now < attempt.until && attempt.asked.purpose.step_of() == Some(session_id)
        })
    }

    pub fn forget(&self, id: Uuid) {
        self.lock().remove(&id);
    }

    /// The browser came back with this `state`, which works once.
    pub fn came_back(&self, state: &str, code: Option<String>, now: Instant) -> Option<Page> {
        let state = hash(state);
        let mut all = self.lock();
        let is_it = |attempt: &Attempt| matches!(&attempt.stage, Stage::Away(secrets) if hash(&secrets.state) == state);
        let id = *all.iter().find(|(_, attempt)| now < attempt.until && is_it(attempt))?.0;
        let mut attempt = all.remove(&id)?;
        // Without one, the login service said no, or the person did.
        let code = code?;
        let Stage::Away(secrets) = attempt.stage else { return None };
        let value = auth::secret::<32>();
        let asked = attempt.asked.clone();
        attempt.stage = Stage::OnPage(secrets, code, hash(&value));
        all.insert(id, attempt);
        Some(Page { asked, value })
    }

    /// Someone pressed the button, in the browser that got the page: it has the value twice.
    pub fn press(&self, in_form: &str, in_cookie: &str, now: Instant) -> Option<Pressed> {
        let (in_form, in_cookie) = (hash(in_form), hash(in_cookie));
        if in_form != in_cookie {
            return None;
        }
        let mut all = self.lock();
        let is_it =
            |attempt: &Attempt| matches!(&attempt.stage, Stage::OnPage(.., v) if *v == in_form);
        let (id, attempt) =
            all.iter_mut().find(|(_, attempt)| now < attempt.until && is_it(attempt))?;
        let stage = std::mem::replace(&mut attempt.stage, Stage::Pressed);
        let Stage::OnPage(secrets, code, _) = stage else { return None };
        Some(Pressed {
            id: *id,
            purpose: attempt.asked.purpose,
            back: attempt.asked.back,
            started_at: attempt.started_at,
            code,
            secrets,
        })
    }

    /// Returns the ticket for the browser to take to the app.
    pub fn finish(&self, id: Uuid, sign_in: SignIn, now: Instant) -> Option<String> {
        let mut all = self.lock();
        let attempt = all.get_mut(&id)?;
        let ticket = auth::secret::<32>();
        attempt.stage = Stage::Ticket(hash(&ticket), sign_in);
        attempt.until = now + FOR_THE_TICKET;
        Some(ticket)
    }

    /// Hands a finished sign-in to a request of the app that started it. The first time takes
    /// the ticket, which then no longer works.
    pub fn take(
        &self,
        id: Uuid,
        secret: &str,
        ticket: Option<&str>,
        purpose: Purpose,
        now: Instant,
    ) -> Option<Held<'_>> {
        let mut all = self.lock();
        let attempt = all.get_mut(&id)?;
        if now >= attempt.until
            || attempt.asked.purpose != purpose
            || attempt.asked.secret_hash != hash(secret)
        {
            return None;
        }
        let is_first = match (&attempt.stage, ticket) {
            (Stage::Ticket(wanted, _), Some(ticket)) if *wanted == hash(ticket) => true,
            (Stage::Open(_), None) => false,
            _ => return None,
        };
        let (Stage::Ticket(_, sign_in) | Stage::Open(sign_in)) =
            std::mem::replace(&mut attempt.stage, Stage::Used)
        else {
            return None;
        };
        if is_first {
            attempt.until = now + FOR_THE_REST;
        }
        let device_name = attempt.asked.device_name.clone();
        Some(Held { attempts: self, id, device_name, sign_in: Some(sign_in) })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::own_login::service::Person;

    fn asked(purpose: Purpose) -> Asked {
        Asked {
            purpose,
            username: None,
            device_name: "Ann's laptop".into(),
            back: Back::Port(40_000),
            secret_hash: hash("the app's secret"),
        }
    }

    fn sign_in() -> SignIn {
        let person = Person { issuer: "https://login.example".into(), subject: "1".into() };
        SignIn { person, session: None, proved_at: None, renewal: Some("renewal".into()) }
    }

    /// An attempt whose browser has the page.
    fn on_page(all: &Attempts, purpose: Purpose, now: Instant) -> (Uuid, String) {
        let secrets = Secrets::new();
        let state = secrets.state.clone();
        let id = all.start(asked(purpose), secrets, now).unwrap();
        (id, all.came_back(&state, Some("code".into()), now).unwrap().value)
    }

    fn with_ticket(all: &Attempts, purpose: Purpose, now: Instant) -> (Uuid, String) {
        let (id, value) = on_page(all, purpose, now);
        assert_eq!(all.press(&value, &value, now).unwrap().id, id);
        (id, all.finish(id, sign_in(), now).unwrap())
    }

    #[test]
    fn the_browser_comes_back_once_and_within_ten_minutes() {
        let (all, start) = (Attempts::default(), Instant::now());
        let at = |seconds| start + Duration::from_secs(seconds);
        let begin = || {
            let secrets = Secrets::new();
            let state = secrets.state.clone();
            all.start(asked(Purpose::SignIn), secrets, start).unwrap();
            state
        };
        let code = || Some("code".to_owned());
        let state = begin();
        assert!(all.came_back("another", code(), at(1)).is_none());
        assert!(all.came_back(&state, code(), at(599)).is_some());
        assert!(all.came_back(&state, code(), at(599)).is_none());
        assert!(all.came_back(&begin(), code(), at(600)).is_none());
        // What the login service refused can't be tried again with a code.
        let state = begin();
        assert!(all.came_back(&state, None, at(1)).is_none());
        assert!(all.came_back(&state, code(), at(1)).is_none());
    }

    #[test]
    fn a_press_counts_once_and_only_with_the_page_and_its_cookie() {
        let (all, now) = (Attempts::default(), Instant::now());
        let (_, value) = on_page(&all, Purpose::SignIn, now);
        let (_, other) = on_page(&all, Purpose::SignIn, now);
        for (form, cookie) in [(&*value, ""), ("", &*value), (&value, &other), ("", ""), ("a", "a")]
        {
            assert!(all.press(form, cookie, now).is_none());
        }
        assert!(all.press(&value, &value, now + Duration::from_secs(600)).is_none());
        assert!(all.press(&value, &value, now).is_some());
        assert!(all.press(&value, &value, now).is_none());
    }

    #[test]
    fn a_ticket_works_once_for_a_minute_and_with_the_secret_of_the_app() {
        let (all, start) = (Attempts::default(), Instant::now());
        let at = |seconds| start + Duration::from_secs(seconds);
        let take = |id, secret: &str, ticket: Option<&str>, purpose, now| {
            all.take(id, secret, ticket, purpose, now).map(drop).is_some()
        };
        const SECRET: &str = "the app's secret";
        let session = Uuid::from_u128(1);
        let (id, ticket) = with_ticket(&all, Purpose::Delete(session), start);
        let purpose = Purpose::Delete(session);
        assert!(!take(id, "another", Some(&ticket), purpose, at(1)));
        assert!(!take(id, SECRET, Some("another"), purpose, at(1)));
        assert!(!take(id, SECRET, None, purpose, at(1)));
        assert!(!take(id, SECRET, Some(&ticket), Purpose::Delete(Uuid::nil()), at(1)));
        assert!(!take(id, SECRET, Some(&ticket), Purpose::Update(session), at(1)));
        assert!(!take(id, SECRET, Some(&ticket), Purpose::SignIn, at(1)));
        assert!(!take(id, SECRET, Some(&ticket), purpose, at(60)));
        assert!(take(id, SECRET, Some(&ticket), purpose, at(59)));
        // It wasn't used up, so the rest can follow for five minutes, but without the ticket.
        assert!(!take(id, SECRET, Some(&ticket), purpose, at(60)));
        assert!(!take(id, "another", None, purpose, at(60)));
        assert!(take(id, SECRET, None, purpose, at(100)));
        assert!(take(id, SECRET, None, purpose, at(59 + 299)));
        assert!(!take(id, SECRET, None, purpose, at(59 + 300)));

        let (id, ticket) = with_ticket(&all, Purpose::SignIn, start);
        let held = all.take(id, SECRET, Some(&ticket), Purpose::SignIn, start).unwrap();
        // Nobody else gets it meanwhile.
        assert!(!take(id, SECRET, None, Purpose::SignIn, start));
        assert_eq!(held.use_up().person, sign_in().person);
        assert!(!take(id, SECRET, None, Purpose::SignIn, start));
        assert!(!take(id, SECRET, Some(&ticket), Purpose::SignIn, start));
    }

    #[test]
    fn only_so_many_wait() {
        let (all, start) = (Attempts::default(), Instant::now());
        let begin = |now| all.start(asked(Purpose::SignIn), Secrets::new(), now);
        assert!((0..MOST).all(|_| begin(start).is_some()));
        assert!(begin(start).is_none());
        assert!(begin(start + IN_THE_BROWSER).is_some());
        assert_eq!(all.lock().len(), 1);
    }
}
