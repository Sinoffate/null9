//! Gives out key packages, and remembers to whom. A commit can only use those that its maker
//! was given for this.

use std::collections::HashSet;

use serde::Serialize;
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    App,
    auth::Caller,
    error::{Result, invalid},
    keys::Bytes,
};

#[derive(Serialize)]
pub struct Device {
    user_id: Uuid,
    session_id: Uuid,
    key_package: Bytes,
}

/// Every approved device of these people that has a key package, apart from the caller's.
pub async fn devices_of(
    db: &mut PgConnection,
    caller: Caller,
    people: &[Uuid],
) -> Result<Vec<(Uuid, Uuid)>> {
    let devices = sqlx::query_as(
        "SELECT d.user_id, d.session_id FROM direct_devices d
         JOIN sessions s ON s.id = d.session_id
         WHERE d.user_id = ANY($1) AND d.state = 'approved' AND s.lasts_until > now()
             AND d.session_id <> $2 AND EXISTS (
                 SELECT FROM direct_key_packages k WHERE k.session_id = d.session_id
                     AND k.expires_at > now() + interval '25 hours')
         ORDER BY d.session_id",
    )
    .bind(people)
    .bind(caller.session_id)
    .fetch_all(db)
    .await?;
    Ok(devices)
}

/// A key package for each of these devices. One that can be used only once is deleted here, in
/// the same transaction, so nobody else ever gets it.
pub async fn give(
    app: &App,
    db: &mut PgConnection,
    caller: Caller,
    conversation: Option<Uuid>,
    devices: Vec<(Uuid, Uuid)>,
) -> Result<Vec<Device>> {
    let others: HashSet<Uuid> =
        devices.iter().map(|(user, _)| *user).filter(|user| *user != caller.user_id).collect();
    // Whoever asks too often gets only those that don't run out.
    let sparing: HashSet<Uuid> = others
        .into_iter()
        .filter(|user| app.limits.key_package(caller.user_id, *user).is_err())
        .collect();
    let mut given = Vec::new();
    let mut references = Vec::new();
    for (user_id, session_id) in devices {
        let mut found: Option<(Vec<u8>, Vec<u8>)> = None;
        if !sparing.contains(&user_id) {
            found = sqlx::query_as(
                "DELETE FROM direct_key_packages WHERE reference = (
                     SELECT reference FROM direct_key_packages
                     WHERE session_id = $1 AND NOT is_last_resort
                         AND expires_at > now() + interval '25 hours'
                     ORDER BY expires_at LIMIT 1 FOR UPDATE SKIP LOCKED)
                 RETURNING reference, package",
            )
            .bind(session_id)
            .fetch_optional(&mut *db)
            .await?;
        }
        if found.is_none() {
            found = sqlx::query_as(
                "SELECT reference, package FROM direct_key_packages
                 WHERE session_id = $1 AND is_last_resort
                     AND expires_at > now() + interval '25 hours'",
            )
            .bind(session_id)
            .fetch_optional(&mut *db)
            .await?;
        }
        // It waits until it has sent new ones.
        let Some((reference, package)) = found else { continue };
        references.push(reference);
        given.push(Device { user_id, session_id, key_package: package.into() });
    }
    sqlx::query(
        "INSERT INTO direct_handouts (id, session_id, conversation_id, packages)
         VALUES ($1, $2, $3, $4)",
    )
    .bind(Uuid::now_v7())
    .bind(caller.session_id)
    .bind(conversation)
    .bind(references)
    .execute(db)
    .await?;
    Ok(given)
}

/// Checks that this device was given all of these for this conversation, in the last ten
/// minutes. One that can be used only once is used up by this.
pub async fn use_up(
    db: &mut PgConnection,
    caller: Caller,
    conversation: Option<Uuid>,
    packages: Vec<Vec<u8>>,
) -> Result<()> {
    if packages.is_empty() {
        return Ok(());
    }
    let were_given: bool = sqlx::query_scalar(
        "SELECT $3 <@ coalesce(array_agg(package), '{}')
         FROM direct_handouts h, unnest(packages) package
         WHERE h.session_id = $1 AND h.conversation_id IS NOT DISTINCT FROM $2
             AND h.made_at > now() - interval '10 minutes'",
    )
    .bind(caller.session_id)
    .bind(conversation)
    .bind(&packages)
    .fetch_one(&mut *db)
    .await?;
    if !were_given {
        return invalid("Ask for the key packages again.");
    }
    // Only a last resort is still stored after it was given out.
    sqlx::query(
        "UPDATE direct_handouts SET packages = ARRAY(
             SELECT package FROM unnest(packages) package WHERE package <> ALL($2)
                 OR EXISTS (SELECT FROM direct_key_packages k WHERE k.reference = package))
         WHERE session_id = $1 AND packages && $2",
    )
    .bind(caller.session_id)
    .bind(packages)
    .execute(db)
    .await?;
    Ok(())
}
