//! A stand-in gets a server if its owner is away for long. See `docs/stepping-in.md`.
//!
//! Every doubt counts for the owner. Nothing here asks for the date or the time: the server
//! counts hours in which it ran, and never keeps when the owner was last there.

use std::time::Duration;

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, PgPool};
use tokio::time::sleep;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::{self, Caller},
    challenges::Purpose,
    error::{Error, Result, invalid},
    events::{self, Event, Personal},
    extract::{Json, Path},
    log::Entry,
    permissions::Permissions,
    servers::{self, Handover},
    two_factor::{self, Change},
};

type State = axum::extract::State<App>;

const HOUR: Duration = Duration::from_secs(60 * 60);
const HOURS: i32 = 24;
/// What an owner can choose from.
const WAITS: [i32; 3] = [30, 60, 90];
/// How long a question waits for its answer.
const QUESTION_DAYS: i32 = 14;
/// From the press until the server changes hands.
const STEPPING_DAYS: i32 = 14;
/// How often a phone tells the owner that they run.
const NOTICE_EVERY_DAYS: i32 = 3;
/// How long the old owner can take the server back, and everyone reads who has it now.
const WAY_BACK_DAYS: i32 = 30;

const NOT_YET: Error = Error::Refused(
    StatusCode::CONFLICT,
    "not_yet",
    "Not yet. You can step in once the owner was away for long enough.",
);
const NEEDS_SECOND_STEP: Error = Error::Refused(
    StatusCode::CONFLICT,
    "second_step_first",
    "A stand-in needs a second step at sign-in. Turn one on in the settings first.",
);
const WAY_BACK: Error = Error::Refused(
    StatusCode::CONFLICT,
    "way_back",
    "The owner from before can still take this server back. Until then, nobody can remove them, \
     delete the server, give it to someone else or pick a stand-in.",
);

#[derive(Clone, Copy, Debug, PartialEq, Serialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
enum Phase {
    Asked,
    Waiting,
    Stepping,
}

/// How a try to step in ended, other than with a new owner.
#[derive(Clone, Copy, PartialEq, Serialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
enum Ended {
    OwnerIsBack,
    /// By the stand-in.
    CalledOff,
    /// The data may be from another time.
    StartedAnew,
}

#[derive(sqlx::FromRow)]
struct Row {
    server_id: Uuid,
    owner_id: Uuid,
    stand_in_id: Uuid,
    phase: Phase,
    days: i32,
    hours: i32,
}

/// Lock the server before, or it may have changed by the time it is used.
async fn find(db: &mut PgConnection, server_id: Uuid) -> Result<Option<Row>> {
    let query = "SELECT server_id, owner_id, stand_in_id, phase, days, hours FROM stand_ins
         WHERE server_id = $1";
    Ok(sqlx::query_as(query).bind(server_id).fetch_optional(db).await?)
}

/// The count can be up to an hour ahead, because an hour may have begun before the phase did.
/// So one more has to pass.
fn is_over(hours: i32, days: i32) -> bool {
    hours > days * HOURS
}

/// 1 on the last day.
fn days_left(hours: i32, days: i32) -> i32 {
    (((days + 1) * HOURS - hours) / HOURS).clamp(1, days)
}

/// The same for a phone, where the number changes only on the days with a notice.
fn notice_days_left(hours: i32) -> i32 {
    match days_left(hours, STEPPING_DAYS) {
        1 => 1,
        left => STEPPING_DAYS - (STEPPING_DAYS - left) / NOTICE_EVERY_DAYS * NOTICE_EVERY_DAYS,
    }
}

async fn tell(db: &mut PgConnection, server_id: Uuid, people: &[Uuid]) -> Result<()> {
    for person in people {
        events::tell_person(db, *person, Personal::StandInsChanged { server_id }).await?;
    }
    Ok(())
}

/// Tells both, and the administrators too, for what happens while the last days run.
async fn tell_all(db: &mut PgConnection, row: &Row) -> Result<()> {
    let members: Vec<Uuid> = sqlx::query_scalar("SELECT user_id FROM members WHERE server_id = $1")
        .bind(row.server_id)
        .fetch_all(&mut *db)
        .await?;
    let mut people = vec![row.owner_id, row.stand_in_id];
    for (id, access) in Access::find_all(db, row.server_id, &members).await? {
        if !people.contains(&id) && is_administrator(&access) {
            people.push(id);
        }
    }
    tell(db, row.server_id, &people).await
}

fn is_administrator(access: &Access) -> bool {
    access.server.contains(Permissions::ADMINISTRATOR)
}

// Signs of the owner.

/// Notes a sign of this person for every server that they own. Nothing else sets a count to
/// zero, and only these call it:
///
/// - a finished sign-in, and every step that took the password or a fresh sign-in
/// - sending a message in a channel, and joining a call
/// - `POST /me/here`, when someone uses the app
///
/// Hold no connection and no lock before, because this locks servers.
pub async fn owner_is_here(db: &PgPool, user_id: Uuid) -> Result<()> {
    let servers: Vec<Uuid> = sqlx::query_scalar(
        "SELECT server_id FROM stand_ins
         WHERE owner_id = $1 AND phase <> 'asked' AND (hours > 0 OR phase = 'stepping')
         ORDER BY server_id",
    )
    .bind(user_id)
    .fetch_all(db)
    .await?;
    for server_id in servers {
        let mut tx = db.begin().await?;
        match events::lock_server(&mut tx, server_id).await {
            // It was deleted just now.
            Err(Error::NotFound) => continue,
            other => other?,
        }
        // It may have changed hands in this moment. Then there is the way back.
        let row = find(&mut tx, server_id).await?;
        let Some(row) = row.filter(|row| row.owner_id == user_id) else { continue };
        match row.phase {
            Phase::Asked => continue,
            Phase::Waiting => {
                sqlx::query("UPDATE stand_ins SET hours = 0 WHERE server_id = $1")
                    .bind(server_id)
                    .execute(&mut *tx)
                    .await?;
            }
            Phase::Stepping => call_off(&mut tx, &row, Ended::OwnerIsBack, None).await?,
        }
        tx.commit().await?;
    }
    Ok(())
}

/// Someone used the app: its window is in front, and they pressed, clicked or touched something.
pub async fn here(app: State, caller: Caller) -> Result<StatusCode> {
    sqlx::query("UPDATE sessions SET says_here = true WHERE id = $1 AND NOT says_here")
        .bind(caller.session_id)
        .execute(&app.db)
        .await?;
    owner_is_here(&app.db, caller.user_id).await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Back to waiting, from zero.
async fn call_off(db: &mut PgConnection, row: &Row, why: Ended, actor: Option<Uuid>) -> Result<()> {
    sqlx::query(
        "UPDATE stand_ins SET phase = 'waiting', hours = 0, ended = $2, owner_saw = false,
             stand_in_saw = $3, is_untold = false
         WHERE server_id = $1",
    )
    .bind(row.server_id)
    .bind(why)
    .bind(actor == Some(row.stand_in_id))
    .execute(&mut *db)
    .await?;
    note_called_off(db, row, why, actor).await
}

async fn note_called_off(
    db: &mut PgConnection,
    row: &Row,
    why: Ended,
    actor: Option<Uuid>,
) -> Result<()> {
    Entry::new("step_in_called_off")
        .person(row.stand_in_id)
        .detail("why", why)
        .add_by(db, row.server_id, actor)
        .await?;
    tell_all(db, row).await
}

// Counting.

/// Counts every hour in which the server runs, for ever. Runs only on a machine whose door is
/// open.
pub async fn watch(app: App) {
    every_hour(|| async {
        if let Err(error) = an_hour_passed(&app.db).await {
            tracing::warn!(?error, "could not count an hour for stand-ins");
        }
    })
    .await;
}

/// Calls `work` after each full hour. `sleep` goes by a clock that only runs forward, and that
/// nobody can set. An hour that was cut off by a restart is lost.
async fn every_hour<Work: Future<Output = ()>>(mut work: impl FnMut() -> Work) {
    loop {
        sleep(HOUR).await;
        work().await;
    }
}

/// Says what `stand_ins_start_anew` called off before the server could. For the start.
pub async fn tell_what_started_anew(app: App) {
    while let Err(error) = tell_started_anew(&app.db).await {
        tracing::warn!(?error, "could not tell that stepping in starts anew, trying again");
        sleep(Duration::from_secs(60)).await;
    }
}

async fn tell_started_anew(db: &PgPool) -> Result<()> {
    let query = "SELECT server_id FROM stand_ins WHERE is_untold ORDER BY server_id";
    let servers: Vec<Uuid> = sqlx::query_scalar(query).fetch_all(db).await?;
    for server_id in servers {
        let mut tx = db.begin().await?;
        match events::lock_server(&mut tx, server_id).await {
            Err(Error::NotFound) => continue,
            other => other?,
        }
        let told = "UPDATE stand_ins SET is_untold = false WHERE server_id = $1 AND is_untold";
        let told = sqlx::query(told).bind(server_id).execute(&mut *tx).await?;
        let Some(row) = find(&mut tx, server_id).await? else { continue };
        if told.rows_affected() == 1 {
            note_called_off(&mut tx, &row, Ended::StartedAnew, None).await?;
        }
        tx.commit().await?;
    }
    Ok(())
}

/// Adds an hour to every count, and does what is due then. Only public for tests.
pub async fn an_hour_passed(db: &PgPool) -> Result<()> {
    let servers: Vec<Uuid> = sqlx::query_scalar(
        "SELECT server_id FROM stand_ins UNION SELECT server_id FROM owner_changes ORDER BY 1",
    )
    .fetch_all(db)
    .await?;
    for server_id in servers {
        // One that fails must not hold up the others. It waits an hour longer.
        if let Err(error) = an_hour_passed_in(db, server_id).await {
            tracing::warn!(%server_id, ?error, "could not count an hour for a stand-in");
        }
    }
    Ok(())
}

async fn an_hour_passed_in(db: &PgPool, server_id: Uuid) -> Result<()> {
    let mut tx = db.begin().await?;
    match events::lock_server(&mut tx, server_id).await {
        Err(Error::NotFound) => return Ok(()),
        other => other?,
    }
    // Before a change of owner can begin anew below.
    let change: Option<(Uuid, Uuid, i32)> = sqlx::query_as(
        "UPDATE owner_changes SET hours = hours + 1 WHERE server_id = $1
         RETURNING old_owner_id, new_owner_id, hours",
    )
    .bind(server_id)
    .fetch_optional(&mut *tx)
    .await?;
    if let Some((old, new, hours)) = change
        && is_over(hours, WAY_BACK_DAYS)
    {
        forget_change(&mut tx, server_id, &[old, new]).await?;
    }
    sqlx::query("UPDATE stand_ins SET hours = hours + 1 WHERE server_id = $1")
        .bind(server_id)
        .execute(&mut *tx)
        .await?;
    if let Some(row) = find(&mut tx, server_id).await? {
        match row.phase {
            Phase::Asked if is_over(row.hours, QUESTION_DAYS) => {
                end(&mut tx, &row, "no_answer", None).await?;
            }
            Phase::Stepping if is_over(row.hours, STEPPING_DAYS) => {
                if may_follow(&mut tx, &row).await? {
                    let how = Handover::SteppedIn;
                    servers::set_owner(&mut tx, server_id, row.stand_in_id, how).await?;
                }
            }
            Phase::Stepping
                if days_left(row.hours, STEPPING_DAYS)
                    != days_left(row.hours - 1, STEPPING_DAYS) =>
            {
                tell_all(&mut tx, &row).await?;
            }
            _ => {}
        }
    }
    tx.commit().await?;
    Ok(())
}

/// Looks again at everything, at the moment when the server changes hands. Whatever is missing
/// can come back, so it waits for that.
async fn may_follow(db: &mut PgConnection, row: &Row) -> Result<bool> {
    let owner_id: Uuid = sqlx::query_scalar("SELECT owner_id FROM servers WHERE id = $1")
        .bind(row.server_id)
        .fetch_one(&mut *db)
        .await?;
    let access = Access::find(db, row.server_id, row.stand_in_id).await?;
    if owner_id != row.owner_id || access.is_none_or(|access| access.timed_out_until.is_some()) {
        return Ok(false);
    }
    // Until this is over, they can't turn off their second step.
    two_factor::hold(db, row.stand_in_id).await?;
    Ok(two_factor::is_on(db, row.stand_in_id).await?
        && auth::is_signed_in(db, row.stand_in_id).await?)
}

// What the owner and the stand-in do.

#[derive(Deserialize)]
pub struct Pick {
    user_id: Uuid,
    /// How long the owner has to be away.
    days: i32,
    #[serde(flatten)]
    who: Change,
}

/// Whether the caller can ask this member now.
async fn check_pick(db: &mut PgConnection, caller: Caller, id: Uuid, user_id: Uuid) -> Result<()> {
    servers::require_owner(&Access::load(db, id, caller.user_id).await?)?;
    if user_id == caller.user_id {
        return invalid("Pick someone else.");
    }
    require_no_way_back(db, id).await?;
    // Only an account can be a member.
    Access::load(db, id, user_id).await?;
    if find(db, id).await?.is_some() {
        return Err(Error::Conflict("End it with the stand-in until now first."));
    }
    Ok(())
}

/// The owner asks a member.
pub async fn pick(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Pick>,
) -> Result<StatusCode> {
    if !WAITS.contains(&body.days) {
        return invalid("The days must be 30, 60 or 90.");
    }
    let mut db = app.db.acquire().await?;
    check_pick(&mut db, caller, id, body.user_id).await?;
    let says_here: bool = sqlx::query_scalar("SELECT says_here FROM sessions WHERE id = $1")
        .bind(caller.session_id)
        .fetch_one(&mut *db)
        .await?;
    drop(db);
    if !says_here {
        return Err(Error::Refused(
            StatusCode::CONFLICT,
            "app_too_old",
            "This app can't tell yet that you are there. Update Null9 first.",
        ));
    }
    app.limits.stand_in_question(caller.user_id)?;
    let asked = async {
        let purpose = Purpose::PickStandIn { session_id: caller.session_id, server_id: id };
        let (mut tx, _) = two_factor::with_proof(&app, caller, body.who, purpose).await?;
        check_pick(&mut tx, caller, id, body.user_id).await?;
        sqlx::query(
            "INSERT INTO stand_ins (server_id, owner_id, stand_in_id, phase, days)
             VALUES ($1, $2, $3, 'asked', $4)",
        )
        .bind(id)
        .bind(caller.user_id)
        .bind(body.user_id)
        .bind(body.days)
        .execute(&mut *tx)
        .await?;
        let entry = Entry::new("stand_in_asked").person(body.user_id);
        entry.add_by(&mut tx, id, Some(caller.user_id)).await?;
        tell(&mut tx, id, &[caller.user_id, body.user_id]).await?;
        tx.commit().await?;
        Ok(StatusCode::NO_CONTENT)
    };
    // Only questions that were asked count. Wrong passwords have a limit of their own.
    asked.await.inspect_err(|_| app.limits.stand_in_question_unasked(caller.user_id))
}

/// The row, if the caller is the stand-in in it or was asked to be.
async fn of_stand_in(db: &mut PgConnection, caller: Caller, id: Uuid) -> Result<Row> {
    let row = find(db, id).await?.filter(|row| row.stand_in_id == caller.user_id);
    row.ok_or(Error::NotFound)
}

async fn require_second_step(db: &mut PgConnection, caller: Caller) -> Result<()> {
    if two_factor::is_on(db, caller.user_id).await? { Ok(()) } else { Err(NEEDS_SECOND_STEP) }
}

async fn check_accept(db: &mut PgConnection, caller: Caller, id: Uuid) -> Result<Row> {
    let row = of_stand_in(db, caller, id).await?;
    if row.phase != Phase::Asked {
        return Err(Error::Conflict("You said yes already."));
    }
    require_second_step(db, caller).await?;
    Ok(row)
}

/// The member says yes.
pub async fn accept(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Change>,
) -> Result<StatusCode> {
    check_accept(&mut *app.db.acquire().await?, caller, id).await?;
    let purpose = Purpose::AcceptStandIn { session_id: caller.session_id, server_id: id };
    let (mut tx, _) = two_factor::with_proof(&app, caller, body, purpose).await?;
    let row = check_accept(&mut tx, caller, id).await?;
    sqlx::query("UPDATE stand_ins SET phase = 'waiting', hours = 0 WHERE server_id = $1")
        .bind(id)
        .execute(&mut *tx)
        .await?;
    let entry = Entry::new("stand_in_accepted").person(caller.user_id);
    entry.add_by(&mut tx, id, Some(caller.user_id)).await?;
    tell(&mut tx, id, &[row.owner_id, row.stand_in_id]).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Either of them ends it, or says no. Without a password, because this takes nothing from
/// anyone.
pub async fn remove(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    events::lock_server(&mut tx, id).await?;
    let row = find(&mut tx, id).await?;
    let row = row.filter(|row| [row.owner_id, row.stand_in_id].contains(&caller.user_id));
    let row = row.ok_or(Error::NotFound)?;
    let why = match (row.phase, caller.user_id == row.owner_id) {
        (_, true) => "by_owner",
        (Phase::Asked, false) => "declined",
        (_, false) => "by_stand_in",
    };
    end(&mut tx, &row, why, Some(caller.user_id)).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// `actor` is empty for what the server does by itself.
async fn end(db: &mut PgConnection, row: &Row, why: &str, actor: Option<Uuid>) -> Result<()> {
    sqlx::query("DELETE FROM stand_ins WHERE server_id = $1")
        .bind(row.server_id)
        .execute(&mut *db)
        .await?;
    Entry::new("stand_in_ended")
        .person(row.stand_in_id)
        .detail("why", why)
        .add_by(db, row.server_id, actor)
        .await?;
    match row.phase {
        Phase::Stepping => tell_all(db, row).await,
        _ => tell(db, row.server_id, &[row.owner_id, row.stand_in_id]).await,
    }
}

/// Says "not yet" without a number.
async fn check_step_in(db: &mut PgConnection, caller: Caller, id: Uuid) -> Result<Row> {
    let row = of_stand_in(db, caller, id).await?;
    match row.phase {
        Phase::Stepping => return Err(Error::Conflict("The last days run already.")),
        Phase::Waiting if is_over(row.hours, row.days) => {}
        _ => return Err(NOT_YET),
    }
    require_second_step(db, caller).await?;
    Ok(row)
}

/// The stand-in presses the button, and the last days begin.
pub async fn step_in(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Change>,
) -> Result<StatusCode> {
    check_step_in(&mut *app.db.acquire().await?, caller, id).await?;
    let purpose = Purpose::StepIn { session_id: caller.session_id, server_id: id };
    let (mut tx, _) = two_factor::with_proof(&app, caller, body, purpose).await?;
    let row = check_step_in(&mut tx, caller, id).await?;
    sqlx::query(
        "UPDATE stand_ins SET phase = 'stepping', hours = 0, ended = NULL, owner_saw = true,
             stand_in_saw = true
         WHERE server_id = $1",
    )
    .bind(id)
    .execute(&mut *tx)
    .await?;
    let entry = Entry::new("step_in_started").person(caller.user_id);
    entry.add_by(&mut tx, id, Some(caller.user_id)).await?;
    tell_all(&mut tx, &row).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// The stand-in calls it off. A sign of the owner does the same, so they need no button.
pub async fn stop_stepping_in(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    events::lock_server(&mut tx, id).await?;
    let row = of_stand_in(&mut tx, caller, id).await?;
    if row.phase != Phase::Stepping {
        return Err(Error::NotFound);
    }
    call_off(&mut tx, &row, Ended::CalledOff, Some(caller.user_id)).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Whoever this is news for has read it. For the owner, it also says that the stand-in is still
/// right.
pub async fn seen(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    events::lock_server(&mut tx, id).await?;
    let mut changed = 0;
    for query in [
        "UPDATE stand_ins SET owner_saw = true, ask_again = false
         WHERE server_id = $1 AND owner_id = $2",
        "UPDATE stand_ins SET stand_in_saw = true WHERE server_id = $1 AND stand_in_id = $2",
        "UPDATE owner_changes SET old_owner_saw = true
         WHERE server_id = $1 AND old_owner_id = $2",
        "UPDATE owner_changes SET new_owner_saw = true
         WHERE server_id = $1 AND new_owner_id = $2",
    ] {
        let done = sqlx::query(query).bind(id).bind(caller.user_id).execute(&mut *tx).await?;
        changed += done.rows_affected();
    }
    if changed == 0 {
        return Err(Error::NotFound);
    }
    // Their other devices.
    tell(&mut tx, id, &[caller.user_id]).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

// The way back.

/// Who can still take this server back.
pub async fn way_back(db: &mut PgConnection, server_id: Uuid) -> Result<Option<Uuid>> {
    let query = "SELECT way_back_id FROM owner_changes WHERE server_id = $1 AND NOT by_host";
    Ok(sqlx::query_scalar(query).bind(server_id).fetch_optional(db).await?.flatten())
}

/// For everything that would take the way back from the old owner. Lock the server first.
pub async fn require_no_way_back(db: &mut PgConnection, server_id: Uuid) -> Result<()> {
    if way_back(db, server_id).await?.is_none() { Ok(()) } else { Err(WAY_BACK) }
}

/// Whether the person owns a server that nobody would get if they went.
pub async fn owns_without_way_back(db: &mut PgConnection, user_id: Uuid) -> Result<bool> {
    let query = "SELECT EXISTS (SELECT FROM servers s WHERE owner_id = $1 AND NOT EXISTS (
         SELECT FROM owner_changes c WHERE c.server_id = s.id AND NOT c.by_host))";
    Ok(sqlx::query_scalar(query).bind(user_id).fetch_one(db).await?)
}

/// The old owner takes the server back. This asks for no permission there, because the new one
/// could have taken it from them.
pub async fn take_back(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Change>,
) -> Result<StatusCode> {
    const NO_WAY: Error = Error::NotFound;
    let mut db = app.db.acquire().await?;
    way_back(&mut db, id).await?.filter(|old| *old == caller.user_id).ok_or(NO_WAY)?;
    drop(db);
    let purpose = Purpose::TakeBack { session_id: caller.session_id, server_id: id };
    let (mut tx, _) = two_factor::with_proof(&app, caller, body, purpose).await?;
    way_back(&mut tx, id).await?.filter(|old| *old == caller.user_id).ok_or(NO_WAY)?;
    servers::set_owner(&mut tx, id, caller.user_id, Handover::TakenBack).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

async fn forget_change(db: &mut PgConnection, server_id: Uuid, people: &[Uuid]) -> Result<()> {
    sqlx::query("DELETE FROM owner_changes WHERE server_id = $1")
        .bind(server_id)
        .execute(&mut *db)
        .await?;
    // The line for everyone goes too.
    events::emit(db, server_id, Event::ServerUpdated).await?;
    tell(db, server_id, people).await
}

/// Only for `servers::set_owner`, before it changes the owner. Ends the stand-in, and refuses
/// whatever would take the way back from the old owner. Only the host goes past that.
pub async fn before_new_owner(
    db: &mut PgConnection,
    server_id: Uuid,
    new_owner: Uuid,
    how: Handover,
) -> Result<()> {
    if let Some(old_owner) = way_back(db, server_id).await?
        && old_owner != new_owner
        && how != Handover::ByHost
    {
        return Err(WAY_BACK);
    }
    if let Some(row) = find(db, server_id).await? {
        let why = if how == Handover::SteppedIn { "stepped_in" } else { "new_owner" };
        end(db, &row, why, None).await?;
    }
    let people: Option<(Uuid, Uuid)> = sqlx::query_as(
        "DELETE FROM owner_changes WHERE server_id = $1 RETURNING old_owner_id, new_owner_id",
    )
    .bind(server_id)
    .fetch_optional(&mut *db)
    .await?;
    match people {
        Some((old, new)) => tell(db, server_id, &[old, new]).await,
        None => Ok(()),
    }
}

/// The same, after it. Everyone is told who took over from whom.
pub async fn after_new_owner(
    db: &mut PgConnection,
    server_id: Uuid,
    (old, new): (Uuid, Uuid),
    how: Handover,
) -> Result<()> {
    if !matches!(how, Handover::SteppedIn | Handover::ByHost) || old == new {
        return Ok(());
    }
    sqlx::query(
        "INSERT INTO owner_changes (server_id, old_owner_id, new_owner_id, by_host)
         VALUES ($1, $2, $3, $4)",
    )
    .bind(server_id)
    .bind(old)
    .bind(new)
    .bind(how == Handover::ByHost)
    .execute(&mut *db)
    .await?;
    tell(db, server_id, &[old, new]).await
}

/// Why someone stops being a member.
#[derive(Clone, Copy, PartialEq)]
pub enum Going {
    /// They leave, or their account is deleted.
    Leaves,
    /// Someone else kicks or bans them.
    Removed,
}

/// Only for `members::remove_member`, before it removes them.
pub async fn member_goes(
    db: &mut PgConnection,
    server_id: Uuid,
    user_id: Uuid,
    why: Going,
) -> Result<()> {
    if way_back(db, server_id).await? == Some(user_id) {
        if why == Going::Removed {
            return Err(WAY_BACK);
        }
        let owner: Uuid = sqlx::query_scalar("SELECT owner_id FROM servers WHERE id = $1")
            .bind(server_id)
            .fetch_one(&mut *db)
            .await?;
        Entry::new("way_back_ended").person(user_id).add_by(db, server_id, None).await?;
        forget_change(db, server_id, &[owner, user_id]).await?;
    }
    if let Some(row) = find(db, server_id).await?
        && row.stand_in_id == user_id
    {
        end(db, &row, "not_a_member", None).await?;
    }
    Ok(())
}

// What people can read.

#[derive(Clone, Serialize, sqlx::FromRow)]
pub struct Person {
    id: Uuid,
    username: String,
    display_name: String,
}

async fn person(db: &mut PgConnection, id: Uuid) -> Result<Person> {
    let query = "SELECT id, username, display_name FROM users WHERE id = $1";
    Ok(sqlx::query_as(query).bind(id).fetch_one(db).await?)
}

/// For everyone on the server: who took over from whom.
#[derive(Serialize)]
pub struct OwnerChange {
    old_owner: Person,
    new_owner: Person,
    /// On the command line. Otherwise a stand-in stepped in.
    by_host: bool,
}

pub async fn last_change(db: &mut PgConnection, server_id: Uuid) -> Result<Option<OwnerChange>> {
    let found: Option<(Uuid, Uuid, bool)> = sqlx::query_as(
        "SELECT old_owner_id, new_owner_id, by_host FROM owner_changes WHERE server_id = $1",
    )
    .bind(server_id)
    .fetch_optional(&mut *db)
    .await?;
    let Some((old, new, by_host)) = found else { return Ok(None) };
    let (old_owner, new_owner) = (person(db, old).await?, person(db, new).await?);
    Ok(Some(OwnerChange { old_owner, new_owner, by_host }))
}

#[derive(Serialize)]
#[serde(rename_all = "snake_case")]
enum Part {
    Owner,
    /// Also while they have not answered yet.
    StandIn,
    Administrator,
}

/// Each part reads only its own fields. The count is for the owner alone.
#[derive(Serialize)]
struct StandIn {
    server_id: Uuid,
    server_name: String,
    owner: Person,
    stand_in: Person,
    /// What the caller is here.
    part: Part,
    phase: Phase,
    /// How long the owner chose to wait. Only for the owner.
    #[serde(skip_serializing_if = "Option::is_none")]
    days: Option<i32>,
    /// How many of those days are over. Only for the owner, while it waits.
    #[serde(skip_serializing_if = "Option::is_none")]
    days_gone: Option<i32>,
    /// Until the question ends or the server changes hands.
    #[serde(skip_serializing_if = "Option::is_none")]
    days_left: Option<i32>,
    /// Only for the stand-in.
    #[serde(skip_serializing_if = "Option::is_none")]
    can_step_in: Option<bool>,
    /// How the last try to step in ended.
    #[serde(skip_serializing_if = "Option::is_none")]
    ended: Option<Ended>,
    /// Whether that is news for the caller. Always false for administrators.
    is_news: bool,
    /// Only for the owner: is this still right?
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    ask_again: bool,
}

/// A server that its old owner can take back.
#[derive(Serialize)]
struct WayBack {
    server_id: Uuid,
    server_name: String,
    old_owner: Person,
    new_owner: Person,
    days_left: i32,
    is_news: bool,
}

#[derive(Serialize)]
pub struct Shown {
    stand_ins: Vec<StandIn>,
    /// As the old or the new owner.
    ways_back: Vec<WayBack>,
}

/// Everything about stand-ins that concerns the caller, on all servers here.
pub async fn show(app: State, caller: Caller) -> Result<Json<Shown>> {
    #[derive(sqlx::FromRow)]
    struct Found {
        #[sqlx(flatten)]
        row: Row,
        name: String,
        ended: Option<Ended>,
        owner_saw: bool,
        stand_in_saw: bool,
        ask_again: bool,
    }
    let me = caller.user_id;
    let mut db = app.db.acquire().await?;
    let found: Vec<Found> = sqlx::query_as(
        "SELECT t.server_id, t.owner_id, t.stand_in_id, t.phase, t.days, t.hours, s.name,
             t.ended, t.owner_saw, t.stand_in_saw, t.ask_again
         FROM stand_ins t JOIN servers s ON s.id = t.server_id
         JOIN members m ON m.server_id = t.server_id AND m.user_id = $1
         WHERE $1 IN (t.owner_id, t.stand_in_id) OR t.phase = 'stepping' OR t.ended IS NOT NULL
         ORDER BY m.joined_at, t.server_id",
    )
    .bind(me)
    .fetch_all(&mut *db)
    .await?;
    let mut stand_ins = Vec::new();
    for Found { row, name, ended, owner_saw, stand_in_saw, ask_again } in found {
        let part = if row.owner_id == me {
            Part::Owner
        } else if row.stand_in_id == me {
            Part::StandIn
        } else if Access::find(&mut db, row.server_id, me)
            .await?
            .is_some_and(|access| is_administrator(&access))
        {
            Part::Administrator
        } else {
            continue;
        };
        let (is_owner, is_stand_in) = (matches!(part, Part::Owner), matches!(part, Part::StandIn));
        let (is_waiting, is_over) = (row.phase == Phase::Waiting, is_over(row.hours, row.days));
        stand_ins.push(StandIn {
            server_id: row.server_id,
            server_name: name,
            owner: person(&mut db, row.owner_id).await?,
            stand_in: person(&mut db, row.stand_in_id).await?,
            phase: row.phase,
            days: is_owner.then_some(row.days),
            days_gone: (is_owner && is_waiting)
                .then(|| ((row.hours - 1).max(0) / HOURS).min(row.days)),
            days_left: match row.phase {
                Phase::Asked => Some(days_left(row.hours, QUESTION_DAYS)),
                Phase::Stepping => Some(days_left(row.hours, STEPPING_DAYS)),
                Phase::Waiting => None,
            },
            can_step_in: is_stand_in.then_some(is_waiting && is_over),
            ended,
            is_news: (is_owner && !owner_saw) || (is_stand_in && !stand_in_saw),
            ask_again: is_owner && ask_again,
            part,
        });
    }

    #[derive(sqlx::FromRow)]
    struct Change {
        server_id: Uuid,
        name: String,
        old_owner_id: Uuid,
        new_owner_id: Uuid,
        hours: i32,
        saw: bool,
    }
    let changes: Vec<Change> = sqlx::query_as(
        "SELECT c.server_id, s.name, c.old_owner_id, c.new_owner_id, c.hours,
             CASE WHEN c.old_owner_id = $1 THEN c.old_owner_saw ELSE c.new_owner_saw END AS saw
         FROM owner_changes c JOIN servers s ON s.id = c.server_id
         WHERE NOT c.by_host AND $1 IN (c.old_owner_id, c.new_owner_id) ORDER BY c.server_id",
    )
    .bind(me)
    .fetch_all(&mut *db)
    .await?;
    let mut ways_back = Vec::new();
    for change in changes {
        ways_back.push(WayBack {
            server_id: change.server_id,
            server_name: change.name,
            old_owner: person(&mut db, change.old_owner_id).await?,
            new_owner: person(&mut db, change.new_owner_id).await?,
            days_left: days_left(change.hours, WAY_BACK_DAYS),
            is_news: !change.saw,
        });
    }
    Ok(Json(Shown { stand_ins, ways_back }))
}

#[derive(Clone, Copy, PartialEq, Serialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
enum News {
    /// The owner asks the person to be the stand-in.
    Asked,
    /// To the owner: someone is about to get the server.
    OwnerWanted,
    /// To the stand-in, in case it wasn't them.
    SteppingIn,
    /// To the stand-in: the owner is back.
    OwnerIsBack,
    /// To the stand-in: it starts from the beginning.
    StartedAnew,
    /// To the old owner, who can take the server back.
    OwnerChanged,
    /// To the new one.
    YouOwnIt,
}

/// For the quiet connection of a phone, which wakes for each change of this.
#[derive(PartialEq, Serialize, sqlx::FromRow)]
pub struct Notice {
    server_id: Uuid,
    server_name: String,
    kind: News,
    /// Of the other one.
    name: String,
    /// Only for `owner_wanted`, and only on the days with a notice.
    #[serde(skip_serializing_if = "Option::is_none")]
    days_left: Option<i32>,
}

/// Also while the person does not want to be disturbed: the owner has to hear of this in time.
pub async fn notices(db: &mut PgConnection, user_id: Uuid) -> Result<Vec<Notice>> {
    let mut notices: Vec<Notice> = sqlx::query_as(
        "SELECT server_id, s.name AS server_name, kind, u.display_name AS name, days_left
         FROM (
             SELECT server_id, owner_id AS other, NULL::integer AS days_left,
                 CASE WHEN phase = 'asked' THEN 'asked'
                     WHEN phase = 'stepping' THEN 'stepping_in' ELSE ended END AS kind
             FROM stand_ins WHERE stand_in_id = $1 AND (phase <> 'waiting' OR NOT stand_in_saw)
             UNION ALL
             SELECT server_id, stand_in_id, hours, 'owner_wanted'
             FROM stand_ins WHERE owner_id = $1 AND phase = 'stepping'
             UNION ALL
             SELECT server_id, new_owner_id, NULL, 'owner_changed'
             FROM owner_changes WHERE old_owner_id = $1 AND NOT by_host AND NOT old_owner_saw
             UNION ALL
             SELECT server_id, old_owner_id, NULL, 'you_own_it'
             FROM owner_changes WHERE new_owner_id = $1 AND NOT by_host AND NOT new_owner_saw) n
         JOIN servers s ON s.id = n.server_id JOIN users u ON u.id = n.other
         ORDER BY server_id, kind",
    )
    .bind(user_id)
    .fetch_all(db)
    .await?;
    for notice in &mut notices {
        notice.days_left = notice.days_left.map(notice_days_left);
    }
    Ok(notices)
}

// The command for the host.

/// What the command line shows before it gives a server away.
#[derive(PartialEq)]
pub struct Gift {
    pub server_id: Uuid,
    pub server_name: String,
    pub owner: String,
    pub new_owner_id: Uuid,
    pub new_owner: String,
    /// The username of whoever is the stand-in or was asked.
    pub stand_in: Option<String>,
    /// The username of whoever could still take the server back.
    pub way_back: Option<String>,
}

/// `server` is its name, or its id if several have that name.
pub async fn look_up_gift(db: &mut PgConnection, server: &str, username: &str) -> Result<Gift> {
    let found: Vec<(Uuid, String, Uuid, String)> = sqlx::query_as(
        "SELECT s.id, s.name, u.id, u.username FROM servers s JOIN users u ON u.id = s.owner_id
         WHERE s.name = $1 OR s.id::text = lower($1) ORDER BY s.id",
    )
    .bind(server.trim())
    .fetch_all(&mut *db)
    .await?;
    let [(server_id, server_name, owner_id, owner)] = &*found else {
        if found.is_empty() {
            return invalid("There is no server with this name.");
        }
        let all: Vec<_> =
            found.iter().map(|(id, _, _, owner)| format!("{id} of {owner}")).collect();
        return invalid(format!(
            "Several servers have this name. Use the id of one of them: {}.",
            all.join(", ")
        ));
    };
    let new_owner_id: Uuid =
        sqlx::query_scalar("SELECT id FROM users WHERE username = $1 AND NOT being_deleted")
            .bind(username)
            .fetch_one(&mut *db)
            .await?;
    if new_owner_id == *owner_id {
        return invalid(format!("{username} owns it already."));
    }
    if Access::find(db, *server_id, new_owner_id).await?.is_none() {
        return invalid(format!("{username} is not a member of this server."));
    }
    let stand_in = match find(db, *server_id).await? {
        Some(row) => Some(person(db, row.stand_in_id).await?.username),
        None => None,
    };
    let way_back = match way_back(db, *server_id).await? {
        Some(old) => Some(person(db, old).await?.username),
        None => None,
    };
    Ok(Gift {
        server_id: *server_id,
        server_name: server_name.clone(),
        owner: owner.clone(),
        new_owner_id,
        new_owner: username.to_owned(),
        stand_in,
        way_back,
    })
}

/// Gives a server to another member, past the stand-in and the way back. Refuses if anything that
/// the host was shown is different by now.
pub async fn give(db: &PgPool, gift: &Gift) -> Result<()> {
    let mut tx = db.begin().await?;
    events::lock_server(&mut tx, gift.server_id).await?;
    let now = look_up_gift(&mut tx, &gift.server_id.to_string(), &gift.new_owner).await?;
    if now != *gift {
        return Err(Error::Conflict(
            "Something about this server changed in the meantime. Nothing was done. Try again.",
        ));
    }
    servers::set_owner(&mut tx, gift.server_id, gift.new_owner_id, Handover::ByHost).await?;
    tx.commit().await?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use std::cell::Cell;

    use tokio::time::{pause, timeout};

    use super::*;

    #[test]
    fn a_time_is_never_an_hour_short() {
        assert!(!is_over(30 * 24, 30) && is_over(30 * 24 + 1, 30));
        let left = |hours| days_left(hours, 14);
        assert_eq!([0, 1, 24, 25, 13 * 24, 13 * 24 + 1].map(left), [14, 14, 14, 13, 2, 1]);
        // It may have to wait for the stand-in at the end.
        assert_eq!([14 * 24, 14 * 24 + 1, 5000].map(left), [1, 1, 1]);
    }

    #[test]
    fn the_owner_gets_a_notice_every_three_days_and_on_the_last() {
        let mut days: Vec<i32> = (0..=14 * 24).map(notice_days_left).collect();
        days.dedup();
        assert_eq!(days, [14, 11, 8, 5, 2, 1]);
    }

    #[tokio::test]
    async fn restarts_every_50_minutes_count_nothing() {
        pause();
        let count = Cell::new(0);
        let run = async |minutes: u64| {
            let work = every_hour(|| async { count.set(count.get() + 1) });
            let _ = timeout(Duration::from_secs(minutes * 60), work).await;
        };
        for _ in 0..100 {
            run(50).await;
        }
        assert_eq!(count.get(), 0);
        run(24 * 60 + 30).await;
        assert_eq!(count.get(), 24);
    }

    /// Whoever sets the clock of the machine changes nothing.
    #[test]
    fn nothing_here_asks_for_the_time() {
        let code = include_str!("stand_ins.rs").split("#[cfg(test)]").next().unwrap();
        let tables = include_str!("../migrations/0112_stand_ins.sql");
        for clock in ["now()", "SystemTime", "OffsetDateTime", "current_timestamp", "timestamptz"] {
            assert!(!code.contains(clock) && !tables.contains(clock), "{clock}");
        }
        assert!(!code.contains("last_used_at"));
    }
}
