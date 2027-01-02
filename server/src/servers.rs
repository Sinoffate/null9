use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, Postgres, Transaction};
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::{Access, require_changes},
    ai,
    auth::Caller,
    away::{self, Away},
    cameras::CameraLimits,
    celebrations,
    challenges::Purpose,
    channels::{self, Channel, Group, Listed},
    error::{Error, Result, invalid},
    events::{self, Event},
    extract::{Json, Path, present},
    lockdown::{self, Lockdown},
    log::Entry,
    move_in::MoveIn,
    newcomers,
    permissions::Permissions,
    quotes, reports,
    role_limits::{Limit, Limits},
    roles::{self, Role},
    seerr,
    spacers::Spacer,
    stand_ins::{self, OwnerChange},
    text, threads,
    two_factor::{self, Change},
};

type State = axum::extract::State<App>;

#[derive(Serialize, sqlx::FromRow)]
pub struct Server {
    id: Uuid,
    name: String,
    owner_id: Uuid,
    /// The newest event at the time of reading. Live updates continue from here.
    seq: i64,
    #[sqlx(flatten)]
    screen_limits: ScreenLimits,
    /// Whether the owner lets people record calls on their own devices.
    recording_allowed: bool,
    /// How many devices outside a call may watch one share in it.
    max_viewers: i32,
    /// Older servers have none, and know no cameras.
    #[sqlx(flatten)]
    camera_limits: CameraLimits,
    /// Where members ask for films and series, or null.
    seerr_address: Option<String>,
    /// Whether messages can have previews of links. Older servers know none.
    link_previews: bool,
    /// The role that whoever makes a temporary channel holds in it, or null. Older servers know
    /// no roles that are held in one place.
    temporary_role_id: Option<Uuid>,
}

/// With the sharer, as many as a watch group holds.
const MOST_VIEWERS: i32 = 99;

/// The most that people should send when sharing a screen, to spare the owner's
/// connection. Empty means no limit. The app applies these: the media server passes
/// video on without being able to see inside it.
#[derive(Default, PartialEq, Serialize, Deserialize, sqlx::FromRow)]
#[serde(default)]
pub struct ScreenLimits {
    #[sqlx(rename = "screen_max_height")]
    pub max_height: Option<i32>,
    #[sqlx(rename = "screen_max_fps")]
    pub max_fps: Option<i32>,
    #[sqlx(rename = "screen_max_kbps")]
    pub max_kbps: Option<i32>,
}

impl ScreenLimits {
    /// What someone with these limits may send in a server with these ones.
    pub fn for_person(self, limits: &Limits) -> Self {
        Self {
            max_height: limits.lower(Limit::ShareHeight, self.max_height),
            max_fps: limits.lower(Limit::ShareFps, self.max_fps),
            max_kbps: limits.lower(Limit::ShareKbps, self.max_kbps),
        }
    }

    fn check(&self) -> Result<()> {
        // The lowest values that still give a readable picture.
        let rules = [
            ("max_height", self.max_height, 360..=8640),
            ("max_fps", self.max_fps, 5..=480),
            ("max_kbps", self.max_kbps, 250..=500_000),
        ];
        for (name, value, range) in rules {
            if value.is_some_and(|value| !range.contains(&value)) {
                let (low, high) = range.into_inner();
                return invalid(format!("{name} must be from {low} to {high}."));
            }
        }
        Ok(())
    }
}

#[derive(Serialize)]
pub struct Details {
    #[serde(flatten)]
    server: Server,
    /// What the caller may do in the server as a whole.
    permissions: Permissions,
    /// The most that the caller's roles let them do. Those of the server apply as well.
    limits: Limits,
    /// When the caller's timeout ends, if they have one.
    #[serde(with = "time::serde::rfc3339::option")]
    timed_out_until: Option<OffsetDateTime>,
    /// How many seconds the caller can only read because they are new, or null. Not a time, so
    /// that a wrong clock does no harm.
    writes_in_seconds: Option<i64>,
    roles: Vec<Role>,
    groups: Vec<Group>,
    /// Only the channels the caller can see.
    channels: Vec<Channel>,
    /// The rows between them that nobody can open.
    spacers: Vec<Spacer>,
    threads: threads::Summary,
    /// The largest file that the caller can share, or null when file sharing is off.
    max_file_bytes: Option<i64>,
    /// So that an app can tell this server from an older one, where a broad permission still
    /// includes what are its parts here.
    has_permission_parts: bool,
    /// The same for the photo wall.
    has_wall: bool,
    /// Always true, as above. Such servers pass on reactions to streams.
    has_stream_reactions: bool,
    /// The same, for videos that people watch together.
    has_videos: bool,
    /// Older servers know no tournaments.
    has_tournaments: bool,
    /// The same, for events that people plan.
    has_events: bool,
    /// The same, for streams that people plan.
    has_stream_plans: bool,
    /// Tells the app that this server knows `bulk_delete`.
    deletes_many: bool,
    /// Whether messages can be pinned here, for the same reason.
    has_pins: bool,
    /// The same for pictures that a message hides. An older server would show them.
    has_spoilers: bool,
    /// The same for the game shelf.
    has_shelf: bool,
    /// The same for shared save games.
    has_shared_worlds: bool,
    /// The same for polls.
    has_polls: bool,
    /// Whether a preview takes several roles, and a trial run says what some roles would see.
    has_role_previews: bool,
    /// Whether people can ask for players here. That also takes calls.
    has_players: bool,
    /// Whether asks for players and events can have spots.
    has_spots: bool,
    /// Whether people can vote on a game night here.
    has_game_votes: bool,
    /// So that an app can tell that groups can lie in other groups.
    has_inner_groups: bool,
    /// The same for forms of a channel.
    has_forms: bool,
    /// The same for messages that ask when people are free.
    has_free_times: bool,
    /// The same, for tasks.
    has_tasks: bool,
    /// The same, for saving a copy of a channel.
    has_copies: bool,
    /// The same, for "Something broke".
    has_incidents: bool,
    /// The same, for messages that are marked as decisions.
    has_decisions: bool,
    /// Whether this server rolls dice, in calls and in messages.
    has_dice: bool,
    /// Whether voice channels can have whiteboards.
    has_boards: bool,
    /// The same for counters.
    has_counters: bool,
    /// The same for game clubs.
    has_clubs: bool,
    /// Whether this server knows `/servers/{id}/game-news`. The host can still have it off.
    has_game_news: bool,
    /// The same for days that people want celebrated.
    has_celebrations: bool,
    /// The same for predictions.
    has_predictions: bool,
    /// The same for who picks next.
    has_picks: bool,
    /// The same for the waiting list of a full team.
    has_waiting_list: bool,
    /// The same for a stand-in of the owner.
    has_stand_ins: bool,
    /// The same for lists of shared costs. Says nothing of whether there are any.
    has_costs: bool,
    /// The same for what members can help with.
    has_can_help: bool,
    /// The same for the history of a person.
    has_history: bool,
    /// Who took over from whom, for 30 days, or null.
    owner_change: Option<OwnerChange>,
    /// Missing on servers without a quote book.
    quotes: quotes::Summary,
    /// So that an app can tell that it lists what was shared in a channel.
    has_shared_list: bool,
    /// The host's own AI, or null without a model.
    ai: Option<ai::Seen>,
    /// Whether files can be cleared here, for the same reason.
    has_clearing: bool,
    /// Where idle people's apps move to, or null when this is off.
    away: Option<Away>,
    /// The one that is on, or null.
    lockdown: Option<Lockdown>,
    /// What people have to do before they are in. Older servers ask nothing.
    newcomer_checks: newcomers::Summary,
}

#[derive(Deserialize)]
pub struct Create {
    name: String,
    /// What it starts with instead of the first two channels.
    move_in: Option<MoveIn>,
}

#[derive(Deserialize)]
pub struct Update {
    name: Option<String>,
    /// Replaces all three limits. Those left out are lifted.
    screen_limits: Option<ScreenLimits>,
    recording_allowed: Option<bool>,
    max_viewers: Option<i32>,
    link_previews: Option<bool>,
    /// Replaces both limits.
    camera_limits: Option<CameraLimits>,
    /// Left out: no change. Null: turn it off.
    #[serde(default, deserialize_with = "present")]
    away: Option<Option<away::Set>>,
    /// The same.
    #[serde(default, deserialize_with = "present")]
    seerr_address: Option<Option<String>>,
    /// The same.
    #[serde(default, deserialize_with = "present")]
    celebrations_channel_id: Option<Option<Uuid>>,
    /// The same.
    #[serde(default, deserialize_with = "present")]
    temporary_role_id: Option<Option<Uuid>>,
}

#[derive(Deserialize)]
pub struct NewOwner {
    user_id: Uuid,
    /// Empty from apps that are older than this question.
    #[serde(flatten)]
    who: Change,
}

pub async fn list(app: State, caller: Caller) -> Result<Json<Vec<Server>>> {
    let servers = sqlx::query_as(
        "SELECT s.id, s.name, s.owner_id, s.last_event AS seq,
             s.screen_max_height, s.screen_max_fps, s.screen_max_kbps, s.max_viewers,
             s.recording_allowed, s.max_cameras, s.camera_max_height, s.seerr_address,
             s.link_previews, s.temporary_role_id
         FROM servers s JOIN members m ON m.server_id = s.id
         WHERE m.user_id = $1 ORDER BY m.joined_at, s.id",
    )
    .bind(caller.user_id)
    .fetch_all(&app.db)
    .await?;
    Ok(Json(servers))
}

pub async fn create(
    app: State,
    caller: Caller,
    Json(body): Json<Create>,
) -> Result<(StatusCode, Json<Details>)> {
    let name = text::name("The server name", &body.name, 60)?;
    if body.move_in.is_some() {
        app.limits.move_in(caller.user_id)?;
    }
    let move_in = body.move_in.map(MoveIn::check).transpose()?;
    let mut tx = app.db.begin().await?;
    // Waits if the account is being deleted at this moment.
    let is_admin: bool =
        sqlx::query_scalar("SELECT is_admin FROM users WHERE id = $1 FOR KEY SHARE")
            .bind(caller.user_id)
            .fetch_one(&mut *tx)
            .await?;
    if !is_admin {
        return Err(Error::Forbidden("Only an administrator of this installation can do that."));
    }
    let id = Uuid::now_v7();
    sqlx::query("INSERT INTO servers (id, name, owner_id) VALUES ($1, $2, $3)")
        .bind(id)
        .bind(name)
        .bind(caller.user_id)
        .execute(&mut *tx)
        .await?;
    roles::insert(&mut tx, id, "everyone", 0, Permissions::DEFAULT, None).await?;
    let seq = events::emit(&mut tx, id, Event::MemberJoined(caller.user_id)).await?;
    sqlx::query("INSERT INTO members (server_id, user_id, joined_seq) VALUES ($1, $2, $3)")
        .bind(id)
        .bind(caller.user_id)
        .bind(seq)
        .execute(&mut *tx)
        .await?;
    events::wake_user(&mut tx, caller.user_id).await?;
    Entry::new("server_created").add_by(&mut tx, id, Some(caller.user_id)).await?;
    match move_in {
        Some(wanted) => {
            let access = Access::load(&mut tx, id, caller.user_id).await?;
            wanted.make(&mut tx, access).await?;
        }
        None => channels::insert_first(&mut tx, id).await?,
    }
    tx.commit().await?;
    let details = details(&app, caller.user_id, id).await?;
    Ok((StatusCode::CREATED, Json(details)))
}

pub async fn get(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Details>> {
    details(&app, caller.user_id, id).await.map(Json)
}

async fn details(app: &App, user_id: Uuid, id: Uuid) -> Result<Details> {
    let mut db = app.db.acquire().await?;
    // Read the event number first: anything that changes while the rest loads is
    // then delivered again as a live update instead of being missed.
    let server: Option<Server> = sqlx::query_as(
        "SELECT s.id, s.name, s.owner_id, s.last_event AS seq,
             s.screen_max_height, s.screen_max_fps, s.screen_max_kbps, s.max_viewers,
             s.recording_allowed, s.max_cameras, s.camera_max_height, s.seerr_address,
             s.link_previews, s.temporary_role_id
         FROM servers s JOIN members m ON m.server_id = s.id
         WHERE s.id = $1 AND m.user_id = $2",
    )
    .bind(id)
    .bind(user_id)
    .fetch_optional(&mut *db)
    .await?;
    let Some(server) = server else { return Err(newcomers::refusal(&mut db, id, user_id).await?) };
    let access = Access::load(&mut db, id, user_id).await?;
    let Listed { groups, channels, spacers } = channels::listed(&mut db, &access).await?;
    let visible: Vec<Uuid> = channels.iter().map(|c| c.id).collect();
    let threads = threads::summary(&mut db, user_id, &visible).await?;
    let max_file_bytes = app.files.as_ref().map(|store| {
        let own = access.limits.get(Limit::FileBytes);
        own.map_or(store.config.max_file_bytes, |own| own.min(store.config.max_file_bytes))
    });
    let roles = roles::all(&mut db, id).await?;
    let away = away::seen_by(&mut db, &access).await?;
    let lockdown = lockdown::seen_by(&mut db, &access).await?;
    let owner_change = stand_ins::last_change(&mut db, id).await?;
    let newcomer_checks = newcomers::summary(&mut db, id).await?;
    let quotes = quotes::summary(&mut db, &access, &visible).await?;
    Ok(Details {
        server,
        permissions: access.server,
        limits: access.limits,
        timed_out_until: access.timed_out_until,
        writes_in_seconds: access.writes_in(),
        roles,
        groups,
        channels,
        spacers,
        threads,
        max_file_bytes,
        has_permission_parts: true,
        has_wall: true,
        has_stream_reactions: true,
        has_videos: true,
        has_tournaments: true,
        has_events: true,
        has_stream_plans: true,
        deletes_many: true,
        has_pins: true,
        has_spoilers: true,
        has_shared_list: true,
        has_shelf: true,
        has_shared_worlds: true,
        has_polls: true,
        has_role_previews: true,
        has_players: app.media.is_some(),
        has_spots: true,
        has_game_votes: true,
        has_inner_groups: true,
        has_forms: true,
        has_free_times: true,
        has_tasks: true,
        has_copies: true,
        has_incidents: true,
        has_decisions: true,
        has_dice: true,
        has_boards: true,
        has_counters: true,
        has_clubs: true,
        has_game_news: true,
        has_celebrations: true,
        has_predictions: true,
        has_picks: true,
        has_waiting_list: true,
        has_stand_ins: true,
        has_costs: true,
        has_can_help: true,
        has_history: true,
        owner_change,
        quotes,
        ai: ai::seen(app),
        has_clearing: true,
        away,
        lockdown,
        newcomer_checks,
    })
}

pub async fn update(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Update>,
) -> Result<StatusCode> {
    let name = body.name.map(|n| text::name("The server name", &n, 60)).transpose()?;
    if let Some(limits) = &body.screen_limits {
        limits.check()?;
    }
    if let Some(limits) = &body.camera_limits {
        limits.check()?;
    }
    if body.max_viewers.is_some_and(|most| !(0..=MOST_VIEWERS).contains(&most)) {
        return invalid(format!("max_viewers must be from 0 to {MOST_VIEWERS}."));
    }
    let seerr_address = match body.seerr_address {
        Some(Some(typed)) => Some(Some(seerr::address(&typed)?)),
        other => other,
    };
    let mut tx = app.db.begin().await?;
    events::lock_server(&mut tx, id).await?;
    let access = Access::load(&mut tx, id, caller.user_id).await?;
    let (old_name, old_recording, old_viewers): (String, bool, i32) =
        sqlx::query_as("SELECT name, recording_allowed, max_viewers FROM servers WHERE id = $1")
            .bind(id)
            .fetch_one(&mut *tx)
            .await?;
    let old_limits: ScreenLimits = sqlx::query_as(
        "SELECT screen_max_height, screen_max_fps, screen_max_kbps FROM servers WHERE id = $1",
    )
    .bind(id)
    .fetch_one(&mut *tx)
    .await?;
    let old_camera_limits: CameraLimits =
        sqlx::query_as("SELECT max_cameras, camera_max_height FROM servers WHERE id = $1")
            .bind(id)
            .fetch_one(&mut *tx)
            .await?;
    let old_seerr: Option<String> =
        sqlx::query_scalar("SELECT seerr_address FROM servers WHERE id = $1")
            .bind(id)
            .fetch_one(&mut *tx)
            .await?;
    let old_previews: bool = sqlx::query_scalar("SELECT link_previews FROM servers WHERE id = $1")
        .bind(id)
        .fetch_one(&mut *tx)
        .await?;
    let old_temporary_role: Option<Uuid> =
        sqlx::query_scalar("SELECT temporary_role_id FROM servers WHERE id = $1")
            .bind(id)
            .fetch_one(&mut *tx)
            .await?;
    let new_temporary_role = body.temporary_role_id.filter(|role| *role != old_temporary_role);
    let recording = body.recording_allowed.unwrap_or(old_recording);

    let mut needed = Permissions::NONE;
    if name.as_ref().is_some_and(|name| *name != old_name)
        || seerr_address.as_ref().is_some_and(|address| *address != old_seerr)
        // Also when it stays the same: the answer would tell about a channel that is hidden.
        || body.celebrations_channel_id.is_some()
        || body.link_previews.is_some_and(|is_on| is_on != old_previews)
        || new_temporary_role.is_some()
    {
        needed = needed | Permissions::MANAGE_SERVER;
    }
    if body.screen_limits.as_ref().is_some_and(|limits| *limits != old_limits)
        || body.max_viewers.is_some_and(|most| most != old_viewers)
        || body.camera_limits.as_ref().is_some_and(|limits| *limits != old_camera_limits)
    {
        needed = needed | Permissions::LIMIT_SHARES;
    }
    if recording != old_recording {
        needed = needed | Permissions::SWITCH_RECORDING;
    }
    // Also when it stays the same: the answer would tell about a channel that is hidden.
    if body.away.is_some() {
        needed = needed | Permissions::SET_AWAY_CHANNEL;
    }
    let any = Permissions::MANAGE_SERVER
        | Permissions::LIMIT_SHARES
        | Permissions::SWITCH_RECORDING
        | Permissions::SET_AWAY_CHANNEL;
    require_changes(access.server, needed, any)?;
    // From then on it is given to people, so choosing it takes the same as giving it.
    if let Some(Some(role_id)) = new_temporary_role {
        roles::require_giving(&mut tx, &access, role_id).await?;
    }

    let mut entry = Entry::new("server_updated")
        .change("name", &old_name, name.as_ref().unwrap_or(&old_name))
        .change("recording_allowed", old_recording, recording);
    sqlx::query(
        "UPDATE servers SET name = coalesce($2, name), recording_allowed = $3 WHERE id = $1",
    )
    .bind(id)
    .bind(name)
    .bind(recording)
    .execute(&mut *tx)
    .await?;
    if let Some(limits) = body.screen_limits {
        entry = entry.change("screen_limits", old_limits, &limits);
        sqlx::query(
            "UPDATE servers SET screen_max_height = $2, screen_max_fps = $3, screen_max_kbps = $4
             WHERE id = $1",
        )
        .bind(id)
        .bind(limits.max_height)
        .bind(limits.max_fps)
        .bind(limits.max_kbps)
        .execute(&mut *tx)
        .await?;
    }
    if let Some(max_viewers) = body.max_viewers {
        entry = entry.change("max_viewers", old_viewers, max_viewers);
        sqlx::query("UPDATE servers SET max_viewers = $2 WHERE id = $1")
            .bind(id)
            .bind(max_viewers)
            .execute(&mut *tx)
            .await?;
    }
    if let Some(limits) = body.camera_limits {
        entry = entry.change("camera_limits", old_camera_limits, &limits);
        sqlx::query("UPDATE servers SET max_cameras = $2, camera_max_height = $3 WHERE id = $1")
            .bind(id)
            .bind(limits.max_cameras)
            .bind(limits.max_height)
            .execute(&mut *tx)
            .await?;
    }
    if let Some(address) = seerr_address {
        entry = entry.change("seerr_address", old_seerr, &address);
        sqlx::query("UPDATE servers SET seerr_address = $2 WHERE id = $1")
            .bind(id)
            .bind(address)
            .execute(&mut *tx)
            .await?;
    }
    if let Some(link_previews) = body.link_previews {
        entry = entry.change("link_previews", old_previews, link_previews);
        sqlx::query("UPDATE servers SET link_previews = $2 WHERE id = $1")
            .bind(id)
            .bind(link_previews)
            .execute(&mut *tx)
            .await?;
    }
    if let Some(role_id) = new_temporary_role {
        entry = entry.change("temporary_role_id", old_temporary_role, role_id);
        sqlx::query("UPDATE servers SET temporary_role_id = $2 WHERE id = $1")
            .bind(id)
            .bind(role_id)
            .execute(&mut *tx)
            .await?;
    }
    entry.add_if_changed(&mut tx, &access).await?;
    if let Some(away) = body.away {
        away::change(&mut tx, &access, away).await?;
    }
    if let Some(channel) = body.celebrations_channel_id {
        celebrations::set_channel(&mut tx, &access, channel).await?;
    }
    events::emit(&mut tx, id, Event::ServerUpdated).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// This takes every channel, message and file with it, so it asks who is there, as giving the
/// server away does.
pub async fn delete(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Change>,
) -> Result<StatusCode> {
    let purpose = Purpose::DeleteServer { session_id: caller.session_id, server_id: id };
    let mut tx = owner_with_proof(&app, caller, id, body, purpose).await?;
    stand_ins::require_no_way_back(&mut tx, id).await?;
    reports::before_deleting_server(&mut tx, id).await?;
    sqlx::query("DELETE FROM servers WHERE id = $1").bind(id).execute(&mut *tx).await?;
    events::wake_server(&mut tx, id).await?;
    tx.commit().await?;
    app.wake_file_removal();
    Ok(StatusCode::NO_CONTENT)
}

/// How apps deleted a server before it took the password. Deletes nothing.
pub async fn delete_without_proof(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
) -> Result<StatusCode> {
    require_owner_now(&app, caller, id).await?;
    invalid("Update Null9 to delete a server. It now asks for your password.")
}

async fn require_owner_now(app: &App, caller: Caller, id: Uuid) -> Result<()> {
    let mut db = app.db.acquire().await?;
    require_owner(&Access::load(&mut db, id, caller.user_id).await?)
}

/// Starts a change that only the owner may make, and only with proof that it is them. Locks
/// the server that `purpose` names, which has to be this one.
async fn owner_with_proof(
    app: &App,
    caller: Caller,
    id: Uuid,
    body: Change,
    purpose: Purpose,
) -> Result<Transaction<'static, Postgres>> {
    require_owner_now(app, caller, id).await?;
    let (mut tx, _) = two_factor::with_proof(app, caller, body, purpose).await?;
    // Again, because someone else may own it by now.
    require_owner(&Access::load(&mut tx, id, caller.user_id).await?)?;
    Ok(tx)
}

/// Whoever gives a server away can't take it back, so this takes the password again, and the
/// second step of an account that has one. A stolen sign-in alone is not enough.
pub async fn change_owner(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<NewOwner>,
) -> Result<StatusCode> {
    require_owner_now(&app, caller, id).await?;
    if body.who.password.is_none() && body.who.fresh_sign_in.is_none() {
        return invalid("Update Null9 to hand over a server. It now asks for your password.");
    }
    let purpose = Purpose::GiveServer { session_id: caller.session_id, server_id: id };
    let mut tx = owner_with_proof(&app, caller, id, body.who, purpose).await?;
    set_owner(&mut tx, id, body.user_id, Handover::Given(caller.user_id)).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// How a server gets another owner.
#[derive(Clone, Copy, PartialEq)]
pub enum Handover {
    /// The owner, who is named here, gives it to someone.
    Given(Uuid),
    /// The stand-in gets it from the server itself.
    SteppedIn,
    /// The old owner takes it back from them.
    TakenBack,
    /// It goes back to the old owner, because the new one deletes their account.
    Returned,
    /// On the command line. Only this goes past the way back of an old owner.
    ByHost,
}

/// The only place that changes who owns a server. Lock the server first. Fails with `NotFound`
/// if the new owner is not a member. Ends the stand-in, and refuses whatever an old owner who
/// can still take the server back has to be safe from.
pub async fn set_owner(
    db: &mut PgConnection,
    id: Uuid,
    new_owner: Uuid,
    how: Handover,
) -> Result<()> {
    Access::load(db, id, new_owner).await?;
    stand_ins::before_new_owner(db, id, new_owner, how).await?;
    let old_owner: Uuid = sqlx::query_scalar("SELECT owner_id FROM servers WHERE id = $1")
        .bind(id)
        .fetch_one(&mut *db)
        .await?;
    sqlx::query("UPDATE servers SET owner_id = $2 WHERE id = $1")
        .bind(id)
        .bind(new_owner)
        .execute(&mut *db)
        .await?;
    reports::owner_changed(db, id, new_owner).await?;
    stand_ins::after_new_owner(db, id, (old_owner, new_owner), how).await?;
    let (actor, how) = match how {
        Handover::Given(owner) => (Some(owner), None),
        Handover::SteppedIn => (None, Some("stepped_in")),
        Handover::TakenBack => (Some(new_owner), Some("taken_back")),
        Handover::Returned => (None, Some("returned")),
        Handover::ByHost => (None, Some("by_host")),
    };
    let entry = Entry::new("owner_changed").person(new_owner).detail_if("how", how);
    entry.add_by(db, id, actor).await?;
    events::emit(db, id, Event::ServerUpdated).await?;
    events::emit(db, id, Event::AccessChanged).await?;
    Ok(())
}

pub fn require_owner(access: &Access) -> Result<()> {
    if access.is_owner { Ok(()) } else { Err(Error::Forbidden("Only the owner can do that.")) }
}
