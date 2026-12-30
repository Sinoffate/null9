//! Copies of the history for another device of the same person. The file is described in
//! `docs/direct-message-interface.md`, under "The history file".
//!
//! It holds only what people wrote. Nothing in it says whose a device is, or whom the person
//! trusts.

use std::{
    collections::HashMap,
    fs,
    io::{Read as _, Write as _},
    path::Path,
};

use null9_call_keys::{Identity, Person, direct::Kind};
use rusqlite::{OptionalExtension as _, params};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use uuid::Uuid;
use zeroize::Zeroizing;

use crate::{
    content::{self, Content, DeviceKey, File},
    conversation::{Conversation, State},
    error::{Error, Result},
    history::Kept,
    news::Hole,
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

#[derive(Serialize, Deserialize)]
struct Head {
    v: u64,
}

/// Stands before the messages of a conversation.
#[derive(Serialize, Deserialize)]
struct About {
    conversation_id: Uuid,
    kind: String,
    /// Both people of a pair. Empty for a group.
    people: Vec<Uuid>,
    /// The last entry that the other device knows of.
    number: u64,
    seen_at: Option<i64>,
    read: u64,
    /// What the other device doesn't have itself.
    missing: Vec<Hole>,
}

#[derive(Serialize, Deserialize)]
struct Author {
    user_id: Uuid,
    session_id: Uuid,
}

#[derive(Serialize, Deserialize)]
struct Line {
    conversation_id: Uuid,
    number: u64,
    sent_at: i64,
    from: Author,
    device_key: DeviceKey,
    /// Nobody vouched for that device, as far as the other one knows.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    doubtful: bool,
    /// What was in the MLS message, letter for letter.
    message: String,
}

/// Seals line after line into a file.
struct Writer {
    file: fs::File,
    sealer: Sealer,
    waiting: Zeroizing<Vec<u8>>,
    size: u64,
}

impl Writer {
    fn new(path: &Path) -> Result<Self> {
        let file = fs::File::create(path).map_err(|_| Error::Storage)?;
        Ok(Self { file, sealer: Sealer::new()?, waiting: Zeroizing::default(), size: 0 })
    }

    fn line(&mut self, line: &impl Serialize) -> Result<()> {
        serde_json::to_writer(&mut *self.waiting, line)?;
        self.waiting.push(b'\n');
        if self.waiting.len() >= CHUNK { self.seal() } else { Ok(()) }
    }

    fn seal(&mut self) -> Result<()> {
        self.size += self.waiting.len() as u64;
        let sealed = self.sealer.push(&self.waiting)?;
        self.waiting.clear();
        self.file.write_all(&sealed).map_err(|_| Error::Storage)
    }

    fn finish(mut self) -> Result<(Zeroizing<Vec<u8>>, u64)> {
        self.seal()?;
        let key = Zeroizing::new(self.sealer.key().to_vec());
        let end = self.sealer.finish()?;
        self.file.write_all(&end).map_err(|_| Error::Storage)?;
        self.file.sync_all().map_err(|_| Error::Storage)?;
        Ok((key, self.size))
    }
}

/// Opens a sealed file, and hands over line after line. Only after the last one is it sure
/// that nothing is missing, so whatever `take` did has to be undone after an error.
fn read_lines(path: &Path, key: &[u8], mut take: impl FnMut(&[u8]) -> Result<()>) -> Result<()> {
    let mut file = fs::File::open(path).map_err(|_| Error::Storage)?;
    let mut opener = Opener::new(key)?;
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
struct Place {
    conversation: Conversation,
    /// The last entry that the copy may have.
    last: u64,
    /// What the person emptied here stays empty.
    emptied: u64,
}

fn read_line<T: for<'de> Deserialize<'de>>(line: Value) -> Result<T> {
    serde_json::from_value(line).map_err(|_| Error::Damaged)
}

/// SQLite counts only this far.
fn check_number(number: u64) -> Result<()> {
    if number > 0 && i64::try_from(number).is_ok_and(|number| number < i64::MAX) {
        Ok(())
    } else {
        Err(Error::Damaged)
    }
}

impl Change<'_> {
    /// Whether the history may go to that device, or come from it.
    fn check_copies(&self, own: Uuid) -> Result<()> {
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
        let mut writer = Writer::new(path)?;
        writer.line(&Head { v: VERSION })?;
        let mut found = self.db.prepare("SELECT id, read FROM conversation ORDER BY id")?;
        let all = found
            .query_map([], |row| Ok((row.get(0)?, row.get(1)?)))?
            .collect::<rusqlite::Result<Vec<(Uuid, u64)>>>()?;
        let mut messages = 0;
        for (id, read) in all {
            let Conversation { kind, number, copied_to, seen_at, .. } = self.conversation(id)?;
            let (kind, people) = match kind {
                Kind::Own(_) => continue,
                Kind::Pair(one, other) => ("pair", vec![one.min(other), one.max(other)]),
                Kind::Group => ("group", vec![]),
            };
            writer.line(&About {
                conversation_id: id,
                kind: kind.to_owned(),
                people,
                number: number.max(copied_to),
                seen_at,
                read,
                missing: self.holes(id)?,
            })?;
            messages += self.pack_messages(id, &mut writer)?;
        }
        let (key, size) = writer.finish()?;
        Ok(Packed { key, size, messages })
    }

    fn pack_messages(&self, id: Uuid, writer: &mut Writer) -> Result<u64> {
        let mut found = self.db.prepare_cached(
            "SELECT number, sent_at, user, session, key, doubtful, content FROM message
             WHERE conversation = ?1 AND content IS NOT NULL AND user IS NOT NULL
                AND kind NOT IN ('other', 'history')
             ORDER BY number",
        )?;
        let mut rows = found.query([id])?;
        let mut messages = 0;
        while let Some(row) = rows.next()? {
            // What is no text at all can't be shown anywhere either.
            let Ok(message) = String::from_utf8(row.get(6)?) else { continue };
            writer.line(&Line {
                conversation_id: id,
                number: row.get(0)?,
                sent_at: row.get(1)?,
                from: Author { user_id: row.get(2)?, session_id: row.get(3)? },
                device_key: DeviceKey(row.get(4)?),
                doubtful: row.get(5)?,
                message,
            })?;
            messages += 1;
        }
        Ok(messages)
    }

    pub fn send_history(&self, own: Uuid, other: Identity, file: &File, now: i64) -> Result<()> {
        self.check_target(own, other)?;
        let content = Content::History { session_id: other.session, file: file.clone() };
        self.write(own, &content, now).map(drop)
    }

    pub fn copies(&self, own: Uuid) -> Result<Vec<Copy>> {
        match self.check_copies(own) {
            Err(Error::NotApproved | Error::NotInConversation) => return Ok(vec![]),
            checked => checked?,
        }
        let mut found = self.db.prepare_cached(
            "SELECT number, sent_at, user, session, key, content FROM message
             WHERE conversation = ?1 AND kind = 'history' AND content IS NOT NULL
             ORDER BY number",
        )?;
        let rows = found.query_map([own], |row| {
            let from = Identity { user: row.get(2)?, session: row.get(3)? };
            let device_key: Vec<u8> = row.get(4)?;
            let content: Vec<u8> = row.get(5)?;
            Ok((row.get(0)?, row.get(1)?, Person { identity: from, device_key }, content))
        })?;
        let mut all = Vec::new();
        for row in rows {
            let (number, sent_at, from, content) = row?;
            // The person may have revoked it since.
            if let Some(Content::History { session_id, file }) = content::open(&content).content
                && session_id == self.me.identity.session
                && from.identity.user == self.me.identity.user
                && self.is_own(&from.device_key)?
            {
                all.push(Copy { number, sent_at, from: from.identity, file });
            }
        }
        Ok(all)
    }

    pub fn drop_copy(&self, own: Uuid, number: u64) -> Result<()> {
        self.db.execute(
            "UPDATE message SET content = NULL
             WHERE conversation = ?1 AND number = ?2 AND kind = 'history'",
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
        read_lines(sealed, &copy.file.key, |line| {
            let line: Value = serde_json::from_slice(line).map_err(|_| Error::Damaged)?;
            if !has_begun {
                has_begun = true;
                return match read_line::<Head>(line)?.v {
                    VERSION => Ok(()),
                    version if version > VERSION => Err(Error::NewerApp),
                    _ => Err(Error::Damaged),
                };
            }
            if line.get("message").is_some() {
                let line: Line = read_line(line)?;
                let place = places.get(&line.conversation_id).ok_or(Error::Damaged)?;
                new += u64::from(self.take_line(place, &line)?);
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
        self.drop_copy(own, number)?;
        Ok(new)
    }

    /// Finds the conversation, or makes one that waits until this device is let in.
    fn take_about(&self, about: &About) -> Result<Place> {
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
        Ok(Place { conversation, last: about.number, emptied })
    }

    /// Returns whether it is new here.
    fn take_line(&self, place: &Place, line: &Line) -> Result<bool> {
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
