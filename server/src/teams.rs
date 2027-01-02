//! Splitting a voice channel into teams. Each team gets a temporary channel that lets in the
//! same people as the one it was split from, and everyone can be brought back at once.
//!
//! Whoever shares something, or can't be moved by the person who splits, is asked instead.
//! Nobody's microphone or camera comes along: each app joins the other call by itself, as
//! after any other move.

use std::{
    collections::{BTreeMap, BTreeSet, HashMap, HashSet},
    sync::{Mutex, MutexGuard},
    time::Duration,
};

use axum::http::StatusCode;
use futures_util::{StreamExt, future, stream};
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    channels,
    error::{Error, Result, invalid},
    events::{self, Event, Personal},
    extract::{Json, Path},
    log::Entry,
    media::{Device, Media},
    overrides::Place,
    permissions::Permissions,
    protection::{self, Act},
    temporary, text,
    voice::{MOVE_WITHIN, require_voice},
};

type State = axum::extract::State<App>;

const MOST_TEAMS: usize = 8;
const MOST_PEOPLE: usize = 100;

/// Whoever has not answered by then stays where they are.
const TIME_TO_ANSWER: Duration = Duration::from_secs(60);

const CHANGED: Error = Error::Conflict("The teams have just changed. Try again.");
const UNREACHABLE: Error = Error::Unavailable("The call could not be reached. Try again.");

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Split {
    teams: Vec<Team>,
}

/// Either a new one or one that is there already.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Team {
    name: Option<String>,
    channel_id: Option<Uuid>,
    people: Vec<Uuid>,
}

#[derive(Serialize)]
pub struct Done {
    /// The channel of each team, in the order of the request.
    teams: Vec<Uuid>,
    people: Vec<Person>,
}

#[derive(Serialize)]
pub struct Person {
    user_id: Uuid,
    result: Outcome,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
enum Outcome {
    Moved,
    /// They share something, or rank too high to be moved, and can answer for a minute.
    Asked,
    /// They were where they belong already.
    There,
    /// They are in none of these calls.
    Elsewhere,
    /// They may not join that channel, are a guest, or could not be disconnected.
    Refused,
}

fn check_people(teams: &[impl AsRef<[Uuid]>]) -> Result<()> {
    let all: Vec<Uuid> = teams.iter().flat_map(|team| team.as_ref()).copied().collect();
    if all.len() > MOST_PEOPLE {
        return invalid(format!("At most {MOST_PEOPLE} people can be in teams."));
    }
    if all.iter().collect::<HashSet<_>>().len() < all.len() {
        return invalid("Nobody can be in two teams.");
    }
    Ok(())
}

impl AsRef<[Uuid]> for Team {
    fn as_ref(&self) -> &[Uuid] {
        &self.people
    }
}

/// The channels of the teams that this one was split into, in their order.
async fn teams_of(db: &mut PgConnection, channel_id: Uuid) -> Result<Vec<Uuid>> {
    let teams = sqlx::query_scalar(
        "SELECT channel_id FROM teams WHERE split_from = $1 ORDER BY channel_id",
    )
    .bind(channel_id)
    .fetch_all(db)
    .await?;
    Ok(teams)
}

/// The channel's teams and everyone in their calls, for someone with `needed` there. Asked
/// before the server is locked, so that nobody waits for a slow media server.
async fn look_around(
    app: &App,
    channel_id: Uuid,
    user_id: Uuid,
    needed: Permissions,
) -> Result<(Vec<Uuid>, Everyone)> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, user_id).await?;
    access.require_in(channel_id, needed)?;
    let teams = teams_of(&mut db, channel_id).await?;
    drop(db);
    let places: Vec<Uuid> = [channel_id].into_iter().chain(teams.iter().copied()).collect();
    let everyone = Everyone::find(media_of(app)?, &places).await?;
    Ok((teams, everyone))
}

/// Puts people into teams, wherever they are among the channel and its teams. So it also
/// shuffles again, and moves someone later who stayed at first.
pub async fn split(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Split>,
) -> Result<Json<Done>> {
    app.limits.teams(caller.user_id)?;
    check_people(&body.teams)?;
    let (known, everyone) =
        look_around(&app, channel_id, caller.user_id, Permissions::MOVE_MEMBERS).await?;
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::MOVE_MEMBERS)?;
    require_voice(&mut tx, channel_id).await?;
    let media = media_of(&app)?;
    let old = teams_of(&mut tx, channel_id).await?;
    require_not_a_team(&mut tx, channel_id).await?;
    if old != known {
        return Err(CHANGED);
    }
    for team in &old {
        access.require_in(*team, Permissions::MOVE_MEMBERS)?;
    }

    let mut teams = Vec::new();
    for team in &body.teams {
        teams.push(match (&team.name, team.channel_id) {
            (Some(name), None) => {
                if team.people.is_empty() {
                    return invalid("A new team needs someone in it.");
                }
                let name = text::name("The team name", name, 60)?;
                make(&mut tx, &access, channel_id, &name).await?
            }
            (None, Some(id)) if old.contains(&id) => id,
            (None, Some(_)) => return Err(Error::NotFound),
            _ => return invalid("A team needs either a name or a channel_id."),
        });
    }
    if teams.iter().collect::<HashSet<_>>().len() < teams.len() {
        return invalid("Each team can only be listed once.");
    }
    let all: BTreeSet<Uuid> = old.iter().chain(&teams).copied().collect();
    if !(2..=MOST_TEAMS).contains(&all.len()) {
        return invalid(format!("There must be from 2 to {MOST_TEAMS} teams."));
    }
    copy_limits(&mut tx, channel_id).await?;
    // One that was ending stays again.
    sqlx::query("UPDATE teams SET is_ending = false WHERE split_from = $1")
        .bind(channel_id)
        .execute(&mut *tx)
        .await?;

    // Loaded again, because the new channels are in it now.
    let mover = Access::load(&mut tx, access.server_id, caller.user_id).await?;
    for team in &teams {
        mover.require_in(*team, Permissions::MOVE_MEMBERS)?;
    }
    let mut targets = Vec::new();
    for (team, people) in teams.iter().zip(&body.teams) {
        targets.extend(people.people.iter().map(|user| (*user, *team)));
    }
    let people = send(&app, &mut tx, media, &mover, channel_id, &everyone, &targets).await?;
    let users: Vec<Uuid> = targets.iter().map(|target| target.0).collect();
    forget(&mut tx, channel_id, &users).await?;
    for ((user, team), person) in targets.iter().zip(&people) {
        if !matches!(person.result, Outcome::Elsewhere | Outcome::Refused) {
            let asks = person.result == Outcome::Asked;
            note(&mut tx, *team, *user, asks.then_some(caller.user_id)).await?;
        }
    }
    if teams.iter().any(|team| !old.contains(team)) {
        events::emit(&mut tx, access.server_id, Event::ChannelsChanged).await?;
    }
    tx.commit().await?;
    app.shown_teams.lock().remove(&channel_id);
    Ok(Json(Done { teams, people }))
}

/// Brings back everyone who is still in the channel of a team. Those channels then go as
/// soon as they are empty.
pub async fn end(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
) -> Result<Json<Vec<Person>>> {
    app.limits.teams(caller.user_id)?;
    let (known, everyone) =
        look_around(&app, channel_id, caller.user_id, Permissions::MOVE_MEMBERS).await?;
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::MOVE_MEMBERS)?;
    let teams = teams_of(&mut tx, channel_id).await?;
    if teams.is_empty() {
        return Err(Error::Conflict("That channel is not split into teams."));
    }
    if teams != known {
        return Err(CHANGED);
    }
    for team in &teams {
        access.require_in(*team, Permissions::MOVE_MEMBERS)?;
    }
    let media = media_of(&app)?;
    // Whoever has not answered yet stayed, and nobody needs to know any more.
    sqlx::query(
        "DELETE FROM team_people p USING teams t
         WHERE t.channel_id = p.team_id AND t.split_from = $1 AND p.asked_until IS NOT NULL",
    )
    .bind(channel_id)
    .execute(&mut *tx)
    .await?;
    sqlx::query("UPDATE teams SET is_ending = true WHERE split_from = $1")
        .bind(channel_id)
        .execute(&mut *tx)
        .await?;
    let sent: Vec<Uuid> = sqlx::query_scalar(
        "SELECT p.user_id FROM team_people p JOIN teams t ON t.channel_id = p.team_id
         WHERE t.split_from = $1 ORDER BY p.user_id",
    )
    .bind(channel_id)
    .fetch_all(&mut *tx)
    .await?;
    // Also who walked into a team's channel by themselves, or they would be left behind.
    let mut away: BTreeSet<Uuid> = everyone.away_from(channel_id).collect();
    away.extend(sent);
    let targets: Vec<(Uuid, Uuid)> = away.into_iter().map(|user| (user, channel_id)).collect();
    let people = send(&app, &mut tx, media, &access, channel_id, &everyone, &targets).await?;
    for person in people.iter().filter(|person| person.result == Outcome::Asked) {
        if let Some(team) = everyone.places_of(person.user_id, channel_id).first() {
            note(&mut tx, *team, person.user_id, Some(caller.user_id)).await?;
        }
    }
    tx.commit().await?;
    Ok(Json(people))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Answer {
    go: bool,
}

/// What someone answers who was asked whether to move.
pub async fn answer(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Answer>,
) -> Result<StatusCode> {
    app.limits.teams_shown(caller.user_id)?;
    let seen = if body.go {
        Some(look_around(&app, channel_id, caller.user_id, Permissions::CONNECT).await?)
    } else {
        None
    };
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    let question: Option<(Uuid, bool, Uuid)> = sqlx::query_as(
        "SELECT p.team_id, t.is_ending, p.asked_by
         FROM team_people p JOIN teams t ON t.channel_id = p.team_id
         WHERE t.split_from = $1 AND p.user_id = $2
             AND p.asked_by IS NOT NULL AND p.asked_until > now()",
    )
    .bind(channel_id)
    .bind(caller.user_id)
    .fetch_optional(&mut *tx)
    .await?;
    let Some((team, is_ending, by)) = question else {
        return Err(Error::Conflict("Nobody is asking you to move any more."));
    };
    forget(&mut tx, channel_id, &[caller.user_id]).await?;
    if let Some((known, everyone)) = seen {
        if teams_of(&mut tx, channel_id).await? != known {
            return Err(CHANGED);
        }
        let to = if is_ending { channel_id } else { team };
        access.require_in(to, Permissions::CONNECT)?;
        temporary::require_seat(&app, &mut tx, &access, to).await?;
        let media = media_of(&app)?;
        let from = everyone.places_of(caller.user_id, to);
        if from.is_empty() {
            return Err(Error::Conflict("You are not in that call."));
        }
        let moves = HashMap::from([(caller.user_id, from.clone())]);
        if take_out(&app, media, &everyone, &moves).await.is_empty() {
            return Err(UNREACHABLE);
        }
        announce(&mut tx, access.server_id, by, caller.user_id, &from, to).await?;
        if !is_ending {
            note(&mut tx, team, caller.user_id, None).await?;
        }
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

fn media_of(app: &App) -> Result<&Media> {
    app.media.as_ref().ok_or(Error::Unavailable("Calls are not set up on this server."))
}

async fn require_not_a_team(db: &mut PgConnection, channel_id: Uuid) -> Result<()> {
    let is_team: bool =
        sqlx::query_scalar("SELECT EXISTS (SELECT FROM teams WHERE channel_id = $1)")
            .bind(channel_id)
            .fetch_one(db)
            .await?;
    if is_team {
        return Err(Error::Conflict("That channel belongs to a team already."));
    }
    Ok(())
}

/// Makes the channel of a team. It follows the same group, or has a copy of the same
/// overrides and roles that are held only there. With `copy_limits`, it opens nothing for anyone.
/// Nobody can knock there, also if they can in the first one.
async fn make(
    db: &mut PgConnection,
    access: &Access,
    split_from: Uuid,
    name: &str,
) -> Result<Uuid> {
    temporary::require_room(db, access.server_id).await?;
    channels::require_room(db, access.server_id, 1).await?;
    let id = Uuid::now_v7();
    channels::insert_like(db, id, split_from, name).await?;
    for query in [
        "INSERT INTO overrides (server_id, channel_id, role_id, user_id, allow, deny)
         SELECT server_id, $1, role_id, user_id, allow, deny FROM overrides WHERE channel_id = $2",
        // Of a channel that has its own. Otherwise those of the group count in both.
        "INSERT INTO place_roles (server_id, channel_id, user_id, role_id)
         SELECT server_id, $1, user_id, role_id FROM place_roles WHERE channel_id = $2",
        "INSERT INTO teams (channel_id, split_from) VALUES ($1, $2)",
    ] {
        sqlx::query(query).bind(id).bind(split_from).execute(&mut *db).await?;
    }
    let entry = Entry::new("channel_created").place(Place::Channel(id)).detail("name", name);
    entry.detail("kind", channels::Kind::Voice).detail("temporary", true).add(db, access).await?;
    Ok(id)
}

/// Whoever is muted in the first channel or was taken out of it, also since the last split, is
/// so in the channels of its teams.
async fn copy_limits(db: &mut PgConnection, split_from: Uuid) -> Result<()> {
    sqlx::query(
        "INSERT INTO call_limits (server_id, channel_id, user_id, kind, set_by)
         SELECT l.server_id, t.channel_id, l.user_id, l.kind, l.set_by
         FROM call_limits l JOIN teams t ON t.split_from = l.channel_id
         WHERE l.channel_id = $1
         ON CONFLICT DO NOTHING",
    )
    .bind(split_from)
    .execute(db)
    .await?;
    Ok(())
}

/// Forgets which teams of this channel these people are in, and what they are asked.
async fn forget(db: &mut PgConnection, channel_id: Uuid, users: &[Uuid]) -> Result<()> {
    sqlx::query(
        "DELETE FROM team_people p USING teams t
         WHERE t.channel_id = p.team_id AND t.split_from = $1 AND p.user_id = ANY($2)",
    )
    .bind(channel_id)
    .bind(users)
    .execute(db)
    .await?;
    Ok(())
}

/// Notes that someone is in a team, or is asked whether to move by `asked_by`.
async fn note(
    db: &mut PgConnection,
    team: Uuid,
    user_id: Uuid,
    asked_by: Option<Uuid>,
) -> Result<()> {
    sqlx::query(
        "INSERT INTO team_people (team_id, user_id, asked_by, asked_until)
         VALUES ($1, $2, $3, CASE WHEN $3 IS NOT NULL THEN now() + make_interval(secs => $4) END)
         ON CONFLICT (team_id, user_id) DO UPDATE
             SET asked_by = excluded.asked_by, asked_until = excluded.asked_until",
    )
    .bind(team)
    .bind(user_id)
    .bind(asked_by)
    .bind(TIME_TO_ANSWER.as_secs_f64())
    .execute(db)
    .await?;
    Ok(())
}

/// Every connection to the channel and to its teams at this moment.
struct Everyone(Vec<Device>);

impl Everyone {
    async fn find(media: &Media, places: &[Uuid]) -> Result<Self> {
        let all = future::try_join_all(places.iter().map(|id| media.devices_in(*id)));
        let all = tokio::time::timeout(MOVE_WITHIN, all).await.map_err(|_| UNREACHABLE)?;
        let all = all.map_err(|error| {
            tracing::warn!(?error, "could not look into the calls of teams");
            UNREACHABLE
        })?;
        Ok(Self(all.into_iter().flatten().collect()))
    }

    /// The channels whose calls this person is in, without `to`.
    fn places_of(&self, user_id: Uuid, to: Uuid) -> Vec<Uuid> {
        let places: BTreeSet<Uuid> =
            self.in_calls().filter(|(user, _)| *user == user_id).map(|(_, id)| id).collect();
        places.into_iter().filter(|id| *id != to).collect()
    }

    /// Everyone in one of the other calls.
    fn away_from(&self, channel_id: Uuid) -> impl Iterator<Item = Uuid> {
        self.in_calls().filter(move |(_, id)| *id != channel_id).map(|(user, _)| user)
    }

    fn in_calls(&self) -> impl Iterator<Item = (Uuid, Uuid)> {
        let devices = self.0.iter().filter(|device| device.is_in_call());
        devices.filter_map(|device| Some((device.owner()?.0, device.channel_id)))
    }

    /// The channel and user of everyone who shares a screen or streams.
    fn sharing(&self, app: &App) -> HashSet<(Uuid, Uuid)> {
        let devices = self.0.iter().filter(|device| device.sharing_screen);
        let shown = devices.filter_map(|device| Some((device.channel_id, device.owner()?.0)));
        let shares = app.keys.shares().into_iter().map(|share| (share.0, share.1));
        let streams = app.keys.running_streams().into_iter().map(|stream| (stream.0, stream.2));
        shown.chain(shares).chain(streams).collect()
    }
}

/// Moves each of these people to a channel, or says that they have to be asked. The answers
/// are in the same order. Fails if nobody could be reached.
async fn send(
    app: &App,
    db: &mut PgConnection,
    media: &Media,
    mover: &Access,
    split_from: Uuid,
    everyone: &Everyone,
    targets: &[(Uuid, Uuid)],
) -> Result<Vec<Person>> {
    let users: Vec<Uuid> = targets.iter().map(|target| target.0).collect();
    let known = Access::find_all(db, mover.server_id, &users).await?;
    let sharing = everyone.sharing(app);
    let from: Vec<Vec<Uuid>> =
        targets.iter().map(|(user, to)| everyone.places_of(*user, *to)).collect();
    let places: BTreeSet<Uuid> =
        targets.iter().map(|target| target.1).chain(from.iter().flatten().copied()).collect();
    // By channel, whom the mover may not move there on their own either.
    let mut protected = HashSet::new();
    for place in places {
        let out = protection::out_of_reach(db, mover, &users, Act::Move, place).await?;
        protected.extend(out.into_iter().map(|user_id| (place, user_id)));
    }
    // As for moving one person: in the channel that they leave, and in the other.
    let may_move = |person: &Access, from: &[Uuid], to: Uuid| {
        from.iter().chain([&to]).all(|place| {
            mover.is_above_in(*place, person) && !protected.contains(&(*place, person.user_id))
        })
    };
    let mut moves = HashMap::new();
    let mut people = Vec::new();
    for (&(user_id, to), from) in targets.iter().zip(from) {
        let is_there = everyone.in_calls().any(|place| place == (user_id, to));
        let result = match known.get(&user_id) {
            _ if from.is_empty() && !is_there => Outcome::Elsewhere,
            // A guest's pass is for one channel.
            None => Outcome::Refused,
            _ if from.is_empty() => Outcome::There,
            Some(person) if !person.channel(to).contains(Permissions::CONNECT) => Outcome::Refused,
            Some(person) if temporary::require_seat(app, db, person, to).await.is_err() => {
                Outcome::Refused
            }
            Some(person)
                if from.iter().any(|id| sharing.contains(&(*id, user_id)))
                    || user_id != mover.user_id && !may_move(person, &from, to) =>
            {
                Outcome::Asked
            }
            Some(_) => {
                moves.insert(user_id, from);
                Outcome::Moved
            }
        };
        people.push(Person { user_id, result });
    }
    let gone = take_out(app, media, everyone, &moves).await;
    if gone.is_empty() && !moves.is_empty() {
        return Err(UNREACHABLE);
    }
    for (person, (user_id, to)) in people.iter_mut().zip(targets) {
        let Some(from) = moves.get(user_id) else { continue };
        if gone.contains(user_id) {
            announce(db, mover.server_id, mover.user_id, *user_id, from, *to).await?;
        } else {
            person.result = Outcome::Refused;
        }
    }
    tracing::debug!(%split_from, moved = gone.len(), "moved people between teams");
    Ok(people)
}

/// Disconnects these people from the calls in `moves`, and returns those who are out. Their
/// apps then join the other call.
async fn take_out(
    app: &App,
    media: &Media,
    everyone: &Everyone,
    moves: &HashMap<Uuid, Vec<Uuid>>,
) -> HashSet<Uuid> {
    let mut gone = HashSet::new();
    // A list first: the compiler cannot follow the lifetimes through a mapped stream.
    let work: Vec<_> =
        moves.iter().map(|(id, from)| take_one_out(app, media, everyone, *id, from)).collect();
    let mut work = stream::iter(work).buffer_unordered(8);
    let all = async {
        while let Some((user_id, done)) = work.next().await {
            match done {
                Ok(()) => drop(gone.insert(user_id)),
                Err(error) => tracing::warn!(?error, "could not move someone"),
            }
        }
    };
    // Whoever is out by then counts, and the others stay.
    let _ = tokio::time::timeout(MOVE_WITHIN, all).await;
    gone
}

async fn take_one_out(
    app: &App,
    media: &Media,
    everyone: &Everyone,
    user_id: Uuid,
    from: &[Uuid],
) -> (Uuid, Result<()>) {
    for &channel_id in from {
        // A stream does not need the call that they leave.
        let goes_on = |device| app.keys.streams(device, channel_id);
        let devices: Vec<Device> =
            everyone.0.iter().filter(|device| device.channel_id == channel_id).cloned().collect();
        if let Err(error) = media.remove_devices(&devices, user_id, goes_on).await {
            return (user_id, Err(error));
        }
    }
    (user_id, Ok(()))
}

/// Tells someone's devices to join the other call, and logs who moved them.
async fn announce(
    db: &mut PgConnection,
    server_id: Uuid,
    by: Uuid,
    user_id: Uuid,
    from: &[Uuid],
    to: Uuid,
) -> Result<()> {
    if by != user_id {
        // One for each channel, because a reader of the log may see only one of them.
        let out = from.iter().map(|id| ("member_moved_out", *id));
        for (action, place) in out.chain([("member_moved_in", to)]) {
            let entry = Entry::new(action).place(Place::Channel(place)).person(user_id);
            entry.add_by(db, server_id, Some(by)).await?;
        }
    }
    for &channel_id in from {
        let news = Personal::CallMoved { channel_id, to_channel_id: to, by };
        events::tell_person(db, user_id, news).await?;
    }
    Ok(())
}

/// Teams that someone shows to the others in a call, without moving anyone. They are in
/// memory only, and go when that person leaves the call.
#[derive(Default)]
pub struct AllShown(Mutex<HashMap<Uuid, Shown>>);

#[derive(Clone, PartialEq, Serialize)]
pub struct Shown {
    by: Uuid,
    teams: Vec<ShownTeam>,
}

#[derive(Clone, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct ShownTeam {
    name: String,
    people: Vec<Uuid>,
}

impl AsRef<[Uuid]> for ShownTeam {
    fn as_ref(&self) -> &[Uuid] {
        &self.people
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Show {
    teams: Vec<ShownTeam>,
}

impl AllShown {
    fn lock(&self) -> MutexGuard<'_, HashMap<Uuid, Shown>> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Those of people who are still in the call. The others are forgotten.
    pub fn now(&self, is_in_call: impl Fn(Uuid, Uuid) -> bool) -> BTreeMap<Uuid, Shown> {
        let mut all = self.lock();
        all.retain(|channel_id, shown| is_in_call(*channel_id, shown.by));
        all.iter().map(|(channel_id, shown)| (*channel_id, shown.clone())).collect()
    }
}

impl Shown {
    /// Without anyone who is not in the call.
    pub fn keep_only(&mut self, is_in_call: impl Fn(Uuid) -> bool) {
        for team in &mut self.teams {
            team.people.retain(|user_id| is_in_call(*user_id));
        }
    }
}

pub async fn show(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(mut body): Json<Show>,
) -> Result<StatusCode> {
    app.limits.teams_shown(caller.user_id)?;
    if !(2..=MOST_TEAMS).contains(&body.teams.len()) {
        return invalid(format!("There must be from 2 to {MOST_TEAMS} teams."));
    }
    check_people(&body.teams)?;
    for team in &mut body.teams {
        team.name = text::name("The team name", &team.name, 60)?;
    }
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    // The names are words that others read.
    access.require_open(channel_id)?;
    drop(db);
    if !app.keys.is_in_call((caller.user_id, caller.session_id), channel_id) {
        return Err(Error::Conflict("This device is not in that channel's call."));
    }
    let mut all = app.shown_teams.lock();
    if !may_replace(&all, &access, channel_id) {
        return Err(Error::Conflict("Someone else shows teams there."));
    }
    all.insert(channel_id, Shown { by: caller.user_id, teams: body.teams });
    Ok(StatusCode::NO_CONTENT)
}

pub async fn hide(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> Result<StatusCode> {
    let mut db = app.db.acquire().await?;
    let access = access::for_channel(&mut db, channel_id, caller.user_id).await?;
    drop(db);
    let mut all = app.shown_teams.lock();
    if !may_replace(&all, &access, channel_id) {
        return Err(Error::Forbidden("You do not have permission to do that."));
    }
    all.remove(&channel_id);
    Ok(StatusCode::NO_CONTENT)
}

fn may_replace(all: &HashMap<Uuid, Shown>, access: &Access, channel_id: Uuid) -> bool {
    all.get(&channel_id).is_none_or(|shown| shown.by == access.user_id)
        || access.channel(channel_id).contains(Permissions::MOVE_MEMBERS)
}

/// What apps show about a channel that is split.
#[derive(Clone, Default, PartialEq, Serialize)]
pub struct SplitNow {
    /// The channels of the teams, in their order.
    teams: Vec<Uuid>,
    /// Everyone was brought back, and the channels go once they are empty.
    is_ending: bool,
    /// Who was asked and has not answered. Only for those who may move people.
    #[serde(skip_serializing_if = "BTreeSet::is_empty")]
    waiting: BTreeSet<Uuid>,
    /// What this person is asked.
    #[serde(skip_serializing_if = "Option::is_none")]
    question: Option<Question>,
    #[serde(skip)]
    questions: BTreeMap<Uuid, Question>,
}

#[derive(Clone, Copy, PartialEq, Serialize)]
struct Question {
    to_channel_id: Uuid,
    by: Uuid,
}

impl SplitNow {
    pub fn seen_by(&self, channel_id: Uuid, access: &Access) -> Self {
        let may_move = access.channel(channel_id).contains(Permissions::MOVE_MEMBERS);
        Self {
            teams: self.teams.iter().filter(|id| access.can_view(**id)).copied().collect(),
            is_ending: self.is_ending,
            waiting: self.questions.keys().filter(|_| may_move).copied().collect(),
            question: self.questions.get(&access.user_id).copied(),
            questions: BTreeMap::new(),
        }
    }
}

/// Every channel that is split now, with its server.
pub async fn find(db: &mut PgConnection) -> Result<Vec<(Uuid, Uuid, SplitNow)>> {
    type Row = (Uuid, Uuid, Uuid, bool, Option<Uuid>, Option<Uuid>);
    let rows: Vec<Row> = sqlx::query_as(
        "SELECT c.server_id, t.split_from, t.channel_id, t.is_ending, p.user_id, p.asked_by
         FROM teams t JOIN channels c ON c.id = t.split_from
         LEFT JOIN team_people p ON p.team_id = t.channel_id
             AND p.asked_by IS NOT NULL AND p.asked_until > now()
         ORDER BY t.split_from, t.channel_id",
    )
    .fetch_all(db)
    .await?;
    let mut found = Vec::<(Uuid, Uuid, SplitNow)>::new();
    for (server_id, split_from, team, is_ending, user_id, asked_by) in rows {
        if found.last().is_none_or(|last| last.1 != split_from) {
            found.push((server_id, split_from, SplitNow { is_ending, ..SplitNow::default() }));
        }
        let Some((_, _, now)) = found.last_mut() else { continue };
        if now.teams.last() != Some(&team) {
            now.teams.push(team);
        }
        if let (Some(user_id), Some(by)) = (user_id, asked_by) {
            let to_channel_id = if is_ending { split_from } else { team };
            now.questions.insert(user_id, Question { to_channel_id, by });
        }
    }
    Ok(found)
}
