//! A game key that someone gives away, as a message to the winner. It goes only to devices
//! that the giver verified or agreed to, and it stays readable only where the winner is. See
//! "Giving away a key" in `docs/direct-messages.md`.

use null9_call_keys::{Person, direct::Kind};
use openmls::prelude::MlsGroup;
use rusqlite::OptionalExtension;
use uuid::Uuid;

use crate::{
    content::{self, Content, DeviceKey, Prize, Text},
    error::{Error, Result},
    store::Change,
    trust::{Standing, people},
};

type Rule = null9_call_keys::Error;

/// Where the devices stand that the giver agreed to, for as long as the key waits here.
fn agreed(message: Uuid) -> String {
    format!("prize:{message}")
}

/// Where the messages with a key stand that came to a conversation, until the giver is told.
fn came(conversation: Uuid) -> String {
    format!("prizes:{conversation}")
}

/// Where the message with the key of a giveaway stands, as conversation and message. The app
/// reads it for the card in the channel.
fn won(giveaway: Uuid) -> String {
    format!("won:{giveaway}")
}

fn giveaway_of(content: &[u8]) -> Option<Uuid> {
    match content::open(content).content {
        Some(Content::Text(Text { prize: Some(Prize { giveaway, key: Some(_), .. }), .. })) => {
            Some(giveaway)
        }
        _ => None,
    }
}

impl Change<'_> {
    /// Puts a key into the outbox, for the other person of a pair. `agreed` are the devices
    /// that the giver wants to send it to though they never compared codes with them.
    pub fn give(
        &self,
        id: Uuid,
        message: Uuid,
        prize: &Prize,
        agreed: &[DeviceKey],
        now: i64,
    ) -> Result<()> {
        if !matches!(self.conversation(id)?.kind, Kind::Pair(..)) || prize.key.is_none() {
            return Err(Rule::NotAllowed.into());
        }
        let waits = self.outgoing(id)?.iter().any(|one| one.id == message);
        if waits || self.message(id, message)?.is_some() {
            return Ok(());
        }
        self.check_someone_there(id)?;
        let text =
            Text { body: Some(prize.without_it()), prize: Some(prize.clone()), ..Text::default() };
        let made = self.write(id, &Content::Text(text), now)?;
        self.db.execute("UPDATE outbox SET id = ?2 WHERE id = ?1", [made, message])?;
        self.agree(message, agreed)
    }

    /// The giver agreed to these devices, so a key that was held back can go.
    pub fn give_anyway(&self, id: Uuid, message: Uuid, devices: &[DeviceKey]) -> Result<()> {
        self.agree(message, devices)?;
        self.retry(id, message)
    }

    /// The server did not take what has this nonce, but may take it later. A key must not wait
    /// for that, because the giver may have given it to someone else by then.
    pub fn hold_prize(&self, id: Uuid, nonce: Uuid) -> Result<()> {
        let plan: Option<String> = self
            .db
            .query_row(
                "SELECT plan FROM outbox
                 WHERE conversation = ?1 AND nonce = ?2 AND what = 'message'",
                [id, nonce],
                |row| row.get(0),
            )
            .optional()?;
        match plan.map(|plan| serde_json::from_str(&plan)) {
            Some(Ok(Content::Text(Text { prize: Some(_), .. }))) => self.refused(id, nonce),
            _ => Ok(()),
        }
    }

    fn agree(&self, message: Uuid, devices: &[DeviceKey]) -> Result<()> {
        self.set_note(&agreed(message), Some(&serde_json::to_string(devices)?))
    }

    pub fn forget_agreed(&self, message: Uuid) -> Result<()> {
        self.set_note(&agreed(message), None)
    }

    /// Whether this key may not be sealed for everyone who is in the group now.
    pub fn is_not_for_all(&self, id: Uuid, group: &MlsGroup, message: Uuid) -> Result<bool> {
        let agreed: Vec<DeviceKey> = match self.note(&agreed(message))? {
            Some(text) => serde_json::from_str(&text)?,
            None => vec![],
        };
        let others: Vec<Person> =
            people(group)?.into_iter().filter(|person| !self.is_me(person.identity.user)).collect();
        for other in &others {
            if self.standing(id, other)? != Standing::Verified
                && !agreed.iter().any(|key| key.0 == other.device_key)
            {
                return Ok(true);
            }
        }
        // For nobody it would be lost.
        Ok(others.is_empty())
    }

    /// Whether the other person's app said that it has the key of this message.
    pub fn has_got(&self, id: Uuid, message: Uuid) -> Result<bool> {
        Ok(self
            .db
            .prepare_cached(
                "SELECT 1 FROM message WHERE conversation = ?1 AND about = ?2 AND user <> ?3
                    AND kind = 'got' AND doubtful = 0",
            )?
            .exists([id, message, self.me.identity.user])?)
    }

    /// Notes that a key came here, so that the giver can be told. Looking for that in the
    /// whole history would take long.
    pub fn note_prize(&self, id: Uuid, message: Uuid, content: &[u8]) -> Result<()> {
        // Most messages have none, so only what may have one is opened.
        if !content.windows(7).any(|part| part == b"\"prize\"") {
            return Ok(());
        }
        let Some(giveaway) = giveaway_of(content) else { return Ok(()) };
        self.set_note(&won(giveaway), Some(&format!("{id} {message}")))?;
        let mut all = self.noted_prizes(id)?;
        if !all.contains(&message) {
            all.push(message);
            self.set_note(&came(id), Some(&serde_json::to_string(&all)?))?;
        }
        Ok(())
    }

    fn noted_prizes(&self, id: Uuid) -> Result<Vec<Uuid>> {
        Ok(match self.note(&came(id))? {
            Some(text) => serde_json::from_str(&text)?,
            None => vec![],
        })
    }

    fn forget_noted(&self, id: Uuid) -> Result<()> {
        self.set_note(&came(id), None)
    }

    /// For when the whole conversation goes.
    pub fn forget_prizes(&self, id: Uuid) -> Result<()> {
        self.db.execute(
            "DELETE FROM note WHERE name LIKE 'won:%' AND text LIKE ?1 || ' %'",
            [id.to_string()],
        )?;
        self.forget_noted(id)
    }

    /// Tells the giver of every key that came here that it did. Returns how many were new.
    pub fn say_got(&self, id: Uuid, now: i64) -> Result<usize> {
        let mut new = 0;
        for of in self.noted_prizes(id)? {
            // Another device of this person may have said it, or the giver deleted it.
            let is_open = self
                .db
                .prepare_cached(
                    "SELECT 1 FROM message WHERE conversation = ?1 AND id = ?2
                        AND content IS NOT NULL
                        AND NOT EXISTS (SELECT 1 FROM message WHERE conversation = ?1
                            AND about = ?2 AND user = ?3 AND kind = 'got')",
                )?
                .exists([id, of, self.me.identity.user])?;
            if is_open {
                self.write(id, &Content::Got { of }, now)?;
                new += 1;
            }
        }
        self.forget_noted(id)?;
        Ok(new)
    }

    fn check_someone_there(&self, id: Uuid) -> Result<()> {
        let (_, group) = self.open(id)?;
        let is_there = people(&group)?.iter().any(|one| !self.is_me(one.identity.user));
        if is_there { Ok(()) } else { Err(Error::NotInConversation) }
    }
}
