//! A record of moderation, of who joins and leaves, and of changes to roles, permissions,
//! channels and invites.
//!
//! Entries are added in the same transaction as the change, and nothing can edit them.
//! They never hold message text or invite codes. `details` never holds the id or name of a
//! person, because deleting an account could not clear it there. An entry about a channel or group that
//! someone cannot see is left out for them completely, and so is one about a report that they
//! cannot read. So are entries about the game shelf, for everyone who may not edit it: a title or
//! a gap would tell them of a closed section.

use serde::{Deserialize, Serialize};
use serde_json::{Map, Value, json};
use sqlx::PgConnection;
use time::{OffsetDateTime, format_description::well_known::Rfc3339};
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    error::Result,
    extract::{Json, Path, Query},
    overrides::{self, Place},
    permissions::Permissions,
    place_roles, reports, roles,
};

type State = axum::extract::State<App>;

const PAGE: i64 = 50;

/// Something to put in the log.
pub struct Entry {
    action: &'static str,
    person: Option<Uuid>,
    role: Option<Uuid>,
    place: Option<Place>,
    report: Option<Uuid>,
    /// The highest role that the person had, if they left the server with this.
    rank: Option<Uuid>,
    details: Map<String, Value>,
}

impl Entry {
    pub fn new(action: &'static str) -> Self {
        Self {
            action,
            person: None,
            role: None,
            place: None,
            report: None,
            rank: None,
            details: Map::new(),
        }
    }

    pub fn person(mut self, id: impl Into<Option<Uuid>>) -> Self {
        self.person = id.into();
        self
    }

    pub fn role(mut self, id: impl Into<Option<Uuid>>) -> Self {
        self.role = id.into();
        self
    }

    /// Hides the entry from people who cannot see this channel or group.
    pub fn place(mut self, place: impl Into<Option<Place>>) -> Self {
        self.place = place.into();
        self
    }

    /// Hides the entry from everyone who cannot read this report.
    pub fn report(mut self, id: Uuid) -> Self {
        self.report = Some(id);
        self
    }

    /// Keeps the entry, in someone's history, from people who did not rank above them.
    pub fn rank(mut self, role: Option<Uuid>) -> Self {
        self.rank = role;
        self
    }

    pub fn detail(mut self, name: &str, value: impl Serialize) -> Self {
        self.details.insert(name.into(), json!(value));
        self
    }

    /// Leaves out what is not there.
    pub fn detail_if(self, name: &str, value: Option<impl Serialize>) -> Self {
        match value {
            Some(value) => self.detail(name, value),
            None => self,
        }
    }

    pub fn moment(self, name: &str, at: impl Into<Option<OffsetDateTime>>) -> Self {
        self.detail_if(name, at.into().and_then(|at| at.format(&Rfc3339).ok()))
    }

    /// Notes what a setting was and what it is now, if that differs.
    pub fn change(self, name: &str, from: impl Serialize, to: impl Serialize) -> Self {
        let (from, to) = (json!(from), json!(to));
        if from == to { self } else { self.detail(name, json!({ "from": from, "to": to })) }
    }

    pub async fn add(self, db: &mut PgConnection, access: &Access) -> Result<()> {
        self.add_by(db, access.server_id, Some(access.user_id)).await
    }

    /// `actor` is empty for what the server did by itself.
    pub async fn add_by(
        self,
        db: &mut PgConnection,
        server_id: Uuid,
        actor: Option<Uuid>,
    ) -> Result<()> {
        self.insert(db, server_id, actor).await.map(|_| ())
    }

    /// Returns the id of the entry.
    pub async fn insert(
        self,
        db: &mut PgConnection,
        server_id: Uuid,
        actor: Option<Uuid>,
    ) -> Result<Uuid> {
        Ok(add_all(vec![self], db, server_id, actor).await?[0])
    }

    /// For edits: adds nothing when nothing changed.
    pub async fn add_if_changed(self, db: &mut PgConnection, access: &Access) -> Result<()> {
        if self.details.is_empty() { Ok(()) } else { self.add(db, access).await }
    }
}

/// Adds many at once, the oldest first. Returns their ids in the same order.
pub async fn add_all(
    entries: Vec<Entry>,
    db: &mut PgConnection,
    server_id: Uuid,
    actor: Option<Uuid>,
) -> Result<Vec<Uuid>> {
    let ids: Vec<Uuid> = entries.iter().map(|_| Uuid::now_v7()).collect();
    let reports: Vec<_> = entries.iter().map(|entry| entry.report).collect();
    let ranks: Vec<_> = entries.iter().map(|entry| entry.rank).collect();
    let (channels, groups): (Vec<_>, Vec<_>) =
        entries.iter().map(|entry| entry.place.map_or((None, None), Place::ids)).unzip();
    sqlx::query(
        "INSERT INTO log
             (id, server_id, actor_id, action, user_id, role_id, channel_id, group_id, details,
              by_server, report_id, role_name, place_name, rank_role_id)
         SELECT e.id, $1, $2, action, person, role, channel, grp, e.details, $2 IS NULL, report,
             (SELECT name FROM roles WHERE id = role),
             coalesce((SELECT name FROM channels WHERE id = channel),
                 (SELECT name FROM channel_groups WHERE id = grp)), rank
         FROM unnest($3::uuid[], $4::text[], $5::uuid[], $6::uuid[], $7::uuid[], $8::uuid[],
             $9::jsonb[], $10::uuid[], $11::uuid[])
             e (id, action, person, role, channel, grp, details, report, rank)",
    )
    .bind(server_id)
    .bind(actor)
    .bind(&ids)
    .bind(entries.iter().map(|entry| entry.action).collect::<Vec<_>>())
    .bind(entries.iter().map(|entry| entry.person).collect::<Vec<_>>())
    .bind(entries.iter().map(|entry| entry.role).collect::<Vec<_>>())
    .bind(channels)
    .bind(groups)
    .bind(entries.into_iter().map(|entry| Value::Object(entry.details)).collect::<Vec<_>>())
    .bind(reports)
    .bind(ranks)
    .execute(db)
    .await?;
    Ok(ids)
}

/// Call before deleting a channel or group. Its entries stay visible only if nobody was
/// kept out of it. Otherwise only the owner and administrators still see them.
pub async fn before_deleting(db: &mut PgConnection, server_id: Uuid, place: Place) -> Result<()> {
    let everyone = roles::everyone(db, server_id).await?;
    let member = Access::of_roles(db, server_id, &[everyone]).await?;
    let (held, rules) = match place {
        Place::Channel(id) => (member.channel(id), overrides::in_force(db, id).await?),
        Place::Group(id) => (member.group(id), overrides::in_force_in_group(db, id).await?),
    };
    let view = Permissions::VIEW_CHANNEL;
    let (channel_id, group_id) = place.ids();
    if held.contains(view)
        && !rules.iter().any(|rule| rule.deny.contains(view))
        && !place_roles::hide(db, place).await?
    {
        sqlx::query(
            "UPDATE log SET was_open = true
             WHERE server_id = $1 AND (channel_id = $2 OR group_id = $3)",
        )
        .bind(server_id)
        .bind(channel_id)
        .bind(group_id)
        .execute(&mut *db)
        .await?;
        if let Some(channel_id) = channel_id {
            reports::keep_open(db, server_id, channel_id).await?;
        }
    }
    Ok(())
}

#[derive(Deserialize)]
pub struct Wanted {
    before: Option<Uuid>,
    actor_id: Option<Uuid>,
    user_id: Option<Uuid>,
    action: Option<String>,
    /// A channel or group.
    place_id: Option<Uuid>,
    #[serde(default, with = "time::serde::rfc3339::option")]
    since: Option<OffsetDateTime>,
    #[serde(default, with = "time::serde::rfc3339::option")]
    until: Option<OffsetDateTime>,
}

#[derive(Serialize)]
pub struct Page {
    entries: Vec<Shown>,
    has_more: bool,
    /// Whoever did something in these entries or whom they are about, also after they left.
    people: Vec<Person>,
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Person {
    id: Uuid,
    username: String,
    display_name: String,
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Shown {
    id: Uuid,
    #[serde(with = "time::serde::rfc3339")]
    created_at: OffsetDateTime,
    /// Empty for what the server did by itself, or for someone who deleted their account.
    actor_id: Option<Uuid>,
    by_server: bool,
    action: String,
    user_id: Option<Uuid>,
    role_id: Option<Uuid>,
    channel_id: Option<Uuid>,
    group_id: Option<Uuid>,
    /// What these were called at that moment. Empty in entries from before this was kept.
    role_name: Option<String>,
    place_name: Option<String>,
    details: Value,
}

/// Newest first. What the caller may not see is left out before the pages are cut, so
/// that a short page gives nothing away.
pub async fn list(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Query(wanted): Query<Wanted>,
) -> Result<Json<Page>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    access.require(Permissions::VIEW_LOG)?;
    let channels = access.visible_channels(&mut db).await?;
    let groups: Vec<Uuid> =
        sqlx::query_scalar("SELECT id FROM channel_groups WHERE server_id = $1")
            .bind(server_id)
            .fetch_all(&mut *db)
            .await?;
    let groups: Vec<Uuid> = groups
        .into_iter()
        .filter(|id| access.group(*id).contains(Permissions::VIEW_CHANNEL))
        .collect();
    let reports = reports::readable(&mut db, &access, None).await?;
    let mut entries: Vec<Shown> = sqlx::query_as(
        "SELECT id, created_at, actor_id, by_server, action, user_id, role_id, channel_id,
             group_id, role_name, place_name, details
         FROM log
         WHERE server_id = $1 AND created_at > now() - interval '90 days'
             AND ($2 OR was_open AND $15 OR num_nonnulls(channel_id, group_id) = 0
                  OR channel_id = ANY($3) OR group_id = ANY($4))
             AND ($5::uuid IS NULL OR id < $5)
             AND ($6::uuid IS NULL OR actor_id = $6)
             AND ($7::uuid IS NULL OR user_id = $7)
             AND ($8::text IS NULL OR action = $8)
             AND ($9::uuid IS NULL OR channel_id = $9 OR group_id = $9)
             AND ($10::timestamptz IS NULL OR created_at >= $10)
             AND ($11::timestamptz IS NULL OR created_at < $11)
             AND (report_id IS NULL OR report_id = ANY($12))
             AND ($14 OR NOT starts_with(action, 'shelf_'))
         ORDER BY id DESC LIMIT $13",
    )
    .bind(server_id)
    .bind(access.server.contains(Permissions::ADMINISTRATOR))
    .bind(channels)
    .bind(groups)
    .bind(wanted.before)
    .bind(wanted.actor_id)
    .bind(wanted.user_id)
    .bind(wanted.action)
    .bind(wanted.place_id)
    .bind(wanted.since)
    .bind(wanted.until)
    .bind(reports)
    .bind(PAGE + 1)
    .bind(access.server.contains(Permissions::EDIT_SHELF))
    // Whoever never sees channels doesn't see what became of them either.
    .bind(access.server.contains(Permissions::VIEW_CHANNEL))
    .fetch_all(&mut *db)
    .await?;
    let has_more = entries.len() as i64 > PAGE;
    entries.truncate(PAGE as usize);
    let ids = entries.iter().flat_map(|e| [e.actor_id, e.user_id]).flatten().collect();
    let people = people(&mut db, ids).await?;
    Ok(Json(Page { entries, has_more, people }))
}

/// What these people are called now. Leaves out whoever is deleting their account.
pub async fn people(db: &mut PgConnection, ids: Vec<Uuid>) -> Result<Vec<Person>> {
    let people = sqlx::query_as(
        "SELECT id, username, display_name FROM users
         WHERE id = ANY($1) AND NOT being_deleted ORDER BY id",
    )
    .bind(ids)
    .fetch_all(db)
    .await?;
    Ok(people)
}
