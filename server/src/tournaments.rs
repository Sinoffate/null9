//! Tournaments in a channel: who plays, who meets whom, and the results. Everyone who can see
//! the channel can see them.

use std::collections::{HashMap, HashSet};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    auth::Caller,
    brackets::{self, Match, Source},
    error::{Error, Result, invalid},
    events::{self, Event, Personal},
    extract::{Json, Path},
    log::Entry,
    overrides::Place,
    permissions::Permissions,
    text,
};

type State = axum::extract::State<App>;

const MOST_ENTRANTS: usize = 32;
const MOST_IN_A_TEAM: usize = 20;
const MOST_IN_A_CHANNEL: i64 = 50;
const HIGHEST_SCORE: i32 = 1_000_000;

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
pub enum Kind {
    /// The loser is out.
    Knockout,
    /// Everyone plays everyone.
    Everyone,
}

impl Kind {
    fn matches(self, entrants: usize) -> Vec<Match> {
        match self {
            Kind::Knockout => brackets::knockout(entrants),
            Kind::Everyone => brackets::everyone(entrants),
        }
    }
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Tournament {
    id: Uuid,
    channel_id: Uuid,
    title: String,
    kind: Kind,
    made_by: Uuid,
    /// Whether players may enter results as well.
    players_report: bool,
    #[serde(with = "time::serde::rfc3339")]
    created_at: OffsetDateTime,
}

/// Selects `Tournament` from `tournaments t`. The arguments complete the query.
macro_rules! select_tournaments {
    ($more:literal, $rest:literal) => {
        concat!(
            "SELECT t.id, t.channel_id, t.title, t.kind, t.made_by, t.players_report, t.created_at",
            $more,
            " FROM tournaments t ",
            $rest
        )
    };
}

/// Matches refer to an entrant by its place in the list.
#[derive(Serialize, sqlx::FromRow)]
pub struct Entrant {
    /// Empty for one person. Without that person either, they left or took themselves out.
    name: Option<String>,
    user_ids: Vec<Uuid>,
}

/// A tournament with everything in it.
#[derive(Serialize)]
pub struct Full {
    #[serde(flatten)]
    tournament: Tournament,
    entrants: Vec<Entrant>,
    matches: Vec<Shown>,
}

#[derive(Serialize)]
pub struct Shown {
    number: usize,
    round: usize,
    place: usize,
    sides: [Side; 2],
    /// Changes with the result, and with who plays.
    version: i32,
    /// Whether both sides are known and have no earlier match to play.
    is_next: bool,
    result: Option<Outcome>,
}

#[derive(Clone, Copy, PartialEq, Serialize)]
struct Side {
    /// `None` until it is known.
    entrant: Option<usize>,
    /// The match whose winner this is.
    winner_of: Option<usize>,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Outcome {
    /// `None` for a draw.
    #[serde(deserialize_with = "Option::deserialize")]
    winner: Option<usize>,
    /// In the order of the sides.
    scores: Option<[i32; 2]>,
}

/// What is stored about a match.
#[derive(Clone, Copy, Default)]
struct Stored {
    version: i32,
    outcome: Option<Outcome>,
}

#[derive(Serialize)]
pub struct List {
    /// The newest first.
    tournaments: Vec<Summary>,
}

#[derive(Serialize)]
struct Summary {
    #[serde(flatten)]
    tournament: Tournament,
    /// How many there are.
    entrants: i64,
    is_over: bool,
}

#[derive(Deserialize)]
pub struct Create {
    title: String,
    kind: Kind,
    /// The strongest first, if that is known.
    entrants: Vec<NewEntrant>,
}

#[derive(Deserialize)]
struct NewEntrant {
    name: Option<String>,
    #[serde(default)]
    user_ids: Vec<Uuid>,
}

#[derive(Deserialize)]
pub struct Update {
    players_report: bool,
}

#[derive(Deserialize)]
pub struct SetResult {
    /// The one that the person saw.
    version: i32,
    /// `None` takes a result back.
    #[serde(deserialize_with = "Option::deserialize")]
    result: Option<Outcome>,
}

impl Shown {
    fn entrants(&self) -> [Option<usize>; 2] {
        self.sides.map(|side| side.entrant)
    }
}

/// Every match, as far as it is known.
fn board(kind: Kind, entrants: usize, stored: &HashMap<usize, Stored>) -> Vec<Shown> {
    let stored = |number: usize| stored.get(&number).copied().unwrap_or_default();
    // Those with a match before this one that still has to be played.
    let mut busy = HashSet::new();
    let matches = kind.matches(entrants).into_iter().enumerate().map(|(number, m)| {
        let Stored { mut version, outcome } = stored(number);
        let sides = m.sides.map(|source| match source {
            Source::Entrant(entrant) => Side { entrant: Some(entrant), winner_of: None },
            Source::WinnerOf(before) => {
                let before_it = stored(before);
                // So that nobody enters a result for players who have changed since.
                version += before_it.version;
                let entrant = before_it.outcome.and_then(|outcome| outcome.winner);
                Side { entrant, winner_of: Some(before) }
            }
        });
        let players: Vec<usize> = sides.iter().filter_map(|side| side.entrant).collect();
        let is_next = outcome.is_none()
            && players.len() == 2
            && !players.iter().any(|entrant| busy.contains(entrant));
        if outcome.is_none() {
            busy.extend(players);
        }
        let Match { round, place, .. } = m;
        Shown { number, round, place, sides, version, is_next, result: outcome }
    });
    matches.collect()
}

/// Checks a new result for one match, or taking it back.
fn check(kind: Kind, matches: &[Shown], number: usize, result: Option<Outcome>) -> Result<()> {
    let is_after = |m: &&Shown| m.sides.iter().any(|side| side.winner_of == Some(number));
    if matches.iter().find(is_after).is_some_and(|next| next.result.is_some()) {
        return Err(Error::Conflict("The next match has a result already."));
    }
    let Some(result) = result else { return Ok(()) };
    let [Some(first), Some(second)] = matches[number].entrants() else {
        return Err(Error::Conflict("It is not known yet who plays that match."));
    };
    match result.winner {
        Some(winner) if winner != first && winner != second => {
            return invalid("The winner does not play that match.");
        }
        None if kind == Kind::Knockout => return invalid("One side has to win."),
        _ => {}
    }
    if result.scores.is_some_and(|both| both.iter().any(|s| !(0..=HIGHEST_SCORE).contains(s))) {
        return invalid(format!("A score is from 0 to {HIGHEST_SCORE}."));
    }
    Ok(())
}

pub async fn list(app: State, caller: Caller, Path(channel_id): Path<Uuid>) -> Result<Json<List>> {
    #[derive(sqlx::FromRow)]
    struct Row {
        #[sqlx(flatten)]
        tournament: Tournament,
        entrants: i64,
        decided: i64,
    }
    let mut db = app.db.acquire().await?;
    access::for_channel(&mut db, channel_id, caller.user_id).await?;
    let rows: Vec<Row> = sqlx::query_as(select_tournaments!(
        ", (SELECT count(*) FROM tournament_entrants e WHERE e.tournament_id = t.id) AS entrants,
           (SELECT count(*) FROM tournament_results r
            WHERE r.tournament_id = t.id AND r.is_decided) AS decided",
        "WHERE t.channel_id = $1 ORDER BY t.id DESC"
    ))
    .bind(channel_id)
    .fetch_all(&mut *db)
    .await?;
    let tournaments = rows.into_iter().map(|Row { tournament, entrants, decided }| {
        let matches = match tournament.kind {
            Kind::Knockout => entrants - 1,
            Kind::Everyone => entrants * (entrants - 1) / 2,
        };
        Summary { tournament, entrants, is_over: decided == matches }
    });
    Ok(Json(List { tournaments: tournaments.collect() }))
}

pub async fn show(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Full>> {
    // One look at the database for all of it, so that the results fit together.
    let mut tx = app.db.begin_with("BEGIN ISOLATION LEVEL REPEATABLE READ, READ ONLY").await?;
    let channel_id = channel_of(&mut tx, id).await?;
    access::for_channel(&mut tx, channel_id, caller.user_id).await?;
    Ok(Json(load(&mut tx, id).await?))
}

pub async fn create(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Create>,
) -> Result<(StatusCode, Json<Full>)> {
    app.limits.message(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::SEND_MESSAGES)?;
    let title = text::name("The title", &body.title, 100)?;
    let names = names(&body.entrants)?;
    let (numbers, people): (Vec<i16>, Vec<Uuid>) = (0..)
        .zip(&body.entrants)
        .flat_map(|(number, entrant)| entrant.user_ids.iter().map(move |id| (number, *id)))
        .unzip();
    if people.iter().collect::<HashSet<_>>().len() < people.len() {
        return invalid("Someone is in it twice.");
    }
    let all = Access::find_all(&mut tx, access.server_id, &people).await?;
    if !people.iter().all(|id| all.get(id).is_some_and(|person| person.can_view(channel_id))) {
        return invalid("Someone in it can't see this channel.");
    }
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM tournaments WHERE channel_id = $1")
        .bind(channel_id)
        .fetch_one(&mut *tx)
        .await?;
    if count >= MOST_IN_A_CHANNEL {
        return Err(Error::Conflict(
            "This channel is full of tournaments. Delete an old one first.",
        ));
    }

    let id = Uuid::now_v7();
    sqlx::query(
        "INSERT INTO tournaments (id, channel_id, title, kind, made_by) VALUES ($1, $2, $3, $4, $5)",
    )
    .bind(id)
    .bind(channel_id)
    .bind(title)
    .bind(body.kind)
    .bind(caller.user_id)
    .execute(&mut *tx)
    .await?;
    sqlx::query(
        "INSERT INTO tournament_entrants (tournament_id, number, name)
         SELECT $1, place - 1, name FROM unnest($2::text[]) WITH ORDINALITY AS e (name, place)",
    )
    .bind(id)
    .bind(names)
    .execute(&mut *tx)
    .await?;
    sqlx::query(
        "INSERT INTO tournament_players (tournament_id, server_id, number, user_id)
         SELECT $1, $2, * FROM unnest($3::smallint[], $4::uuid[])",
    )
    .bind(id)
    .bind(access.server_id)
    .bind(numbers)
    .bind(people)
    .execute(&mut *tx)
    .await?;
    let full = load(&mut tx, id).await?;
    announce(&mut tx, access.server_id, &full, &[]).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(full)))
}

/// Checks the entrants themselves, but not who the people are.
fn names(entrants: &[NewEntrant]) -> Result<Vec<Option<String>>> {
    if !(2..=MOST_ENTRANTS).contains(&entrants.len()) {
        return invalid(format!("A tournament has 2 to {MOST_ENTRANTS} people or teams."));
    }
    let name = |entrant: &NewEntrant| {
        text::at_most("The number of people in a team", entrant.user_ids.len(), MOST_IN_A_TEAM)?;
        match &entrant.name {
            Some(name) => text::name("The name", name, 40).map(Some),
            None if entrant.user_ids.len() == 1 => Ok(None),
            None => invalid("Give every team and every guest a name."),
        }
    };
    entrants.iter().map(name).collect()
}

/// Chooses who may enter results. Only for whoever runs the tournament.
pub async fn update(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Update>,
) -> Result<Json<Full>> {
    app.limits.message(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (mut full, access) = lock(&mut tx, id, caller).await?;
    access.require_in(full.tournament.channel_id, Permissions::SEND_MESSAGES)?;
    if !runs(&full.tournament, &access) {
        return Err(ONLY_WHOEVER_RUNS_IT);
    }
    if full.tournament.players_report != body.players_report {
        sqlx::query("UPDATE tournaments SET players_report = $2 WHERE id = $1")
            .bind(id)
            .bind(body.players_report)
            .execute(&mut *tx)
            .await?;
        full.tournament.players_report = body.players_report;
        emit(&mut tx, access.server_id, &full.tournament).await?;
        tx.commit().await?;
    }
    Ok(Json(full))
}

/// Enters, corrects or takes back the result of a match. The same one again changes nothing.
pub async fn set_result(
    app: State,
    caller: Caller,
    Path((id, number)): Path<(Uuid, usize)>,
    Json(body): Json<SetResult>,
) -> Result<Json<Full>> {
    app.limits.message(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    // Everyone else who enters one waits here, and then finds another version.
    let (full, access) = lock(&mut tx, id, caller).await?;
    access.require_in(full.tournament.channel_id, Permissions::SEND_MESSAGES)?;
    let shown = full.matches.get(number).ok_or(Error::NotFound)?;
    let runs = runs(&full.tournament, &access);
    let plays = shown
        .entrants()
        .iter()
        .flatten()
        .any(|entrant| full.entrants[*entrant].user_ids.contains(&caller.user_id));
    if !runs && !(plays && full.tournament.players_report) {
        return Err(Error::Forbidden("You may not enter a result for that match."));
    }
    if shown.result == body.result {
        return Ok(Json(full));
    }
    if shown.version != body.version {
        return Err(Error::Conflict("That match has just changed. Look at it again."));
    }
    if !runs && shown.result.is_some() {
        return Err(Error::Forbidden(
            "Only the person who runs the tournament can correct a result.",
        ));
    }
    check(full.tournament.kind, &full.matches, number, body.result)?;

    let scores = body.result.and_then(|result| result.scores);
    sqlx::query(
        "INSERT INTO tournament_results AS r
             (tournament_id, number, version, is_decided, winner, score_first, score_second)
         VALUES ($1, $2, 1, $3, $4, $5, $6)
         ON CONFLICT (tournament_id, number) DO UPDATE SET version = r.version + 1,
             is_decided = excluded.is_decided, winner = excluded.winner,
             score_first = excluded.score_first, score_second = excluded.score_second",
    )
    .bind(id)
    .bind(number as i16)
    .bind(body.result.is_some())
    .bind(body.result.and_then(|result| result.winner).map(|winner| winner as i16))
    .bind(scores.map(|both| both[0]))
    .bind(scores.map(|both| both[1]))
    .execute(&mut *tx)
    .await?;
    let now = load(&mut tx, id).await?;
    announce(&mut tx, access.server_id, &now, &full.matches).await?;
    tx.commit().await?;
    Ok(Json(now))
}

/// Takes the caller out of it. Their matches and results stay, without them.
pub async fn leave(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let (full, access) = lock(&mut tx, id, caller).await?;
    let left =
        sqlx::query("DELETE FROM tournament_players WHERE tournament_id = $1 AND user_id = $2")
            .bind(id)
            .bind(caller.user_id)
            .execute(&mut *tx)
            .await?;
    if left.rows_affected() > 0 {
        emit(&mut tx, access.server_id, &full.tournament).await?;
        tx.commit().await?;
    }
    Ok(StatusCode::NO_CONTENT)
}

pub async fn delete(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let (Full { tournament, .. }, access) = lock(&mut tx, id, caller).await?;
    if !runs(&tournament, &access) {
        return Err(ONLY_WHOEVER_RUNS_IT);
    }
    sqlx::query("DELETE FROM tournaments WHERE id = $1").bind(id).execute(&mut *tx).await?;
    emit(&mut tx, access.server_id, &tournament).await?;
    if tournament.made_by != caller.user_id {
        Entry::new("tournament_deleted")
            .place(Place::Channel(tournament.channel_id))
            .person(tournament.made_by)
            .add(&mut tx, &access)
            .await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

const ONLY_WHOEVER_RUNS_IT: Error =
    Error::Forbidden("Only the person who runs the tournament can do that.");

/// Whoever made it runs it, and so do those who keep order in the channel.
fn runs(tournament: &Tournament, access: &Access) -> bool {
    tournament.made_by == access.user_id
        || access.channel(tournament.channel_id).contains(Permissions::MANAGE_MESSAGES)
}

async fn channel_of(db: &mut PgConnection, id: Uuid) -> Result<Uuid> {
    let query = "SELECT channel_id FROM tournaments WHERE id = $1";
    Ok(sqlx::query_scalar(query).bind(id).fetch_one(db).await?)
}

/// Nothing in it, or in its server, changes until the transaction ends.
async fn lock(db: &mut PgConnection, id: Uuid, caller: Caller) -> Result<(Full, Access)> {
    let channel_id = channel_of(db, id).await?;
    let access = access::lock_for_channel(db, channel_id, caller.user_id).await?;
    Ok((load(db, id).await?, access))
}

async fn load(db: &mut PgConnection, id: Uuid) -> Result<Full> {
    let tournament: Tournament = sqlx::query_as(select_tournaments!("", "WHERE t.id = $1"))
        .bind(id)
        .fetch_one(&mut *db)
        .await?;
    let entrants: Vec<Entrant> = sqlx::query_as(
        "SELECT name, ARRAY(SELECT p.user_id FROM tournament_players p
             WHERE p.tournament_id = e.tournament_id AND p.number = e.number
             ORDER BY p.user_id) AS user_ids
         FROM tournament_entrants e WHERE tournament_id = $1 ORDER BY number",
    )
    .bind(id)
    .fetch_all(&mut *db)
    .await?;
    type Row = (i16, i32, bool, Option<i16>, Option<i32>, Option<i32>);
    let rows: Vec<Row> = sqlx::query_as(
        "SELECT number, version, is_decided, winner, score_first, score_second
         FROM tournament_results WHERE tournament_id = $1",
    )
    .bind(id)
    .fetch_all(&mut *db)
    .await?;
    let stored = rows.into_iter().map(|(number, version, is_decided, winner, first, second)| {
        let outcome = is_decided.then(|| Outcome {
            winner: winner.map(|winner| winner as usize),
            scores: first.zip(second).map(|(first, second)| [first, second]),
        });
        (number as usize, Stored { version, outcome })
    });
    let matches = board(tournament.kind, entrants.len(), &stored.collect());
    Ok(Full { tournament, entrants, matches })
}

async fn emit(db: &mut PgConnection, server_id: Uuid, tournament: &Tournament) -> Result<()> {
    let event =
        Event::TournamentChanged { channel: tournament.channel_id, tournament: tournament.id };
    events::emit(db, server_id, event).await.map(|_| ())
}

/// Tells everyone that it changed, and players that their next match can start now, if that
/// was not so `before`.
async fn announce(
    db: &mut PgConnection,
    server_id: Uuid,
    full: &Full,
    before: &[Shown],
) -> Result<()> {
    let Full { tournament, entrants, matches } = full;
    emit(db, server_id, tournament).await?;
    let mut told = Vec::new();
    for shown in matches.iter().filter(|shown| shown.is_next) {
        let old = before.get(shown.number).filter(|old| old.is_next);
        for entrant in shown.entrants().into_iter().flatten() {
            let knew = old.is_some_and(|old| old.entrants().contains(&Some(entrant)));
            if !knew {
                told.extend(entrants[entrant].user_ids.iter().map(|id| (*id, shown.number)));
            }
        }
    }
    let people: Vec<Uuid> = told.iter().map(|(id, _)| *id).collect();
    let all = Access::find_all(db, server_id, &people).await?;
    let channel_id = tournament.channel_id;
    for (person, number) in told {
        // They may have lost sight of the channel since they were put into it.
        if all.get(&person).is_some_and(|access| access.can_view(channel_id)) {
            let news = Personal::MatchReady { channel_id, tournament_id: tournament.id, number };
            events::tell_person(db, person, news).await?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_size_can_be_played_to_the_end() {
        for kind in [Kind::Knockout, Kind::Everyone] {
            for n in 2..=MOST_ENTRANTS {
                let mut stored = HashMap::new();
                let mut played = 0;
                // Always the last of those that can start, so not in the order of the list.
                while let Some(m) = board(kind, n, &stored).iter().rfind(|m| m.is_next) {
                    let matches = board(kind, n, &stored);
                    let winner = m.sides[played % 2].entrant;
                    let outcome = Outcome { winner, scores: None };
                    check(kind, &matches, m.number, Some(outcome)).unwrap();
                    let before =
                        stored.insert(m.number, Stored { version: 1, outcome: Some(outcome) });
                    assert!(before.is_none(), "{kind:?} of {n}: played twice");
                    played += 1;
                }
                let matches = board(kind, n, &stored);
                assert_eq!(played, matches.len(), "{kind:?} of {n}");
                assert!(matches.iter().all(|m| m.result.is_some()), "{kind:?} of {n}");
                // Now only results that nothing hangs on can still be corrected.
                for m in &matches {
                    let is_free = kind == Kind::Everyone || m.number == n - 2;
                    let other = Outcome { winner: m.sides[0].entrant, scores: Some([5, 0]) };
                    for change in [None, Some(other)] {
                        assert_eq!(check(kind, &matches, m.number, change).is_ok(), is_free);
                    }
                }
            }
        }
    }

    #[test]
    fn nobody_has_two_matches_at_once() {
        for n in 2..=MOST_ENTRANTS {
            let matches = board(Kind::Everyone, n, &HashMap::new());
            let busy: Vec<usize> = matches
                .iter()
                .filter(|m| m.is_next)
                .flat_map(|m| m.entrants().into_iter().flatten())
                .collect();
            assert_eq!(busy.iter().collect::<HashSet<_>>().len(), busy.len(), "{n}");
            assert!(busy.len() >= n / 2 * 2, "{n}: as many as can play");
        }
    }
}
