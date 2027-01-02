use std::collections::{BTreeSet, HashSet};

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    App,
    access::{self, Access},
    ai,
    auth::Caller,
    celebrations::{self, Celebration},
    channels::Kind,
    clubs, copies, counters, decisions,
    dice::{Dice, Outcome},
    emoji,
    error::{Error, Result, invalid, is_duplicate},
    events::{self, Event, Personal},
    extract::{Json, Path, Query},
    files::{self, File},
    forms,
    free_times::{self, FreeTimes},
    game_news,
    game_votes::{self, GameVote},
    incidents::{self, WriteUp},
    later,
    link_previews::{self, Preview},
    log::Entry,
    overrides::Place,
    permissions::Permissions,
    picture_words, players, polls, quotes,
    reactions::{self, Reaction},
    slow_mode, stand_ins, streams, tasks, text, threads,
    wall::Picture,
};

type State = axum::extract::State<App>;

#[derive(Clone, Serialize, sqlx::FromRow)]
pub struct Message {
    pub id: Uuid,
    pub channel_id: Uuid,
    /// Orders messages within a server. Use it to page and to mark as read.
    pub seq: i64,
    /// The nil id, without a username, if the author deleted their account.
    pub author_id: Uuid,
    pub author_username: String,
    pub author_name: String,
    /// Set on a reply: the message that started the thread.
    pub thread_root_id: Option<Uuid>,
    /// Empty once deleted.
    pub body: String,
    /// Which emoji the names in the body stand for, by name. Left out without any.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub emoji: Option<sqlx::types::Json<emoji::Names>>,
    /// The dice that this server rolled for it. The body then says the same.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub roll: Option<sqlx::types::Json<Outcome>>,
    /// The form that it was made with. The body then says the same.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub form: Option<sqlx::types::Json<forms::Filled>>,
    /// The id the sender chose, so their app can match this to what it sent.
    pub nonce: Uuid,
    #[serde(with = "time::serde::rfc3339")]
    pub created_at: OffsetDateTime,
    #[serde(with = "time::serde::rfc3339::option")]
    pub edited_at: Option<OffsetDateTime>,
    pub deleted: bool,
    pub files: sqlx::types::Json<Vec<File>>,
    /// Those of its files that are on the photo wall, or were taken off it for good.
    pub wall: sqlx::types::Json<Vec<Picture>>,
    /// Filled in separately, because they depend on who gets the message.
    #[sqlx(skip)]
    pub reactions: Vec<Reaction>,
    pub pinned: bool,
    /// It is the line that tells of a copy that the author saved. Left out for any other.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub saved_copy: bool,
    /// Of the pages that it links to, in the order of the links. Left out without any.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub previews: Option<sqlx::types::Json<Vec<Preview>>>,
    /// In the timeline of its channel, where something broke.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub in_timeline: bool,
    /// It says how something broken was sorted out. Left out otherwise.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub write_up: Option<sqlx::types::Json<WriteUp>>,
    /// Left out unless someone marked it as a decision.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub decision: Option<sqlx::types::Json<decisions::Mark>>,
    #[serde(skip)]
    pub has_poll: bool,
    /// Filled in with the reactions. `body` is the poll as text then, for older apps.
    #[sqlx(skip)]
    pub poll: Option<polls::Poll>,
    #[serde(skip)]
    pub asks_for_players: bool,
    /// The same for asking who is up for a game.
    #[sqlx(skip)]
    pub players: Option<players::Players>,
    #[serde(skip)]
    pub has_free_times: bool,
    /// The same for a question about when people are free.
    #[sqlx(skip)]
    pub free_times: Option<FreeTimes>,
    #[serde(skip)]
    pub has_game_vote: bool,
    /// The same for a vote on a game night.
    #[sqlx(skip)]
    pub game_vote: Option<GameVote>,
    /// Set while it is in the server's quote book.
    pub quote_id: Option<Uuid>,
    /// False once the author has taken it out of there, and for what has no words of its own: in
    /// a poll and the like, `body` is only for older apps.
    pub quotable: bool,
    pub reply_count: i64,
    #[serde(with = "time::serde::rfc3339::option")]
    pub last_reply_at: Option<OffsetDateTime>,
    pub last_reply_by: Option<Uuid>,
    /// In a voice channel: the thread is the chat of a stream, and the body is its title.
    pub is_stream: bool,
    /// Empty while it is running.
    #[serde(with = "time::serde::rfc3339::option")]
    pub stream_ended_at: Option<OffsetDateTime>,
    /// For a stream that is a video that people watch together: the service that has it.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub video_from: Option<String>,
    /// The counter that apps draw over the picture. Left out without one.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub stream_counter: Option<sqlx::types::Json<counters::OnStream>>,
    /// It starts the talk about a part of a game club, and its text is made for each reader.
    #[serde(skip)]
    pub is_talk: bool,
    /// Left out for a message that is in no such talk.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub talk: Option<sqlx::types::Json<clubs::Talk>>,
    /// Set for what the server itself wrote, which has no author: an answer of the AI, a line
    /// about where it is allowed, news of a game, or people's days.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub kind: Option<String>,
    /// Left out for everything but an answer of the AI.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub ai_answer: Option<sqlx::types::Json<AiAnswer>>,
    /// What became of a question to the AI. Left out for other messages.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub ai_question: Option<String>,
    /// Left out for everything but news of a game.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub game_news: Option<sqlx::types::Json<game_news::Post>>,
    /// Left out for everything but people's days.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub celebration: Option<sqlx::types::Json<Celebration>>,
}

#[derive(Clone, Serialize, Deserialize)]
pub struct AiAnswer {
    /// Plain text. The body never has it, because older apps would show it as a person's.
    text: String,
    /// Whether it was longer.
    cut_off: bool,
    pub question_id: Uuid,
    /// Empty if they deleted their account.
    pub asked_by: Option<Uuid>,
    asked_by_name: String,
    /// How many messages the AI was given.
    given: i64,
    /// The last one of them that was changed since.
    changed: Option<Changed>,
}

#[derive(Clone, Serialize, Deserialize)]
struct Changed {
    message_id: Uuid,
    name: String,
    #[serde(with = "time::serde::rfc3339")]
    at: OffsetDateTime,
}

impl Message {
    /// Whether it says something that depends on who gets it.
    pub fn is_personal(&self) -> bool {
        !self.reactions.is_empty()
            || self.poll.is_some()
            || self.players.is_some()
            || self.free_times.is_some()
            || self.game_vote.is_some()
            || self.talk.is_some()
    }

    /// Whether it is in a talk that is closed for the person whose copy this is.
    pub fn is_closed(&self) -> bool {
        self.talk.as_ref().is_some_and(|talk| talk.closed)
    }

    /// Turns a copy that people share into the one for this person.
    pub fn seen_by(&mut self, viewer: &Access) {
        reactions::seen_by(&mut self.reactions, viewer.user_id);
        if let Some(poll) = &mut self.poll {
            poll.seen_by(viewer.user_id);
        }
        if let Some(players) = &mut self.players {
            players.seen_by(viewer);
        }
        if let Some(vote) = &mut self.game_vote {
            vote.seen_by(viewer);
        }
        if let Some(question) = &mut self.free_times {
            question.seen_by(viewer.user_id);
        }
        // Last, because it takes away what a closed talk must not show.
        clubs::seen_by(self, viewer.user_id);
    }
}

/// Selects `Message` from `messages m`. The arguments complete the query.
macro_rules! select_messages {
    ($rest:literal) => {
        concat!(
            "SELECT m.id, m.channel_id, m.seq,
                 coalesce(m.author_id, '00000000-0000-0000-0000-000000000000') AS author_id,
                 coalesce(u.username, '') AS author_username,
                 CASE m.kind WHEN 'message' THEN coalesce(u.display_name,
                         CASE WHEN m.is_talk THEN 'Game club' ELSE 'Deleted account' END)
                     WHEN 'ai_answer' THEN 'AI' WHEN 'game_news' THEN 'Game news'
                     WHEN 'celebration' THEN (SELECT s.name FROM servers s
                         JOIN channels c ON c.server_id = s.id WHERE c.id = m.channel_id)
                     ELSE 'Null9' END AS author_name,
                 m.thread_root_id,
                 CASE WHEN m.kind IN ('message', 'ai_answer', 'game_news', 'celebration')
                         OR m.deleted_at IS NOT NULL THEN m.body
                     ELSE replace(CASE m.kind
                         WHEN 'ai_allowed' THEN '{by} allowed the AI here. Messages in threads '
                             || 'from now on can be given to it when someone asks.'
                         WHEN 'ai_turned_off' THEN '{by} turned the AI off here.'
                         WHEN 'ai_host_off' THEN 'The host of this machine turned the AI off.'
                         ELSE 'The AI is on again here. Messages in threads from now on can be '
                             || 'given to it when someone asks.' END, '{by}',
                         coalesce((SELECT display_name FROM users WHERE id = m.by_id), 'Someone'))
                     END AS body,
                 nullif(m.kind, 'message') AS kind,
                 CASE WHEN m.kind = 'ai_answer' THEN (
                     SELECT json_build_object('text', a.text, 'cut_off', a.cut_off,
                         'question_id', a.question_id, 'asked_by', m.by_id,
                         'asked_by_name', coalesce(
                             (SELECT display_name FROM users WHERE id = m.by_id),
                             'Deleted account'),
                         'given', (SELECT count(*) FROM ai_given WHERE answer_id = m.id),
                         'changed', (
                             SELECT json_build_object('message_id', x.id, 'at', x.edited_at,
                                 'name', coalesce(w.display_name, 'Deleted account'))
                             FROM ai_given g JOIN messages x ON x.id = g.message_id
                             LEFT JOIN users w ON w.id = x.author_id
                             WHERE g.answer_id = m.id AND x.edited_at IS DISTINCT FROM g.edited_at
                             ORDER BY x.edited_at DESC LIMIT 1))
                     FROM ai_answers a WHERE a.message_id = m.id) END AS ai_answer,
                 (SELECT q.state FROM ai_questions q WHERE q.message_id = m.id) AS ai_question,
                 CASE WHEN m.kind = 'game_news' AND m.deleted_at IS NULL THEN (
                     SELECT json_build_object('app_id', g.app_id, 'name', g.name,
                         'title', g.title, 'link', g.link)
                     FROM game_posts g WHERE g.message_id = m.id) END AS game_news,
                 CASE WHEN m.kind = 'celebration' AND m.deleted_at IS NULL THEN (
                     SELECT json_build_object('month', ce.month, 'day', ce.day, 'people', (
                         SELECT coalesce(json_agg(json_build_object('user_id', p.user_id,
                             'name', w.display_name, 'words', d.words, 'years', p.years)
                             ORDER BY p.place), '[]')
                         FROM celebrated_people p JOIN users w ON w.id = p.user_id
                         LEFT JOIN celebration_days d ON d.id = p.day_id
                         WHERE p.message_id = m.id))
                     FROM celebrations ce WHERE ce.message_id = m.id) END AS celebration,
                 m.emoji, m.roll, m.form, m.nonce, m.created_at,
                 m.edited_at, m.deleted_at IS NOT NULL AS deleted, replies.count AS reply_count,
                 coalesce((SELECT json_agg(json_build_object('id', f.id, 'name', f.name,
                         'size', f.size, 'cleared', f.clearing_id IS NOT NULL, 'has_words',
                         f.clearing_id IS NULL
                             AND EXISTS (SELECT FROM picture_words w WHERE w.file_id = f.id))
                         ORDER BY f.position)
                     FROM files f WHERE f.message_id = m.id), '[]') AS files,
                 coalesce((SELECT json_agg(json_build_object('file_id', f.id,
                         'stays_off', w.stays_off, 'for_good', w.for_good, 'put_at', w.put_at,
                         'put_by', CASE WHEN w.put_at IS NOT NULL THEN
                             coalesce(w.put_by, '00000000-0000-0000-0000-000000000000') END,
                         'put_by_name', CASE WHEN w.put_at IS NOT NULL THEN
                             coalesce(p.display_name, 'Deleted account') END)
                         ORDER BY f.position)
                     FROM files f JOIN wall w ON w.file_id = f.id
                     LEFT JOIN users p ON p.id = w.put_by
                     WHERE f.message_id = m.id AND (w.put_at IS NOT NULL OR w.stays_off)),
                     '[]') AS wall,
                 EXISTS (SELECT FROM pins p WHERE p.message_id = m.id) AS pinned,
                 m.saved_copy AND m.deleted_at IS NULL AS saved_copy,
                 (SELECT json_agg(json_build_object('id', lp.id, 'url', lp.url, 'title', lp.title,
                         'description', lp.description, 'picture',
                         CASE WHEN lp.picture IS NOT NULL THEN json_build_object(
                             'width', lp.width, 'height', lp.height) END)
                         ORDER BY strpos(m.body, lp.url), lp.id)
                     FROM link_previews lp JOIN servers ls ON ls.id = lp.server_id
                     WHERE lp.message_id = m.id AND ls.link_previews) AS previews,
                 EXISTS (SELECT FROM incident_entries e WHERE e.message_id = m.id) AS in_timeline,
                 (SELECT json_build_object('began_at', w.began_at, 'ended_at', w.ended_at,
                         'place', CASE WHEN i.id IS NOT NULL THEN json_build_object(
                             'incident', i.id, 'channel', i.channel_id, 'server', i.server_id) END)
                     FROM incident_write_ups w LEFT JOIN incidents i ON i.id = w.incident_id
                     WHERE w.message_id = m.id AND m.deleted_at IS NULL) AS write_up,
                 (SELECT json_build_object('id', d.id, 'line', d.line, 'marked_by',
                         coalesce(d.marked_by, '00000000-0000-0000-0000-000000000000'),
                         'marked_by_name', coalesce(marker.display_name, 'Deleted account'),
                         'replaced_by', d.replaced_by)
                     FROM decisions d LEFT JOIN users marker ON marker.id = d.marked_by
                     WHERE d.message_id = m.id) AS decision,
                 EXISTS (SELECT FROM polls po WHERE po.message_id = m.id) AS has_poll,
                 EXISTS (SELECT FROM player_asks pa WHERE pa.message_id = m.id)
                     AS asks_for_players,
                 EXISTS (SELECT FROM free_times ft WHERE ft.message_id = m.id) AS has_free_times,
                 EXISTS (SELECT FROM game_votes gv WHERE gv.message_id = m.id) AS has_game_vote,
                 (SELECT q.id FROM quotes q WHERE q.message_id = m.id) AS quote_id,
                 m.kind = 'message' AND NOT m.saved_copy AND m.roll IS NULL AND m.form IS NULL
                     AND NOT EXISTS (SELECT FROM refused_quotes q WHERE q.message_id = m.id)
                     AND NOT EXISTS (SELECT FROM polls po WHERE po.message_id = m.id)
                     AND NOT EXISTS (SELECT FROM free_times ft WHERE ft.message_id = m.id)
                     AND NOT EXISTS (SELECT FROM player_asks pa WHERE pa.message_id = m.id)
                     AND NOT EXISTS (SELECT FROM game_votes gv WHERE gv.message_id = m.id)
                     -- Everyone sees a quote, and the talk is closed for some of them.
                     AND NOT EXISTS (SELECT FROM club_parts cp
                         WHERE cp.root_id = coalesce(m.thread_root_id, m.id))
                     AS quotable,
                 replies.last AS last_reply_at, replies.last_by AS last_reply_by,
                 st.message_id IS NOT NULL AS is_stream, st.ended_at AS stream_ended_at,
                 st.video_from,
                 (SELECT json_build_object('counter_id', sc.counter_id, 'corner', sc.corner)
                     FROM stream_counters sc WHERE sc.message_id = m.id) AS stream_counter,
                 m.is_talk, ",
            $crate::clubs::talk_of_message!(),
            " AS talk
             FROM messages m LEFT JOIN users u ON u.id = m.author_id
             LEFT JOIN streams st ON st.message_id = m.id
             CROSS JOIN LATERAL (
                 SELECT count(*) AS count, max(r.created_at) AS last,
                     (array_agg(r.author_id ORDER BY r.seq DESC))[1] AS last_by
                 FROM messages r
                 WHERE r.thread_root_id = m.id AND r.deleted_at IS NULL) replies ",
            $rest
        )
    };
}

#[derive(Deserialize)]
pub struct Page {
    /// Messages older than this `seq`, newest page first.
    before: Option<i64>,
    /// Messages newer than this `seq`, oldest page first.
    after: Option<i64>,
    limit: Option<i64>,
}

#[derive(Serialize)]
pub struct Messages {
    /// Always oldest first.
    messages: Vec<Message>,
    /// True when there are more in the direction asked for.
    has_more: bool,
}

#[derive(Serialize)]
pub struct Found {
    #[serde(flatten)]
    page: Messages,
    /// The files among them whose words match, instead of or as well as the text.
    found_in_pictures: Vec<Uuid>,
}

#[derive(Deserialize)]
pub struct Create {
    #[serde(default)]
    body: String,
    nonce: Uuid,
    thread_root_id: Option<Uuid>,
    /// Instead of `thread_root_id`: writes in the talk about this part of a game club.
    club_part_id: Option<Uuid>,
    /// Dice to roll, instead of a body and files.
    roll: Option<String>,
    /// Files uploaded to this channel beforehand.
    #[serde(default)]
    file_ids: Vec<Uuid>,
    /// With the body as its question.
    poll: Option<polls::Create>,
    /// With the body as the game.
    players: Option<players::Create>,
    /// A filled in form, instead of everything else. Its files are among the answers.
    form: Option<forms::Sent>,
    /// The same, with the body as what it is for.
    free_times: Option<free_times::Create>,
    /// Without a body: the server fills it in.
    game_vote: Option<game_votes::Create>,
    /// Asks the AI. Apps only set this after telling the person where the question goes, so
    /// `@ai` alone asks nothing.
    #[serde(default)]
    ask_ai: bool,
}

#[derive(Deserialize)]
pub struct Update {
    body: String,
}

#[derive(Deserialize)]
pub struct Read {
    seq: i64,
}

/// Sent as a body, not in the address, so that searches stay out of proxy logs.
#[derive(Deserialize)]
pub struct Search {
    query: String,
    channel_id: Option<Uuid>,
    author_id: Option<Uuid>,
    before: Option<i64>,
    limit: Option<i64>,
}

pub fn page_size(limit: Option<i64>) -> i64 {
    limit.unwrap_or(50).clamp(1, 100)
}

/// A channel's messages, without the replies inside threads.
pub async fn list(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Query(page): Query<Page>,
) -> Result<Json<Messages>> {
    let mut db = app.db.acquire().await?;
    access::for_channel(&mut db, channel_id, caller.user_id).await?;
    load_page(&mut db, caller.user_id, channel_id, None, page).await.map(Json)
}

/// One message, such as the one that started the thread of a reply found by searching.
pub async fn show(app: State, caller: Caller, Path(id): Path<Uuid>) -> Result<Json<Message>> {
    let mut db = app.db.acquire().await?;
    Ok(Json(find_visible(&mut db, id, caller.user_id).await?.0))
}

/// The replies in a thread.
pub async fn replies(
    app: State,
    caller: Caller,
    Path(root_id): Path<Uuid>,
    Query(page): Query<Page>,
) -> Result<Json<Messages>> {
    let mut db = app.db.acquire().await?;
    let root = find_visible(&mut db, root_id, caller.user_id).await?.0;
    load_page(&mut db, caller.user_id, root.channel_id, Some(root_id), page).await.map(Json)
}

async fn load_page(
    db: &mut PgConnection,
    viewer: Uuid,
    channel_id: Uuid,
    root_id: Option<Uuid>,
    page: Page,
) -> Result<Messages> {
    if page.before.is_some() && page.after.is_some() {
        return invalid("Use before or after, not both.");
    }
    let limit = page_size(page.limit);
    let forwards = page.after.is_some();
    // A deleted message still shows while there are replies hanging from it.
    // One query for each direction and place, so that each can use its own index.
    let query = match (root_id, forwards) {
        (None, false) => select_messages!(
            "WHERE m.channel_id = $1 AND m.thread_root_id IS NULL AND $2::uuid IS NULL
                 AND m.seq < $3 AND (m.deleted_at IS NULL OR replies.count > 0)
             ORDER BY m.seq DESC LIMIT $4"
        ),
        (None, true) => select_messages!(
            "WHERE m.channel_id = $1 AND m.thread_root_id IS NULL AND $2::uuid IS NULL
                 AND m.seq > $3 AND (m.deleted_at IS NULL OR replies.count > 0)
             ORDER BY m.seq LIMIT $4"
        ),
        (Some(_), false) => select_messages!(
            "WHERE m.channel_id = $1 AND m.thread_root_id = $2 AND m.seq < $3
                 AND m.deleted_at IS NULL
             ORDER BY m.seq DESC LIMIT $4"
        ),
        (Some(_), true) => select_messages!(
            "WHERE m.channel_id = $1 AND m.thread_root_id = $2 AND m.seq > $3
                 AND m.deleted_at IS NULL
             ORDER BY m.seq LIMIT $4"
        ),
    };
    let mut messages: Vec<Message> = sqlx::query_as(query)
        .bind(channel_id)
        .bind(root_id)
        .bind(page.after.or(page.before).unwrap_or(i64::MAX))
        .bind(limit + 1)
        .fetch_all(&mut *db)
        .await?;
    let has_more = messages.len() as i64 > limit;
    messages.truncate(limit as usize);
    if !forwards {
        messages.reverse();
    }
    fill(db, &mut messages, Some(viewer)).await?;
    Ok(Messages { messages, has_more })
}

/// Adds what depends on who gets the messages. None is for a copy that people share:
/// `Message::seen_by` then has to follow for each of them.
async fn fill(db: &mut PgConnection, messages: &mut [Message], viewer: Option<Uuid>) -> Result<()> {
    for message in &mut *messages {
        if let Some(celebration) = &message.celebration {
            message.body = celebration.as_text(&message.author_name);
        }
    }
    reactions::fill(db, messages, viewer).await?;
    polls::fill(db, messages, viewer).await?;
    players::fill(db, messages, viewer).await?;
    free_times::fill(db, messages, viewer).await?;
    game_votes::fill(db, messages, viewer).await?;
    if let Some(viewer) = viewer {
        incidents::fill_write_ups(db, messages, viewer).await?;
        // Last, because it takes away what a closed talk must not show.
        messages.iter_mut().for_each(|message| clubs::seen_by(message, viewer));
    }
    Ok(())
}

/// `viewer` is the person who gets to see them. See `fill` for None.
pub async fn by_ids(
    db: &mut PgConnection,
    ids: &[Uuid],
    viewer: Option<Uuid>,
) -> Result<Vec<Message>> {
    let mut messages = sqlx::query_as(select_messages!("WHERE m.id = ANY($1)"))
        .bind(ids)
        .fetch_all(&mut *db)
        .await?;
    fill(db, &mut messages, viewer).await?;
    Ok(messages)
}

/// One that is certain to exist.
pub async fn by_id(db: &mut PgConnection, id: Uuid, viewer: Uuid) -> Result<Message> {
    by_ids(db, &[id], Some(viewer)).await?.pop().ok_or(Error::NotFound)
}

/// Finds a message in a channel that the person can see.
pub async fn find_visible(
    db: &mut PgConnection,
    message_id: Uuid,
    user_id: Uuid,
) -> Result<(Message, Access)> {
    let message = by_ids(db, &[message_id], Some(user_id)).await?.pop().ok_or(Error::NotFound)?;
    let access = access::for_channel(db, message.channel_id, user_id).await?;
    Ok((message, access))
}

/// Like `find_visible`, for changing the message. See `access::lock_for_channel`. What it returns
/// is not for sending: it holds the whole message, also in a talk that is closed for the person.
pub async fn lock_message(
    db: &mut PgConnection,
    message_id: Uuid,
    user_id: Uuid,
) -> Result<(Message, Access)> {
    let message = by_ids(db, &[message_id], None).await?.pop().ok_or(Error::NotFound)?;
    let access = access::lock_for_channel(db, message.channel_id, user_id).await?;
    Ok((message, access))
}

/// Sending the same nonce again returns the first message instead of a second copy,
/// so an app can safely retry when it did not hear back.
pub async fn create(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(mut body): Json<Create>,
) -> Result<(StatusCode, Json<Message>)> {
    app.limits.message(caller.user_id)?;
    // The talk about a part of a game club is a thread too.
    let in_thread = body.thread_root_id.is_some() || body.club_part_id.is_some();
    let form = body.form.take();
    if form.is_some() {
        let has_more = !body.body.is_empty() || !body.file_ids.is_empty();
        let asks = body.poll.is_some() || body.free_times.is_some() || body.players.is_some();
        let asks = asks || body.game_vote.is_some();
        if has_more || asks || body.roll.is_some() || in_thread {
            return invalid("A form is a message of its own, outside of threads.");
        }
    }
    let poll = body.poll.take().map(|poll| poll.check(&body.body)).transpose()?;
    if let Some(poll) = &poll {
        if !body.file_ids.is_empty() {
            return invalid("A poll holds no files.");
        }
        body.body.clone_from(&poll.question);
    }
    let players = body.players.take().map(|new| new.check(&body.body)).transpose()?;
    if let Some(players) = &players {
        if poll.is_some() || !body.file_ids.is_empty() || in_thread {
            return invalid("Ask for players in the channel itself, without a poll or files.");
        }
        body.body.clone_from(&players.game);
    }
    let game_vote = body.game_vote.take().map(game_votes::Create::check).transpose()?;
    if let Some(vote) = &game_vote {
        let has_more = !body.body.is_empty() || !body.file_ids.is_empty() || body.roll.is_some();
        let asks = poll.is_some() || players.is_some() || body.free_times.is_some();
        if has_more || asks || in_thread {
            return invalid("A vote on a game night is in the channel itself, with nothing else.");
        }
        body.body = vote.body();
    }
    let now = OffsetDateTime::now_utc();
    let question = body.free_times.take().map(|asked| asked.check(&body.body, now)).transpose()?;
    if let Some(question) = &question {
        if poll.is_some() || players.is_some() || !body.file_ids.is_empty() {
            return invalid("A message that asks when people are free holds no poll and no files.");
        }
        body.body.clone_from(&question.title);
    }
    let roll = match &body.roll {
        None => None,
        Some(_) if !body.body.is_empty() || !body.file_ids.is_empty() => {
            return invalid("A roll has no other text and no files.");
        }
        Some(dice) => Some(Dice::read(dice)?.roll()),
    };
    if let Some(roll) = &roll {
        body.body = roll.to_string();
    }
    if form.is_none() {
        text::message(&body.body, !body.file_ids.is_empty())?;
    }
    text::at_most("The number of files", body.file_ids.len(), files::FILES_PER_MESSAGE)?;
    if body.ask_ai && (form.is_some() || poll.is_some() || question.is_some() || roll.is_some()) {
        return invalid("A question to the AI is a message of its own.");
    }
    if body.ask_ai && !text::asks_ai(&body.body) {
        return invalid("A question to the AI has @ai in it, so that everyone sees it.");
    }
    let mut tx = app.db.begin().await?;
    let access = access::lock_for_channel(&mut tx, channel_id, caller.user_id).await?;
    access.require_in(channel_id, Permissions::SEND_MESSAGES)?;
    // Checked when a file is announced too, but that may have changed since.
    if !body.file_ids.is_empty() {
        access.require_in(channel_id, Permissions::ATTACH_FILES)?;
    }
    let (kind, slow_mode_seconds, form_only): (Kind, i32, bool) =
        sqlx::query_as("SELECT kind, slow_mode_seconds, form_only FROM channels WHERE id = $1")
            .bind(channel_id)
            .fetch_one(&mut *tx)
            .await?;
    let topic = match body.club_part_id {
        Some(_) if body.thread_root_id.is_some() => {
            return invalid("Write in a thread or about a part of a game club, not both.");
        }
        Some(part_id) => Some(clubs::Topic::find(&mut tx, part_id, channel_id).await?),
        None => None,
    };
    if let Some(topic) = &topic {
        body.thread_root_id = topic.root_id;
    }
    // Only streams start a thread in a voice channel.
    if kind != Kind::Text && body.thread_root_id.is_none() {
        return Err(Error::Forbidden("Voice channels only hold the chats of streams."));
    }
    if let Some(root_id) = body.thread_root_id {
        let root: Option<(Option<Uuid>, bool)> = sqlx::query_as(
            "SELECT thread_root_id, deleted_at IS NOT NULL FROM messages
             WHERE id = $1 AND channel_id = $2",
        )
        .bind(root_id)
        .bind(channel_id)
        .fetch_optional(&mut *tx)
        .await?;
        match root {
            Some((None, false)) => {}
            Some((Some(_), _)) => return invalid("Reply to the message that started the thread."),
            Some((None, true)) => {
                return Err(Error::Conflict("The message you are replying to was deleted."));
            }
            None => return invalid("The message you are replying to is not in this channel."),
        }
    }

    let sent: Option<(Uuid, Uuid)> =
        sqlx::query_as("SELECT id, channel_id FROM messages WHERE author_id = $1 AND nonce = $2")
            .bind(caller.user_id)
            .bind(body.nonce)
            .fetch_optional(&mut *tx)
            .await?;
    if let Some((id, sent_to)) = sent {
        if sent_to != channel_id {
            return Err(NONCE_USED);
        }
        let message =
            by_ids(&mut tx, &[id], Some(caller.user_id)).await?.pop().ok_or(Error::NotFound)?;
        drop(tx);
        stand_ins::owner_is_here(&app.db, caller.user_id).await?;
        return Ok((StatusCode::OK, Json(message)));
    }

    // After looking for the nonce: sending again is not writing again, also when the form has
    // changed since.
    if form_only && form.is_none() && !in_thread {
        return Err(forms::NEEDED);
    }
    let form = match form {
        Some(form) => Some(form.check(&mut tx, &access, channel_id).await?),
        None => None,
    };
    if let Some(form) = &form {
        body.body = form.as_text();
        text::message(&body.body, false)?;
        body.file_ids = form.file_ids();
        if !body.file_ids.is_empty() {
            access.require_in(channel_id, Permissions::ATTACH_FILES)?;
        }
    }
    // After looking for the nonce: sending again is not writing or asking again.
    let place_in_line = if body.ask_ai {
        Some(ai::reserve(&app, &mut tx, channel_id, caller.user_id).await?)
    } else {
        None
    };
    slow_mode::write(&mut tx, &access, channel_id, slow_mode_seconds).await?;
    if let Some(topic) = topic.filter(|topic| topic.root_id.is_none()) {
        let root_id = topic.start(&mut tx, access.server_id, channel_id).await?;
        body.thread_root_id = Some(root_id);
    }
    if let Some(root_id) = body.thread_root_id.filter(|_| body.ask_ai) {
        ai::require_open(&mut tx, root_id, caller.user_id).await?;
    }
    let emoji = emoji::in_text(&mut tx, access.server_id, &body.body, &emoji::Names::new()).await?;
    let id = Uuid::now_v7();
    let event = Event::MessageCreated { channel: channel_id, message: id };
    let seq = events::emit(&mut tx, access.server_id, event).await?;
    let inserted = sqlx::query(
        "INSERT INTO messages (id, channel_id, seq, author_id, thread_root_id, body, emoji, nonce,
             roll, form)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)",
    )
    .bind(id)
    .bind(channel_id)
    .bind(seq)
    .bind(caller.user_id)
    .bind(body.thread_root_id)
    .bind(&body.body)
    .bind(emoji)
    .bind(body.nonce)
    .bind(roll.map(sqlx::types::Json))
    .bind(form.map(sqlx::types::Json))
    .execute(&mut *tx)
    .await;
    match inserted {
        // Sent to another server at the same moment, with the same nonce.
        Err(e) if is_duplicate(&e) => return Err(NONCE_USED),
        other => other?,
    };
    if let Some(poll) = &poll {
        poll.add(&mut tx, id).await?;
    }
    if let Some(players) = &players {
        players.add(&app, &mut tx, &access, id, channel_id).await?;
    }
    if let Some(vote) = &game_vote {
        vote.add(&mut tx, &access, id).await?;
    }
    if let Some(question) = &question {
        question.add(&mut tx, id).await?;
    }
    let mentioned = set_mentions(&mut tx, access.server_id, id, &body.body).await?;
    if !body.file_ids.is_empty() {
        files::attach(&mut tx, &body.file_ids, id, channel_id, caller.user_id).await?;
    }
    if let Some(root_id) = body.thread_root_id {
        let reply = threads::Reply { root_id, channel_id, seq };
        threads::follow_after_reply(&mut tx, reply, &access, mentioned).await?;
    }
    if place_in_line.is_some() {
        ai::note_question(&mut tx, id).await?;
    }
    let message =
        by_ids(&mut tx, &[id], Some(caller.user_id)).await?.pop().ok_or(Error::NotFound)?;
    tx.commit().await?;
    if let Some(place) = place_in_line {
        place.fill(ai::Question {
            id,
            root_id: body.thread_root_id.unwrap_or(id),
            channel_id,
            server_id: access.server_id,
            asker: caller.user_id,
        });
    }
    stand_ins::owner_is_here(&app.db, caller.user_id).await?;
    Ok((StatusCode::CREATED, Json(message)))
}

/// Writes something of the server's own in a channel, and returns its id and number. `place` is
/// the server and the channel. Lock the server first.
pub async fn write_line(
    db: &mut PgConnection,
    (server_id, channel): (Uuid, Uuid),
    kind: &str,
    by: Option<Uuid>,
    body: &str,
) -> Result<(Uuid, i64)> {
    let message = Uuid::now_v7();
    let seq = events::emit(db, server_id, Event::MessageCreated { channel, message }).await?;
    // The words of most kinds are in `select_messages`, because the name in them can change.
    sqlx::query(
        "INSERT INTO messages (id, channel_id, seq, kind, by_id, body, nonce)
         VALUES ($1, $2, $3, $4, $5, $6, $1)",
    )
    .bind(message)
    .bind(channel)
    .bind(seq)
    .bind(kind)
    .bind(by)
    .bind(body)
    .execute(db)
    .await?;
    Ok((message, seq))
}

pub const NONCE_USED: Error = Error::Conflict("That nonce was already used for another message.");

/// Only the author can edit: nobody can put words in someone else's mouth.
pub async fn update(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
    Json(body): Json<Update>,
) -> Result<Json<Message>> {
    app.limits.message(caller.user_id)?;
    let mut tx = app.db.begin().await?;
    let (message, access) = lock_message(&mut tx, message_id, caller.user_id).await?;
    if message.author_id != caller.user_id {
        return Err(Error::Forbidden("Only the author can edit a message."));
    }
    polls::refuse_edit(&message)?;
    players::refuse_edit(&message)?;
    copies::refuse_change(&message)?;
    forms::refuse_edit(&message)?;
    free_times::refuse_edit(&message)?;
    game_votes::refuse_edit(&message)?;
    if message.roll.is_some() {
        return Err(Error::Forbidden("Nobody can change what the dice showed."));
    }
    let new = if message.is_stream {
        streams::title(&body.body)?
    } else {
        text::message(&body.body, !message.files.is_empty())?.to_owned()
    };
    access.require_in(message.channel_id, Permissions::SEND_MESSAGES)?;
    // The title of a stream tells nobody, and is only text.
    let text = if message.is_stream { "" } else { &new };
    let before = message.emoji.map(|names| names.0).unwrap_or_default();
    let emoji = emoji::in_text(&mut tx, access.server_id, text, &before).await?;
    let changed = sqlx::query(
        "UPDATE messages SET body = $2, emoji = $3, edited_at = now()
         WHERE id = $1 AND deleted_at IS NULL",
    )
    .bind(message_id)
    .bind(&new)
    .bind(emoji)
    .execute(&mut *tx)
    .await?;
    if changed.rows_affected() == 0 {
        return Err(Error::NotFound);
    }
    if !quotes::fits(&new) {
        quotes::forget_message(&mut tx, message_id).await?;
    }
    link_previews::after_edit(&mut tx, message_id, &new).await?;
    let mentioned = set_mentions(&mut tx, access.server_id, message_id, text).await?;
    if let Some(root_id) = message.thread_root_id {
        let reply = threads::Reply { root_id, channel_id: message.channel_id, seq: message.seq };
        threads::follow(&mut tx, reply, &access, mentioned).await?;
    }
    let event = Event::MessageUpdated { channel: message.channel_id, message: message_id };
    events::emit(&mut tx, access.server_id, event).await?;
    ai::message_edited(&mut tx, access.server_id, message_id).await?;
    let message =
        by_ids(&mut tx, &[message_id], Some(caller.user_id)).await?.pop().ok_or(Error::NotFound)?;
    tx.commit().await?;
    Ok(Json(message))
}

/// Erases the text, form, files, previews, reactions, pin, quote, poll and question about free
/// times at once, who was in for a game, every vote on a game night, and what tasks and decisions
/// copied from it. An empty record stays so that threads and timelines hold together and apps that
/// were offline learn of it.
pub async fn delete(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let (message, access) = lock_message(&mut tx, message_id, caller.user_id).await?;
    let can_go =
        message.ai_answer.is_some() || message.game_news.is_some() || message.celebration.is_some();
    if message.kind.is_some() && !can_go && !message.deleted {
        return Err(Error::Forbidden("Nobody can delete what says where the AI is allowed."));
    }
    let asked_by = message.ai_answer.as_ref().and_then(|answer| answer.asked_by);
    let is_own = asked_by.unwrap_or(message.author_id) == caller.user_id;
    if !is_own {
        access.require_in(message.channel_id, Permissions::MANAGE_MESSAGES)?;
    }
    copies::refuse_change(&message)?;
    if message.is_stream && message.stream_ended_at.is_none() {
        return Err(Error::Conflict("That stream is still running."));
    }
    if message.is_talk {
        clubs::check_deletion(&mut tx, message_id).await?;
    }
    // If it was hidden because of a report, nobody can show it again.
    sqlx::query("DELETE FROM hidden_messages WHERE message_id = $1")
        .bind(message_id)
        .execute(&mut *tx)
        .await?;
    sqlx::query("DELETE FROM incident_write_ups WHERE message_id = $1")
        .bind(message_id)
        .execute(&mut *tx)
        .await?;
    let deleted = erase(&mut tx, access.server_id, &message).await?;
    // `erase` leaves this, because a hidden message can come back.
    sqlx::query("DELETE FROM refused_quotes WHERE message_id = $1")
        .bind(message_id)
        .execute(&mut *tx)
        .await?;
    if deleted && !is_own {
        deletion_entry(&message).add(&mut tx, &access).await?;
    }
    tx.commit().await?;
    if deleted {
        app.wake_file_removal();
        app.ai.line.forget(|question| question.id == message_id);
    }
    Ok(StatusCode::NO_CONTENT)
}

/// For the log, when someone deletes another person's message. About the message, never what it
/// said or what its files were called.
pub fn deletion_entry(message: &Message) -> Entry {
    Entry::new("message_deleted")
        .place(Place::Channel(message.channel_id))
        .person(Some(message.author_id).filter(|id| !id.is_nil()))
        .detail("message_id", message.id)
        .moment("sent_at", message.created_at)
        .detail("files", message.files.len())
        .detail("is_reply", message.thread_root_id.is_some())
        .detail_if("by_ai", message.ai_answer.as_ref().map(|_| true))
        .detail_if("is_game_news", message.game_news.as_ref().map(|_| true))
        .detail_if("is_celebration", message.celebration.as_ref().map(|_| true))
}

/// Lock the server first, and call `App::wake_file_removal` after committing. False if the
/// message was already deleted.
pub async fn erase(db: &mut PgConnection, server_id: Uuid, message: &Message) -> Result<bool> {
    let deleted = sqlx::query(
        "UPDATE messages SET body = '', emoji = NULL, roll = NULL, form = NULL,
             deleted_at = now()
         WHERE id = $1 AND deleted_at IS NULL",
    )
    .bind(message.id)
    .execute(&mut *db)
    .await?;
    if deleted.rows_affected() == 0 {
        return Ok(false);
    }
    let parts = erase_parts(db, &[message.id]).await?;
    parts.announce(db, server_id, message.channel_id).await?;
    if message.talk.is_some() {
        clubs::tidy(db, server_id).await?;
    }
    let event = Event::MessageUpdated { channel: message.channel_id, message: message.id };
    events::emit(db, server_id, event).await?;
    Ok(true)
}

/// What went with messages that were deleted.
pub struct Parts {
    /// How many files there were.
    pub files: u64,
    /// The channel and id of each task made from one of them.
    tasks: Vec<(Uuid, Uuid)>,
    was_decided: bool,
    /// The channel and id of each timeline that has one of them.
    incidents: Vec<(Uuid, Uuid)>,
    /// Who kept one of them for later.
    kept_by: HashSet<Uuid>,
}

/// Erases everything that hangs on these messages, once they are deleted ones. It leaves what a
/// report keeps of them.
pub async fn erase_parts(db: &mut PgConnection, messages: &[Uuid]) -> Result<Parts> {
    for query in [
        "DELETE FROM mentions WHERE message_id = ANY($1)",
        "DELETE FROM reactions WHERE message_id = ANY($1)",
        "DELETE FROM pins WHERE message_id = ANY($1)",
        "DELETE FROM polls WHERE message_id = ANY($1)",
        "DELETE FROM player_asks WHERE message_id = ANY($1)",
        "DELETE FROM free_times WHERE message_id = ANY($1)",
        "DELETE FROM game_votes WHERE message_id = ANY($1)",
        "DELETE FROM link_previews WHERE message_id = ANY($1)",
        "DELETE FROM quotes WHERE message_id = ANY($1)",
    ] {
        sqlx::query(query).bind(messages).execute(&mut *db).await?;
    }
    game_news::erase(db, messages).await?;
    celebrations::erase(db, messages).await?;
    let files = sqlx::query("DELETE FROM files WHERE message_id = ANY($1)")
        .bind(messages)
        .execute(&mut *db)
        .await?;
    Ok(Parts {
        files: files.rows_affected(),
        tasks: tasks::forget_messages(db, messages).await?,
        was_decided: decisions::forget_messages(db, messages).await?,
        incidents: incidents::with_messages(db, messages).await?,
        kept_by: later::forget_messages(db, messages).await?,
    })
}

impl Parts {
    /// Tells everyone about the tasks, timelines and decisions that changed with messages of this
    /// channel, and whoever kept one for later about their list.
    pub async fn announce(
        &self,
        db: &mut PgConnection,
        server_id: Uuid,
        channel: Uuid,
    ) -> Result<()> {
        for &(channel, task) in &self.tasks {
            events::emit(db, server_id, Event::TaskChanged { channel, task }).await?;
        }
        for &(channel, incident) in &self.incidents {
            events::emit(db, server_id, Event::IncidentChanged { channel, incident }).await?;
        }
        if self.was_decided {
            events::emit(db, server_id, Event::DecisionsChanged { channel }).await?;
        }
        for &person in &self.kept_by {
            events::tell_person(db, person, Personal::LaterChanged).await?;
        }
        Ok(())
    }
}

/// Marks everything up to `seq` as read. Never moves backwards, so that a slow
/// device cannot undo what a faster one has read.
pub async fn mark_read(
    app: State,
    caller: Caller,
    Path(channel_id): Path<Uuid>,
    Json(body): Json<Read>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let access = access::for_channel(&mut tx, channel_id, caller.user_id).await?;
    let read: Option<i64> = sqlx::query_scalar(
        "INSERT INTO read_markers (user_id, channel_id, seq)
         SELECT $1, $2, least($3, last_event) FROM servers WHERE id = $4
         ON CONFLICT (user_id, channel_id) DO UPDATE SET seq = excluded.seq
             WHERE read_markers.seq < excluded.seq
         RETURNING seq",
    )
    .bind(caller.user_id)
    .bind(channel_id)
    .bind(body.seq)
    .bind(access.server_id)
    .fetch_optional(&mut *tx)
    .await?;
    if let Some(seq) = read {
        let change = Personal::ChannelRead { channel_id, seq };
        events::tell_person(&mut tx, caller.user_id, change).await?;
        tx.commit().await?;
    }
    Ok(StatusCode::NO_CONTENT)
}

/// Sets how far the person has read back to just before this message: in its thread if it is a
/// reply, and in its channel otherwise. Never moves forwards, because then something in between
/// would count as read that they never saw.
pub async fn mark_unread(
    app: State,
    caller: Caller,
    Path(message_id): Path<Uuid>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let (message, access) = find_visible(&mut tx, message_id, caller.user_id).await?;
    if message.deleted {
        return Err(Error::NotFound);
    }
    if message.is_closed() {
        return Err(Error::Conflict("Open this talk first, to mark something in it as unread."));
    }
    let before = message.seq - 1;
    if let Some(root_id) = message.thread_root_id {
        threads::mark_unread(&mut tx, &access, root_id, before).await?;
        tx.commit().await?;
        return Ok(StatusCode::NO_CONTENT);
    }
    if message.is_stream {
        return Err(Error::Conflict("A stream is never unread, only what people write about it."));
    }
    // Without a marker, they read nothing since they joined.
    let read: Option<i64> = sqlx::query_scalar(
        "UPDATE read_markers r SET seq = greatest($3, m.joined_seq),
             seen_seq = greatest(r.seq, r.seen_seq)
         FROM members m
         WHERE r.user_id = $1 AND r.channel_id = $2 AND m.user_id = $1 AND m.server_id = $4
             AND r.seq > greatest($3, m.joined_seq)
         RETURNING r.seq",
    )
    .bind(caller.user_id)
    .bind(message.channel_id)
    .bind(before)
    .bind(access.server_id)
    .fetch_optional(&mut *tx)
    .await?;
    if let Some(seq) = read {
        let change = Personal::ChannelRead { channel_id: message.channel_id, seq };
        events::tell_person(&mut tx, caller.user_id, change).await?;
        tx.commit().await?;
    }
    Ok(StatusCode::NO_CONTENT)
}

/// Finds messages in the channels the person can see, newest first, by their text or by the
/// words in one of their pictures.
pub async fn search(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Json(body): Json<Search>,
) -> Result<Json<Found>> {
    app.limits.search(caller.user_id)?;
    let query = text::name("The search", &body.query, 200)?;
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    let mut channels = access.visible_channels(&mut db).await?;
    channels.retain(|id| body.channel_id.is_none_or(|only| only == *id));
    let limit = page_size(body.limit);
    // Two searches put together, so that each can use its own index and stops at the limit.
    let mut messages: Vec<Message> = sqlx::query_as(select_messages!(
        "WHERE m.id = ANY(ARRAY(
             (SELECT id FROM messages
              WHERE search @@ websearch_to_tsquery('simple', $1) AND channel_id = ANY($2)
                  -- The body of an answer of the AI is always the same.
                  AND kind = 'message'
                  AND ($3::uuid IS NULL OR author_id = $3) AND seq < $4 AND deleted_at IS NULL
              ORDER BY seq DESC LIMIT $5)
             UNION ALL
             (SELECT id FROM messages
              WHERE id IN (
                      SELECT f.message_id FROM picture_words w JOIN files f ON f.id = w.file_id
                      WHERE w.search @@ websearch_to_tsquery('simple', $1)
                          AND f.clearing_id IS NULL)
                  AND channel_id = ANY($2)
                  AND ($3::uuid IS NULL OR author_id = $3) AND seq < $4 AND deleted_at IS NULL
              ORDER BY seq DESC LIMIT $5)))
         ORDER BY m.seq DESC LIMIT $5"
    ))
    .bind(&query)
    .bind(&channels)
    .bind(body.author_id)
    .bind(body.before.unwrap_or(i64::MAX))
    .bind(limit + 1)
    .fetch_all(&mut *db)
    .await?;
    let has_more = messages.len() as i64 > limit;
    messages.truncate(limit as usize);
    fill(&mut db, &mut messages, Some(caller.user_id)).await?;
    // Without those in closed talks, whose pictures nobody gets to see here.
    let open = messages.iter().filter(|message| !message.is_closed());
    let ids: Vec<Uuid> = open.map(|message| message.id).collect();
    let found_in_pictures = picture_words::matching(&mut db, &ids, &query).await?;
    Ok(Json(Found { page: Messages { messages, has_more }, found_in_pictures }))
}

/// Records who a message mentions, and returns those it did not mention before. Ids of
/// people outside the server are ignored.
pub async fn set_mentions(
    db: &mut PgConnection,
    server_id: Uuid,
    message_id: Uuid,
    body: &str,
) -> Result<Vec<Uuid>> {
    let users = mentioned(body);
    sqlx::query("DELETE FROM mentions WHERE message_id = $1 AND user_id <> ALL($2)")
        .bind(message_id)
        .bind(&users)
        .execute(&mut *db)
        .await?;
    if users.is_empty() {
        return Ok(users);
    }
    let new = sqlx::query_scalar(
        "INSERT INTO mentions (message_id, user_id, channel_id, seq)
         SELECT m.id, p.user_id, m.channel_id, m.seq FROM messages m, members p
         WHERE m.id = $1 AND p.server_id = $2 AND p.user_id = ANY($3)
             AND p.user_id <> m.author_id
         ON CONFLICT DO NOTHING RETURNING user_id",
    )
    .bind(message_id)
    .bind(server_id)
    .bind(&users)
    .fetch_all(db)
    .await?;
    Ok(new)
}

/// Finds mentions, which are written `<@user id>`.
fn mentioned(body: &str) -> Vec<Uuid> {
    let users: BTreeSet<Uuid> =
        body.split("<@").skip(1).filter_map(|rest| rest.split_once('>')?.0.parse().ok()).collect();
    users.into_iter().collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn finds_each_mention_once() {
        let (a, b) = (Uuid::from_u128(1), Uuid::from_u128(2));
        assert_eq!(mentioned(&format!("<@{b}> hi <@{a}>, <@{a}>")), [a, b]);
        assert!(mentioned("<@nobody> <@ a@b.example <@").is_empty());
    }
}
