//! What someone has to hear about the shared worlds that they have or had: that they still have
//! one after a day, or that an editor took one from them.

use std::{
    collections::{BTreeSet, HashMap, hash_map::Entry},
    time::Duration,
};

use axum::http::StatusCode;
use serde::Serialize;
use sqlx::{PgConnection, PgPool};
use time::OffsetDateTime;
use uuid::Uuid;

use super::{Readers, State, may_read, roles_of};
use crate::{
    access::Access,
    auth::Caller,
    error::Result,
    events::{self, Personal},
    extract::{Json, Path},
};

/// How often the server looks for worlds that someone may have forgotten.
const LOOK_EVERY: Duration = Duration::from_secs(60);

/// Something about a world that someone has or had.
#[derive(PartialEq, Serialize, sqlx::FromRow)]
pub struct Notice {
    world_id: Uuid,
    world_name: String,
    game_id: Uuid,
    game_name: String,
    server_id: Uuid,
    server_name: String,
    /// `still_yours` once after a day, or `released`.
    kind: String,
    /// Who released it. Nobody, if their account is gone.
    #[serde(skip_serializing_if = "Option::is_none")]
    by_name: Option<String>,
    #[serde(with = "time::serde::rfc3339")]
    at: OffsetDateTime,
    #[serde(skip)]
    role_ids: Readers,
    #[serde(skip)]
    game_role_ids: Readers,
}

/// What the person has not seen, about worlds that they can see at this moment. The newest is
/// first. For a phone, only from the last day and where they want to be notified.
async fn notices(db: &mut PgConnection, user_id: Uuid, for_phone: bool) -> Result<Vec<Notice>> {
    let mut notices: Vec<Notice> = sqlx::query_as(concat!(
        "SELECT w.id AS world_id, w.name AS world_name, g.id AS game_id, g.name AS game_name,
             s.id AS server_id, s.name AS server_name, n.kind, b.display_name AS by_name, n.at, ",
        roles_of!("w"),
        " AS role_ids, ",
        roles_of!("g"),
        " AS game_role_ids FROM (
             SELECT 'released' AS kind, world_id, released_by, released_at AS at
             FROM world_releases WHERE user_id = $1 AND NOT is_seen
             UNION ALL
             SELECT 'still_yours', world_id, NULL, reminded_at
             FROM world_takes WHERE user_id = $1 AND reminded_at IS NOT NULL AND NOT reminder_seen
         ) n
         JOIN worlds w ON w.id = n.world_id
         JOIN shelf_games g ON g.id = w.game_id AND g.deleted_at IS NULL
         JOIN servers s ON s.id = g.server_id
         JOIN members m ON m.server_id = s.id AND m.user_id = $1
         JOIN users u ON u.id = $1
         LEFT JOIN users b ON b.id = n.released_by
         WHERE NOT $2 OR NOT u.do_not_disturb AND NOT m.notify_muted
             AND n.at > now() - interval '1 day'
         ORDER BY n.at DESC, w.id"
    ))
    .bind(user_id)
    .bind(for_phone)
    .fetch_all(&mut *db)
    .await?;
    let mut servers: HashMap<Uuid, Option<Access>> = HashMap::new();
    for notice in &notices {
        if let Entry::Vacant(unknown) = servers.entry(notice.server_id) {
            unknown.insert(Access::find(db, notice.server_id, user_id).await?);
        }
    }
    notices.retain(|notice| {
        servers[&notice.server_id].as_ref().is_some_and(|access| {
            may_read(access, &notice.game_role_ids) && may_read(access, &notice.role_ids)
        })
    });
    Ok(notices)
}

/// Tells someone that there is something new about this world. Nobody hears of a world that they
/// may not see any more.
pub async fn tell(db: &mut PgConnection, world_id: Uuid, user_id: Uuid) -> Result<()> {
    if notices(db, user_id, false).await?.iter().any(|notice| notice.world_id == world_id) {
        events::tell_person(db, user_id, Personal::WorldNoticesChanged).await?;
    }
    Ok(())
}

pub async fn notices_for_phone(db: &mut PgConnection, user_id: Uuid) -> Result<Vec<Notice>> {
    notices(db, user_id, true).await
}

#[derive(Serialize)]
pub struct Notices {
    notices: Vec<Notice>,
}

pub async fn show_notices(app: State, caller: Caller) -> Result<Json<Notices>> {
    let notices = notices(&mut *app.db.acquire().await?, caller.user_id, false).await?;
    Ok(Json(Notices { notices }))
}

/// The same answer for every world, or it would tell whether there is one.
pub async fn saw_notice(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let mut changed = 0;
    for query in [
        "UPDATE world_releases SET is_seen = true
         WHERE world_id = $1 AND user_id = $2 AND NOT is_seen",
        "UPDATE world_takes SET reminder_seen = true
         WHERE world_id = $1 AND user_id = $2 AND reminded_at IS NOT NULL AND NOT reminder_seen",
    ] {
        let query = sqlx::query(query).bind(id).bind(caller.user_id);
        changed += query.execute(&mut *tx).await?.rows_affected();
    }
    if changed > 0 {
        events::tell_person(&mut tx, caller.user_id, Personal::WorldNoticesChanged).await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Who has a notice about one of these worlds, and can see that world at this moment.
pub async fn notified(db: &mut PgConnection, world_ids: &[Uuid]) -> Result<BTreeSet<Uuid>> {
    let people: Vec<Uuid> = sqlx::query_scalar(
        "SELECT user_id FROM world_releases WHERE world_id = ANY($1) AND NOT is_seen
         UNION SELECT user_id FROM world_takes
         WHERE world_id = ANY($1) AND reminded_at IS NOT NULL AND NOT reminder_seen",
    )
    .bind(world_ids)
    .fetch_all(&mut *db)
    .await?;
    let mut notified = BTreeSet::new();
    for user_id in people {
        let notices = notices(db, user_id, false).await?;
        if notices.iter().any(|notice| world_ids.contains(&notice.world_id)) {
            notified.insert(user_id);
        }
    }
    Ok(notified)
}

/// Tells people who have a notice about one of these worlds that it changed: those who can see it
/// now, and those who could `before`. Nobody else hears of it.
pub async fn tell_notified(
    db: &mut PgConnection,
    world_ids: &[Uuid],
    before: BTreeSet<Uuid>,
) -> Result<()> {
    let mut people = notified(db, world_ids).await?;
    people.extend(before);
    let people: Vec<Uuid> = people.into_iter().collect();
    events::tell_people(db, &people, Personal::WorldNoticesChanged).await
}

/// Reminds people of worlds that they have had for a day, for ever. A stop does no harm,
/// because the database knows who was reminded.
pub async fn remind(db: PgPool) {
    let mut has_failed = false;
    loop {
        let result = remind_once(&db).await;
        if let (Err(error), false) = (&result, has_failed) {
            tracing::warn!(?error, "could not remind people of shared worlds, trying again");
        }
        has_failed = result.is_err();
        tokio::time::sleep(LOOK_EVERY).await;
    }
}

async fn remind_once(db: &PgPool) -> Result<()> {
    let mut tx = db.begin().await?;
    let due: Vec<(Uuid, Uuid)> = sqlx::query_as(
        "UPDATE world_takes SET reminded_at = now()
         WHERE reminded_at IS NULL AND taken_at < now() - interval '1 day'
         RETURNING world_id, user_id",
    )
    .fetch_all(&mut *tx)
    .await?;
    for (world_id, user_id) in due {
        tell(&mut tx, world_id, user_id).await?;
    }
    tx.commit().await?;
    Ok(())
}
