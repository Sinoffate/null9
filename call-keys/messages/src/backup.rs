//! The locked backup: what is in it, what this device adds, and taking it back in. The
//! format is in `docs/direct-message-interface.md`, under "The locked backup", and the
//! reasons are in `docs/direct-messages.md`.
//!
//! The server keeps sealed parts, and a sealed index that says which entries are in which
//! part. No part changes. To take a message out, the part is replaced.

use std::{
    collections::{BTreeMap, HashMap, HashSet},
    fs,
    path::{Path, PathBuf},
};

use null9_call_keys::direct::Kind;
use rusqlite::params;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use uuid::Uuid;

use crate::{
    backup_code::{BackupCode, BackupKey, Use, sha256},
    content::{self, Content, key},
    copies::{About, Head, Line, Place, Writer, check_number, read_line, read_lines},
    error::{Error, Result},
    news::{Hole, NewsLine},
    ranges::Ranges,
    sealed_file::{Opener, Sealer},
    store::{Change, kind_text},
};

type Rule = null9_call_keys::Error;

const VERSION: u64 = 1;
/// Everything readable is filled up to a multiple of this, so that sizes tell little.
const FILLED: usize = 16 * 1024;
/// A part ends once it is this long. Small enough to load and send again for one deletion.
const PART: u64 = 8 * 1024 * 1024;
/// The limits of the server, for something sealed.
const MAX_PART: u64 = 50_000_000;
const MAX_INDEX: usize = 1_000_000;
/// With more parts than this, small ones become one.
const MANY: usize = 100;
/// How many parts are packed again at once because something in them was deleted.
const AT_ONCE: usize = 5;

type Numbers = BTreeMap<Uuid, Ranges>;

/// A sealed part, as the index names it.
#[derive(Clone, Serialize, Deserialize)]
struct Part {
    id: Uuid,
    #[serde(with = "key")]
    sha256: Vec<u8>,
    size: u64,
    /// The entries that nobody has to add any more.
    numbers: Numbers,
    /// Those among them that were deleted, and that this part doesn't have for that reason.
    #[serde(default, skip_serializing_if = "Numbers::is_empty")]
    deleted: Numbers,
}

#[derive(Default, Serialize, Deserialize)]
struct Index {
    v: u64,
    parts: Vec<Part>,
}

/// What the app has to do to bring the backup up to date.
pub struct BackupPlan {
    /// Load these parts for [`crate::Messages::pack_backup`], because something in them was
    /// deleted, or because there are too many small ones.
    pub again: Vec<Uuid>,
    /// Whether this device has something that isn't in the backup.
    pub has_new: bool,
}

impl BackupPlan {
    pub fn is_needed(&self) -> bool {
        self.has_new || !self.again.is_empty()
    }
}

/// Parts for the server. Their files are the app's to delete.
pub struct BackupDraft {
    key: BackupKey,
    kept: Vec<Part>,
    made: Vec<(DraftPart, Part)>,
}

impl BackupDraft {
    pub fn parts(&self) -> Vec<&DraftPart> {
        self.made.iter().map(|(draft, _)| draft).collect()
    }
}

/// A sealed file to upload as it is.
#[derive(Clone)]
pub struct DraftPart {
    pub path: PathBuf,
    pub size: u64,
}

pub struct SealedIndex {
    pub index: Vec<u8>,
    /// All parts that the index names. The server deletes the others.
    pub parts: Vec<Uuid>,
}

/// A part to load.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct BackupPart {
    pub id: Uuid,
    /// As the server has it.
    pub size: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct TakenBack {
    /// How many messages were not here.
    pub new: u64,
    /// When the newest one in this part was sent, whether or not it was here.
    pub newest: Option<i64>,
}

fn add(all: &mut Numbers, id: Uuid, more: &Ranges) {
    if !more.is_empty() {
        let there = all.entry(id).or_default();
        *there = there.with(more);
    }
}

fn add_all(all: &mut Numbers, more: &Numbers) {
    for (id, numbers) in more {
        add(all, *id, numbers);
    }
}

fn seal(key: &BackupKey, what: Use, text: &[u8]) -> Result<Vec<u8>> {
    let mut sealer = Sealer::for_backup(key, what)?;
    let mut sealed = sealer.push(text)?;
    sealed.extend(sealer.push(&fill(text.len() as u64))?);
    sealed.extend(sealer.finish()?);
    Ok(sealed)
}

fn open(key: &BackupKey, what: Use, sealed: &[u8]) -> Result<Vec<u8>> {
    let mut opener = Opener::for_backup(key, what);
    let mut text = opener.push(sealed)?;
    text.extend(opener.finish()?);
    Ok(text)
}

fn fill(size: u64) -> Vec<u8> {
    let filled = FILLED as u64;
    vec![b' '; (size.next_multiple_of(filled).max(filled) - size) as usize]
}

/// Fails with [`Error::WrongKey`] if this is not the key, or somebody changed it.
fn open_index(key: &BackupKey, sealed: &[u8]) -> Result<Index> {
    if sealed.len() > MAX_INDEX {
        return Err(Error::Damaged);
    }
    let text = open(key, Use::Index, sealed).map_err(|error| match error {
        Error::Damaged => Error::WrongKey,
        error => error,
    })?;
    let all: Value = serde_json::from_slice(&text).map_err(|_| Error::Damaged)?;
    match all.get("v").and_then(Value::as_u64) {
        Some(VERSION) => {}
        Some(version) if version > VERSION => return Err(Error::NewerApp),
        _ => return Err(Error::Damaged),
    }
    let index: Index = read_line(all)?;
    let ids: HashSet<Uuid> = index.parts.iter().map(|part| part.id).collect();
    if ids.len() == index.parts.len() { Ok(index) } else { Err(Error::Damaged) }
}

/// Opens a part from the server, if it is the one that the index means, and hands over its
/// lines behind the first.
fn read_part(
    key: &BackupKey,
    part: &Part,
    path: &Path,
    mut take: impl FnMut(&[u8], Value) -> Result<()>,
) -> Result<()> {
    let size = fs::metadata(path).map_err(|_| Error::Storage)?.len();
    if size > MAX_PART || size != part.size {
        return Err(Error::Damaged);
    }
    let sealed = fs::read(path).map_err(|_| Error::Storage)?;
    if sha256(&sealed)? != part.sha256 {
        return Err(Error::Damaged);
    }
    let mut has_begun = false;
    read_lines(&sealed[..], Opener::for_backup(key, Use::Part), |line| {
        if line.iter().all(u8::is_ascii_whitespace) {
            return Ok(());
        }
        let read: Value = serde_json::from_slice(line).map_err(|_| Error::Damaged)?;
        if std::mem::replace(&mut has_begun, true) {
            take(line, read)
        } else {
            read_line::<Head>(read)?.check()
        }
    })?;
    if has_begun { Ok(()) } else { Err(Error::Damaged) }
}

/// A new part while it is written.
struct Making {
    path: PathBuf,
    writer: Writer,
    numbers: Numbers,
    deleted: Numbers,
    has_lines: bool,
}

impl Making {
    fn new(key: &BackupKey, folder: &Path) -> Result<Self> {
        let path = folder.join(format!("{}.part", Uuid::new_v4()));
        let mut writer = Writer::new(&path, Sealer::for_backup(key, Use::Part)?)?;
        writer.line(&Head::new())?;
        let (numbers, deleted) = Default::default();
        Ok(Self { path, writer, numbers, deleted, has_lines: false })
    }

    /// Puts it with the others, unless there is nothing in it.
    fn finish(mut self, made: &mut Vec<(DraftPart, Part)>) -> Result<()> {
        if !self.has_lines {
            return fs::remove_file(&self.path).map_err(|_| Error::Storage);
        }
        self.writer.raw(&fill(self.writer.size()))?;
        self.writer.finish()?;
        let sealed = fs::read(&self.path).map_err(|_| Error::Storage)?;
        let size = sealed.len() as u64;
        if size > MAX_PART {
            return Err(Error::TooLarge);
        }
        let part = Part {
            // The server gives it one.
            id: Uuid::nil(),
            sha256: sha256(&sealed)?,
            size,
            numbers: self.numbers,
            deleted: self.deleted,
        };
        made.push((DraftPart { path: self.path, size }, part));
        Ok(())
    }
}

impl Change<'_> {
    /// Ends what this part has of a conversation: `numbers`, and who came or went in them.
    fn cover(
        &self,
        making: &mut Making,
        id: Uuid,
        numbers: &Ranges,
        deleted: &Ranges,
    ) -> Result<()> {
        for range in numbers.iter() {
            self.pack_news(id, range, |line| {
                making.has_lines = true;
                making.writer.line(line)
            })?;
        }
        add(&mut making.deleted, id, &deleted.shared(numbers));
        add(&mut making.numbers, id, numbers);
        Ok(())
    }

    /// Whether these are the words of a device that the person approved.
    fn is_own_word(&self, user: Uuid, key: &[u8]) -> Result<bool> {
        Ok(user == self.me.identity.user && self.is_own(key)?)
    }

    /// The key that the person's devices use now, going by the line, and whether everyone
    /// who reads the line knows that. One that was given up never counts again, nor does one
    /// that a device had which is not trusted any more.
    fn key_in_line(&self, own: Uuid) -> Result<(Option<BackupKey>, bool)> {
        let mut found = self.db.prepare_cached(
            "SELECT user, key, content FROM message
             WHERE conversation = ?1 AND kind = 'backup' AND content IS NOT NULL
             ORDER BY number",
        )?;
        let rows = found.query_map([own], |row| {
            Ok((row.get::<_, Uuid>(0)?, row.get::<_, Vec<u8>>(1)?, row.get::<_, Vec<u8>>(2)?))
        })?;
        let mut now = None;
        let mut is_known = true;
        let mut given_up: Vec<BackupKey> = Vec::new();
        for row in rows {
            let (user, device_key, content) = row?;
            let Some(Content::Backup { key }) = content::open(&content).content else { continue };
            let is_own = self.is_own_word(user, &device_key)?;
            if is_own && key.as_ref().is_some_and(|key| given_up.contains(key)) {
                // Someone who was not there before would take it for the key of now.
                is_known = device_key != self.me.device_key;
            } else if is_own {
                is_known = true;
                if key != now {
                    given_up.extend(std::mem::replace(&mut now, key));
                }
            } else if let Some(key) = key {
                given_up.push(key);
            }
        }
        Ok((now, is_known))
    }

    /// What this device itself says about the backup, and has not sent yet.
    fn backup_waiting(&self, own: Uuid) -> Result<Vec<(Uuid, Option<BackupKey>)>> {
        let mut found = self.db.prepare_cached(
            "SELECT id, plan FROM outbox
             WHERE conversation = ?1 AND what = 'message'
                AND json_extract(plan, '$.kind') = 'backup'
             ORDER BY seq",
        )?;
        let rows = found.query_map([own], |row| Ok((row.get(0)?, row.get::<_, String>(1)?)))?;
        let mut all = Vec::new();
        for row in rows {
            let (id, plan) = row?;
            if let Content::Backup { key } = serde_json::from_str(&plan)? {
                all.push((id, key));
            }
        }
        Ok(all)
    }

    /// The key to seal the backup with now, or `None` if the person has none.
    pub fn backup_key(&self, own: Uuid) -> Result<Option<BackupKey>> {
        self.check_copies(own)?;
        match self.backup_waiting(own)?.pop() {
            Some((_, key)) => Ok(key),
            None => Ok(self.key_in_line(own)?.0),
        }
    }

    pub fn has_backup(&self, own: Uuid) -> Result<bool> {
        match self.backup_key(own) {
            Err(Error::NotApproved) => Ok(false),
            key => Ok(key?.is_some()),
        }
    }

    fn say_backup(&self, own: Uuid, key: Option<BackupKey>, now: i64) -> Result<()> {
        for (id, _) in self.backup_waiting(own)? {
            match self.discard(own, id) {
                // It comes before this one then.
                Ok(()) | Err(Error::OnItsWay) => {}
                error => return error,
            }
        }
        self.write(own, &Content::Backup { key }, now).map(drop)
    }

    pub fn turn_on_backup(&self, own: Uuid, code: &BackupCode, now: i64) -> Result<()> {
        self.check_copies(own)?;
        if !code.is_new {
            return Err(Rule::NotAllowed.into());
        }
        self.say_backup(own, Some(code.key(self.me.identity.user)?), now)
    }

    pub fn turn_off_backup(&self, own: Uuid, now: i64) -> Result<()> {
        if self.backup_key(own)?.is_some() { self.say_backup(own, None, now) } else { Ok(()) }
    }

    /// A device that knows the key is lost, so nothing more is sealed with it.
    pub fn give_up_backup(&self, now: i64) -> Result<()> {
        let mut found = self.db.prepare("SELECT id FROM conversation WHERE kind = ?1")?;
        let own = kind_text(Kind::Own(self.me.identity.user));
        let all =
            found.query_map([own], |row| row.get(0))?.collect::<rusqlite::Result<Vec<Uuid>>>()?;
        for own in all {
            match self.turn_off_backup(own, now) {
                Err(Error::NotApproved) => {}
                done => done?,
            }
        }
        Ok(())
    }

    /// Tells the key to a device that was approved just now.
    pub fn share_backup(&self, own: Uuid, now: i64) -> Result<()> {
        match self.backup_key(own)? {
            Some(key) => self.say_backup(own, Some(key), now),
            None => Ok(()),
        }
    }

    /// Sets it right if this device named a key just when another one gave it up.
    pub fn correct_backup(&self, own: Uuid, now: i64) -> Result<()> {
        if self.backup_waiting(own)?.is_empty()
            && let (key, false) = self.key_in_line(own)?
        {
            self.say_backup(own, key, now)?;
        }
        Ok(())
    }

    /// The key of the code, or the one that this device keeps.
    fn key_for(&self, own: Uuid, code: Option<&BackupCode>) -> Result<BackupKey> {
        self.check_copies(own)?;
        match code {
            Some(code) => code.key(self.me.identity.user),
            None => self.backup_key(own)?.ok_or(Error::WrongKey),
        }
    }

    /// Every conversation that belongs in a backup, and how far the person has read.
    fn all_for_backup(&self) -> Result<Vec<(Uuid, u64)>> {
        let mut found = self.db.prepare_cached("SELECT id, read FROM conversation ORDER BY id")?;
        let all = found
            .query_map([], |row| Ok((row.get(0)?, row.get(1)?)))?
            .collect::<rusqlite::Result<Vec<(Uuid, u64)>>>()?;
        let mut others = Vec::new();
        for (id, read) in all {
            if !matches!(self.conversation(id)?.kind, Kind::Own(_)) {
                others.push((id, read));
            }
        }
        Ok(others)
    }

    fn numbers_of(&self, id: Uuid, which: &str) -> Result<Ranges> {
        let question = format!("SELECT number FROM message WHERE conversation = ?1 AND {which}");
        let mut found = self.db.prepare_cached(&question)?;
        let numbers = found.query_map([id], |row| row.get(0))?;
        Ok(Ranges::numbers(numbers.collect::<rusqlite::Result<Vec<u64>>>()?))
    }

    /// The entries that this device had and could use, also those that it has nothing of,
    /// such as commits and deleted messages.
    fn known_numbers(&self, id: Uuid) -> Result<Ranges> {
        let conversation = self.conversation(id)?;
        let emptied: u64 = self
            .db
            .prepare_cached("SELECT emptied FROM conversation WHERE id = ?1")?
            .query_row([id], |row| row.get(0))?;
        let mut known = Ranges::one(emptied + 1, conversation.number.max(conversation.copied_to));
        for Hole { first, last, .. } in self.holes(id)? {
            known = known.without(&Ranges::one(first, last));
        }
        Ok(known.without(&self.numbers_of(id, "kind = 'erased'")?))
    }

    /// The messages whose text is gone here.
    fn deleted_numbers(&self, id: Uuid) -> Result<Ranges> {
        self.numbers_of(id, "kind IN ('text', 'edit') AND content IS NULL")
    }

    /// The entries that no part has yet, for each conversation.
    fn new_numbers(&self, index: &Index) -> Result<Vec<(Uuid, u64, Ranges)>> {
        let mut covered = Numbers::new();
        for part in &index.parts {
            add_all(&mut covered, &part.numbers);
        }
        let mut all = Vec::new();
        for (id, read) in self.all_for_backup()? {
            let mut new = self.known_numbers(id)?;
            if let Some(covered) = covered.get(&id) {
                new = new.without(covered);
            }
            all.push((id, read, new));
        }
        Ok(all)
    }

    /// The parts to pack again: first those that become one, and then each by itself.
    fn parts_again(&self, index: &Index) -> Result<Vec<Vec<Uuid>>> {
        let mut again = Vec::new();
        if index.parts.len() > MANY {
            let mut small: Vec<_> = index.parts.iter().collect();
            small.sort_by_key(|part| part.size);
            let mut size = 0;
            let joined: Vec<_> = small
                .into_iter()
                .take_while(|part| {
                    size += part.size;
                    size <= PART
                })
                .map(|part| part.id)
                .collect();
            if joined.len() > 1 {
                again.push(joined);
            }
        }
        let mut deleted = Numbers::new();
        for (id, _) in self.all_for_backup()? {
            add(&mut deleted, id, &self.deleted_numbers(id)?);
        }
        let still_has = |part: &Part| {
            part.numbers.iter().any(|(id, numbers)| {
                let Some(deleted) = deleted.get(id) else { return false };
                let gone = part.deleted.get(id).cloned().unwrap_or_default();
                !deleted.shared(numbers).without(&gone).is_empty()
            })
        };
        let joined: Vec<_> = again.concat();
        again.extend(
            index
                .parts
                .iter()
                .filter(|part| !joined.contains(&part.id) && still_has(part))
                .take(AT_ONCE)
                .map(|part| vec![part.id]),
        );
        Ok(again)
    }

    fn index_or_new(&self, key: &BackupKey, sealed: Option<&[u8]>) -> Result<Index> {
        sealed.map_or_else(|| Ok(Index::default()), |sealed| open_index(key, sealed))
    }

    pub fn plan_backup(&self, own: Uuid, index: Option<&[u8]>) -> Result<BackupPlan> {
        let index = self.index_or_new(&self.key_for(own, None)?, index)?;
        let mut has_new = false;
        for (id, _, new) in self.new_numbers(&index)? {
            for range in new.iter() {
                if has_new {
                    break;
                }
                self.pack_messages(id, range, |_| {
                    has_new = true;
                    Ok(())
                })?;
                self.pack_news(id, range, |_| {
                    has_new = true;
                    Ok(())
                })?;
            }
        }
        Ok(BackupPlan { again: self.parts_again(&index)?.concat(), has_new })
    }

    pub fn pack_backup(
        &self,
        own: Uuid,
        index: Option<&[u8]>,
        old: &[(Uuid, PathBuf)],
        folder: &Path,
    ) -> Result<BackupDraft> {
        let key = self.key_for(own, None)?;
        let mut index = self.index_or_new(&key, index)?;
        let mut files = Vec::new();
        let made = self.pack_parts(&key, &mut index, old, folder, &mut files);
        if made.is_err() {
            for path in files {
                let _ = fs::remove_file(path);
            }
        }
        Ok(BackupDraft { key, made: made?, kept: index.parts })
    }

    /// Leaves in the index only what stays as it is. `files` gets every file that was made.
    fn pack_parts(
        &self,
        key: &BackupKey,
        index: &mut Index,
        old: &[(Uuid, PathBuf)],
        folder: &Path,
        files: &mut Vec<PathBuf>,
    ) -> Result<Vec<(DraftPart, Part)>> {
        let mut made = Vec::new();
        let mut begin = || {
            let making = Making::new(key, folder)?;
            files.push(making.path.clone());
            Ok::<_, Error>(making)
        };
        // Before anything leaves the index, or it would count as new.
        let new = self.new_numbers(index)?;
        for group in self.parts_again(index)? {
            // Those that the app could not load stay as they are.
            let there: Vec<_> = old.iter().filter(|(id, _)| group.contains(id)).collect();
            if there.is_empty() {
                continue;
            }
            let mut making = begin()?;
            for (id, path) in there {
                let place = index.parts.iter().position(|part| part.id == *id);
                self.pack_again(
                    key,
                    &index.parts.remove(place.ok_or(Error::Internal)?),
                    path,
                    &mut making,
                )?;
            }
            making.has_lines = true;
            making.finish(&mut made)?;
        }

        let mut making = begin()?;
        for (id, read, mut new) in new {
            // A part names a conversation only if it covers something of it.
            if new.is_empty() {
                continue;
            }
            let Some(mut about) = self.about(&self.conversation(id)?, read)? else { continue };
            // Which entries there are is in the index.
            about.missing.clear();
            making.writer.line(&about)?;
            let deleted = self.deleted_numbers(id)?;
            for range in new.clone().iter() {
                self.pack_messages(id, range, |line| {
                    making.writer.line(line)?;
                    making.has_lines = true;
                    if making.writer.size() < PART {
                        return Ok(());
                    }
                    let packed = new.shared(&Ranges::one(1, line.number));
                    self.cover(&mut making, id, &packed, &deleted)?;
                    new = new.without(&packed);
                    std::mem::replace(&mut making, begin()?).finish(&mut made)?;
                    if new.is_empty() { Ok(()) } else { making.writer.line(&about) }
                })?;
            }
            self.cover(&mut making, id, &new, &deleted)?;
        }
        making.finish(&mut made)?;
        Ok(made)
    }

    /// Copies a part into a new one, without what was deleted since.
    fn pack_again(
        &self,
        key: &BackupKey,
        part: &Part,
        path: &Path,
        making: &mut Making,
    ) -> Result<()> {
        add_all(&mut making.numbers, &part.numbers);
        add_all(&mut making.deleted, &part.deleted);
        for (id, _) in self.all_for_backup()? {
            if let Some(numbers) = part.numbers.get(&id) {
                add(&mut making.deleted, id, &self.deleted_numbers(id)?.shared(numbers));
            }
        }
        read_part(key, part, path, |line, read| {
            if read.get("message").is_some() {
                let line: Line = read_line(read)?;
                let id = line.conversation_id;
                if self.was_deleted(&line)? {
                    add(&mut making.deleted, id, &Ranges::one(line.number, line.number));
                    return Ok(());
                }
            }
            making.writer.raw(line)
        })
    }

    /// Whether its author deleted it, also if this device never had the message itself.
    fn was_deleted(&self, line: &Line) -> Result<bool> {
        let opened = content::open(line.message.as_bytes());
        let id = match opened.content {
            Some(Content::Text(_)) => opened.id,
            Some(Content::Edit { of, .. }) => Some(of),
            _ => None,
        };
        Ok(self
            .db
            .prepare_cached(
                "SELECT 1 FROM message WHERE conversation = ?1 AND about = ?2 AND user = ?3
                    AND kind = 'delete' AND doubtful = 0",
            )?
            .exists(params![line.conversation_id, id, line.from.user_id])?)
    }

    /// `ids` are those that the server gave to the parts of the draft, in the same order.
    pub fn seal_backup_index(
        &self,
        own: Uuid,
        draft: BackupDraft,
        ids: &[Uuid],
    ) -> Result<SealedIndex> {
        // The person may have changed their mind while the parts were on their way.
        if self.backup_key(own)?.as_ref() != Some(&draft.key) {
            return Err(Error::WrongKey);
        }
        if ids.len() != draft.made.len() {
            return Err(Error::Internal);
        }
        let new = draft.made.into_iter().zip(ids).map(|((_, part), id)| Part { id: *id, ..part });
        let parts: Vec<_> = draft.kept.into_iter().chain(new).collect();
        let ids = parts.iter().map(|part| part.id).collect();
        let text = serde_json::to_vec(&Index { v: VERSION, parts })?;
        let index = seal(&draft.key, Use::Index, &text)?;
        if index.len() > MAX_INDEX {
            return Err(Error::TooLarge);
        }
        Ok(SealedIndex { index, parts: ids })
    }

    pub fn backup_parts(
        &self,
        own: Uuid,
        code: Option<&BackupCode>,
        index: &[u8],
    ) -> Result<Vec<BackupPart>> {
        let index = open_index(&self.key_for(own, code)?, index)?;
        Ok(index.parts.iter().map(|part| BackupPart { id: part.id, size: part.size }).collect())
    }

    pub fn take_backup(
        &self,
        own: Uuid,
        code: Option<&BackupCode>,
        index: &[u8],
        part: Uuid,
        path: &Path,
    ) -> Result<TakenBack> {
        let key = self.key_for(own, code)?;
        let index = open_index(&key, index)?;
        let part = index.parts.iter().find(|one| one.id == part).ok_or(Error::Damaged)?;
        let mut places: HashMap<Uuid, Place> = HashMap::new();
        let mut taken = TakenBack { new: 0, newest: None };
        read_part(&key, part, path, |_, line| {
            if line.get("message").is_some() {
                let line: Line = read_line(line)?;
                let id = line.conversation_id;
                let place = places.get(&id).ok_or(Error::Damaged)?;
                if !part.numbers.get(&id).is_some_and(|numbers| numbers.has(line.number)) {
                    return Err(Error::Damaged);
                }
                taken.new += u64::from(self.take_line(place, &line)?);
                taken.newest = taken.newest.max(Some(line.sent_at));
            } else if line.get("news").is_some() {
                let line: NewsLine = read_line(line)?;
                let id = line.conversation_id;
                let place = places.get(&id).ok_or(Error::Damaged)?;
                if !part.numbers.get(&id).is_some_and(|numbers| numbers.has(line.number)) {
                    return Err(Error::Damaged);
                }
                self.take_news(place, &line)?;
            } else if line.get("kind").is_some() {
                let mut about: About = read_line(line)?;
                let id = about.conversation_id;
                // A part that was made of several can name it again.
                if places.contains_key(&id) {
                    return Ok(());
                }
                // Only what this part has is there afterwards.
                let numbers = part.numbers.get(&id).ok_or(Error::Damaged)?;
                about.number = numbers.last().ok_or(Error::Damaged)?;
                check_number(about.number)?;
                let (since, until) = (about.seen_at, about.seen_at.unwrap_or(0));
                about.missing = Ranges::one(1, about.number)
                    .without(numbers)
                    .iter()
                    .map(|(first, last)| Hole { first, last, since, until })
                    .collect();
                places.insert(id, self.take_about(&about)?);
            }
            Ok(())
        })?;
        self.settle_returned(places.values())?;
        Ok(taken)
    }
}

/// What someone does who has the key and a changed app. For tests only.
#[cfg(feature = "changed-app")]
impl Change<'_> {
    pub fn seal_backup_raw(&self, own: Uuid, is_index: bool, text: &str) -> Result<Vec<u8>> {
        let what = if is_index { Use::Index } else { Use::Part };
        seal(&self.key_for(own, None)?, what, text.as_bytes())
    }

    pub fn open_backup_raw(&self, own: Uuid, is_index: bool, sealed: &[u8]) -> Result<Vec<u8>> {
        let what = if is_index { Use::Index } else { Use::Part };
        open(&self.key_for(own, None)?, what, sealed)
    }
}
