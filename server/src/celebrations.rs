//! Days of the year that people pick for themselves. On such a day, the server writes one
//! message about everyone who has one, in the channel that was chosen for it.
//!
//! A day has no year, and nothing here asks what it is: that is up to the person's own words.
//! docs/childrens-privacy.md says why. Nobody else sees or adds someone's days.

use std::{collections::BTreeSet, time::Duration};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, PgPool};
use time::{Date, Month, PrimitiveDateTime};
use tokio::time::MissedTickBehavior;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    channels::Kind,
    clock,
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path},
    log::Entry,
    messages,
    overrides::Place,
    permissions::Permissions,
    text,
};

type State = axum::extract::State<App>;

/// Of one person in one server.
const MOST_DAYS: usize = 5;
const WORDS_CHARS: usize = 60;
/// In one message.
const MOST_ENTRIES: usize = 100;
/// The hour of the day from which on people's days are celebrated.
const HOUR: u8 = 9;
const EVERY: Duration = Duration::from_secs(60);
/// What the message says to whatever reads only the table.
const BODY: &str = "Celebrating today.";

/// What a message says about a day.
#[derive(Clone, Serialize, Deserialize)]
pub struct Celebration {
    month: u8,
    day: u8,
    people: Vec<Celebrated>,
}

/// One day of someone, or their years as a member. The same person can be there several times.
#[derive(Clone, Serialize, Deserialize)]
struct Celebrated {
    user_id: Uuid,
    name: String,
    /// Null for years.
    words: Option<String>,
    years: Option<i32>,
}

impl Celebration {
    /// What an app shows that only knows the text of a message. It reads formatting and links in
    /// it, and shows the server as the author, so what people typed must not become either.
    pub fn as_text(&self, server_name: &str) -> String {
        let server_name = as_typed(server_name);
        let mut text = "Celebrating today:".to_owned();
        for Celebrated { name, words, years, .. } in &self.people {
            let name = as_typed(name);
            text += &match (words.as_deref().map(as_typed), years) {
                (Some(words), _) => format!(" {name}, \"{words}\"."),
                (None, Some(1)) => format!(" {name}, 1 year in {server_name}."),
                (None, years) => {
                    format!(" {name}, {} years in {server_name}.", years.unwrap_or_default())
                }
            };
        }
        // Nobody is mentioned.
        text.replace("<@", "< @")
    }
}

/// Puts a backslash before every sign that can start or end formatting, a link or an emoji.
fn as_typed(text: &str) -> String {
    let mut escaped = String::with_capacity(text.len());
    for c in text.chars() {
        if matches!(c, '\\' | '*' | '_' | '`' | '[' | ']' | ':') {
            escaped.push('\\');
        }
        escaped.push(c);
    }
    escaped
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Day {
    id: Uuid,
    month: i16,
    day: i16,
    words: String,
}

/// What someone has in a server, for nobody but themselves.
#[derive(Serialize)]
pub struct Own {
    /// Whether the server has a channel for it.
    is_on: bool,
    /// Null too if the person can't see it.
    channel_id: Option<Uuid>,
    /// In the order in which they were added.
    days: Vec<Day>,
    celebrates_years: bool,
}

/// Anything else is refused, above all a year.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Create {
    month: u8,
    day: u8,
    words: String,
}

#[derive(Deserialize)]
pub struct Set {
    on: bool,
}

pub async fn list(app: State, caller: Caller, Path(server_id): Path<Uuid>) -> Result<Json<Own>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    let channel_id = channel(&mut db, server_id).await?;
    let celebrates_years = sqlx::query_scalar(
        "SELECT celebrates_years FROM members WHERE server_id = $1 AND user_id = $2",
    )
    .bind(server_id)
    .bind(caller.user_id)
    .fetch_one(&mut *db)
    .await?;
    Ok(Json(Own {
        is_on: channel_id.is_some(),
        channel_id: channel_id.filter(|id| access.can_view(*id)),
        days: days(&mut db, &access).await?,
        celebrates_years,
    }))
}

async fn days(db: &mut PgConnection, access: &Access) -> Result<Vec<Day>> {
    let days = sqlx::query_as(
        "SELECT id, month, day, words FROM celebration_days
         WHERE server_id = $1 AND user_id = $2 ORDER BY id",
    )
    .bind(access.server_id)
    .bind(access.user_id)
    .fetch_all(db)
    .await?;
    Ok(days)
}

/// Adding the same day again answers with the first one, so that an app can safely retry.
pub async fn add(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Create>,
) -> Result<(StatusCode, Json<Day>)> {
    app.limits.message(caller.user_id)?;
    let words = text::name("The text", &body.words, WORDS_CHARS)?;
    // Any year with a 29 February.
    let exists = Month::try_from(body.month)
        .is_ok_and(|month| Date::from_calendar_date(2000, month, body.day).is_ok());
    if !exists {
        return invalid("There is no such day.");
    }
    let mut tx = app.db.begin().await?;
    let access = lock(&mut tx, server_id, caller).await?;
    if access.timed_out_until.is_some() {
        return Err(Error::Forbidden("You can't do that during a timeout."));
    }
    let (month, day) = (body.month.into(), body.day.into());
    let days = days(&mut tx, &access).await?;
    let count = days.len();
    let same = |d: &Day| (d.month, d.day, &d.words) == (month, day, &words);
    if let Some(day) = days.into_iter().find(same) {
        return Ok((StatusCode::OK, Json(day)));
    }
    if count >= MOST_DAYS {
        return Err(Error::Conflict("You have 5 days here, which is the most. Remove one first."));
    }
    let day = Day { id: Uuid::now_v7(), month, day, words };
    sqlx::query(
        "INSERT INTO celebration_days (id, server_id, user_id, month, day, words)
         VALUES ($1, $2, $3, $4, $5, $6)",
    )
    .bind(day.id)
    .bind(server_id)
    .bind(caller.user_id)
    .bind(day.month)
    .bind(day.day)
    .bind(&day.words)
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(day)))
}

/// Takes it out of earlier messages too.
pub async fn remove(
    app: State,
    caller: Caller,
    Path((server_id, day_id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    lock(&mut tx, server_id, caller).await?;
    take_out(&mut tx, server_id, caller.user_id, Which::Day(day_id)).await?;
    let removed = sqlx::query(
        "DELETE FROM celebration_days WHERE id = $1 AND server_id = $2 AND user_id = $3",
    )
    .bind(day_id)
    .bind(server_id)
    .bind(caller.user_id)
    .execute(&mut *tx)
    .await?;
    if removed.rows_affected() == 0 {
        return Err(Error::NotFound);
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Turning it off takes the years out of earlier messages too.
pub async fn set_years(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Set>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    lock(&mut tx, server_id, caller).await?;
    sqlx::query("UPDATE members SET celebrates_years = $3 WHERE server_id = $1 AND user_id = $2")
        .bind(server_id)
        .bind(caller.user_id)
        .bind(body.on)
        .execute(&mut *tx)
        .await?;
    if !body.on {
        take_out(&mut tx, server_id, caller.user_id, Which::Years).await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Takes the caller out of one message. Their days stay for the next year.
pub async fn leave_message(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let (_, access) = messages::lock_message(&mut tx, message_id, caller.user_id).await?;
    take_out(&mut tx, access.server_id, caller.user_id, Which::Message(message_id)).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Fails with `NotFound` for someone who is not a member.
async fn lock(db: &mut PgConnection, server_id: Uuid, caller: Caller) -> Result<Access> {
    // Before the lock as well, so that outsiders can't make members wait.
    Access::load(db, server_id, caller.user_id).await?;
    events::lock_server(db, server_id).await?;
    Access::load(db, server_id, caller.user_id).await
}

/// What to take out of the messages about a person.
pub enum Which {
    Everything,
    Day(Uuid),
    Years,
    Message(Uuid),
}

/// Takes someone out of messages, and deletes those that are then about nobody. Lock the server
/// first.
pub async fn take_out(
    db: &mut PgConnection,
    server_id: Uuid,
    user_id: Uuid,
    which: Which,
) -> Result<()> {
    let (day, message) = match which {
        Which::Day(id) => (Some(id), None),
        Which::Message(id) => (None, Some(id)),
        Which::Everything | Which::Years => (None, None),
    };
    let changed: Vec<Uuid> = sqlx::query_scalar(
        "DELETE FROM celebrated_people WHERE server_id = $1 AND user_id = $2
             AND ($3::uuid IS NULL OR day_id = $3) AND ($4::uuid IS NULL OR message_id = $4)
             AND (NOT $5 OR years IS NOT NULL)
         RETURNING message_id",
    )
    .bind(server_id)
    .bind(user_id)
    .bind(day)
    .bind(message)
    .bind(matches!(which, Which::Years))
    .fetch_all(&mut *db)
    .await?;
    let changed: BTreeSet<Uuid> = changed.into_iter().collect();
    for message in messages::by_ids(db, &Vec::from_iter(changed), None).await? {
        if message.celebration.as_ref().is_some_and(|left| left.people.is_empty()) {
            messages::erase(db, server_id, &message).await?;
        } else {
            let event = Event::MessageUpdated { channel: message.channel_id, message: message.id };
            events::emit(db, server_id, event).await?;
        }
    }
    Ok(())
}

/// Call when messages are deleted.
pub async fn erase(db: &mut PgConnection, messages: &[Uuid]) -> Result<()> {
    let query = "DELETE FROM celebrations WHERE message_id = ANY($1)";
    sqlx::query(query).bind(messages).execute(db).await?;
    Ok(())
}

async fn channel(db: &mut PgConnection, server_id: Uuid) -> Result<Option<Uuid>> {
    let query = "SELECT celebrations_channel_id FROM servers WHERE id = $1";
    Ok(sqlx::query_scalar(query).bind(server_id).fetch_one(db).await?)
}

/// Chooses the channel, or none. Lock the server first, and check that the person may manage it.
pub async fn set_channel(db: &mut PgConnection, access: &Access, new: Option<Uuid>) -> Result<()> {
    if let Some(id) = new {
        let kind: Option<Kind> =
            sqlx::query_scalar("SELECT kind FROM channels WHERE id = $1 AND server_id = $2")
                .bind(id)
                .bind(access.server_id)
                .fetch_optional(&mut *db)
                .await?;
        // One that is hidden from the person gives the same answer as one that is missing.
        if kind != Some(Kind::Text) || !access.can_view(id) {
            return invalid("There is no such text channel.");
        }
    }
    let old = channel(db, access.server_id).await?;
    if new == old {
        return Ok(());
    }
    sqlx::query("UPDATE servers SET celebrations_channel_id = $2 WHERE id = $1")
        .bind(access.server_id)
        .bind(new)
        .execute(&mut *db)
        .await?;
    // One for each channel, because a reader of the log may see only one of them.
    for (action, id) in [("celebrations_channel_unset", old), ("celebrations_channel_set", new)] {
        if let Some(id) = id {
            Entry::new(action).place(Place::Channel(id)).add(db, access).await?;
        }
    }
    Ok(())
}

/// Celebrates people's days, for ever.
pub async fn watch(app: App) {
    let mut zone = None;
    let mut ticks = tokio::time::interval(EVERY);
    ticks.set_missed_tick_behavior(MissedTickBehavior::Delay);
    loop {
        ticks.tick().await;
        let looked = async {
            let zone = match zone {
                Some(zone) => zone,
                None => *zone.insert(clock::zone(&app.db, &app.config.time_zone).await?),
            };
            look(&app.db, zone).await
        };
        if let Err(error) = looked.await {
            tracing::warn!(?error, "could not look for days to celebrate, trying again");
        }
    }
}

async fn look(db: &PgPool, zone: &str) -> Result<()> {
    let there: PrimitiveDateTime =
        sqlx::query_scalar("SELECT now() AT TIME ZONE $1").bind(zone).fetch_one(db).await?;
    if there.hour() >= HOUR { celebrate(db, zone, there.date()).await } else { Ok(()) }
}

/// Writes the messages for a day in every server that has not had it yet. `zone` says on which
/// day someone joined.
pub async fn celebrate(db: &PgPool, zone: &str, today: Date) -> Result<()> {
    let servers: Vec<Uuid> = sqlx::query_scalar(
        "SELECT id FROM servers WHERE celebrations_channel_id IS NOT NULL
             AND coalesce(celebrated_on < $1, true) ORDER BY id",
    )
    .bind(today)
    .fetch_all(db)
    .await?;
    for server_id in servers {
        match celebrate_in(db, server_id, zone, today).await {
            // It was deleted just now.
            Ok(()) | Err(Error::NotFound) => {}
            // The others still get theirs.
            Err(error) => tracing::warn!(?error, "could not celebrate in a server, trying again"),
        }
    }
    Ok(())
}

/// Everything is in one transaction, so that the day counts as done exactly if the message was
/// written.
async fn celebrate_in(db: &PgPool, server_id: Uuid, zone: &str, today: Date) -> Result<()> {
    let mut tx = db.begin().await?;
    events::lock_server(&mut tx, server_id).await?;
    let channel_id: Option<Uuid> = sqlx::query_scalar(
        "UPDATE servers SET celebrated_on = $2
         WHERE id = $1 AND celebrations_channel_id IS NOT NULL
             AND coalesce(celebrated_on < $2, true)
             -- Otherwise people's words would be left out, and the day would be over. It waits.
             AND NOT EXISTS (SELECT FROM lockdowns d
                 WHERE d.server_id = $1 AND d.read_only AND d.until > clock_timestamp())
             -- The same while nobody can write in the channel because something is over.
             AND NOT EXISTS (SELECT FROM incidents i
                 WHERE i.channel_id = celebrations_channel_id AND i.ended_at IS NOT NULL)
         RETURNING celebrations_channel_id",
    )
    .bind(server_id)
    .bind(today)
    .fetch_optional(&mut *tx)
    .await?;
    let Some(channel_id) = channel_id else { return Ok(()) };
    let mut due: Vec<(Uuid, Option<Uuid>, Option<i32>)> = sqlx::query_as(
        "SELECT due.user_id, due.day_id, due.years FROM (
             SELECT user_id, id AS day_id, NULL::integer AS years, NULL::timestamptz AS joined_at,
                 month * 100 + day AS on_day
             FROM celebration_days WHERE server_id = $1
             UNION ALL
             SELECT user_id, NULL, $3 - extract(year FROM joined_at AT TIME ZONE $4)::integer,
                 joined_at, to_char(joined_at AT TIME ZONE $4, 'MMDD')::integer
             FROM members WHERE server_id = $1 AND celebrates_years) due
         WHERE on_day = ANY($2) AND coalesce(years > 0, true)
         ORDER BY joined_at NULLS FIRST, day_id, user_id",
    )
    .bind(server_id)
    .bind(days_on(today))
    .bind(today.year())
    .bind(zone)
    .fetch_all(&mut *tx)
    .await?;
    let ids: Vec<Uuid> = due.iter().map(|(user_id, ..)| *user_id).collect();
    let access = Access::find_all(&mut tx, server_id, &ids).await?;
    let only_takes_forms: bool = sqlx::query_scalar("SELECT form_only FROM channels WHERE id = $1")
        .bind(channel_id)
        .fetch_one(&mut *tx)
        .await?;
    due.retain(|(user_id, day_id, _)| {
        access.get(user_id).is_some_and(|access| {
            // Years hold no words of theirs, so they don't take permission to write.
            let may_write = !only_takes_forms
                && access.channel(channel_id).contains(Permissions::SEND_MESSAGES);
            access.timed_out_until.is_none() && (day_id.is_none() || may_write)
        })
    });
    due.truncate(MOST_ENTRIES);
    if !due.is_empty() {
        let place = (server_id, channel_id);
        let (message, _) = messages::write_line(&mut tx, place, "celebration", None, BODY).await?;
        sqlx::query("INSERT INTO celebrations (message_id, month, day) VALUES ($1, $2, $3)")
            .bind(message)
            .bind(i16::from(u8::from(today.month())))
            .bind(i16::from(today.day()))
            .execute(&mut *tx)
            .await?;
        for (place, (user_id, day_id, years)) in (0..).zip(due) {
            sqlx::query(
                "INSERT INTO celebrated_people
                     (message_id, place, server_id, user_id, day_id, years)
                 VALUES ($1, $2, $3, $4, $5, $6)",
            )
            .bind(message)
            .bind::<i32>(place)
            .bind(server_id)
            .bind(user_id)
            .bind(day_id)
            .bind(years)
            .execute(&mut *tx)
            .await?;
        }
    }
    tx.commit().await?;
    Ok(())
}

/// The days that are celebrated on this one, each as the month times 100 plus the day. In years
/// without a 29 February, it is on the 28th.
fn days_on(date: Date) -> Vec<i32> {
    let day = i32::from(u8::from(date.month())) * 100 + i32::from(date.day());
    if day == 228 && !time::util::is_leap_year(date.year()) { vec![228, 229] } else { vec![day] }
}
