//! What people say about themselves for now: that they are away or do not want to be
//! disturbed, and a few words of their own. Only people who share a server with them see it.
//!
//! An app can also say that nobody uses its device, if the person turned that on. That is
//! kept in memory for as long as the device is connected, and never stored or logged.

use std::{
    collections::{BTreeSet, HashMap},
    sync::{Mutex, MutexGuard},
    time::Duration,
};

use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    accounts::{self, Account},
    auth::Caller,
    error::{Result, invalid},
    events::{self, Personal},
    extract::Json,
    profiles::Change,
    text,
};

type State = axum::extract::State<App>;

const MOST_CHARS: usize = 128;
const LONGEST: time::Duration = time::Duration::days(366);
/// How often to remove what has ended. Nobody is shown it in between.
const EVERY: Duration = Duration::from_secs(5);
/// Longer than the message about a device that nobody uses. Those about calls can be large,
/// and are not worth reading twice.
const MOST_BYTES: usize = 64;

#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
pub enum Availability {
    #[default]
    Online,
    Away,
    /// Also silences notifications on all of the person's devices.
    DoNotDisturb,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Status {
    availability: Availability,
    /// Empty without one.
    #[serde(default)]
    emoji: String,
    #[serde(default)]
    words: String,
    /// When the emoji and the words end. They stay without one.
    #[serde(default, with = "time::serde::rfc3339::option")]
    ends_at: Option<OffsetDateTime>,
}

impl Status {
    /// The same with tidy text, unless something in it is not allowed.
    fn checked(self, now: OffsetDateTime) -> Result<Self> {
        let words = text::line("The status", &self.words, MOST_CHARS)?;
        let emoji = match self.emoji.as_str() {
            "" => "",
            // The crate gives each emoji one spelling.
            typed => match emojis::get(typed) {
                Some(known) => known.as_str(),
                None => return invalid("Choose a single emoji for the status."),
            },
        };
        let ends_at = self.ends_at.filter(|_| !(words.is_empty() && emoji.is_empty()));
        if ends_at.is_some_and(|end| end <= now || end > now + LONGEST) {
            return invalid("A status has to end later than now, and within a year.");
        }
        Ok(Self { emoji: emoji.into(), words, ends_at, ..self })
    }

    fn says_nothing(&self) -> bool {
        self.availability == Availability::Online && self.emoji.is_empty() && self.words.is_empty()
    }
}

/// Replaces the caller's status.
pub async fn set(app: State, caller: Caller, Json(body): Json<Status>) -> Result<Json<Account>> {
    let status = body.checked(OffsetDateTime::now_utc())?;
    // Taking one away always works.
    if !status.says_nothing() {
        app.limits.status(caller.user_id)?;
    }
    let mut change = Change::start(&app, caller.user_id).await?;
    let before = availability(&mut change.tx, caller.user_id).await?;
    let changed = if status.says_nothing() {
        sqlx::query("DELETE FROM statuses WHERE user_id = $1")
            .bind(caller.user_id)
            .execute(&mut *change.tx)
            .await?
    } else {
        sqlx::query(
            "INSERT INTO statuses AS old (user_id, availability, emoji, words, ends_at)
             VALUES ($1, $2, $3, $4, $5)
             ON CONFLICT (user_id) DO UPDATE SET availability = excluded.availability,
                 emoji = excluded.emoji, words = excluded.words, ends_at = excluded.ends_at
             WHERE (old.availability, old.emoji, old.words, old.ends_at) IS DISTINCT FROM
                 (excluded.availability, excluded.emoji, excluded.words, excluded.ends_at)",
        )
        .bind(caller.user_id)
        .bind(status.availability)
        .bind(&status.emoji)
        .bind(&status.words)
        .bind(status.ends_at)
        .execute(&mut *change.tx)
        .await?
    };
    // Someone can also silence notifications without telling others. Only a status that did
    // so ends that.
    let is_silent = status.availability == Availability::DoNotDisturb;
    if is_silent || before == Availability::DoNotDisturb {
        silence(&mut change.tx, caller.user_id, is_silent).await?;
    }
    let account = accounts::load(&mut change.tx, caller.user_id).await?;
    if changed.rows_affected() > 0 {
        change.save().await?;
    } else {
        change.tx.commit().await?;
    }
    Ok(Json(account))
}

pub async fn availability(db: &mut PgConnection, user_id: Uuid) -> Result<Availability> {
    let found = sqlx::query_scalar("SELECT availability FROM statuses WHERE user_id = $1")
        .bind(user_id)
        .fetch_optional(db)
        .await?;
    Ok(found.unwrap_or_default())
}

/// Turns the person's notifications off or on, and tells their devices if that changed.
async fn silence(db: &mut PgConnection, user_id: Uuid, on: bool) -> Result<()> {
    let changed =
        sqlx::query("UPDATE users SET do_not_disturb = $2 WHERE id = $1 AND do_not_disturb <> $2")
            .bind(user_id)
            .bind(on)
            .execute(&mut *db)
            .await?;
    if changed.rows_affected() > 0 {
        events::tell_person(db, user_id, Personal::NotificationsChanged).await?;
    }
    Ok(())
}

/// For someone who lets notifications in again: others must not go on seeing that they do
/// not want to be disturbed.
pub async fn end_do_not_disturb(app: &App, user_id: Uuid) -> Result<()> {
    let mut change = Change::start(app, user_id).await?;
    silence(&mut change.tx, user_id, false).await?;
    if availability(&mut change.tx, user_id).await? == Availability::DoNotDisturb {
        for query in [
            "DELETE FROM statuses WHERE user_id = $1 AND emoji = '' AND words = ''",
            "UPDATE statuses SET availability = 'online' WHERE user_id = $1",
        ] {
            sqlx::query(query).bind(user_id).execute(&mut *change.tx).await?;
        }
        return change.save().await;
    }
    change.tx.commit().await?;
    Ok(())
}

/// Removes words that have ended, for ever, and tells the apps that show them.
pub async fn watch(app: App) {
    let mut has_failed = false;
    loop {
        tokio::time::sleep(EVERY).await;
        let result = remove_ended(&app).await;
        if let (Err(error), false) = (&result, has_failed) {
            tracing::warn!(?error, "could not remove statuses that have ended, trying again");
        }
        has_failed = result.is_err();
    }
}

async fn remove_ended(app: &App) -> Result<()> {
    let ended: Vec<Uuid> =
        sqlx::query_scalar("SELECT user_id FROM statuses WHERE ends_at <= now() LIMIT 1000")
            .fetch_all(&app.db)
            .await?;
    let mut result = Ok(());
    for user_id in ended {
        // One that fails must not hold up the others.
        result = result.and(remove_words(app, user_id).await);
    }
    result
}

async fn remove_words(app: &App, user_id: Uuid) -> Result<()> {
    let mut change = Change::start(app, user_id).await?;
    let mut changed = 0;
    // The person may have written something new meanwhile.
    for query in [
        "DELETE FROM statuses
         WHERE user_id = $1 AND ends_at <= now() AND availability = 'online'",
        "UPDATE statuses SET emoji = '', words = '', ends_at = NULL
         WHERE user_id = $1 AND ends_at <= now()",
    ] {
        changed += sqlx::query(query).bind(user_id).execute(&mut *change.tx).await?.rows_affected();
    }
    if changed > 0 {
        change.save().await?;
    }
    Ok(())
}

#[derive(Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
enum FromApp {
    Idle { idle: bool },
}

/// The connections of devices that nobody uses, as their apps say, and whose they are.
#[derive(Default)]
pub struct Idle(Mutex<HashMap<Uuid, Uuid>>);

impl Idle {
    fn lock(&self) -> MutexGuard<'_, HashMap<Uuid, Uuid>> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// To call when a live connection ends.
    pub fn forget(&self, connection: Uuid) {
        self.lock().remove(&connection);
    }

    /// Those who use none of their devices. `open` has how many connections each person has.
    /// A device that says nothing counts as used.
    pub fn people(&self, open: &HashMap<Uuid, usize>) -> BTreeSet<Uuid> {
        let mut idle = HashMap::<Uuid, usize>::new();
        for user in self.lock().values() {
            *idle.entry(*user).or_default() += 1;
        }
        idle.into_iter()
            .filter(|(user, count)| open.get(user).is_some_and(|open| count >= open))
            .map(|(user, _)| user)
            .collect()
    }
}

/// Handles a message, if it is about a device that nobody uses. Says whether it was.
pub fn receive(app: &App, caller: &Caller, connection: Uuid, text: &str) -> bool {
    if text.len() > MOST_BYTES {
        return false;
    }
    let Ok(FromApp::Idle { idle }) = serde_json::from_str(text) else { return false };
    if !idle {
        // Always counts, because the person may have turned this off.
        app.idle.forget(connection);
    } else if app.limits.idle(caller.session_id).is_ok() {
        app.idle.lock().insert(connection, caller.user_id);
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    fn status(emoji: &str, words: &str, ends_at: Option<OffsetDateTime>) -> Status {
        let (emoji, words) = (emoji.into(), words.into());
        Status { availability: Availability::Online, emoji, words, ends_at }
    }

    #[test]
    fn keeps_only_what_can_be_shown() {
        let now = OffsetDateTime::UNIX_EPOCH;
        let hour = time::Duration::HOUR;
        let tidy = status("❤", "  At lunch ", Some(now + hour)).checked(now).unwrap();
        assert_eq!((tidy.emoji.as_str(), tidy.words.as_str()), ("❤️", "At lunch"));
        assert_eq!(tidy.ends_at, Some(now + hour));

        // Nothing is left that could end.
        let empty = status("", " ", Some(now - hour)).checked(now).unwrap();
        assert!(empty.says_nothing() && empty.ends_at.is_none());

        for bad in [
            status("no", "", None),
            status("👍👍", "", None),
            status("", "a\nb", None),
            status("", "a\u{202E}b", None),
            status("", &"é".repeat(129), None),
            status("", "a", Some(now)),
            status("", "a", Some(now + LONGEST + hour)),
        ] {
            assert!(bad.clone().checked(now).is_err(), "{bad:?}");
        }
    }

    #[test]
    fn only_someone_who_uses_no_device_is_idle() {
        let idle = Idle::default();
        let [user, other, laptop, phone, theirs] = [(); 5].map(|()| Uuid::new_v4());
        let open = HashMap::from([(user, 2), (other, 1)]);
        idle.lock().insert(laptop, user);
        idle.lock().insert(theirs, other);
        assert_eq!(idle.people(&open), BTreeSet::from([other]));
        idle.lock().insert(phone, user);
        assert_eq!(idle.people(&open), BTreeSet::from([user, other]));
        idle.forget(laptop);
        assert_eq!(idle.people(&open), BTreeSet::from([other]));
        // Someone whose last connection has just ended.
        assert!(idle.people(&HashMap::new()).is_empty());
    }
}
