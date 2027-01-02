//! What people tell whoever runs this server about faults in Null9: what they did, what happened,
//! and if they choose so, pictures and the log of their app. They read all of it before it goes.
//! Nothing of it may get into the server's own log. Reports about people are in `reports.rs`.

use std::{
    collections::HashSet,
    sync::{Mutex, MutexGuard},
    time::Duration,
};

use axum::{
    extract::Request,
    http::StatusCode,
    response::{IntoResponse, Response},
};
use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, types::Json as Stored};
use time::OffsetDateTime;
use tokio::sync::{Semaphore, SemaphorePermit, watch};
use uuid::Uuid;

use crate::{
    App, accounts,
    auth::Caller,
    deletion,
    error::{Error, Result, invalid},
    extract::{Json, Path, Query, Upload},
    files,
    keys::Bytes,
    png, text,
};

type State = axum::extract::State<App>;

const WORDS_CHARS: usize = 4_000;
const WORDS_LINES: usize = 100;
const LOG_BYTES: usize = 1_500_000;
const PICTURES: usize = 3;
const RESULTS: usize = 20;
/// Of everything in one together.
const BYTES: usize = 10_000_000;
/// Of the request, where pictures take up a third more and a log may too.
const REQUEST_BYTES: usize = 16_000_000;
/// For 10 MB over a slow line.
const SLOWEST: Duration = Duration::from_secs(300);
/// Each is in memory while it arrives.
const AT_ONCE: usize = 8;

/// In the last 24 hours.
const A_DAY: i64 = 10;
const PERSON_BYTES: i64 = 50_000_000;
const ALL_BYTES: i64 = 500_000_000;
const PAGE: i64 = 50;

const TOO_MANY: Error =
    Error::Conflict("You can send 10 reports a day. Save this one as a file, or send it tomorrow.");

/// What the rest of the server needs to know about this.
#[derive(Default)]
pub struct Problems {
    arriving: Arriving,
    /// Says only that something changed. Each live connection of a host then looks.
    pub changed: watch::Sender<()>,
}

impl Problems {
    /// Call after committing something that may have added, opened or removed one.
    pub fn have_changed(&self) {
        self.changed.send_replace(());
    }
}

/// The people who are sending one at this moment, each only one at a time.
struct Arriving {
    people: Mutex<HashSet<Uuid>>,
    places: Semaphore,
}

impl Default for Arriving {
    fn default() -> Self {
        Self { people: Mutex::default(), places: Semaphore::new(AT_ONCE) }
    }
}

impl Arriving {
    fn people(&self) -> MutexGuard<'_, HashSet<Uuid>> {
        self.people.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn start(&self, user_id: Uuid) -> Result<Place<'_>> {
        const BUSY: Error = Error::Unavailable("Others are sending a report. Try again.");
        let permit = self.places.try_acquire().map_err(|_| BUSY)?;
        if !self.people().insert(user_id) {
            return Err(Error::Conflict("You are already sending a report."));
        }
        Ok(Place { arriving: self, user_id, _permit: permit })
    }
}

/// Is free again when this is dropped, also when the app disconnects halfway.
struct Place<'a> {
    arriving: &'a Arriving,
    user_id: Uuid,
    _permit: SemaphorePermit<'a>,
}

impl Drop for Place<'_> {
    fn drop(&mut self) {
        self.arriving.people().remove(&self.user_id);
    }
}

/// Refuses anything that it doesn't know, so that an app can't send more than it showed.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Sent {
    nonce: Uuid,
    /// Whether the host may see who sent it.
    from_me: bool,
    did: String,
    happened: String,
    version: String,
    system: String,
    log: Option<String>,
    pictures: Vec<Bytes>,
    results: Vec<Tried>,
}

/// How trying something new went.
#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Tried {
    name: String,
    result: Outcome,
    words: String,
}

#[derive(Clone, Copy, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
enum Outcome {
    Works,
    Fails,
    NotTried,
}

impl Sent {
    /// Returns how large it is.
    fn check(&mut self) -> Result<i64> {
        self.did = text::lines("What you did", &self.did, WORDS_CHARS, WORDS_LINES)?;
        self.happened = text::lines("What happened", &self.happened, WORDS_CHARS, WORDS_LINES)?;
        self.version = text::line("The version", &self.version, 50)?;
        self.system = text::line("The system", &self.system, 100)?;
        text::at_most("The number of results", self.results.len(), RESULTS)?;
        for tried in &mut self.results {
            tried.name = text::name("The name of a test", &tried.name, 100)?;
            tried.words = text::lines("What you wrote about a test", &tried.words, 1_000, 20)?;
        }
        if self.did.is_empty() && self.happened.is_empty() && self.results.is_empty() {
            return invalid("Say what you did, or what happened.");
        }
        // As it is, or the person would not have seen what arrives.
        let log = self.log.as_deref().unwrap_or_default();
        if log.contains('\0') {
            return invalid("The log contains characters that are not allowed.");
        }
        text::at_most("The size of the log in bytes", log.len(), LOG_BYTES)?;
        text::at_most("The number of pictures", self.pictures.len(), PICTURES)?;
        if !self.pictures.iter().all(|picture| png::is_plain(&picture.0)) {
            return invalid("One of the pictures is not one that this server accepts.");
        }
        let words = [&self.did, &self.happened, &self.version, &self.system];
        let tried = self.results.iter().flat_map(|tried| [&tried.name, &tried.words]);
        let size = words.into_iter().chain(tried).map(String::len).sum::<usize>()
            + log.len()
            + self.pictures.iter().map(|picture| picture.0.len()).sum::<usize>();
        text::at_most("The size of a report in bytes", size, BYTES)?;
        Ok(size as i64)
    }
}

#[derive(Serialize)]
pub struct Received {
    id: Uuid,
}

pub async fn send(
    app: State,
    caller: Caller,
    request: Request,
) -> Result<(StatusCode, Json<Received>)> {
    let upload = Upload::new(request, "report", REQUEST_BYTES)?;
    let _place = app.problems.arriving.start(caller.user_id)?;
    // Before the upload, which can take a while.
    if !is_on(&app).await? {
        return Err(Error::Forbidden("Whoever runs this server takes no reports."));
    }
    let body = upload.read_within(SLOWEST).await?;
    let mut sent: Sent =
        serde_json::from_slice(&body).map_err(|error| Error::Invalid(error.to_string()))?;
    drop(body);
    let size = sent.check()?;

    let mut tx = app.db.begin().await?;
    deletion::hold_off(&mut tx, caller.user_id).await?;
    // One at a time, or two could both be the last that fits.
    sqlx::query("SELECT pg_advisory_xact_lock(hashtext('null9 problems'))")
        .execute(&mut *tx)
        .await?;
    let before: Option<Uuid> =
        sqlx::query_scalar("SELECT id FROM problems WHERE sender_id = $1 AND nonce = $2")
            .bind(caller.user_id)
            .bind(sent.nonce)
            .fetch_optional(&mut *tx)
            .await?;
    if let Some(id) = before {
        return Ok((StatusCode::OK, Json(Received { id })));
    }
    require_room(&mut tx, caller.user_id, size).await?;
    let id = Uuid::now_v7();
    sqlx::query(
        "INSERT INTO problems
             (id, sender_id, is_named, nonce, did, happened, version, system, log, size, results)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)",
    )
    .bind(id)
    .bind(caller.user_id)
    .bind(sent.from_me)
    .bind(sent.nonce)
    .bind(sent.did)
    .bind(sent.happened)
    .bind(sent.version)
    .bind(sent.system)
    .bind(sent.log)
    .bind(size)
    .bind(Stored(sent.results))
    .execute(&mut *tx)
    .await?;
    for (position, picture) in (0_i32..).zip(&sent.pictures) {
        let query =
            "INSERT INTO problem_pictures (problem_id, position, image) VALUES ($1, $2, $3)";
        sqlx::query(query).bind(id).bind(position).bind(&picture.0[..]).execute(&mut *tx).await?;
    }
    // The table forgets those that were taken back, and this one forgets at a restart.
    app.limits.problem(caller.user_id).map_err(|_| TOO_MANY)?;
    tx.commit().await?;
    app.problems.have_changed();
    Ok((StatusCode::CREATED, Json(Received { id })))
}

async fn require_room(db: &mut PgConnection, user_id: Uuid, size: i64) -> Result<()> {
    let (today, own, all): (i64, i64, i64) = sqlx::query_as(
        "SELECT count(*) FILTER (WHERE sender_id = $1 AND created_at > now() - interval '1 day'),
             coalesce(sum(size) FILTER (WHERE sender_id = $1), 0)::bigint,
             coalesce(sum(size), 0)::bigint
         FROM problems",
    )
    .bind(user_id)
    .fetch_one(db)
    .await?;
    if today >= A_DAY {
        return Err(TOO_MANY);
    }
    if own + size > PERSON_BYTES {
        return Err(Error::Conflict(
            "Your reports take up all the space that one person has. Take an older one back.",
        ));
    }
    if all + size > ALL_BYTES {
        return Err(Error::Conflict(
            "This server has no space left for reports. Save this one as a file.",
        ));
    }
    Ok(())
}

#[derive(Serialize, Deserialize)]
struct Sender {
    id: Uuid,
    username: String,
    display_name: String,
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Shown {
    id: Uuid,
    #[serde(with = "time::serde::rfc3339")]
    created_at: OffsetDateTime,
    /// Empty if they didn't want to say.
    sender: Option<Stored<Sender>>,
    did: String,
    happened: String,
    version: String,
    system: String,
    log_bytes: Option<i32>,
    /// The size of each picture, in their order.
    picture_bytes: Vec<i32>,
    results: Stored<Vec<Tried>>,
    /// Whether no host has opened it yet. Only hosts are told.
    #[serde(skip_serializing_if = "Option::is_none")]
    is_new: Option<bool>,
}

#[derive(Serialize)]
pub struct WithLog {
    #[serde(flatten)]
    shown: Shown,
    log: Option<String>,
}

#[derive(Serialize)]
pub struct List {
    /// Whether this server takes new ones.
    is_on: bool,
    /// How many are new. Only hosts are told.
    #[serde(skip_serializing_if = "Option::is_none")]
    new: Option<i64>,
    problems: Vec<Shown>,
}

#[derive(Deserialize)]
pub struct Wanted {
    before: Option<Uuid>,
    /// Only those that no host has opened yet.
    #[serde(default)]
    new: bool,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Settings {
    is_on: bool,
}

/// What the host gets, the newest first.
pub async fn list(app: State, caller: Caller, Query(wanted): Query<Wanted>) -> Result<Json<List>> {
    accounts::require_admin(&app.db, caller.user_id).await?;
    let problems = load(&app, Which::All(wanted)).await?;
    let new = Some(news(&app).await?.new);
    Ok(Json(List { is_on: is_on(&app).await?, new, problems }))
}

/// Those that the caller sent, the newest 50.
pub async fn list_own(app: State, caller: Caller) -> Result<Json<List>> {
    let problems = load(&app, Which::SentBy(caller.user_id)).await?;
    Ok(Json(List { is_on: is_on(&app).await?, new: None, problems }))
}

pub async fn show(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<WithLog>> {
    let reader = require_readable(&app, caller, id).await?;
    let shown = load(&app, Which::One(id, reader)).await?.pop().ok_or(Error::NotFound)?;
    let log = sqlx::query_scalar("SELECT log FROM problems WHERE id = $1")
        .bind(id)
        .fetch_one(&app.db)
        .await?;
    Ok(Json(WithLog { shown, log }))
}

pub async fn picture(
    app: State,
    caller: Caller,
    Path((id, position)): Path<(Uuid, i32)>,
) -> Result<Response> {
    require_readable(&app, caller, id).await?;
    let query = "SELECT image FROM problem_pictures WHERE problem_id = $1 AND position = $2";
    let image: Vec<u8> =
        sqlx::query_scalar(query).bind(id).bind(position).fetch_one(&app.db).await?;
    let mut response = image.into_response();
    files::only_save(response.headers_mut());
    Ok(response)
}

/// It then counts as opened for everyone who can host.
pub async fn mark_opened(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    accounts::require_admin(&app.db, caller.user_id).await?;
    let query = "UPDATE problems SET opened = true WHERE id = $1";
    if sqlx::query(query).bind(id).execute(&app.db).await?.rows_affected() == 0 {
        return Err(Error::NotFound);
    }
    app.problems.have_changed();
    Ok(StatusCode::NO_CONTENT)
}

/// For whoever sent it, to take it back, and for the host.
pub async fn remove(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    require_readable(&app, caller, id).await?;
    sqlx::query("DELETE FROM problems WHERE id = $1").bind(id).execute(&app.db).await?;
    app.problems.have_changed();
    Ok(StatusCode::NO_CONTENT)
}

pub async fn change_settings(
    app: State,
    caller: Caller,
    Json(settings): Json<Settings>,
) -> Result<StatusCode> {
    accounts::require_admin(&app.db, caller.user_id).await?;
    sqlx::query("UPDATE problem_settings SET is_on = $1")
        .bind(settings.is_on)
        .execute(&app.db)
        .await?;
    Ok(StatusCode::NO_CONTENT)
}

async fn is_on(app: &App) -> Result<bool> {
    Ok(sqlx::query_scalar("SELECT is_on FROM problem_settings").fetch_one(&app.db).await?)
}

#[derive(Clone, Copy, PartialEq)]
enum Reader {
    Host,
    Sender,
}

/// Only whoever sent it and the accounts that can host may know that there is one.
async fn require_readable(app: &App, caller: Caller, id: Uuid) -> Result<Reader> {
    let (is_host, is_sender): (bool, bool) = sqlx::query_as(
        "SELECT (SELECT is_admin FROM users WHERE id = $2), sender_id = $2
         FROM problems WHERE id = $1",
    )
    .bind(id)
    .bind(caller.user_id)
    .fetch_one(&app.db)
    .await?;
    match (is_host, is_sender) {
        (true, _) => Ok(Reader::Host),
        (false, true) => Ok(Reader::Sender),
        (false, false) => Err(Error::NotFound),
    }
}

enum Which {
    All(Wanted),
    SentBy(Uuid),
    One(Uuid, Reader),
}

/// Whether the caller may read them has to be checked already.
async fn load(app: &App, which: Which) -> Result<Vec<Shown>> {
    let (mut id, mut sender_id, mut before, mut only_new) = (None, None, None, false);
    let reader = match which {
        Which::All(wanted) => {
            (before, only_new) = (wanted.before, wanted.new);
            Reader::Host
        }
        Which::SentBy(user_id) => {
            sender_id = Some(user_id);
            Reader::Sender
        }
        Which::One(one, reader) => {
            id = Some(one);
            reader
        }
    };
    let problems = sqlx::query_as(
        "SELECT p.id, p.created_at, p.did, p.happened, p.version, p.system, p.results,
             octet_length(p.log) AS log_bytes,
             ARRAY(SELECT octet_length(image) FROM problem_pictures
                 WHERE problem_id = p.id ORDER BY position) AS picture_bytes,
             CASE WHEN p.is_named THEN jsonb_build_object(
                 'id', u.id, 'username', u.username, 'display_name', u.display_name) END AS sender,
             CASE WHEN $6 THEN NOT p.opened END AS is_new
         FROM problems p JOIN users u ON u.id = p.sender_id
         WHERE ($1::uuid IS NULL OR p.id = $1) AND ($2::uuid IS NULL OR p.sender_id = $2)
             AND ($3::uuid IS NULL OR p.id < $3) AND NOT ($4 AND p.opened)
         ORDER BY p.id DESC LIMIT $5",
    )
    .bind(id)
    .bind(sender_id)
    .bind(before)
    .bind(only_new)
    .bind(PAGE)
    .bind(reader == Reader::Host)
    .fetch_all(&app.db)
    .await?;
    Ok(problems)
}

/// How many are new, and the last of them. None of their words, because a notification shows it.
#[derive(Clone, Default, PartialEq, Serialize)]
pub struct News {
    new: i64,
    latest: Option<Latest>,
}

#[derive(Clone, PartialEq, Serialize, sqlx::FromRow)]
struct Latest {
    id: Uuid,
    /// Their display name, if they said who they are.
    sender: Option<String>,
}

/// Nothing for people who don't run this machine.
pub async fn news_for(app: &App, user_id: Uuid) -> Result<News> {
    if accounts::is_admin(&app.db, user_id).await? { news(app).await } else { Ok(News::default()) }
}

async fn news(app: &App) -> Result<News> {
    let new = sqlx::query_scalar("SELECT count(*) FROM problems WHERE NOT opened")
        .fetch_one(&app.db)
        .await?;
    let latest = sqlx::query_as(
        "SELECT p.id, CASE WHEN p.is_named THEN u.display_name END AS sender
         FROM problems p JOIN users u ON u.id = p.sender_id
         WHERE NOT p.opened ORDER BY p.id DESC LIMIT 1",
    )
    .fetch_optional(&app.db)
    .await?;
    Ok(News { new, latest })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_few_people_send_at_once_and_each_only_one() {
        let arriving = Arriving::default();
        let ann = Uuid::new_v4();
        let first = arriving.start(ann).unwrap();
        assert!(matches!(arriving.start(ann), Err(Error::Conflict(_))));
        let others: Vec<_> =
            (1..AT_ONCE).map(|_| arriving.start(Uuid::new_v4()).unwrap()).collect();
        assert!(matches!(arriving.start(Uuid::new_v4()), Err(Error::Unavailable(_))));
        drop(first);
        assert!(arriving.start(ann).is_ok());
        drop(others);
        assert!(arriving.people().is_empty());
        assert_eq!(arriving.places.available_permits(), AT_ONCE);
    }
}
