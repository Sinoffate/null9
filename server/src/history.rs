//! What moderators did about one person, and the reports about them, in one list. It stores
//! nothing of its own: everything comes from the log, the bans and the reports, and goes with
//! them.
//!
//! Someone who may give timeouts can read it for the people who rank below them, and each kind
//! of event takes its own permission as well. Nothing is added up, and nothing in the answer says
//! that something was left out.

use serde::{Deserialize, Serialize};
use serde_json::Value;
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result},
    extract::{Json, Path, Query},
    log,
    permissions::Permissions,
    reports,
};

type State = axum::extract::State<App>;

const PAGE: i64 = 50;

const TIMEOUTS: [&str; 2] = ["timeout_given", "timeout_ended"];
/// What takes `view_bans`.
const REMOVALS: [&str; 3] = ["member_kicked", "member_banned", "member_unbanned"];

#[derive(Clone, Copy, PartialEq, Deserialize)]
#[serde(rename_all = "snake_case")]
enum Kind {
    /// Timeouts, removals and bans.
    Actions,
    Reports,
}

#[derive(Deserialize)]
pub struct Wanted {
    /// Left out: everything.
    kind: Option<Kind>,
    /// The id of the last event on the page before.
    before: Option<String>,
}

#[derive(Serialize)]
pub struct Page {
    /// Empty for someone who is not in the server now.
    member: Option<Member>,
    events: Vec<Event>,
    has_more: bool,
    people: Vec<log::Person>,
}

#[derive(Serialize, sqlx::FromRow)]
struct Member {
    #[serde(with = "time::serde::rfc3339")]
    joined_at: OffsetDateTime,
    role_ids: Vec<Uuid>,
    /// Empty too if the caller may not see that invite, or the log no longer has it.
    invited_by: Option<Uuid>,
}

#[derive(Serialize, sqlx::FromRow)]
struct Event {
    /// Only good for asking for the next page.
    id: String,
    kind: String,
    #[serde(with = "time::serde::rfc3339")]
    created_at: OffsetDateTime,
    /// Empty for a report, because nobody learns who sent it, and for someone who deleted their
    /// account.
    actor_id: Option<Uuid>,
    reason: Option<String>,
    minutes: Option<i64>,
    #[serde(with = "time::serde::rfc3339::option")]
    until: Option<OffsetDateTime>,
    /// Which report it is, never what it says.
    report: Option<Value>,
}

/// Newest first.
pub async fn show(
    app: State,
    caller: Caller,
    Path((server_id, user_id)): Path<(Uuid, Uuid)>,
    Query(wanted): Query<Wanted>,
) -> Result<Json<Page>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    access.require(Permissions::TIME_OUT_MEMBERS)?;
    let member = member(&mut db, &access, user_id).await?;
    if member.is_some() {
        access.require_above_member(&mut db, user_id).await?;
    } else {
        let ranks_above = match rank_on_leaving(&mut db, server_id, user_id).await? {
            Some(rank) => access.highest_role > rank,
            None => access.is_unrestricted(),
        };
        if !ranks_above {
            // The same answer as for someone who was never here.
            return Err(Error::NotFound);
        }
    }

    let mut events = events(&mut db, &access, user_id, &wanted).await?;
    if events.is_empty() && member.is_none() {
        let anything = Wanted { kind: None, before: None };
        if self::events(&mut db, &access, user_id, &anything).await?.is_empty() {
            return Err(Error::NotFound);
        }
    }
    let has_more = events.len() as i64 > PAGE;
    events.truncate(PAGE as usize);

    let takers = events.iter().filter_map(|event| {
        let taker = event.report.as_ref()?.get("taken_by")?.as_str()?;
        taker.parse::<Uuid>().ok()
    });
    let mut ids: Vec<Uuid> = events.iter().filter_map(|event| event.actor_id).collect();
    ids.extend(takers);
    ids.extend(member.as_ref().and_then(|member| member.invited_by));
    ids.push(user_id);
    let people = log::people(&mut db, ids).await?;
    Ok(Json(Page { member, events, has_more, people }))
}

/// Who made the invite is only for those who would also see that invite.
async fn member(db: &mut PgConnection, access: &Access, user_id: Uuid) -> Result<Option<Member>> {
    let sees_invites = access.server.contains(Permissions::CREATE_INVITES);
    let member = sqlx::query_as(
        "SELECT m.joined_at,
             ARRAY(SELECT role_id FROM member_roles r
                   WHERE r.server_id = m.server_id AND r.user_id = m.user_id) AS role_ids,
             (SELECT user_id FROM (
                 SELECT user_id FROM log
                 WHERE server_id = m.server_id AND actor_id = m.user_id
                     AND action = 'member_joined' AND created_at > now() - interval '90 days'
                 ORDER BY id DESC LIMIT 1) newest
              WHERE $3 AND ($4 OR user_id = $5)) AS invited_by
         FROM members m WHERE m.server_id = $1 AND m.user_id = $2",
    )
    .bind(access.server_id)
    .bind(user_id)
    .bind(sees_invites)
    .bind(access.server.contains(Permissions::MANAGE_INVITES))
    .bind(access.user_id)
    .fetch_optional(db)
    .await?;
    Ok(member)
}

/// The position of the highest role that someone had when they left, so that leaving opens
/// nothing to the people they ranked above. `None` if that role is gone, so that nobody can tell.
async fn rank_on_leaving(
    db: &mut PgConnection,
    server_id: Uuid,
    user_id: Uuid,
) -> Result<Option<i32>> {
    let rank: Option<Option<i32>> = sqlx::query_scalar(
        "SELECT CASE WHEN l.details -> 'roles' = '[]' THEN 0 ELSE r.position END
         FROM log l LEFT JOIN roles r ON r.id = l.rank_role_id
         WHERE l.server_id = $1 AND l.user_id = $2
             AND l.action IN ('member_left', 'member_kicked', 'member_banned')
             -- A ban of someone who had left before says nothing about their rank.
             AND l.details ? 'joined_at'
         ORDER BY l.id DESC LIMIT 1",
    )
    .bind(server_id)
    .bind(user_id)
    .fetch_optional(db)
    .await?;
    Ok(rank.unwrap_or(Some(0)))
}

/// One more than fits on a page, if there are as many. What the caller may not see is left out
/// before that.
async fn events(
    db: &mut PgConnection,
    access: &Access,
    user_id: Uuid,
    wanted: &Wanted,
) -> Result<Vec<Event>> {
    let sees_removals =
        wanted.kind != Some(Kind::Reports) && access.server.contains(Permissions::VIEW_BANS);
    let mut actions = Vec::new();
    if wanted.kind != Some(Kind::Reports) {
        actions.extend(TIMEOUTS);
    }
    if sees_removals {
        actions.extend(REMOVALS);
    }
    let reports = match wanted.kind {
        Some(Kind::Actions) => Vec::new(),
        _ => reports::readable(db, access, None).await?,
    };
    let abandoned = reports::abandoned(db, access.server_id, &reports).await?;
    let events = sqlx::query_as(
        "WITH logged AS (
             SELECT * FROM log
             WHERE server_id = $1 AND user_id = $2 AND action = ANY($3)
                 AND created_at > now() - interval '90 days'),
         events AS (
             SELECT id::text AS id, action AS kind, created_at, actor_id,
                 details ->> 'reason' AS reason, (details ->> 'minutes')::bigint AS minutes,
                 (details ->> 'until')::timestamptz AS until, NULL::jsonb AS report
             FROM logged
             UNION ALL
             -- A ban can last longer than the log.
             SELECT 'ban', 'member_banned', created_at, banned_by, reason, NULL, until, NULL
             FROM bans b
             WHERE $4 AND server_id = $1 AND user_id = $2 AND (until IS NULL OR until > now())
                 AND NOT EXISTS (SELECT FROM logged l
                     WHERE l.action = 'member_banned' AND l.created_at >= b.created_at)
             UNION ALL
             SELECT code, 'report', created_at, NULL, NULL, NULL, NULL,
                 jsonb_build_object('code', code, 'kind', kind,
                     'reasons', ARRAY(SELECT reason FROM report_senders WHERE report_id = r.id
                                      GROUP BY reason ORDER BY min(created_at)),
                     'channel_id', channel_id,
                     'taken_by', CASE WHEN id <> ALL($6) THEN taken_by END,
                     'outcome', outcome)
             FROM reports r WHERE id = ANY($5) AND user_id = $2)
         SELECT * FROM events
         WHERE $7::text IS NULL
             OR (created_at, id COLLATE \"C\") < (SELECT created_at, id FROM events WHERE id = $7)
         ORDER BY created_at DESC, id COLLATE \"C\" DESC LIMIT $8",
    )
    .bind(access.server_id)
    .bind(user_id)
    .bind(actions)
    .bind(sees_removals)
    .bind(reports)
    .bind(abandoned)
    .bind(&wanted.before)
    .bind(PAGE + 1)
    .fetch_all(db)
    .await?;
    Ok(events)
}
