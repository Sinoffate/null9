//! Messages that ask who is up for a game. People say that they are in. Once it is full and its
//! time has come, or when whoever asked starts it, it gets a voice channel and everyone who is
//! in is told. Nobody is put into a call: they join it like any other.
//!
//! Everything that changes one happens while its server is locked, so that two people can't both
//! take the last place. What to tell people is stored, so that it survives a restart and waits
//! for their first device.

use std::{
    collections::{HashMap, hash_map::Entry},
    fmt::Write,
    time::Duration,
};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, PgPool, types::JsonValue};
use time::OffsetDateTime;
use tokio::sync::broadcast;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    channels::{self, Kind},
    error::{Error, Result, invalid},
    events::{self, Event, Personal, Wake},
    extract::{Json, Path},
    messages::{self, Message},
    permissions::Permissions,
    spots::{self, Person, Plan, StandBy, Wanted},
    text,
};

type State = axum::extract::State<App>;

pub const GAME_CHARS: usize = 100;
/// With whoever asks.
const PLACES: std::ops::RangeInclusive<i16> = 2..=25;
/// Anything later is an event.
const FURTHEST: time::Duration = time::Duration::days(7);
/// Those of one person in one server.
const MOST_OPEN: i64 = 10;
/// How often to look for those that start, end or have reached their time.
const EVERY: Duration = Duration::from_secs(3);

/// What someone needs in a voice channel, or in the group where a new one will be.
const JOIN: Permissions = Permissions::VIEW_CHANNEL.and(Permissions::CONNECT);

const NOT_CHANGED: Error = Error::Conflict("This can't be changed once it is sent.");
const OVER: Error = Error::Conflict("That is over.");
const NOT_ALLOWED: Error = Error::Forbidden("You may not join voice channels there.");
const FULL: Error = Error::Refused(StatusCode::CONFLICT, "full", "It is full now.");
const NO_CHANNEL: Error = Error::Conflict("Choose a voice channel to start in.");

/// For an ask `a`. It counts as over at once, whenever the server gets to it.
macro_rules! is_past {
    () => {
        "(a.starts_at + interval '2 hours' <= clock_timestamp())"
    };
}
pub(crate) use is_past;

/// The state of an ask `a`.
macro_rules! state {
    () => {
        concat!("CASE WHEN a.state = 'open' AND ", is_past!(), " THEN 'ended' ELSE a.state END")
    };
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
enum Stage {
    Open,
    Started,
    /// Not enough people came together in time.
    Ended,
    TakenBack,
}

/// What an app shows of one.
#[derive(Clone, Serialize)]
pub struct Players {
    /// The body of the message as it was written.
    game: String,
    places: i16,
    /// Null for one that is for now.
    #[serde(with = "time::serde::rfc3339::option")]
    starts_at: Option<OffsetDateTime>,
    /// When it ends if it has not started.
    #[serde(with = "time::serde::rfc3339")]
    ends_at: OffsetDateTime,
    state: Stage,
    #[serde(with = "time::serde::rfc3339::option")]
    started_at: Option<OffsetDateTime>,
    /// Whether it opens a new voice channel.
    new_channel: bool,
    /// It could not open one. Whoever asked has to choose another.
    needs_channel: bool,
    /// Whoever asked, and then the others in the order in which they said so.
    people: Vec<Person>,
    /// Who plays what, if whoever asked wants to know. Then everyone who is in has a spot.
    #[serde(flatten)]
    spots: spots::Spots,
    /// Nothing until `seen_by`, so that forgetting it shows nobody a hidden channel.
    #[serde(flatten)]
    own: Own,
    #[serde(skip)]
    server_id: Uuid,
    #[serde(skip)]
    channel_id: Option<Uuid>,
    /// Where a new channel will be.
    #[serde(skip)]
    group_id: Option<Uuid>,
}

/// What depends on who gets it.
#[derive(Clone, Default, Serialize)]
struct Own {
    /// Whether this person is in.
    mine: bool,
    /// Whether they could join the voice channel.
    may_join: bool,
    /// The voice channel, if there is one and they can see it.
    channel_id: Option<Uuid>,
}

fn people(ids: Vec<Uuid>, names: Vec<String>) -> Vec<Person> {
    ids.into_iter().zip(names).map(|(user_id, name)| Person { user_id, name }).collect()
}

/// Whether someone could join the voice channel, or a new one in the group. Without either, it
/// is not known yet where people will meet.
fn may_join(access: &Access, channel_id: Option<Uuid>, group_id: Option<Uuid>) -> bool {
    let held = channel_id.or(group_id).map_or(access.server, |place| access.channel(place));
    held.contains(JOIN)
}

impl Players {
    /// Whether apps still offer to join. What someone may do then has to be looked up at that
    /// moment, because a timeout ends without an event.
    pub fn is_going_on(&self) -> bool {
        matches!(self.state, Stage::Open | Stage::Started)
    }

    /// Fills in what depends on one person, without the database.
    pub fn seen_by(&mut self, access: &Access) {
        self.own = Own {
            mine: self.people.iter().any(|person| person.user_id == access.user_id),
            may_join: may_join(access, self.channel_id, self.group_id),
            channel_id: self.channel_id.filter(|id| access.can_view(*id)),
        };
    }

    /// Everything that whoever asked wrote.
    pub fn written(&self) -> String {
        let Some(spots) = &self.spots.spots else { return self.game.clone() };
        let mut text = format!("{}\n\n", self.game);
        for spot in spots {
            // Only the game mentions people.
            let _ = writeln!(text, "- {}", spot.name.replace("<@", "< @"));
        }
        text
    }

    /// What an app that does not know this shows, because it only knows the text of a message.
    fn as_text(&self) -> String {
        let when = if self.starts_at.is_some() { "Later" } else { "Now" };
        let then = match (self.state, &self.spots.spots) {
            (Stage::Open, None) => "Update Null9 to join in.",
            (Stage::Open, Some(_)) => "Update Null9 to take a spot.",
            (Stage::Started, _) => "It has started.",
            (Stage::Ended | Stage::TakenBack, _) => "It has ended.",
        };
        if let Some(spots) = &self.spots.spots {
            let spots: Vec<_> = spots.iter().map(|s| format!("{} {}", s.name, s.places)).collect();
            let spots = spots.join(", ");
            return format!("Who's up for {}? {when}.\n{spots}. {then}", self.game);
        }
        format!("Who's up for {}? {when}, {} players.\n{then}", self.game, self.places)
    }
}

/// One as an app sends it. The game is the body of the message.
#[derive(Deserialize)]
pub struct Create {
    /// With spots it is their sum, and can be left out.
    places: Option<i16>,
    #[serde(default)]
    spots: Vec<Wanted>,
    /// Which of them whoever asks takes, counted from 0.
    spot: Option<usize>,
    /// Left out: now.
    #[serde(default, with = "time::serde::rfc3339::option")]
    starts_at: Option<OffsetDateTime>,
    /// A voice channel that exists. Left out: a new one.
    channel_id: Option<Uuid>,
}

/// One that keeps to the rules, apart from those that depend on the moment.
pub struct New {
    pub game: String,
    places: i16,
    spots: Vec<Wanted>,
    spot: usize,
    starts_at: Option<OffsetDateTime>,
    channel_id: Option<Uuid>,
}

fn check_places(places: i16) -> Result<()> {
    if PLACES.contains(&places) { Ok(()) } else { invalid("2 to 25 people can play, with you.") }
}

impl Create {
    pub fn check(self, game: &str) -> Result<New> {
        let game = text::name("The game", game, GAME_CHARS)?;
        let spots = spots::checked(self.spots)?;
        let (places, spot) = if spots.is_empty() {
            if self.spot.is_some() {
                return invalid("There are no spots.");
            }
            (self.places.unwrap_or_default(), 0)
        } else {
            let sum = spots::sum(&spots);
            if self.places.is_some_and(|places| places != sum) {
                return invalid("As many people play as there are spots.");
            }
            match self.spot {
                Some(spot) if spot < spots.len() => (sum, spot),
                _ => return invalid("Choose the spot that you take."),
            }
        };
        check_places(places)?;
        Ok(New {
            game,
            places,
            spots,
            spot,
            starts_at: self.starts_at,
            channel_id: self.channel_id,
        })
    }
}

impl New {
    /// Adds it to a new message in `text_channel`, with whoever asks as the first one in.
    pub async fn add(
        &self,
        app: &App,
        db: &mut PgConnection,
        access: &Access,
        message_id: Uuid,
        text_channel: Uuid,
    ) -> Result<()> {
        let now = OffsetDateTime::now_utc();
        if self.starts_at.is_some_and(|at| at <= now || at > now + FURTHEST) {
            return invalid("Choose a time later than now, and within a week.");
        }
        if app.media.is_none() {
            return Err(Error::Unavailable("Calls are not set up on this server."));
        }
        match self.channel_id {
            Some(id) => check_channel(db, access, id).await?,
            None => check_group(access, group_of(db, text_channel).await?).map(|_| ())?,
        }
        let open: i64 = sqlx::query_scalar(concat!(
            "SELECT count(*) FROM player_asks a JOIN messages m ON m.id = a.message_id
             JOIN channels c ON c.id = m.channel_id
             WHERE m.author_id = $1 AND c.server_id = $2 AND a.state = 'open' AND NOT ",
            is_past!(),
        ))
        .bind(access.user_id)
        .bind(access.server_id)
        .fetch_one(&mut *db)
        .await?;
        if open >= MOST_OPEN {
            return Err(Error::Conflict("You already look for players 10 times. Take one back."));
        }
        sqlx::query(
            "INSERT INTO player_asks
                 (message_id, places, starts_at, is_for_now, makes_channel, channel_id, told_of_time)
             VALUES ($1, $2, coalesce($3, now()), $3 IS NULL, $4 IS NULL, $4, $3 IS NULL)",
        )
        .bind(message_id)
        .bind(self.places)
        .bind(self.starts_at)
        .bind(self.channel_id)
        .execute(&mut *db)
        .await?;
        put_in(db, message_id, access).await?;
        let plan = Plan::Ask(message_id);
        if let Some(spot) = spots::add(db, plan, &self.spots).await?.get(self.spot) {
            spots::take(db, plan, access.user_id, Some(*spot)).await?;
        }
        Ok(())
    }
}

async fn put_in(db: &mut PgConnection, message_id: Uuid, access: &Access) -> Result<()> {
    sqlx::query(
        "INSERT INTO player_ask_people (message_id, server_id, user_id) VALUES ($1, $2, $3)",
    )
    .bind(message_id)
    .bind(access.server_id)
    .bind(access.user_id)
    .execute(db)
    .await?;
    Ok(())
}

async fn group_of(db: &mut PgConnection, channel_id: Uuid) -> Result<Option<Uuid>> {
    let query = "SELECT group_id FROM channels WHERE id = $1";
    Ok(sqlx::query_scalar(query).bind(channel_id).fetch_one(db).await?)
}

/// Whoever asks has to be able to join the channel that they choose.
async fn check_channel(db: &mut PgConnection, access: &Access, channel_id: Uuid) -> Result<()> {
    let kind: Option<Kind> =
        sqlx::query_scalar("SELECT kind FROM channels WHERE id = $1 AND server_id = $2")
            .bind(channel_id)
            .bind(access.server_id)
            .fetch_optional(db)
            .await?;
    let kind = kind.ok_or(Error::NotFound)?;
    access.require_in(channel_id, Permissions::VIEW_CHANNEL)?;
    if kind != Kind::Voice {
        return invalid("Choose a voice channel.");
    }
    access.require_in(channel_id, Permissions::CONNECT)
}

/// Whether someone can have a new channel made in this group, which is then theirs.
fn check_group(access: &Access, group_id: Option<Uuid>) -> Result<Uuid> {
    let Some(group_id) = group_id else {
        return invalid("This channel is in no group, so choose a voice channel.");
    };
    if !access.channel(group_id).contains(JOIN | Permissions::MAKE_TEMPORARY_CHANNELS) {
        return Err(Error::Forbidden(
            "You can't make a temporary channel here. Choose a voice channel.",
        ));
    }
    Ok(group_id)
}

/// Fails for someone who can't ask for players in any channel of this server at the moment.
pub async fn require_asking(app: &App, db: &mut PgConnection, access: &Access) -> Result<()> {
    const ASK: Permissions = Permissions::VIEW_CHANNEL.and(Permissions::SEND_MESSAGES);
    let channels: Vec<(Uuid, Kind, Option<Uuid>)> =
        sqlx::query_as("SELECT id, kind, group_id FROM channels WHERE server_id = $1")
            .bind(access.server_id)
            .fetch_all(db)
            .await?;
    let has_channel = channels
        .iter()
        .any(|(id, kind, _)| *kind == Kind::Voice && access.channel(*id).contains(JOIN));
    let may_ask = channels.iter().any(|(id, kind, group_id)| {
        *kind == Kind::Text
            && access.channel(*id).contains(ASK)
            && (has_channel || check_group(access, *group_id).is_ok())
    });
    if app.media.is_some() && may_ask {
        return Ok(());
    }
    Err(Error::Forbidden("You do not have permission to do that."))
}

#[derive(Deserialize)]
pub struct Answer {
    /// Whether the caller is in.
    #[serde(rename = "in")]
    is_in: bool,
    /// The one to take. Left out: the one that they have, or the first that is open.
    spot_id: Option<Uuid>,
}

#[derive(Deserialize)]
pub struct Change {
    spots: Vec<Wanted>,
}

#[derive(Deserialize)]
pub struct Start {
    /// Another voice channel than the one that was planned.
    channel_id: Option<Uuid>,
}

/// One as it is stored, while nothing can change it.
#[derive(sqlx::FromRow)]
struct Ask {
    message_id: Uuid,
    server_id: Uuid,
    /// The one of the message.
    text_channel: Uuid,
    group_id: Option<Uuid>,
    author_id: Option<Uuid>,
    game: String,
    places: i16,
    state: Stage,
    is_time: bool,
    makes_channel: bool,
    channel_id: Option<Uuid>,
    needs_channel: bool,
    told_of_time: bool,
    has_spots: bool,
    /// Whoever is in.
    user_ids: Vec<Uuid>,
}

impl Ask {
    /// Lock the server first.
    async fn load(db: &mut PgConnection, message_id: Uuid) -> Result<Self> {
        let found = sqlx::query_as(concat!(
            "SELECT a.message_id, c.server_id, c.id AS text_channel, c.group_id, m.author_id,
                 m.body AS game, a.places, ",
            state!(),
            " AS state, a.starts_at <= clock_timestamp() AS is_time, a.makes_channel,
                 a.channel_id, a.needs_channel, a.told_of_time,
                 EXISTS (SELECT FROM spots s WHERE s.message_id = a.message_id) AS has_spots,
                 ARRAY(SELECT user_id FROM player_ask_people p
                       WHERE p.message_id = a.message_id) AS user_ids
             FROM player_asks a JOIN messages m ON m.id = a.message_id
             JOIN channels c ON c.id = m.channel_id WHERE a.message_id = $1",
        ))
        .bind(message_id)
        .fetch_one(db)
        .await?;
        Ok(found)
    }

    fn plan(&self) -> Plan {
        Plan::Ask(self.message_id)
    }

    fn is_full(&self) -> bool {
        self.user_ids.len() >= self.places as usize
    }

    fn may_be_joined_by(&self, access: &Access) -> bool {
        may_join(access, self.channel_id, self.group_id.filter(|_| self.makes_channel))
    }

    /// Takes out whoever can't see the message any more. They could not give their place back,
    /// and would not hear that it starts. Returns whether there was someone.
    async fn forget_unseeing(&self, db: &mut PgConnection) -> Result<bool> {
        let access = Access::find_all(db, self.server_id, &self.user_ids).await?;
        let can_see = |id| access.get(id).is_some_and(|access| access.can_view(self.text_channel));
        let gone: Vec<Uuid> = self
            .user_ids
            .iter()
            .filter(|id| Some(**id) != self.author_id && !can_see(id))
            .copied()
            .collect();
        if gone.is_empty() {
            return Ok(false);
        }
        let open = spots::open(db, self.plan()).await?;
        let query = "DELETE FROM player_ask_people WHERE message_id = $1 AND user_id = ANY($2)";
        sqlx::query(query).bind(self.message_id).bind(gone).execute(&mut *db).await?;
        // Without a name: they did not give it back themselves.
        spots::tell_opened(db, self.plan(), &open, None).await?;
        Ok(true)
    }

    /// Call it after every change.
    async fn tell_apps(&self, db: &mut PgConnection) -> Result<()> {
        // It needs none while there is a place again.
        sqlx::query(
            "UPDATE player_asks a SET needs_channel = false WHERE message_id = $1 AND needs_channel
                 AND places > (SELECT count(*) FROM player_ask_people p
                               WHERE p.message_id = a.message_id)",
        )
        .bind(self.message_id)
        .execute(&mut *db)
        .await?;
        let event = Event::MessageUpdated { channel: self.text_channel, message: self.message_id };
        events::emit(db, self.server_id, event).await?;
        Ok(())
    }

    /// Finds out where people will meet, with what whoever asked may do at this moment. Changes
    /// nothing yet.
    async fn find_place(
        &self,
        app: &App,
        db: &mut PgConnection,
        chosen: Option<Uuid>,
    ) -> Result<Place> {
        let author = self.author_id.ok_or(Error::NotFound)?;
        let access = Access::load(db, self.server_id, author).await?;
        match chosen.or(self.channel_id) {
            Some(id) => {
                check_channel(db, &access, id).await?;
                Ok(Place::Channel(id))
            }
            None if self.makes_channel => {
                let group_id = check_group(&access, self.group_id)?;
                channels::check_temporary(app, db, &access).await?;
                Ok(Place::NewIn(group_id, Box::new(access)))
            }
            None => Err(NO_CHANNEL),
        }
    }

    /// Opens the voice channel and tells everyone who is in.
    async fn start_in(&self, db: &mut PgConnection, place: Place) -> Result<()> {
        let channel_id = match place {
            Place::Channel(id) => id,
            Place::NewIn(group_id, access) => {
                channels::make_temporary(db, &access, group_id, &channel_name(&self.game)).await?
            }
        };
        sqlx::query(
            "UPDATE player_asks SET state = 'started', started_at = now(), channel_id = $2,
                 needs_channel = false
             WHERE message_id = $1",
        )
        .bind(self.message_id)
        .bind(channel_id)
        .execute(&mut *db)
        .await?;
        spots::close(db, self.plan()).await?;
        leave_notice(db, self.message_id, "started", &self.user_ids).await
    }

    /// Starts one that is full and whose time has come. If it has no channel to open, whoever
    /// asked is told once, and it is tried again later. Returns whether something changed.
    async fn start_if_ready(&self, app: &App, db: &mut PgConnection) -> Result<bool> {
        if self.state != Stage::Open || !self.is_time || !self.is_full() {
            return Ok(false);
        }
        match self.find_place(app, db, None).await {
            Ok(place) => {
                self.start_in(db, place).await?;
                return Ok(true);
            }
            Err(Error::Internal(detail)) => return Err(Error::Internal(detail)),
            Err(_) if self.needs_channel => return Ok(false),
            Err(_) => {}
        }
        sqlx::query("UPDATE player_asks SET needs_channel = true WHERE message_id = $1")
            .bind(self.message_id)
            .execute(&mut *db)
            .await?;
        leave_notice(db, self.message_id, "needs_channel", self.author_id.as_slice()).await?;
        Ok(true)
    }
}

/// What a new channel for a game is called. A mention would show as an id there.
fn channel_name(game: &str) -> String {
    let mut name = String::new();
    for (n, part) in game.split("<@").enumerate() {
        match part.split_once('>') {
            Some((_, rest)) if n > 0 => name.push_str(rest),
            _ => name.push_str(part),
        }
    }
    let name = name.split_whitespace().collect::<Vec<_>>().join(" ");
    if name.is_empty() { "Game".into() } else { name }
}

/// Where people meet.
enum Place {
    Channel(Uuid),
    /// A new channel in this group, made by whoever has this access.
    NewIn(Uuid, Box<Access>),
}

/// Leaves something to tell these people, among those who are in. It takes the place of what
/// they have not heard yet.
async fn leave_notice(
    db: &mut PgConnection,
    message_id: Uuid,
    kind: &str,
    user_ids: &[Uuid],
) -> Result<()> {
    let told: Vec<Uuid> = sqlx::query_scalar(
        "UPDATE player_ask_people SET notice = $2, notice_id = gen_random_uuid(),
             notice_at = now(), told = false
         WHERE message_id = $1 AND user_id = ANY($3) RETURNING user_id",
    )
    .bind(message_id)
    .bind(kind)
    .bind(user_ids)
    .fetch_all(&mut *db)
    .await?;
    for user_id in told {
        events::tell_person(db, user_id, Personal::EventNews).await?;
    }
    Ok(())
}

/// Finds one and holds everything still, so that people get places one after the other.
async fn lock(db: &mut PgConnection, message_id: Uuid, user_id: Uuid) -> Result<(Ask, Access)> {
    let (_, access) = messages::lock_message(db, message_id, user_id).await?;
    Ok((Ask::load(db, message_id).await?, access))
}

/// Says that the caller is in, or takes that back.
pub async fn answer(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
    Json(body): Json<Answer>,
) -> Result<Json<Message>> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (mut ask, access) = lock(&mut tx, message_id, caller.user_id).await?;
    let was_in = ask.user_ids.contains(&caller.user_id);
    let has = spots::of(&mut tx, ask.plan(), caller.user_id).await?;
    let is_same_spot = !body.is_in || body.spot_id.is_none() || body.spot_id == has;
    // First, because it may have started with this very answer and the app did not hear back.
    if was_in == body.is_in && is_same_spot {
        return Ok(Json(messages::by_id(&mut tx, message_id, caller.user_id).await?));
    }
    if ask.state != Stage::Open {
        return Err(OVER);
    }
    if body.is_in && (ask.is_full() || ask.has_spots) && ask.forget_unseeing(&mut tx).await? {
        ask = Ask::load(&mut tx, message_id).await?;
    }
    let open = spots::open(&mut tx, ask.plan()).await?;
    if body.is_in {
        if access.timed_out_until.is_some() {
            return Err(Error::Forbidden("You can't do that during a timeout."));
        }
        access.require_not_read_only(ask.text_channel)?;
        if !ask.may_be_joined_by(&access) {
            return Err(NOT_ALLOWED);
        }
        if !was_in {
            if ask.is_full() {
                return Err(FULL);
            }
            put_in(&mut tx, message_id, &access).await?;
        }
        // An app that does not know spots names none.
        let spot = body.spot_id.or(open.first().copied());
        spots::take(&mut tx, ask.plan(), caller.user_id, spot).await?;
        Ask::load(&mut tx, message_id).await?.start_if_ready(&app, &mut tx).await?;
    } else {
        if ask.author_id == Some(caller.user_id) {
            return Err(Error::Conflict("You asked, so take it back instead."));
        }
        sqlx::query("DELETE FROM player_ask_people WHERE message_id = $1 AND user_id = $2")
            .bind(message_id)
            .bind(caller.user_id)
            .execute(&mut *tx)
            .await?;
        spots::stop_waiting(&mut tx, ask.plan(), caller.user_id).await?;
    }
    spots::tell_opened(&mut tx, ask.plan(), &open, Some(caller.user_id)).await?;
    finish(tx, &ask, caller).await
}

/// Says that the caller wants to hear when a spot opens, or takes that back.
pub async fn stand_by(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
    Json(body): Json<StandBy>,
) -> Result<Json<Message>> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (ask, access) = lock(&mut tx, message_id, caller.user_id).await?;
    if body.on {
        if ask.state != Stage::Open {
            return Err(OVER);
        }
        access.require_not_read_only(ask.text_channel)?;
        if !ask.may_be_joined_by(&access) {
            return Err(NOT_ALLOWED);
        }
    }
    if !spots::stand_by(&mut tx, ask.plan(), &access, &body).await? {
        return Ok(Json(messages::by_id(&mut tx, message_id, caller.user_id).await?));
    }
    finish(tx, &ask, caller).await
}

/// Changes the spots. Only for whoever asked, and only if there were some: without them, people
/// are in for no spot in particular.
pub async fn change_spots(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
    Json(body): Json<Change>,
) -> Result<Json<Message>> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (ask, access) = lock(&mut tx, message_id, caller.user_id).await?;
    if ask.author_id != Some(caller.user_id) {
        return Err(Error::Forbidden("Only the person who asked can change the spots."));
    }
    // Their names are words that the whole channel reads.
    access.require_not_read_only(ask.text_channel)?;
    access.require_in(ask.text_channel, Permissions::SEND_MESSAGES)?;
    if ask.state != Stage::Open {
        return Err(OVER);
    }
    if !ask.has_spots {
        return Err(Error::Conflict("People are in without a spot."));
    }
    let wanted = spots::checked(body.spots)?;
    let places = spots::sum(&wanted);
    check_places(places)?;
    let open = spots::open(&mut tx, ask.plan()).await?;
    if !spots::replace(&mut tx, ask.plan(), &wanted).await? {
        return Ok(Json(messages::by_id(&mut tx, message_id, caller.user_id).await?));
    }
    sqlx::query("UPDATE player_asks SET places = $2 WHERE message_id = $1")
        .bind(message_id)
        .bind(places)
        .execute(&mut *tx)
        .await?;
    spots::tell_opened(&mut tx, ask.plan(), &open, None).await?;
    // It can be full with fewer.
    Ask::load(&mut tx, message_id).await?.start_if_ready(&app, &mut tx).await?;
    finish(tx, &ask, caller).await
}

/// Starts it before it is full or before its time. Only for whoever asked.
pub async fn start(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
    Json(body): Json<Start>,
) -> Result<Json<Message>> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (ask, access) = lock(&mut tx, message_id, caller.user_id).await?;
    if ask.author_id != Some(caller.user_id) {
        return Err(Error::Forbidden("Only the person who asked can start it."));
    }
    access.require_not_over(ask.text_channel)?;
    match ask.state {
        Stage::Open => {}
        Stage::Started => {
            return Ok(Json(messages::by_id(&mut tx, message_id, caller.user_id).await?));
        }
        Stage::Ended | Stage::TakenBack => return Err(OVER),
    }
    if ask.user_ids.len() < 2 {
        return Err(Error::Conflict("Nobody else is in yet."));
    }
    let place = ask.find_place(&app, &mut tx, body.channel_id).await?;
    ask.start_in(&mut tx, place).await?;
    finish(tx, &ask, caller).await
}

/// Only for whoever asked: others can at most delete the message.
pub async fn take_back(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
) -> Result<Json<Message>> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (ask, _) = lock(&mut tx, message_id, caller.user_id).await?;
    if ask.author_id != Some(caller.user_id) {
        return Err(Error::Forbidden("Only the person who asked can take it back."));
    }
    match ask.state {
        Stage::Open => {}
        Stage::TakenBack => {
            return Ok(Json(messages::by_id(&mut tx, message_id, caller.user_id).await?));
        }
        Stage::Started | Stage::Ended => return Err(OVER),
    }
    end(&mut tx, &ask, caller.user_id).await?;
    finish(tx, &ask, caller).await
}

/// Ends one because `author` took it back or left.
async fn end(db: &mut PgConnection, ask: &Ask, author: Uuid) -> Result<()> {
    sqlx::query("UPDATE player_asks SET state = 'taken_back' WHERE message_id = $1")
        .bind(ask.message_id)
        .execute(&mut *db)
        .await?;
    spots::close(db, ask.plan()).await?;
    let others: Vec<Uuid> = ask.user_ids.iter().copied().filter(|id| *id != author).collect();
    leave_notice(db, ask.message_id, "taken_back", &others).await
}

async fn finish(
    mut tx: sqlx::Transaction<'_, sqlx::Postgres>,
    ask: &Ask,
    caller: Caller,
) -> Result<Json<Message>> {
    ask.tell_apps(&mut tx).await?;
    let message = messages::by_id(&mut tx, ask.message_id, caller.user_id).await?;
    tx.commit().await?;
    Ok(Json(message))
}

/// Fails for a message that asks for players. They would be in for something else.
pub fn refuse_edit(message: &Message) -> Result<()> {
    if message.players.is_some() { Err(NOT_CHANGED) } else { Ok(()) }
}

/// What it takes to ask again after a message was hidden, with the spots and the one of whoever
/// asked. Nobody else who is in or stands by, and no notices.
pub async fn put_away(db: &mut PgConnection, message_id: Uuid) -> Result<Option<JsonValue>> {
    let ask = sqlx::query_scalar(
        "SELECT to_jsonb(a) || jsonb_build_object(
             'spots', (SELECT coalesce(jsonb_agg(to_jsonb(s)), '[]') FROM spots s
                       WHERE s.message_id = a.message_id),
             'own_spot', (SELECT p.spot_id FROM player_ask_people p JOIN messages m
                              ON m.id = p.message_id AND m.author_id = p.user_id
                          WHERE p.message_id = a.message_id))
         FROM player_asks a WHERE message_id = $1",
    );
    Ok(ask.bind(message_id).fetch_optional(db).await?)
}

/// Takes what `put_away` returned. Only whoever asked is in again. If they left since, it is
/// taken back, as it would have been then. The voice channel may be gone too. Lock the server
/// first.
pub async fn bring_back(db: &mut PgConnection, message_id: Uuid, ask: JsonValue) -> Result<()> {
    sqlx::query(
        "INSERT INTO player_asks (message_id, places, starts_at, is_for_now, state, started_at,
             makes_channel, channel_id, needs_channel, told_of_time)
         SELECT $1, a.places, a.starts_at, a.is_for_now, a.state, a.started_at, a.makes_channel,
             (SELECT id FROM channels WHERE id = a.channel_id), false, a.told_of_time
         FROM jsonb_populate_record(NULL::player_asks, $2) a",
    )
    .bind(message_id)
    .bind(&ask)
    .execute(&mut *db)
    .await?;
    sqlx::query(
        "INSERT INTO spots (id, message_id, position, name, places)
         SELECT s.id, $1, s.position, s.name, s.places
         FROM jsonb_populate_recordset(NULL::spots, $2->'spots') s",
    )
    .bind(message_id)
    .bind(&ask)
    .execute(&mut *db)
    .await?;
    let is_member = sqlx::query(
        "INSERT INTO player_ask_people (message_id, server_id, user_id, spot_id)
         SELECT m.id, mb.server_id, mb.user_id, ($2->>'own_spot')::uuid FROM messages m
         JOIN channels c ON c.id = m.channel_id
         JOIN members mb ON mb.server_id = c.server_id AND mb.user_id = m.author_id
         WHERE m.id = $1",
    )
    .bind(message_id)
    .bind(ask)
    .execute(&mut *db)
    .await?;
    if is_member.rows_affected() == 0 {
        sqlx::query(
            "UPDATE player_asks SET state = 'taken_back' WHERE message_id = $1 AND state = 'open'",
        )
        .bind(message_id)
        .execute(db)
        .await?;
    }
    Ok(())
}

/// For someone who is leaving a server, before their membership goes: their own asks end, and
/// they give back their places. Lock the server first.
pub async fn forget_member(db: &mut PgConnection, server_id: Uuid, user_id: Uuid) -> Result<()> {
    let open: Vec<Uuid> = sqlx::query_scalar(concat!(
        "SELECT a.message_id FROM player_asks a
         WHERE a.message_id IN (
                 SELECT message_id FROM player_ask_people WHERE server_id = $1 AND user_id = $2
                 UNION SELECT message_id FROM spot_standbys WHERE server_id = $1 AND user_id = $2)
             AND a.state = 'open' AND NOT ",
        is_past!(),
        " ORDER BY a.message_id",
    ))
    .bind(server_id)
    .bind(user_id)
    .fetch_all(&mut *db)
    .await?;
    let mut asks = Vec::new();
    for message_id in open {
        let ask = Ask::load(db, message_id).await?;
        if ask.author_id == Some(user_id) {
            end(db, &ask, user_id).await?;
        }
        spots::stop_waiting(db, ask.plan(), user_id).await?;
        let open = spots::open(db, ask.plan()).await?;
        asks.push((ask, open));
    }
    // Those that are over too.
    sqlx::query("DELETE FROM player_ask_people WHERE server_id = $1 AND user_id = $2")
        .bind(server_id)
        .bind(user_id)
        .execute(&mut *db)
        .await?;
    for (ask, open) in asks {
        spots::tell_opened(db, ask.plan(), &open, Some(user_id)).await?;
        ask.tell_apps(db).await?;
    }
    Ok(())
}

#[derive(sqlx::FromRow)]
struct Row {
    message_id: Uuid,
    server_id: Uuid,
    group_id: Option<Uuid>,
    places: i16,
    is_for_now: bool,
    starts_at: OffsetDateTime,
    ends_at: OffsetDateTime,
    state: Stage,
    started_at: Option<OffsetDateTime>,
    makes_channel: bool,
    channel_id: Option<Uuid>,
    needs_channel: bool,
    user_ids: Vec<Uuid>,
    names: Vec<String>,
}

/// Adds them to the messages that have one, as `viewer` sees them. See `reactions::fill` for
/// None.
pub async fn fill(
    db: &mut PgConnection,
    messages: &mut [Message],
    viewer: Option<Uuid>,
) -> Result<()> {
    let ids: Vec<Uuid> = messages.iter().filter(|m| m.asks_for_players).map(|m| m.id).collect();
    if ids.is_empty() {
        return Ok(());
    }
    let rows: Vec<Row> = sqlx::query_as(concat!(
        "SELECT a.message_id, c.server_id, c.group_id, a.places, a.is_for_now, a.starts_at,
             a.starts_at + interval '2 hours' AS ends_at, ",
        state!(),
        " AS state, a.started_at, a.makes_channel, a.channel_id, a.needs_channel,
             p.user_ids, p.names
         FROM player_asks a JOIN messages m ON m.id = a.message_id
         JOIN channels c ON c.id = m.channel_id
         CROSS JOIN LATERAL (
             SELECT coalesce(array_agg(u.id ORDER BY p.said_at, u.id), '{}') AS user_ids,
                 coalesce(array_agg(u.display_name ORDER BY p.said_at, u.id), '{}') AS names
             FROM player_ask_people p JOIN users u ON u.id = p.user_id
             WHERE p.message_id = a.message_id) p
         WHERE a.message_id = ANY($1)",
    ))
    .bind(&ids)
    .fetch_all(&mut *db)
    .await?;
    let mut found: HashMap<Uuid, Row> = rows.into_iter().map(|r| (r.message_id, r)).collect();
    let mut spots = spots::load(db, &ids).await?;
    let mut servers: HashMap<Uuid, Option<Access>> = HashMap::new();
    for message in messages {
        let Some(row) = found.remove(&message.id) else { continue };
        let mut players = Players {
            game: std::mem::take(&mut message.body),
            places: row.places,
            starts_at: (!row.is_for_now).then_some(row.starts_at),
            ends_at: row.ends_at,
            state: row.state,
            started_at: row.started_at,
            new_channel: row.makes_channel,
            needs_channel: row.needs_channel,
            people: people(row.user_ids, row.names),
            spots: spots.remove(&row.message_id).unwrap_or_default(),
            own: Own::default(),
            server_id: row.server_id,
            channel_id: row.channel_id,
            group_id: row.group_id.filter(|_| row.makes_channel),
        };
        message.body = players.as_text();
        if let Some(viewer) = viewer {
            if let Entry::Vacant(unknown) = servers.entry(players.server_id) {
                unknown.insert(Access::find(db, players.server_id, viewer).await?);
            }
            if let Some(access) = &servers[&players.server_id] {
                players.seen_by(access);
            }
        }
        message.players = Some(players);
    }
    Ok(())
}

/// Starts and ends them for ever, by the clock.
pub async fn watch(app: App) {
    let mut has_failed = false;
    loop {
        let result = look(&app).await;
        if let (Err(error), false) = (&result, has_failed) {
            tracing::warn!(?error, "could not start or end what people ask for, trying again");
        }
        has_failed = result.is_err();
        tokio::time::sleep(EVERY).await;
    }
}

/// Does everything that is due. One that fails does not hold up the others.
async fn look(app: &App) -> Result<()> {
    let due: Vec<(Uuid, Uuid)> = sqlx::query_as(concat!(
        "SELECT c.server_id, a.message_id FROM player_asks a
         JOIN messages m ON m.id = a.message_id JOIN channels c ON c.id = m.channel_id
         WHERE a.state = 'open' AND a.starts_at <= now() AND (NOT a.told_of_time OR ",
        is_past!(),
        " OR a.places <= (SELECT count(*) FROM player_ask_people p
                          WHERE p.message_id = a.message_id))
         ORDER BY a.starts_at, a.message_id",
    ))
    .fetch_all(&app.db)
    .await?;
    let mut result = Ok(());
    for (server_id, message_id) in due {
        match look_at(app, server_id, message_id).await {
            // It was deleted just now.
            Ok(()) | Err(Error::NotFound) => {}
            Err(error) => result = Err(error),
        }
    }
    result
}

async fn look_at(app: &App, server_id: Uuid, message_id: Uuid) -> Result<()> {
    let mut tx = app.db.begin().await?;
    events::lock_server(&mut tx, server_id).await?;
    let mut ask = Ask::load(&mut tx, message_id).await?;
    let mut has_changed = false;
    if ask.state == Stage::Open && ask.is_full() && ask.forget_unseeing(&mut tx).await? {
        ask = Ask::load(&mut tx, message_id).await?;
        has_changed = true;
    }
    if ask.state == Stage::Ended {
        // Someone may have started it or taken it back since.
        let ended = sqlx::query(
            "UPDATE player_asks SET state = 'ended' WHERE message_id = $1 AND state = 'open'",
        );
        let ended = ended.bind(message_id).execute(&mut *tx).await?;
        has_changed = ended.rows_affected() > 0;
        spots::close(&mut tx, ask.plan()).await?;
    } else if ask.state == Stage::Open && ask.is_time {
        if !ask.told_of_time {
            sqlx::query("UPDATE player_asks SET told_of_time = true WHERE message_id = $1")
                .bind(message_id)
                .execute(&mut *tx)
                .await?;
        }
        if ask.is_full() {
            has_changed |= ask.start_if_ready(app, &mut tx).await?;
        } else if !ask.told_of_time {
            leave_notice(&mut tx, message_id, "time", ask.author_id.as_slice()).await?;
        }
    }
    if has_changed {
        ask.tell_apps(&mut tx).await?;
    }
    tx.commit().await?;
    Ok(())
}

/// Something to tell a person who is in.
#[derive(PartialEq, Serialize)]
pub struct Notice {
    /// So that a device shows it once.
    id: Uuid,
    server_id: Uuid,
    server_name: String,
    pub message_id: Uuid,
    /// The one of the message.
    channel_id: Uuid,
    channel_name: String,
    game: String,
    /// `started`, `taken_back`, or for whoever asked `time` and `needs_channel`.
    kind: String,
    places: i16,
    people: Vec<Person>,
    /// Only for `started`.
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
        "SELECT EXISTS (SELECT FROM player_ask_people
             WHERE user_id = $1 AND notice IS NOT NULL AND NOT told)",
    )
    .bind(user_id)
    .fetch_one(&mut *db)
    .await?;
    if !waiting {
        return Ok(());
    }
    let seen: Vec<Uuid> = notices(&mut db, user_id, None).await?.iter().map(|n| n.id).collect();
    let new: Vec<Uuid> = sqlx::query_scalar(
        "UPDATE player_ask_people SET told = true WHERE notice_id = ANY($1) AND NOT told
         RETURNING notice_id",
    )
    .bind(seen)
    .fetch_all(&mut *db)
    .await?;
    for notice_id in new {
        let _ = wakes.send(Wake::Personal(user_id, Personal::PlayersNotice { notice_id }));
    }
    Ok(())
}

/// What a person should be told now, or only the notice `only`. Nothing from a channel that they
/// can't see at this moment, and not that something started where they can't.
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
        message_id: Uuid,
        channel_id: Uuid,
        channel_name: String,
        game: String,
        kind: String,
        places: i16,
        user_ids: Vec<Uuid>,
        names: Vec<String>,
        voice_channel_id: Option<Uuid>,
        voice_channel_name: Option<String>,
    }
    let found: Vec<Found> = sqlx::query_as(concat!(
        "SELECT n.notice_id AS id, n.server_id, s.name AS server_name, a.message_id,
             c.id AS channel_id, c.name AS channel_name, m.body AS game, n.notice AS kind,
             a.places, p.user_ids, p.names, v.id AS voice_channel_id, v.name AS voice_channel_name
         FROM player_ask_people n JOIN player_asks a ON a.message_id = n.message_id
         JOIN messages m ON m.id = a.message_id JOIN channels c ON c.id = m.channel_id
         JOIN servers s ON s.id = n.server_id
         LEFT JOIN channels v ON v.id = a.channel_id AND n.notice = 'started'
         CROSS JOIN LATERAL (
             SELECT array_agg(u.id ORDER BY p.said_at, u.id) AS user_ids,
                 array_agg(u.display_name ORDER BY p.said_at, u.id) AS names
             FROM player_ask_people p JOIN users u ON u.id = p.user_id
             WHERE p.message_id = a.message_id) p
         WHERE n.user_id = $1 AND n.notice IS NOT NULL AND ($2::uuid IS NULL OR n.notice_id = $2)
             AND CASE n.notice
                 WHEN 'started' THEN v.id IS NOT NULL
                     AND n.notice_at > now() - interval '15 minutes'
                 WHEN 'taken_back' THEN n.notice_at > now() - interval '1 day'
                 WHEN 'needs_channel' THEN a.state = 'open' AND a.needs_channel AND NOT ",
        is_past!(),
        "        ELSE a.state = 'open' AND NOT ",
        is_past!(),
        " END
         ORDER BY m.seq DESC, a.message_id",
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
    let is_seen = |one: &Found| {
        servers[&one.server_id].as_ref().is_some_and(|access| {
            access.can_view(one.channel_id)
                && one.voice_channel_id.is_none_or(|voice| access.can_view(voice))
        })
    };
    let notices = found.into_iter().filter(|one| is_seen(one)).map(|one| Notice {
        id: one.id,
        server_id: one.server_id,
        server_name: one.server_name,
        message_id: one.message_id,
        channel_id: one.channel_id,
        channel_name: one.channel_name,
        game: one.game,
        kind: one.kind,
        places: one.places,
        people: people(one.user_ids, one.names),
        voice_channel_id: one.voice_channel_id,
        voice_channel_name: one.voice_channel_name,
    });
    Ok(notices.collect())
}
