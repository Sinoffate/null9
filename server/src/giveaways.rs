//! Messages that give away game keys, or a gift without one. People enter with one press, and
//! this server draws who wins.
//!
//! The keys never come here. They stay on the device of whoever gives them away, and its app
//! sends each of them to a winner as a private message, which this server can't read. So this
//! only knows the game, how many keys there are, who entered and who won.

use std::{collections::HashMap, sync::Arc, time::Duration};

use axum::http::StatusCode;
use rand::seq::SliceRandom;
use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, PgPool, types::JsonValue};
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result, invalid},
    events::{self, Event, Personal},
    extract::{Json, Path},
    messages::{self, Message},
    permissions::Permissions,
    tasks, text,
};

type State = axum::extract::State<App>;

const GAME_CHARS: usize = 100;
const KEYS: std::ops::RangeInclusive<i16> = 1..=5;
/// From 5 minutes to 14 days.
const MINUTES: std::ops::RangeInclusive<i32> = 5..=14 * 24 * 60;
/// How often to look for those that have ended.
const EVERY: Duration = Duration::from_secs(2);
/// How many an app gets that the caller gives away.
const MOST_OWN: i64 = 100;
/// Notices for one phone.
const MOST_NOTICES: usize = 20;

const ONLY_GIVER: Error = Error::Forbidden("Only the person who gives it away can do that.");
const IS_OVER: Error = Error::Conflict("This is over.");
const NOT_OVER: Error = Error::Conflict("This is not over yet.");
const NOT_CHANGED: Error = Error::Conflict("What is given away can't be changed once it is sent.");

#[derive(Clone, Copy, PartialEq, Eq, Serialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
enum Stage {
    Open,
    Drawn,
    CalledOff,
    Ended,
}

#[derive(Clone, Serialize)]
pub struct Giveaway {
    /// The body of the message as it was written.
    game: String,
    keys: i16,
    /// Whether it is a gift without a key, which the giver hands over in their own way.
    by_hand: bool,
    #[serde(with = "time::serde::rfc3339")]
    ends_at: OffsetDateTime,
    state: Stage,
    /// How many people are in. Nobody learns who.
    entered: usize,
    /// Whether the person who gets this is one of them. See `Giveaway::seen_by`.
    mine: bool,
    /// The first to be drawn comes first.
    winners: Vec<Person>,
    /// Keys that nobody won. All of them before the draw.
    left: usize,
    /// Only for someone who won.
    won: Option<Won>,
    #[serde(skip)]
    user_ids: Arc<[Uuid]>,
    /// Those of `winners` whose app has the key.
    #[serde(skip)]
    got: Arc<[Uuid]>,
}

#[derive(Clone, Serialize)]
struct Person {
    user_id: Uuid,
    name: String,
}

#[derive(Clone, Serialize)]
struct Won {
    /// Whether an app of theirs said that it has the key.
    got: bool,
}

impl Giveaway {
    /// Sets what is about one person, without the database. See `reactions::seen_by`.
    pub fn seen_by(&mut self, viewer: Uuid) {
        self.mine = self.user_ids.contains(&viewer);
        let has_won = self.winners.iter().any(|one| one.user_id == viewer);
        self.won = has_won.then(|| Won { got: self.got.contains(&viewer) });
    }

    /// Everything that whoever gives it away wrote.
    pub fn written(&self) -> String {
        self.game.clone()
    }

    /// What an app without this feature shows, because it only knows the text of a message.
    fn as_text(&self) -> String {
        let what = match (self.by_hand, self.keys) {
            (true, 1) => "a gift".to_owned(),
            (true, gifts) => format!("{gifts} gifts"),
            (false, 1) => "a key".to_owned(),
            (false, keys) => format!("{keys} keys"),
        };
        let (at, game) = (self.ends_at, &self.game);
        let until = format!(
            "{} {} {}, {:02}:{:02} UTC",
            at.day(),
            at.month(),
            at.year(),
            at.hour(),
            at.minute()
        );
        format!("I give away {what} for {game}, until {until}. Update Null9 to join in.")
    }
}

/// As an app sends it. The game is the body of the message.
#[derive(Deserialize)]
pub struct Create {
    keys: i16,
    #[serde(default)]
    by_hand: bool,
    minutes: i32,
}

/// One that keeps to the rules.
pub struct New {
    pub game: String,
    keys: i16,
    by_hand: bool,
    minutes: i32,
}

fn check_minutes(minutes: i32) -> Result<()> {
    if MINUTES.contains(&minutes) {
        Ok(())
    } else {
        invalid("It has to end in 5 minutes to 14 days.")
    }
}

impl Create {
    pub fn check(self, game: &str) -> Result<New> {
        let game = text::name("The game", game, GAME_CHARS)?;
        if !KEYS.contains(&self.keys) {
            return invalid("Give away 1 to 5 keys at once.");
        }
        check_minutes(self.minutes)?;
        Ok(New { game, keys: self.keys, by_hand: self.by_hand, minutes: self.minutes })
    }
}

impl New {
    /// Adds it to a new message.
    pub async fn add(&self, db: &mut PgConnection, message_id: Uuid) -> Result<()> {
        sqlx::query(
            "INSERT INTO giveaways (message_id, keys, by_hand, ends_at)
             VALUES ($1, $2, $3, clock_timestamp() + make_interval(mins => $4))",
        )
        .bind(message_id)
        .bind(self.keys)
        .bind(self.by_hand)
        .bind(self.minutes)
        .execute(db)
        .await?;
        Ok(())
    }
}

/// Finds one and holds everything still, so that nobody enters while winners are drawn.
async fn lock(
    db: &mut PgConnection,
    message_id: Uuid,
    user_id: Uuid,
) -> Result<(Message, Access, Giveaway)> {
    messages::lock_message(db, message_id, user_id).await?;
    // Read again now that nothing can change.
    let (mut message, access) = messages::find_visible(db, message_id, user_id).await?;
    let giveaway = message.giveaway.take().ok_or(Error::NotFound)?;
    Ok((message, access, giveaway))
}

/// The same for whoever gives it away.
async fn lock_own(
    db: &mut PgConnection,
    message_id: Uuid,
    user_id: Uuid,
) -> Result<(Message, Access, Giveaway)> {
    let found = lock(db, message_id, user_id).await?;
    if found.0.author_id == user_id { Ok(found) } else { Err(ONLY_GIVER) }
}

async fn tell(db: &mut PgConnection, access: &Access, message: &Message) -> Result<()> {
    let event = Event::MessageUpdated { channel: message.channel_id, message: message.id };
    events::emit(db, access.server_id, event).await?;
    Ok(())
}

/// Answers with the message as it is now.
async fn answer(
    mut tx: sqlx::Transaction<'_, sqlx::Postgres>,
    message_id: Uuid,
    viewer: Uuid,
) -> Result<Json<Message>> {
    let message = messages::by_id(&mut tx, message_id, viewer).await?;
    tx.commit().await?;
    Ok(Json(message))
}

#[derive(Deserialize)]
pub struct Entry {
    entered: bool,
}

pub async fn enter(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
    Json(body): Json<Entry>,
) -> Result<Json<Message>> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (message, access, giveaway) = lock(&mut tx, message_id, caller.user_id).await?;
    if body.entered {
        if message.author_id == caller.user_id {
            return Err(Error::Forbidden("You can't win what you give away."));
        }
        if access.timed_out_until.is_some() {
            return Err(Error::Forbidden("You can't join in during a timeout."));
        }
        access.require_not_read_only(message.channel_id)?;
        access.require_in(message.channel_id, Permissions::SEND_MESSAGES)?;
    }
    if giveaway.state != Stage::Open || giveaway.ends_at <= OffsetDateTime::now_utc() {
        return Err(IS_OVER);
    }
    let changed = if body.entered {
        let won: bool = sqlx::query_scalar(
            "SELECT EXISTS (SELECT FROM giveaway_winners WHERE message_id = $1 AND user_id = $2)",
        )
        .bind(message_id)
        .bind(caller.user_id)
        .fetch_one(&mut *tx)
        .await?;
        if won {
            return Err(Error::Conflict("You were drawn here before."));
        }
        sqlx::query(
            "INSERT INTO giveaway_entries (message_id, server_id, user_id) VALUES ($1, $2, $3)
             ON CONFLICT DO NOTHING",
        )
        .bind(message_id)
        .bind(access.server_id)
        .bind(caller.user_id)
        .execute(&mut *tx)
        .await?
    } else {
        sqlx::query("DELETE FROM giveaway_entries WHERE message_id = $1 AND user_id = $2")
            .bind(message_id)
            .bind(caller.user_id)
            .execute(&mut *tx)
            .await?
    };
    if changed.rows_affected() > 0 {
        tell(&mut tx, &access, &message).await?;
    }
    answer(tx, message_id, caller.user_id).await
}

/// Draws now, and not at the end.
pub async fn draw_now(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
) -> Result<Json<Message>> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (message, access, giveaway) = lock_own(&mut tx, message_id, caller.user_id).await?;
    if giveaway.state != Stage::Open {
        return Err(IS_OVER);
    }
    draw(&mut tx, access.server_id, &message, &giveaway).await?;
    answer(tx, message_id, caller.user_id).await
}

/// Calls it off before the draw, or ends it after, when some keys are left.
pub async fn end(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
) -> Result<Json<Message>> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (message, access, giveaway) = lock_own(&mut tx, message_id, caller.user_id).await?;
    let stage = match giveaway.state {
        Stage::Open if giveaway.winners.is_empty() => Some(Stage::CalledOff),
        Stage::Open | Stage::Drawn => Some(Stage::Ended),
        // The same again is fine: the app may not have heard back.
        Stage::CalledOff | Stage::Ended => None,
    };
    if let Some(stage) = stage {
        set_stage(&mut tx, message_id, stage).await?;
        changed(&mut tx, access.server_id, &message).await?;
    }
    answer(tx, message_id, caller.user_id).await
}

#[derive(Deserialize)]
pub struct Again {
    minutes: i32,
}

/// Gives away the keys that are left once more. Whoever is in stays in, and whoever won doesn't
/// win again.
pub async fn again(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
    Json(body): Json<Again>,
) -> Result<Json<Message>> {
    app.limits.reaction(caller.user_id)?;
    check_minutes(body.minutes)?;
    let mut tx = app.db.begin().await?;
    let (message, access, giveaway) = lock_own(&mut tx, message_id, caller.user_id).await?;
    match giveaway.state {
        Stage::Open => return Err(NOT_OVER),
        Stage::Drawn if giveaway.left > 0 => {}
        _ => return Err(IS_OVER),
    }
    // As for a new message.
    access.require_in(message.channel_id, Permissions::SEND_MESSAGES)?;
    sqlx::query(
        "UPDATE giveaways SET state = 'open',
             ends_at = clock_timestamp() + make_interval(mins => $2) WHERE message_id = $1",
    )
    .bind(message_id)
    .bind(body.minutes)
    .execute(&mut *tx)
    .await?;
    changed(&mut tx, access.server_id, &message).await?;
    answer(tx, message_id, caller.user_id).await
}

#[derive(Deserialize)]
pub struct Instead {
    user_id: Uuid,
}

/// Draws someone else in place of one winner, whose key was used up or could not be sent.
pub async fn draw_instead(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
    Json(body): Json<Instead>,
) -> Result<Json<Message>> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (message, access, mut giveaway) = lock_own(&mut tx, message_id, caller.user_id).await?;
    if giveaway.state != Stage::Drawn {
        return Err(if giveaway.state == Stage::Open { NOT_OVER } else { IS_OVER });
    }
    let passed = sqlx::query(
        "UPDATE giveaway_winners SET passed = true
         WHERE message_id = $1 AND user_id = $2 AND NOT passed",
    )
    .bind(message_id)
    .bind(body.user_id)
    .execute(&mut *tx)
    .await?;
    // Otherwise the app asks again, because it did not hear back.
    if passed.rows_affected() > 0 {
        let news = Personal::GiveawayOver { message_id };
        events::tell_person(&mut tx, body.user_id, news).await?;
        giveaway.left = 1;
        pick(&mut tx, access.server_id, &message, &giveaway).await?;
        changed(&mut tx, access.server_id, &message).await?;
    }
    answer(tx, message_id, caller.user_id).await
}

#[derive(Deserialize)]
pub struct Seen {
    /// Whether the app has the key.
    got: bool,
}

/// The app told its person that they won. Does nothing for someone who did not.
pub async fn seen(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
    Json(body): Json<Seen>,
) -> Result<StatusCode> {
    app.limits.reaction(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (message, access, _) = lock(&mut tx, message_id, caller.user_id).await?;
    let news: Option<bool> = sqlx::query_scalar(
        "UPDATE giveaway_winners w SET seen = true, got = w.got OR $3
         FROM giveaway_winners old
         WHERE w.message_id = $1 AND w.user_id = $2 AND NOT w.passed
             AND old.message_id = w.message_id AND old.user_id = w.user_id
             AND (NOT w.seen OR $3 AND NOT w.got)
         RETURNING $3 AND NOT old.got",
    )
    .bind(message_id)
    .bind(caller.user_id)
    .bind(body.got)
    .fetch_optional(&mut *tx)
    .await?;
    if news.is_some() {
        let over = Personal::GiveawayOver { message_id };
        events::tell_person(&mut tx, caller.user_id, over).await?;
    }
    if news == Some(true) {
        tell(&mut tx, &access, &message).await?;
    }
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// One that the caller gives away, for their app to send the keys.
#[derive(Serialize)]
pub struct Own {
    message_id: Uuid,
    channel_id: Uuid,
    /// The one of the message, so that the app finds the keys that it kept before it was sent.
    nonce: Uuid,
    giveaway: Giveaway,
}

/// The newest first. Where the caller can't see the channel any more, it is left out.
pub async fn list_own(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
) -> Result<Json<Vec<Own>>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    let channels = access.visible_channels(&mut db).await?;
    let ids: Vec<Uuid> = sqlx::query_scalar(
        "SELECT m.id FROM giveaways g JOIN messages m ON m.id = g.message_id
         WHERE m.author_id = $1 AND m.channel_id = ANY($2) ORDER BY m.seq DESC LIMIT $3",
    )
    .bind(caller.user_id)
    .bind(channels)
    .bind(MOST_OWN)
    .fetch_all(&mut *db)
    .await?;
    let mut all = messages::by_ids(&mut db, &ids, Some(caller.user_id)).await?;
    all.sort_by_key(|message| std::cmp::Reverse(message.seq));
    let own = all.into_iter().filter_map(|message| {
        Some(Own {
            message_id: message.id,
            channel_id: message.channel_id,
            nonce: message.nonce,
            giveaway: message.giveaway?,
        })
    });
    Ok(Json(own.collect()))
}

async fn set_stage(db: &mut PgConnection, message_id: Uuid, stage: Stage) -> Result<()> {
    sqlx::query(
        "UPDATE giveaways SET state = $2, ends_at = least(ends_at, clock_timestamp())
         WHERE message_id = $1",
    )
    .bind(message_id)
    .bind(stage)
    .execute(db)
    .await?;
    Ok(())
}

/// Tells everyone who sees the card, and the app that has the keys, which may be elsewhere.
async fn changed(db: &mut PgConnection, server_id: Uuid, message: &Message) -> Result<()> {
    let event = Event::MessageUpdated { channel: message.channel_id, message: message.id };
    events::emit(db, server_id, event).await?;
    tell_giver(db, server_id, message).await
}

async fn tell_giver(db: &mut PgConnection, server_id: Uuid, message: &Message) -> Result<()> {
    events::tell_person(db, message.author_id, Personal::GiveawaysChanged { server_id }).await
}

/// Draws a winner for each key that is left. The server has to be locked.
async fn draw(
    db: &mut PgConnection,
    server_id: Uuid,
    message: &Message,
    giveaway: &Giveaway,
) -> Result<()> {
    // Nobody is there to hand it over.
    let giver = Access::find(db, server_id, message.author_id).await?;
    let stage = match (giver, giveaway.winners.is_empty()) {
        (Some(_), _) => Stage::Drawn,
        (None, true) => Stage::CalledOff,
        (None, false) => Stage::Ended,
    };
    if stage == Stage::Drawn {
        pick(db, server_id, message, giveaway).await?;
    }
    set_stage(db, message.id, stage).await?;
    changed(db, server_id, message).await
}

/// Picks as many people as there are keys left, among those who entered, were never drawn here
/// and can see the channel at this moment.
async fn pick(
    db: &mut PgConnection,
    server_id: Uuid,
    message: &Message,
    giveaway: &Giveaway,
) -> Result<()> {
    let entered: Vec<Uuid> = sqlx::query_scalar(
        "SELECT e.user_id FROM giveaway_entries e JOIN users u ON u.id = e.user_id
         WHERE e.message_id = $1 AND NOT u.being_deleted AND e.user_id IS DISTINCT FROM $2
             AND NOT EXISTS (SELECT FROM giveaway_winners w
                 WHERE w.message_id = e.message_id AND w.user_id = e.user_id)",
    )
    .bind(message.id)
    .bind(message.author_id)
    .fetch_all(&mut *db)
    .await?;
    let all = Access::find_all(db, server_id, &entered).await?;
    let mut able: Vec<Uuid> = all
        .values()
        .filter(|person| person.can_view(message.channel_id))
        .map(|person| person.user_id)
        .collect();
    able.shuffle(&mut rand::rng());
    able.truncate(giveaway.left);
    for user_id in able {
        sqlx::query("INSERT INTO giveaway_winners (message_id, user_id) VALUES ($1, $2)")
            .bind(message.id)
            .bind(user_id)
            .execute(&mut *db)
            .await?;
        let news = Personal::GiveawayWon {
            server_id,
            channel_id: message.channel_id,
            message_id: message.id,
        };
        events::tell_person(db, user_id, news).await?;
    }
    Ok(())
}

/// Draws the winners of those that have ended, for ever.
pub async fn watch(app: App) {
    let mut has_failed = false;
    loop {
        let result = draw_due(&app.db).await;
        if let (Err(error), false) = (&result, has_failed) {
            tracing::warn!(?error, "could not draw who wins, trying again");
        }
        has_failed = result.is_err();
        tokio::time::sleep(EVERY).await;
    }
}

/// Also after a stop. One that keeps failing doesn't hold up the others.
pub async fn draw_due(db: &PgPool) -> Result<()> {
    let due: Vec<(Uuid, Uuid)> = sqlx::query_as(
        "SELECT g.message_id, c.server_id FROM giveaways g
         JOIN messages m ON m.id = g.message_id JOIN channels c ON c.id = m.channel_id
         WHERE g.state = 'open' AND g.ends_at <= now() ORDER BY g.ends_at",
    )
    .fetch_all(db)
    .await?;
    let mut result = Ok(());
    for (message_id, server_id) in due {
        result = result.and(draw_one(db, message_id, server_id).await);
    }
    result
}

async fn draw_one(db: &PgPool, message_id: Uuid, server_id: Uuid) -> Result<()> {
    let mut tx = db.begin().await?;
    match events::lock_server(&mut tx, server_id).await {
        // Deleted just now.
        Err(Error::NotFound) => return Ok(()),
        other => other?,
    }
    let found = messages::by_ids(&mut tx, &[message_id], None).await?.pop();
    let Some(mut message) = found else { return Ok(()) };
    let Some(giveaway) = message.giveaway.take() else { return Ok(()) };
    // Drawn or given away once more since.
    if giveaway.state != Stage::Open || giveaway.ends_at > OffsetDateTime::now_utc() {
        return Ok(());
    }
    draw(&mut tx, server_id, &message, &giveaway).await?;
    tx.commit().await?;
    Ok(())
}

/// Something that someone won and doesn't know of yet, for the notifications of their phone.
/// Without the game, because it can show on a locked screen.
#[derive(PartialEq, Serialize, sqlx::FromRow)]
pub struct Notice {
    message_id: Uuid,
    server_id: Uuid,
    server_name: String,
    channel_id: Uuid,
    channel_name: String,
}

impl Notice {
    pub fn is_about(&self, message: Uuid) -> bool {
        self.message_id == message
    }
}

/// From the last day, and in channels that the person can see at this moment.
pub async fn notices(db: &mut PgConnection, user_id: Uuid) -> Result<Vec<Notice>> {
    let mut notices: Vec<Notice> = sqlx::query_as(
        "SELECT w.message_id, s.id AS server_id, s.name AS server_name, c.id AS channel_id,
             c.name AS channel_name
         FROM giveaway_winners w JOIN messages m ON m.id = w.message_id
         JOIN channels c ON c.id = m.channel_id JOIN servers s ON s.id = c.server_id
         JOIN users u ON u.id = w.user_id AND NOT u.do_not_disturb
         WHERE w.user_id = $1 AND NOT w.seen AND NOT w.passed
             AND w.won_at > now() - interval '1 day'
         ORDER BY w.won_at DESC, w.message_id",
    )
    .bind(user_id)
    .fetch_all(&mut *db)
    .await?;
    let places: Vec<_> = notices.iter().map(|n| (n.server_id, n.channel_id)).collect();
    let mut visible = tasks::which_visible(db, user_id, &places).await?.into_iter();
    notices.retain(|_| visible.next() == Some(true));
    notices.truncate(MOST_NOTICES);
    Ok(notices)
}

/// Fails for such a message, because people entered for what it says.
pub fn refuse_edit(message: &Message) -> Result<()> {
    if message.giveaway.is_some() { Err(NOT_CHANGED) } else { Ok(()) }
}

/// Takes it away from a message that is erased, with everyone who entered or won. The app of
/// whoever gave it away learns that, because it still has the keys.
pub async fn remove(db: &mut PgConnection, server_id: Uuid, message: &Message) -> Result<()> {
    let removed = sqlx::query("DELETE FROM giveaways WHERE message_id = $1")
        .bind(message.id)
        .execute(&mut *db)
        .await?;
    if removed.rows_affected() > 0 {
        tell_giver(db, server_id, message).await?;
    }
    Ok(())
}

/// What it takes to bring one back after `remove`, without the people: whoever deletes their
/// account must be gone everywhere. None for a message without one.
pub async fn put_away(db: &mut PgConnection, message_id: Uuid) -> Result<Option<JsonValue>> {
    let giveaway = sqlx::query_scalar("SELECT to_jsonb(g) FROM giveaways g WHERE message_id = $1");
    Ok(giveaway.bind(message_id).fetch_optional(db).await?)
}

/// Takes what `put_away` returned. Once winners were drawn, it is over: nobody knows any more
/// who they were.
pub async fn bring_back(
    db: &mut PgConnection,
    message_id: Uuid,
    giveaway: JsonValue,
) -> Result<()> {
    sqlx::query(
        "INSERT INTO giveaways (message_id, keys, by_hand, ends_at, state)
         SELECT $1, g.keys, g.by_hand, g.ends_at,
             CASE g.state WHEN 'drawn' THEN 'ended' ELSE g.state END
         FROM jsonb_populate_record(NULL::giveaways, $2) g",
    )
    .bind(message_id)
    .bind(giveaway)
    .execute(db)
    .await?;
    Ok(())
}

#[derive(sqlx::FromRow)]
struct Stored {
    message_id: Uuid,
    keys: i16,
    by_hand: bool,
    ends_at: OffsetDateTime,
    state: Stage,
    user_ids: Vec<Uuid>,
    winner_ids: Vec<Uuid>,
    winner_names: Vec<String>,
    got: Vec<Uuid>,
}

/// Adds them to the messages that have one, as `viewer` sees them. See `reactions::fill` for
/// None.
pub async fn fill(
    db: &mut PgConnection,
    messages: &mut [Message],
    viewer: Option<Uuid>,
) -> Result<()> {
    let ids: Vec<Uuid> = messages.iter().filter(|m| m.has_giveaway).map(|m| m.id).collect();
    if ids.is_empty() {
        return Ok(());
    }
    let rows: Vec<Stored> = sqlx::query_as(
        "SELECT g.message_id, g.keys, g.by_hand, g.ends_at, g.state,
             ARRAY(SELECT e.user_id FROM giveaway_entries e WHERE e.message_id = g.message_id)
                 AS user_ids,
             w.winner_ids, w.winner_names, w.got
         FROM giveaways g CROSS JOIN LATERAL (
             SELECT coalesce(array_agg(u.id ORDER BY w.won_at, u.id), '{}') AS winner_ids,
                 coalesce(array_agg(u.display_name ORDER BY w.won_at, u.id), '{}')
                     AS winner_names,
                 coalesce(array_agg(u.id) FILTER (WHERE w.got), '{}') AS got
             FROM giveaway_winners w JOIN users u ON u.id = w.user_id
             WHERE w.message_id = g.message_id AND NOT w.passed) w
         WHERE g.message_id = ANY($1)",
    )
    .bind(ids)
    .fetch_all(db)
    .await?;
    let mut found: HashMap<Uuid, Giveaway> =
        rows.into_iter().map(|row| (row.message_id, row.shown())).collect();
    for message in messages {
        let Some(mut giveaway) = found.remove(&message.id) else { continue };
        giveaway.game = std::mem::take(&mut message.body);
        message.body = giveaway.as_text();
        if let Some(viewer) = viewer {
            giveaway.seen_by(viewer);
        }
        message.giveaway = Some(giveaway);
    }
    Ok(())
}

impl Stored {
    /// Still without the game.
    fn shown(self) -> Giveaway {
        let keys = usize::from(self.keys.unsigned_abs());
        // As many as there are names.
        let winners = self.winner_ids.into_iter().zip(self.winner_names);
        let winners: Vec<_> = winners.map(|(user_id, name)| Person { user_id, name }).collect();
        Giveaway {
            game: String::new(),
            keys: self.keys,
            by_hand: self.by_hand,
            ends_at: self.ends_at,
            state: self.state,
            entered: self.user_ids.len(),
            mine: false,
            left: keys.saturating_sub(winners.len()),
            winners,
            won: None,
            user_ids: self.user_ids.into(),
            got: self.got.into(),
        }
    }
}
