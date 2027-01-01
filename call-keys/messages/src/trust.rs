//! Whose a device is, and who says so. The rules are in `docs/direct-messages.md`, under
//! "Your own devices" and "What stops the server from adding a device".

use null9_call_keys::{Identity, Person, codes, direct::Kind};
use openmls::prelude::{MlsGroup, OpenMlsProvider as _};
use rusqlite::{OptionalExtension as _, params};
use uuid::Uuid;
use zeroize::Zeroizing;

use crate::{
    content::{Content, DeviceKey},
    conversation::Conversation,
    error::{Error, Result},
    store::Change,
};

const PERSON_LABEL: &str = "null9 direct person code v1";
const OWN_LABEL: &str = "null9 own device code v1";

/// How this app sees a device in a conversation. Never show one of them as another.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Standing {
    /// This person compared codes with that very device.
    Verified,
    /// Another device of the same person vouched for it.
    Confirmed,
    /// It was there from the start, and nobody compared codes.
    NotCompared,
    /// Nobody vouched for it, and the person chose to send anyway.
    Allowed,
    /// Nobody vouched for it, so nothing is sent. With `only_codes`, "Send anyway" is no
    /// choice, because the person verified this user before.
    Unvouched { only_codes: bool },
    /// This device, or another one that the person approved.
    Own,
    /// This person left or was taken out, and was back when this device came into a new group. It
    /// can't know whether a member added them, so nothing is sent. Also for a verified device.
    Returned,
    /// Under this person's own name, and not approved. Nothing is sent.
    OwnUnknown,
}

impl Standing {
    /// Whether nothing may be sent while such a device is there.
    pub fn holds_back(self) -> bool {
        matches!(self, Self::Unvouched { .. } | Self::Returned | Self::OwnUnknown)
    }
}

impl Change<'_> {
    fn has(&self, question: &str, values: impl rusqlite::Params) -> Result<bool> {
        Ok(self.db.prepare_cached(question)?.exists(values)?)
    }

    pub fn is_me(&self, user: Uuid) -> bool {
        user == self.me.identity.user
    }

    fn is_verified(&self, user: Uuid, key: &[u8]) -> Result<bool> {
        self.has("SELECT 1 FROM verified WHERE user = ?1 AND key = ?2", params![user, key])
    }

    fn is_anyone_verified(&self, user: Uuid) -> Result<bool> {
        self.has("SELECT 1 FROM verified WHERE user = ?1", [user])
    }

    pub fn is_revoked(&self, user: Uuid, key: &[u8]) -> Result<bool> {
        self.has("SELECT 1 FROM revoked WHERE user = ?1 AND key = ?2", params![user, key])
    }

    /// Whether another device's word about a device counts for everything.
    fn is_strong(&self, user: Uuid, key: &[u8]) -> Result<bool> {
        if self.is_me(user) && key == self.me.device_key {
            return Ok(true);
        }
        Ok(self.is_verified(user, key)?
            || self.has(
                "SELECT 1 FROM confirmed WHERE user = ?1 AND key = ?2 AND strong = 1",
                params![user, key],
            )?)
    }

    /// Whether a device's word counts for someone whom this person never verified. A device
    /// that nobody vouched for anywhere vouches for nobody.
    fn is_weak(&self, user: Uuid, key: &[u8]) -> Result<bool> {
        if self.is_revoked(user, key)? {
            return Ok(false);
        }
        Ok(self.has("SELECT 1 FROM confirmed WHERE user = ?1 AND key = ?2", params![user, key])?
            || (self.has(
                "SELECT 1 FROM device WHERE user = ?1 AND key = ?2 AND state = 'start'",
                params![user, key],
            )? && !self.has(
                "SELECT 1 FROM device WHERE user = ?1 AND key = ?2 AND state <> 'start'",
                params![user, key],
            )?))
    }

    /// Whether the person approved this one of their own devices.
    pub fn is_own(&self, key: &[u8]) -> Result<bool> {
        self.is_strong(self.me.identity.user, key)
    }

    /// Whether this device may change the own group.
    pub fn am_approved(&self) -> Result<bool> {
        self.has("SELECT 1 FROM owner WHERE approved = 1", [])
    }

    pub fn set_approved(&self, approved: bool) -> Result<()> {
        self.db.execute("UPDATE owner SET approved = ?1", [approved])?;
        Ok(())
    }

    /// This device is no longer approved, whoever said so before.
    pub fn wait_for_approval(&self) -> Result<()> {
        self.db.execute(
            "DELETE FROM claim WHERE user = ?1 AND key = ?2",
            params![self.me.identity.user, self.me.device_key],
        )?;
        self.set_approved(false)
    }

    pub fn standing(&self, conversation: Uuid, person: &Person) -> Result<Standing> {
        let (user, key) = (person.identity.user, person.device_key.as_slice());
        if self.is_me(user) {
            return Ok(if self.is_own(key)? { Standing::Own } else { Standing::OwnUnknown });
        }
        // It is about the person, so knowing the device doesn't help.
        if self.is_back(conversation, user)? {
            return Ok(Standing::Returned);
        }
        if self.is_verified(user, key)? {
            return Ok(Standing::Verified);
        }
        let state: Option<String> = self
            .db
            .prepare_cached(
                "SELECT state FROM device WHERE conversation = ?1 AND user = ?2 AND key = ?3",
            )?
            .query_row(params![conversation, user, key], |row| row.get(0))
            .optional()?;
        if state.as_deref() == Some("allowed") {
            return Ok(Standing::Allowed);
        }
        let only_codes = self.is_anyone_verified(user)?;
        let unvouched = Standing::Unvouched { only_codes };
        if self.is_revoked(user, key)? {
            return Ok(unvouched);
        }
        let confirmed: Option<bool> = self
            .db
            .prepare_cached("SELECT strong FROM confirmed WHERE user = ?1 AND key = ?2")?
            .query_row(params![user, key], |row| row.get(0))
            .optional()?;
        if confirmed.is_some_and(|strong| strong || !only_codes) {
            return Ok(Standing::Confirmed);
        }
        Ok(if state.as_deref() == Some("start") { Standing::NotCompared } else { unvouched })
    }

    /// Whether a device in this conversation holds back sending.
    pub fn is_held(&self, conversation: Uuid, group: &MlsGroup) -> Result<bool> {
        for person in people(group)? {
            if self.standing(conversation, &person)?.holds_back() {
                return Ok(true);
            }
        }
        Ok(false)
    }

    /// Notes who is in the conversation now, and decides about those who were never there.
    pub fn note_members(&self, conversation: Uuid, group: &MlsGroup) -> Result<()> {
        let there = people(group)?;
        let mut known = Vec::new();
        for person in &there {
            known.push(self.has(
                "SELECT 1 FROM device WHERE conversation = ?1 AND user = ?2",
                params![conversation, person.identity.user],
            )?);
        }
        self.db.execute("UPDATE device SET here = 0 WHERE conversation = ?1", [conversation])?;
        for (person, known) in there.iter().zip(known) {
            let Identity { user, session } = person.identity;
            let key = &person.device_key;
            let suspect = known
                || (self.is_anyone_verified(user)? && !self.is_strong(user, key)?)
                || self.is_revoked(user, key)?
                || self.has(
                    "SELECT 1 FROM device WHERE user = ?1 AND key = ?2 AND state = 'unvouched'",
                    params![user, key],
                )?;
            let state = if suspect { "unvouched" } else { "start" };
            self.db.execute(
                "INSERT INTO device (conversation, user, key, session, state, here)
                 VALUES (?1, ?2, ?3, ?4, ?5, 1)
                 ON CONFLICT DO UPDATE SET session = excluded.session, here = 1",
                params![conversation, user, key, session, state],
            )?;
        }
        // Whoever is out again is decided about.
        self.db.execute(
            "DELETE FROM returned WHERE conversation = ?1 AND user NOT IN
                (SELECT user FROM device WHERE conversation = ?1 AND here = 1)",
            [conversation],
        )?;
        Ok(())
    }

    /// Notes everyone in a new group who had left before. Call it before
    /// [`Change::note_members`], which forgets who was there.
    pub fn note_returned(&self, conversation: Uuid, group: &MlsGroup) -> Result<()> {
        for person in people(group)? {
            let user = person.identity.user;
            if !self.is_me(user) && self.has_left(conversation, user)? {
                self.set_returned(conversation, user)?;
            }
        }
        Ok(())
    }

    pub fn set_returned(&self, conversation: Uuid, user: Uuid) -> Result<()> {
        self.db.execute(
            "INSERT OR IGNORE INTO returned (conversation, user) VALUES (?1, ?2)",
            params![conversation, user],
        )?;
        Ok(())
    }

    pub fn forget_returned(&self, conversation: Uuid, user: Uuid) -> Result<()> {
        self.db.execute(
            "DELETE FROM returned WHERE conversation = ?1 AND user = ?2",
            params![conversation, user],
        )?;
        Ok(())
    }

    /// Whether this person had left, and the person has not decided yet about their being
    /// there again.
    pub fn is_back(&self, conversation: Uuid, user: Uuid) -> Result<bool> {
        self.has(
            "SELECT 1 FROM returned WHERE conversation = ?1 AND user = ?2",
            params![conversation, user],
        )
    }

    /// Whether this device was in none of the groups of the conversation.
    pub fn was_never_in(&self, conversation: Uuid) -> Result<bool> {
        Ok(!self.has("SELECT 1 FROM device WHERE conversation = ?1", [conversation])?)
    }

    /// Whether this person was in the last group of the conversation.
    pub fn was_here(&self, conversation: Uuid, user: Uuid) -> Result<bool> {
        self.has(
            "SELECT 1 FROM device WHERE conversation = ?1 AND user = ?2 AND here = 1",
            params![conversation, user],
        )
    }

    /// Notes that one device of a person vouched for another, and what follows from it.
    pub fn claim(&self, user: Uuid, by: &[u8], key: &[u8]) -> Result<()> {
        if by != key {
            self.db.execute(
                "INSERT OR IGNORE INTO claim (user, by_key, key) VALUES (?1, ?2, ?3)",
                params![user, by, key],
            )?;
        }
        self.settle(user)
    }

    /// Follows the word of every device that counts, until nothing more comes of it.
    pub fn settle(&self, user: Uuid) -> Result<()> {
        let mut found = self.db.prepare_cached("SELECT by_key, key FROM claim WHERE user = ?1")?;
        let claims: Vec<(Vec<u8>, Vec<u8>)> = found
            .query_map([user], |row| Ok((row.get(0)?, row.get(1)?)))?
            .collect::<rusqlite::Result<_>>()?;
        loop {
            let mut changed = 0;
            for (by, key) in &claims {
                let strong = self.is_strong(user, by)?;
                // For one's own devices, only what goes back to a compared code counts.
                if !strong && (self.is_me(user) || !self.is_weak(user, by)?) {
                    continue;
                }
                if self.is_me(user) && *key == self.me.device_key {
                    changed +=
                        self.db.execute("UPDATE owner SET approved = 1 WHERE approved = 0", [])?;
                    continue;
                }
                // Claims from before it was revoked are gone, so this one is newer.
                changed += self.db.execute(
                    "DELETE FROM revoked WHERE user = ?1 AND key = ?2",
                    params![user, key],
                )?;
                changed += self.db.execute(
                    "INSERT INTO confirmed (user, key, strong) VALUES (?1, ?2, ?3)
                     ON CONFLICT DO UPDATE SET strong = 1 WHERE strong < excluded.strong",
                    params![user, key, strong],
                )?;
            }
            if changed == 0 {
                return Ok(());
            }
        }
    }

    /// The person's own devices that count only because this one approved them.
    pub fn approved_only_by(&self, key: &[u8]) -> Result<Vec<Vec<u8>>> {
        let mut found = self.db.prepare(
            "SELECT key FROM claim AS one WHERE user = ?1 AND by_key = ?2 AND key <> ?3
             AND NOT EXISTS (SELECT 1 FROM claim WHERE user = ?1 AND key = one.key
                AND by_key <> ?2)
             AND NOT EXISTS (SELECT 1 FROM verified WHERE user = ?1 AND key = one.key)",
        )?;
        let me = self.me;
        let keys = found
            .query_map(params![me.identity.user, key, me.device_key], |row| row.get(0))?
            .collect::<rusqlite::Result<_>>()?;
        Ok(keys)
    }

    /// Forgets that this app knew or verified a key.
    pub fn distrust(&self, user: Uuid, key: &[u8]) -> Result<()> {
        if self.is_me(user) && key == self.me.device_key {
            return self.wait_for_approval();
        }
        for forget in [
            "DELETE FROM verified WHERE user = ?1 AND key = ?2",
            "DELETE FROM confirmed WHERE user = ?1 AND key = ?2",
            "DELETE FROM claim WHERE user = ?1 AND key = ?2",
            // What it said counts only if that was settled before.
            "DELETE FROM claim WHERE user = ?1 AND by_key = ?2",
            "UPDATE device SET state = 'unvouched' WHERE user = ?1 AND key = ?2",
            "INSERT OR IGNORE INTO revoked (user, key) VALUES (?1, ?2)",
        ] {
            self.db.execute(forget, params![user, key])?;
        }
        Ok(())
    }

    /// The person compared the codes, and they were the same.
    pub fn verify(&self, user: Uuid, key: &[u8]) -> Result<()> {
        self.db.execute("DELETE FROM revoked WHERE user = ?1 AND key = ?2", params![user, key])?;
        self.db.execute(
            "INSERT OR IGNORE INTO verified (user, key) VALUES (?1, ?2)",
            params![user, key],
        )?;
        self.settle(user)
    }

    /// The person chose to send anyway, which only helps where nobody was verified, or to let
    /// someone stay who is back.
    pub fn allow(&self, conversation: Uuid, person: &Person) -> Result<()> {
        match self.standing(conversation, person)? {
            // Whether their devices are theirs is another question.
            Standing::Returned => {
                return self.forget_returned(conversation, person.identity.user);
            }
            Standing::Unvouched { only_codes: false } => {}
            standing if standing.holds_back() => return Err(Error::OnlyCodes),
            _ => return Ok(()),
        }
        self.db.execute(
            "UPDATE device SET state = 'allowed'
             WHERE conversation = ?1 AND user = ?2 AND key = ?3",
            params![conversation, person.identity.user, person.device_key],
        )?;
        Ok(())
    }

    /// Takes what the app knows from calls.
    pub fn set_verified(&self, all: &[(Uuid, Vec<u8>)]) -> Result<()> {
        // One's own devices are approved here only.
        let me = self.me.identity.user;
        self.db.execute("DELETE FROM verified WHERE user <> ?1", [me])?;
        for (user, key) in all {
            if *user != me && !self.is_revoked(*user, key)? {
                self.verify(*user, key)?;
            }
        }
        Ok(())
    }

    /// Takes what a message says about devices. Counts only for the author's own person.
    pub fn hear(
        &self,
        conversation: &Conversation,
        group: &MlsGroup,
        author: &Person,
        content: &Content,
    ) -> Result<()> {
        let user = author.identity.user;
        match content {
            Content::DeviceApproved { user_id, device_key, .. }
                if matches!(conversation.kind, Kind::Own(_)) && *user_id == user =>
            {
                self.claim(user, &author.device_key, &device_key.0)
            }
            // One's own devices say that in the own conversation.
            Content::MyDevices { device_keys } if !self.is_me(user) => {
                let theirs: Vec<_> = people(group)?
                    .into_iter()
                    .filter(|person| person.identity.user == user)
                    .map(|person| DeviceKey(person.device_key))
                    .collect();
                for key in device_keys.iter().filter(|key| theirs.contains(key)) {
                    self.claim(user, &author.device_key, &key.0)?;
                }
                Ok(())
            }
            // About one's own devices only what stands in the own line counts. There it comes
            // behind everything that the device still did rightly.
            Content::DeviceRevoked { device_keys }
                if !self.is_me(user) || matches!(conversation.kind, Kind::Own(_)) =>
            {
                device_keys.iter().try_for_each(|key| self.distrust(user, &key.0))
            }
            _ => Ok(()),
        }
    }
}

/// Everyone in a group, in order of their place in it.
pub(crate) fn people(group: &MlsGroup) -> Result<Vec<Person>> {
    group
        .members()
        .map(|member| {
            Ok(Person {
                identity: Identity::from_credential(&member.credential)?,
                device_key: member.signature_key,
            })
        })
        .collect()
}

impl Change<'_> {
    /// The device with this name, if it is in the group now.
    pub fn member(&self, group: &MlsGroup, identity: Identity) -> Result<Person> {
        people(group)?
            .into_iter()
            .find(|person| person.identity == identity && identity != self.me.identity)
            .ok_or(Error::Rule(null9_call_keys::Error::NotInGroup))
    }

    /// Twelve groups of five digits, the same on both devices only if each has the other's
    /// true name and key.
    pub fn code(&self, group: &MlsGroup, other: Identity) -> Result<[u32; 12]> {
        let other = self.member(group, other)?;
        let label = if self.is_me(other.identity.user) { OWN_LABEL } else { PERSON_LABEL };
        let context = codes::context(self.me, &other);
        let secret = group
            .export_secret(self.provider.crypto(), label, &context, 60)
            .map_err(|_| Error::Internal)?;
        let mut bytes = Zeroizing::new([0; 60]);
        bytes.copy_from_slice(secret.as_slice());
        Ok(codes::digits(&bytes))
    }
}
