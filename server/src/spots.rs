//! Who plays what: the spots of an ask for players or of an event, such as two healers and a
//! tank. People take one, or stand by for one that is taken.
//!
//! Everything that changes them happens while their server is locked, so that two people can't
//! both take the last one. A spot that opens is held for nobody: everyone who stands by is told
//! at once, and the first press takes it. What to tell them is stored, so that it survives a
//! restart and waits for their first device.

use std::collections::{HashMap, HashSet, hash_map::Entry};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, PgPool};
use time::OffsetDateTime;
use tokio::sync::broadcast;
use uuid::Uuid;

use crate::{
    access::Access,
    error::{Error, Result, invalid},
    events::{self, Personal, Wake},
    planned, players, text,
};

const KINDS: usize = 10;
const NAME_CHARS: usize = 30;
/// Those of one kind.
const PLACES: std::ops::RangeInclusive<i16> = 1..=100;

const TAKEN: Error = Error::Refused(StatusCode::CONFLICT, "spot_full", "That spot is taken.");
const HAS_ONE: Error = Error::Conflict("People have some of those spots already.");

/// Whether nobody can take spot `s`.
macro_rules! is_full {
    () => {
        "(s.places <= (SELECT count(*) FROM player_ask_people h WHERE h.spot_id = s.id)
             + (SELECT count(*) FROM event_people h WHERE h.spot_id = s.id))"
    };
}

/// What the spots belong to.
#[derive(Clone, Copy)]
pub enum Plan {
    Ask(Uuid),
    Event(Uuid),
}

impl Plan {
    fn id(self) -> Uuid {
        let (Self::Ask(id) | Self::Event(id)) = self;
        id
    }

    fn message_id(self) -> Option<Uuid> {
        if let Self::Ask(id) = self { Some(id) } else { None }
    }

    fn event_id(self) -> Option<Uuid> {
        if let Self::Event(id) = self { Some(id) } else { None }
    }
}

/// One kind of spot as an app sends it.
#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
pub struct Wanted {
    /// For one that is there already.
    #[serde(default, skip_serializing)]
    pub id: Option<Uuid>,
    pub name: String,
    pub places: i16,
}

/// The same with tidy names, unless something in it is not allowed. `all` can be empty.
pub fn checked(all: Vec<Wanted>) -> Result<Vec<Wanted>> {
    if all.len() > KINDS {
        return invalid("There can be 10 kinds of spots.");
    }
    let mut names = HashSet::new();
    let mut ids = HashSet::new();
    let mut tidy = Vec::new();
    for one in all {
        let name = text::name("The name of a spot", &one.name, NAME_CHARS)?;
        if !names.insert(name.to_lowercase()) || one.id.is_some_and(|id| !ids.insert(id)) {
            return invalid("Each kind of spot has another name.");
        }
        if !PLACES.contains(&one.places) {
            return invalid("There can be 1 to 100 of each spot.");
        }
        tidy.push(Wanted { name, ..one });
    }
    Ok(tidy)
}

/// How many people the spots are for.
pub fn sum(spots: &[Wanted]) -> i16 {
    // At most 10 times 100.
    spots.iter().map(|spot| spot.places).sum()
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Person {
    pub user_id: Uuid,
    pub name: String,
}

#[derive(Clone, Serialize)]
pub struct Spot {
    id: Uuid,
    pub name: String,
    pub places: i16,
    /// Who has it.
    people: Vec<Person>,
    /// Who wants to hear when it opens.
    standing_by: Vec<Person>,
}

/// All of one ask or event.
#[derive(Clone, Default, Serialize)]
pub struct Spots {
    /// Null without any.
    pub spots: Option<Vec<Spot>>,
    /// Who takes any of them.
    standing_by_any: Vec<Person>,
}

/// Those of several asks or events. One without spots is not in it.
pub async fn load(db: &mut PgConnection, plans: &[Uuid]) -> Result<HashMap<Uuid, Spots>> {
    let mut all = HashMap::<Uuid, Spots>::new();
    if plans.is_empty() {
        return Ok(all);
    }
    let spots: Vec<(Uuid, Uuid, String, i16)> = sqlx::query_as(
        "SELECT plan_id, id, name, places FROM spots WHERE plan_id = ANY($1)
         ORDER BY plan_id, position",
    )
    .bind(plans)
    .fetch_all(&mut *db)
    .await?;
    if spots.is_empty() {
        return Ok(all);
    }
    // In the order in which people said that they are in, or that they stand by.
    let people: Vec<(Uuid, Option<Uuid>, bool, Uuid, String)> = sqlx::query_as(
        "SELECT x.plan_id, x.spot_id, x.has_it, u.id, u.display_name FROM (
             SELECT message_id AS plan_id, spot_id, true AS has_it, user_id, said_at
             FROM player_ask_people WHERE message_id = ANY($1) AND spot_id IS NOT NULL
             UNION ALL SELECT event_id, spot_id, true, user_id, said_at
             FROM event_people WHERE event_id = ANY($1) AND spot_id IS NOT NULL
             UNION ALL SELECT plan_id, spot_id, false, user_id, said_at
             FROM spot_standbys WHERE plan_id = ANY($1)) x
         JOIN users u ON u.id = x.user_id ORDER BY x.said_at, u.id",
    )
    .bind(plans)
    .fetch_all(db)
    .await?;
    for (plan, id, name, places) in spots {
        let spot = Spot { id, name, places, people: vec![], standing_by: vec![] };
        all.entry(plan).or_default().spots.get_or_insert_default().push(spot);
    }
    for (plan, spot, has_it, user_id, name) in people {
        let Some(plan) = all.get_mut(&plan) else { continue };
        let person = Person { user_id, name };
        let Some(spot) = spot else {
            plan.standing_by_any.push(person);
            continue;
        };
        let spot = plan.spots.iter_mut().flatten().find(|s| s.id == spot);
        let Some(spot) = spot else { continue };
        if has_it { spot.people.push(person) } else { spot.standing_by.push(person) }
    }
    Ok(all)
}

/// Makes the spots of a new ask or event, and returns their ids.
pub async fn add(db: &mut PgConnection, plan: Plan, spots: &[Wanted]) -> Result<Vec<Uuid>> {
    let mut ids = Vec::new();
    for (position, spot) in (0i16..).zip(spots) {
        ids.push(put(db, plan, position, &Wanted { id: None, ..spot.clone() }).await?);
    }
    Ok(ids)
}

async fn put(db: &mut PgConnection, plan: Plan, position: i16, spot: &Wanted) -> Result<Uuid> {
    let id = spot.id.unwrap_or_else(Uuid::now_v7);
    sqlx::query(
        "INSERT INTO spots (id, message_id, event_id, position, name, places)
         VALUES ($1, $2, $3, $4, $5, $6)
         ON CONFLICT (id) DO UPDATE SET position = $4, name = $5, places = $6",
    )
    .bind(id)
    .bind(plan.message_id())
    .bind(plan.event_id())
    .bind(position)
    .bind(&spot.name)
    .bind(spot.places)
    .execute(db)
    .await?;
    Ok(id)
}

/// Makes these the spots of an ask or event, without taking one from someone who has it.
/// Returns whether that changed something. Follow it with `tell_opened`.
pub async fn replace(db: &mut PgConnection, plan: Plan, spots: &[Wanted]) -> Result<bool> {
    let old: Vec<(Uuid, String, i16, i64)> = sqlx::query_as(
        "SELECT id, name, places, (SELECT count(*) FROM player_ask_people h WHERE h.spot_id = s.id)
             + (SELECT count(*) FROM event_people h WHERE h.spot_id = s.id)
         FROM spots s WHERE plan_id = $1 ORDER BY position",
    )
    .bind(plan.id())
    .fetch_all(&mut *db)
    .await?;
    let is_same = old.len() == spots.len()
        && old.iter().zip(spots).all(|((id, name, places, _), new)| {
            (Some(*id), name, *places) == (new.id, &new.name, new.places)
        });
    if is_same {
        return Ok(false);
    }
    // One of another ask or event would move here.
    if spots.iter().filter_map(|new| new.id).any(|id| old.iter().all(|spot| spot.0 != id)) {
        return Err(Error::NotFound);
    }
    let mut gone = Vec::new();
    for (id, _, _, people) in old {
        let new = spots.iter().find(|new| new.id == Some(id));
        if people > new.map_or(0, |new| new.places.into()) {
            return Err(HAS_ONE);
        }
        if new.is_none() {
            gone.push(id);
        }
    }
    sqlx::query("DELETE FROM spots WHERE id = ANY($1)").bind(gone).execute(&mut *db).await?;
    for (position, spot) in (0i16..).zip(spots) {
        put(db, plan, position, spot).await?;
    }
    Ok(true)
}

/// The spots that someone could take now, in their order. Ask before a change, for
/// `tell_opened`.
pub async fn open(db: &mut PgConnection, plan: Plan) -> Result<Vec<Uuid>> {
    let query = concat!(
        "SELECT id FROM spots s WHERE plan_id = $1 AND NOT ",
        is_full!(),
        " ORDER BY position"
    );
    Ok(sqlx::query_scalar(query).bind(plan.id()).fetch_all(db).await?)
}

/// The spot that someone has.
pub async fn of(db: &mut PgConnection, plan: Plan, user_id: Uuid) -> Result<Option<Uuid>> {
    let query = match plan {
        Plan::Ask(_) => {
            "SELECT spot_id FROM player_ask_people WHERE message_id = $1 AND user_id = $2"
        }
        Plan::Event(_) => "SELECT spot_id FROM event_people WHERE event_id = $1 AND user_id = $2",
    };
    let found: Option<Option<Uuid>> =
        sqlx::query_scalar(query).bind(plan.id()).bind(user_id).fetch_optional(db).await?;
    Ok(found.flatten())
}

async fn exists(db: &mut PgConnection, plan: Plan, spot_id: Uuid) -> Result<bool> {
    let query = "SELECT EXISTS (SELECT FROM spots WHERE id = $1 AND plan_id = $2)";
    Ok(sqlx::query_scalar(query).bind(spot_id).bind(plan.id()).fetch_one(db).await?)
}

/// Gives a spot to someone who is in already, instead of the one they have. With None they only
/// give theirs back. Returns whether that changed something. Follow it with `tell_opened`.
pub async fn take(
    db: &mut PgConnection,
    plan: Plan,
    user_id: Uuid,
    spot_id: Option<Uuid>,
) -> Result<bool> {
    if of(db, plan, user_id).await? == spot_id {
        return Ok(false);
    }
    if let Some(id) = spot_id {
        if !exists(db, plan, id).await? {
            return Err(Error::NotFound);
        }
        if !open(db, plan).await?.contains(&id) {
            return Err(TAKEN);
        }
    }
    let query = match plan {
        Plan::Ask(_) => {
            "UPDATE player_ask_people SET spot_id = $3 WHERE message_id = $1 AND user_id = $2"
        }
        Plan::Event(_) => {
            "UPDATE event_people SET spot_id = $3 WHERE event_id = $1 AND user_id = $2"
        }
    };
    sqlx::query(query).bind(plan.id()).bind(user_id).bind(spot_id).execute(&mut *db).await?;
    if spot_id.is_some() {
        // They have what they waited for. Whoever waits for another one goes on waiting.
        sqlx::query(
            "DELETE FROM spot_standbys
             WHERE plan_id = $1 AND user_id = $2 AND coalesce(spot_id = $3, true)",
        )
        .bind(plan.id())
        .bind(user_id)
        .bind(spot_id)
        .execute(db)
        .await?;
    }
    Ok(true)
}

/// As an app sends it.
#[derive(Deserialize)]
pub struct StandBy {
    pub on: bool,
    /// Left out: any.
    spot_id: Option<Uuid>,
}

/// Returns whether that changed something.
pub async fn stand_by(
    db: &mut PgConnection,
    plan: Plan,
    access: &Access,
    wish: &StandBy,
) -> Result<bool> {
    if !wish.on {
        return stop_waiting(db, plan, access.user_id).await;
    }
    if access.timed_out_until.is_some() {
        return Err(Error::Forbidden("You can't do that during a timeout."));
    }
    let open = open(db, plan).await?;
    let own = of(db, plan, access.user_id).await?;
    match wish.spot_id {
        Some(id) if !exists(db, plan, id).await? => return Err(Error::NotFound),
        Some(id) if own == Some(id) => return Err(Error::Conflict("You have that spot.")),
        Some(id) if open.contains(&id) => return Err(Error::Conflict("That spot is open.")),
        Some(_) => {}
        None if own.is_some() => return Err(Error::Conflict("You have a spot.")),
        None if !open.is_empty() => return Err(Error::Conflict("There is an open spot.")),
        None => {
            let query = "SELECT EXISTS (SELECT FROM spots WHERE plan_id = $1)";
            if !sqlx::query_scalar(query).bind(plan.id()).fetch_one(&mut *db).await? {
                return Err(Error::Conflict("There are no spots."));
            }
        }
    }
    let same: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM spot_standbys
             WHERE plan_id = $1 AND user_id = $2 AND spot_id IS NOT DISTINCT FROM $3)",
    )
    .bind(plan.id())
    .bind(access.user_id)
    .bind(wish.spot_id)
    .fetch_one(&mut *db)
    .await?;
    if same {
        return Ok(false);
    }
    // With what they were told about the other one.
    stop_waiting(db, plan, access.user_id).await?;
    sqlx::query(
        "INSERT INTO spot_standbys (id, server_id, user_id, message_id, event_id, spot_id)
         VALUES ($1, $2, $3, $4, $5, $6)",
    )
    .bind(Uuid::now_v7())
    .bind(access.server_id)
    .bind(access.user_id)
    .bind(plan.message_id())
    .bind(plan.event_id())
    .bind(wish.spot_id)
    .execute(db)
    .await?;
    Ok(true)
}

/// Returns whether they stood by.
pub async fn stop_waiting(db: &mut PgConnection, plan: Plan, user_id: Uuid) -> Result<bool> {
    let gone = sqlx::query("DELETE FROM spot_standbys WHERE plan_id = $1 AND user_id = $2")
        .bind(plan.id())
        .bind(user_id)
        .execute(db)
        .await?;
    Ok(gone.rows_affected() > 0)
}

/// Lets everyone go who stands by for something that is over.
pub async fn close(db: &mut PgConnection, plan: Plan) -> Result<()> {
    let query = "DELETE FROM spot_standbys WHERE plan_id = $1";
    sqlx::query(query).bind(plan.id()).execute(db).await?;
    Ok(())
}

/// Leaves something to tell everyone who stands by for a spot that someone can take now, and
/// that was not among those in `before`. `by` is whoever gave theirs back.
pub async fn tell_opened(
    db: &mut PgConnection,
    plan: Plan,
    before: &[Uuid],
    by: Option<Uuid>,
) -> Result<()> {
    let people: Vec<Uuid> = sqlx::query_scalar(concat!(
        "WITH opened AS (
             INSERT INTO spot_notices (standby_id, spot_id, id, freed_by)
             SELECT DISTINCT ON (b.id) b.id, s.id, gen_random_uuid(), $3
             FROM spots s JOIN spot_standbys b
                 ON b.plan_id = s.plan_id AND (b.spot_id = s.id OR b.spot_id IS NULL)
             WHERE s.plan_id = $1 AND s.id <> ALL($2) AND b.user_id IS DISTINCT FROM $3 AND NOT ",
        is_full!(),
        "    ORDER BY b.id, s.position
             ON CONFLICT (standby_id) DO UPDATE SET spot_id = excluded.spot_id, id = excluded.id,
                 freed_by = excluded.freed_by, told = false
             RETURNING standby_id)
         SELECT b.user_id FROM opened o JOIN spot_standbys b ON b.id = o.standby_id",
    ))
    .bind(plan.id())
    .bind(before)
    .bind(by)
    .fetch_all(&mut *db)
    .await?;
    for user_id in people {
        events::tell_person(db, user_id, Personal::EventNews).await?;
    }
    Ok(())
}

/// A spot that opened, for someone who stands by.
#[derive(PartialEq, Serialize)]
pub struct Notice {
    /// So that a device shows it once.
    id: Uuid,
    server_id: Uuid,
    server_name: String,
    /// The one that asks for players, or null for an event.
    pub message_id: Option<Uuid>,
    event_id: Option<Uuid>,
    /// The one of the message, or the voice channel of the event.
    channel_id: Uuid,
    channel_name: String,
    /// The game, or what the event is called.
    title: String,
    /// Null for an ask that is for now.
    #[serde(with = "time::serde::rfc3339::option")]
    starts_at: Option<OffsetDateTime>,
    spot_id: Uuid,
    spot_name: String,
    /// Who gave it back. Null for a new one.
    freed_by: Option<Person>,
}

impl Notice {
    /// Whether it is about an event in this channel.
    pub fn is_in_event_of(&self, channel_id: Option<Uuid>) -> bool {
        self.event_id.is_some() && channel_id == Some(self.channel_id)
    }
}

/// Gives all of a person's devices what they have not been told, if they may see it. It works
/// as `planned::tell_devices` does.
pub async fn tell_devices(
    db: &PgPool,
    wakes: &broadcast::Sender<Wake>,
    user_id: Uuid,
) -> Result<()> {
    let mut db = db.acquire().await?;
    let waiting: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM spot_notices n JOIN spot_standbys b ON b.id = n.standby_id
             WHERE b.user_id = $1 AND NOT n.told)",
    )
    .bind(user_id)
    .fetch_one(&mut *db)
    .await?;
    if !waiting {
        return Ok(());
    }
    let seen: Vec<Uuid> = notices(&mut db, user_id, None).await?.iter().map(|n| n.id).collect();
    let new: Vec<Uuid> = sqlx::query_scalar(
        "UPDATE spot_notices SET told = true WHERE id = ANY($1) AND NOT told RETURNING id",
    )
    .bind(seen)
    .fetch_all(&mut *db)
    .await?;
    for notice_id in new {
        let _ = wakes.send(Wake::Personal(user_id, Personal::SpotNotice { notice_id }));
    }
    Ok(())
}

/// The open spots that a person should be told of now, or only the notice `only`. None that
/// someone took since, and nothing from a channel that they can't see at this moment.
pub async fn notices(
    db: &mut PgConnection,
    user_id: Uuid,
    only: Option<Uuid>,
) -> Result<Vec<Notice>> {
    #[derive(sqlx::FromRow)]
    struct Found {
        id: Uuid,
        server_id: Uuid,
        server_name: String,
        message_id: Option<Uuid>,
        event_id: Option<Uuid>,
        channel_id: Uuid,
        channel_name: String,
        title: String,
        starts_at: Option<OffsetDateTime>,
        spot_id: Uuid,
        spot_name: String,
        freed_by: Option<Uuid>,
        freed_by_name: Option<String>,
    }
    let found: Vec<Found> = sqlx::query_as(concat!(
        "SELECT n.id, b.server_id, v.name AS server_name, b.message_id, b.event_id,
             c.id AS channel_id, c.name AS channel_name, coalesce(m.body, e.title) AS title,
             CASE WHEN NOT coalesce(a.is_for_now, false)
                 THEN coalesce(a.starts_at, e.starts_at) END AS starts_at,
             s.id AS spot_id, s.name AS spot_name, n.freed_by, u.display_name AS freed_by_name
         FROM spot_standbys b JOIN spot_notices n ON n.standby_id = b.id
         JOIN spots s ON s.id = n.spot_id JOIN servers v ON v.id = b.server_id
         LEFT JOIN player_asks a ON a.message_id = b.message_id
         LEFT JOIN messages m ON m.id = b.message_id
         LEFT JOIN planned_events e ON e.id = b.event_id
         JOIN channels c ON c.id = coalesce(m.channel_id, e.channel_id)
         LEFT JOIN users u ON u.id = n.freed_by
         WHERE b.user_id = $1 AND ($2::uuid IS NULL OR n.id = $2) AND NOT ",
        is_full!(),
        " AND CASE WHEN b.message_id IS NULL THEN e.called_off_at IS NULL AND NOT ",
        planned::is_over!(),
        " ELSE a.state = 'open' AND NOT ",
        players::is_past!(),
        " END ORDER BY b.said_at, n.id",
    ))
    .bind(user_id)
    .bind(only)
    .fetch_all(&mut *db)
    .await?;
    let mut servers: HashMap<Uuid, Option<Access>> = HashMap::new();
    for one in &found {
        if let Entry::Vacant(unknown) = servers.entry(one.server_id) {
            unknown.insert(Access::find(db, one.server_id, user_id).await?);
        }
    }
    let can_see = |one: &Found| {
        servers[&one.server_id].as_ref().is_some_and(|access| access.can_view(one.channel_id))
    };
    let notices = found.into_iter().filter(|one| can_see(one)).map(|one| Notice {
        id: one.id,
        server_id: one.server_id,
        server_name: one.server_name,
        message_id: one.message_id,
        event_id: one.event_id,
        channel_id: one.channel_id,
        channel_name: one.channel_name,
        title: one.title,
        starts_at: one.starts_at,
        spot_id: one.spot_id,
        spot_name: one.spot_name,
        freed_by: one
            .freed_by
            .zip(one.freed_by_name)
            .map(|(user_id, name)| Person { user_id, name }),
    });
    Ok(notices.collect())
}
