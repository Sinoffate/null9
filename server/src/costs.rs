//! Costs that some people of a channel share: who paid, who owes whom, and what was paid back.
//! It only adds up, and never touches money.
//!
//! Only the people on a list may know of it. So whoever isn't gets the same answer as for a
//! list that doesn't exist, and nothing here makes an event of the server or an entry in its
//! log. Amounts are in no log, error or notification either.

use std::{collections::HashSet, time::Duration};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::{FromRow, PgConnection, PgPool, types::Json as FromJson};
use time::{Date, OffsetDateTime};
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    channels::Kind,
    error::{Error, Result, invalid},
    events::{self, Personal},
    extract::{Json, Path, Query},
    messages::page_size,
    permissions::Permissions,
    tasks, text,
};
use sums::Transfer;

mod sums;

type State = axum::extract::State<App>;

const NAME_CHARS: usize = 60;
const WHAT_CHARS: usize = 100;
const OBJECTION_CHARS: usize = 200;
/// With those who were asked. `sums::transfers` takes twice as long for each one more.
const PEOPLE: usize = 15;
/// How many lists one person can be on in a server. Never counted for someone else, who would
/// learn that there are others.
const LISTS_PER_PERSON: i64 = 50;
/// Entries and payments of one list, together.
const ROWS_PER_LIST: i64 = 2_000;
/// In the smallest unit, so 10 million of most currencies.
const HIGHEST: i64 = 1_000_000_000;
/// How far from today the day of a cost can be.
const FURTHEST_DAYS: i64 = 366;
/// The most asks to notify a phone about.
const MOST_NOTICES: usize = 20;

const NOT_YOURS: Error = Error::Forbidden("Only whoever wrote this down or paid can do that.");
const CHANGED: Error = Error::Conflict("Someone just changed this cost. Look at it again first.");
const FULL: Error = Error::Conflict("This list is full. Start a new one.");

/// What everyone who was asked can see of a list.
#[derive(Serialize, FromRow)]
pub struct List {
    id: Uuid,
    server_id: Uuid,
    channel_id: Uuid,
    /// Empty if the account of whoever wrote it is deleted.
    name: String,
    currency: String,
    /// Whoever asked the caller, who has not answered yet.
    asked_by: Option<Uuid>,
    asked_by_name: Option<String>,
    /// Who said yes, the first one first.
    people: FromJson<Vec<Named>>,
}

#[derive(Serialize, Deserialize)]
struct Named {
    user_id: Uuid,
    name: String,
}

#[derive(Serialize)]
pub struct Lists {
    lists: Vec<List>,
}

/// A list as the people on it see it.
#[derive(Serialize)]
pub struct Whole {
    id: Uuid,
    server_id: Uuid,
    channel_id: Uuid,
    name: String,
    currency: String,
    /// Can take others off and delete the list: whoever joined first of those who are left.
    run_by: Uuid,
    /// Whoever joined first is first, and those who were only asked are last.
    people: Vec<Person>,
    transfers: Vec<Transfer>,
    /// Payments that nobody confirmed yet.
    waiting: Vec<Payment>,
}

#[derive(Serialize, FromRow)]
struct Person {
    user_id: Uuid,
    name: String,
    joined: bool,
    /// What they get from the others, or owe them if it is below 0. Adds up to 0.
    balance: i64,
    /// The same with people who left, in one sum.
    from_people_who_left: i64,
}

#[derive(Serialize, FromRow)]
pub struct Entry {
    id: Uuid,
    version: i32,
    /// Empty if the account of whoever wrote it is deleted.
    what: String,
    amount: i64,
    paid_by: Uuid,
    /// Null if they are not on the list any more.
    written_by: Option<Uuid>,
    /// Such as 2026-12-31.
    day: String,
    /// The day of the next one, if it comes every month.
    repeats_on: Option<String>,
    was_changed: bool,
    shares: FromJson<Vec<Share>>,
    /// It doesn't count while there is one.
    objections: FromJson<Vec<Objection>>,
}

#[derive(Serialize, Deserialize)]
struct Share {
    user_id: Uuid,
    amount: i64,
}

#[derive(Serialize, Deserialize)]
struct Objection {
    user_id: Uuid,
    words: String,
}

#[derive(Serialize)]
pub struct Entries {
    /// Those of the newest day come first.
    entries: Vec<Entry>,
    has_more: bool,
}

#[derive(Serialize, FromRow)]
pub struct Payment {
    id: Uuid,
    from: Uuid,
    to: Uuid,
    amount: i64,
    day: String,
    /// It counts only then.
    received: bool,
}

#[derive(Serialize)]
pub struct Payments {
    /// The newest first.
    payments: Vec<Payment>,
    has_more: bool,
}

#[derive(Deserialize)]
pub struct Page {
    before: Option<Uuid>,
    limit: Option<i64>,
}

#[derive(Deserialize)]
pub struct Create {
    name: String,
    currency: String,
    /// Whom to ask at once.
    #[serde(default)]
    people: Vec<Uuid>,
}

#[derive(Deserialize)]
pub struct Rename {
    name: String,
}

/// An entry as someone writes it down.
#[derive(Deserialize)]
pub struct Written {
    what: String,
    amount: i64,
    paid_by: Uuid,
    shared_by: Vec<Part>,
    day: String,
    #[serde(default)]
    monthly: bool,
    /// Only for a new one.
    nonce: Option<Uuid>,
}

#[derive(Deserialize)]
struct Part {
    user_id: Uuid,
    /// For everyone, or for nobody: then the parts are equal.
    amount: Option<i64>,
}

#[derive(Deserialize)]
pub struct Update {
    /// The one that the person was looking at.
    version: i32,
    #[serde(flatten)]
    entry: Written,
}

#[derive(Deserialize)]
pub struct Object {
    #[serde(default)]
    words: String,
}

#[derive(Deserialize)]
pub struct Pay {
    from: Uuid,
    to: Uuid,
    amount: i64,
    nonce: Option<Uuid>,
}

/// An entry that keeps to the rules that need no database.
struct Checked {
    what: String,
    amount: i64,
    paid_by: Uuid,
    people: Vec<Uuid>,
    parts: Vec<i64>,
    day: Date,
    monthly: bool,
}

impl Written {
    fn check(self) -> Result<Checked> {
        let what = text::name("What it was", &self.what, WHAT_CHARS)?;
        check_amount(self.amount)?;
        let people: Vec<Uuid> = self.shared_by.iter().map(|part| part.user_id).collect();
        if people.is_empty() {
            return invalid("Choose who shares it.");
        }
        let different: HashSet<_> = people.iter().collect();
        if different.len() != people.len() || people.len() > PEOPLE {
            return invalid("Someone is in there twice, or there are too many people.");
        }
        let typed: Vec<i64> = self.shared_by.iter().filter_map(|part| part.amount).collect();
        let parts = if typed.is_empty() {
            sums::split(self.amount, &people, self.paid_by)
        } else {
            // Each one first, so that the sum can't run over.
            let fits = typed.len() == people.len()
                && typed.iter().all(|part| (1..=self.amount).contains(part))
                && typed.iter().sum::<i64>() == self.amount;
            if !fits {
                return invalid("The parts have to add up to the whole.");
            }
            typed
        };
        let day = tasks::day(&self.day)?;
        let (amount, paid_by, monthly) = (self.amount, self.paid_by, self.monthly);
        Ok(Checked { what, amount, paid_by, people, parts, day, monthly })
    }
}

fn check_amount(amount: i64) -> Result<()> {
    if (1..=HIGHEST).contains(&amount) {
        Ok(())
    } else {
        invalid("That amount is too small or too large.")
    }
}

fn check_day(day: Date, today: Date) -> Result<()> {
    if (day - today).whole_days().abs() > FURTHEST_DAYS {
        return invalid("The day has to be within a year.");
    }
    Ok(())
}

fn today() -> Date {
    OffsetDateTime::now_utc().date()
}

/// Selects `Entry` from `cost_entries e`. The argument completes the query.
macro_rules! select_entries {
    ($rest:literal) => {
        concat!(
            "SELECT e.id, e.version, e.what, e.amount, e.paid_by,
                 (SELECT w.user_id FROM cost_people w WHERE w.list_id = e.list_id
                      AND w.user_id = e.written_by AND w.joined_at IS NOT NULL) AS written_by,
                 to_char(e.day, 'YYYY-MM-DD') AS day,
                 to_char(e.repeats_on, 'YYYY-MM-DD') AS repeats_on, e.was_changed,
                 (SELECT coalesce(jsonb_agg(jsonb_build_object('user_id', s.user_id, 'amount',
                          s.amount) ORDER BY p.joined_at, p.user_id), '[]')
                  FROM cost_shares s JOIN cost_people p USING (list_id, user_id)
                  WHERE s.entry_id = e.id) AS shares,
                 (SELECT coalesce(jsonb_agg(jsonb_build_object('user_id', o.user_id, 'words',
                          o.words) ORDER BY p.joined_at, p.user_id), '[]')
                  FROM cost_objections o JOIN cost_people p USING (list_id, user_id)
                  WHERE o.entry_id = e.id) AS objections
             FROM cost_entries e ",
            $rest
        )
    };
}

/// The same for `Payment`.
macro_rules! select_payments {
    ($rest:literal) => {
        concat!(
            r#"SELECT id, from_id AS "from", to_id AS "to", amount,
                 to_char(day, 'YYYY-MM-DD') AS day, is_received AS received
             FROM cost_payments "#,
            $rest
        )
    };
}
/// A list, for someone who is on it.
struct On {
    list_id: Uuid,
    server_id: Uuid,
    channel_id: Uuid,
    me: Uuid,
    access: Access,
}

#[derive(FromRow)]
struct Place {
    server_id: Uuid,
    channel_id: Uuid,
    joined: bool,
}

impl On {
    /// Fails in the same way if there is no such list, if the person isn't on it, if they have
    /// not said yes, and if they can't see its channel any more.
    async fn find(db: &mut PgConnection, list_id: Uuid, me: Uuid) -> Result<Self> {
        let (on, joined) = Self::find_asked(db, list_id, me).await?;
        if joined { Ok(on) } else { Err(Error::NotFound) }
    }

    /// The same, also for someone who was only asked. Says whether they said yes.
    async fn find_asked(db: &mut PgConnection, list_id: Uuid, me: Uuid) -> Result<(Self, bool)> {
        let place = place_of(db, list_id, me).await?;
        let Place { server_id, channel_id, joined } = place;
        let access = access::for_channel(db, channel_id, me).await?;
        Ok((Self { list_id, server_id, channel_id, me, access }, joined))
    }

    /// Like `find`, but nothing in the server can change until the transaction ends.
    async fn lock(db: &mut PgConnection, list_id: Uuid, me: Uuid) -> Result<Self> {
        let server_id = Self::find(db, list_id, me).await?.server_id;
        events::lock_server(db, server_id).await?;
        Self::find(db, list_id, me).await
    }

    fn require_writing(&self) -> Result<()> {
        self.access.require_in(self.channel_id, Permissions::SEND_MESSAGES)
    }

    /// Everyone who said yes, whoever did so first first.
    async fn joined(&self, db: &mut PgConnection) -> Result<Vec<Uuid>> {
        joined(db, self.list_id).await
    }

    async fn require_running(&self, db: &mut PgConnection) -> Result<()> {
        if self.joined(db).await?.first() == Some(&self.me) {
            Ok(())
        } else {
            Err(Error::Forbidden("Only whoever started the list can do that."))
        }
    }
}

async fn place_of(db: &mut PgConnection, list_id: Uuid, user_id: Uuid) -> Result<Place> {
    let place = sqlx::query_as(
        "SELECT l.server_id, l.channel_id, p.joined_at IS NOT NULL AS joined
         FROM cost_lists l JOIN cost_people p ON p.list_id = l.id
         WHERE l.id = $1 AND p.user_id = $2",
    )
    .bind(list_id)
    .bind(user_id)
    .fetch_one(db)
    .await?;
    Ok(place)
}

async fn joined(db: &mut PgConnection, list_id: Uuid) -> Result<Vec<Uuid>> {
    let people = sqlx::query_scalar(
        "SELECT user_id FROM cost_people WHERE list_id = $1 AND joined_at IS NOT NULL
         ORDER BY joined_at, user_id",
    );
    Ok(people.bind(list_id).fetch_all(db).await?)
}

/// The lists of a channel that the caller is on or was asked to join. Says nothing of others.
pub async fn list(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> Result<Json<Lists>> {
    let mut db = app.db.acquire().await?;
    access::for_channel(&mut db, channel_id, caller.user_id).await?;
    let lists = sqlx::query_as(
        "SELECT l.id, l.server_id, l.channel_id, l.name, l.currency, me.asked_by,
             asker.display_name AS asked_by_name,
             (SELECT coalesce(jsonb_agg(jsonb_build_object('user_id', u.id, 'name',
                      u.display_name) ORDER BY p.joined_at, u.id), '[]')
              FROM cost_people p JOIN users u ON u.id = p.user_id
              WHERE p.list_id = l.id AND p.joined_at IS NOT NULL) AS people
         FROM cost_people me JOIN cost_lists l ON l.id = me.list_id
         LEFT JOIN users asker ON asker.id = me.asked_by
         WHERE l.channel_id = $1 AND me.user_id = $2 AND NOT EXISTS (
             SELECT FROM whisper_blocks b
             WHERE (b.user_id, b.blocked_id) = (me.user_id, me.asked_by))
         ORDER BY l.id",
    )
    .bind(channel_id)
    .bind(caller.user_id)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(Lists { lists }))
}

pub async fn create(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Create>,
) -> Result<(StatusCode, Json<Whole>)> {
    app.limits.cost(caller.user_id)?;
    let name = text::name("The name", &body.name, NAME_CHARS)?;
    if body.currency.len() != 3 || !body.currency.bytes().all(|b| b.is_ascii_uppercase()) {
        return invalid("A currency has three letters, such as EUR.");
    }
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::SEND_MESSAGES)?;
    let kind: Kind = sqlx::query_scalar("SELECT kind FROM channels WHERE id = $1")
        .bind(channel_id)
        .fetch_one(&mut *tx)
        .await?;
    if kind != Kind::Text {
        return Err(Error::Conflict("Only text channels have lists of costs."));
    }
    require_room_for_list(&mut tx, access.server_id, caller.user_id).await?;
    let list_id = Uuid::now_v7();
    sqlx::query(
        "INSERT INTO cost_lists (id, server_id, channel_id, name, name_by, currency)
         VALUES ($1, $2, $3, $4, $5, $6)",
    )
    .bind(list_id)
    .bind(access.server_id)
    .bind(channel_id)
    .bind(name)
    .bind(caller.user_id)
    .bind(body.currency)
    .execute(&mut *tx)
    .await?;
    sqlx::query(
        "INSERT INTO cost_people (list_id, server_id, user_id, joined_at)
         VALUES ($1, $2, $3, now())",
    )
    .bind(list_id)
    .bind(access.server_id)
    .bind(caller.user_id)
    .execute(&mut *tx)
    .await?;
    let on = On { list_id, server_id: access.server_id, channel_id, me: caller.user_id, access };
    for person in body.people {
        add_ask(&mut tx, &on, person).await?;
    }
    tell(&mut tx, &on, &[caller.user_id]).await?;
    let list = whole(&mut tx, &on).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(list)))
}

/// The list with who owes whom, for the people on it.
pub async fn show(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Whole>> {
    let mut db = app.db.acquire().await?;
    let on = On::find(&mut db, id, caller.user_id).await?;
    Ok(Json(whole(&mut db, &on).await?))
}

pub async fn rename(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Rename>,
) -> Result<Json<Whole>> {
    app.limits.cost(caller.user_id)?;
    let name = text::name("The name", &body.name, NAME_CHARS)?;
    let mut tx = app.db.begin().await?;
    let on = On::lock(&mut tx, id, caller.user_id).await?;
    on.require_writing()?;
    sqlx::query("UPDATE cost_lists SET name = $2, name_by = $3 WHERE id = $1 AND name <> $2")
        .bind(id)
        .bind(name)
        .bind(caller.user_id)
        .execute(&mut *tx)
        .await?;
    finish(tx, &on).await
}

/// Deletes the list for everyone.
pub async fn delete(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let on = On::lock(&mut tx, id, caller.user_id).await?;
    on.require_running(&mut tx).await?;
    let before = who_knows(&mut tx, id).await?;
    remove_list(&mut tx, id).await?;
    tell(&mut tx, &on, &before).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Asks someone to join. Repeating it changes nothing.
pub async fn ask(
    app: State,
    caller: Caller,
    Path((id, person)): Path<(Uuid, Uuid)>,
) -> Result<Json<Whole>> {
    app.limits.cost(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let on = On::lock(&mut tx, id, caller.user_id).await?;
    on.require_writing()?;
    add_ask(&mut tx, &on, person).await?;
    finish(tx, &on).await
}

/// The caller's own yes. Nobody else can say it.
pub async fn join(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Whole>> {
    app.limits.cost(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let server_id = On::find_asked(&mut tx, id, caller.user_id).await?.0.server_id;
    events::lock_server(&mut tx, server_id).await?;
    let (on, joined) = On::find_asked(&mut tx, id, caller.user_id).await?;
    if joined {
        return Ok(Json(whole(&mut tx, &on).await?));
    }
    require_room_for_list(&mut tx, server_id, caller.user_id).await?;
    sqlx::query(
        "UPDATE cost_people SET joined_at = clock_timestamp(), asked_by = NULL, asked_at = NULL
         WHERE list_id = $1 AND user_id = $2",
    )
    .bind(id)
    .bind(caller.user_id)
    .execute(&mut *tx)
    .await?;
    finish(tx, &on).await
}

/// Takes someone off the list, or an ask back. For the caller, it is how they leave or say no.
pub async fn take_off(
    app: State,
    caller: Caller,
    Path((id, person)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    if person == caller.user_id {
        // Also for someone who can't see the channel any more: their name is still on it.
        let Place { server_id, channel_id, .. } = place_of(&mut tx, id, person).await?;
        events::lock_server(&mut tx, server_id).await?;
        place_of(&mut tx, id, person).await?;
        forget(&mut tx, (server_id, channel_id, id), person).await?;
    } else {
        let on = On::lock(&mut tx, id, caller.user_id).await?;
        let asked_by: Option<Uuid> = sqlx::query_scalar(
            "SELECT asked_by FROM cost_people WHERE list_id = $1 AND user_id = $2",
        )
        .bind(id)
        .bind(person)
        .fetch_one(&mut *tx)
        .await?;
        if asked_by != Some(caller.user_id) {
            on.require_running(&mut tx).await?;
        }
        forget(&mut tx, (on.server_id, on.channel_id, id), person).await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Lets go of what people who left still owe the caller.
pub async fn let_go(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Whole>> {
    app.limits.cost(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let on = On::lock(&mut tx, id, caller.user_id).await?;
    let changed = sqlx::query(
        "UPDATE cost_people SET carried = 0
         WHERE list_id = $1 AND user_id = $2 AND carried >= 0",
    )
    .bind(id)
    .bind(caller.user_id)
    .execute(&mut *tx)
    .await?;
    if changed.rows_affected() == 0 {
        return Err(Error::Conflict("You owe this, so you can't let it go."));
    }
    finish(tx, &on).await
}

pub async fn entries(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Query(page): Query<Page>,
) -> Result<Json<Entries>> {
    let mut db = app.db.acquire().await?;
    On::find(&mut db, id, caller.user_id).await?;
    // Without the one that the app has last, nobody can say what comes after it.
    let before: Option<(Date, Uuid)> = match page.before {
        Some(before) => {
            let found =
                sqlx::query_as("SELECT day, id FROM cost_entries WHERE id = $1 AND list_id = $2");
            Some(found.bind(before).bind(id).fetch_one(&mut *db).await?)
        }
        None => None,
    };
    let limit = page_size(page.limit);
    let (day, before) = before.unzip();
    let mut entries: Vec<Entry> = sqlx::query_as(select_entries!(
        "WHERE e.list_id = $1 AND ($2::date IS NULL OR (e.day, e.id) < ($2, $3))
         ORDER BY e.day DESC, e.id DESC LIMIT $4"
    ))
    .bind(id)
    .bind(day)
    .bind(before)
    .bind(limit + 1)
    .fetch_all(&mut *db)
    .await?;
    let has_more = entries.len() as i64 > limit;
    entries.truncate(limit as usize);
    Ok(Json(Entries { entries, has_more }))
}

/// Writes a cost down. It counts at once, until someone in it says that it is not right.
pub async fn add(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Written>,
) -> Result<(StatusCode, Json<Entry>)> {
    app.limits.cost(caller.user_id)?;
    let nonce = body.nonce;
    let entry = body.check()?;
    let today = today();
    check_day(entry.day, today)?;
    let mut tx = app.db.begin().await?;
    let on = On::lock(&mut tx, id, caller.user_id).await?;
    on.require_writing()?;
    if let Some(nonce) = nonce {
        let sent: Option<Uuid> = sqlx::query_scalar(
            "SELECT id FROM cost_entries WHERE list_id = $1 AND nonce = $2 AND written_by = $3",
        )
        .bind(id)
        .bind(nonce)
        .bind(caller.user_id)
        .fetch_optional(&mut *tx)
        .await?;
        if let Some(sent) = sent {
            return Ok((StatusCode::CREATED, Json(entry_by_id(&mut tx, sent).await?)));
        }
    }
    require_joined(&on.joined(&mut tx).await?, &entry)?;
    require_room(&mut tx, id).await?;
    let entry_id = Uuid::now_v7();
    let repeats_on = entry.monthly.then(|| sums::next_after(entry.day, today));
    sqlx::query(
        "INSERT INTO cost_entries (id, list_id, what, written_by, amount, paid_by, day,
             repeats_on, repeat_day, nonce)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)",
    )
    .bind(entry_id)
    .bind(id)
    .bind(&entry.what)
    .bind(caller.user_id)
    .bind(entry.amount)
    .bind(entry.paid_by)
    .bind(entry.day)
    .bind(repeats_on)
    .bind(repeats_on.map(|_| i16::from(entry.day.day())))
    .bind(nonce)
    .execute(&mut *tx)
    .await
    .map_err(twice)?;
    save_shares(&mut tx, id, entry_id, &entry).await?;
    tell_all(&mut tx, &on).await?;
    let entry = entry_by_id(&mut tx, entry_id).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(entry)))
}

/// What a change has to know about an entry.
#[derive(FromRow)]
struct Stored {
    version: i32,
    written_by: Option<Uuid>,
    paid_by: Uuid,
    day: Date,
    repeats_on: Option<Date>,
    repeat_day: Option<i16>,
}

/// Replaces an entry. Everyone who said that it is not right has to look at it again, so it
/// counts from then on.
pub async fn update(
    app: State,
    caller: Caller,
    Path((id, entry_id)): Path<(Uuid, Uuid)>,
    Json(body): Json<Update>,
) -> Result<Json<Entry>> {
    app.limits.cost(caller.user_id)?;
    let version = body.version;
    let entry = body.entry.check()?;
    let mut tx = app.db.begin().await?;
    let on = On::lock(&mut tx, id, caller.user_id).await?;
    let old = stored(&mut tx, &on, entry_id).await?;
    on.require_writing()?;
    if old.version != version {
        return Err(CHANGED);
    }
    let today = today();
    if entry.day != old.day {
        check_day(entry.day, today)?;
    }
    require_joined(&on.joined(&mut tx).await?, &entry)?;
    let repeats = match (entry.monthly, old.repeats_on.zip(old.repeat_day)) {
        (false, _) => None,
        (true, Some(same)) if entry.day == old.day => Some(same),
        (true, _) => Some((sums::next_after(entry.day, today), i16::from(entry.day.day()))),
    };
    let (repeats_on, repeat_day) = repeats.unzip();
    sqlx::query(
        "UPDATE cost_entries SET version = version + 1, was_changed = true, what = $2,
             written_by = $3, amount = $4, paid_by = $5, day = $6, repeats_on = $7,
             repeat_day = $8
         WHERE id = $1",
    )
    .bind(entry_id)
    .bind(&entry.what)
    // Whose words these are now.
    .bind(caller.user_id)
    .bind(entry.amount)
    .bind(entry.paid_by)
    .bind(entry.day)
    .bind(repeats_on)
    .bind(repeat_day)
    .execute(&mut *tx)
    .await?;
    for query in [
        "DELETE FROM cost_shares WHERE entry_id = $1",
        "DELETE FROM cost_objections WHERE entry_id = $1",
    ] {
        sqlx::query(query).bind(entry_id).execute(&mut *tx).await?;
    }
    save_shares(&mut tx, id, entry_id, &entry).await?;
    tell_all(&mut tx, &on).await?;
    let entry = entry_by_id(&mut tx, entry_id).await?;
    tx.commit().await?;
    Ok(Json(entry))
}

pub async fn remove(
    app: State,
    caller: Caller,
    Path((id, entry_id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    app.limits.cost(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let on = On::lock(&mut tx, id, caller.user_id).await?;
    stored(&mut tx, &on, entry_id).await?;
    sqlx::query("DELETE FROM cost_entries WHERE id = $1").bind(entry_id).execute(&mut *tx).await?;
    tell_all(&mut tx, &on).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Says that an entry is not right. Only for those who paid it or have a part in it.
pub async fn object(
    app: State,
    caller: Caller,
    Path((id, entry_id)): Path<(Uuid, Uuid)>,
    Json(body): Json<Object>,
) -> Result<Json<Entry>> {
    app.limits.cost(caller.user_id)?;
    let words = text::line("The reason", &body.words, OBJECTION_CHARS)?;
    let mut tx = app.db.begin().await?;
    let on = On::lock(&mut tx, id, caller.user_id).await?;
    if !words.is_empty() {
        on.require_writing()?;
    }
    let is_in_it: bool = sqlx::query_scalar(
        "SELECT paid_by = $3 OR EXISTS (
             SELECT FROM cost_shares s WHERE s.entry_id = e.id AND s.user_id = $3)
         FROM cost_entries e WHERE id = $1 AND list_id = $2",
    )
    .bind(entry_id)
    .bind(id)
    .bind(caller.user_id)
    .fetch_one(&mut *tx)
    .await?;
    if !is_in_it {
        return Err(Error::Forbidden("You have no part in this cost."));
    }
    sqlx::query(
        "INSERT INTO cost_objections (entry_id, list_id, user_id, words) VALUES ($1, $2, $3, $4)
         ON CONFLICT (entry_id, user_id) DO UPDATE SET words = excluded.words",
    )
    .bind(entry_id)
    .bind(id)
    .bind(caller.user_id)
    .bind(words)
    .execute(&mut *tx)
    .await?;
    tell_all(&mut tx, &on).await?;
    let entry = entry_by_id(&mut tx, entry_id).await?;
    tx.commit().await?;
    Ok(Json(entry))
}

/// The caller takes back that an entry is not right.
pub async fn agree(
    app: State,
    caller: Caller,
    Path((id, entry_id)): Path<(Uuid, Uuid)>,
) -> Result<Json<Entry>> {
    app.limits.cost(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let on = On::lock(&mut tx, id, caller.user_id).await?;
    sqlx::query(
        "DELETE FROM cost_objections WHERE entry_id = $1 AND list_id = $2 AND user_id = $3",
    )
    .bind(entry_id)
    .bind(id)
    .bind(caller.user_id)
    .execute(&mut *tx)
    .await?;
    // Also fails for an entry of another list.
    let entry: Entry = sqlx::query_as(select_entries!("WHERE e.id = $1 AND e.list_id = $2"))
        .bind(entry_id)
        .bind(id)
        .fetch_one(&mut *tx)
        .await?;
    tell_all(&mut tx, &on).await?;
    tx.commit().await?;
    Ok(Json(entry))
}

pub async fn payments(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Query(page): Query<Page>,
) -> Result<Json<Payments>> {
    let mut db = app.db.acquire().await?;
    On::find(&mut db, id, caller.user_id).await?;
    let limit = page_size(page.limit);
    let mut payments: Vec<Payment> = sqlx::query_as(select_payments!(
        "WHERE list_id = $1 AND ($2::uuid IS NULL OR id < $2) ORDER BY id DESC LIMIT $3"
    ))
    .bind(id)
    .bind(page.before)
    .bind(limit + 1)
    .fetch_all(&mut *db)
    .await?;
    let has_more = payments.len() as i64 > limit;
    payments.truncate(limit as usize);
    Ok(Json(Payments { payments, has_more }))
}

/// Says that money was paid back. From whoever got it, it counts at once.
pub async fn pay(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Pay>,
) -> Result<(StatusCode, Json<Payment>)> {
    app.limits.cost(caller.user_id)?;
    let me = caller.user_id;
    check_amount(body.amount)?;
    if body.from == body.to || ![body.from, body.to].contains(&me) {
        return invalid("Only whoever paid or got the money can say so.");
    }
    let mut tx = app.db.begin().await?;
    let on = On::lock(&mut tx, id, me).await?;
    if let Some(nonce) = body.nonce {
        let sent: Option<Payment> = sqlx::query_as(select_payments!(
            "WHERE list_id = $1 AND nonce = $2 AND $3 IN (from_id, to_id)"
        ))
        .bind(id)
        .bind(nonce)
        .bind(me)
        .fetch_optional(&mut *tx)
        .await?;
        if let Some(sent) = sent {
            return Ok((StatusCode::CREATED, Json(sent)));
        }
    }
    let people = on.joined(&mut tx).await?;
    if !people.contains(&body.from) || !people.contains(&body.to) {
        return Err(Error::Conflict("They are not on this list."));
    }
    require_room(&mut tx, id).await?;
    let payment_id = Uuid::now_v7();
    sqlx::query(
        "INSERT INTO cost_payments (id, list_id, from_id, to_id, amount, day, is_received, nonce)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8)",
    )
    .bind(payment_id)
    .bind(id)
    .bind(body.from)
    .bind(body.to)
    .bind(body.amount)
    .bind(today())
    .bind(body.to == me)
    .bind(body.nonce)
    .execute(&mut *tx)
    .await
    .map_err(twice)?;
    tell_all(&mut tx, &on).await?;
    let payment = payment_by_id(&mut tx, id, payment_id).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(payment)))
}

/// Whoever got the money says so. Repeating it changes nothing.
pub async fn receive(
    app: State,
    caller: Caller,
    Path((id, payment_id)): Path<(Uuid, Uuid)>,
) -> Result<Json<Payment>> {
    app.limits.cost(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let on = On::lock(&mut tx, id, caller.user_id).await?;
    if payment_by_id(&mut tx, id, payment_id).await?.to != caller.user_id {
        return Err(Error::Forbidden("Only whoever got the money can say so."));
    }
    sqlx::query("UPDATE cost_payments SET is_received = true WHERE id = $1")
        .bind(payment_id)
        .execute(&mut *tx)
        .await?;
    tell_all(&mut tx, &on).await?;
    let payment = payment_by_id(&mut tx, id, payment_id).await?;
    tx.commit().await?;
    Ok(Json(payment))
}

/// Takes a payment back. Once it counts, only whoever got the money can.
pub async fn remove_payment(
    app: State,
    caller: Caller,
    Path((id, payment_id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    app.limits.cost(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let on = On::lock(&mut tx, id, caller.user_id).await?;
    let payment = payment_by_id(&mut tx, id, payment_id).await?;
    if payment.to != caller.user_id && (payment.from != caller.user_id || payment.received) {
        return Err(Error::Forbidden("Only whoever got the money can take this back."));
    }
    sqlx::query("DELETE FROM cost_payments WHERE id = $1")
        .bind(payment_id)
        .execute(&mut *tx)
        .await?;
    tell_all(&mut tx, &on).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

async fn entry_by_id(db: &mut PgConnection, id: Uuid) -> Result<Entry> {
    Ok(sqlx::query_as(select_entries!("WHERE e.id = $1")).bind(id).fetch_one(db).await?)
}

async fn payment_by_id(db: &mut PgConnection, list_id: Uuid, id: Uuid) -> Result<Payment> {
    let payment = sqlx::query_as(select_payments!("WHERE id = $1 AND list_id = $2"));
    Ok(payment.bind(id).bind(list_id).fetch_one(db).await?)
}

/// An entry that the person may change.
async fn stored(db: &mut PgConnection, on: &On, id: Uuid) -> Result<Stored> {
    let stored: Stored = sqlx::query_as(
        "SELECT version, written_by, paid_by, day, repeats_on, repeat_day
         FROM cost_entries WHERE id = $1 AND list_id = $2",
    )
    .bind(id)
    .bind(on.list_id)
    .fetch_one(db)
    .await?;
    if stored.paid_by != on.me && stored.written_by != Some(on.me) {
        return Err(NOT_YOURS);
    }
    Ok(stored)
}

/// The nonce is someone else's, which takes a broken app.
fn twice(error: sqlx::Error) -> Error {
    if crate::error::is_duplicate(&error) {
        Error::Conflict("This was sent before.")
    } else {
        error.into()
    }
}

/// Nobody has a part in a cost without their own yes to the list.
fn require_joined(joined: &[Uuid], entry: &Checked) -> Result<()> {
    if entry.people.iter().chain([&entry.paid_by]).all(|person| joined.contains(person)) {
        Ok(())
    } else {
        Err(Error::Conflict("Someone in it has not joined the list."))
    }
}

async fn save_shares(
    db: &mut PgConnection,
    list_id: Uuid,
    entry_id: Uuid,
    entry: &Checked,
) -> Result<()> {
    sqlx::query(
        "INSERT INTO cost_shares (entry_id, list_id, user_id, amount)
         SELECT $1, $2, * FROM unnest($3::uuid[], $4::bigint[])",
    )
    .bind(entry_id)
    .bind(list_id)
    .bind(&entry.people)
    .bind(&entry.parts)
    .execute(db)
    .await?;
    Ok(())
}

async fn require_room(db: &mut PgConnection, list_id: Uuid) -> Result<()> {
    if count_rows(db, list_id).await? >= ROWS_PER_LIST { Err(FULL) } else { Ok(()) }
}

async fn count_rows(db: &mut PgConnection, list_id: Uuid) -> Result<i64> {
    let count = sqlx::query_scalar(
        "SELECT (SELECT count(*) FROM cost_entries WHERE list_id = $1)
             + (SELECT count(*) FROM cost_payments WHERE list_id = $1)",
    );
    Ok(count.bind(list_id).fetch_one(db).await?)
}

/// Checks that the caller can be on one more list. The server has to be locked.
async fn require_room_for_list(db: &mut PgConnection, server_id: Uuid, me: Uuid) -> Result<()> {
    let count: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM cost_people
         WHERE server_id = $1 AND user_id = $2 AND joined_at IS NOT NULL",
    )
    .bind(server_id)
    .bind(me)
    .fetch_one(db)
    .await?;
    if count >= LISTS_PER_PERSON {
        return Err(Error::Conflict("You are on 50 lists here, which is the most."));
    }
    Ok(())
}

/// The server has to be locked.
async fn add_ask(db: &mut PgConnection, on: &On, person: Uuid) -> Result<()> {
    let people: Vec<Uuid> =
        sqlx::query_scalar("SELECT user_id FROM cost_people WHERE list_id = $1")
            .bind(on.list_id)
            .fetch_all(&mut *db)
            .await?;
    if people.contains(&person) {
        return Ok(());
    }
    if people.len() >= PEOPLE {
        return Err(Error::Conflict("A list has at most 15 people."));
    }
    let theirs = Access::find(db, on.server_id, person).await?;
    if !theirs.is_some_and(|theirs| theirs.can_view(on.channel_id)) {
        return Err(Error::Conflict("They can't see this channel."));
    }
    sqlx::query(
        "INSERT INTO cost_people (list_id, server_id, user_id, asked_by, asked_at)
         VALUES ($1, $2, $3, $4, now())",
    )
    .bind(on.list_id)
    .bind(on.server_id)
    .bind(person)
    .bind(on.me)
    .execute(&mut *db)
    .await?;
    // Whoever blocked the one who asks never hears of it, and the one who asks is not told.
    if who_knows(db, on.list_id).await?.contains(&person) {
        let (server_id, channel_id, list_id) = (on.server_id, on.channel_id, on.list_id);
        let news = Personal::CostListAsked { server_id, channel_id, list_id };
        events::tell_person(db, person, news).await?;
    }
    Ok(())
}

async fn whole(db: &mut PgConnection, on: &On) -> Result<Whole> {
    let (name, currency) = sqlx::query_as("SELECT name, currency FROM cost_lists WHERE id = $1")
        .bind(on.list_id)
        .fetch_one(&mut *db)
        .await?;
    let people: Vec<Person> = sqlx::query_as(
        "WITH counted AS (
             SELECT e.id, e.paid_by, e.amount FROM cost_entries e
             WHERE e.list_id = $1
                 AND NOT EXISTS (SELECT FROM cost_objections o WHERE o.entry_id = e.id)),
         moved AS (
             SELECT paid_by AS user_id, amount FROM counted
             UNION ALL
             SELECT s.user_id, -s.amount FROM cost_shares s JOIN counted c ON c.id = s.entry_id
             UNION ALL
             SELECT from_id, amount FROM cost_payments WHERE list_id = $1 AND is_received
             UNION ALL
             SELECT to_id, -amount FROM cost_payments WHERE list_id = $1 AND is_received)
         SELECT p.user_id, u.display_name AS name, p.joined_at IS NOT NULL AS joined,
             coalesce((SELECT sum(m.amount) FROM moved m WHERE m.user_id = p.user_id), 0)::bigint
                 AS balance,
             p.carried AS from_people_who_left
         FROM cost_people p JOIN users u ON u.id = p.user_id
         WHERE p.list_id = $1 ORDER BY p.joined_at NULLS LAST, p.asked_at, p.user_id",
    )
    .bind(on.list_id)
    .fetch_all(&mut *db)
    .await?;
    let waiting =
        sqlx::query_as(select_payments!("WHERE list_id = $1 AND NOT is_received ORDER BY id"))
            .bind(on.list_id)
            .fetch_all(db)
            .await?;
    let balances: Vec<_> = people.iter().map(|p| (p.user_id, p.balance)).collect();
    Ok(Whole {
        id: on.list_id,
        server_id: on.server_id,
        channel_id: on.channel_id,
        name,
        currency,
        run_by: people.first().map_or(on.me, |person| person.user_id),
        transfers: sums::transfers(&balances),
        people,
        waiting,
    })
}

/// Tells everyone, commits, and answers with the list.
async fn finish(mut tx: sqlx::PgTransaction<'_>, on: &On) -> Result<Json<Whole>> {
    tell_all(&mut tx, on).await?;
    let list = whole(&mut tx, on).await?;
    tx.commit().await?;
    Ok(Json(list))
}

/// Who knows of a list: everyone who said yes, and those who were asked, unless they blocked
/// whoever asked.
async fn who_knows(db: &mut PgConnection, list_id: Uuid) -> Result<Vec<Uuid>> {
    let people = sqlx::query_scalar(
        "SELECT user_id FROM cost_people p WHERE list_id = $1 AND NOT EXISTS (
             SELECT FROM whisper_blocks b WHERE (b.user_id, b.blocked_id) = (p.user_id, p.asked_by))",
    );
    Ok(people.bind(list_id).fetch_all(db).await?)
}

async fn tell_all(db: &mut PgConnection, on: &On) -> Result<()> {
    let joined = on.joined(db).await?;
    tell(db, on, &joined).await
}

async fn tell(db: &mut PgConnection, on: &On, people: &[Uuid]) -> Result<()> {
    tell_of(db, (on.server_id, on.channel_id, on.list_id), people).await
}

/// Has these people's apps load the list again, or find that it is gone. Says no more, and not
/// to those who can't see the channel.
async fn tell_of(
    db: &mut PgConnection,
    (server_id, channel_id, list_id): (Uuid, Uuid, Uuid),
    people: &[Uuid],
) -> Result<()> {
    let access = Access::find_all(db, server_id, people).await?;
    for person in people {
        if access.get(person).is_some_and(|access| access.can_view(channel_id)) {
            let news = Personal::CostsChanged { server_id, channel_id, list_id };
            events::tell_person(db, *person, news).await?;
        }
    }
    Ok(())
}

async fn remove_list(db: &mut PgConnection, list_id: Uuid) -> Result<()> {
    sqlx::query("DELETE FROM cost_lists WHERE id = $1").bind(list_id).execute(db).await?;
    Ok(())
}

/// Takes someone off a list, with everything that names them. What counted between them and each
/// of the others becomes one sum that the other carries, so nobody's sum changes. Nothing says
/// whom that is from, when or what for. The server has to be locked.
async fn forget(
    db: &mut PgConnection,
    (server_id, channel_id, list_id): (Uuid, Uuid, Uuid),
    person: Uuid,
) -> Result<()> {
    let before = who_knows(db, list_id).await?;
    for query in [
        "WITH counted AS (
             SELECT e.id, e.paid_by FROM cost_entries e
             WHERE e.list_id = $1
                 AND NOT EXISTS (SELECT FROM cost_objections o WHERE o.entry_id = e.id)),
         open AS (
             SELECT s.user_id, -s.amount AS amount FROM counted c
             JOIN cost_shares s ON s.entry_id = c.id WHERE c.paid_by = $2
             UNION ALL
             SELECT c.paid_by, s.amount FROM counted c
             JOIN cost_shares s ON s.entry_id = c.id WHERE s.user_id = $2
             UNION ALL
             SELECT from_id, amount FROM cost_payments
             WHERE list_id = $1 AND to_id = $2 AND is_received
             UNION ALL
             SELECT to_id, -amount FROM cost_payments
             WHERE list_id = $1 AND from_id = $2 AND is_received)
         UPDATE cost_people p SET carried = p.carried + o.amount
         FROM (SELECT user_id, sum(amount)::bigint AS amount FROM open GROUP BY user_id) o
         WHERE p.list_id = $1 AND p.user_id = o.user_id AND p.user_id <> $2",
        // Each entry keeps the parts of the others, if they have any.
        "DELETE FROM cost_entries e USING cost_shares s
         WHERE e.list_id = $1 AND s.entry_id = e.id AND s.user_id = $2 AND s.amount = e.amount",
        // Nobody agreed to pay more each month, so it doesn't come again.
        "UPDATE cost_entries e SET version = e.version + 1, amount = e.amount - s.amount,
             repeats_on = NULL, repeat_day = NULL
         FROM cost_shares s
         WHERE e.list_id = $1 AND s.entry_id = e.id AND s.user_id = $2 AND e.paid_by <> $2",
        // With what they paid, their parts, objections and payments, and whom they asked.
        "DELETE FROM cost_people WHERE list_id = $1 AND user_id = $2",
        // Nobody is left who could see it.
        "DELETE FROM cost_lists WHERE id = $1 AND NOT EXISTS (
             SELECT FROM cost_people WHERE list_id = $1 AND joined_at IS NOT NULL AND user_id <> $2)",
    ] {
        sqlx::query(query).bind(list_id).bind(person).execute(&mut *db).await?;
    }
    // Everyone but those who are still only asked, for whom nothing changed.
    let asked: Vec<Uuid> = sqlx::query_scalar(
        "SELECT user_id FROM cost_people WHERE list_id = $1 AND joined_at IS NULL",
    )
    .bind(list_id)
    .fetch_all(&mut *db)
    .await?;
    let people: Vec<Uuid> = before.into_iter().filter(|person| !asked.contains(person)).collect();
    tell_of(db, (server_id, channel_id, list_id), &people).await
}

/// Takes someone who leaves a server off all lists there.
pub async fn forget_member(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<()> {
    let lists: Vec<(Uuid, Uuid, Uuid)> = sqlx::query_as(
        "SELECT l.server_id, l.channel_id, l.id FROM cost_people p
         JOIN cost_lists l ON l.id = p.list_id
         WHERE p.server_id = $1 AND p.user_id = $2 ORDER BY l.id",
    )
    .bind(server_id)
    .bind(user_id)
    .fetch_all(&mut *db)
    .await?;
    for list in lists {
        forget(db, list, user_id).await?;
    }
    Ok(())
}

/// Someone who was asked to join a list, for the notifications of their phone.
#[derive(PartialEq, Serialize, FromRow)]
pub struct Notice {
    pub list_id: Uuid,
    server_id: Uuid,
    server_name: String,
    channel_id: Uuid,
    channel_name: String,
    asked_by_name: String,
    /// Of the list.
    name: String,
}

/// The lists that someone was asked to join in the last day and has not answered, by the same
/// rules as `tasks::notices`. The newest is first.
pub async fn notices(db: &mut PgConnection, user_id: Uuid) -> Result<Vec<Notice>> {
    let mut notices: Vec<Notice> = sqlx::query_as(
        "SELECT l.id AS list_id, l.server_id, s.name AS server_name, l.channel_id,
             c.name AS channel_name, asker.display_name AS asked_by_name, l.name
         FROM cost_people p JOIN cost_lists l ON l.id = p.list_id
         JOIN servers s ON s.id = l.server_id JOIN channels c ON c.id = l.channel_id
         JOIN members m ON m.server_id = l.server_id AND m.user_id = p.user_id
         JOIN users u ON u.id = p.user_id AND NOT u.do_not_disturb
         JOIN users asker ON asker.id = p.asked_by
         LEFT JOIN channel_notify n ON n.user_id = p.user_id AND n.channel_id = l.channel_id
         WHERE p.user_id = $1 AND p.asked_at > now() - interval '1 day'
             AND coalesce(n.level, m.notify) <> 'nothing'
             AND NOT m.notify_muted AND n.muted IS NOT TRUE
             AND NOT EXISTS (SELECT FROM whisper_blocks b
                 WHERE (b.user_id, b.blocked_id) = (p.user_id, p.asked_by))
         ORDER BY p.asked_at DESC, l.id",
    )
    .bind(user_id)
    .fetch_all(&mut *db)
    .await?;
    let places: Vec<_> = notices.iter().map(|n| (n.server_id, n.channel_id)).collect();
    let mut visible = tasks::which_visible(db, user_id, &places).await?.into_iter();
    notices.retain(|_| visible.next() == Some(true));
    notices.truncate(MOST_NOTICES);
    Ok(notices)
}

/// Adds what comes every month, for ever.
pub async fn watch(app: App) {
    let mut hourly = tokio::time::interval(Duration::from_secs(3600));
    loop {
        hourly.tick().await;
        if let Err(error) = repeat_all(&app.db).await {
            tracing::warn!(?error, "could not add the costs of this month, trying again");
        }
    }
}

async fn repeat_all(db: &PgPool) -> Result<()> {
    let today = today();
    loop {
        // One that someone says is not right waits until that is settled.
        let due: Vec<(Uuid, Uuid)> = sqlx::query_as(
            "SELECT l.server_id, e.id FROM cost_entries e JOIN cost_lists l ON l.id = e.list_id
             WHERE e.repeats_on <= $1
                 AND NOT EXISTS (SELECT FROM cost_objections o WHERE o.entry_id = e.id)
             ORDER BY e.id LIMIT 500",
        )
        .bind(today)
        .fetch_all(db)
        .await?;
        if due.is_empty() {
            return Ok(());
        }
        for (server_id, entry_id) in due {
            let mut tx = db.begin().await?;
            match events::lock_server(&mut tx, server_id).await {
                // Deleted just now, with the list.
                Err(Error::NotFound) => continue,
                other => other?,
            }
            repeat(&mut tx, entry_id, today).await?;
            tx.commit().await?;
        }
    }
}

/// Adds the next one of an entry that comes every month. That one then goes on.
async fn repeat(db: &mut PgConnection, entry_id: Uuid, today: Date) -> Result<()> {
    let found: Option<(Uuid, Uuid, Uuid, Date, i16)> = sqlx::query_as(
        "UPDATE cost_entries e SET repeats_on = NULL, repeat_day = NULL
         FROM cost_lists l, cost_entries old
         WHERE e.id = $1 AND old.id = e.id AND l.id = e.list_id AND e.repeats_on <= $2
             AND NOT EXISTS (SELECT FROM cost_objections o WHERE o.entry_id = e.id)
         RETURNING l.server_id, l.channel_id, l.id, old.repeats_on, old.repeat_day",
    )
    .bind(entry_id)
    .bind(today)
    .fetch_optional(&mut *db)
    .await?;
    // Changed just now.
    let Some((server_id, channel_id, list_id, day, repeat_day)) = found else { return Ok(()) };
    // A full list ends it.
    if count_rows(db, list_id).await? < ROWS_PER_LIST {
        let new_id = Uuid::now_v7();
        let next = sums::a_month_later(day, u8::try_from(repeat_day).unwrap_or(31));
        sqlx::query(
            "INSERT INTO cost_entries (id, list_id, what, written_by, amount, paid_by, day,
                 repeats_on, repeat_day)
             SELECT $2, list_id, what, written_by, amount, paid_by, $3, $4, $5
             FROM cost_entries WHERE id = $1",
        )
        .bind(entry_id)
        .bind(new_id)
        .bind(day)
        .bind(next)
        .bind(repeat_day)
        .execute(&mut *db)
        .await?;
        sqlx::query(
            "INSERT INTO cost_shares (entry_id, list_id, user_id, amount)
             SELECT $2, list_id, user_id, amount FROM cost_shares WHERE entry_id = $1",
        )
        .bind(entry_id)
        .bind(new_id)
        .execute(&mut *db)
        .await?;
    }
    let people = joined(db, list_id).await?;
    tell_of(db, (server_id, channel_id, list_id), &people).await
}
