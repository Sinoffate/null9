//! What happened between the messages, as the app shows it.

use std::collections::BTreeSet;

use null9_call_keys::{
    Person,
    direct::{Changes, Kind, WhyRemoved},
};
use rusqlite::params;
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::{
    conversation::Conversation, error::Result, line::Entry, store::Change, trust::Standing,
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NewsKind {
    /// `by` added the people in `about`.
    Added,
    /// `by` took the people in `about` out.
    TakenOut,
    /// `by` left.
    Left,
    /// `by` gave the group a new name.
    Renamed,
    /// The people in `about` may take others out from now on. Only the app knows that.
    RunsGroup,
    /// Another device of `by` vouched for a new one of theirs.
    DeviceConfirmed,
    /// `by` is on a new device that none of their devices vouched for.
    StartedOver,
    /// The server ended the sign-in of a device of the people in `about`.
    DeviceEnded,
    /// A message from `by` may be missing.
    Missing,
    /// This device could not read anything from then until `until`.
    Gap,
    /// A message from `by` that can't be opened.
    Unreadable,
    /// A message from `by` that needs a newer app.
    NewerApp,
    /// The server erased a message.
    Erased,
    /// This device came in here, and has nothing from before.
    NoOlder,
}

impl NewsKind {
    const STORED: [Self; 10] = [
        Self::Added,
        Self::TakenOut,
        Self::Left,
        Self::RunsGroup,
        Self::DeviceConfirmed,
        Self::StartedOver,
        Self::DeviceEnded,
        Self::Missing,
        Self::Gap,
        Self::NoOlder,
    ];

    fn text(self) -> &'static str {
        match self {
            Self::Added => "added",
            Self::TakenOut => "taken_out",
            Self::Left => "left",
            Self::Renamed => "renamed",
            Self::RunsGroup => "runs_group",
            Self::DeviceConfirmed => "device_confirmed",
            Self::StartedOver => "started_over",
            Self::DeviceEnded => "device_ended",
            Self::Missing => "missing",
            Self::Gap => "gap",
            Self::Unreadable => "unreadable",
            Self::NewerApp => "newer_app",
            Self::Erased => "erased",
            Self::NoOlder => "no_older",
        }
    }

    pub(crate) fn read(text: &str) -> Option<Self> {
        Self::STORED.into_iter().find(|kind| kind.text() == text)
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct News {
    /// Its place in the line. A message can have the same one, and then stands behind this.
    pub number: u64,
    pub sent_at: i64,
    pub kind: NewsKind,
    /// Whose device did it. `None` for the server.
    pub by: Option<Uuid>,
    pub about: Vec<Uuid>,
    /// The new name of the group.
    pub name: String,
    pub until: Option<i64>,
}

/// Entries of a line that a device doesn't have, and says so.
#[derive(Clone, Copy, Serialize, Deserialize)]
pub(crate) struct Hole {
    pub first: u64,
    pub last: u64,
    /// `None` if the device was never there before.
    pub since: Option<i64>,
    pub until: i64,
}

impl Hole {
    /// What is missing in both.
    pub fn shared(&self, other: &Self) -> Option<Self> {
        let begins = if self.first >= other.first { self } else { other };
        let ends = if self.last <= other.last { self } else { other };
        (begins.first <= ends.last).then_some(Self {
            first: begins.first,
            last: ends.last,
            since: begins.since,
            until: ends.until,
        })
    }
}

/// Who was added, was taken out or left, in a copy of the history. Without it, a device that
/// only has a copy would let someone back in who had left.
#[derive(Serialize, Deserialize)]
pub(crate) struct NewsLine {
    pub conversation_id: Uuid,
    pub number: u64,
    pub sent_at: i64,
    news: String,
    by: Option<Uuid>,
    about: Vec<Uuid>,
}

impl NewsLine {
    /// Nothing for what a copy doesn't say, or only a newer one.
    pub fn kind(&self) -> Option<NewsKind> {
        NewsKind::read(&self.news)
            .filter(|kind| matches!(kind, NewsKind::Added | NewsKind::TakenOut | NewsKind::Left))
    }

    pub fn by(&self) -> Option<Uuid> {
        self.by
    }

    pub fn about(&self) -> &[Uuid] {
        &self.about
    }
}

type Devices = Vec<(Uuid, Vec<u8>)>;

fn users<'a>(devices: impl IntoIterator<Item = &'a (Uuid, Vec<u8>)>) -> BTreeSet<Uuid> {
    devices.into_iter().map(|(user, _)| *user).collect()
}

fn device(person: &Person) -> (Uuid, Vec<u8>) {
    (person.identity.user, person.device_key.clone())
}

impl Change<'_> {
    #[allow(clippy::too_many_arguments)] // One for each column.
    pub fn add_news(
        &self,
        id: Uuid,
        number: u64,
        at: i64,
        kind: NewsKind,
        by: Option<Uuid>,
        about: &[Uuid],
        until: Option<i64>,
    ) -> Result<()> {
        self.db.execute(
            "INSERT INTO news (conversation, number, at, kind, by_user, about, until)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            params![id, number, at, kind.text(), by, serde_json::to_string(about)?, until],
        )?;
        Ok(())
    }

    pub fn tell(
        &self,
        id: Uuid,
        entry: &Entry,
        kind: NewsKind,
        by: Option<Uuid>,
        about: &[Uuid],
    ) -> Result<()> {
        self.add_news(id, entry.number, entry.sent_at, kind, by, about, None)
    }

    /// Every device that was in the last group.
    pub fn who_was_here(&self, id: Uuid) -> Result<Devices> {
        let mut found = self
            .db
            .prepare_cached("SELECT user, key FROM device WHERE conversation = ?1 AND here = 1")?;
        let all = found.query_map([id], |row| Ok((row.get(0)?, row.get(1)?)))?;
        Ok(all.collect::<rusqlite::Result<_>>()?)
    }

    /// Whether this person left or was taken out, and nobody has added them since. Someone
    /// whose devices only the server took out has not left. Someone who is back has, until the
    /// person decides.
    pub fn has_left(&self, id: Uuid, user: Uuid) -> Result<bool> {
        if self.is_back(id, user)? {
            return Ok(true);
        }
        if self.was_here(id, user)? {
            return Ok(false);
        }
        self.news_say_left(id, user)
    }

    /// The same, but only from the last news about this person.
    fn news_say_left(&self, id: Uuid, user: Uuid) -> Result<bool> {
        let mut found = self.db.prepare_cached(
            "SELECT kind, by_user, about FROM news
             WHERE conversation = ?1 AND kind IN ('added', 'taken_out', 'left')
             ORDER BY number DESC, seq DESC",
        )?;
        let mut all = found.query([id])?;
        while let Some(row) = all.next()? {
            let kind: String = row.get(0)?;
            let by: Option<Uuid> = row.get(1)?;
            let about: Vec<Uuid> = serde_json::from_str(&row.get::<_, String>(2)?)?;
            match NewsKind::read(&kind) {
                Some(NewsKind::Left) if by == Some(user) => return Ok(true),
                Some(NewsKind::TakenOut) if about.contains(&user) => return Ok(true),
                Some(NewsKind::Added) if about.contains(&user) => return Ok(false),
                _ => {}
            }
        }
        Ok(false)
    }

    /// Says what this device has not seen when it comes into a group.
    pub fn tell_entering(
        &self,
        before: Option<&Conversation>,
        id: Uuid,
        kind: Kind,
        missed: u64,
        now: i64,
    ) -> Result<()> {
        if matches!(kind, Kind::Own(_)) {
            return Ok(());
        }
        let hole = match before {
            Some(before) => Hole {
                first: before.number.max(before.copied_to) + 1,
                last: missed,
                since: Some(before.seen_at.unwrap_or(now)),
                until: now,
            },
            None => Hole { first: 1, last: missed, since: None, until: now },
        };
        self.add_hole(id, &hole)
    }

    /// Says that this device doesn't have some entries, unless there are none.
    pub fn add_hole(&self, id: Uuid, hole: &Hole) -> Result<()> {
        let Hole { first, last, since, until } = *hole;
        if first > last {
            return Ok(());
        }
        let (kind, at, until) = match since {
            Some(since) => (NewsKind::Gap, since, Some(until)),
            None => (NewsKind::NoOlder, until, None),
        };
        self.db.execute(
            "INSERT INTO news (conversation, number, at, kind, until, first)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
            params![id, last + 1, at, kind.text(), until, first],
        )?;
        Ok(())
    }

    /// Everything that this device says it doesn't have.
    pub fn holes(&self, id: Uuid) -> Result<Vec<Hole>> {
        let mut found = self.db.prepare_cached(
            "SELECT first, number, at, until FROM news
             WHERE conversation = ?1 AND first IS NOT NULL ORDER BY number",
        )?;
        let all = found.query_map([id], |row| {
            let (behind, at, until): (u64, i64, Option<i64>) =
                (row.get(1)?, row.get(2)?, row.get(3)?);
            Ok(Hole {
                first: row.get(0)?,
                last: behind.saturating_sub(1),
                since: until.map(|_| at),
                until: until.unwrap_or(at),
            })
        })?;
        Ok(all.collect::<rusqlite::Result<_>>()?)
    }

    /// Everyone in the last group who had left before, going by the news.
    pub fn here_but_left(&self, id: Uuid) -> Result<BTreeSet<Uuid>> {
        let mut all = BTreeSet::new();
        for user in users(&self.who_was_here(id)?) {
            if !self.is_me(user) && self.news_say_left(id, user)? {
                all.insert(user);
            }
        }
        Ok(all)
    }

    /// Hands over who was added, was taken out or left between these numbers.
    pub fn pack_news(
        &self,
        id: Uuid,
        (first, last): (u64, u64),
        mut take: impl FnMut(&NewsLine) -> Result<()>,
    ) -> Result<()> {
        let mut found = self.db.prepare_cached(
            "SELECT number, at, kind, by_user, about FROM news
             WHERE conversation = ?1 AND number BETWEEN ?2 AND ?3
                AND kind IN ('added', 'taken_out', 'left')
             ORDER BY number, seq",
        )?;
        let mut rows = found.query(params![id, first, last])?;
        while let Some(row) = rows.next()? {
            take(&NewsLine {
                conversation_id: id,
                number: row.get(0)?,
                sent_at: row.get(1)?,
                news: row.get(2)?,
                by: row.get(3)?,
                about: serde_json::from_str(&row.get::<_, String>(4)?)?,
            })?;
        }
        Ok(())
    }

    /// Forgets what a copy said about entries that this device is about to read itself.
    pub fn forget_news_behind(&self, id: Uuid, number: u64) -> Result<()> {
        self.db.execute(
            "DELETE FROM news WHERE conversation = ?1 AND number > ?2 AND first IS NULL",
            params![id, number],
        )?;
        Ok(())
    }

    /// Says what a commit changed for the people here. `before` is who was here until then.
    pub fn tell_change(
        &self,
        before: &Devices,
        conversation: &Conversation,
        entry: &Entry,
        changes: &Changes,
    ) -> Result<()> {
        // The first commit of a group brings in those whom it was made with.
        if matches!(conversation.kind, Kind::Own(_)) || entry.epoch == 0 {
            return Ok(());
        }
        let id = conversation.id;
        let by = changes.by.identity.user;
        let added: Devices = changes.added.iter().map(|new| device(&new.person)).collect();
        let gone: Devices = (changes.taken_out.iter())
            .chain(changes.by_proposal.iter().map(|(person, _)| person))
            .map(device)
            .collect();
        let after: Devices =
            before.iter().filter(|one| !gone.contains(one)).chain(&added).cloned().collect();
        let (users_before, users_after) = (users(before), users(&after));

        for (person, why) in &changes.by_proposal {
            let user = person.identity.user;
            match why {
                WhyRemoved::Left if !users_after.contains(&user) => {
                    self.tell(id, entry, NewsKind::Left, Some(user), &[])?;
                }
                // One that was put back is there again.
                WhyRemoved::Server if !after.contains(&device(person)) => {
                    self.tell(id, entry, NewsKind::DeviceEnded, None, &[user])?;
                }
                _ => {}
            }
        }
        let taken_out: Devices = changes.taken_out.iter().map(device).collect();
        let taken_out: Vec<_> = (&users(&taken_out) - &users_after).into_iter().collect();
        if !taken_out.is_empty() {
            self.tell(id, entry, NewsKind::TakenOut, Some(by), &taken_out)?;
        }
        let new: Vec<_> = (&users(&added) - &users_before).into_iter().collect();
        if !new.is_empty() {
            self.tell(id, entry, NewsKind::Added, Some(by), &new)?;
        }
        for new in &changes.added {
            let person = &new.person;
            let user = person.identity.user;
            if user == self.me.identity.user
                || !users_before.contains(&user)
                || before.contains(&device(person))
            {
                continue;
            }
            match self.standing(id, person)? {
                Standing::Confirmed => {
                    self.tell(id, entry, NewsKind::DeviceConfirmed, Some(user), &[])?;
                }
                Standing::Unvouched { .. } => {
                    self.tell(id, entry, NewsKind::StartedOver, Some(user), &[])?;
                }
                _ => {}
            }
        }
        Ok(())
    }
}
