//! The devices of one person: their key packages, and how a new one is approved.

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use super::{
    DEVICES_PER_PERSON, NOT_APPROVED, News, State,
    conversations::{self, Conversation, NewGroup},
    full,
    group::{Package, check_package},
    identity, news, sent_before, server_key,
};
use crate::{
    App,
    auth::Caller,
    challenges::Purpose,
    error::{Error, Result, invalid},
    extract::{Json, Path},
    keys::Bytes,
    own_login::HandedIn,
    two_factor::{self, Change, Proof},
};

/// Unused ones that a device may leave here.
const PACKAGES: i64 = 50;

#[derive(Clone, Copy, Debug, PartialEq, sqlx::Type, Serialize, Deserialize)]
#[sqlx(type_name = "text", rename_all = "snake_case")]
#[serde(rename_all = "snake_case")]
pub enum WhoMayWrite {
    /// Others can ask.
    Ask,
    Everyone,
    /// Only those who write with the person already.
    Nobody,
}

#[derive(Clone, Copy, Debug, PartialEq, sqlx::Type, Serialize)]
#[sqlx(type_name = "text", rename_all = "snake_case")]
#[serde(rename_all = "snake_case")]
enum DeviceState {
    New,
    Waiting,
    Approved,
}

#[derive(Serialize)]
pub struct Settings {
    server_key: Bytes,
    who_may_write: WhoMayWrite,
    /// Nothing until the person has chosen.
    connect_directly: Option<bool>,
    state: DeviceState,
    own_conversation: Option<Uuid>,
    devices: Vec<Device>,
    packages_left: i64,
}

#[derive(Serialize, sqlx::FromRow)]
struct Device {
    session_id: Uuid,
    name: String,
    state: DeviceState,
}

pub async fn settings(app: State, caller: Caller) -> Result<Json<Settings>> {
    let server_key = server_key(&app)?.public().to_vec().into();
    let mut db = app.db.acquire().await?;
    let (who_may_write, connect_directly) =
        sqlx::query_as("SELECT who_may_write, connect_directly FROM users WHERE id = $1")
            .bind(caller.user_id)
            .fetch_one(&mut *db)
            .await?;
    let devices: Vec<Device> = sqlx::query_as(
        "SELECT d.session_id, s.device_name AS name, d.state FROM direct_devices d
         JOIN sessions s ON s.id = d.session_id
         WHERE d.user_id = $1 AND s.lasts_until > now() ORDER BY d.session_id",
    )
    .bind(caller.user_id)
    .fetch_all(&mut *db)
    .await?;
    let own = devices.iter().find(|device| device.session_id == caller.session_id);
    Ok(Json(Settings {
        server_key,
        who_may_write,
        connect_directly,
        state: own.map_or(DeviceState::New, |device| device.state),
        own_conversation: own_conversation(&mut db, caller.user_id).await?,
        packages_left: packages_left(&mut db, caller).await?,
        devices,
    }))
}

async fn own_conversation(db: &mut PgConnection, user: Uuid) -> Result<Option<Uuid>> {
    let found = sqlx::query_scalar(
        "SELECT c.id FROM conversations c JOIN conversation_people p ON p.conversation_id = c.id
         WHERE p.user_id = $1 AND c.kind = 'own'",
    )
    .bind(user)
    .fetch_optional(db)
    .await?;
    Ok(found)
}

async fn packages_left(db: &mut PgConnection, caller: Caller) -> Result<i64> {
    let left = sqlx::query_scalar(
        "SELECT count(*) FROM direct_key_packages
         WHERE session_id = $1 AND NOT is_last_resort AND expires_at > now() + interval '25 hours'",
    )
    .bind(caller.session_id)
    .fetch_one(db)
    .await?;
    Ok(left)
}

/// What is missing stays as it is.
#[derive(Deserialize)]
pub struct Set {
    who_may_write: Option<WhoMayWrite>,
    connect_directly: Option<bool>,
}

pub async fn change_settings(
    app: State,
    caller: Caller,
    Json(body): Json<Set>,
) -> Result<StatusCode> {
    app.limits.direct_settings(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let connected: Option<bool> =
        sqlx::query_scalar("SELECT connect_directly FROM users WHERE id = $1 FOR NO KEY UPDATE")
            .bind(caller.user_id)
            .fetch_one(&mut *tx)
            .await?;
    sqlx::query(
        "UPDATE users SET who_may_write = coalesce($2, who_may_write),
             connect_directly = coalesce($3, connect_directly) WHERE id = $1",
    )
    .bind(caller.user_id)
    .bind(body.who_may_write)
    .bind(body.connect_directly)
    .execute(&mut *tx)
    .await?;
    news::tell(&mut tx, caller.user_id, News::Device { session_id: caller.session_id }).await?;
    if body.connect_directly.is_some_and(|on| on != connected.unwrap_or(false)) {
        news::tell_direct_changed(&mut tx, caller.user_id).await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Deserialize)]
pub struct Packages {
    #[serde(default)]
    packages: Vec<Bytes>,
    last_resort: Option<Bytes>,
}

#[derive(Serialize)]
pub struct Left {
    left: i64,
}

/// Takes what others need to add this device while it is offline.
pub async fn store_key_packages(
    app: State,
    caller: Caller,
    Json(body): Json<Packages>,
) -> Result<Json<Left>> {
    server_key(&app)?;
    app.limits.new_key_packages(caller.session_id)?;
    if body.packages.len() as i64 > PACKAGES {
        return Err(full("A device can leave 50 key packages here."));
    }
    let mut checked: Vec<(Package, Bytes)> = Vec::new();
    for package in body.packages.into_iter().chain(body.last_resort.clone()) {
        checked.push((check_package(identity(caller), &package.0)?, package));
    }
    let resorts = checked.iter().filter(|(package, _)| package.is_last_resort).count();
    let last_is_one = checked.last().is_some_and(|(package, _)| package.is_last_resort);
    if resorts != usize::from(body.last_resort.is_some()) || resorts == 1 && !last_is_one {
        return invalid("Against the rules: a last resort in the wrong place.");
    }
    let Some((first, _)) = checked.first() else { return invalid("Send at least one.") };
    let device_key = first.device_key.clone();
    if checked.iter().any(|(package, _)| package.device_key != device_key) {
        return invalid("Against the rules: more than one device key.");
    }

    let mut tx = app.db.begin().await?;
    // One at a time from each device. Fails if the sign-in has just ended.
    sqlx::query_scalar::<_, i32>("SELECT 1 FROM sessions WHERE id = $1 FOR NO KEY UPDATE")
        .bind(caller.session_id)
        .fetch_one(&mut *tx)
        .await?;
    let before: Option<(Vec<u8>, DeviceState)> =
        sqlx::query_as("SELECT device_key, state FROM direct_devices WHERE session_id = $1")
            .bind(caller.session_id)
            .fetch_optional(&mut *tx)
            .await?;
    let has_other_key = before.as_ref().is_some_and(|(key, _)| *key != device_key);
    if has_other_key {
        // It lost its key, so it is another device to everyone. Nobody may go on with the old
        // one.
        for query in [
            "DELETE FROM direct_key_packages WHERE session_id = $1",
            "INSERT INTO direct_put_back (conversation_id, session_id, number)
             SELECT conversation_id, session_id, have FROM direct_members WHERE session_id = $1
             ON CONFLICT DO NOTHING",
        ] {
            sqlx::query(query).bind(caller.session_id).execute(&mut *tx).await?;
        }
    }
    let could_be_added = has_package(&mut tx, caller).await?;
    sqlx::query(
        "INSERT INTO direct_devices (session_id, user_id, device_key) VALUES ($1, $2, $3)
         ON CONFLICT (session_id) DO UPDATE SET device_key = $3,
             state = CASE WHEN direct_devices.device_key = $3 THEN direct_devices.state
                 ELSE 'new' END",
    )
    .bind(caller.session_id)
    .bind(caller.user_id)
    .bind(&device_key)
    .execute(&mut *tx)
    .await?;
    if resorts == 1 {
        sqlx::query("DELETE FROM direct_key_packages WHERE session_id = $1 AND is_last_resort")
            .bind(caller.session_id)
            .execute(&mut *tx)
            .await?;
    }
    for (package, bytes) in checked {
        let expires_at = i64::try_from(package.expires_at).ok();
        let expires_at = expires_at.and_then(|at| OffsetDateTime::from_unix_timestamp(at).ok());
        sqlx::query(
            "INSERT INTO direct_key_packages (reference, session_id, package, is_last_resort,
                 expires_at)
             VALUES ($1, $2, $3, $4, $5) ON CONFLICT DO NOTHING",
        )
        .bind(package.reference)
        .bind(caller.session_id)
        .bind(&*bytes.0)
        .bind(package.is_last_resort)
        .bind(expires_at.ok_or(Error::Invalid("Against the rules: a strange date.".into()))?)
        .execute(&mut *tx)
        .await?;
    }
    let left = packages_left(&mut tx, caller).await?;
    if left > PACKAGES {
        return Err(full("A device can leave 50 key packages here."));
    }
    if before.is_none() || has_other_key {
        news::tell(&mut tx, caller.user_id, News::Device { session_id: caller.session_id }).await?;
    } else if !could_be_added {
        // It may wait somewhere, and now it can be added.
        news::tell_everywhere(&mut tx, caller.user_id).await?;
    }
    tx.commit().await?;
    if has_other_key {
        settle_soon(&app, caller.user_id);
    }
    Ok(Json(Left { left }))
}

async fn has_package(db: &mut PgConnection, caller: Caller) -> Result<bool> {
    let query = "SELECT EXISTS (SELECT FROM direct_key_packages
         WHERE session_id = $1 AND expires_at > now() + interval '25 hours')";
    Ok(sqlx::query_scalar(query).bind(caller.session_id).fetch_one(db).await?)
}

/// Goes through all conversations of this person, without making them wait. If this is cut
/// short, the regular look finishes it, and nobody can write before that.
fn settle_soon(app: &App, user: Uuid) {
    let app = app.clone();
    tokio::spawn(async move {
        let Some(server) = app.keys.server.clone() else { return };
        if let Err(error) = super::upkeep::settle_all(&app.db, &server, Some(user)).await {
            tracing::warn!(?error, "could not put a device back, trying again soon");
        }
    });
}

async fn has_approved(db: &mut PgConnection, user: Uuid) -> Result<bool> {
    let query = "SELECT EXISTS (SELECT FROM direct_devices d JOIN sessions s ON s.id = d.session_id
         WHERE d.user_id = $1 AND d.state = 'approved' AND s.lasts_until > now())";
    Ok(sqlx::query_scalar(query).bind(user).fetch_one(db).await?)
}

/// Changes the state of a device. Returns false if it was not in `from`.
async fn change(
    db: &mut PgConnection,
    user: Uuid,
    session_id: Uuid,
    from: DeviceState,
    to: DeviceState,
) -> Result<bool> {
    let changed = sqlx::query(
        "UPDATE direct_devices SET state = $4
         WHERE session_id = $1 AND user_id = $2 AND state = $3",
    )
    .bind(session_id)
    .bind(user)
    .bind(from)
    .bind(to)
    .execute(&mut *db)
    .await?;
    if changed.rows_affected() == 0 {
        return Ok(false);
    }
    news::tell(db, user, News::Device { session_id }).await?;
    Ok(true)
}

/// This device wants one that is approved to let it in.
pub async fn ask(app: State, caller: Caller) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    two_factor::hold(&mut tx, caller.user_id).await?;
    let state = state_of(&mut tx, caller.user_id, caller.session_id).await?.ok_or(NOT_APPROVED)?;
    if state == DeviceState::New {
        if !has_approved(&mut tx, caller.user_id).await? {
            return Err(Error::Conflict("There is no other device that could approve this one."));
        }
        let to = DeviceState::Waiting;
        change(&mut tx, caller.user_id, caller.session_id, state, to).await?;
        if let Some(id) = own_conversation(&mut tx, caller.user_id).await? {
            news::tell_all(&mut tx, id, News::Changed { conversation_id: id }).await?;
        }
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

async fn state_of(db: &mut PgConnection, user: Uuid, session: Uuid) -> Result<Option<DeviceState>> {
    let state = sqlx::query_scalar(
        "SELECT state FROM direct_devices WHERE session_id = $1 AND user_id = $2",
    )
    .bind(session)
    .bind(user)
    .fetch_optional(db)
    .await?;
    Ok(state)
}

/// A device that is approved vouches for one that is in the person's own group. The person has
/// compared a code on both. Only from now on is the new one handed out to others.
pub async fn approve(app: State, caller: Caller, Path(session): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    two_factor::hold(&mut tx, caller.user_id).await?;
    let own = state_of(&mut tx, caller.user_id, caller.session_id).await?;
    if own != Some(DeviceState::Approved) {
        return Err(NOT_APPROVED);
    }
    let state = state_of(&mut tx, caller.user_id, session).await?.ok_or(Error::NotFound)?;
    if state == DeviceState::Approved {
        return Ok(StatusCode::NO_CONTENT);
    }
    // One that has to be put back is there with a key that it doesn't have any more.
    let (is_in_group, approved): (bool, i64) = sqlx::query_as(concat!(
        "SELECT EXISTS (SELECT FROM direct_members m JOIN conversations c
                 ON c.id = m.conversation_id AND c.kind = 'own'
                 JOIN direct_groups g ON g.conversation_id = c.id
                 WHERE m.session_id = $1 AND m.user_id = $2 AND NOT m.is_going AND NOT ",
        is_put_back!(),
        "),
             (SELECT count(*) FROM direct_devices d JOIN sessions s ON s.id = d.session_id
                 WHERE d.user_id = $2 AND d.state = 'approved' AND s.lasts_until > now())"
    ))
    .bind(session)
    .bind(caller.user_id)
    .fetch_one(&mut *tx)
    .await?;
    if !is_in_group || state != DeviceState::Waiting {
        return Err(Error::Conflict("Add that device to your own group first."));
    }
    if approved >= DEVICES_PER_PERSON as i64 {
        return Err(full("You can have 10 devices for private messages. Sign one out first."));
    }
    change(&mut tx, caller.user_id, session, state, DeviceState::Approved).await?;
    news::tell_everywhere(&mut tx, caller.user_id).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Deserialize)]
pub struct Start {
    group: NewGroup,
    nonce: Uuid,
    /// The person has none of their approved devices at hand.
    #[serde(default)]
    start_over: bool,
    password: Option<String>,
    fresh_sign_in: Option<HandedIn>,
    #[serde(flatten)]
    proof: Proof,
}

/// What this device got when it sent the same thing before.
async fn started_before(
    db: &mut PgConnection,
    caller: Caller,
    nonce: Uuid,
) -> Result<Option<(StatusCode, Json<Conversation>)>> {
    let Some((id, _)) = sent_before(db, caller, nonce).await? else { return Ok(None) };
    Ok(Some((StatusCode::OK, Json(conversations::load_one(db, caller, id).await?))))
}

/// Makes the own group of a person, with this device alone in it. That approves it.
pub async fn start(
    app: State,
    caller: Caller,
    Json(body): Json<Start>,
) -> Result<(StatusCode, Json<Conversation>)> {
    server_key(&app)?;
    app.limits.direct_commit(caller.session_id)?;
    // Before the second step, because its code works only once.
    let mut tx = app.db.begin().await?;
    if let Some(done) = started_before(&mut tx, caller, body.nonce).await? {
        return Ok(done);
    }
    tx.rollback().await?;
    let mut tx = if body.start_over {
        let Start { password, fresh_sign_in, proof, .. } = body;
        let change = Change { password, fresh_sign_in, proof };
        let purpose = Purpose::StartOver(caller.session_id);
        let (tx, _) = two_factor::with_proof(&app, caller, change, purpose).await?;
        app.limits.start_over(caller.user_id)?;
        tx
    } else {
        let mut tx = app.db.begin().await?;
        two_factor::hold(&mut tx, caller.user_id).await?;
        tx
    };
    // Again, in case the same request came twice at once.
    if let Some(done) = started_before(&mut tx, caller, body.nonce).await? {
        return Ok(done);
    }
    state_of(&mut tx, caller.user_id, caller.session_id).await?.ok_or(NOT_APPROVED)?;
    let had_others = has_approved(&mut tx, caller.user_id).await?;
    if had_others && !body.start_over {
        return Err(Error::Conflict("Another device of yours can approve this one."));
    }
    if let Some(old) = own_conversation(&mut tx, caller.user_id).await? {
        news::tell_all(&mut tx, old, News::Changed { conversation_id: old }).await?;
        sqlx::query("DELETE FROM conversations WHERE id = $1").bind(old).execute(&mut *tx).await?;
    }
    let devices: Vec<Uuid> = sqlx::query_scalar(
        "UPDATE direct_devices SET state = CASE WHEN session_id = $2 THEN 'approved' ELSE 'new' END
         WHERE user_id = $1 RETURNING session_id",
    )
    .bind(caller.user_id)
    .bind(caller.session_id)
    .fetch_all(&mut *tx)
    .await?;
    for session_id in devices {
        news::tell(&mut tx, caller.user_id, News::Device { session_id }).await?;
    }
    let id = Uuid::now_v7();
    sqlx::query("INSERT INTO conversations (id, kind) VALUES ($1, 'own')")
        .bind(id)
        .execute(&mut *tx)
        .await?;
    conversations::join(&mut tx, caller, id, &[(caller.user_id, true)]).await?;
    let (rules, people) = (null9_call_keys::direct::Kind::Own(caller.user_id), [caller.user_id]);
    let (group, nonce) = (&body.group, body.nonce);
    conversations::begin(&app, &mut tx, caller, id, rules, &people, group, nonce, None).await?;
    if had_others {
        let news = News::StartedOver { session_id: caller.session_id };
        news::tell(&mut tx, caller.user_id, news).await?;
    }
    news::tell_everywhere(&mut tx, caller.user_id).await?;
    let conversation = conversations::load_one(&mut tx, caller, id).await?;
    tx.commit().await?;
    app.wake_file_removal();
    Ok((StatusCode::CREATED, Json(conversation)))
}
