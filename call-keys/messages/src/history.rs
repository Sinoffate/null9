//! The stored messages: how they come in, and how the app shows and finds them.
//!
//! The file keeps each message as it came. What a correction or a reaction does is worked out
//! when it is shown, so the order in which they come makes no difference. Only a deletion
//! takes something away.

use null9_call_keys::{Identity, Person, direct::Kind};
use rusqlite::{OptionalExtension as _, Row, params};
use uuid::Uuid;

use crate::{
    content::{self, Content, File, Opened, Text},
    conversation::{Conversation, State},
    error::{Error, Result},
    line::Entry,
    news::{News, NewsKind},
    store::Change,
};

/// A message as it is now, after corrections. Everything in it was written by someone else,
/// or by a changed app. Not `Debug`, so that no log can hold it.
#[derive(Clone)]
pub struct Message {
    pub number: u64,
    /// By the server's clock.
    pub sent_at: i64,
    /// `None` only in the rare case that someone else used its id first.
    pub id: Option<Uuid>,
    /// From the group, and not from the server.
    pub from: Person,
    pub text: Text,
    pub is_edited: bool,
    /// The time by the sender's clock, as they wrote it.
    pub said_at: Option<String>,
    pub reactions: Vec<Reaction>,
}

/// One kind of reaction, with everyone who chose it, in the order in which they did.
#[derive(Clone, PartialEq, Eq)]
pub struct Reaction {
    pub emoji: String,
    pub users: Vec<Uuid>,
}

#[derive(Clone)]
#[allow(clippy::large_enum_variant)] // Most of them are messages.
pub enum Shown {
    Message(Message),
    News(News),
}

impl Shown {
    pub fn number(&self) -> u64 {
        match self {
            Self::Message(message) => message.number,
            Self::News(news) => news.number,
        }
    }
}

/// A file of a message that is here, or that waits to be sent.
#[derive(Clone)]
pub struct KnownFile {
    pub conversation: Uuid,
    /// Whose message it is in. `None` while that message waits on this device.
    pub from: Option<Identity>,
    /// By the server's clock, or 0 while the message waits.
    pub sent_at: i64,
    pub file: File,
}

/// Some entries of a conversation, oldest first.
#[derive(Clone)]
pub struct Page {
    pub entries: Vec<Shown>,
    pub has_older: bool,
}

/// A message that a search found.
#[derive(Clone)]
pub struct Found {
    pub conversation: Uuid,
    pub message: Message,
    /// The pictures of it in which the words are.
    pub in_pictures: Vec<Uuid>,
}

/// A conversation in the list.
#[derive(Clone)]
pub struct Summary {
    pub id: Uuid,
    pub kind: Kind,
    pub state: State,
    /// The last entry that is in the file.
    pub number: u64,
    /// The name of a group, or empty. Written by someone else.
    pub name: String,
    /// When something was written here last.
    pub last_at: Option<i64>,
    pub unread: u64,
    pub read: u64,
}

/// How a message goes into the file.
pub(crate) struct Kept<'a> {
    id: Option<Uuid>,
    kind: &'static str,
    about: Option<Uuid>,
    content: Option<&'a [u8]>,
    /// The session that a copy of the history is for.
    is_for: Option<Uuid>,
}

impl<'a> Kept<'a> {
    pub const ERASED: Self =
        Self { id: None, kind: "erased", about: None, content: None, is_for: None };
    /// Its id is there already, so only its number is kept.
    pub const TWICE: Self =
        Self { id: None, kind: "other", about: None, content: None, is_for: None };

    pub fn new(text: &'a [u8], opened: &Opened) -> Self {
        let (kind, about) = match &opened.content {
            Some(content) => content.place(),
            None if opened.count.is_none() => ("broken", None),
            None if opened.quiet => ("other", None),
            None => ("newer", None),
        };
        let is_for = match &opened.content {
            Some(Content::History { session_id, .. }) => Some(*session_id),
            _ => None,
        };
        Self { id: opened.id, kind, about, content: Some(text), is_for }
    }

    /// Whether it belongs into a copy for another device: what people see, and what changes
    /// that. Not what is about devices.
    pub fn goes_along(&self) -> bool {
        !matches!(self.kind, "other" | "history" | "backup")
    }
}

/// What stands in a conversation, next to the news. A text without content was deleted.
const SHOWS: &str =
    "(kind IN ('newer', 'broken', 'erased') OR (kind = 'text' AND content IS NOT NULL)
    OR (kind = 'name' AND doubtful = 0))";
/// The columns that [`Change::shown`] reads.
const COLUMNS: &str = "conversation, number, sent_at, user, session, key, id, kind, content";

/// How many rows of the table `picture_word` a message has.
const PLACES: i64 = 16;
const _: () = assert!(content::MAX_FILES <= PLACES as usize);

struct Stored {
    conversation: Uuid,
    number: u64,
    sent_at: i64,
    from: Option<Person>,
    id: Option<Uuid>,
    kind: String,
    content: Option<Vec<u8>>,
}

fn stored(row: &Row) -> rusqlite::Result<Stored> {
    let (user, session, key): (Option<Uuid>, Option<Uuid>, Option<Vec<u8>>) =
        (row.get(3)?, row.get(4)?, row.get(5)?);
    let from = match (user, session, key) {
        (Some(user), Some(session), Some(device_key)) => {
            Some(Person { identity: Identity { user, session }, device_key })
        }
        _ => None,
    };
    Ok(Stored {
        conversation: row.get(0)?,
        number: row.get(1)?,
        sent_at: row.get(2)?,
        from,
        id: row.get(6)?,
        kind: row.get(7)?,
        content: row.get(8)?,
    })
}

impl Change<'_> {
    /// Puts an entry into the history, and does what it says to those that are there.
    pub fn keep(
        &self,
        conversation: &Conversation,
        entry: &Entry,
        from: Option<&Person>,
        kept: &Kept,
    ) -> Result<()> {
        // What is there already came with a copy. The line counts for more.
        let there: Option<i64> = self
            .db
            .prepare_cached("SELECT seq FROM message WHERE conversation = ?1 AND number = ?2")?
            .query_row(params![conversation.id, entry.number], |row| row.get(0))
            .optional()?;
        if let Some(seq) = there {
            self.set_words(seq, None)?;
        }
        self.db
            .prepare_cached("DELETE FROM message WHERE conversation = ?1 AND number = ?2")?
            .execute(params![conversation.id, entry.number])?;
        let changes_others = kept.about.is_some() || kept.kind == "name";
        let doubtful = match from {
            Some(from) if changes_others => self.standing(conversation.id, from)?.holds_back(),
            _ => false,
        };
        self.put(conversation, entry.number, entry.sent_at, from, kept, doubtful)
    }

    /// Puts it where nothing is yet.
    pub fn put(
        &self,
        conversation: &Conversation,
        number: u64,
        sent_at: i64,
        from: Option<&Person>,
        kept: &Kept,
        doubtful: bool,
    ) -> Result<()> {
        let kind = match (kept.kind, conversation.kind) {
            // Only a group has a name, and copies and the key of the backup come only from the
            // person's own devices.
            ("name", Kind::Own(_) | Kind::Pair(..)) => "other",
            ("history" | "backup", Kind::Pair(..) | Kind::Group) => "other",
            (kind, _) => kind,
        };
        // The key of a copy is only of use to the device that it is for.
        let is_for_another = kept.is_for.is_some_and(|one| one != self.me.identity.session);
        let content = kept.content.filter(|_| !is_for_another);
        self.db
            .prepare_cached(
                "INSERT INTO message (conversation, number, sent_at, user, session, key, id,
                    kind, about, doubtful, content)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)",
            )?
            .execute(params![
                conversation.id,
                number,
                sent_at,
                from.map(|from| from.identity.user),
                from.map(|from| from.identity.session),
                from.map(|from| &from.device_key),
                kept.id,
                kind,
                kept.about,
                doubtful,
                content,
            ])?;
        match (kind, kept.id, kept.about) {
            ("text", None, _) => {
                let seq = self.db.last_insert_rowid();
                self.set_words(seq, content.map(content::open).as_ref())
            }
            ("text", Some(id), _) | ("edit" | "delete", _, Some(id)) => {
                self.refresh(conversation.id, id)
            }
            _ => Ok(()),
        }
    }

    /// Brings one text up to date with the corrections and deletions of its author. Those can
    /// come before it.
    fn refresh(&self, conversation: Uuid, id: Uuid) -> Result<()> {
        let found: Option<(i64, Uuid, Option<Vec<u8>>)> = self
            .db
            .prepare_cached(
                "SELECT seq, user, content FROM message
                 WHERE conversation = ?1 AND id = ?2 AND kind = 'text'",
            )?
            .query_row([conversation, id], |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)))
            .optional()?;
        let Some((seq, author, content)) = found else { return Ok(()) };
        let is_deleted = content.is_none()
            || self
                .db
                .prepare_cached(
                    "SELECT 1 FROM message WHERE conversation = ?1 AND about = ?2 AND user = ?3
                     AND kind = 'delete' AND doubtful = 0",
                )?
                .exists([conversation, id, author])?;
        if is_deleted {
            self.db.execute("UPDATE message SET content = NULL WHERE seq = ?1", [seq])?;
            self.db.execute(
                "UPDATE message SET content = NULL
                 WHERE conversation = ?1 AND about = ?2 AND user = ?3 AND kind = 'edit'",
                [conversation, id, author],
            )?;
            return self.set_words(seq, None);
        }
        let mut opened = content.as_deref().map(content::open);
        if let Some(Opened { content: Some(Content::Text(text)), .. }) = &mut opened
            && let Some(body) = self.correction(conversation, id, author)?
        {
            text.body = Some(body);
        }
        self.set_words(seq, opened.as_ref())
    }

    fn set_words(&self, seq: i64, opened: Option<&Opened>) -> Result<()> {
        self.db.prepare_cached("DELETE FROM word WHERE rowid = ?1")?.execute([seq])?;
        self.db
            .prepare_cached("DELETE FROM picture_word WHERE rowid BETWEEN ?1 AND ?2")?
            .execute([seq * PLACES, seq * PLACES + PLACES - 1])?;
        let Some(Opened { content: Some(Content::Text(text)), .. }) = opened else {
            return Ok(());
        };
        if let Some(body) = &text.body {
            self.db
                .prepare_cached("INSERT INTO word (rowid, body) VALUES (?1, ?2)")?
                .execute(params![seq, body])?;
        }
        self.set_picture_words(seq, text)
    }

    fn set_picture_words(&self, seq: i64, text: &Text) -> Result<()> {
        for (place, file) in (0..PLACES).zip(&text.files) {
            if let Some(words) = &file.words {
                self.db
                    .prepare_cached("INSERT INTO picture_word (rowid, words) VALUES (?1, ?2)")?
                    .execute(params![seq * PLACES + place, words])?;
            }
        }
        Ok(())
    }

    /// Lets search find the words in pictures that an earlier version of the app kept without
    /// knowing them.
    pub fn find_picture_words(&self) -> Result<()> {
        let mut found = self.db.prepare(
            "SELECT seq, content FROM message
             WHERE kind = 'text' AND instr(content, CAST('\"words\"' AS BLOB)) > 0",
        )?;
        let mut rows = found.query([])?;
        while let Some(row) = rows.next()? {
            let content: Vec<u8> = row.get(1)?;
            if let Some(Content::Text(text)) = content::open(&content).content {
                self.set_picture_words(row.get(0)?, &text)?;
            }
        }
        Ok(())
    }

    /// The last correction of a message by its author.
    fn correction(&self, conversation: Uuid, id: Uuid, author: Uuid) -> Result<Option<String>> {
        let content: Option<Vec<u8>> = self
            .db
            .prepare_cached(
                "SELECT content FROM message
                 WHERE conversation = ?1 AND about = ?2 AND user = ?3 AND kind = 'edit'
                    AND doubtful = 0 AND content IS NOT NULL
                 ORDER BY number DESC LIMIT 1",
            )?
            .query_row([conversation, id, author], |row| row.get(0))
            .optional()?;
        Ok(match content.map(|content| content::open(&content).content) {
            Some(Some(Content::Edit { body, .. })) => Some(body),
            _ => None,
        })
    }

    /// Lets count what came from devices that somebody vouched for since.
    pub fn believe(&self) -> Result<()> {
        let mut found = self.db.prepare_cached(
            "SELECT DISTINCT conversation, user, session, key FROM message WHERE doubtful = 1",
        )?;
        let devices = found
            .query_map([], |row| {
                let identity = Identity { user: row.get(1)?, session: row.get(2)? };
                Ok((row.get::<_, Uuid>(0)?, Person { identity, device_key: row.get(3)? }))
            })?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        for (conversation, person) in devices {
            if self.standing(conversation, &person)?.holds_back() {
                continue;
            }
            let mut counts = self.db.prepare_cached(
                "UPDATE message SET doubtful = 0
                 WHERE conversation = ?1 AND user = ?2 AND key = ?3 AND doubtful = 1
                 RETURNING about",
            )?;
            let abouts = counts
                .query_map(params![conversation, person.identity.user, person.device_key], |row| {
                    row.get::<_, Option<Uuid>>(0)
                })?
                .collect::<rusqlite::Result<Vec<_>>>()?;
            for id in abouts.into_iter().flatten() {
                self.refresh(conversation, id)?;
            }
        }
        Ok(())
    }

    fn reactions(&self, conversation: Uuid, id: Uuid) -> Result<Vec<Reaction>> {
        let mut found = self.db.prepare_cached(
            "SELECT user, content FROM message
             WHERE conversation = ?1 AND about = ?2 AND kind = 'react' AND doubtful = 0
             ORDER BY number",
        )?;
        let rows = found.query_map([conversation, id], |row| {
            Ok((row.get::<_, Uuid>(0)?, row.get::<_, Vec<u8>>(1)?))
        })?;
        let mut all: Vec<Reaction> = Vec::new();
        for row in rows {
            let (user, content) = row?;
            let Some(Content::React { emoji, on, .. }) = content::open(&content).content else {
                continue;
            };
            let place = all.iter().position(|one| one.emoji == emoji);
            match (place, on) {
                (Some(place), true) if !all[place].users.contains(&user) => {
                    all[place].users.push(user);
                }
                (Some(place), false) => all[place].users.retain(|one| *one != user),
                (None, true) => all.push(Reaction { emoji, users: vec![user] }),
                _ => {}
            }
        }
        all.retain(|one| !one.users.is_empty());
        Ok(all)
    }

    fn shown(&self, row: Stored) -> Result<Shown> {
        let Stored { conversation, number, sent_at, from, id, kind, content } = row;
        let opened = content.as_deref().map(content::open);
        let by = from.as_ref().map(|from| from.identity.user);
        let news = |kind, name| {
            Shown::News(News { number, sent_at, kind, by, about: vec![], name, until: None })
        };
        Ok(match (kind.as_str(), opened) {
            ("text", Some(Opened { content: Some(Content::Text(mut text)), said_at, .. })) => {
                let from = from.ok_or(Error::Storage)?;
                let (mut is_edited, mut reactions) = (false, vec![]);
                if let Some(id) = id {
                    if let Some(body) = self.correction(conversation, id, from.identity.user)? {
                        text.body = Some(body);
                        is_edited = true;
                    }
                    reactions = self.reactions(conversation, id)?;
                }
                Shown::Message(Message {
                    number,
                    sent_at,
                    id,
                    from,
                    text,
                    is_edited,
                    said_at,
                    reactions,
                })
            }
            ("name", Some(Opened { content: Some(Content::Name { name }), .. })) => {
                news(NewsKind::Renamed, name)
            }
            ("newer", _) => news(NewsKind::NewerApp, String::new()),
            ("erased", _) => news(NewsKind::Erased, String::new()),
            _ => news(NewsKind::Unreadable, String::new()),
        })
    }

    pub fn entries(&self, id: Uuid, before: Option<u64>, most: u32) -> Result<Page> {
        self.conversation(id)?;
        // Nothing in the file has a higher number.
        let before = before.unwrap_or(i64::MAX.unsigned_abs());
        let since: u64 =
            self.db.query_row("SELECT emptied FROM conversation WHERE id = ?1", [id], |row| {
                row.get(0)
            })?;
        let places = format!(
            "SELECT number FROM message
             WHERE conversation = ?1 AND number > ?2 AND number < ?3 AND {SHOWS}
             UNION SELECT number FROM news
             WHERE conversation = ?1 AND number > ?2 AND number < ?3
             ORDER BY number DESC LIMIT ?4"
        );
        let numbers: Vec<u64> = self
            .db
            .prepare_cached(&places)?
            .query_map(params![id, since, before, i64::from(most) + 1], |row| row.get(0))?
            .collect::<rusqlite::Result<_>>()?;
        let shown = &numbers[..numbers.len().min(most as usize)];
        let has_older = shown.len() < numbers.len();
        let Some(&first) = shown.last() else { return Ok(Page { entries: vec![], has_older }) };

        let mut entries = self.news(id, first, before)?;
        let messages = format!(
            "SELECT {COLUMNS} FROM message
             WHERE conversation = ?1 AND number >= ?2 AND number < ?3 AND {SHOWS}"
        );
        let mut found = self.db.prepare_cached(&messages)?;
        for row in found.query_map(params![id, first, before], stored)? {
            entries.push(self.shown(row?)?);
        }
        // Keeps news in front of a message with the same number.
        entries.sort_by_key(Shown::number);
        Ok(Page { entries, has_older })
    }

    pub fn with_files(&self, id: Uuid, before: Option<u64>, most: u32) -> Result<Vec<Message>> {
        self.conversation(id)?;
        let before = before.unwrap_or(i64::MAX.unsigned_abs());
        // Only leaves out what surely has none, because someone can write about "files" too.
        let question = format!(
            "SELECT {COLUMNS} FROM message
             WHERE conversation = ?1 AND kind = 'text' AND number < ?2 AND content IS NOT NULL
                AND instr(CAST(content AS TEXT), '\"files\"') > 0
                AND number > (SELECT emptied FROM conversation WHERE id = ?1)
             ORDER BY number DESC"
        );
        let mut found = self.db.prepare_cached(&question)?;
        let mut rows = found.query_map(params![id, before], stored)?;
        let mut all = Vec::new();
        while all.len() < most as usize {
            let Some(row) = rows.next() else { break };
            if let Shown::Message(message) = self.shown(row?)?
                && !message.text.files.is_empty()
                && !message.text.voice
            {
                all.push(message);
            }
        }
        Ok(all)
    }

    fn news(&self, id: Uuid, first: u64, before: u64) -> Result<Vec<Shown>> {
        let mut found = self.db.prepare_cached(
            "SELECT number, at, kind, by_user, about, until FROM news
             WHERE conversation = ?1 AND number >= ?2 AND number < ?3 ORDER BY number, seq",
        )?;
        let rows = found.query_map(params![id, first, before], |row| {
            let (kind, about): (String, String) = (row.get(2)?, row.get(4)?);
            let news = News {
                number: row.get(0)?,
                sent_at: row.get(1)?,
                kind: NewsKind::Missing,
                by: row.get(3)?,
                about: vec![],
                name: String::new(),
                until: row.get(5)?,
            };
            Ok((news, kind, about))
        })?;
        rows.map(|row| {
            let (news, kind, about) = row?;
            let kind = NewsKind::read(&kind).ok_or(Error::Storage)?;
            Ok(Shown::News(News { kind, about: serde_json::from_str(&about)?, ..news }))
        })
        .collect()
    }

    pub fn message(&self, conversation: Uuid, id: Uuid) -> Result<Option<Message>> {
        let question = format!(
            "SELECT {COLUMNS} FROM message
             WHERE conversation = ?1 AND id = ?2 AND kind = 'text' AND content IS NOT NULL"
        );
        let found =
            self.db.prepare_cached(&question)?.query_row([conversation, id], stored).optional()?;
        Ok(match found.map(|row| self.shown(row)).transpose()? {
            Some(Shown::Message(message)) => Some(message),
            _ => None,
        })
    }

    /// The files of all messages that were not deleted, the oldest first, and then of those
    /// that wait.
    pub fn files(&self) -> Result<Vec<KnownFile>> {
        // Only what may have files is opened. The rest is told apart below.
        let mut found = self.db.prepare_cached(
            "SELECT conversation, user, session, sent_at, content FROM message
             WHERE kind = 'text' AND instr(content, CAST('\"files\"' AS BLOB)) > 0
             ORDER BY sent_at, seq",
        )?;
        let rows = found.query_map([], |row| {
            let from = Identity { user: row.get(1)?, session: row.get(2)? };
            Ok((row.get(0)?, from, row.get(3)?, row.get::<_, Vec<u8>>(4)?))
        })?;
        let mut all = Vec::new();
        for row in rows {
            let (conversation, from, sent_at, content) = row?;
            let Some(Content::Text(text)) = content::open(&content).content else { continue };
            all.extend(text.files.into_iter().map(|file| KnownFile {
                conversation,
                from: Some(from),
                sent_at,
                file,
            }));
        }
        let mut waiting = self
            .db
            .prepare_cached("SELECT conversation, plan FROM outbox WHERE what = 'message'")?;
        let rows = waiting.query_map([], |row| Ok((row.get(0)?, row.get::<_, String>(1)?)))?;
        for row in rows {
            let (conversation, plan) = row?;
            let Ok(Content::Text(text)) = serde_json::from_str(&plan) else { continue };
            all.extend(text.files.into_iter().map(|file| KnownFile {
                conversation,
                from: None,
                sent_at: 0,
                file,
            }));
        }
        Ok(all)
    }

    pub fn search(&self, words: &str, most: u32) -> Result<Vec<Found>> {
        let words = question(words);
        if words.is_empty() {
            return Ok(vec![]);
        }
        let question = format!(
            "SELECT {COLUMNS}, seq FROM message WHERE seq IN
                (SELECT rowid FROM word WHERE word MATCH ?1 UNION
                 SELECT rowid / {PLACES} FROM picture_word WHERE picture_word MATCH ?1)
             ORDER BY sent_at DESC, seq DESC LIMIT ?2"
        );
        let mut places = self.db.prepare_cached(
            "SELECT rowid - ?2 FROM picture_word
             WHERE picture_word MATCH ?1 AND rowid BETWEEN ?2 AND ?3 ORDER BY rowid",
        )?;
        let mut found = self.db.prepare_cached(&question)?;
        let rows = found.query_map(params![words, most], |row| Ok((stored(row)?, row.get(9)?)))?;
        let mut all = Vec::new();
        for row in rows {
            let (row, seq): (_, i64) = row?;
            let conversation = row.conversation;
            if let Shown::Message(message) = self.shown(row)? {
                let first = seq * PLACES;
                let in_pictures = places
                    .query_map(params![words, first, first + PLACES - 1], |row| row.get(0))?
                    .collect::<rusqlite::Result<Vec<usize>>>()?
                    .into_iter()
                    .filter_map(|place| Some(message.text.files.get(place)?.id))
                    .collect();
                all.push(Found { conversation, message, in_pictures });
            }
        }
        Ok(all)
    }

    pub fn summary(&self, id: Uuid) -> Result<Summary> {
        let Conversation { kind, state, number, .. } = self.conversation(id)?;
        let (read, since): (u64, u64) = self.db.query_row(
            "SELECT read, emptied FROM conversation WHERE id = ?1",
            [id],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )?;
        let last_at = self
            .db
            .prepare_cached(
                "SELECT sent_at FROM message
                 WHERE conversation = ?1 AND number > ?2
                    AND (kind = 'newer' OR (kind = 'text' AND content IS NOT NULL))
                 ORDER BY number DESC LIMIT 1",
            )?
            .query_row(params![id, since], |row| row.get(0))
            .optional()?;
        let unread = self
            .db
            .prepare_cached(
                "SELECT count(*) FROM message
                 WHERE conversation = ?1 AND number > ?2 AND user <> ?3
                    AND (kind = 'newer' OR (kind = 'text' AND content IS NOT NULL))",
            )?
            .query_row(params![id, read.max(since), self.me.identity.user], |row| row.get(0))?;
        let name: Option<Vec<u8>> = self
            .db
            .prepare_cached(
                "SELECT content FROM message
                 WHERE conversation = ?1 AND kind = 'name' AND doubtful = 0
                 ORDER BY number DESC LIMIT 1",
            )?
            .query_row([id], |row| row.get(0))
            .optional()?;
        let name = match name.map(|name| content::open(&name).content) {
            Some(Some(Content::Name { name })) => name,
            _ => String::new(),
        };
        Ok(Summary { id, kind, state, number, name, last_at, unread, read })
    }

    pub fn summaries(&self) -> Result<Vec<Summary>> {
        let mut found = self.db.prepare_cached("SELECT id FROM conversation")?;
        let ids = found.query_map([], |row| row.get(0))?.collect::<rusqlite::Result<Vec<_>>>()?;
        ids.into_iter().map(|id| self.summary(id)).collect()
    }

    pub fn set_read(&self, id: Uuid, number: u64) -> Result<()> {
        self.db.execute(
            "UPDATE conversation SET read = max(read, ?2) WHERE id = ?1",
            params![id, number],
        )?;
        Ok(())
    }

    /// Deletes what was written so far. The name of the group stays, and so do the numbers
    /// of erased messages, which tell a missing one from an erased one.
    pub fn empty(&self, id: Uuid) -> Result<()> {
        self.delete_words(id)?;
        self.db.execute(
            "DELETE FROM message WHERE conversation = ?1 AND kind <> 'erased' AND seq NOT IN
                (SELECT seq FROM message WHERE conversation = ?1 AND kind = 'name'
                    AND doubtful = 0 ORDER BY number DESC LIMIT 1)",
            [id],
        )?;
        self.db.execute("DELETE FROM news WHERE conversation = ?1", [id])?;
        self.db.execute(
            "UPDATE conversation SET emptied = max(number, copied_to) WHERE id = ?1",
            [id],
        )?;
        Ok(())
    }

    pub fn forget(&self, id: Uuid) -> Result<()> {
        let Some(conversation) = self.find(id)? else { return Ok(()) };
        self.delete_group(conversation.group_id)?;
        self.delete_words(id)?;
        self.db.execute("DELETE FROM conversation WHERE id = ?1", [id])?;
        Ok(())
    }

    fn delete_words(&self, id: Uuid) -> Result<()> {
        self.db.execute(
            "DELETE FROM word WHERE rowid IN (SELECT seq FROM message WHERE conversation = ?1)",
            [id],
        )?;
        self.db.execute(
            "DELETE FROM picture_word WHERE rowid IN
                (SELECT picture_word.rowid FROM message JOIN picture_word
                    ON picture_word.rowid BETWEEN seq * ?2 AND seq * ?2 + ?2 - 1
                 WHERE conversation = ?1)",
            params![id, PLACES],
        )?;
        Ok(())
    }

    pub fn note(&self, name: &str) -> Result<Option<String>> {
        Ok(self
            .db
            .query_row("SELECT text FROM note WHERE name = ?1", [name], |row| row.get(0))
            .optional()?)
    }

    pub fn set_note(&self, name: &str, text: Option<&str>) -> Result<()> {
        match text {
            Some(text) => self.db.execute(
                "INSERT INTO note (name, text) VALUES (?1, ?2)
                 ON CONFLICT DO UPDATE SET text = excluded.text",
                [name, text],
            )?,
            None => self.db.execute("DELETE FROM note WHERE name = ?1", [name])?,
        };
        Ok(())
    }
}

/// What the person typed as a question for FTS5: every word, and what stands in quotation
/// marks together. Nothing in it has a meaning of its own there.
fn question(words: &str) -> String {
    let mut parts = Vec::new();
    for (place, part) in words.split('"').enumerate() {
        if place % 2 == 1 {
            parts.push(part);
        } else {
            parts.extend(part.split_whitespace());
        }
    }
    let has_word = |part: &&str| part.chars().any(char::is_alphanumeric);
    let quoted = |part: &str| format!("\"{}\"", part.replace('\0', " "));
    parts.into_iter().filter(has_word).map(quoted).collect::<Vec<_>>().join(" ")
}
