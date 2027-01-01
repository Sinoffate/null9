//! What apps show about the machines and the last takeover.

use std::time::Duration;

use serde::Serialize;
use sqlx::FromRow;
use time::OffsetDateTime;
use uuid::Uuid;

use super::{ASK_EVERY, FromApp, Phase, locked, of};
use crate::{accounts, auth::Caller, error::Result, extract::Json};

/// What a machine said longer ago than this says nothing about now.
const SILENCE: Duration = ASK_EVERY.saturating_mul(3);

#[derive(Serialize)]
pub struct Machines {
    group: Uuid,
    /// Checks the signature of a record.
    key: String,
    machines: Vec<Shown>,
}

#[derive(Serialize)]
struct Shown {
    number: i32,
    address: String,
    /// The server moved away from it, so it is no spare.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    moved: bool,
    /// Only for the people who run this server.
    #[serde(skip_serializing_if = "Option::is_none")]
    is_reached: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none", with = "time::serde::rfc3339::option")]
    copied_until: Option<OffsetDateTime>,
    #[serde(skip_serializing_if = "Option::is_none")]
    follows: Option<bool>,
}

/// Where an app may look for this server, and how it knows the one in charge.
pub async fn machines(app: FromApp, caller: Caller) -> Result<Json<Machines>> {
    let spare = of(&app)?;
    let is_admin = accounts::is_admin(&app.db, caller.user_id).await?;
    let group = spare.group();
    let heard = locked(&spare.heard);
    let show = |machine: super::Machine| {
        let said = heard.get(&machine.number).filter(|(_, at)| at.elapsed() < SILENCE);
        let copy = said.map(|(status, _)| status).filter(|s| is_admin && s.state == Phase::Waiting);
        Shown {
            is_reached: (is_admin && !machine.moved)
                .then_some(machine.number == spare.machine || said.is_some()),
            copied_until: copy.and_then(|status| status.copied_until),
            follows: copy.and_then(|status| status.follows),
            number: machine.number,
            address: machine.address,
            moved: machine.moved,
        }
    };
    let machines = group.machines.into_iter().map(show).collect();
    Ok(Json(Machines { group: group.group, key: spare.key.public(), machines }))
}

#[derive(FromRow, Serialize)]
struct Takeover {
    machine: i32,
    #[serde(with = "time::serde::rfc3339")]
    at: OffsetDateTime,
    planned: bool,
    /// What was written after this may be missing.
    #[serde(with = "time::serde::rfc3339")]
    copied_until: OffsetDateTime,
    /// The whole server moved to this machine.
    moved: bool,
    /// Who pressed the button. Only for the people who run this server.
    #[serde(skip_serializing_if = "Option::is_none")]
    user_id: Option<Uuid>,
    #[serde(skip_serializing_if = "Option::is_none")]
    name: Option<String>,
}

#[derive(Serialize)]
pub struct Last {
    takeover: Option<Takeover>,
}

/// The takeover that put this machine in charge, if there was one.
pub async fn last(app: FromApp, caller: Caller) -> Result<Json<Last>> {
    of(&app)?;
    let mut takeover: Option<Takeover> = sqlx::query_as(
        "SELECT t.machine, t.at, t.planned, t.copied_until, t.moved, t.user_id, u.display_name AS name
         FROM takeovers t LEFT JOIN users u ON u.id = t.user_id ORDER BY t.term DESC LIMIT 1",
    )
    .fetch_optional(&app.db)
    .await?;
    if !accounts::is_admin(&app.db, caller.user_id).await?
        && let Some(takeover) = &mut takeover
    {
        takeover.user_id = None;
        takeover.name = None;
    }
    Ok(Json(Last { takeover }))
}
