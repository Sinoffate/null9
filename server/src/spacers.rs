//! Rows in the channel list that nobody can open: a gap, a line, or a heading.
//!
//! One in a group is only for people who can view the group itself. Someone who sees a
//! single channel in it gets none of its spacers, because a heading could give away what
//! the rest is about. One outside every group is for all members.

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    channels::{self, Kind},
    error::{Error, Result},
    events::{self, Event},
    extract::{Json, Path, present},
    log::Entry,
    order,
    overrides::{self, Place},
    permissions::Permissions,
    text,
};

type State = axum::extract::State<App>;

pub const SPACERS_PER_SERVER: i64 = 200;
const TEXT_CHARS: usize = 40;

#[derive(Clone, Copy, PartialEq, Serialize, Deserialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
pub enum Style {
    Gap,
    Line,
    Heading,
}

#[derive(Clone, Copy, Default, PartialEq, Serialize, Deserialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
pub enum Align {
    #[default]
    Left,
    Center,
    Right,
}

#[derive(Clone, Serialize, sqlx::FromRow)]
pub struct Spacer {
    pub id: Uuid,
    pub group_id: Option<Uuid>,
    /// Its place among the channels and spacers that this person sees.
    pub position: i32,
    /// Whether it stands among the text channels or the voice channels.
    kind: Kind,
    style: Style,
    text: String,
    align: Align,
}

/// What a new one looks like.
#[derive(Deserialize)]
pub struct Look {
    style: Style,
    kind: Kind,
    #[serde(default)]
    text: String,
    #[serde(default)]
    align: Align,
}

impl Look {
    /// Whether its words are allowed. `insert` checks them too.
    pub fn check(&self) -> Result<()> {
        words(self.style, &self.text).map(|_| ())
    }

    pub async fn insert(
        &self,
        db: &mut PgConnection,
        server_id: Uuid,
        group_id: Option<Uuid>,
        position: i32,
    ) -> Result<Spacer> {
        let spacer = Spacer {
            id: Uuid::now_v7(),
            group_id,
            position,
            kind: self.kind,
            style: self.style,
            text: words(self.style, &self.text)?,
            align: self.align,
        };
        sqlx::query(
            "INSERT INTO spacers (id, server_id, group_id, position, kind, style, text, align)
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8)",
        )
        .bind(spacer.id)
        .bind(server_id)
        .bind(spacer.group_id)
        .bind(spacer.position)
        .bind(spacer.kind)
        .bind(spacer.style)
        .bind(&spacer.text)
        .bind(spacer.align)
        .execute(db)
        .await?;
        Ok(spacer)
    }
}

#[derive(Deserialize)]
pub struct Create {
    #[serde(flatten)]
    look: Look,
    group_id: Option<Uuid>,
    /// The channel or spacer that this one should come right after. Null: first. Left out:
    /// last.
    #[serde(default, deserialize_with = "present")]
    after: Option<Option<Uuid>>,
}

#[derive(Deserialize)]
pub struct Update {
    style: Option<Style>,
    kind: Option<Kind>,
    text: Option<String>,
    align: Option<Align>,
    /// Left out: no change. Null: take it out of its group.
    #[serde(default, deserialize_with = "present")]
    group_id: Option<Option<Uuid>>,
    #[serde(default, deserialize_with = "present")]
    after: Option<Option<Uuid>>,
}

/// Those that `access` can see, with the positions that are stored.
pub async fn visible(db: &mut PgConnection, access: &Access) -> Result<Vec<Spacer>> {
    let mut spacers: Vec<Spacer> = sqlx::query_as(
        "SELECT id, group_id, position, kind, style, text, align FROM spacers
         WHERE server_id = $1 ORDER BY position, id",
    )
    .bind(access.server_id)
    .fetch_all(db)
    .await?;
    spacers.retain(|s| s.group_id.is_none_or(|group_id| access.can_view(group_id)));
    Ok(spacers)
}

pub async fn create(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Create>,
) -> Result<(StatusCode, Json<Spacer>)> {
    let mut tx = app.db.begin().await?;
    let access = overrides::lock(&mut tx, server_id, caller).await?;
    enter(&mut tx, &access, body.group_id).await?;
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM spacers WHERE server_id = $1")
        .bind(server_id)
        .fetch_one(&mut *tx)
        .await?;
    if count >= SPACERS_PER_SERVER {
        return Err(Error::Conflict("This server has too many spacers."));
    }
    let position = order::last_channel(&mut tx, server_id, body.group_id).await?;
    let spacer = body.look.insert(&mut tx, server_id, body.group_id, position).await?;
    if let Some(after) = body.after {
        order::place_channel(&mut tx, &access, spacer.group_id, spacer.id, after).await?;
    }
    entry("spacer_created", &spacer).add(&mut tx, &access).await?;
    events::emit(&mut tx, server_id, Event::ChannelsChanged).await?;
    let spacer = one(&mut tx, &access, spacer.id).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(spacer)))
}

pub async fn update(
    app: State,
    caller: Caller,
    Path((server_id, id)): Path<(Uuid, Uuid)>,
    Json(body): Json<Update>,
) -> Result<Json<Spacer>> {
    let mut tx = app.db.begin().await?;
    let access = overrides::lock(&mut tx, server_id, caller).await?;
    let old = manage_one(&mut tx, &access, id).await?;
    let mut new = old.clone();
    new.style = body.style.unwrap_or(old.style);
    new.kind = body.kind.unwrap_or(old.kind);
    new.align = body.align.unwrap_or(old.align);
    new.text = words(new.style, body.text.as_ref().unwrap_or(&old.text))?;
    new.group_id = body.group_id.unwrap_or(old.group_id);
    let moved = new.group_id != old.group_id;
    if moved {
        enter(&mut tx, &access, new.group_id).await?;
        new.position = order::last_channel(&mut tx, server_id, new.group_id).await?;
    }
    sqlx::query(
        "UPDATE spacers SET group_id = $2, position = $3, kind = $4, style = $5, text = $6,
             align = $7
         WHERE id = $1",
    )
    .bind(id)
    .bind(new.group_id)
    .bind(new.position)
    .bind(new.kind)
    .bind(new.style)
    .bind(&new.text)
    .bind(new.align)
    .execute(&mut *tx)
    .await?;
    let mut reordered = false;
    if let Some(after) = body.after {
        reordered = order::place_channel(&mut tx, &access, new.group_id, id, after).await?;
    }
    if moved {
        // Only for those who see it now, and without what it said before: that was for
        // people who can view the other group.
        entry("spacer_updated", &new).change("moved", false, true).add(&mut tx, &access).await?;
    } else {
        Entry::new("spacer_updated")
            .place(new.group_id.map(Place::Group))
            .change("style", old.style, new.style)
            .change("text", &old.text, &new.text)
            .change("align", old.align, new.align)
            .change("reordered", false, reordered)
            .add_if_changed(&mut tx, &access)
            .await?;
    }
    events::emit(&mut tx, server_id, Event::ChannelsChanged).await?;
    let spacer = one(&mut tx, &access, id).await?;
    tx.commit().await?;
    Ok(Json(spacer))
}

pub async fn delete(
    app: State,
    caller: Caller,
    Path((server_id, id)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = overrides::lock(&mut tx, server_id, caller).await?;
    let spacer = manage_one(&mut tx, &access, id).await?;
    sqlx::query("DELETE FROM spacers WHERE id = $1").bind(id).execute(&mut *tx).await?;
    entry("spacer_deleted", &spacer).add(&mut tx, &access).await?;
    events::emit(&mut tx, server_id, Event::ChannelsChanged).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Only a heading says something.
fn words(style: Style, value: &str) -> Result<String> {
    match style {
        Style::Heading => text::name("The heading", value, TEXT_CHARS),
        Style::Gap | Style::Line => Ok(String::new()),
    }
}

/// Says which spacer it is about. Hidden from people who cannot view its group.
pub fn entry(action: &'static str, spacer: &Spacer) -> Entry {
    let entry = Entry::new(action).place(spacer.group_id.map(Place::Group));
    entry.detail("style", spacer.style).detail("text", &spacer.text)
}

/// As the caller sees it in the list.
async fn one(db: &mut PgConnection, access: &Access, id: Uuid) -> Result<Spacer> {
    let listed = channels::listed(db, access).await?;
    listed.spacers.into_iter().find(|s| s.id == id).ok_or(Error::NotFound)
}

/// Finds one that the caller may change.
async fn manage_one(db: &mut PgConnection, access: &Access, id: Uuid) -> Result<Spacer> {
    let spacers = visible(db, access).await?;
    let spacer = spacers.into_iter().find(|s| s.id == id).ok_or(Error::NotFound)?;
    match spacer.group_id {
        Some(group_id) => access.require_in(group_id, Permissions::ARRANGE_CHANNELS)?,
        None => access.require(Permissions::ARRANGE_CHANNELS)?,
    }
    Ok(spacer)
}

/// Checks that the caller may put a spacer in this group, or outside every group. Unlike for
/// a channel, it takes seeing the group, because they would not see the spacer otherwise.
async fn enter(db: &mut PgConnection, access: &Access, group_id: Option<Uuid>) -> Result<()> {
    let Some(group_id) = group_id else {
        return access.require(Permissions::ARRANGE_CHANNELS);
    };
    let allowed = access.require_in(group_id, Permissions::ARRANGE_CHANNELS);
    channels::enter_group(db, access, group_id, allowed).await
}
