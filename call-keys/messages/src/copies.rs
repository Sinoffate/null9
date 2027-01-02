//! Copies of the history for another device of the same person. The file is described in
//! `docs/direct-message-interface.md`, under "The history file".
//!
//! It holds only what people wrote, and who came and went. Nothing in it says whose a device is, or whom the person
//! trusts.

use std::{
    collections::{BTreeSet, HashMap},
    fs,
    io::{Read, Write as _},
    path::Path,
};

use null9_call_keys::{Identity, Person, direct::Kind};
use rusqlite::{OptionalExtension as _, params};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use uuid::Uuid;
use zeroize::Zeroizing;

use crate::{
    content::{self, Content, CopiedFile, DeviceKey, File},
    conversation::{Conversation, State},
    error::{Error, Result},
    history::Kept,
    news::{Hole, NewsLine},
    sealed_file::{Opener, Sealer},
    store::{Change, kind_text},
};

type Rule = null9_call_keys::Error;

const VERSION: u64 = 1;
/// How much is read or sealed at once.
const CHUNK: usize = 65_536;
/// Longer than any line can be, even if every byte of a message has to be written as six.
const MAX_LINE: usize = 512 * 1024;

/// A copy that was packed, for the message that tells the other device about it.
pub struct Packed {
    /// Goes into that message, and nowhere else.
    pub key: Zeroizing<Vec<u8>>,
    /// Of the readable file.
    pub size: u64,
    pub messages: u64,
}

/// A copy that waits for this device.
pub struct Copy {
    /// Its entry in the own conversation.
    pub number: u64,
    pub sent_at: i64,
    pub from: Identity,
    pub file: File,
}

/// Files of older messages that wait for this device.
pub struct CopiedFiles {
    /// Their entry in the own conversation.
    pub number: u64,
    pub from: Identity,
    pub files: Vec<CopiedFile>,
}

#[derive(Serialize, Deserialize)]
pub(crate) struct Head {
    v: u64,
}

impl Head {
    pub fn new() -> Self {
        Self { v: VERSION }
    }

    pub fn check(&self) -> Result<()> {
        match self.v {
            VERSION => Ok(()),
            version if version > VERSION => Err(Error::NewerApp),
            _ => Err(Error::Damaged),
        }
    }
}

/// Stands before the messages of a conversation.
#[derive(Serialize, Deserialize)]
pub(crate) struct About {
    pub conversation_id: Uuid,
    kind: String,
    /// Both people of a pair. Empty for a group.
    people: Vec<Uuid>,
    /// The last entry that the other device knows of.
    pub number: u64,
    pub seen_at: Option<i64>,
    read: u64,
    /// What the other device doesn't have itself.
    pub missing: Vec<Hole>,
}

#[derive(Serialize, Deserialize)]
pub(crate) struct Author {
    pub user_id: Uuid,
    session_id: Uuid,
}

#[derive(Serialize, Deserialize)]
pub(crate) struct Line {
    pub conversation_id: Uuid,
    pub number: u64,
    pub sent_at: i64,
    pub from: Author,
    device_key: DeviceKey,
    /// Nobody vouched for that device, as far as the other one knows.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    doubtful: bool,
    /// What was in the MLS message, letter for letter.
    pub message: String,
}

/// Seals line after line into a file.
pub(crate) struct Writer {
    file: fs::File,
    sealer: Sealer,
    waiting: Zeroizing<Vec<u8>>,
    size: u64,
}

impl Writer {
    pub fn new(path: &Path, sealer: Sealer) -> Result<Self> {
        let file = fs::File::create(path).map_err(|_| Error::Storage)?;
        Ok(Self { file, sealer, waiting: Zeroizing::default(), size: 0 })
    }

    pub fn line(&mut self, line: &impl Serialize) -> Result<()> {
        serde_json::to_writer(&mut *self.waiting, line)?;
        self.raw(b"\n")
    }

    /// Whole lines, or the end of one.
    pub fn raw(&mut self, bytes: &[u8]) -> Result<()> {
        self.waiting.extend_from_slice(bytes);
        if self.waiting.len() >= CHUNK { self.seal() } else { Ok(()) }
    }

    /// Of the readable file, so far.
    pub fn size(&self) -> u64 {
        self.size + self.waiting.len() as u64
    }

    fn seal(&mut self) -> Result<()> {
        self.size += self.waiting.len() as u64;
        let sealed = self.sealer.push(&self.waiting)?;
        self.waiting.clear();
        self.file.write_all(&sealed).map_err(|_| Error::Storage)
    }

    pub fn finish(mut self) -> Result<u64> {
        self.seal()?;
        let end = self.sealer.finish()?;
        self.file.write_all(&end).map_err(|_| Error::Storage)?;
        self.file.sync_all().map_err(|_| Error::Storage)?;
        Ok(self.size)
    }
}

/// Opens a sealed file, and hands over line after line. Only after the last one is it sure
/// that nothing is missing, so whatever `take` did has to be undone after an error.
pub(crate) fn read_lines(
    mut file: impl Read,
    mut opener: Opener,
    mut take: impl FnMut(&[u8]) -> Result<()>,
) -> Result<()> {
    let mut chunk = vec![0; CHUNK];
    let mut rest = Zeroizing::new(Vec::new());
    loop {
        let size = file.read(&mut chunk).map_err(|_| Error::Storage)?;
        if size == 0 {
            break;
        }
        rest.extend(opener.push(&chunk[..size])?);
        let end = rest.iter().rposition(|byte| *byte == b'\n').map_or(0, |last| last + 1);
        for line in rest[..end].split_inclusive(|byte| *byte == b'\n') {
            take(line)?;
        }
        rest.drain(..end);
        if rest.len() > MAX_LINE {
            return Err(Error::Damaged);
        }
    }
    rest.extend(opener.finish()?);
    rest.split_inclusive(|byte| *byte == b'\n').try_for_each(take)
}

/// A conversation while a copy of it is taken in.
pub(crate) struct Place {
    conversation: Conversation,
    /// The last entry that the copy may have.
    last: u64,
    /// What the person emptied here stays empty.
    emptied: u64,
    /// What this device said it didn't have. It knows the rest itself.
    holes: Vec<Hole>,
    /// Who was in the group though they had left, as far as this device knew.
    here_but_left: BTreeSet<Uuid>,
}

pub(crate) fn read_line<T: for<'de> Deserialize<'de>>(line: Value) -> Result<T> {
    serde_json::from_value(line).map_err(|_| Error::Damaged)
}

/// SQLite counts only this far.
pub(crate) fn check_number(number: u64) -> Result<()> {
    if number > 0 && i64::try_from(number).is_ok_and(|number| number < i64::MAX) {
        Ok(())
    } else {
        Err(Error::Damaged)
    }
}

impl Change<'_> {
    /// Whether the history may go to that device, or come from it.
    pub fn check_copies(&self, own: Uuid) -> Result<()> {
        if !matches!(self.conversation(own)?.kind, Kind::Own(_)) {
            return Err(Rule::NotAllowed.into());
        }
        if self.am_approved()? { Ok(()) } else { Err(Error::NotApproved) }
    }

    fn check_target(&self, own: Uuid, other: Identity) -> Result<()> {
        self.check_copies(own)?;
        let (_, group) = self.open(own)?;
        let key = self.member(&group, other)?.device_key;
        if self.is_own(&key)? { Ok(()) } else { Err(Error::NotApproved) }
    }

    pub fn pack_history(&self, own: Uuid, other: Identity, path: &Path) -> Result<Packed> {
        self.check_target(own, other)?;
        let packed = self.pack(path);
        if packed.is_err() {
            // It is sealed, and nobody has the key.
            let _ = fs::remove_file(path);
        }
        packed
    }

    fn pack(&self, path: &Path) -> Result<Packed> {
        let sealer = Sealer::new()?;
        let key = Zeroizing::new(sealer.key().to_vec());
        let mut writer = Writer::new(path, sealer)?;
        writer.line(&Head::new())?;
        let mut found = self.db.prepare("SELECT id, read FROM conversation ORDER BY id")?;
        let all = found
            .query_map([], |row| Ok((row.get(0)?, row.get(1)?)))?
            .collect::<rusqlite::Result<Vec<(Uuid, u64)>>>()?;
        let mut messages = 0;
        for (id, read) in all {
            let Some(about) = self.about(&self.conversation(id)?, read)? else { continue };
            writer.line(&about)?;
            self.pack_messages(id, (1, i64::MAX.unsigned_abs()), |line| {
                messages += 1;
                writer.line(line)
            })?;
            self.pack_news(id, (1, i64::MAX.unsigned_abs()), |line| writer.line(line))?;
        }
        let size = writer.finish()?;
        Ok(Packed { key, size, messages })
    }

    /// What the first line of a conversation says. Nothing for the own one, which never goes
    /// along.
    pub fn about(&self, conversation: &Conversation, read: u64) -> Result<Option<About>> {
        let (kind, people) = match conversation.kind {
            Kind::Own(_) => return Ok(None),
            Kind::Pair(one, other) => ("pair", vec![one.min(other), one.max(other)]),
            Kind::Group => ("group", vec![]),
        };
        Ok(Some(About {
            conversation_id: conversation.id,
            kind: kind.to_owned(),
            people,
            number: conversation.number.max(conversation.copied_to),
            seen_at: conversation.seen_at,
            read,
            missing: self.holes(conversation.id)?,
        }))
    }

    /// Hands over the messages with these numbers, from the first to the last.
    pub fn pack_messages(
        &self,
        id: Uuid,
        (first, last): (u64, u64),
        mut take: impl FnMut(&Line) -> Result<()>,
    ) -> Result<()> {
        let mut found = self.db.prepare_cached(
            "SELECT number, sent_at, user, session, key, doubtful, content FROM message
             WHERE conversation = ?1 AND number BETWEEN ?2 AND ?3 AND content IS NOT NULL
                AND user IS NOT NULL AND kind NOT IN ('other', 'history', 'history_files',
                    'backup')
             ORDER BY number",
        )?;
        let mut rows = found.query(params![id, first, last])?;
        while let Some(row) = rows.next()? {
            // What is no text at all can't be shown anywhere either.
            let Ok(message) = String::from_utf8(row.get(6)?) else { continue };
            take(&Line {
                conversation_id: id,
                number: row.get(0)?,
                sent_at: row.get(1)?,
                from: Author { user_id: row.get(2)?, session_id: row.get(3)? },
                device_key: DeviceKey(row.get(4)?),
                doubtful: row.get(5)?,
                message,
            })?;
        }
        Ok(())
    }

    pub fn send_history(&self, own: Uuid, other: Identity, file: &File, now: i64) -> Result<()> {
        self.check_target(own, other)?;
        let content = Content::History { session_id: other.session, file: file.clone() };
        self.write(own, &content, now).map(drop)
    }

    pub fn send_copied_files(
        &self,
        own: Uuid,
        other: Identity,
        files: &[CopiedFile],
        now: i64,
    ) -> Result<()> {
        self.check_target(own, other)?;
        let content = Content::HistoryFiles { session_id: other.session, files: files.to_vec() };
        self.write(own, &content, now).map(drop)
    }

    pub fn copies(&self, own: Uuid) -> Result<Vec<Copy>> {
        let all = self.for_this_device(own, "history")?.into_iter();
        let copy = |(number, sent_at, from, content)| match content {
            Content::History { file, .. } => Some(Copy { number, sent_at, from, file }),
            _ => None,
        };
        Ok(all.filter_map(copy).collect())
    }

    pub fn copied_files(&self, own: Uuid) -> Result<Vec<CopiedFiles>> {
        let all = self.for_this_device(own, "history_files")?.into_iter();
        let copied = |(number, _, from, content)| match content {
            Content::HistoryFiles { files, .. } => Some(CopiedFiles { number, from, files }),
            _ => None,
        };
        Ok(all.filter_map(copied).collect())
    }

    /// What the person's other devices left in the own conversation for this one.
    fn for_this_device(&self, own: Uuid, kind: &str) -> Result<Vec<(u64, i64, Identity, Content)>> {
        match self.check_copies(own) {
            Err(Error::NotApproved | Error::NotInConversation) => return Ok(vec![]),
            checked => checked?,
        }
        let mut found = self.db.prepare_cached(
            "SELECT number, sent_at, user, session, key, content FROM message
             WHERE conversation = ?1 AND kind = ?2 AND content IS NOT NULL
             ORDER BY number",
        )?;
        let rows = found.query_map(params![own, kind], |row| {
            let from = Identity { user: row.get(2)?, session: row.get(3)? };
            let device_key: Vec<u8> = row.get(4)?;
            let content: Vec<u8> = row.get(5)?;
            Ok((row.get(0)?, row.get(1)?, Person { identity: from, device_key }, content))
        })?;
        let mut all = Vec::new();
        for row in rows {
            let (number, sent_at, from, content) = row?;
            let Some(content) = content::open(&content).content else { continue };
            // The person may have revoked it since.
            if content.is_for() == Some(self.me.identity.session)
                && from.identity.user == self.me.identity.user
                && self.is_own(&from.device_key)?
            {
                all.push((number, sent_at, from.identity, content));
            }
        }
        Ok(all)
    }

    pub fn drop_copy(&self, own: Uuid, number: u64) -> Result<()> {
        self.db.execute(
            "UPDATE message SET content = NULL
             WHERE conversation = ?1 AND number = ?2
                AND kind IN ('history', 'history_files')",
            params![own, number],
        )?;
        Ok(())
    }

    pub fn take_copy(&self, own: Uuid, number: u64, sealed: &Path) -> Result<u64> {
        let copy = self.copies(own)?.into_iter().find(|copy| copy.number == number);
        let copy = copy.ok_or(Error::NotApproved)?;
        let mut places: HashMap<Uuid, Place> = HashMap::new();
        let mut has_begun = false;
        let mut new = 0;
        let file = fs::File::open(sealed).map_err(|_| Error::Storage)?;
        read_lines(file, Opener::new(&copy.file.key)?, |line| {
            let line: Value = serde_json::from_slice(line).map_err(|_| Error::Damaged)?;
            if !has_begun {
                has_begun = true;
                return read_line::<Head>(line)?.check();
            }
            if line.get("message").is_some() {
                let line: Line = read_line(line)?;
                let place = places.get(&line.conversation_id).ok_or(Error::Damaged)?;
                new += u64::from(self.take_line(place, &line)?);
            } else if line.get("news").is_some() {
                let line: NewsLine = read_line(line)?;
                let place = places.get(&line.conversation_id).ok_or(Error::Damaged)?;
                self.take_news(place, &line)?;
            } else if line.get("kind").is_some() {
                let about: About = read_line(line)?;
                let place = self.take_about(&about)?;
                if places.insert(about.conversation_id, place).is_some() {
                    return Err(Error::Damaged);
                }
            }
            Ok(())
        })?;
        if !has_begun {
            return Err(Error::Damaged);
        }
        self.settle_returned(places.values())?;
        self.drop_copy(own, number)?;
        Ok(new)
    }

    /// Finds the conversation, or makes one that waits until this device is let in.
    pub fn take_about(&self, about: &About) -> Result<Place> {
        let id = about.conversation_id;
        let me = self.me.identity.user;
        let kind = match (about.kind.as_str(), about.people.as_slice()) {
            ("pair", &[one, other]) if one != other && (one == me || other == me) => {
                Kind::Pair(one, other)
            }
            ("group", []) => Kind::Group,
            _ => return Err(Error::Damaged),
        };
        check_number(about.number.max(1))?;
        for hole in &about.missing {
            check_number(hole.first)?;
            check_number(hole.last)?;
        }
        self.db.execute(
            "INSERT OR IGNORE INTO conversation (id, kind, group_id, number, state)
             VALUES (?1, ?2, ?3, 0, 'out')",
            params![id, kind_text(kind), Uuid::nil()],
        )?;
        let conversation = self.conversation(id)?;
        if kind_text(conversation.kind) != kind_text(kind) {
            return Err(Error::Damaged);
        }

        let here_but_left = self.here_but_left(id)?;
        let mut holes = self.holes(id)?;
        if conversation.state != State::Open {
            // Once it is let in, the line goes on somewhere behind this.
            let there = conversation.number.max(conversation.copied_to);
            if about.number > there {
                let since = conversation.seen_at;
                let until = about.seen_at.unwrap_or(0);
                holes.push(Hole { first: there + 1, last: about.number, since, until });
                self.db.execute(
                    "UPDATE conversation SET copied_to = ?2, seen_at = ?3 WHERE id = ?1",
                    params![id, about.number, about.seen_at],
                )?;
            }
        }
        let behind = Hole {
            first: about.number + 1,
            last: i64::MAX.unsigned_abs(),
            since: Some(about.seen_at.unwrap_or(0)),
            until: i64::MAX,
        };
        self.db.execute("DELETE FROM news WHERE conversation = ?1 AND first IS NOT NULL", [id])?;
        for hole in &holes {
            for other in about.missing.iter().chain([&behind]) {
                if let Some(both) = hole.shared(other) {
                    self.add_hole(id, &both)?;
                }
            }
        }
        self.set_read(id, about.read.min(about.number))?;
        let emptied =
            self.db.query_row("SELECT emptied FROM conversation WHERE id = ?1", [id], |row| {
                row.get(0)
            })?;
        Ok(Place { conversation, last: about.number, emptied, holes, here_but_left })
    }

    /// Takes in who came or went, but only for entries that this device doesn't have itself.
    pub fn take_news(&self, place: &Place, line: &NewsLine) -> Result<()> {
        let number = line.number;
        check_number(number)?;
        if number > place.last {
            return Err(Error::Damaged);
        }
        let is_missing = place.holes.iter().any(|hole| (hole.first..=hole.last).contains(&number));
        if let Some(kind) = line.kind()
            && place.conversation.kind == Kind::Group
            && is_missing
            && number > place.emptied
        {
            let id = place.conversation.id;
            self.add_news(id, number, line.sent_at, kind, line.by(), line.about(), None)?;
        }
        Ok(())
    }

    /// Call it once everything is in. Whoever is in a group though the copy says that they had
    /// left is for the person to decide about, as if this device had seen it itself.
    pub fn settle_returned<'a>(&self, places: impl Iterator<Item = &'a Place>) -> Result<()> {
        for place in places {
            let id = place.conversation.id;
            let now = self.here_but_left(id)?;
            for user in now.difference(&place.here_but_left) {
                self.set_returned(id, *user)?;
            }
            // Parts of a backup can come in any order, so a later one may say that someone
            // was added again.
            for user in place.here_but_left.difference(&now) {
                self.forget_returned(id, *user)?;
            }
        }
        Ok(())
    }

    /// Returns whether it is new here.
    pub fn take_line(&self, place: &Place, line: &Line) -> Result<bool> {
        let id = place.conversation.id;
        check_number(line.number)?;
        if line.number > place.last {
            return Err(Error::Damaged);
        }
        let opened = content::open(line.message.as_bytes());
        let kept = Kept::new(line.message.as_bytes(), &opened);
        if line.number <= place.emptied || !kept.goes_along() {
            return Ok(false);
        }
        let is_here = self
            .db
            .prepare_cached(
                "SELECT 1 FROM message WHERE conversation = ?1 AND (number = ?2 OR id = ?3)",
            )?
            .query_row(params![id, line.number, opened.id], |_| Ok(()))
            .optional()?;
        if is_here.is_some() {
            return Ok(false);
        }
        let identity = Identity { user: line.from.user_id, session: line.from.session_id };
        let from = Person { identity, device_key: line.device_key.0.clone() };
        let (number, sent_at) = (line.number, line.sent_at);
        self.put(&place.conversation, number, sent_at, Some(&from), &kept, line.doubtful)?;
        Ok(true)
    }
}
