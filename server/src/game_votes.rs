//! Messages with a vote on the game and the time of a game night. When it ends, what got the most
//! votes becomes an event. Whoever made it decides a tie.
//!
//! Everyone who can read the message reads the vote and what won. The voice channel and the event
//! are only for people who can see that channel.
//!
//! Everything that changes one happens while its server is locked. What to tell people is stored,
//! so that it survives a restart and waits for their first device.

use std::{
    collections::{BTreeSet, HashMap, hash_map::Entry},
    sync::Arc,
    time::Duration,
};

use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, PgPool, types::JsonValue};
use time::{OffsetDateTime, UtcOffset};
use tokio::sync::broadcast;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result, invalid},
    events::{self, Event, Personal, Wake},
    extract::{Json, Path},
    messages::{self, Message},
    planned, text,
};

type State = axum::extract::State<App>;

const MOST_OPTIONS: usize = 10;
const GAME_CHARS: usize = 100;
const LONGEST: time::Duration = time::Duration::days(14);
/// Those of one person in one server that have no result yet.
const MOST_OPEN: i64 = 10;
/// How many people a message names for each option. `votes` names all of them.
const PEOPLE_SHOWN: i32 = 10;
/// How often to look for those that are over.
const EVERY: Duration = Duration::from_secs(3);

const NOT_CHANGED: Error = Error::Conflict("A vote can't be changed once it is sent.");
const OVER: Error = Error::Conflict("This vote has ended.");

/// Whether the server has to do something about a vote `v`. Everything that asks this again has to
/// hold the server's lock.
macro_rules! is_due {
    () => {
        "((v.state = 'open' AND v.ends_at <= clock_timestamp())
             OR (v.state = 'tie' AND v.decide_by <= clock_timestamp()))"
    };
}

/// Whether nobody decided the tie of a vote `v` in time. It counts at once, whenever the server
/// gets to it.
macro_rules! is_undecided {
    () => {
        "(v.state = 'tie' AND v.decide_by <= clock_timestamp())"
    };
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
enum Stage {
    Open,
    /// The votes are about to be counted.
    Ended,
    /// Whoever made it has to choose.
    Tie,
    Won,
    NoEvent,
}

/// What an app shows of one.
#[derive(Clone, Serialize)]
pub struct GameVote {
    games: Vec<Game>,
    times: Vec<Time>,
    #[serde(with = "time::serde::rfc3339")]
    ends_at: OffsetDateTime,
    state: Stage,
    /// Only for `no_event`: `no_votes`, `too_late` or `cannot_plan`.
    reason: Option<String>,
    /// How many people voted.
    voters: usize,
    /// Only while whoever made it has to decide.
    tie: Option<Tie>,
    /// The places of what won.
    game: Option<usize>,
    time: Option<usize>,
    /// Nothing until `seen_by`, so that forgetting it shows nobody a hidden channel.
    #[serde(flatten)]
    own: Own,
    #[serde(skip)]
    server_id: Uuid,
    #[serde(skip)]
    channel_id: Option<Uuid>,
    #[serde(skip)]
    event_id: Option<Uuid>,
}

/// What depends on who gets it, apart from their own votes.
#[derive(Clone, Default, Serialize)]
struct Own {
    /// The voice channel, if this person can see it.
    channel_id: Option<Uuid>,
    /// The event, if this person can see it.
    event_id: Option<Uuid>,
}

#[derive(Clone, Serialize)]
struct Game {
    name: String,
    #[serde(flatten)]
    votes: Votes,
}

#[derive(Clone, Serialize)]
struct Time {
    #[serde(with = "time::serde::rfc3339")]
    starts_at: OffsetDateTime,
    #[serde(flatten)]
    votes: Votes,
}

#[derive(Clone, Serialize)]
struct Votes {
    votes: usize,
    /// Whether the person who gets this chose it. See `GameVote::seen_by`.
    mine: bool,
    /// Whoever voted first comes first.
    people: Vec<Person>,
    /// Everyone who chose it.
    #[serde(skip)]
    user_ids: Arc<[Uuid]>,
}

#[derive(Clone, Serialize)]
struct Person {
    user_id: Uuid,
    name: String,
}

/// The places of what is left to choose from. One that is alone has won already.
#[derive(Clone, Serialize)]
struct Tie {
    games: Vec<usize>,
    times: Vec<usize>,
    /// Without a choice by then there is no event.
    #[serde(with = "time::serde::rfc3339")]
    until: OffsetDateTime,
}

/// The places with the most votes, or none without any votes. The only one needs none.
fn winners<'a>(votes: impl ExactSizeIterator<Item = &'a Votes> + Clone) -> Vec<usize> {
    let most = votes.clone().map(|option| option.votes).max().unwrap_or(0);
    if most == 0 && votes.len() > 1 {
        return vec![];
    }
    votes.enumerate().filter(|(_, option)| option.votes == most).map(|(at, _)| at).collect()
}

impl GameVote {
    /// Fills in what depends on one person, without the database.
    pub fn seen_by(&mut self, access: &Access) {
        let games = self.games.iter_mut().map(|game| &mut game.votes);
        for option in games.chain(self.times.iter_mut().map(|time| &mut time.votes)) {
            option.mine = option.user_ids.contains(&access.user_id);
        }
        let channel_id = self.channel_id.filter(|id| access.can_view(*id));
        self.own = Own { channel_id, event_id: self.event_id.filter(|_| channel_id.is_some()) };
    }

    fn best_games(&self) -> Vec<usize> {
        winners(self.games.iter().map(|game| &game.votes))
    }

    fn best_times(&self) -> Vec<usize> {
        winners(self.times.iter().map(|time| &time.votes))
    }

    /// Every game, as whoever made it wrote them.
    pub fn written(&self) -> String {
        self.games.iter().map(|game| format!("- {}\n", plain(&game.name))).collect()
    }

    /// What an app that does not know this shows, because it only knows the text of a message.
    fn as_text(&self) -> String {
        // Everyone gets the same text, so it can't be in their own time zone.
        let moment = |time: &Time| {
            let at = time.starts_at.to_offset(UtcOffset::UTC);
            format!("{} {} {:02}:{:02} UTC", at.day(), at.month(), at.hour(), at.minute())
        };
        let times: Vec<String> = self.times.iter().map(moment).collect();
        let result = match (self.state, self.game, self.time) {
            (Stage::Open, ..) => "Update Null9 to vote.".to_owned(),
            (Stage::Won, Some(game), Some(time)) => {
                let game = plain(&self.games[game].name);
                format!("The vote has ended: {game}, {}.", moment(&self.times[time]))
            }
            _ => "The vote has ended.".to_owned(),
        };
        let games = names(self.games.iter().map(|game| &game.name));
        format!("Game night vote. Games: {games}. Times: {}.\n{result}", times.join(", "))
    }
}

/// So that the name of a game mentions nobody.
fn plain(name: &str) -> String {
    name.replace("<@", "< @")
}

fn names<'a>(games: impl Iterator<Item = &'a String>) -> String {
    games.map(|name| plain(name)).collect::<Vec<_>>().join(", ")
}

/// One as an app sends it.
#[derive(Deserialize)]
pub struct Create {
    games: Vec<String>,
    #[serde(deserialize_with = "moments")]
    times: Vec<OffsetDateTime>,
    /// The voice channel of the event.
    channel_id: Uuid,
    #[serde(with = "time::serde::rfc3339")]
    ends_at: OffsetDateTime,
}

fn moments<'de, D: serde::Deserializer<'de>>(from: D) -> Result<Vec<OffsetDateTime>, D::Error> {
    #[derive(Deserialize)]
    struct Moment(#[serde(with = "time::serde::rfc3339")] OffsetDateTime);
    Ok(Vec::<Moment>::deserialize(from)?.into_iter().map(|moment| moment.0).collect())
}

/// One that keeps to the rules, apart from those that depend on the moment.
pub struct New(Create);

impl Create {
    pub fn check(self) -> Result<New> {
        let (games, times) = (self.games.len(), self.times.len());
        if !(1..=MOST_OPTIONS).contains(&games) || !(1..=MOST_OPTIONS).contains(&times) {
            return invalid("A vote has 1 to 10 games and 1 to 10 times.");
        }
        if games == 1 && times == 1 {
            return invalid("Give people at least two games or two times to choose from.");
        }
        let names = self.games.iter().map(|game| text::name("The game", game, GAME_CHARS));
        let names = names.collect::<Result<Vec<_>>>()?;
        // An event starts at a whole second too.
        let whole = |at: &OffsetDateTime| at.replace_nanosecond(0).unwrap_or(*at);
        let moments: Vec<_> = self.times.iter().map(whole).collect();
        if names.iter().collect::<BTreeSet<_>>().len() < games
            || moments.iter().collect::<BTreeSet<_>>().len() < times
        {
            return invalid("Two of the games or times are the same.");
        }
        if moments.iter().any(|at| *at <= self.ends_at) {
            return invalid("The vote has to end before the first time.");
        }
        Ok(New(Self { games: names, times: moments, ..self }))
    }
}

impl New {
    /// What the message is searched by.
    pub fn body(&self) -> String {
        names(self.0.games.iter())
    }

    /// Adds it to a new message.
    pub async fn add(
        &self,
        db: &mut PgConnection,
        access: &Access,
        message_id: Uuid,
    ) -> Result<()> {
        let Create { games, times, channel_id, ends_at } = &self.0;
        let now = OffsetDateTime::now_utc();
        if *ends_at <= now || *ends_at > now + LONGEST {
            return invalid("A vote has to end later than now, and within 14 days.");
        }
        if times.iter().any(|at| *at > now + planned::FURTHEST) {
            return invalid("An event has to start within a year.");
        }
        planned::check_may_plan(db, access, *channel_id).await?;
        let open: i64 = sqlx::query_scalar(concat!(
            "SELECT count(*) FROM game_votes v JOIN messages m ON m.id = v.message_id
             JOIN channels c ON c.id = m.channel_id
             WHERE m.author_id = $1 AND c.server_id = $2 AND v.state IN ('open', 'tie') AND NOT ",
            is_undecided!(),
        ))
        .bind(access.user_id)
        .bind(access.server_id)
        .fetch_one(&mut *db)
        .await?;
        if open >= MOST_OPEN {
            return Err(Error::Conflict("You already have 10 votes. End one of them."));
        }
        sqlx::query("INSERT INTO game_votes (message_id, channel_id, ends_at) VALUES ($1, $2, $3)")
            .bind(message_id)
            .bind(channel_id)
            .bind(ends_at)
            .execute(&mut *db)
            .await?;
        sqlx::query(
            "INSERT INTO game_vote_options (message_id, is_time, position, game, starts_at)
             SELECT $1, false, g.number - 1, g.name, NULL
             FROM unnest($2::text[]) WITH ORDINALITY g (name, number)
             UNION ALL
             SELECT $1, true, t.number - 1, NULL, t.at
             FROM unnest($3::timestamptz[]) WITH ORDINALITY t (at, number)",
        )
        .bind(message_id)
        .bind(games)
        .bind(times)
        .execute(db)
        .await?;
        Ok(())
    }
}

/// Everything that one person chooses, by its place.
#[derive(Deserialize)]
pub struct Choice {
    games: BTreeSet<i16>,
    times: BTreeSet<i16>,
}

#[derive(Deserialize)]
pub struct Decision {
    game: Option<usize>,
    time: Option<usize>,
}

/// One while nothing can change it.
struct Locked {
    message: Message,
    vote: GameVote,
}

/// Finds one and holds everything still, so that votes count one after the other.
async fn lock(db: &mut PgConnection, message_id: Uuid, user_id: Uuid) -> Result<(Locked, Access)> {
    let (message, access) = messages::lock_message(db, message_id, user_id).await?;
    // Read now that nothing can change.
    let vote = load_one(db, message_id).await?;
    Ok((Locked { message, vote }, access))
}

/// Replaces what the caller chose before. Two empty lists take the vote back.
pub async fn choose(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
    Json(body): Json<Choice>,
) -> Result<Json<Message>> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (Locked { message, vote }, access) = lock(&mut tx, message_id, caller.user_id).await?;
    let takes_back = body.games.is_empty() && body.times.is_empty();
    if access.timed_out_until.is_some() && !takes_back {
        return Err(Error::Forbidden("You can't vote during a timeout."));
    }
    if vote.state != Stage::Open {
        return Err(OVER);
    }
    if !takes_back {
        access.require_not_read_only(message.channel_id)?;
    }
    for (chosen, options) in [(&body.games, vote.games.len()), (&body.times, vote.times.len())] {
        if options == 1 && !chosen.is_empty() {
            return invalid("There is only one, so nobody votes for it.");
        }
        if chosen.iter().any(|&at| usize::try_from(at).map_or(true, |at| at >= options)) {
            return invalid("The vote has no such game or time.");
        }
    }
    let games = body.games.into_iter().map(|at| (false, at));
    let (are_times, places): (Vec<bool>, Vec<i16>) =
        games.chain(body.times.into_iter().map(|at| (true, at))).unzip();
    let removed = sqlx::query(
        "DELETE FROM game_vote_choices WHERE message_id = $1 AND user_id = $2
             AND (is_time, position) NOT IN (SELECT * FROM unnest($3::boolean[], $4::smallint[]))",
    )
    .bind(message_id)
    .bind(caller.user_id)
    .bind(&are_times)
    .bind(&places)
    .execute(&mut *tx)
    .await?;
    let added = sqlx::query(
        "INSERT INTO game_vote_choices (message_id, user_id, is_time, position)
         SELECT $1, $2, * FROM unnest($3::boolean[], $4::smallint[]) ON CONFLICT DO NOTHING",
    )
    .bind(message_id)
    .bind(caller.user_id)
    .bind(&are_times)
    .bind(&places)
    .execute(&mut *tx)
    .await?;
    if removed.rows_affected() + added.rows_affected() > 0 {
        tell_apps(&mut tx, access.server_id, message.channel_id, message_id).await?;
    }
    finish(tx, message_id, caller).await
}

/// Ends one before its time. Only for whoever made it: others can at most delete it.
pub async fn end(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
) -> Result<Json<Message>> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (Locked { message, vote }, access) = lock(&mut tx, message_id, caller.user_id).await?;
    if message.author_id != caller.user_id {
        return Err(Error::Forbidden("Only the person who made a vote can end it."));
    }
    if matches!(vote.state, Stage::Open | Stage::Ended) {
        sqlx::query(
            "UPDATE game_votes SET ends_at = least(ends_at, clock_timestamp())
             WHERE message_id = $1",
        )
        .bind(message_id)
        .execute(&mut *tx)
        .await?;
        count(&mut tx, message_id, &vote, Some(caller.user_id), Some(caller.user_id)).await?;
        tell_apps(&mut tx, access.server_id, message.channel_id, message_id).await?;
    }
    finish(tx, message_id, caller).await
}

/// Chooses between those with the same number of votes. Only for whoever made it.
pub async fn decide(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
    Json(body): Json<Decision>,
) -> Result<Json<Message>> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (Locked { message, vote }, access) = lock(&mut tx, message_id, caller.user_id).await?;
    if message.author_id != caller.user_id {
        return Err(Error::Forbidden("Only the person who made a vote can decide it."));
    }
    let Some(tie) = &vote.tie else {
        // It may have been this very choice, and the app did not hear back.
        let is_same = vote.state == Stage::Won
            && body.game.is_none_or(|game| vote.game == Some(game))
            && body.time.is_none_or(|time| vote.time == Some(time));
        return match (vote.state, is_same && (body.game.is_some() || body.time.is_some())) {
            (_, true) => finish(tx, message_id, caller).await,
            (Stage::Open, _) => Err(Error::Conflict("This vote has not ended yet.")),
            _ => Err(Error::Conflict("There is nothing left to decide.")),
        };
    };
    let game = pick(&tie.games, body.game)?;
    let time = pick(&tie.times, body.time)?;
    // If it fails, the tie stays, and they can try again.
    plan(&mut tx, message_id, &vote, &access, (game, time), Some(caller.user_id)).await?;
    tell_apps(&mut tx, access.server_id, message.channel_id, message_id).await?;
    finish(tx, message_id, caller).await
}

fn pick(left: &[usize], chosen: Option<usize>) -> Result<usize> {
    match (left, chosen) {
        (_, Some(chosen)) if left.contains(&chosen) => Ok(chosen),
        (&[only], None) => Ok(only),
        (_, Some(_)) => invalid("Choose one of those with the most votes."),
        (_, None) => invalid("Choose a game and a time where there is a tie."),
    }
}

/// A vote with everyone who voted.
pub async fn votes(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
) -> Result<Json<GameVote>> {
    let mut db = app.db.acquire().await?;
    let (_, access) = messages::find_visible(&mut db, message_id, caller.user_id).await?;
    let found = load(&mut db, &[message_id], i32::MAX).await?.remove(&message_id);
    let mut vote = found.ok_or(Error::NotFound)?;
    vote.seen_by(&access);
    Ok(Json(vote))
}

async fn finish(
    mut tx: sqlx::Transaction<'_, sqlx::Postgres>,
    message_id: Uuid,
    caller: Caller,
) -> Result<Json<Message>> {
    let message = messages::by_id(&mut tx, message_id, caller.user_id).await?;
    tx.commit().await?;
    Ok(Json(message))
}

async fn tell_apps(
    db: &mut PgConnection,
    server_id: Uuid,
    channel: Uuid,
    message: Uuid,
) -> Result<()> {
    events::emit(db, server_id, Event::MessageUpdated { channel, message }).await?;
    Ok(())
}

/// Counts the votes of one that has ended, and plans the event unless there is a tie. `by` is
/// whoever ended it early, who sees the result at once.
async fn count(
    db: &mut PgConnection,
    message_id: Uuid,
    vote: &GameVote,
    author: Option<Uuid>,
    by: Option<Uuid>,
) -> Result<()> {
    let (games, times) = (vote.best_games(), vote.best_times());
    let first = times.iter().map(|&at| vote.times[at].starts_at).min();
    let Some(first) = first.filter(|_| !games.is_empty()) else {
        return no_event(db, message_id, "no_votes", None).await;
    };
    let winner = match (&games[..], &times[..]) {
        (&[game], &[time]) => Some((game, time)),
        _ => None,
    };
    if first <= OffsetDateTime::now_utc() {
        return no_event(db, message_id, "too_late", winner).await;
    }
    let access = match author {
        Some(author) => Access::find(db, vote.server_id, author).await?,
        None => None,
    };
    let Some(access) = access else {
        return no_event(db, message_id, "cannot_plan", winner).await;
    };
    let Some(winner) = winner else {
        sqlx::query("UPDATE game_votes SET state = 'tie', decide_by = $2 WHERE message_id = $1")
            .bind(message_id)
            .bind(first)
            .execute(&mut *db)
            .await?;
        let who = if by == Some(access.user_id) { vec![] } else { vec![access.user_id] };
        return leave_notice(db, message_id, vote.server_id, "tie", &who).await;
    };
    match plan(db, message_id, vote, &access, winner, by).await {
        Err(Error::Internal(detail)) => Err(Error::Internal(detail)),
        // The channel is gone, or this person may not plan events there any more. Nothing was
        // written yet.
        Err(_) => no_event(db, message_id, "cannot_plan", Some(winner)).await,
        Ok(()) => Ok(()),
    }
}

/// Plans the event as if whoever made the vote did it at this moment, and tells those who voted.
async fn plan(
    db: &mut PgConnection,
    message_id: Uuid,
    vote: &GameVote,
    access: &Access,
    (game, time): (usize, usize),
    by: Option<Uuid>,
) -> Result<()> {
    let channel_id = vote.channel_id.ok_or(Error::Conflict("The voice channel was deleted."))?;
    let (title, starts_at) = (&vote.games[game].name, vote.times[time].starts_at);
    // Votes that went with an account can bring an earlier time back into a tie.
    if starts_at <= OffsetDateTime::now_utc() {
        return Err(Error::Conflict("That time has passed."));
    }
    let event_id = planned::from_vote(db, access, channel_id, title, starts_at).await?;
    sqlx::query(
        "UPDATE game_votes SET state = 'won', decide_by = NULL, game = $2, time = $3, event_id = $4
         WHERE message_id = $1",
    )
    .bind(message_id)
    .bind(game as i16)
    .bind(time as i16)
    .bind(event_id)
    .execute(&mut *db)
    .await?;
    let mut voters = vote.voters();
    voters.retain(|id| by != Some(*id));
    leave_notice(db, message_id, vote.server_id, "won", &Vec::from_iter(voters)).await
}

async fn no_event(
    db: &mut PgConnection,
    message_id: Uuid,
    reason: &str,
    winner: Option<(usize, usize)>,
) -> Result<()> {
    sqlx::query(
        "UPDATE game_votes SET state = 'no_event', reason = $2, decide_by = NULL, game = $3,
             time = $4
         WHERE message_id = $1",
    )
    .bind(message_id)
    .bind(reason)
    .bind(winner.map(|(game, _)| game as i16))
    .bind(winner.map(|(_, time)| time as i16))
    .execute(db)
    .await?;
    Ok(())
}

/// Leaves something to tell these people, unless they have left the server. The result takes the
/// place of the tie.
async fn leave_notice(
    db: &mut PgConnection,
    message_id: Uuid,
    server_id: Uuid,
    kind: &str,
    user_ids: &[Uuid],
) -> Result<()> {
    let told: Vec<Uuid> = sqlx::query_scalar(
        "INSERT INTO game_vote_notices (message_id, server_id, user_id, id, kind)
         SELECT $1, server_id, user_id, gen_random_uuid(), $3 FROM members
         WHERE server_id = $2 AND user_id = ANY($4)
         ON CONFLICT (message_id, user_id) DO UPDATE SET id = excluded.id, kind = excluded.kind,
             made_at = excluded.made_at, told = false
         RETURNING user_id",
    )
    .bind(message_id)
    .bind(server_id)
    .bind(kind)
    .bind(user_ids)
    .fetch_all(&mut *db)
    .await?;
    for user_id in told {
        events::tell_person(db, user_id, Personal::EventNews).await?;
    }
    Ok(())
}

/// Fails for a message with a vote, whose votes would otherwise stand for something else.
pub fn refuse_edit(message: &Message) -> Result<()> {
    if message.game_vote.is_some() { Err(NOT_CHANGED) } else { Ok(()) }
}

/// Takes it away from a message, with every vote. An event that came from it stays.
pub async fn remove(db: &mut PgConnection, message_id: Uuid) -> Result<()> {
    sqlx::query("DELETE FROM game_votes WHERE message_id = $1")
        .bind(message_id)
        .execute(db)
        .await?;
    Ok(())
}

/// What it takes to show a vote again after its message was hidden. No votes, and no notices.
pub async fn put_away(db: &mut PgConnection, message_id: Uuid) -> Result<Option<JsonValue>> {
    let vote = sqlx::query_scalar(
        "SELECT to_jsonb(v) || jsonb_build_object('options',
             (SELECT jsonb_agg(to_jsonb(o)) FROM game_vote_options o
              WHERE o.message_id = v.message_id))
         FROM game_votes v WHERE v.message_id = $1",
    );
    Ok(vote.bind(message_id).fetch_optional(db).await?)
}

/// Takes what `put_away` returned. A tie has no votes to decide between any more, so it ends
/// without an event. The voice channel and the event may be gone since.
pub async fn bring_back(db: &mut PgConnection, message_id: Uuid, vote: JsonValue) -> Result<()> {
    sqlx::query(
        "INSERT INTO game_votes (message_id, channel_id, ends_at, state, reason, game, time, event_id)
         SELECT $1, (SELECT id FROM channels WHERE id = v.channel_id), v.ends_at,
             CASE WHEN v.state = 'tie' THEN 'no_event' ELSE v.state END,
             CASE WHEN v.state = 'tie' THEN 'no_votes' ELSE v.reason END,
             v.game, v.time, (SELECT id FROM planned_events WHERE id = v.event_id)
         FROM jsonb_populate_record(NULL::game_votes, $2) v",
    )
    .bind(message_id)
    .bind(&vote)
    .execute(&mut *db)
    .await?;
    sqlx::query(
        "INSERT INTO game_vote_options (message_id, is_time, position, game, starts_at)
         SELECT $1, o.is_time, o.position, o.game, o.starts_at
         FROM jsonb_populate_recordset(NULL::game_vote_options, $2 -> 'options') o",
    )
    .bind(message_id)
    .bind(&vote)
    .execute(db)
    .await?;
    Ok(())
}

/// For someone who is leaving a server: nobody else can decide their ties. Lock the server first.
pub async fn forget_member(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<()> {
    let tied: Vec<(Uuid, Uuid)> = sqlx::query_as(concat!(
        "SELECT v.message_id, c.id FROM game_votes v JOIN messages m ON m.id = v.message_id
         JOIN channels c ON c.id = m.channel_id
         WHERE c.server_id = $1 AND m.author_id = $2 AND v.state = 'tie' AND NOT ",
        is_undecided!(),
        " ORDER BY v.message_id",
    ))
    .bind(server_id)
    .bind(user_id)
    .fetch_all(&mut *db)
    .await?;
    for (message_id, channel_id) in tied {
        no_event(db, message_id, "cannot_plan", None).await?;
        tell_apps(db, server_id, channel_id, message_id).await?;
    }
    Ok(())
}

/// For an account that is being deleted: takes its votes in this server away. A tie that has
/// nothing left to decide is counted again. Lock the server first, and have apps load it again.
pub async fn forget_votes(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<()> {
    let tied: Vec<(Uuid, Option<Uuid>)> = sqlx::query_as(
        "WITH gone AS (
             DELETE FROM game_vote_choices p USING messages m, channels c
             WHERE p.user_id = $1 AND m.id = p.message_id AND c.id = m.channel_id
                 AND c.server_id = $2
             RETURNING p.message_id)
         SELECT v.message_id, m.author_id FROM game_votes v JOIN messages m ON m.id = v.message_id
         WHERE v.state = 'tie' AND v.message_id IN (SELECT message_id FROM gone)
         ORDER BY v.message_id",
    )
    .bind(user_id)
    .bind(server_id)
    .fetch_all(&mut *db)
    .await?;
    for (message_id, author) in tied {
        let vote = load_one(db, message_id).await?;
        let is_settled =
            |tie: &Tie| matches!((tie.games.len(), tie.times.len()), (0, _) | (_, 0) | (1, 1));
        if vote.tie.as_ref().is_some_and(is_settled) {
            count(db, message_id, &vote, author, None).await?;
        }
    }
    Ok(())
}

/// Tells apps that the event of a vote is in another channel. Lock the server first.
pub async fn event_moved(db: &mut PgConnection, server_id: Uuid, event_id: Uuid) -> Result<()> {
    let found: Option<(Uuid, Uuid)> = sqlx::query_as(
        "SELECT m.channel_id, m.id FROM game_votes v JOIN messages m ON m.id = v.message_id
         WHERE v.event_id = $1",
    )
    .bind(event_id)
    .fetch_optional(&mut *db)
    .await?;
    match found {
        Some((channel_id, message_id)) => tell_apps(db, server_id, channel_id, message_id).await,
        None => Ok(()),
    }
}

/// Adds them to the messages that have one, as `viewer` sees them. See `reactions::fill` for
/// None.
pub async fn fill(
    db: &mut PgConnection,
    messages: &mut [Message],
    viewer: Option<Uuid>,
) -> Result<()> {
    let ids: Vec<Uuid> = messages.iter().filter(|m| m.has_game_vote).map(|m| m.id).collect();
    if ids.is_empty() {
        return Ok(());
    }
    let mut found = load(db, &ids, PEOPLE_SHOWN).await?;
    let mut servers: HashMap<Uuid, Option<Access>> = HashMap::new();
    for message in messages {
        let Some(mut vote) = found.remove(&message.id) else { continue };
        message.body = vote.as_text();
        if let Some(viewer) = viewer {
            if let Entry::Vacant(unknown) = servers.entry(vote.server_id) {
                unknown.insert(Access::find(db, vote.server_id, viewer).await?);
            }
            if let Some(access) = &servers[&vote.server_id] {
                vote.seen_by(access);
            }
        }
        message.game_vote = Some(vote);
    }
    Ok(())
}

#[derive(sqlx::FromRow)]
struct Row {
    message_id: Uuid,
    server_id: Uuid,
    channel_id: Option<Uuid>,
    event_id: Option<Uuid>,
    ends_at: OffsetDateTime,
    state: Stage,
    reason: Option<String>,
    decide_by: Option<OffsetDateTime>,
    won_game: Option<i16>,
    won_time: Option<i16>,
    /// Of one option. It has a name or a time.
    name: Option<String>,
    starts_at: Option<OffsetDateTime>,
    user_ids: Vec<Uuid>,
    names: Vec<String>,
}

async fn load_one(db: &mut PgConnection, message_id: Uuid) -> Result<GameVote> {
    let found = load(db, &[message_id], PEOPLE_SHOWN).await?.remove(&message_id);
    found.ok_or(Error::NotFound)
}

/// Votes by the id of their message.
async fn load(
    db: &mut PgConnection,
    message_ids: &[Uuid],
    people: i32,
) -> Result<HashMap<Uuid, GameVote>> {
    let rows: Vec<Row> = sqlx::query_as(concat!(
        "SELECT v.message_id, c.server_id, 
             -- Where the event is now, and nowhere once it is gone.
             CASE WHEN v.state = 'won' THEN e.channel_id ELSE v.channel_id END AS channel_id,
             v.event_id, v.ends_at,
             CASE WHEN v.state = 'open' AND v.ends_at <= clock_timestamp() THEN 'ended'
                  WHEN ",
        is_undecided!(),
        " THEN 'no_event' ELSE v.state END AS state,
             CASE WHEN ",
        is_undecided!(),
        " THEN 'too_late' ELSE v.reason END AS reason,
             v.decide_by, v.game AS won_game, v.time AS won_time,
             o.game AS name, o.starts_at, p.user_ids, p.names
         FROM game_votes v JOIN messages m ON m.id = v.message_id
         JOIN channels c ON c.id = m.channel_id
         LEFT JOIN planned_events e ON e.id = v.event_id
         JOIN game_vote_options o ON o.message_id = v.message_id
         CROSS JOIN LATERAL (
             SELECT coalesce(array_agg(u.id ORDER BY p.created_at, u.id), '{}') AS user_ids,
                 coalesce((array_agg(u.display_name ORDER BY p.created_at, u.id))[1:$2], '{}')
                     AS names
             FROM game_vote_choices p JOIN users u ON u.id = p.user_id
             WHERE (p.message_id, p.is_time, p.position) = (o.message_id, o.is_time, o.position)
         ) p
         WHERE v.message_id = ANY($1) ORDER BY v.message_id, o.is_time, o.position",
    ))
    .bind(message_ids)
    .bind(people)
    .fetch_all(db)
    .await?;
    let mut found = HashMap::<Uuid, GameVote>::new();
    let mut deadlines = HashMap::new();
    for row in rows {
        let vote = found.entry(row.message_id).or_insert_with(|| GameVote {
            games: Vec::new(),
            times: Vec::new(),
            ends_at: row.ends_at,
            state: row.state,
            reason: row.reason,
            voters: 0,
            tie: None,
            game: row.won_game.map(|at| at as usize),
            time: row.won_time.map(|at| at as usize),
            own: Own::default(),
            server_id: row.server_id,
            channel_id: row.channel_id,
            event_id: row.event_id,
        });
        if let (Stage::Tie, Some(until)) = (row.state, row.decide_by) {
            deadlines.insert(row.message_id, until);
        }
        let user_ids: Arc<[Uuid]> = row.user_ids.into();
        // As many as there are names.
        let people = user_ids.iter().copied().zip(row.names);
        let people = people.map(|(user_id, name)| Person { user_id, name }).collect();
        let votes = Votes { votes: user_ids.len(), mine: false, people, user_ids };
        if let Some(name) = row.name {
            vote.games.push(Game { name, votes });
        } else if let Some(starts_at) = row.starts_at {
            vote.times.push(Time { starts_at, votes });
        }
    }
    for (id, vote) in &mut found {
        vote.voters = vote.voters().len();
        vote.tie = deadlines.get(id).map(|&until| Tie {
            games: vote.best_games(),
            times: vote.best_times(),
            until,
        });
    }
    Ok(found)
}

impl GameVote {
    fn voters(&self) -> BTreeSet<Uuid> {
        let games = self.games.iter().map(|game| &game.votes);
        let options = games.chain(self.times.iter().map(|time| &time.votes));
        options.flat_map(|option| option.user_ids.iter().copied()).collect()
    }
}

/// Counts the votes of those that end, for ever.
pub async fn watch(app: App) {
    let mut has_failed = false;
    loop {
        let result = look(&app.db).await;
        if let (Err(error), false) = (&result, has_failed) {
            tracing::warn!(?error, "could not end a vote on a game night, trying again");
        }
        has_failed = result.is_err();
        tokio::time::sleep(EVERY).await;
    }
}

/// Does everything that is due. One that fails does not hold up the others.
async fn look(db: &PgPool) -> Result<()> {
    let due: Vec<(Uuid, Uuid)> = sqlx::query_as(concat!(
        "SELECT c.server_id, v.message_id FROM game_votes v
         JOIN messages m ON m.id = v.message_id JOIN channels c ON c.id = m.channel_id WHERE ",
        is_due!(),
        " ORDER BY v.ends_at, v.message_id",
    ))
    .fetch_all(db)
    .await?;
    let mut result = Ok(());
    for (server_id, message_id) in due {
        match look_at(db, server_id, message_id).await {
            // It was deleted just now.
            Ok(()) | Err(Error::NotFound) => {}
            Err(error) => result = Err(error),
        }
    }
    result
}

async fn look_at(db: &PgPool, server_id: Uuid, message_id: Uuid) -> Result<()> {
    let mut tx = db.begin().await?;
    events::lock_server(&mut tx, server_id).await?;
    // Someone may have ended, decided or deleted it since. One that they ended just now can be a
    // tie that nobody had time to decide.
    let found: Option<(Option<Uuid>, Uuid, String)> = sqlx::query_as(concat!(
        "SELECT m.author_id, m.channel_id, v.state FROM game_votes v
         JOIN messages m ON m.id = v.message_id WHERE v.message_id = $1 AND ",
        is_due!(),
    ))
    .bind(message_id)
    .fetch_optional(&mut *tx)
    .await?;
    let Some((author, channel_id, state)) = found else { return Ok(()) };
    if state == "tie" {
        no_event(&mut tx, message_id, "too_late", None).await?;
    } else {
        let vote = load_one(&mut tx, message_id).await?;
        count(&mut tx, message_id, &vote, author, None).await?;
    }
    tell_apps(&mut tx, server_id, channel_id, message_id).await?;
    tx.commit().await?;
    Ok(())
}

/// Something to tell a person who voted, or who made the vote.
#[derive(PartialEq, Serialize, sqlx::FromRow)]
pub struct Notice {
    /// So that a device shows it once.
    id: Uuid,
    server_id: Uuid,
    server_name: String,
    pub message_id: Uuid,
    /// The one of the message.
    channel_id: Uuid,
    channel_name: String,
    /// `won`, or `tie` for whoever made it.
    kind: String,
    /// Only for `tie`: when it is too late to decide.
    #[serde(with = "time::serde::rfc3339::option")]
    decide_by: Option<OffsetDateTime>,
    /// The rest is only for `won`, as the event is now.
    event_id: Option<Uuid>,
    game: Option<String>,
    #[serde(with = "time::serde::rfc3339::option")]
    starts_at: Option<OffsetDateTime>,
    voice_channel_id: Option<Uuid>,
    voice_channel_name: Option<String>,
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
        "SELECT EXISTS (SELECT FROM game_vote_notices WHERE user_id = $1 AND NOT told)",
    )
    .bind(user_id)
    .fetch_one(&mut *db)
    .await?;
    if !waiting {
        return Ok(());
    }
    let seen: Vec<Uuid> = notices(&mut db, user_id, None).await?.iter().map(|n| n.id).collect();
    let new: Vec<Uuid> = sqlx::query_scalar(
        "UPDATE game_vote_notices SET told = true WHERE id = ANY($1) AND NOT told RETURNING id",
    )
    .bind(seen)
    .fetch_all(&mut *db)
    .await?;
    for notice_id in new {
        let _ = wakes.send(Wake::Personal(user_id, Personal::GameVoteNotice { notice_id }));
    }
    Ok(())
}

/// What a person should be told now, or only the notice `only`. Nothing from a channel that they
/// can't see at this moment, and nothing about an event that they can't see.
pub async fn notices(
    db: &mut PgConnection,
    user_id: Uuid,
    only: Option<Uuid>,
) -> Result<Vec<Notice>> {
    let mut found: Vec<Notice> = sqlx::query_as(
        "SELECT n.id, n.server_id, s.name AS server_name, n.message_id, c.id AS channel_id,
             c.name AS channel_name, n.kind, v.decide_by, e.id AS event_id, e.title AS game,
             e.starts_at, h.id AS voice_channel_id, h.name AS voice_channel_name
         FROM game_vote_notices n JOIN game_votes v ON v.message_id = n.message_id
         JOIN messages m ON m.id = n.message_id JOIN channels c ON c.id = m.channel_id
         JOIN servers s ON s.id = n.server_id
         LEFT JOIN planned_events e ON e.id = v.event_id AND n.kind = 'won'
         LEFT JOIN channels h ON h.id = e.channel_id
         WHERE n.user_id = $1 AND ($2::uuid IS NULL OR n.id = $2)
             AND CASE n.kind WHEN 'tie' THEN v.state = 'tie' AND v.decide_by > now()
                 ELSE e.called_off_at IS NULL AND e.starts_at > now()
                     AND n.made_at > now() - interval '7 days'
                     -- Whoever comes has seen it.
                     AND NOT EXISTS (SELECT FROM event_people p
                                     WHERE p.event_id = e.id AND p.user_id = n.user_id) END
         ORDER BY m.seq DESC, n.message_id",
    )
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
    found.retain(|one| {
        servers[&one.server_id].as_ref().is_some_and(|access| {
            access.can_view(one.channel_id)
                && one.voice_channel_id.is_none_or(|voice| access.can_view(voice))
        })
    });
    Ok(found)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A tie that can be decided for another hour, in a server of its own. Everything has the
    /// same id.
    const TIE: &str = "
        INSERT INTO users (id, username, display_name, password_hash) VALUES ($id, 'ann', '', '');
        INSERT INTO servers (id, name, owner_id) VALUES ($id, '', $id);
        INSERT INTO members (server_id, user_id, joined_seq) VALUES ($id, $id, 0);
        INSERT INTO channels (id, server_id, name, topic, position, kind)
            VALUES ($id, $id, '', '', 0, 'text');
        INSERT INTO messages (id, channel_id, seq, author_id, body, nonce)
            VALUES ($id, $id, 1, $id, '', $id);
        INSERT INTO game_votes (message_id, channel_id, ends_at, state, decide_by)
            VALUES ($id, $id, now() - interval '1 second', 'tie', now() + interval '1 hour');";

    /// Whoever made it ended it between the look for what is due and the lock.
    #[sqlx::test]
    async fn a_tie_that_just_began_is_left_alone(db: PgPool) {
        let id = Uuid::from_u128(1);
        let tie = TIE.replace("$id", &format!("'{id}'"));
        sqlx::raw_sql(sqlx::AssertSqlSafe(tie)).execute(&db).await.unwrap();
        let state = async || {
            let query = "SELECT state FROM game_votes";
            sqlx::query_scalar::<_, String>(query).fetch_one(&db).await.unwrap()
        };
        look_at(&db, id, id).await.unwrap();
        assert_eq!(state().await, "tie");
        sqlx::query("UPDATE game_votes SET decide_by = now()").execute(&db).await.unwrap();
        look_at(&db, id, id).await.unwrap();
        assert_eq!(state().await, "no_event");
    }
}
