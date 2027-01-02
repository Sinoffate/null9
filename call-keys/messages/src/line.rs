//! Reading the line of a conversation, entry by entry and in order.

use null9_call_keys::{
    Identity, Person,
    direct::{Changes, Kind, WhyRemoved, check_commit, check_proposal},
    rules::{MAX_MESSAGE, read},
};
use openmls::prelude::{
    LeafNodeLifetimePolicy, MlsGroup, MlsMessageBodyIn, OpenMlsProvider as _, ProcessMessageError,
    ProcessedMessage, ProcessedMessageContent, ProtocolMessage, Sender,
};
use rusqlite::{OptionalExtension as _, params};
use uuid::Uuid;

use crate::{
    content::{self, Content},
    conversation::{Conversation, State},
    error::{Error, Result},
    history::Kept,
    news::NewsKind,
    store::Change,
    trust::people,
};

type Rule = null9_call_keys::Error;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EntryKind {
    Proposal,
    Commit,
    Message,
    Erased,
    /// The place of a message whose contents never came to the server. Whoever sent it sends
    /// it again, with the same id.
    Ended,
}

/// One entry of the line, as the server gives it.
#[derive(Clone)]
pub struct Entry {
    pub number: u64,
    pub kind: EntryKind,
    pub group_id: Uuid,
    pub epoch: u64,
    /// Only the server's word. Who wrote something comes from the group.
    pub from: Option<Identity>,
    pub nonce: Option<Uuid>,
    /// Milliseconds since 1970, by the server's clock.
    pub sent_at: i64,
    pub data: Vec<u8>,
}

/// What happened in a conversation. Not `Debug`, so that no log can hold a message.
#[derive(Clone)]
pub enum Event {
    /// Someone else's message.
    Message {
        number: u64,
        sent_at: i64,
        from: Person,
        id: Option<Uuid>,
        /// `None` for what this version can't read.
        content: Option<Content>,
        quiet: bool,
        /// How many messages of this device never arrived.
        missing: u64,
    },
    /// A message of this device now has its place in the line.
    Sent { number: u64, sent_at: i64, id: Uuid },
    Changed {
        number: u64,
        sent_at: i64,
        by: Person,
        added: Vec<Person>,
        taken_out: Vec<Person>,
        gone: Vec<(Person, WhyRemoved)>,
    },
    /// The server erased a message here. Why, only the server knows.
    Erased { number: u64, sent_at: i64 },
    /// A person says that these keys of theirs are not to be trusted any more, also in calls.
    Revoked { user: Uuid, keys: Vec<Vec<u8>> },
    /// This device can't use an entry, so the server has to put it back.
    Stopped { number: u64 },
    /// The server broke a rule. Nothing more is read or sent here.
    NotPrivate { number: u64, why: null9_call_keys::Error },
    /// This device is not in the conversation any more.
    Out { number: u64 },
}

/// Why an entry could not be used.
enum Trouble {
    /// Nothing was changed, and it can be tried again.
    Ours(Error),
    /// Something is wrong with the entry, or with what this device has.
    Entry(null9_call_keys::Error),
}

impl<E: Into<Error>> From<E> for Trouble {
    fn from(error: E) -> Self {
        match error.into() {
            Error::Rule(rule) => Self::Entry(rule),
            error => Self::Ours(error),
        }
    }
}

type Used<T> = std::result::Result<T, Trouble>;

impl Change<'_> {
    /// Takes the next entries, and stops at one that can't be used. An app that skipped it
    /// could end up in another group than everyone else.
    pub fn receive(&self, id: Uuid, entries: &[Entry], now: i64) -> Result<Vec<Event>> {
        let mut events = Vec::new();
        let mut conversation = self.conversation(id)?;
        for entry in entries {
            if conversation.state != State::Open {
                break;
            }
            if entry.number <= conversation.number {
                continue;
            }
            if entry.number != conversation.number + 1 {
                return Err(Error::Gap(conversation.number + 1));
            }
            match self.take(&conversation, entry, now, &mut events) {
                Ok(()) => self.set_number(id, entry.number, entry.sent_at)?,
                Err(Trouble::Ours(error)) => return Err(error),
                Err(Trouble::Entry(why)) if why.breaks_a_rule() => {
                    self.stop(&conversation, State::NotPrivate, entry.number)?;
                    events.push(Event::NotPrivate { number: entry.number, why });
                }
                Err(Trouble::Entry(_)) => {
                    self.stop(&conversation, State::PutBack, entry.number)?;
                    events.push(Event::Stopped { number: entry.number });
                }
            }
            conversation = self.conversation(id)?;
        }
        Ok(events)
    }

    fn take(
        &self,
        conversation: &Conversation,
        entry: &Entry,
        now: i64,
        events: &mut Vec<Event>,
    ) -> Used<()> {
        if entry.kind == EntryKind::Erased {
            self.keep(conversation, entry, None, &Kept::ERASED)?;
            events.push(Event::Erased { number: entry.number, sent_at: entry.sent_at });
            return Ok(());
        }
        if entry.kind == EntryKind::Ended {
            // It leaves no sign here. If the message never comes again, its count is missing.
            return Ok(self.send_again(conversation.id, entry.nonce)?);
        }
        let mut group = self.group(conversation.group_id)?.ok_or(Error::Storage)?;
        if entry.group_id != conversation.group_id || entry.epoch != group.epoch().as_u64() {
            return Err(Trouble::Entry(Rule::WrongGroup));
        }
        if self.is_ours(conversation.id, entry)? {
            return self.take_own(conversation, &mut group, entry, now, events);
        }
        if entry.from == Some(self.me.identity) {
            // An older copy of this file. Going on would use keys a second time.
            return Err(Trouble::Entry(Rule::Invalid));
        }
        match entry.kind {
            EntryKind::Proposal => self.take_proposal(conversation, &mut group, entry),
            EntryKind::Commit => self.take_commit(conversation, &mut group, entry, events),
            EntryKind::Message => self.take_message(conversation, &mut group, entry, events),
            EntryKind::Erased | EntryKind::Ended => Ok(()),
        }
    }

    /// Whether this device made the entry, byte for byte.
    fn is_ours(&self, id: Uuid, entry: &Entry) -> Result<bool> {
        let made: Option<Option<Vec<u8>>> = self
            .db
            .prepare_cached("SELECT data FROM outbox WHERE conversation = ?1 AND nonce = ?2")?
            .query_row(params![id, entry.nonce], |row| row.get(0))
            .optional()?;
        Ok(made.flatten().is_some_and(|made| made == entry.data))
    }

    fn take_own(
        &self,
        conversation: &Conversation,
        group: &mut MlsGroup,
        entry: &Entry,
        now: i64,
        events: &mut Vec<Event>,
    ) -> Used<()> {
        match entry.kind {
            EntryKind::Message => {
                let id = self.keep_sent(conversation, entry.nonce, entry)?;
                let (number, sent_at) = (entry.number, entry.sent_at);
                events.push(Event::Sent { number, sent_at, id });
                return Ok(());
            }
            EntryKind::Commit => {
                let staged = group.pending_commit().ok_or(Rule::Invalid)?;
                let (public, open) = (group.public_group(), group.pending_proposals());
                let place = group.own_leaf_index();
                let changes = check_commit(conversation.kind, public, open, place, staged)?;
                group.merge_pending_commit(&self.provider).map_err(|_| Error::Storage)?;
                self.db.execute(
                    "UPDATE conversation SET keys_at = ?2, owes_keys = 0 WHERE id = ?1",
                    params![conversation.id, now],
                )?;
                self.changed(conversation, group, entry, changes, events)?;
            }
            // From here on it is one of the open proposals, like anyone else's. The row
            // stays until someone made the commit.
            EntryKind::Proposal => return self.take_proposal(conversation, group, entry),
            EntryKind::Erased | EntryKind::Ended => {}
        }
        self.db.execute("DELETE FROM outbox WHERE nonce = ?1", [entry.nonce])?;
        Ok(())
    }

    /// Checks the signature and that it belongs to this group and epoch.
    fn process(&self, group: &mut MlsGroup, entry: &Entry) -> Used<ProcessedMessage> {
        let message = match (entry.kind, read(&entry.data, MAX_MESSAGE)?) {
            (EntryKind::Message, MlsMessageBodyIn::PrivateMessage(message)) => {
                ProtocolMessage::PrivateMessage(message)
            }
            (EntryKind::Proposal | EntryKind::Commit, MlsMessageBodyIn::PublicMessage(message)) => {
                ProtocolMessage::PublicMessage(Box::new(message))
            }
            _ => return Err(Trouble::Entry(Rule::Invalid)),
        };
        // The line may be weeks old, so a key package in it may have run out since. Whoever
        // added it checked that.
        let skip = LeafNodeLifetimePolicy::Skip;
        group.process_message_with_lifetime_policy(&self.provider, message, skip).map_err(|error| {
            match error {
                ProcessMessageError::StorageError(_) => Trouble::Ours(Error::Storage),
                _ => Trouble::Entry(Rule::Invalid),
            }
        })
    }

    fn take_proposal(
        &self,
        conversation: &Conversation,
        group: &mut MlsGroup,
        entry: &Entry,
    ) -> Used<()> {
        let message = self.process(group, entry)?;
        let (proposal, _) = check_proposal(message, group.pending_proposals())?;
        // Nothing that was made before it fits any more: a message has to wait, and a commit
        // has to hold it.
        group.clear_pending_commit(self.provider.storage()).map_err(Error::from)?;
        self.make_again(conversation.id)?;
        group
            .store_pending_proposal(self.provider.storage(), proposal)
            .map_err(|_| Error::Storage)?;
        Ok(())
    }

    fn take_commit(
        &self,
        conversation: &Conversation,
        group: &mut MlsGroup,
        entry: &Entry,
        events: &mut Vec<Event>,
    ) -> Used<()> {
        group.clear_pending_commit(self.provider.storage()).map_err(Error::from)?;
        let message = self.process(group, entry)?;
        let &Sender::Member(maker) = message.sender() else {
            return Err(Trouble::Entry(Rule::NotAllowed));
        };
        let ProcessedMessageContent::StagedCommitMessage(staged) = message.into_content() else {
            return Err(Trouble::Entry(Rule::NotAllowed));
        };
        let (public, open) = (group.public_group(), group.pending_proposals());
        let changes = check_commit(conversation.kind, public, open, maker, &staged)?;
        // A device that waits for approval could otherwise take the real ones out. Before
        // this one is approved itself, it can't know which those are.
        if matches!(conversation.kind, Kind::Own(_))
            && self.am_approved()?
            && !self.is_own(&changes.by.device_key)?
        {
            return Err(Trouble::Entry(Rule::NotAllowed));
        }
        let is_out = staged.self_removed();
        group.merge_staged_commit(&self.provider, *staged).map_err(|_| Error::Storage)?;
        self.make_again(conversation.id)?;
        if !is_out {
            return self.changed(conversation, group, entry, changes, events);
        }
        let before = self.who_was_here(conversation.id)?;
        self.tell_change(&before, conversation, entry, &changes)?;
        self.leave_behind(conversation, entry)?;
        events.push(changed_event(entry, changes));
        events.push(Event::Out { number: entry.number });
        Ok(())
    }

    /// This device is out. If its person wanted that, nothing more is to be sent.
    fn leave_behind(&self, conversation: &Conversation, entry: &Entry) -> Result<()> {
        self.db.execute(
            "DELETE FROM outbox WHERE conversation = ?1 AND EXISTS
                (SELECT 1 FROM outbox WHERE conversation = ?1 AND what = 'leave')",
            [conversation.id],
        )?;
        self.stop(conversation, State::Out, entry.number)
    }

    fn changed(
        &self,
        conversation: &Conversation,
        group: &MlsGroup,
        entry: &Entry,
        changes: Changes,
        events: &mut Vec<Event>,
    ) -> Used<()> {
        // Who is new depends on who was there until now.
        let before = self.who_was_here(conversation.id)?;
        self.note_members(conversation.id, group)?;
        let by = &changes.by;
        let is_me = |user: Uuid| user == self.me.identity.user;
        for new in &changes.added {
            let user = new.person.identity.user;
            // One's own devices are vouched for in the own conversation only.
            if user == by.identity.user && !is_me(user) {
                self.claim(user, &by.device_key, &new.person.device_key)?;
            }
        }
        self.tell_change(&before, conversation, entry, &changes)?;
        if !(changes.added.is_empty()
            && changes.taken_out.is_empty()
            && changes.by_proposal.is_empty())
        {
            events.push(changed_event(entry, changes));
        }
        Ok(())
    }

    fn take_message(
        &self,
        conversation: &Conversation,
        group: &mut MlsGroup,
        entry: &Entry,
        events: &mut Vec<Event>,
    ) -> Used<()> {
        let message = self.process(group, entry)?;
        let &Sender::Member(place) = message.sender() else {
            return Err(Trouble::Entry(Rule::NotAllowed));
        };
        let ProcessedMessageContent::ApplicationMessage(text) = message.into_content() else {
            // Also one of this device that the server says is someone else's.
            return Err(Trouble::Entry(Rule::Invalid));
        };
        let member = group.member_at(place).ok_or(Rule::NotInGroup)?;
        let from = Person {
            identity: Identity::from_credential(&member.credential)?,
            device_key: member.signature_key,
        };
        let text = text.into_bytes();
        let opened = content::open(&text);
        let missing = self.count(conversation, &from, opened.count, entry.number)?;
        let is_new = match opened.id {
            Some(id) => !self.has_message(conversation.id, id, entry.number)?,
            None => true,
        };
        let id = opened.id.filter(|_| is_new);
        if !is_new {
            self.keep(conversation, entry, Some(&from), &Kept::TWICE)?;
            return Ok(());
        }
        if missing > 0 {
            self.tell(conversation.id, entry, NewsKind::Missing, Some(from.identity.user), &[])?;
        }
        self.keep(conversation, entry, Some(&from), &Kept::new(&text, &opened))?;
        if let Some(content) = &opened.content {
            self.hear(conversation, group, &from, content)?;
            if let Content::DeviceRevoked { device_keys } = content {
                let keys = device_keys.iter().map(|key| key.0.clone()).collect();
                events.push(Event::Revoked { user: from.identity.user, keys });
            }
        }
        events.push(Event::Message {
            number: entry.number,
            sent_at: entry.sent_at,
            from,
            id,
            content: opened.content,
            quiet: opened.quiet,
            missing,
        });
        Ok(())
    }

    /// Whether a message with this id is there already. The entry `number` itself may be,
    /// from a copy.
    fn has_message(&self, conversation: Uuid, id: Uuid, number: u64) -> Result<bool> {
        Ok(self
            .db
            .prepare_cached(
                "SELECT 1 FROM message WHERE conversation = ?1 AND id = ?2 AND number <> ?3",
            )?
            .exists(params![conversation, id, number])?)
    }

    /// How many messages of this device never arrived before this one. Those that the server
    /// erased have their own sign.
    fn count(
        &self,
        conversation: &Conversation,
        from: &Person,
        count: Option<u64>,
        number: u64,
    ) -> Result<u64> {
        let Some(count) = count else { return Ok(0) };
        let (user, key) = (from.identity.user, &from.device_key);
        let last: Option<(u64, u64)> = self
            .db
            .prepare_cached(
                "SELECT count, number FROM counted
                 WHERE conversation = ?1 AND user = ?2 AND key = ?3",
            )?
            .query_row(params![conversation.id, user, key], |row| Ok((row.get(0)?, row.get(1)?)))
            .optional()?;
        let from_the_start: bool = self.db.query_row(
            "SELECT from_the_start FROM conversation WHERE id = ?1",
            [conversation.id],
            |row| row.get(0),
        )?;
        let last = last.or(from_the_start.then_some((0, 0)));
        self.db.execute(
            "INSERT INTO counted (conversation, user, key, count, number)
             VALUES (?1, ?2, ?3, ?4, ?5)
             ON CONFLICT DO UPDATE SET count = max(count, excluded.count),
                number = excluded.number",
            params![conversation.id, user, key, count, number],
        )?;
        let Some((before, since)) = last else { return Ok(0) };
        let erased: u64 = self.db.query_row(
            "SELECT count(*) FROM message
             WHERE conversation = ?1 AND number > ?2 AND number < ?3 AND user IS NULL",
            params![conversation.id, since, number],
            |row| row.get(0),
        )?;
        Ok(count.saturating_sub(before).saturating_sub(1).saturating_sub(erased))
    }

    /// Moves a message of this device from the outbox into the history.
    fn keep_sent(
        &self,
        conversation: &Conversation,
        nonce: Option<Uuid>,
        entry: &Entry,
    ) -> Result<Uuid> {
        let (id, content): (Uuid, String) = self.db.query_row(
            "SELECT id, content FROM outbox WHERE conversation = ?1 AND nonce = ?2",
            params![conversation.id, nonce],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )?;
        // Someone may have used its id for theirs, if this one was put back in between. That
        // must not stop the line, and the id stays with whoever came first here.
        let mut opened = content::open(content.as_bytes());
        if self.has_message(conversation.id, id, entry.number)? {
            opened.id = None;
        }
        self.keep(conversation, entry, Some(self.me), &Kept::new(content.as_bytes(), &opened))?;
        self.db.execute("DELETE FROM outbox WHERE nonce = ?1", [nonce])?;
        self.forget_agreed(id)?;
        Ok(id)
    }

    /// Whether something else than the message with this nonce has that place in the line. The
    /// message itself may be there from a copy.
    pub fn is_taken(&self, conversation: Uuid, nonce: Uuid, number: u64) -> Result<bool> {
        Ok(self
            .db
            .prepare_cached(
                "SELECT 1 FROM message WHERE conversation = ?1 AND number = ?2
                    AND id IS NOT (SELECT id FROM outbox WHERE nonce = ?3)",
            )?
            .exists(params![conversation, number, nonce])?)
    }

    /// The server took it, but this device was put back before it came to that entry.
    pub fn keep_missed(
        &self,
        conversation: &Conversation,
        nonce: Uuid,
        number: u64,
        now: i64,
    ) -> Result<()> {
        let entry = Entry {
            number,
            kind: EntryKind::Message,
            group_id: conversation.group_id,
            epoch: 0,
            from: Some(self.me.identity),
            nonce: Some(nonce),
            sent_at: now,
            data: vec![],
        };
        self.keep_sent(conversation, Some(nonce), &entry).map(drop)
    }

    pub fn members(&self, id: Uuid) -> Result<Vec<(Person, crate::Standing)>> {
        let (_, group) = self.open(id)?;
        people(&group)?
            .into_iter()
            .map(|person| {
                let standing = self.standing(id, &person)?;
                Ok((person, standing))
            })
            .collect()
    }
}

fn changed_event(entry: &Entry, changes: Changes) -> Event {
    Event::Changed {
        number: entry.number,
        sent_at: entry.sent_at,
        by: changes.by,
        added: changes.added.into_iter().map(|new| new.person).collect(),
        taken_out: changes.taken_out,
        gone: changes.by_proposal,
    }
}
