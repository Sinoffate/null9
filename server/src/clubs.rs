//! A game that a group finishes together, each in their own time. Every part of it has a talk:
//! a thread that stays closed for each person until they have finished the part.
//!
//! What closed means is decided here and not in the app: whoever has not opened a talk gets its
//! messages without anything in them. How far someone is reaches others only if they share it.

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
    channels::Kind,
    error::{Error, Result, invalid},
    events::{self, Event, Personal},
    extract::{Json, Path},
    log::Entry,
    messages::Message,
    overrides::Place,
    permissions::Permissions,
    text,
};

type State = axum::extract::State<App>;

const TITLE_CHARS: usize = 100;
const NAME_CHARS: usize = 60;
const PARTS: std::ops::RangeInclusive<usize> = 1..=30;
/// Those of one channel that have not ended.
const MOST: i64 = 10;
/// The bar moves in this many steps. In a small club that can still be an exact count.
const STEPS: usize = 10;
/// In a smaller group, someone who doesn't share is not counted at all.
const FEWEST_TO_HIDE_AMONG: usize = 4;

/// Whose talk a message is in. Copies that people share hold what is needed to work out the
/// rest for each of them, and `seen_by` has to follow.
#[derive(Clone, Serialize, Deserialize)]
pub struct Talk {
    club_id: Uuid,
    /// Empty if whoever wrote it deleted their account.
    club_title: String,
    /// Null while it is closed.
    part_id: Option<Uuid>,
    /// Then the message has lost everything that could give something away.
    #[serde(default)]
    pub closed: bool,
    /// The text of a closed one can't tell.
    #[serde(default)]
    mentions_you: bool,
    #[serde(skip_serializing)]
    number: i32,
    #[serde(skip_serializing)]
    name: String,
    #[serde(skip_serializing)]
    open_for: Vec<Uuid>,
    #[serde(skip_serializing)]
    mentioned: Vec<Uuid>,
}

/// The talk that message `m` is in, as JSON, or null.
macro_rules! talk_of_message {
    () => {
        "(SELECT json_build_object('club_id', c.id, 'club_title', c.title, 'part_id', p.id,
              'number', p.position + 1, 'name', p.name,
              'open_for', ARRAY(SELECT user_id FROM club_marks WHERE part_id = p.id
                                UNION SELECT user_id FROM club_opens WHERE part_id = p.id),
              'mentioned', ARRAY(SELECT x.user_id FROM mentions x WHERE x.message_id = m.id))
          FROM club_parts p JOIN clubs c ON c.id = p.club_id
          WHERE p.root_id = coalesce(m.thread_root_id, m.id))"
    };
}
pub(crate) use talk_of_message;

/// Turns the copy of a message that people share into the one for this person.
pub fn seen_by(message: &mut Message, viewer: Uuid) {
    let Some(talk) = &mut message.talk else { return };
    talk.mentions_you = talk.mentioned.contains(&viewer);
    // Nobody is kept from their own words.
    talk.closed = message.author_id != viewer && !talk.open_for.contains(&viewer);
    if !talk.closed {
        if message.is_talk && !message.deleted {
            message.body = heading(talk.number, &talk.name);
        }
        return;
    }
    talk.part_id = None;
    message.body = match message.deleted {
        true => String::new(),
        false => closed_text(&talk.club_title),
    };
    message.ai_answer = None;
    message.ai_question = None;
    message.previews = None;
    message.write_up = None;
    message.wall.0.clear();
    message.emoji = None;
    message.roll = None;
    message.form = None;
    message.decision = None;
    message.poll = None;
    message.players = None;
    message.free_times = None;
    message.game_vote = None;
    message.files.0.clear();
    message.reactions.clear();
}

fn heading(number: i32, name: &str) -> String {
    match name {
        "" => format!("Part {number}"),
        // It mentions nobody.
        name => format!("Part {number}: {}", name.replace("<@", "< @")),
    }
}

/// What stands in place of a message in a closed talk, also for apps that know no clubs.
pub fn closed_text(title: &str) -> String {
    match title {
        "" => "In a game club, in a talk that is closed for you.".into(),
        title => {
            let title = title.replace("<@", "< @");
            format!("In the game club {title}, in a talk that is closed for you.")
        }
    }
}

/// How far everyone is together, from 0 to `STEPS`, and whether those who don't share count.
fn bar(sharing: usize, hiding: usize, done: &Done, parts: usize) -> (usize, bool) {
    // Someone who is the only one could be worked out from the rest, however many there are.
    // Two or more can only be told apart by each other, but how far they are together shows.
    let hidden_count = hiding >= 2 && sharing + hiding >= FEWEST_TO_HIDE_AMONG;
    let (people, done) = match hidden_count {
        true => (sharing + hiding, done.sharing + done.hiding),
        false => (sharing, done.sharing),
    };
    // Never whole before everyone has finished everything.
    ((STEPS * done).checked_div(people * parts).unwrap_or(0), hidden_count)
}

/// How many parts were finished, counted for each person.
#[derive(Default)]
struct Done {
    sharing: usize,
    hiding: usize,
}

#[derive(Deserialize)]
pub struct NewPart {
    /// Of one that is there already.
    id: Option<Uuid>,
    #[serde(default)]
    name: String,
}

#[derive(Deserialize)]
pub struct Create {
    title: String,
    parts: Vec<NewPart>,
}

#[derive(Deserialize)]
pub struct Update {
    /// The one that the person was looking at.
    version: i32,
    title: String,
    /// All of them, in order. One that is missing is taken out.
    parts: Vec<NewPart>,
}

#[derive(Deserialize)]
pub struct Join {
    #[serde(default)]
    shares: bool,
}

#[derive(Deserialize)]
pub struct Finish {
    finished: bool,
}

#[derive(Deserialize)]
pub struct Open {
    open: bool,
}

#[derive(sqlx::FromRow)]
struct Stored {
    id: Uuid,
    server_id: Uuid,
    channel_id: Uuid,
    version: i32,
    title: String,
    made_by: Option<Uuid>,
    made_at: OffsetDateTime,
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Summary {
    id: Uuid,
    channel_id: Uuid,
    title: String,
    /// How many play along.
    people: i64,
}

/// A club as one person sees it.
#[derive(Serialize)]
pub struct Shown {
    id: Uuid,
    server_id: Uuid,
    channel_id: Uuid,
    version: i32,
    title: String,
    /// Null once that person has deleted their account.
    started_by: Option<Uuid>,
    #[serde(with = "time::serde::rfc3339")]
    started_at: OffsetDateTime,
    /// Whether this person may change or end it.
    may_change: bool,
    /// Who plays along, whoever joined first coming first. Does not say who shares.
    people: Vec<Uuid>,
    /// How far everyone is together, out of 10.
    steps: usize,
    /// Null for someone who doesn't play along.
    me: Option<Me>,
    parts: Vec<Part>,
}

#[derive(Serialize)]
struct Me {
    shares: bool,
    /// Whether what they have finished moves the bar.
    counts: bool,
}

#[derive(Serialize)]
struct Part {
    id: Uuid,
    name: String,
    /// By this person, like `opened`.
    finished: bool,
    /// They opened its talk without having finished it.
    opened: bool,
    /// Only those who share.
    finished_by: Vec<Uuid>,
    /// Null until someone writes there.
    talk: Option<PartTalk>,
}

#[derive(Serialize)]
struct PartTalk {
    root_id: Uuid,
    /// These are null while it is closed.
    replies: Option<i64>,
    unread: Option<i64>,
}

#[derive(sqlx::FromRow)]
struct StoredPart {
    id: Uuid,
    name: String,
    root_id: Option<Uuid>,
}

/// How far everyone is. Only `Standing::seen` is for other people.
struct Standing {
    /// Whether they share, in the order in which they joined.
    people: Vec<(Uuid, bool)>,
    /// Who has finished each part, in the same order.
    finished: HashMap<Uuid, Vec<Uuid>>,
    parts: usize,
}

/// Everything about people that all of them see.
#[derive(PartialEq)]
struct Seen {
    people: Vec<Uuid>,
    steps: usize,
    finished_by: HashMap<Uuid, Vec<Uuid>>,
}

impl Stored {
    fn may_be_changed_by(&self, access: &Access) -> bool {
        access.timed_out_until.is_none()
            && (self.made_by == Some(access.user_id)
                || access.require_in(self.channel_id, Permissions::MANAGE_MESSAGES).is_ok())
    }

    fn changed(&self) -> Event {
        Event::ClubChanged { channel: self.channel_id, club: self.id }
    }
}

impl Standing {
    async fn load(db: &mut PgConnection, club_id: Uuid) -> Result<Self> {
        let people: Vec<(Uuid, bool)> = sqlx::query_as(
            "SELECT user_id, shares FROM club_people WHERE club_id = $1
             ORDER BY joined_at, user_id",
        )
        .bind(club_id)
        .fetch_all(&mut *db)
        .await?;
        let marks: Vec<(Uuid, Uuid)> = sqlx::query_as(
            "SELECT m.part_id, m.user_id FROM club_marks m
             JOIN club_people p ON p.club_id = m.club_id AND p.user_id = m.user_id
             WHERE m.club_id = $1 ORDER BY p.joined_at, p.user_id",
        )
        .bind(club_id)
        .fetch_all(&mut *db)
        .await?;
        let parts: i64 = sqlx::query_scalar(
            "SELECT count(*) FROM club_parts WHERE club_id = $1 AND NOT removed",
        )
        .bind(club_id)
        .fetch_one(db)
        .await?;
        let mut finished = HashMap::<Uuid, Vec<Uuid>>::new();
        for (part, person) in marks {
            finished.entry(part).or_default().push(person);
        }
        Ok(Self { people, finished, parts: parts as usize })
    }

    fn sharing(&self) -> HashSet<Uuid> {
        self.people.iter().filter(|(_, shares)| *shares).map(|(id, _)| *id).collect()
    }

    /// See `bar`.
    fn bar(&self) -> (usize, bool) {
        let sharing = self.sharing();
        let mut done = Done::default();
        for person in self.finished.values().flatten() {
            match sharing.contains(person) {
                true => done.sharing += 1,
                false => done.hiding += 1,
            }
        }
        bar(sharing.len(), self.people.len() - sharing.len(), &done, self.parts)
    }

    fn seen(&self) -> Seen {
        let sharing = self.sharing();
        let mut finished_by = self.finished.clone();
        finished_by.values_mut().for_each(|people| people.retain(|id| sharing.contains(id)));
        finished_by.retain(|_, people| !people.is_empty());
        Seen {
            people: self.people.iter().map(|(id, _)| *id).collect(),
            steps: self.bar().0,
            finished_by,
        }
    }
}

/// Those that go on, in channels that the person can see. The newest comes first.
pub async fn list(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
) -> Result<Json<Vec<Summary>>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    let channels = access.visible_channels(&mut db).await?;
    let clubs = sqlx::query_as(
        "SELECT c.id, c.channel_id, c.title,
             (SELECT count(*) FROM club_people p WHERE p.club_id = c.id) AS people
         FROM clubs c WHERE c.channel_id = ANY($1) AND c.ended_at IS NULL
         ORDER BY c.made_at DESC, c.id",
    )
    .bind(channels)
    .fetch_all(&mut *db)
    .await?;
    Ok(Json(clubs))
}

pub async fn show(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Shown>> {
    let mut db = app.db.acquire().await?;
    let (club, access) = seen(&mut db, id, caller.user_id).await?;
    shown(&mut db, &access, club).await
}

/// Finds one that goes on. Fails with `NotFound` for someone who can't see its channel.
async fn seen(db: &mut PgConnection, id: Uuid, user_id: Uuid) -> Result<(Stored, Access)> {
    let club: Stored = sqlx::query_as(
        "SELECT id, server_id, channel_id, version, title, made_by, made_at
         FROM clubs WHERE id = $1 AND ended_at IS NULL",
    )
    .bind(id)
    .fetch_one(&mut *db)
    .await?;
    let access = access::for_channel(db, club.channel_id, user_id).await?;
    Ok((club, access))
}

/// The same, and keeps the server from changing until the transaction ends.
async fn lock(db: &mut PgConnection, id: Uuid, user_id: Uuid) -> Result<(Stored, Access)> {
    // Checked before the lock as well, so that outsiders cannot make members wait.
    let (club, _) = seen(db, id, user_id).await?;
    events::lock_server(db, club.server_id).await?;
    seen(db, id, user_id).await
}

async fn parts_of(db: &mut PgConnection, club_id: Uuid) -> Result<Vec<StoredPart>> {
    let parts = sqlx::query_as(
        "SELECT id, name, root_id FROM club_parts WHERE club_id = $1 AND NOT removed
         ORDER BY position",
    )
    .bind(club_id)
    .fetch_all(db)
    .await?;
    Ok(parts)
}

async fn shown(db: &mut PgConnection, access: &Access, club: Stored) -> Result<Json<Shown>> {
    let me = access.user_id;
    let standing = Standing::load(db, club.id).await?;
    let parts = parts_of(db, club.id).await?;
    let opened: HashSet<Uuid> = sqlx::query_scalar(
        "SELECT o.part_id FROM club_opens o JOIN club_parts p ON p.id = o.part_id
         WHERE p.club_id = $1 AND o.user_id = $2",
    )
    .bind(club.id)
    .bind(me)
    .fetch_all(&mut *db)
    .await?
    .into_iter()
    .collect();
    let counts: Vec<(Uuid, i64, i64)> = sqlx::query_as(
        "SELECT p.id, count(r.id),
             count(r.id) FILTER (WHERE r.seq > f.seq AND r.author_id <> $2)
         FROM club_parts p
         LEFT JOIN messages r ON r.thread_root_id = p.root_id AND r.deleted_at IS NULL
         LEFT JOIN thread_follows f ON f.root_id = p.root_id AND f.user_id = $2
         WHERE p.club_id = $1 AND p.root_id IS NOT NULL GROUP BY p.id",
    )
    .bind(club.id)
    .bind(me)
    .fetch_all(db)
    .await?;
    let counts: HashMap<Uuid, (i64, i64)> =
        counts.into_iter().map(|(id, replies, unread)| (id, (replies, unread))).collect();
    let mut all = standing.seen();
    let parts = parts.into_iter().map(|part| {
        let finished = standing.finished.get(&part.id).is_some_and(|people| people.contains(&me));
        let opened = opened.contains(&part.id);
        let counts = counts.get(&part.id).filter(|_| finished || opened);
        Part {
            id: part.id,
            name: part.name,
            finished,
            opened,
            finished_by: all.finished_by.remove(&part.id).unwrap_or_default(),
            talk: part.root_id.map(|root_id| PartTalk {
                root_id,
                replies: counts.map(|counts| counts.0),
                unread: counts.map(|counts| counts.1),
            }),
        }
    });
    let hidden_count = standing.bar().1;
    let mine = standing.people.iter().find(|(id, _)| *id == me);
    Ok(Json(Shown {
        parts: parts.collect(),
        may_change: club.may_be_changed_by(access),
        me: mine.map(|&(_, shares)| Me { shares, counts: shares || hidden_count }),
        people: all.people,
        steps: all.steps,
        id: club.id,
        server_id: club.server_id,
        channel_id: club.channel_id,
        version: club.version,
        title: club.title,
        started_by: club.made_by,
        started_at: club.made_at,
    }))
}

/// Checks what someone typed, and returns the title and the parts with tidy names.
fn checked(title: &str, parts: Vec<NewPart>) -> Result<(String, Vec<NewPart>)> {
    let title = text::name("The title", title, TITLE_CHARS)?;
    if !PARTS.contains(&parts.len()) {
        return invalid("A game club has 1 to 30 parts.");
    }
    let parts = parts.into_iter().map(|part| {
        let name = text::line("The name of a part", &part.name, NAME_CHARS)?;
        Ok(NewPart { name, ..part })
    });
    Ok((title, parts.collect::<Result<_>>()?))
}

/// Whoever starts one is in it. They share nothing until they say so.
pub async fn create(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Create>,
) -> Result<(StatusCode, Json<Shown>)> {
    app.limits.club(caller.user_id)?;
    let (title, parts) = checked(&body.title, body.parts)?;
    if parts.iter().any(|part| part.id.is_some()) {
        return invalid("The parts of a new game club have no ids yet.");
    }
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    access.require(Permissions::MAKE_EVENTS)?;
    access.require_in(channel_id, Permissions::SEND_MESSAGES)?;
    let (kind, count): (Kind, i64) = sqlx::query_as(
        "SELECT kind, (SELECT count(*) FROM clubs WHERE channel_id = c.id AND ended_at IS NULL)
         FROM channels c WHERE id = $1",
    )
    .bind(channel_id)
    .fetch_one(&mut *tx)
    .await?;
    if kind != Kind::Text {
        return Err(Error::Conflict("Only text channels have game clubs."));
    }
    if count >= MOST {
        return Err(Error::Conflict("This channel has 10 game clubs, which is the most."));
    }
    let id = Uuid::now_v7();
    sqlx::query(
        "INSERT INTO clubs (id, server_id, channel_id, title, title_by, made_by)
         VALUES ($1, $2, $3, $4, $5, $5)",
    )
    .bind(id)
    .bind(access.server_id)
    .bind(channel_id)
    .bind(title)
    .bind(caller.user_id)
    .execute(&mut *tx)
    .await?;
    for (position, part) in parts.iter().enumerate() {
        add_part(&mut tx, id, position, &part.name, caller.user_id).await?;
    }
    set_sharing(&mut tx, &access, id, false).await?;
    events::emit(&mut tx, access.server_id, Event::ClubChanged { channel: channel_id, club: id })
        .await?;
    let (club, access) = seen(&mut tx, id, caller.user_id).await?;
    let shown = shown(&mut tx, &access, club).await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, shown))
}

async fn add_part(
    db: &mut PgConnection,
    club_id: Uuid,
    position: usize,
    name: &str,
    by: Uuid,
) -> Result<()> {
    sqlx::query(
        "INSERT INTO club_parts (id, club_id, position, name, name_by)
         VALUES ($1, $2, $3, $4, $5)",
    )
    .bind(Uuid::now_v7())
    .bind(club_id)
    .bind(position as i32)
    .bind(name)
    .bind(by)
    .execute(db)
    .await?;
    Ok(())
}

/// Changes the title and the parts. A part that is taken out loses who finished it. Its talk
/// stays, and is closed again for everyone.
pub async fn update(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Update>,
) -> Result<Json<Shown>> {
    app.limits.club(caller.user_id)?;
    let (title, parts) = checked(&body.title, body.parts)?;
    let mut tx = app.db.begin().await?;
    let (club, access) = lock_to_change(&mut tx, id, caller.user_id).await?;
    access.require_open(club.channel_id)?;
    if club.version != body.version {
        return Err(Error::Conflict("Someone else changed this game club. Look at it again."));
    }
    let old = parts_of(&mut tx, id).await?;
    let kept: HashSet<Uuid> = parts.iter().filter_map(|part| part.id).collect();
    if kept.len() != parts.iter().filter(|part| part.id.is_some()).count() {
        return invalid("A part is there twice.");
    }
    if !kept.iter().all(|id| old.iter().any(|part| part.id == *id)) {
        return invalid("One of the parts is not in this game club.");
    }
    let is_same = club.title == title
        && old.len() == parts.len()
        && old.iter().zip(&parts).all(|(old, new)| new.id == Some(old.id) && new.name == old.name);
    if is_same {
        return shown(&mut tx, &access, club).await;
    }

    sqlx::query(
        "UPDATE clubs SET version = version + 1, title = $2,
             title_by = CASE WHEN title = $2 THEN title_by ELSE $3 END
         WHERE id = $1",
    )
    .bind(id)
    .bind(title)
    .bind(caller.user_id)
    .execute(&mut *tx)
    .await?;
    let gone: Vec<Uuid> = old.iter().map(|p| p.id).filter(|id| !kept.contains(id)).collect();
    close(&mut tx, &gone).await?;
    for (position, part) in parts.iter().enumerate() {
        let Some(part_id) = part.id else {
            add_part(&mut tx, id, position, &part.name, caller.user_id).await?;
            continue;
        };
        sqlx::query(
            "UPDATE club_parts SET position = $2, name = $3,
                 name_by = CASE WHEN name = $3 THEN name_by ELSE $4 END
             WHERE id = $1",
        )
        .bind(part_id)
        .bind(position as i32)
        .bind(&part.name)
        .bind(caller.user_id)
        .execute(&mut *tx)
        .await?;
    }
    events::emit(&mut tx, club.server_id, club.changed()).await?;
    tell_talks(&mut tx, &club, &old).await?;
    log(&mut tx, "club_changed", &club, &access).await?;
    let (club, access) = seen(&mut tx, id, caller.user_id).await?;
    let shown = shown(&mut tx, &access, club).await?;
    tx.commit().await?;
    Ok(shown)
}

/// Ends it: nobody's progress is kept, and its talks are closed for everyone until they open
/// them.
pub async fn end(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    app.limits.club(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (club, access) = lock_to_change(&mut tx, id, caller.user_id).await?;
    let parts = parts_of(&mut tx, id).await?;
    let ids: Vec<Uuid> = parts.iter().map(|part| part.id).collect();
    close(&mut tx, &ids).await?;
    for query in [
        "DELETE FROM club_people WHERE club_id = $1",
        "UPDATE clubs SET ended_at = now() WHERE id = $1",
        "DELETE FROM clubs WHERE id = $1
             AND NOT EXISTS (SELECT FROM club_parts WHERE club_id = $1)",
    ] {
        sqlx::query(query).bind(id).execute(&mut *tx).await?;
    }
    events::emit(&mut tx, club.server_id, club.changed()).await?;
    tell_talks(&mut tx, &club, &parts).await?;
    log(&mut tx, "club_ended", &club, &access).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Takes parts out, with who finished or opened them. Those with a talk stay for its sake.
async fn close(db: &mut PgConnection, parts: &[Uuid]) -> Result<()> {
    for query in [
        "DELETE FROM club_marks WHERE part_id = ANY($1)",
        "DELETE FROM club_opens WHERE part_id = ANY($1)",
        "DELETE FROM club_parts WHERE id = ANY($1) AND root_id IS NULL",
        "UPDATE club_parts SET removed = true WHERE id = ANY($1)",
    ] {
        sqlx::query(query).bind(parts).execute(&mut *db).await?;
    }
    Ok(())
}

/// Has apps get the messages that start these talks again, because their text may be another.
async fn tell_talks(db: &mut PgConnection, club: &Stored, parts: &[StoredPart]) -> Result<()> {
    for message in parts.iter().filter_map(|part| part.root_id) {
        let event = Event::MessageUpdated { channel: club.channel_id, message };
        events::emit(db, club.server_id, event).await?;
    }
    Ok(())
}

async fn lock_to_change(
    db: &mut PgConnection,
    id: Uuid,
    user_id: Uuid,
) -> Result<(Stored, Access)> {
    let (club, access) = lock(db, id, user_id).await?;
    if !club.may_be_changed_by(&access) {
        return Err(Error::Forbidden(
            "Only the person who started a game club and moderators can change it.",
        ));
    }
    Ok((club, access))
}

/// Only for what someone did to the club of another person. Never says what it is called.
async fn log(
    db: &mut PgConnection,
    action: &'static str,
    club: &Stored,
    access: &Access,
) -> Result<()> {
    if club.made_by == Some(access.user_id) {
        return Ok(());
    }
    let entry = Entry::new(action).place(Place::Channel(club.channel_id)).person(club.made_by);
    entry.add(db, access).await
}

/// Joins, or changes whether others see what the caller has finished.
pub async fn join(
    app: State,
    caller: Caller,
    Path(id): Path<Uuid>,
    Json(body): Json<Join>,
) -> Result<Json<Shown>> {
    app.limits.club_step(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (club, access) = lock(&mut tx, id, caller.user_id).await?;
    let before = Standing::load(&mut tx, id).await?;
    let is_new = !before.people.iter().any(|(person, _)| *person == caller.user_id);
    if is_new && access.timed_out_until.is_some() {
        return Err(Error::Forbidden("You can't join a game club during a timeout."));
    }
    if is_new {
        access.require_not_read_only(club.channel_id)?;
    }
    set_sharing(&mut tx, &access, id, body.shares).await?;
    tell(&mut tx, &club, caller.user_id, &before).await?;
    let shown = shown(&mut tx, &access, club).await?;
    tx.commit().await?;
    Ok(shown)
}

async fn set_sharing(
    db: &mut PgConnection,
    access: &Access,
    club_id: Uuid,
    shares: bool,
) -> Result<()> {
    sqlx::query(
        "INSERT INTO club_people (club_id, server_id, user_id, shares) VALUES ($1, $2, $3, $4)
         ON CONFLICT (club_id, user_id) DO UPDATE SET shares = excluded.shares",
    )
    .bind(club_id)
    .bind(access.server_id)
    .bind(access.user_id)
    .bind(shares)
    .execute(db)
    .await?;
    Ok(())
}

/// Deletes how far the caller is, also in a channel that they can't see any more. The answer
/// says nothing about whether there is such a club.
pub async fn leave(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<StatusCode> {
    app.limits.club_step(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let club: Option<Stored> = sqlx::query_as(
        "SELECT c.id, c.server_id, c.channel_id, c.version, c.title, c.made_by, c.made_at
         FROM clubs c JOIN club_people p ON p.club_id = c.id WHERE c.id = $1 AND p.user_id = $2",
    )
    .bind(id)
    .bind(caller.user_id)
    .fetch_optional(&mut *tx)
    .await?;
    let Some(club) = club else { return Ok(StatusCode::NO_CONTENT) };
    events::lock_server(&mut tx, club.server_id).await?;
    let before = Standing::load(&mut tx, id).await?;
    for query in [
        "DELETE FROM club_people WHERE club_id = $1 AND user_id = $2",
        "DELETE FROM club_opens o USING club_parts p
         WHERE p.id = o.part_id AND p.club_id = $1 AND o.user_id = $2",
    ] {
        sqlx::query(query).bind(id).bind(caller.user_id).execute(&mut *tx).await?;
    }
    tell(&mut tx, &club, caller.user_id, &before).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Marks a part as finished, which opens its talk, or takes that back.
pub async fn finish(
    app: State,
    caller: Caller,
    Path(part_id): Path<Uuid>,
    Json(body): Json<Finish>,
) -> Result<Json<Shown>> {
    app.limits.club_step(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let club_id: Uuid = sqlx::query_scalar("SELECT club_id FROM club_parts WHERE id = $1")
        .bind(part_id)
        .fetch_one(&mut *tx)
        .await?;
    let (club, access) = lock(&mut tx, club_id, caller.user_id).await?;
    // Read now that nothing can change: it may have just been taken out.
    sqlx::query_scalar::<_, bool>("SELECT true FROM club_parts WHERE id = $1 AND NOT removed")
        .bind(part_id)
        .fetch_one(&mut *tx)
        .await?;
    let before = Standing::load(&mut tx, club_id).await?;
    if !before.people.iter().any(|(person, _)| *person == caller.user_id) {
        return Err(Error::Conflict("Join the game club first."));
    }
    if body.finished {
        access.require_not_read_only(club.channel_id)?;
    }
    let marks: &[&str] = match body.finished {
        true => &[
            "INSERT INTO club_marks (part_id, club_id, user_id)
             SELECT id, club_id, $2 FROM club_parts WHERE id = $1 ON CONFLICT DO NOTHING",
            // It is open now anyway, and closes again if they take this back.
            "DELETE FROM club_opens WHERE part_id = $1 AND user_id = $2",
        ],
        false => &["DELETE FROM club_marks WHERE part_id = $1 AND user_id = $2"],
    };
    for query in marks {
        sqlx::query(*query).bind(part_id).bind(caller.user_id).execute(&mut *tx).await?;
    }
    tell(&mut tx, &club, caller.user_id, &before).await?;
    let shown = shown(&mut tx, &access, club).await?;
    tx.commit().await?;
    Ok(shown)
}

/// Tells the person's own devices that something about them changed, and everyone else only if
/// it is something that they can see. Even the time of a change would say that someone who
/// doesn't share went on.
async fn tell(
    db: &mut PgConnection,
    club: &Stored,
    user_id: Uuid,
    before: &Standing,
) -> Result<()> {
    if Standing::load(db, club.id).await?.seen() != before.seen() {
        events::emit(db, club.server_id, club.changed()).await?;
    }
    let change = Personal::ClubMarked { channel_id: club.channel_id, club_id: club.id };
    events::tell_person(db, user_id, change).await
}

/// Opens a talk without having finished its part, or closes it again. Nobody else learns of it.
/// Works for people who don't play along, and once the club is over.
pub async fn open(
    app: State,
    caller: Caller,
    Path(root_id): Path<Uuid>,
    Json(body): Json<Open>,
) -> Result<StatusCode> {
    app.limits.club_step(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (part_id, club_id, channel_id): (Uuid, Uuid, Uuid) = sqlx::query_as(
        "SELECT p.id, c.id, c.channel_id FROM club_parts p JOIN clubs c ON c.id = p.club_id
         WHERE p.root_id = $1",
    )
    .bind(root_id)
    .fetch_one(&mut *tx)
    .await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    let query = match body.open {
        true => {
            "INSERT INTO club_opens (part_id, server_id, user_id)
             SELECT $1, $2, $3 WHERE NOT EXISTS (
                 SELECT FROM club_marks WHERE part_id = $1 AND user_id = $3)
             ON CONFLICT DO NOTHING"
        }
        false => "DELETE FROM club_opens WHERE part_id = $1 AND server_id = $2 AND user_id = $3",
    };
    sqlx::query(query)
        .bind(part_id)
        .bind(access.server_id)
        .bind(caller.user_id)
        .execute(&mut *tx)
        .await?;
    let change = Personal::ClubMarked { channel_id, club_id };
    events::tell_person(&mut tx, caller.user_id, change).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// The part of a club that someone writes about.
#[derive(sqlx::FromRow)]
pub struct Topic {
    club_id: Uuid,
    part_id: Uuid,
    /// The message that starts its talk. None until someone writes there.
    pub root_id: Option<Uuid>,
}

impl Topic {
    /// Fails with `NotFound` unless the part is in a club that goes on in this channel.
    pub async fn find(db: &mut PgConnection, part_id: Uuid, channel_id: Uuid) -> Result<Self> {
        let topic = sqlx::query_as(
            "SELECT p.club_id, p.id AS part_id, p.root_id
             FROM club_parts p JOIN clubs c ON c.id = p.club_id
             WHERE p.id = $1 AND NOT p.removed AND c.channel_id = $2 AND c.ended_at IS NULL",
        )
        .bind(part_id)
        .bind(channel_id)
        .fetch_one(db)
        .await?;
        Ok(topic)
    }

    /// Adds the message that starts the talk. It comes from nobody, so it is unread for nobody.
    /// Its text is made for each reader: see `seen_by`. Apps hear of it as a changed message,
    /// because they announce new ones.
    pub async fn start(
        &self,
        db: &mut PgConnection,
        server_id: Uuid,
        channel_id: Uuid,
    ) -> Result<Uuid> {
        let id = Uuid::now_v7();
        let event = Event::MessageUpdated { channel: channel_id, message: id };
        let seq = events::emit(db, server_id, event).await?;
        sqlx::query(
            "INSERT INTO messages (id, channel_id, seq, body, nonce, is_talk)
             VALUES ($1, $2, $3, '', $4, true)",
        )
        .bind(id)
        .bind(channel_id)
        .bind(seq)
        .bind(Uuid::new_v4())
        .execute(&mut *db)
        .await?;
        sqlx::query("UPDATE club_parts SET root_id = $2 WHERE id = $1")
            .bind(self.part_id)
            .bind(id)
            .execute(&mut *db)
            .await?;
        let event = Event::ClubChanged { channel: channel_id, club: self.club_id };
        events::emit(db, server_id, event).await?;
        Ok(id)
    }
}

/// Call before deleting the message that starts a talk. Fails while the club needs it.
pub async fn check_deletion(db: &mut PgConnection, root_id: Uuid) -> Result<()> {
    let is_needed: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM club_parts WHERE root_id = $1 AND NOT removed)",
    )
    .bind(root_id)
    .fetch_one(db)
    .await?;
    if is_needed {
        return Err(Error::Conflict("The game club still needs this message."));
    }
    Ok(())
}

/// Call after deleting messages in talks. Of parts that were taken out and clubs that are over,
/// this erases the names that no talk shows any more, and removes those with nothing left to read.
/// A message that is hidden because of a report may come back, and its talk has to be closed then.
pub async fn tidy(db: &mut PgConnection, server_id: Uuid) -> Result<()> {
    for query in [
        "UPDATE club_parts p SET name = '', name_by = NULL FROM clubs c, messages m
         WHERE c.id = p.club_id AND c.server_id = $1 AND p.removed AND m.id = p.root_id
             AND m.deleted_at IS NOT NULL",
        "DELETE FROM club_parts p USING clubs c, messages m
         WHERE c.id = p.club_id AND c.server_id = $1 AND p.removed AND m.id = p.root_id
             AND m.deleted_at IS NOT NULL AND NOT EXISTS (
                 SELECT FROM messages r WHERE r.thread_root_id = m.id AND (r.deleted_at IS NULL
                     OR EXISTS (SELECT FROM hidden_messages h WHERE h.message_id = r.id)))",
        "DELETE FROM clubs c WHERE server_id = $1 AND ended_at IS NOT NULL
             AND NOT EXISTS (SELECT FROM club_parts p WHERE p.club_id = c.id)",
        "UPDATE clubs c SET title = '', title_by = NULL
         WHERE server_id = $1 AND ended_at IS NOT NULL AND NOT EXISTS (
             SELECT FROM club_parts p JOIN messages m ON m.id = p.root_id
             WHERE p.club_id = c.id AND m.deleted_at IS NULL)",
    ] {
        sqlx::query(query).bind(server_id).execute(&mut *db).await?;
    }
    Ok(())
}

/// Whether the thread is a talk that is closed for this person.
pub async fn is_closed_for(db: &mut PgConnection, root_id: Uuid, user_id: Uuid) -> Result<bool> {
    let is_closed = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM club_parts p WHERE p.root_id = $1
             AND NOT EXISTS (SELECT FROM club_marks WHERE part_id = p.id AND user_id = $2)
             AND NOT EXISTS (SELECT FROM club_opens WHERE part_id = p.id AND user_id = $2))",
    )
    .bind(root_id)
    .bind(user_id)
    .fetch_one(db)
    .await?;
    Ok(is_closed)
}

pub async fn is_in_talk(db: &mut PgConnection, message_id: Uuid) -> Result<bool> {
    let found = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM messages m
             JOIN club_parts p ON p.root_id = coalesce(m.thread_root_id, m.id) WHERE m.id = $1)",
    )
    .bind(message_id)
    .fetch_one(db)
    .await?;
    Ok(found)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn steps(sharing: usize, hiding: usize, done: (usize, usize), parts: usize) -> (usize, bool) {
        bar(sharing, hiding, &Done { sharing: done.0, hiding: done.1 }, parts)
    }

    #[test]
    fn only_two_who_hide_in_a_group_of_four_count() {
        assert_eq!(steps(3, 0, (6, 0), 4), (5, false));
        // Too few people.
        assert_eq!(steps(1, 2, (2, 8), 4), (5, false));
        // Only one of them, in whatever group.
        assert_eq!(steps(3, 1, (6, 4), 4), (5, false));
        assert_eq!(steps(9, 1, (18, 4), 4), (5, false));
        assert_eq!(steps(2, 2, (0, 8), 4), (5, true));
        // Nobody shares.
        assert_eq!(steps(0, 3, (0, 12), 4), (0, false));
        assert_eq!(steps(0, 4, (0, 8), 4), (5, true));
        assert_eq!(steps(0, 0, (0, 0), 4), (0, false));
    }

    #[test]
    fn the_bar_is_full_only_when_everyone_is_done() {
        assert_eq!(steps(3, 0, (89, 0), 30).0, 9);
        assert_eq!(steps(3, 0, (90, 0), 30).0, 10);
        assert_eq!(steps(3, 0, (1, 0), 30).0, 0);
    }

    #[test]
    fn a_title_mentions_nobody() {
        assert_eq!(heading(2, ""), "Part 2");
        assert_eq!(heading(2, "<@x>"), "Part 2: < @x>");
        assert!(!closed_text("<@x>").contains("<@"));
        assert!(!closed_text("").contains("  "));
    }
}
