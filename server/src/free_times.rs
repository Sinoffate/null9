//! Messages that ask when people are free. Each person marks the half hours of up to 14 days,
//! and everyone who can read the message sees who is free when.

use std::{collections::HashMap, sync::Arc};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, types::JsonValue};
use time::{Duration, OffsetDateTime, UtcOffset};
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path},
    messages::{self, Message},
    text,
};

type State = axum::extract::State<App>;

/// It can become the title of an event, which has the same limit.
const TITLE_CHARS: usize = 100;
const DAYS: std::ops::RangeInclusive<usize> = 1..=14;
/// Up to 25 hours, which is how long a day is when the clocks go back.
const HALF_HOURS: std::ops::RangeInclusive<i16> = 1..=50;
const HALF_HOUR: Duration = Duration::minutes(30);
/// Some time zones are 15 minutes away from the half hours of the others.
const QUARTER: i64 = 15 * 60;
const FURTHEST: Duration = Duration::days(366);
/// How long the answers stay after the last day. `events::clean_up_once` says the same.
const KEPT: Duration = Duration::days(7);

/// How many people a message names. `show` names all of them.
const PEOPLE_SHOWN: usize = 10;

const NOT_TO_COME: &str = "The days have to be to come, and within a year.";
const NOT_CHANGED: Error = Error::Conflict("The question can't be changed once it is sent.");
const ANSWER_CHANGED: Error = Error::Refused(
    StatusCode::CONFLICT,
    "answer_changed",
    "You changed your answer on another device. Look at it again.",
);

/// The hours of one day that people can choose from.
#[derive(Clone, Copy, Serialize, Deserialize)]
struct Day {
    #[serde(with = "time::serde::rfc3339")]
    starts_at: OffsetDateTime,
    half_hours: i16,
}

impl Day {
    fn ends_at(self) -> OffsetDateTime {
        self.starts_at + HALF_HOUR * i32::from(self.half_hours)
    }
}

#[derive(Clone, Serialize)]
pub struct FreeTimes {
    /// The body of the message as it was written.
    title: String,
    /// The first one first.
    days: Vec<Day>,
    #[serde(with = "time::serde::rfc3339")]
    ends_at: OffsetDateTime,
    /// How many people answered, and those who did so first.
    answered: usize,
    people: Vec<Person>,
    /// Whether the person who gets this is one of them. See `FreeTimes::seen_by`.
    mine: bool,
    /// Null until someone plans an event from it.
    event: Option<Planned>,
    answers_deleted: bool,
    /// Everyone who answered.
    #[serde(skip)]
    user_ids: Arc<[Uuid]>,
}

#[derive(Clone, Serialize)]
struct Person {
    user_id: Uuid,
    name: String,
}

/// Everyone in the text channel gets this, also those who can't see the event itself.
#[derive(Clone, Serialize)]
struct Planned {
    id: Uuid,
    #[serde(with = "time::serde::rfc3339")]
    starts_at: OffsetDateTime,
}

impl FreeTimes {
    /// Sets `mine` for one person, without the database. See `reactions::seen_by`.
    pub fn seen_by(&mut self, viewer: Uuid) {
        self.mine = self.user_ids.contains(&viewer);
    }

    /// Everything that whoever asked wrote.
    pub fn written(&self) -> String {
        self.title.clone()
    }

    /// What an app without this feature shows, because it only knows the text of a message.
    fn as_text(&self) -> String {
        let moment = |at: OffsetDateTime| {
            let (day, month, year) = (at.day(), at.month(), at.year());
            format!("{day} {month} {year}, {:02}:{:02} UTC", at.hour(), at.minute())
        };
        let from = self.days.first().map_or(self.ends_at, |day| day.starts_at);
        format!(
            "When are you free? {}\n\nFrom {} to {}. Update Null9 to answer.",
            self.title,
            moment(from),
            moment(self.ends_at),
        )
    }
}

/// The question as an app sends it. What it is for is the body of the message.
#[derive(Deserialize)]
pub struct Create {
    days: Vec<Day>,
}

/// A question that keeps to the rules.
pub struct New {
    pub title: String,
    days: Vec<Day>,
}

impl Create {
    pub fn check(self, title: &str, now: OffsetDateTime) -> Result<New> {
        let title = text::name("What it is for", title, TITLE_CHARS)?;
        if !DAYS.contains(&self.days.len()) {
            return invalid("Choose 1 to 14 days.");
        }
        let mut days = self.days;
        for day in &mut days {
            let Some(at) = day.starts_at.checked_to_offset(UtcOffset::UTC) else {
                return invalid(NOT_TO_COME);
            };
            day.starts_at = at;
            if at.unix_timestamp() % QUARTER != 0 || at.nanosecond() != 0 {
                return invalid("The hours start at a quarter of an hour.");
            }
            if !HALF_HOURS.contains(&day.half_hours) {
                return invalid("A day has 1 to 50 half hours.");
            }
            // The start first, because the end of the year 9999 can't be told.
            if at > now + FURTHEST || day.ends_at() <= now {
                return invalid(NOT_TO_COME);
            }
        }
        days.sort_by_key(|day| day.starts_at);
        if days.windows(2).any(|two| two[1].starts_at < two[0].ends_at()) {
            return invalid("Two of the days are at the same time.");
        }
        Ok(New { title, days })
    }
}

impl New {
    /// Adds the question to a new message.
    pub async fn add(&self, db: &mut PgConnection, message_id: Uuid) -> Result<()> {
        sqlx::query(
            "INSERT INTO free_times (message_id, starts_at, half_hours, ends_at)
             VALUES ($1, $2, $3, $4)",
        )
        .bind(message_id)
        .bind(self.days.iter().map(|day| day.starts_at).collect::<Vec<_>>())
        .bind(self.days.iter().map(|day| day.half_hours).collect::<Vec<_>>())
        .bind(self.days.last().map(|day| day.ends_at()))
        .execute(db)
        .await?;
        Ok(())
    }
}

/// The question with all answers, for one person.
#[derive(Serialize)]
pub struct Everyone {
    #[serde(flatten)]
    question: FreeTimes,
    answers: Vec<Answer>,
    /// Which answer of this person's it is. Null without one.
    version: Option<Uuid>,
}

#[derive(Serialize)]
struct Answer {
    #[serde(flatten)]
    person: Person,
    /// One text for each day, with a digit for each half hour. See `free_time_answers.marks`.
    days: Vec<String>,
}

pub async fn show(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
) -> Result<Json<Everyone>> {
    let mut db = app.db.acquire().await?;
    everyone(&mut db, message_id, caller.user_id).await
}

async fn everyone(
    db: &mut PgConnection,
    message_id: Uuid,
    user_id: Uuid,
) -> Result<Json<Everyone>> {
    let message = messages::find_visible(db, message_id, user_id).await?.0;
    let question = message.free_times.ok_or(Error::NotFound)?;
    let mut found = answers(db, message_id).await?;
    if question.answers_deleted {
        // The clean-up is only about to come.
        found.clear();
    }
    let version = found.iter().find(|row| row.user_id == user_id).map(|row| row.version);
    let answers = found.into_iter().map(|row| Answer {
        days: split(&row.marks, &question.days),
        person: Person { user_id: row.user_id, name: row.name },
    });
    Ok(Json(Everyone { answers: answers.collect(), version, question }))
}

#[derive(sqlx::FromRow)]
struct Row {
    user_id: Uuid,
    name: String,
    marks: String,
    version: Uuid,
}

/// Whoever answered first comes first.
async fn answers(db: &mut PgConnection, message_id: Uuid) -> Result<Vec<Row>> {
    let found = sqlx::query_as(
        "SELECT a.user_id, u.display_name AS name, a.marks, a.version
         FROM free_time_answers a JOIN users u ON u.id = a.user_id
         WHERE a.message_id = $1 ORDER BY a.answered_at, a.user_id",
    )
    .bind(message_id)
    .fetch_all(db)
    .await?;
    Ok(found)
}

fn split(marks: &str, days: &[Day]) -> Vec<String> {
    let mut left = marks.chars();
    days.iter()
        .map(|day| left.by_ref().take(usize::from(day.half_hours.unsigned_abs())).collect())
        .collect()
}

/// Everything that one person marks.
#[derive(Deserialize)]
pub struct Marks {
    days: Vec<String>,
    /// The `version` that the app started from. Null for a first answer.
    instead_of: Option<Uuid>,
}

impl Marks {
    /// All days in one text, which is empty for an answer that is taken back.
    fn check(&self, days: &[Day]) -> Result<String> {
        if self.days.is_empty() {
            return Ok(String::new());
        }
        let fits = self.days.len() == days.len()
            && self.days.iter().zip(days).all(|(marks, day)| {
                marks.len() == usize::from(day.half_hours.unsigned_abs())
                    && marks.bytes().all(|mark| (b'0'..=b'2').contains(&mark))
            });
        if fits { Ok(self.days.concat()) } else { invalid("The answer doesn't fit the question.") }
    }
}

/// Replaces the caller's whole answer. No days take it back.
pub async fn answer(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
    Json(body): Json<Marks>,
) -> Result<Json<Everyone>> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    messages::lock_message(&mut tx, message_id, caller.user_id).await?;
    // Read again now that nothing can change.
    let (message, access) = messages::find_visible(&mut tx, message_id, caller.user_id).await?;
    let question = message.free_times.as_ref().ok_or(Error::NotFound)?;
    let marks = body.check(&question.days)?;
    if !marks.is_empty() {
        if access.timed_out_until.is_some() {
            return Err(Error::Forbidden("You can't answer during a timeout."));
        }
        access.require_not_read_only(message.channel_id)?;
        if question.ends_at <= OffsetDateTime::now_utc() {
            return Err(Error::Conflict("The last day is over."));
        }
    }
    let old: Option<(String, Uuid)> = sqlx::query_as(
        "SELECT marks, version FROM free_time_answers WHERE message_id = $1 AND user_id = $2",
    )
    .bind(message_id)
    .bind(caller.user_id)
    .fetch_optional(&mut *tx)
    .await?;
    let (old_marks, version) = old.unzip();
    // The same again is fine: the app may not have heard back.
    if old_marks.unwrap_or_default() != marks {
        if version != body.instead_of {
            return Err(ANSWER_CHANGED);
        }
        save(&mut tx, &access, message_id, &marks).await?;
        tell(&mut tx, &access, &message).await?;
    }
    let now = everyone(&mut tx, message_id, caller.user_id).await?;
    tx.commit().await?;
    Ok(now)
}

async fn save(db: &mut PgConnection, access: &Access, message_id: Uuid, marks: &str) -> Result<()> {
    if marks.is_empty() {
        sqlx::query("DELETE FROM free_time_answers WHERE message_id = $1 AND user_id = $2")
            .bind(message_id)
            .bind(access.user_id)
            .execute(db)
            .await?;
        return Ok(());
    }
    sqlx::query(
        "INSERT INTO free_time_answers (message_id, server_id, user_id, marks, version)
         VALUES ($1, $2, $3, $4, $5)
         ON CONFLICT (message_id, user_id)
             DO UPDATE SET marks = excluded.marks, version = excluded.version",
    )
    .bind(message_id)
    .bind(access.server_id)
    .bind(access.user_id)
    .bind(marks)
    .bind(Uuid::new_v4())
    .execute(db)
    .await?;
    Ok(())
}

async fn tell(db: &mut PgConnection, access: &Access, message: &Message) -> Result<()> {
    let event = Event::MessageUpdated { channel: message.channel_id, message: message.id };
    events::emit(db, access.server_id, event).await?;
    Ok(())
}

/// Ties a new event to the question it comes from, and puts down everyone who marked all of its
/// time as free. Not those who can't see its voice channel, or are in a timeout. The server
/// has to be locked.
pub async fn plan(
    db: &mut PgConnection,
    access: &Access,
    message_id: Uuid,
    event_id: Uuid,
    voice_channel: Uuid,
    (from, to): (OffsetDateTime, Option<OffsetDateTime>),
) -> Result<()> {
    let (message, there) = messages::find_visible(db, message_id, access.user_id).await?;
    let Some(question) =
        message.free_times.as_ref().filter(|_| there.server_id == access.server_id)
    else {
        return invalid("That message doesn't ask when people are free here.");
    };
    if question.event.is_some() {
        return Err(Error::Conflict("An event was already planned from this message."));
    }
    let free = if question.answers_deleted { vec![] } else { answers(db, message_id).await? };
    let free: Vec<Uuid> = free
        .into_iter()
        .filter(|row| is_free(&row.marks, &question.days, from, to))
        .map(|row| row.user_id)
        .collect();
    let all = Access::find_all(db, access.server_id, &free).await?;
    let coming: Vec<Uuid> = all
        .values()
        .filter(|person| person.can_view(voice_channel) && person.timed_out_until.is_none())
        .map(|person| person.user_id)
        .collect();
    sqlx::query(
        "INSERT INTO event_people (event_id, server_id, user_id)
         SELECT $1, $2, user_id FROM unnest($3::uuid[]) user_id",
    )
    .bind(event_id)
    .bind(access.server_id)
    .bind(coming)
    .execute(&mut *db)
    .await?;
    sqlx::query("UPDATE free_times SET event_id = $2 WHERE message_id = $1")
        .bind(message_id)
        .bind(event_id)
        .execute(&mut *db)
        .await?;
    tell(db, access, &message).await
}

/// Whether someone marked every half hour of this time as free. Without an end, only the one in
/// which it starts counts.
fn is_free(marks: &str, days: &[Day], from: OffsetDateTime, to: Option<OffsetDateTime>) -> bool {
    let half_hours = days.iter().flat_map(|day| {
        (0..i32::from(day.half_hours)).map(|number| day.starts_at + HALF_HOUR * number)
    });
    // Everything before this is free.
    let mut until = from;
    for (starts_at, mark) in half_hours.zip(marks.bytes()) {
        if (starts_at..starts_at + HALF_HOUR).contains(&until) {
            if mark != b'2' {
                return false;
            }
            until = starts_at + HALF_HOUR;
            if to.is_none_or(|to| until >= to) {
                return true;
            }
        }
    }
    false
}

/// Tells the channel of the question that its event has another time, or was called off.
pub async fn event_changed(db: &mut PgConnection, server_id: Uuid, event_id: Uuid) -> Result<()> {
    let found: Option<(Uuid, Uuid)> = sqlx::query_as(
        "SELECT m.channel_id, m.id FROM free_times f JOIN messages m ON m.id = f.message_id
         WHERE f.event_id = $1",
    )
    .bind(event_id)
    .fetch_optional(&mut *db)
    .await?;
    if let Some((channel, message)) = found {
        events::emit(db, server_id, Event::MessageUpdated { channel, message }).await?;
    }
    Ok(())
}

/// Fails for a message that asks this, because people answered what it says.
pub fn refuse_edit(message: &Message) -> Result<()> {
    if message.free_times.is_some() { Err(NOT_CHANGED) } else { Ok(()) }
}

/// Takes the question away from a message, with every answer.
pub async fn remove(db: &mut PgConnection, message_id: Uuid) -> Result<()> {
    sqlx::query("DELETE FROM free_times WHERE message_id = $1")
        .bind(message_id)
        .execute(db)
        .await?;
    Ok(())
}

/// What it takes to bring a question back after `remove`, without the answers: those say when
/// people are free. None for a message without a question.
pub async fn put_away(db: &mut PgConnection, message_id: Uuid) -> Result<Option<JsonValue>> {
    let question = sqlx::query_scalar("SELECT to_jsonb(f) FROM free_times f WHERE message_id = $1");
    Ok(question.bind(message_id).fetch_optional(db).await?)
}

/// Takes what `put_away` returned. The event may be gone since.
pub async fn bring_back(
    db: &mut PgConnection,
    message_id: Uuid,
    question: JsonValue,
) -> Result<()> {
    sqlx::query(
        "INSERT INTO free_times (message_id, starts_at, half_hours, ends_at, event_id)
         SELECT $1, f.starts_at, f.half_hours, f.ends_at,
             (SELECT id FROM planned_events WHERE id = f.event_id)
         FROM jsonb_populate_record(NULL::free_times, $2) f",
    )
    .bind(message_id)
    .bind(question)
    .execute(db)
    .await?;
    Ok(())
}

#[derive(sqlx::FromRow)]
struct Stored {
    message_id: Uuid,
    starts_at: Vec<OffsetDateTime>,
    half_hours: Vec<i16>,
    ends_at: OffsetDateTime,
    event_id: Option<Uuid>,
    event_starts_at: Option<OffsetDateTime>,
    user_ids: Vec<Uuid>,
    names: Vec<String>,
}

/// Adds the questions to the messages that have one, as `viewer` sees them. See
/// `reactions::fill` for None.
pub async fn fill(
    db: &mut PgConnection,
    messages: &mut [Message],
    viewer: Option<Uuid>,
) -> Result<()> {
    let ids: Vec<Uuid> = messages.iter().filter(|m| m.has_free_times).map(|m| m.id).collect();
    if ids.is_empty() {
        return Ok(());
    }
    let rows: Vec<Stored> = sqlx::query_as(
        "SELECT f.message_id, f.starts_at, f.half_hours, f.ends_at, e.id AS event_id,
             e.starts_at AS event_starts_at, a.user_ids, a.names
         FROM free_times f
         LEFT JOIN planned_events e ON e.id = f.event_id AND e.called_off_at IS NULL
         CROSS JOIN LATERAL (
             SELECT coalesce(array_agg(u.id ORDER BY a.answered_at, u.id), '{}') AS user_ids,
                 coalesce((array_agg(u.display_name ORDER BY a.answered_at, u.id))[1:$2], '{}')
                     AS names
             FROM free_time_answers a JOIN users u ON u.id = a.user_id
             WHERE a.message_id = f.message_id) a
         WHERE f.message_id = ANY($1)",
    )
    .bind(ids)
    .bind(PEOPLE_SHOWN as i32)
    .fetch_all(db)
    .await?;
    let now = OffsetDateTime::now_utc();
    let mut found: HashMap<Uuid, FreeTimes> =
        rows.into_iter().map(|row| (row.message_id, row.shown(now))).collect();
    for message in messages {
        let Some(mut question) = found.remove(&message.id) else { continue };
        question.title = std::mem::take(&mut message.body);
        message.body = question.as_text();
        if let Some(viewer) = viewer {
            question.seen_by(viewer);
        }
        message.free_times = Some(question);
    }
    Ok(())
}

impl Stored {
    /// Still without the title.
    fn shown(mut self, now: OffsetDateTime) -> FreeTimes {
        let answers_deleted = self.ends_at + KEPT <= now;
        if answers_deleted {
            // The clean-up is only about to come.
            self.user_ids.clear();
        }
        let days = self.starts_at.into_iter().zip(self.half_hours);
        // As many as there are names.
        let people = self.user_ids.iter().copied().zip(self.names);
        FreeTimes {
            title: String::new(),
            days: days.map(|(starts_at, half_hours)| Day { starts_at, half_hours }).collect(),
            ends_at: self.ends_at,
            answered: self.user_ids.len(),
            people: people.map(|(user_id, name)| Person { user_id, name }).collect(),
            mine: false,
            event: self
                .event_id
                .zip(self.event_starts_at)
                .map(|(id, starts_at)| Planned { id, starts_at }),
            answers_deleted,
            user_ids: self.user_ids.into(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn someone_is_free_only_for_all_of_the_time() {
        let start = OffsetDateTime::UNIX_EPOCH;
        let at = |half_hours: i32| start + HALF_HOUR * half_hours;
        // The second day follows at once, as for people who are free around midnight.
        let days = [(0, 2), (2, 2), (8, 2)];
        let days = days.map(|(from, half_hours)| Day { starts_at: at(from), half_hours });
        let free = |from, to: Option<i32>| is_free("022210", &days, at(from), to.map(at));
        assert!(free(1, Some(4)) && free(2, Some(3)) && free(1, None));
        assert!(!free(0, Some(2)), "not at first");
        assert!(!free(1, Some(5)), "nobody was asked about what comes after");
        assert!(!free(5, Some(6)) && !free(5, None) && !free(-1, Some(2)));
        assert!(!free(8, Some(9)) && !free(8, None), "only if need be");
        // Any part of a half hour takes all of it.
        let minute = Duration::MINUTE;
        assert!(is_free("022210", &days, at(1) + minute, Some(at(4) - minute)));
        assert!(!is_free("022210", &days, at(1) - minute, Some(at(4))));
        assert!(!is_free("022210", &days, at(1), Some(at(4) + minute)));
    }
}
