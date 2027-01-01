//! Making conversations, and what each person sets for themselves in one.

use std::collections::HashSet;

use axum::http::StatusCode;
use null9_call_keys::direct::Kind as Rules;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use super::{
    CONVERSATIONS_PER_PERSON, Contents, Entry, Kind, Locked, NEEDS_GROUP, NOT_APPROVED,
    NOT_REACHABLE, NUMBERS_SKIPPED, News, Now, PEOPLE, Placed, STALE, State, UNANSWERED_REQUESTS,
    append, full, group, handouts, identity, line, news,
    people::{self, Waiting},
    places::{self, Which},
    remember, ringing, saved, sent_before, server_key, stored, upkeep,
};
use crate::{
    App,
    auth::Caller,
    deletion,
    error::{Error, Result, invalid},
    extract::{Json, Path},
    keys::Bytes,
};

#[derive(Serialize, sqlx::FromRow)]
pub struct Conversation {
    id: Uuid,
    kind: Kind,
    /// Everyone, in the order in which they came.
    people: Vec<Uuid>,
    run_by: Option<Uuid>,
    state: String,
    group_id: Option<Uuid>,
    epoch: Option<i64>,
    last_number: i64,
    last_message: i64,
    read: i64,
    level: String,
    #[sqlx(skip)]
    waiting: Vec<Waiting>,
    needs_group: bool,
    /// Whether devices may connect directly now. Never says why not.
    direct: bool,
}

#[derive(Serialize)]
pub struct Conversations {
    conversations: Vec<Conversation>,
}

/// Those of `ids`, or all, that this device may see.
async fn load(
    db: &mut PgConnection,
    caller: Caller,
    ids: Option<&[Uuid]>,
) -> Result<Vec<Conversation>> {
    let mut found: Vec<Conversation> = sqlx::query_as(concat!(
        "SELECT c.id, c.kind, everyone.ids AS people,
             CASE WHEN c.kind = 'group' THEN everyone.ids[1] END AS run_by,
             CASE WHEN ",
        is_closed!(),
        " THEN 'closed' WHEN me.accepted THEN 'open' ELSE 'request' END AS state,
             g.group_id, g.epoch, c.last_number, c.last_message, me.read, me.level,
             g.conversation_id IS NULL AS needs_group, ",
        is_direct!(),
        " AS direct
         FROM conversations c
         JOIN conversation_people me ON me.conversation_id = c.id AND me.user_id = $1
         LEFT JOIN direct_groups g ON g.conversation_id = c.id
         CROSS JOIN LATERAL (SELECT array_agg(p.user_id ORDER BY p.place) AS ids
             FROM conversation_people p WHERE p.conversation_id = c.id) everyone
         WHERE NOT me.declined AND ($3::uuid[] IS NULL OR c.id = ANY($3)) AND EXISTS (
             SELECT FROM direct_members m WHERE m.conversation_id = c.id AND m.session_id = $2
             UNION ALL
             SELECT FROM direct_devices d WHERE d.session_id = $2 AND d.state = 'approved')
         ORDER BY c.id"
    ))
    .bind(caller.user_id)
    .bind(caller.session_id)
    .bind(ids)
    .fetch_all(&mut *db)
    .await?;
    let ids: Vec<Uuid> = found.iter().map(|conversation| conversation.id).collect();
    for waiting in people::waiting(db, &ids).await? {
        if let Ok(place) = found.binary_search_by_key(&waiting.conversation_id, |c| c.id) {
            found[place].waiting.push(waiting);
        }
    }
    Ok(found)
}

pub async fn load_one(db: &mut PgConnection, caller: Caller, id: Uuid) -> Result<Conversation> {
    load(db, caller, Some(&[id])).await?.pop().ok_or(Error::NotFound)
}

pub async fn list(app: State, caller: Caller) -> Result<Json<Conversations>> {
    let conversations = load(&mut *app.db.acquire().await?, caller, None).await?;
    Ok(Json(Conversations { conversations }))
}

pub async fn show(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Conversation>> {
    Ok(Json(load_one(&mut *app.db.acquire().await?, caller, id).await?))
}

/// The group that an app made for a conversation, and the commit that adds everyone.
#[derive(Deserialize)]
pub struct NewGroup {
    group_id: Uuid,
    group_info: Bytes,
    commit: Option<Bytes>,
    welcome: Option<Bytes>,
}

#[derive(Deserialize)]
pub struct Create {
    kind: Kind,
    /// Without the caller.
    user_ids: Vec<Uuid>,
    group: NewGroup,
    nonce: Uuid,
}

#[derive(Deserialize)]
pub struct Ask {
    #[serde(default)]
    user_ids: Vec<Uuid>,
}

#[derive(Serialize)]
pub struct Devices {
    devices: Vec<handouts::Device>,
}

async fn require_approved(db: &mut PgConnection, caller: Caller) -> Result<()> {
    let is_approved: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM direct_devices WHERE session_id = $1 AND state = 'approved')",
    )
    .bind(caller.session_id)
    .fetch_one(db)
    .await?;
    if is_approved { Ok(()) } else { Err(NOT_APPROVED) }
}

/// Checks a list of other people by itself, whoever they are.
fn check_list(caller: Caller, people: &[Uuid]) -> Result<()> {
    if people.is_empty() || people.contains(&caller.user_id) {
        return invalid("Name the other people.");
    }
    if people.iter().collect::<HashSet<_>>().len() != people.len() {
        return invalid("Name everyone once.");
    }
    if people.len() >= PEOPLE {
        return Err(full("There can be 10 people in a conversation."));
    }
    Ok(())
}

/// Key packages of these people, and of the caller's other devices, for a conversation that is
/// still to be made.
pub async fn key_packages_for_new(
    app: State,
    caller: Caller,
    Json(body): Json<Ask>,
) -> Result<Json<Devices>> {
    check_list(caller, &body.user_ids)?;
    let mut tx = app.db.begin().await?;
    require_approved(&mut tx, caller).await?;
    people::reach(&mut tx, caller.user_id, &body.user_ids).await?;
    let everyone = [body.user_ids, vec![caller.user_id]].concat();
    let devices = handouts::devices_of(&mut tx, caller, &everyone).await?;
    let devices = handouts::give(&app, &mut tx, caller, None, devices).await?;
    tx.commit().await?;
    Ok(Json(Devices { devices }))
}

/// Key packages of the devices that wait here and that the caller may add, and of new people.
/// When the conversation needs a new group, those of every device.
pub async fn key_packages(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Ask>,
) -> Result<Json<Devices>> {
    let mut tx = app.db.begin().await?;
    let here = Locked::open(&mut tx, caller, id).await?;
    if !here.is_approved {
        return Err(NOT_APPROVED);
    }
    if people::is_closed(&mut tx, id).await? {
        return Err(NOT_REACHABLE);
    }
    let people = people_in(&mut tx, id).await?;
    let mut devices = if here.group_id.is_none() {
        handouts::devices_of(&mut tx, caller, &people).await?
    } else {
        let waiting = people::waiting(&mut tx, &[id]).await?;
        let mine = waiting.iter().filter(|w| w.may_be_added_by(caller.user_id));
        mine.map(|w| (w.user_id, w.session_id)).collect()
    };
    devices.retain(|(_, session)| *session != caller.session_id);
    if !body.user_ids.is_empty() {
        check_list(caller, &body.user_ids)?;
        if here.kind != Kind::Group || body.user_ids.iter().any(|user| people.contains(user)) {
            return invalid("Only new people can be added, and only to a group.");
        }
        if people.len() + body.user_ids.len() > PEOPLE {
            return Err(full("There can be 10 people in a conversation."));
        }
        people::reach(&mut tx, caller.user_id, &body.user_ids).await?;
        devices.extend(handouts::devices_of(&mut tx, caller, &body.user_ids).await?);
    }
    let devices = handouts::give(&app, &mut tx, caller, Some(id), devices).await?;
    tx.commit().await?;
    Ok(Json(Devices { devices }))
}

/// In the order in which they came. Those who deleted the request are among them, because
/// nobody is told of that.
async fn people_in(db: &mut PgConnection, id: Uuid) -> Result<Vec<Uuid>> {
    let query = "SELECT user_id FROM conversation_people WHERE conversation_id = $1 ORDER BY place";
    Ok(sqlx::query_scalar(query).bind(id).fetch_all(db).await?)
}

pub async fn create(
    app: State,
    caller: Caller,
    Json(body): Json<Create>,
) -> Result<(StatusCode, Json<Conversation>)> {
    check_list(caller, &body.user_ids)?;
    let rules = match (body.kind, &body.user_ids[..]) {
        (Kind::Pair, &[other]) => Rules::Pair(caller.user_id.min(other), caller.user_id.max(other)),
        (Kind::Group, _) => Rules::Group,
        _ => return invalid("That is not a kind of conversation that can be made here."),
    };
    let mut tx = app.db.begin().await?;
    if let Some((id, _)) = sent_before(&mut tx, caller, body.nonce).await? {
        return Ok((StatusCode::OK, Json(load_one(&mut tx, caller, id).await?)));
    }
    deletion::hold_off(&mut tx, caller.user_id).await?;
    require_approved(&mut tx, caller).await?;
    // One at a time for each person, or two at once could both be the last that is allowed.
    // Both of a pair, or they could make it twice.
    let me = [caller.user_id];
    let mut everyone = body.user_ids.clone();
    everyone.push(caller.user_id);
    everyone.sort();
    lock_new(&mut tx, if body.kind == Kind::Pair { &everyone } else { &me }).await?;
    let reached = people::reach(&mut tx, caller.user_id, &body.user_ids).await?;
    if let Rules::Pair(low, high) = rules
        && let Some(id) = find_pair(&mut tx, low, high).await?
    {
        // Theirs may be a request that this person now answers.
        return_to(&app, &mut tx, caller.user_id, id).await?;
        let conversation = load_one(&mut tx, caller, id).await?;
        tx.commit().await?;
        return Ok((StatusCode::OK, Json(conversation)));
    }
    let count: i64 =
        sqlx::query_scalar("SELECT count(*) FROM conversation_people WHERE user_id = $1")
            .bind(caller.user_id)
            .fetch_one(&mut *tx)
            .await?;
    if count >= CONVERSATIONS_PER_PERSON {
        return Err(full("You have as many conversations as there can be. Leave one first."));
    }
    app.limits.conversation(caller.user_id)?;

    let id = Uuid::now_v7();
    let (low, high) = match rules {
        Rules::Pair(low, high) => (Some(low), Some(high)),
        _ => (None, None),
    };
    sqlx::query(
        "INSERT INTO conversations (id, kind, pair_low, pair_high) VALUES ($1, $2, $3, $4)",
    )
    .bind(id)
    .bind(body.kind)
    .bind(low)
    .bind(high)
    .execute(&mut *tx)
    .await?;
    join(&mut tx, caller, id, &[(caller.user_id, true)]).await?;
    let others: Vec<(Uuid, bool)> =
        body.user_ids.iter().map(|user| (*user, reached[user])).collect();
    join(&mut tx, caller, id, &others).await?;
    begin(&app, &mut tx, caller, id, rules, &everyone, &body.group, body.nonce, None).await?;
    let conversation = load_one(&mut tx, caller, id).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(conversation)))
}

/// Lets nobody else start a conversation for these people until the transaction ends. They have
/// to be sorted.
async fn lock_new(db: &mut PgConnection, people: &[Uuid]) -> Result<()> {
    for user in people {
        sqlx::query(
            "SELECT pg_advisory_xact_lock(hashtextextended('null9 conversations ' || $1, 0))",
        )
        .bind(user.to_string())
        .execute(&mut *db)
        .await?;
    }
    Ok(())
}

/// For two people who just became friends: a request that one of them had sent is answered, also
/// if the other had deleted it.
pub async fn open_for_friends(
    app: &App,
    db: &mut PgConnection,
    one: Uuid,
    other: Uuid,
) -> Result<()> {
    let (low, high) = (one.min(other), one.max(other));
    lock_new(db, &[low, high]).await?;
    if let Some(id) = find_pair(db, low, high).await? {
        return_to(app, db, low, id).await?;
        return_to(app, db, high, id).await?;
    }
    Ok(())
}

async fn find_pair(db: &mut PgConnection, low: Uuid, high: Uuid) -> Result<Option<Uuid>> {
    let query = "SELECT id FROM conversations WHERE pair_low = $1 AND pair_high = $2";
    Ok(sqlx::query_scalar(query).bind(low).bind(high).fetch_optional(db).await?)
}

/// Whoever starts to write to someone takes their messages too, also after they deleted the
/// request from before. What came since then is gone, so their devices have to be put back.
async fn return_to(app: &App, db: &mut PgConnection, user: Uuid, id: Uuid) -> Result<()> {
    super::lock(db, id).await?;
    let missed = sqlx::query(
        "INSERT INTO direct_put_back (conversation_id, session_id, number)
         SELECT m.conversation_id, m.session_id, m.have FROM direct_members m
         JOIN conversation_people p
             ON p.conversation_id = m.conversation_id AND p.user_id = m.user_id
         JOIN direct_devices d ON d.session_id = m.session_id
         WHERE m.conversation_id = $1 AND m.user_id = $2 AND p.declined
         ON CONFLICT DO NOTHING",
    )
    .bind(id)
    .bind(user)
    .execute(&mut *db)
    .await?;
    accepted(db, user, id).await?;
    if missed.rows_affected() > 0 {
        upkeep::settle(db, server_key(app)?, id).await?;
    }
    Ok(())
}

pub async fn accepted(db: &mut PgConnection, user: Uuid, id: Uuid) -> Result<()> {
    let changed = sqlx::query(
        "UPDATE conversation_people SET accepted = true, declined = false, asked_by = NULL
         WHERE conversation_id = $1 AND user_id = $2 AND NOT accepted",
    )
    .bind(id)
    .bind(user)
    .execute(&mut *db)
    .await?;
    if changed.rows_affected() > 0 {
        news::tell(db, user, News::Changed { conversation_id: id }).await?;
    }
    Ok(())
}

/// Puts people into a conversation. Those who don't take messages without being asked get a
/// request.
pub async fn join(
    db: &mut PgConnection,
    caller: Caller,
    id: Uuid,
    people: &[(Uuid, bool)],
) -> Result<()> {
    if people.is_empty() {
        return Ok(());
    }
    let ids: Vec<Uuid> = people.iter().map(|(user, _)| *user).collect();
    people::hold(db, &ids).await?;
    let requests = people.iter().filter(|(_, accepted)| !accepted).count() as i64;
    let unanswered: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM conversation_people WHERE asked_by = $1 AND NOT accepted",
    )
    .bind(caller.user_id)
    .fetch_one(&mut *db)
    .await?;
    if requests > 0 && unanswered + requests > UNANSWERED_REQUESTS {
        return Err(full("Wait until some of the people you wrote to have answered."));
    }
    for (user, accepted) in people {
        sqlx::query(
            "INSERT INTO conversation_people (conversation_id, user_id, accepted, asked_by)
             VALUES ($1, $2, $3, $4)",
        )
        .bind(id)
        .bind(user)
        .bind(accepted)
        .bind((!accepted).then_some(caller.user_id))
        .execute(&mut *db)
        .await?;
    }
    Ok(())
}

/// Starts the group of a conversation, with every device of these people in it.
#[allow(clippy::too_many_arguments)] // Each says something of its own.
pub async fn begin(
    app: &App,
    db: &mut PgConnection,
    caller: Caller,
    id: Uuid,
    rules: Rules,
    people: &[Uuid],
    new: &NewGroup,
    nonce: Uuid,
    asked_in: Option<Uuid>,
) -> Result<()> {
    let server = server_key(app)?;
    let me = identity(caller);
    let mut group = group::Group::start(server, new.group_id, me, &new.group_info.0)?;
    let now = Now { group_id: new.group_id, epoch: stored(group.epoch()) };
    let welcome = new.welcome.as_ref().map(|welcome| &*welcome.0);
    let mut added = Vec::new();
    let mut new_keys = false;
    if let Some(commit) = &new.commit {
        let checked = group.check(rules, me, &commit.0, welcome)?;
        handouts::use_up(db, caller, asked_in, group.references(&checked)?).await?;
        let changes = group.accept(checked)?;
        added.extend(changes.added.iter().map(|new| new.person.identity));
        new_keys = changes.new_keys;
        if added.iter().any(|device| !people.contains(&device.user)) {
            return invalid("Against the rules: someone who is not in the conversation.");
        }
    } else if welcome.is_some() {
        return invalid("Against the rules: a welcome without a commit.");
    }
    let sessions: Vec<Uuid> = added.iter().map(|device| device.session).collect();
    // After a lost group, only the apps know who had left it before. They leave those people out,
    // who then wait to be added like anyone without a device in the group.
    let comes = |user: &Uuid| {
        asked_in.is_none()
            || rules != Rules::Group
            || *user == caller.user_id
            || added.iter().any(|device| device.user == *user)
    };
    let whole: Vec<Uuid> = people.iter().copied().filter(comes).collect();
    line::require_all(db, caller, &whole, &sessions).await?;

    let started = sqlx::query(
        "INSERT INTO direct_groups (conversation_id, group_id, epoch, state) VALUES ($1, $2, $3, $4)
         ON CONFLICT DO NOTHING",
    )
    .bind(id)
    .bind(new.group_id)
    .bind(stored(group.epoch()))
    .bind(saved(&group)?)
    .execute(&mut *db)
    .await?;
    if started.rows_affected() == 0 {
        return invalid("Against the rules: a group id that was used before.");
    }
    sqlx::query(
        "INSERT INTO direct_members (conversation_id, session_id, user_id, joined_at, have)
         SELECT $1, $2, $3, last_number, last_number FROM conversations WHERE id = $1",
    )
    .bind(id)
    .bind(caller.session_id)
    .bind(caller.user_id)
    .execute(&mut *db)
    .await?;
    if let Some(commit) = &new.commit {
        let entry = Entry {
            kind: "commit",
            now,
            from: Some(caller),
            nonce: Some(nonce),
            is_quiet: true,
            contents: Contents::Here(&commit.0),
            file_ids: &[],
        };
        let placed = append(db, id, entry).await?;
        line::let_in(db, id, placed.number, &group, &added, welcome).await?;
    } else {
        // Nobody else is there, so there is nothing to put in the line.
        let placed = Placed { number: 0, sent_at: OffsetDateTime::now_utc() };
        remember(db, caller, nonce, id, placed).await?;
    }
    if new_keys {
        line::keys_changed(db, caller, id).await?;
    }
    news::tell_all(db, id, News::Changed { conversation_id: id }).await
}

#[derive(Deserialize)]
pub struct StartGroup {
    group: NewGroup,
    nonce: Uuid,
}

/// Gives a conversation a new group, after its last one was lost.
pub async fn start_group(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<StartGroup>,
) -> Result<StatusCode> {
    app.limits.direct_commit(caller.session_id)?;
    let mut tx = app.db.begin().await?;
    if let Some((conversation, _)) = sent_before(&mut tx, caller, body.nonce).await? {
        if conversation != id {
            return invalid("That nonce was used in another conversation.");
        }
        return Ok(StatusCode::NO_CONTENT);
    }
    let here = Locked::open(&mut tx, caller, id).await?;
    if !here.is_approved {
        return Err(NOT_APPROVED);
    }
    if here.group_id.is_some() {
        // Someone else was first.
        return Err(STALE);
    }
    if people::is_closed(&mut tx, id).await? {
        return Err(NOT_REACHABLE);
    }
    // Their senders have to hear that they are gone.
    places::end(&mut tx, id, Which::All).await?;
    for query in [
        "DELETE FROM direct_members WHERE conversation_id = $1",
        "DELETE FROM direct_put_back WHERE conversation_id = $1",
        "DELETE FROM direct_entries WHERE conversation_id = $1",
    ] {
        sqlx::query(query).bind(id).execute(&mut *tx).await?;
    }
    sqlx::query("UPDATE conversations SET last_number = last_number + $2 WHERE id = $1")
        .bind(id)
        .bind(NUMBERS_SKIPPED)
        .execute(&mut *tx)
        .await?;
    let people = people_in(&mut tx, id).await?;
    let rules = here.rules(caller.user_id)?;
    begin(&app, &mut tx, caller, id, rules, &people, &body.group, body.nonce, Some(id)).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn accept(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    Locked::open(&mut tx, caller, id).await?;
    accepted(&mut tx, caller.user_id, id).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Deletes a request in a pair. For whoever sent it, everything looks as if nobody has opened
/// it, so their devices stay in the group.
pub async fn decline(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let here = Locked::open(&mut tx, caller, id).await?;
    if here.kind != Kind::Pair || here.accepted {
        return invalid("That is not a request from one person. You can leave it.");
    }
    sqlx::query(
        "UPDATE conversation_people SET declined = true
         WHERE conversation_id = $1 AND user_id = $2",
    )
    .bind(id)
    .bind(caller.user_id)
    .execute(&mut *tx)
    .await?;
    upkeep::trim(&mut tx, id).await?;
    news::tell(&mut tx, caller.user_id, News::Changed { conversation_id: id }).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Deserialize)]
pub struct Leave {
    nonce: Uuid,
    group_id: Option<Uuid>,
    epoch: Option<u64>,
    /// Made by this device, to remove itself.
    proposal: Option<Bytes>,
}

pub async fn leave(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Leave>,
) -> Result<Json<Placed>> {
    app.limits.direct_commit(caller.session_id)?;
    let server = server_key(&app)?;
    let mut tx = app.db.begin().await?;
    if let Some((conversation, placed)) = sent_before(&mut tx, caller, body.nonce).await? {
        if conversation != id {
            return invalid("That nonce was used in another conversation.");
        }
        return Ok(Json(placed));
    }
    let here = Locked::open(&mut tx, caller, id).await?;
    if here.kind == Kind::Own {
        return invalid("Nobody can leave their own devices.");
    }
    let group = match (body.group_id, body.epoch, &body.proposal) {
        (Some(group_id), Some(epoch), Some(proposal)) => {
            let now = here.now().map_err(|_| NEEDS_GROUP)?;
            if now != (Now { group_id, epoch: stored(epoch) }) {
                return Err(STALE);
            }
            let mut group = here.load_group(&mut tx).await?;
            group.leave(identity(caller), &proposal.0)?;
            Some((now, group, proposal))
        }
        (None, None, None) => {
            let someone_stays: bool = sqlx::query_scalar(
                "SELECT EXISTS (SELECT FROM direct_members m
                     JOIN direct_groups g ON g.conversation_id = m.conversation_id
                     WHERE m.conversation_id = $1 AND m.user_id = $2 AND NOT m.is_going)",
            )
            .bind(id)
            .bind(caller.user_id)
            .fetch_one(&mut *tx)
            .await?;
            if someone_stays {
                return Err(STALE);
            }
            None
        }
        _ => return invalid("Send group_id, epoch and proposal together."),
    };
    let left = News::Changed { conversation_id: id };
    news::tell_all(&mut tx, id, left).await?;
    for query in [
        "DELETE FROM conversation_people WHERE conversation_id = $1 AND user_id = $2",
        // So that the two can start again.
        "UPDATE conversations SET pair_low = NULL, pair_high = NULL
         WHERE id = $1 AND $2 IN (pair_low, pair_high)",
    ] {
        sqlx::query(query).bind(id).bind(caller.user_id).execute(&mut *tx).await?;
    }
    let placed = if let Some((now, group, proposal)) = group {
        upkeep::keep_proposals(&mut tx, id, &group).await?;
        sqlx::query(
            "UPDATE direct_members SET is_going = true
             WHERE conversation_id = $1 AND session_id = $2",
        )
        .bind(id)
        .bind(caller.session_id)
        .execute(&mut *tx)
        .await?;
        let entry = Entry {
            kind: "proposal",
            now,
            from: Some(caller),
            nonce: Some(body.nonce),
            is_quiet: true,
            contents: Contents::Here(&proposal.0),
            file_ids: &[],
        };
        append(&mut tx, id, entry).await?
    } else {
        let placed = Placed { number: here.last_number, sent_at: OffsetDateTime::now_utc() };
        remember(&mut tx, caller, body.nonce, id, placed).await?;
        placed
    };
    let emptied = sqlx::query(
        "DELETE FROM conversations c WHERE c.id = $1
             AND NOT EXISTS (SELECT FROM conversation_people p
                 WHERE p.conversation_id = c.id AND NOT p.declined)",
    )
    .bind(id)
    .execute(&mut *tx)
    .await?;
    if emptied.rows_affected() == 0 {
        // The person's other devices, if there are any left.
        upkeep::settle(&mut tx, server, id).await?;
        upkeep::trim(&mut tx, id).await?;
    }
    tx.commit().await?;
    app.wake_file_removal();
    Ok(Json(placed))
}

#[derive(Deserialize)]
pub struct Read {
    number: i64,
}

pub async fn mark_read(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Read>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    Locked::open(&mut tx, caller, id).await?;
    let read: Option<i64> = sqlx::query_scalar(
        "UPDATE conversation_people p SET read = least($3, c.last_number) FROM conversations c
         WHERE p.conversation_id = $1 AND p.user_id = $2 AND c.id = p.conversation_id
             AND p.read < least($3, c.last_number)
         RETURNING p.read",
    )
    .bind(id)
    .bind(caller.user_id)
    .bind(body.number)
    .fetch_optional(&mut *tx)
    .await?;
    let saw_calls = ringing::mark_seen(&mut tx, caller.user_id, id).await?;
    let read = if saw_calls && read.is_none() {
        let query =
            "SELECT read FROM conversation_people WHERE conversation_id = $1 AND user_id = $2";
        sqlx::query_scalar(query).bind(id).bind(caller.user_id).fetch_optional(&mut *tx).await?
    } else {
        read
    };
    if let Some(number) = read {
        news::tell(&mut tx, caller.user_id, News::Read { conversation_id: id, number }).await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Clone, Copy, Deserialize, sqlx::Type)]
#[sqlx(type_name = "text", rename_all = "snake_case")]
#[serde(rename_all = "snake_case")]
pub enum Level {
    All,
    Nothing,
}

#[derive(Deserialize)]
pub struct SetLevel {
    level: Level,
}

pub async fn set_level(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<SetLevel>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    Locked::open(&mut tx, caller, id).await?;
    sqlx::query(
        "UPDATE conversation_people SET level = $3 WHERE conversation_id = $1 AND user_id = $2",
    )
    .bind(id)
    .bind(caller.user_id)
    .bind(body.level)
    .execute(&mut *tx)
    .await?;
    news::tell(&mut tx, caller.user_id, News::Changed { conversation_id: id }).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}
