//! One conversation as it stands in the file, and its group.

use null9_call_keys::{direct::Kind, rules::CIPHERSUITE};
use openmls::prelude::{
    GroupId, MIXED_PLAINTEXT_WIRE_FORMAT_POLICY, MlsGroup, MlsGroupCreateConfig,
    MlsGroupJoinConfig, OpenMlsProvider as _,
};
use rusqlite::{OptionalExtension as _, params};
use uuid::Uuid;

use crate::{
    error::{Error, Result},
    store::{Change, read_kind},
};

/// Every message is filled up to a multiple of this, so that its length says little.
const PADDING: usize = 256;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum State {
    Open,
    /// This device could not use an entry. The server has to put it back.
    PutBack,
    /// The server broke a rule.
    NotPrivate,
    /// This device is not in the group: it left, was taken out, or was not added yet.
    Out,
}

impl State {
    pub(crate) fn text(self) -> &'static str {
        match self {
            Self::Open => "open",
            Self::PutBack => "put_back",
            Self::NotPrivate => "not_private",
            Self::Out => "out",
        }
    }
}

pub(crate) struct Conversation {
    pub id: Uuid,
    pub kind: Kind,
    pub group_id: Uuid,
    pub number: u64,
    pub state: State,
    pub stopped_at: u64,
    pub keys_at: Option<i64>,
    pub owes_keys: bool,
    pub owes_devices: bool,
    pub seen_at: Option<i64>,
    pub copied_to: u64,
}

pub(crate) fn mls_id(group_id: Uuid) -> GroupId {
    GroupId::from_slice(group_id.as_bytes())
}

pub(crate) fn join_config() -> MlsGroupJoinConfig {
    MlsGroupJoinConfig::builder()
        .wire_format_policy(MIXED_PLAINTEXT_WIRE_FORMAT_POLICY)
        .use_ratchet_tree_extension(true)
        .max_past_epochs(0)
        .padding_size(PADDING)
        .build()
}

pub(crate) fn create_config(call: null9_call_keys::Call) -> Result<MlsGroupCreateConfig> {
    Ok(MlsGroupCreateConfig::builder()
        .ciphersuite(CIPHERSUITE)
        .wire_format_policy(MIXED_PLAINTEXT_WIRE_FORMAT_POLICY)
        .use_ratchet_tree_extension(true)
        .max_past_epochs(0)
        .padding_size(PADDING)
        .with_group_context_extensions(call.settings()?)
        .build())
}

impl Change<'_> {
    pub fn find(&self, id: Uuid) -> Result<Option<Conversation>> {
        let found = self
            .db
            .prepare_cached(
                "SELECT kind, group_id, number, state, coalesce(stopped_at, 0), keys_at,
                        owes_keys, owes_devices, seen_at, copied_to
                 FROM conversation WHERE id = ?1",
            )?
            .query_row([id], |row| {
                let (kind, state): (String, String) = (row.get(0)?, row.get(3)?);
                let conversation = Conversation {
                    id,
                    kind: Kind::Group,
                    group_id: row.get(1)?,
                    number: row.get(2)?,
                    state: State::Out,
                    stopped_at: row.get(4)?,
                    keys_at: row.get(5)?,
                    owes_keys: row.get(6)?,
                    owes_devices: row.get(7)?,
                    seen_at: row.get(8)?,
                    copied_to: row.get(9)?,
                };
                Ok((kind, state, conversation))
            })
            .optional()?;
        let Some((kind, state, conversation)) = found else { return Ok(None) };
        let states = [State::Open, State::PutBack, State::NotPrivate, State::Out];
        let state = states.into_iter().find(|one| one.text() == state).ok_or(Error::Storage)?;
        Ok(Some(Conversation { kind: read_kind(&kind)?, state, ..conversation }))
    }

    pub fn conversation(&self, id: Uuid) -> Result<Conversation> {
        self.find(id)?.ok_or(Error::NotInConversation)
    }

    /// The conversation and its group, if this device can use them.
    pub fn open(&self, id: Uuid) -> Result<(Conversation, MlsGroup)> {
        let conversation = self.conversation(id)?;
        match conversation.state {
            State::Open => {}
            State::NotPrivate => return Err(Error::NotPrivate),
            State::PutBack | State::Out => return Err(Error::NotInConversation),
        }
        let group = self.group(conversation.group_id)?.ok_or(Error::Storage)?;
        Ok((conversation, group))
    }

    pub fn group(&self, group_id: Uuid) -> Result<Option<MlsGroup>> {
        Ok(MlsGroup::load(self.provider.storage(), &mls_id(group_id))?)
    }

    /// Forgets the secrets of a group, if there are any.
    pub fn delete_group(&self, group_id: Uuid) -> Result<()> {
        if let Some(mut group) = self.group(group_id)? {
            group.delete(self.provider.storage())?;
        }
        Ok(())
    }

    pub fn set_number(&self, id: Uuid, number: u64, seen_at: i64) -> Result<()> {
        self.db.execute(
            "UPDATE conversation SET number = ?2, seen_at = ?3 WHERE id = ?1",
            params![id, number, seen_at],
        )?;
        Ok(())
    }

    /// Stops using the group for good. `entry` is the one that could not be used.
    pub fn stop(&self, conversation: &Conversation, state: State, entry: u64) -> Result<()> {
        self.delete_group(conversation.group_id)?;
        self.db.execute(
            "UPDATE conversation SET state = ?2, stopped_at = ?3 WHERE id = ?1",
            params![conversation.id, state.text(), entry],
        )?;
        self.make_again(conversation.id)?;
        // What was meant for that group can't be done in the next one.
        self.db.execute(
            "DELETE FROM outbox WHERE conversation = ?1 AND what <> 'message'",
            [conversation.id],
        )?;
        Ok(())
    }

    pub fn try_again(&self, id: Uuid) -> Result<()> {
        self.db.execute(
            "UPDATE conversation SET state = 'put_back' WHERE id = ?1 AND state = 'not_private'",
            [id],
        )?;
        Ok(())
    }

    /// What was made for an epoch that is over has to be made again.
    pub fn make_again(&self, id: Uuid) -> Result<()> {
        self.db.execute(
            "UPDATE outbox SET data = NULL, epoch = NULL, welcome = NULL WHERE conversation = ?1",
            [id],
        )?;
        Ok(())
    }
}
