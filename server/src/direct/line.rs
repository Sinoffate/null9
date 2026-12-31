//! The line of a conversation: everything in it has a number, and everyone goes through it
//! in the same order. What doesn't fit the epoch that the line is in is refused.

use std::collections::HashSet;

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use super::{
    Contents, Entry as New, Kind, Locked, MESSAGES_BEFORE_ACCEPTING, NOT_ACCEPTED, NOT_APPROVED,
    NOT_REACHABLE, News, Now, PEOPLE, Placed, STALE, State, append, files, full, group, handouts,
    identity, news, people,
    places::{self, Which},
    saved, sent_before, server_key, stored, upkeep,
};
use crate::{
    auth::Caller,
    error::{Error, Result, invalid},
    extract::{Json, Path, Query},
    files::FILES_PER_MESSAGE,
    keys::Bytes,
};

const NOT_IN_GROUP: Error = Error::Forbidden("This device isn't in the conversation yet.");
/// How many entries at once, and how large they may be together. More would take too long to
/// send.
const PAGE: i64 = 200;
const PAGE_BYTES: i64 = 4 * 1024 * 1024;

/// One entry, as an app gets it.
#[derive(Serialize)]
pub struct Entry {
    number: i64,
    kind: String,
    group_id: Uuid,
    epoch: i64,
    from: Option<From>,
    nonce: Option<Uuid>,
    #[serde(with = "time::serde::rfc3339")]
    sent_at: OffsetDateTime,
    data: Option<Bytes>,
    /// Of the contents, while they go directly from device to device.
    #[serde(skip_serializing_if = "Option::is_none")]
    sha256: Option<Bytes>,
    #[serde(skip_serializing_if = "Option::is_none")]
    size: Option<i64>,
    file_ids: Vec<Uuid>,
}

#[derive(Serialize)]
struct From {
    user_id: Uuid,
    session_id: Uuid,
}

#[derive(sqlx::FromRow)]
struct Row {
    number: i64,
    kind: String,
    group_id: Uuid,
    epoch: i64,
    user_id: Option<Uuid>,
    session_id: Option<Uuid>,
    nonce: Option<Uuid>,
    sent_at: OffsetDateTime,
    data: Option<Vec<u8>>,
    sha256: Option<Vec<u8>>,
    size: Option<i64>,
    file_ids: Vec<Uuid>,
}

impl std::convert::From<Row> for Entry {
    fn from(row: Row) -> Self {
        let from = row.user_id.zip(row.session_id);
        Self {
            number: row.number,
            group_id: row.group_id,
            epoch: row.epoch,
            from: from.map(|(user_id, session_id)| From { user_id, session_id }),
            nonce: row.nonce,
            sent_at: row.sent_at,
            sha256: row.sha256.filter(|_| row.data.is_none()).map(Bytes::from),
            size: row.size.filter(|_| row.data.is_none()),
            data: row.data.filter(|_| row.kind != "erased").map(Bytes::from),
            file_ids: row.file_ids,
            kind: row.kind,
        }
    }
}

#[derive(Deserialize)]
pub struct Page {
    #[serde(default)]
    after: i64,
    limit: Option<i64>,
}

#[derive(Serialize)]
pub struct Entries {
    /// Oldest first.
    entries: Vec<Entry>,
    has_more: bool,
}

/// The entries that this device may have: those after the one that let it in, as long as its
/// person is in the conversation. `$1` is the conversation, `$2` the device, `$3` the person.
macro_rules! select_entries {
    ($rest:literal) => {
        concat!(
            "SELECT e.* FROM direct_entries e
             JOIN direct_members m ON m.conversation_id = e.conversation_id AND m.session_id = $2
             JOIN conversation_people p
                 ON p.conversation_id = e.conversation_id AND p.user_id = $3 AND NOT p.declined
             WHERE e.conversation_id = $1 AND e.number > m.joined_at AND ",
            $rest
        )
    };
}

pub async fn entries(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Query(page): Query<Page>,
) -> Result<Json<Entries>> {
    let mut db = app.db.acquire().await?;
    let is_there: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM conversation_people
             WHERE conversation_id = $1 AND user_id = $2 AND NOT declined)",
    )
    .bind(id)
    .bind(caller.user_id)
    .fetch_one(&mut *db)
    .await?;
    if !is_there {
        return Err(Error::NotFound);
    }
    let limit = page.limit.unwrap_or(PAGE).clamp(1, PAGE);
    let mut rows: Vec<Row> =
        sqlx::query_as(select_entries!("e.number > $4 ORDER BY e.number LIMIT $5"))
            .bind(id)
            .bind(caller.session_id)
            .bind(caller.user_id)
            .bind(page.after)
            .bind(limit + 1)
            .fetch_all(&mut *db)
            .await?;
    let mut bytes = 0;
    let fit = rows.iter().take(limit as usize).take_while(|row| {
        let is_first = bytes == 0;
        bytes += 1 + row.data.as_ref().map_or(0, Vec::len) as i64;
        is_first || bytes <= PAGE_BYTES
    });
    let fit = fit.count();
    let has_more = rows.len() > fit;
    rows.truncate(fit);
    Ok(Json(Entries { entries: rows.into_iter().map(Entry::from).collect(), has_more }))
}

/// One entry, if this device may have it and still needs it. Whoever took a place always
/// hears that it ended.
pub async fn entry(
    db: &mut PgConnection,
    caller: Caller,
    conversation: Uuid,
    number: i64,
) -> Result<Option<Entry>> {
    let row: Option<Row> = sqlx::query_as(select_entries!(
        "e.number = $4 AND (e.number > m.have OR e.kind = 'ended')"
    ))
    .bind(conversation)
    .bind(caller.session_id)
    .bind(caller.user_id)
    .bind(number)
    .fetch_optional(db)
    .await?;
    Ok(row.map(Entry::from))
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Welcome {
    group_id: Uuid,
    epoch: i64,
    #[sqlx(try_from = "Vec<u8>")]
    confirmation_tag: Bytes,
    #[sqlx(try_from = "Vec<u8>")]
    welcome: Bytes,
    number: i64,
}

/// The way in for a device that someone added.
pub async fn welcome(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Welcome>> {
    let welcome = sqlx::query_as(
        "SELECT g.group_id, m.welcome_epoch AS epoch, m.welcome_tag AS confirmation_tag,
             m.welcome, m.joined_at AS number
         FROM direct_members m JOIN direct_groups g ON g.conversation_id = m.conversation_id
         JOIN conversation_people p
             ON p.conversation_id = m.conversation_id AND p.user_id = m.user_id
         WHERE m.conversation_id = $1 AND m.session_id = $2 AND m.welcome IS NOT NULL
             AND NOT p.declined",
    )
    .bind(id)
    .bind(caller.session_id)
    .fetch_one(&app.db)
    .await?;
    Ok(Json(welcome))
}

#[derive(Deserialize)]
pub struct Send {
    nonce: Uuid,
    group_id: Uuid,
    epoch: u64,
    message: Option<Bytes>,
    /// In the place of `message`, for one that goes directly from device to device.
    sha256: Option<Bytes>,
    size: Option<i64>,
    /// Makes no notification and does not count as unread.
    #[serde(default)]
    quiet: bool,
    #[serde(default)]
    file_ids: Vec<Uuid>,
}

pub async fn send(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Send>,
) -> Result<Json<Placed>> {
    app.limits.message(caller.user_id)?;
    let server = server_key(&app)?;
    if body.file_ids.len() > FILES_PER_MESSAGE {
        return invalid(format!("A message can carry at most {FILES_PER_MESSAGE} files."));
    }
    let contents = match (&body.message, &body.sha256, body.size) {
        (Some(message), None, None) => Contents::Here(&message.0),
        (None, Some(sha256), Some(size)) => {
            if sha256.0.len() != 32 || !(1..=group::MAX_SEALED as i64).contains(&size) {
                return invalid("That is not the hash and the size of a message.");
            }
            Contents::Direct { sha256: &sha256.0, size }
        }
        _ => return invalid("Send either the message, or its sha256 and size."),
    };
    let mut tx = app.db.begin().await?;
    if let Some((conversation, placed)) = sent_before(&mut tx, caller, body.nonce).await? {
        return same(conversation, id, placed);
    }
    let here = Locked::open(&mut tx, caller, id).await?;
    let now = ready(&mut tx, caller, &here).await?;
    if upkeep::settle(&mut tx, server, id).await? {
        // A device that has to go comes first, or it could read this message.
        tx.commit().await?;
        return Err(STALE);
    }
    if here.has_proposals == Some(true)
        || now != (Now { group_id: body.group_id, epoch: stored(body.epoch) })
    {
        return Err(STALE);
    }
    let go_directly = match contents {
        Contents::Here(message) => {
            group::check_message(now.group_id, body.epoch, message)?;
            false
        }
        // One of the two may have changed their mind just now. The app looks again.
        Contents::Direct { .. } if !people::is_direct(&mut tx, id).await? => return Err(STALE),
        Contents::Direct { .. } => true,
    };
    if !here.accepted {
        // Answering a request accepts it.
        super::conversations::accepted(&mut tx, caller.user_id, id).await?;
    }
    if here.kind == Kind::Pair {
        ask_first(&mut tx, caller, &here, !body.file_ids.is_empty()).await?;
    }
    files::attach(&mut tx, caller, id, &body.file_ids, go_directly).await?;
    let placed = append(
        &mut tx,
        id,
        New {
            kind: "message",
            now,
            from: Some(caller),
            nonce: Some(body.nonce),
            is_quiet: body.quiet,
            contents,
            file_ids: &body.file_ids,
        },
    )
    .await?;
    upkeep::make_room(&mut tx, server, id, placed.number).await?;
    tx.commit().await?;
    Ok(Json(placed))
}

/// The answer that a request with the same nonce got the first time.
fn same(conversation: Uuid, id: Uuid, placed: Placed) -> Result<Json<Placed>> {
    if conversation != id {
        return invalid("That nonce was used in another conversation.");
    }
    Ok(Json(placed))
}

/// Checks that this device can write here, and gives the group that it has to write for.
async fn ready(db: &mut PgConnection, caller: Caller, here: &Locked) -> Result<Now> {
    if here.kind == Kind::Own && !here.is_approved {
        return Err(NOT_APPROVED);
    }
    if people::is_closed(db, here.id).await? {
        return Err(NOT_REACHABLE);
    }
    let now = here.now()?;
    // Fails for a pair that someone has left.
    here.rules(caller.user_id)?;
    if here.is_member { Ok(now) } else { Err(NOT_IN_GROUP) }
}

/// Counts what someone sends before the other one of a pair has accepted. It has to look the
/// same after they deleted the request.
async fn ask_first(
    db: &mut PgConnection,
    caller: Caller,
    here: &Locked,
    has_files: bool,
) -> Result<()> {
    let has_accepted: bool = sqlx::query_scalar(
        "SELECT accepted FROM conversation_people WHERE conversation_id = $1 AND user_id <> $2",
    )
    .bind(here.id)
    .bind(caller.user_id)
    .fetch_one(&mut *db)
    .await?;
    if has_accepted {
        return Ok(());
    }
    if has_files || here.sent_unasked >= MESSAGES_BEFORE_ACCEPTING {
        return Err(NOT_ACCEPTED);
    }
    sqlx::query(
        "UPDATE conversation_people SET sent_unasked = sent_unasked + 1
         WHERE conversation_id = $1 AND user_id = $2",
    )
    .bind(here.id)
    .bind(caller.user_id)
    .execute(db)
    .await?;
    Ok(())
}

#[derive(Deserialize)]
pub struct Commit {
    nonce: Uuid,
    group_id: Uuid,
    epoch: u64,
    commit: Bytes,
    welcome: Option<Bytes>,
    /// People whom whoever runs a group takes out of it, with all their devices.
    #[serde(default)]
    taken_out: Vec<Uuid>,
}

pub async fn commit(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Commit>,
) -> Result<Json<Placed>> {
    app.limits.direct_commit(caller.session_id)?;
    let server = server_key(&app)?;
    let mut tx = app.db.begin().await?;
    if let Some((conversation, placed)) = sent_before(&mut tx, caller, body.nonce).await? {
        return same(conversation, id, placed);
    }
    let here = Locked::open(&mut tx, caller, id).await?;
    let now = ready(&mut tx, caller, &here).await?;
    if upkeep::settle(&mut tx, server, id).await? {
        tx.commit().await?;
        return Err(STALE);
    }
    if now != (Now { group_id: body.group_id, epoch: stored(body.epoch) }) {
        return Err(STALE);
    }
    let mut group = here.load_group(&mut tx).await?;
    let welcome = body.welcome.as_ref().map(|welcome| &*welcome.0);
    let checked =
        group.check(here.rules(caller.user_id)?, identity(caller), &body.commit.0, welcome)?;
    let packages = group.references(&checked)?;
    handouts::use_up(&mut tx, caller, Some(id), packages).await?;
    let change = allow(&mut tx, caller, &here, &checked, &body.taken_out).await?;

    let changes = group.accept(checked)?;
    sqlx::query(
        "UPDATE direct_groups SET epoch = $2, state = $3, has_proposals = false
         WHERE conversation_id = $1",
    )
    .bind(id)
    .bind(stored(group.epoch()))
    .bind(saved(&group)?)
    .execute(&mut *tx)
    .await?;
    let by_proposal = changes.by_proposal.iter().map(|(person, _)| person);
    let gone: Vec<Uuid> =
        by_proposal.chain(&changes.taken_out).map(|person| person.identity.session).collect();
    for query in [
        "DELETE FROM direct_members WHERE conversation_id = $1 AND session_id = ANY($2)",
        "DELETE FROM direct_put_back WHERE conversation_id = $1 AND session_id = ANY($2)",
    ] {
        sqlx::query(query).bind(id).bind(&gone).execute(&mut *tx).await?;
    }
    sqlx::query("DELETE FROM conversation_people WHERE conversation_id = $1 AND user_id = ANY($2)")
        .bind(id)
        .bind(&body.taken_out)
        .execute(&mut *tx)
        .await?;
    // Nobody can hold up a commit with a place. Whoever took it sends the message again.
    places::end(&mut tx, id, Which::All).await?;
    let entry = New {
        kind: "commit",
        now,
        from: Some(caller),
        nonce: Some(body.nonce),
        is_quiet: true,
        contents: Contents::Here(&body.commit.0),
        file_ids: &[],
    };
    super::conversations::join(&mut tx, caller, id, &change.new_people).await?;
    let placed = append(&mut tx, id, entry).await?;
    let added: Vec<_> = changes.added.iter().map(|new| new.person.identity).collect();
    let_in(&mut tx, id, placed.number, &group, &added, welcome).await?;
    if changes.new_keys {
        keys_changed(&mut tx, caller, id).await?;
    }
    let change = News::Changed { conversation_id: id };
    if !gone.is_empty() || !added.is_empty() || !body.taken_out.is_empty() {
        news::tell_all(&mut tx, id, change).await?;
    }
    for user in body.taken_out {
        news::tell(&mut tx, user, change).await?;
    }
    tx.commit().await?;
    Ok(Json(placed))
}

/// What only this server knows about a commit that keeps the rules.
struct Allowed {
    /// Those whom it brings in, and whether they take messages without being asked first.
    new_people: Vec<(Uuid, bool)>,
}

async fn allow(
    db: &mut PgConnection,
    caller: Caller,
    here: &Locked,
    checked: &group::Checked,
    taken_out: &[Uuid],
) -> Result<Allowed> {
    let changes = &checked.changes;
    let people: Vec<Uuid> = sqlx::query_scalar(
        "SELECT user_id FROM conversation_people WHERE conversation_id = $1 ORDER BY place",
    )
    .bind(here.id)
    .fetch_all(&mut *db)
    .await?;

    let mut others = changes.taken_out.iter().map(|person| person.identity.user);
    if others.any(|user| user != caller.user_id && !taken_out.contains(&user)) {
        return invalid("Against the rules: a removal of someone who is not in taken_out.");
    }
    if !taken_out.is_empty() {
        let is_allowed = here.kind == Kind::Group
            && people.first() == Some(&caller.user_id)
            && taken_out.iter().all(|user| *user != caller.user_id && people.contains(user));
        if !is_allowed {
            return Err(Error::Forbidden("Only whoever runs the group can take someone out."));
        }
        if taken_out.iter().collect::<HashSet<_>>().len() != taken_out.len() {
            return invalid("Name everyone once.");
        }
        let by_proposal = changes.by_proposal.iter().map(|(person, _)| person);
        let gone: Vec<Uuid> =
            by_proposal.chain(&changes.taken_out).map(|person| person.identity.session).collect();
        let someone_stays: bool = sqlx::query_scalar(
            "SELECT EXISTS (SELECT FROM direct_members WHERE conversation_id = $1
                 AND user_id = ANY($2) AND session_id <> ALL($3))",
        )
        .bind(here.id)
        .bind(taken_out)
        .bind(gone)
        .fetch_one(&mut *db)
        .await?;
        let mut added = changes.added.iter().map(|new| new.person.identity.user);
        if someone_stays || added.any(|user| taken_out.contains(&user)) {
            return invalid("Against the rules: someone who goes has to go with every device.");
        }
    }

    let is_empty = changes.added.is_empty()
        && changes.by_proposal.is_empty()
        && changes.taken_out.is_empty()
        && taken_out.is_empty();
    if is_empty {
        let is_due: bool = sqlx::query_scalar(
            "SELECT last_key_change IS NULL OR last_key_change < now() - interval '6 days'
             FROM direct_members WHERE conversation_id = $1 AND session_id = $2",
        )
        .bind(here.id)
        .bind(caller.session_id)
        .fetch_one(&mut *db)
        .await?;
        if !is_due || !changes.new_keys {
            return invalid("Against the rules: a commit with nothing to do.");
        }
    }

    let waiting = people::waiting(db, &[here.id]).await?;
    let mut strangers = HashSet::new();
    for new in &changes.added {
        let device = new.person.identity;
        if !people.contains(&device.user) {
            strangers.insert(device.user);
            continue;
        }
        let may_come = waiting
            .iter()
            .any(|w| w.session_id == device.session && w.may_be_added_by(caller.user_id));
        if !may_come {
            // Perhaps someone else has just added it.
            return Err(STALE);
        }
    }
    if strangers.is_empty() {
        return Ok(Allowed { new_people: Vec::new() });
    }
    if people.len() - taken_out.len() + strangers.len() > PEOPLE {
        return Err(full("There can be 10 people in a conversation."));
    }
    let strangers: Vec<Uuid> = strangers.into_iter().collect();
    let new_people = people::reach(db, caller.user_id, &strangers).await?;
    let added: Vec<Uuid> = changes.added.iter().map(|new| new.person.identity.session).collect();
    require_all(db, caller, &strangers, &added).await?;
    Ok(Allowed { new_people: new_people.into_iter().collect() })
}

/// Checks that people come with every device they have.
pub async fn require_all(
    db: &mut PgConnection,
    caller: Caller,
    people: &[Uuid],
    added: &[Uuid],
) -> Result<()> {
    let devices = handouts::devices_of(db, caller, people).await?;
    // A device that was approved just now. The app has to ask for the key packages again.
    if devices.iter().any(|(_, session)| !added.contains(session)) { Err(STALE) } else { Ok(()) }
}

/// Notes the devices that the entry `number` added.
pub async fn let_in(
    db: &mut PgConnection,
    id: Uuid,
    number: i64,
    group: &group::Group,
    added: &[null9_call_keys::Identity],
    welcome: Option<&[u8]>,
) -> Result<()> {
    if added.is_empty() {
        return Ok(());
    }
    sqlx::query(
        "INSERT INTO direct_members (conversation_id, session_id, user_id, joined_at, have,
             welcome, welcome_epoch, welcome_tag)
         SELECT $1, session_id, user_id, $4, $4, $5, $6, $7
         FROM unnest($2::uuid[], $3::uuid[]) AS a (session_id, user_id)",
    )
    .bind(id)
    .bind(added.iter().map(|device| device.session).collect::<Vec<_>>())
    .bind(added.iter().map(|device| device.user).collect::<Vec<_>>())
    .bind(number)
    .bind(welcome)
    .bind(stored(group.epoch()))
    .bind(group.confirmation_tag())
    .execute(db)
    .await?;
    Ok(())
}

pub async fn keys_changed(db: &mut PgConnection, caller: Caller, id: Uuid) -> Result<()> {
    sqlx::query(
        "UPDATE direct_members SET last_key_change = now()
         WHERE conversation_id = $1 AND session_id = $2",
    )
    .bind(id)
    .bind(caller.session_id)
    .execute(db)
    .await?;
    Ok(())
}

#[derive(Deserialize)]
pub struct Have {
    number: i64,
}

/// The device has stored everything up to there.
pub async fn have(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Have>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let here = Locked::open(&mut tx, caller, id).await?;
    let number = body.number.min(here.last_number);
    let changed = sqlx::query(
        "UPDATE direct_members SET have = greatest(have, $3),
             welcome = CASE WHEN $3 >= joined_at THEN NULL ELSE welcome END
         WHERE conversation_id = $1 AND session_id = $2
             AND (have < $3 OR welcome IS NOT NULL AND $3 >= joined_at)",
    )
    .bind(id)
    .bind(caller.session_id)
    .bind(number)
    .execute(&mut *tx)
    .await?;
    if changed.rows_affected() > 0 {
        upkeep::trim(&mut tx, id).await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Deserialize)]
pub struct PutBack {
    group_id: Uuid,
    number: i64,
}

/// The device can't use that entry, so it has to be taken out and added again.
pub async fn put_back(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<PutBack>,
) -> Result<StatusCode> {
    let server = server_key(&app)?;
    let mut tx = app.db.begin().await?;
    let here = Locked::open(&mut tx, caller, id).await?;
    if here.now()?.group_id != body.group_id {
        return Err(STALE);
    }
    if !here.is_member {
        return Err(NOT_IN_GROUP);
    }
    app.limits.put_back(caller.session_id, id)?;
    sqlx::query(
        "INSERT INTO direct_put_back (conversation_id, session_id, number) VALUES ($1, $2, $3)
         ON CONFLICT DO NOTHING",
    )
    .bind(id)
    .bind(caller.session_id)
    .bind(body.number)
    .execute(&mut *tx)
    .await?;
    upkeep::settle(&mut tx, server, id).await?;
    // Nobody waits for what this device has any more.
    upkeep::trim(&mut tx, id).await?;
    news::tell_all(&mut tx, id, News::Changed { conversation_id: id }).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}
