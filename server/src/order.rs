//! The order of channels and groups in the list.
//!
//! Someone who moves one says what it comes after, not a number, so that two people who
//! arrange different channels at once do not undo each other. Lock the server first.
//! Temporary channels take no part, because they are always last in their group.

use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    access::Access,
    error::{Result, invalid},
};

/// Puts a channel right after another one in `group_id`, or first.
pub async fn place_channel(
    db: &mut PgConnection,
    server_id: Uuid,
    group_id: Option<Uuid>,
    channel_id: Uuid,
    after: Option<Uuid>,
) -> Result<()> {
    let mut order = channels(db, server_id, group_id).await?;
    if !put(&mut order, channel_id, after) {
        return invalid("There is no such channel to put it after.");
    }
    save_channels(db, &order).await
}

/// Puts a group right after another one, or first.
pub async fn place_group(
    db: &mut PgConnection,
    server_id: Uuid,
    group_id: Uuid,
    after: Option<Uuid>,
) -> Result<()> {
    let mut order: Vec<Uuid> = sqlx::query_scalar(
        "SELECT id FROM channel_groups WHERE server_id = $1 ORDER BY position, id",
    )
    .bind(server_id)
    .fetch_all(&mut *db)
    .await?;
    if !put(&mut order, group_id, after) {
        return invalid("There is no such channel group to put it after.");
    }
    sqlx::query(
        "UPDATE channel_groups g SET position = o.place - 1
         FROM unnest($1::uuid[]) WITH ORDINALITY o (id, place) WHERE g.id = o.id",
    )
    .bind(&order)
    .execute(db)
    .await?;
    Ok(())
}

/// The position after every channel in `group_id`.
pub async fn last_channel(
    db: &mut PgConnection,
    server_id: Uuid,
    group_id: Option<Uuid>,
) -> Result<i32> {
    let position = sqlx::query_scalar(
        "SELECT least(coalesce(max(position)::bigint + 1, 0), 2147483647)::integer
         FROM channels c
         WHERE server_id = $1 AND group_id IS NOT DISTINCT FROM $2
             AND NOT EXISTS (SELECT FROM temporary_channels t WHERE t.channel_id = c.id)",
    )
    .bind(server_id)
    .bind(group_id)
    .fetch_one(db)
    .await?;
    Ok(position)
}

/// How many channels the person sees before this one. Stored positions stay in the server,
/// because gaps between them would count the channels that are hidden from someone.
pub async fn shown_place(db: &mut PgConnection, access: &Access, channel_id: Uuid) -> Result<i32> {
    let ids = access.visible_channels(&mut *db).await?;
    let place = sqlx::query_scalar(
        "SELECT count(*)::integer FROM channels c, channels this
         WHERE this.id = $1 AND c.id = ANY($2) AND (c.position, c.id) < (this.position, this.id)",
    )
    .bind(channel_id)
    .bind(ids)
    .fetch_one(db)
    .await?;
    Ok(place)
}

/// The position after every group.
pub async fn last_group(db: &mut PgConnection, server_id: Uuid) -> Result<i32> {
    let position = sqlx::query_scalar(
        "SELECT least(coalesce(max(position)::bigint + 1, 0), 2147483647)::integer
         FROM channel_groups WHERE server_id = $1",
    )
    .bind(server_id)
    .fetch_one(db)
    .await?;
    Ok(position)
}

/// Call before deleting a group. Its channels go after those outside every group, in the
/// order they had, instead of in between.
pub async fn before_deleting_group(
    db: &mut PgConnection,
    server_id: Uuid,
    group_id: Uuid,
) -> Result<()> {
    let outside = channels(db, server_id, None).await?;
    let inside = channels(db, server_id, Some(group_id)).await?;
    save_channels(db, &[outside, inside].concat()).await
}

async fn channels(
    db: &mut PgConnection,
    server_id: Uuid,
    group_id: Option<Uuid>,
) -> Result<Vec<Uuid>> {
    let ids = sqlx::query_scalar(
        "SELECT id FROM channels c
         WHERE server_id = $1 AND group_id IS NOT DISTINCT FROM $2
             AND NOT EXISTS (SELECT FROM temporary_channels t WHERE t.channel_id = c.id)
         ORDER BY position, id",
    )
    .bind(server_id)
    .bind(group_id)
    .fetch_all(db)
    .await?;
    Ok(ids)
}

async fn save_channels(db: &mut PgConnection, order: &[Uuid]) -> Result<()> {
    sqlx::query(
        "UPDATE channels c SET position = o.place - 1
         FROM unnest($1::uuid[]) WITH ORDINALITY o (id, place) WHERE c.id = o.id",
    )
    .bind(order)
    .execute(db)
    .await?;
    Ok(())
}

/// False when `after` is not among the others.
fn put(order: &mut Vec<Uuid>, id: Uuid, after: Option<Uuid>) -> bool {
    order.retain(|other| *other != id);
    let place = match after {
        None => Some(0),
        Some(after) => order.iter().position(|other| *other == after).map(|i| i + 1),
    };
    if let Some(place) = place {
        order.insert(place, id);
    }
    place.is_some()
}
