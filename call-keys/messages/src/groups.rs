//! Making groups and commits, and joining with a welcome.

use null9_call_keys::{
    Call, Identity,
    direct::{Kind, check_commit, check_key_package},
    rules::{MAX_MESSAGE, check_leaf, check_members, read},
};
use openmls::prelude::{
    KeyPackage, LeafNodeIndex, MlsGroup, MlsMessageBodyIn, MlsMessageOut, OpenMlsProvider as _,
    Proposal, StagedWelcome, tls_codec::Serialize as _,
};
use rusqlite::params;
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::{
    conversation::{Conversation, State, create_config, join_config},
    error::{Error, Result},
    store::{Change, kind_text, read_kind},
};

type Rule = null9_call_keys::Error;

/// A device that the server names, and the key package that it gave out for it.
#[derive(Clone, PartialEq, Eq)]
pub struct Offered {
    pub identity: Identity,
    pub key_package: Vec<u8>,
}

/// A group for `POST /conversations` and the others that start one. `nonce` goes with it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct NewGroup {
    pub nonce: Uuid,
    pub group_id: Uuid,
    pub group_info: Vec<u8>,
    pub commit: Option<Vec<u8>>,
    pub welcome: Option<Vec<u8>>,
}

/// The welcome, and what the server says it leads to.
pub struct Joining {
    pub call: Call,
    pub epoch: u64,
    pub confirmation_tag: Vec<u8>,
    pub message: Vec<u8>,
    /// The entry of the commit that added this device.
    pub number: u64,
}

/// What a commit is to do, next to the proposals that are open.
#[derive(Clone, Default, Serialize, Deserialize)]
pub(crate) struct Plan {
    /// Key packages, with the names that the server gave them.
    #[serde(default)]
    pub add: Vec<(String, Vec<u8>)>,
    /// One's own other devices.
    #[serde(default)]
    pub remove: Vec<Uuid>,
    /// Someone else, with all their devices.
    #[serde(default)]
    pub take_out: Option<Uuid>,
}

pub(crate) struct Made {
    pub commit: Vec<u8>,
    pub welcome: Option<Vec<u8>>,
    pub taken_out: Vec<Uuid>,
}

pub(crate) fn bytes(message: &MlsMessageOut) -> Result<Vec<u8>> {
    message.tls_serialize_detached().map_err(|_| Error::Internal)
}

/// Whom the open proposals remove.
pub(crate) fn leaving(group: &MlsGroup) -> Vec<LeafNodeIndex> {
    let removed = |proposal: &openmls::prelude::QueuedProposal| match proposal.proposal() {
        Proposal::Remove(remove) => Some(remove.removed()),
        _ => None,
    };
    group.pending_proposals().filter_map(removed).collect()
}

impl Change<'_> {
    /// Checks a device that is to be added: its signature, its name, and that this app may
    /// add it at all.
    pub fn check_offer(&self, kind: Kind, offered: &Offered) -> Result<KeyPackage> {
        let user = offered.identity.user;
        let package =
            check_key_package(self.provider.crypto(), offered.identity, &offered.key_package)?;
        if !kind.may_hold(user) {
            return Err(Rule::NotAllowed.into());
        }
        let key = package.leaf_node().signature_key().as_slice();
        // The own group is where a device waits to be approved. It gets nowhere else before.
        let is_own = user == self.me.identity.user;
        if is_own && !matches!(kind, Kind::Own(_)) && !self.is_own(key)? {
            return Err(Error::NotApproved);
        }
        Ok(package)
    }

    /// Makes a group with everyone in it. The server has to take it before anything else
    /// happens, see [`Change::started`].
    pub fn start(&self, kind: Kind, offered: &[Offered], server_key: [u8; 32]) -> Result<NewGroup> {
        if !kind.may_hold(self.me.identity.user) {
            return Err(Rule::NotAllowed.into());
        }
        let packages: Vec<_> =
            offered.iter().map(|one| self.check_offer(kind, one)).collect::<Result<_>>()?;
        let call = Call { group_id: Uuid::new_v4(), server_key };
        let mut group = MlsGroup::new_with_group_id(
            &self.provider,
            self.signer,
            &create_config(call)?,
            call.mls_group_id(),
            self.own_credential(),
        )
        .map_err(|_| Error::Internal)?;
        let info = group
            .export_group_info(self.provider.crypto(), self.signer, true)
            .map_err(|_| Error::Internal)?;
        let made = if packages.is_empty() {
            None
        } else {
            Some(self.make_commit(kind, &mut group, packages, vec![], vec![])?)
        };
        let (commit, welcome) = made.map_or((None, None), |made| (Some(made.commit), made.welcome));
        let new = NewGroup {
            nonce: Uuid::new_v4(),
            group_id: call.group_id,
            group_info: bytes(&info)?,
            commit,
            welcome,
        };
        self.db.execute(
            "INSERT INTO starting (nonce, group_id, kind, info, commit_message, welcome)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
            params![
                new.nonce,
                new.group_id,
                kind_text(kind),
                new.group_info,
                new.commit,
                new.welcome
            ],
        )?;
        Ok(new)
    }

    /// Makes a new group for a conversation whose group is lost. Only people from its last
    /// group come along, so that a server can't bring back someone who left. One that was
    /// restored from a backup may offer them.
    pub fn start_again(
        &self,
        id: Uuid,
        offered: &[Offered],
        server_key: [u8; 32],
    ) -> Result<NewGroup> {
        let conversation = self.conversation(id)?;
        match conversation.state {
            State::Open | State::PutBack => {}
            State::NotPrivate => return Err(Error::NotPrivate),
            // It came with a copy, and this device was never there. So it has no list of people
            // to compare, like for a conversation that it never heard of. But the copy may say
            // who had left.
            State::Out if self.was_never_in(id)? => {
                let mut not_gone = Vec::with_capacity(offered.len());
                for one in offered {
                    if !self.has_left(id, one.identity.user)? {
                        not_gone.push(one.clone());
                    }
                }
                return self.start(conversation.kind, &not_gone, server_key);
            }
            State::Out => return Err(Error::NotInConversation),
        }
        if matches!(conversation.kind, Kind::Own(_)) && !self.am_approved()? {
            return Err(Error::NotApproved);
        }
        let mut still_here = Vec::with_capacity(offered.len());
        for one in offered {
            let user = one.identity.user;
            if self.was_here(id, user)? && !self.is_back(id, user)? {
                still_here.push(one.clone());
            }
        }
        self.start(conversation.kind, &still_here, server_key)
    }

    /// The groups that the server has not answered for yet.
    pub fn unanswered(&self) -> Result<Vec<NewGroup>> {
        let mut found = self.db.prepare(
            "SELECT nonce, group_id, info, commit_message, welcome FROM starting ORDER BY rowid",
        )?;
        let all = found.query_map([], |row| {
            Ok(NewGroup {
                nonce: row.get(0)?,
                group_id: row.get(1)?,
                group_info: row.get(2)?,
                commit: row.get(3)?,
                welcome: row.get(4)?,
            })
        })?;
        Ok(all.collect::<rusqlite::Result<_>>()?)
    }

    /// Forgets a new group that never came to be.
    pub fn never_started(&self, nonce: Uuid) -> Result<()> {
        let new = self.unanswered()?.into_iter().find(|new| new.nonce == nonce);
        let Some(NewGroup { group_id, .. }) = new else { return Ok(()) };
        self.db.execute("DELETE FROM starting WHERE nonce = ?1", [nonce])?;
        self.delete_group(group_id)
    }

    /// Takes the server's answer: which conversation it is, which group it has now, and the
    /// last number before this group.
    pub fn started(
        &self,
        nonce: Uuid,
        id: Uuid,
        group_id: Uuid,
        before: u64,
        now: i64,
    ) -> Result<()> {
        let new = self.unanswered()?.into_iter().find(|new| new.nonce == nonce);
        let Some(NewGroup { group_id: ours, commit, welcome, .. }) = new else { return Ok(()) };
        let kind: String =
            self.db.query_row("SELECT kind FROM starting WHERE nonce = ?1", [nonce], |row| {
                row.get(0)
            })?;
        self.db.execute("DELETE FROM starting WHERE nonce = ?1", [nonce])?;
        if ours != group_id {
            // Someone was faster, and the server ignored this one.
            return self.delete_group(ours);
        }
        let kind = read_kind(&kind)?;
        self.enter(id, kind, group_id, before, before, now)?;
        if matches!(kind, Kind::Own(_)) {
            // The server lets only the first device or an approved one start it.
            self.set_approved(true)?;
        }
        if let Some(commit) = commit {
            // Everyone is there once it comes back in the line.
            self.db.execute(
                "INSERT INTO outbox (conversation, nonce, what, plan, data, epoch, welcome)
                 VALUES (?1, ?2, 'commit', '{}', ?3, 0, ?4)",
                params![id, nonce, commit, welcome],
            )?;
            return Ok(());
        }
        self.note_members(id, &self.group(group_id)?.ok_or(Error::Storage)?)
    }

    /// Puts a conversation at the start of a group that this device is in. It has nothing of
    /// what came after its own last entry, up to `missed`.
    fn enter(
        &self,
        id: Uuid,
        kind: Kind,
        group_id: Uuid,
        number: u64,
        missed: u64,
        now: i64,
    ) -> Result<()> {
        let before = self.find(id)?;
        if let Some(before) = &before {
            if kind_text(before.kind) != kind_text(kind) {
                return Err(Rule::NotAllowed.into());
            }
            if before.group_id != group_id {
                self.delete_group(before.group_id)?;
            }
        }
        self.db.execute(
            "INSERT INTO conversation (id, kind, group_id, number, state)
             VALUES (?1, ?2, ?3, ?4, 'open')
             ON CONFLICT DO UPDATE SET group_id = excluded.group_id, number = excluded.number,
                state = 'open', stopped_at = NULL, keys_at = NULL, owes_keys = 0,
                owes_devices = 0",
            params![id, kind_text(kind), group_id, number],
        )?;
        self.db
            .execute("DELETE FROM outbox WHERE conversation = ?1 AND what <> 'message'", [id])?;
        self.make_again(id)?;
        self.forget_news_behind(id, number)?;
        // What was sent in between is not to be seen here, so no count can be compared.
        self.db.execute("DELETE FROM counted WHERE conversation = ?1", [id])?;
        self.db.execute(
            "UPDATE conversation SET from_the_start = ?2 WHERE id = ?1",
            params![id, missed == 0],
        )?;
        self.tell_entering(before.as_ref(), id, kind, missed, now)
    }

    /// Joins with a welcome, and checks that it leads where the server says. Returns who made
    /// the welcome, which the signature proves.
    pub fn join(&self, id: Uuid, kind: Kind, joining: &Joining, now: i64) -> Result<Identity> {
        let before = self.find(id)?;
        if let Some(before) = &before {
            if before.state == State::NotPrivate {
                return Err(Error::NotPrivate);
            }
            if joining.number <= before.number {
                return Err(Rule::WrongGroup.into());
            }
            // Its keys have to go first, because this may be the same group again.
            self.delete_group(before.group_id)?;
        }
        let MlsMessageBodyIn::Welcome(message) = read(&joining.message, MAX_MESSAGE)? else {
            return Err(Rule::Invalid.into());
        };
        // Members keep the lifetime of their key package until they first write, so it may
        // have run out by now.
        let builder = StagedWelcome::build_from_welcome(&self.provider, &join_config(), message)
            .map_err(|_| Rule::Invalid)?
            .skip_lifetime_validation();
        let own_package = builder
            .processed_welcome()
            .own_key_package()
            .map(|package| Ok((package.hash_ref(self.provider.crypto())?, package.last_resort())))
            .transpose()
            .map_err(|_: openmls::prelude::LibraryError| Error::Internal)?
            .ok_or(Rule::Invalid)?;
        let staged = builder.build().map_err(|_| Rule::Invalid)?;
        joining.call.check_group(staged.group_context())?;
        let maker = staged.welcome_sender().map_err(|_| Rule::Invalid)?.credential().clone();
        let maker = Identity::from_credential(&maker)?;
        check_members(staged.members(), std::iter::empty())?;
        let group = staged.into_group(&self.provider).map_err(|_| Rule::Invalid)?;
        let tag = group.confirmation_tag().tls_serialize_detached().map_err(|_| Error::Internal)?;
        if group.epoch().as_u64() != joining.epoch || tag != joining.confirmation_tag {
            return Err(Rule::WrongGroup.into());
        }
        for member in group.members() {
            if !kind.may_hold(Identity::from_credential(&member.credential)?.user) {
                return Err(Rule::NotAllowed.into());
            }
            check_leaf(group.public_group().leaf(member.index).ok_or(Rule::NotInGroup)?)?;
        }
        let own = group.own_leaf_node().ok_or(Rule::NotInGroup)?;
        if *own.credential() != self.me.identity.credential()
            || own.signature_key().as_slice() != self.me.device_key
        {
            return Err(Rule::NotInGroup.into());
        }
        let (name, last_resort) = own_package;
        if !last_resort {
            self.forget_package(&name)?;
        }

        if matches!(kind, Kind::Own(_)) && before.is_none() {
            // Another own group than before, where this device waits like any new one.
            self.wait_for_approval()?;
        }
        let missed = joining.number.saturating_sub(1);
        self.enter(id, kind, joining.call.group_id, joining.number, missed, now)?;
        self.db.execute(
            "UPDATE conversation SET owes_keys = ?2, owes_devices = ?3 WHERE id = ?1",
            params![id, last_resort, !matches!(kind, Kind::Own(_))],
        )?;
        if kind == Kind::Group {
            // It may have been made by the very person who was taken out.
            self.note_returned(id, &group)?;
        }
        self.note_members(id, &group)?;
        Ok(maker)
    }

    /// Whether a device that wants to come in is one that the person approved before.
    pub fn is_known(&self, offered: &Offered) -> Result<bool> {
        let package = self.check_offer(Kind::Own(self.me.identity.user), offered)?;
        self.is_own(package.leaf_node().signature_key().as_slice())
    }

    /// Makes a commit of every open proposal, and of these that are written out. It takes
    /// effect once it comes back in the line.
    pub fn make_commit(
        &self,
        kind: Kind,
        group: &mut MlsGroup,
        add: Vec<KeyPackage>,
        remove: Vec<LeafNodeIndex>,
        taken_out: Vec<Uuid>,
    ) -> Result<Made> {
        let made = group
            .commit_builder()
            .force_self_update(true)
            .propose_adds(add)
            .propose_removals(remove)
            .load_psks(self.provider.storage())
            .map_err(|_| Error::Internal)?
            .build(self.provider.rand(), self.provider.crypto(), self.signer, |_| true)
            .map_err(|_| Rule::NotAllowed)?
            .stage_commit(&self.provider)
            .map_err(|_| Error::Internal)?;
        let commit = bytes(made.commit())?;
        let welcome = made.to_welcome_msg().as_ref().map(bytes).transpose()?;
        // The same look that everyone else takes at it.
        let staged = group.pending_commit().ok_or(Error::Internal)?;
        let (public, open) = (group.public_group(), group.pending_proposals());
        check_commit(kind, public, open, group.own_leaf_index(), staged)?;
        Ok(Made { commit, welcome, taken_out })
    }

    /// What is left to do of a plan in the group as it is now, or `None` if nothing is.
    pub fn commit_plan(
        &self,
        conversation: &Conversation,
        group: &mut MlsGroup,
        plan: &Plan,
        even_if_empty: bool,
    ) -> Result<Option<Made>> {
        let going = leaving(group);
        let me = self.me.identity.user;
        let mut remove = Vec::new();
        let (mut taken_out, mut staying) = (Vec::new(), Vec::new());
        for member in group.members() {
            let Identity { user, session } = Identity::from_credential(&member.credential)?;
            if going.contains(&member.index) {
                continue;
            }
            if user == me && plan.remove.contains(&session) {
                remove.push(member.index);
            } else if user != me && plan.take_out == Some(user) {
                remove.push(member.index);
                taken_out = vec![user];
            } else {
                staying.push(Identity { user, session });
            }
        }
        let held = self.is_held(conversation.id, group)?;
        let mut add = Vec::new();
        for (name, key_package) in &plan.add {
            let identity = name.parse()?;
            // Another app was faster, or an unknown device came meanwhile.
            let is_late = staying.contains(&identity)
                || held && identity.user == me && !matches!(conversation.kind, Kind::Own(_));
            let offered = Offered { identity, key_package: key_package.clone() };
            if !is_late && let Ok(package) = self.check_offer(conversation.kind, &offered) {
                add.push(package);
            }
        }
        if add.is_empty() && remove.is_empty() && !even_if_empty {
            return Ok(None);
        }
        self.make_commit(conversation.kind, group, add, remove, taken_out).map(Some)
    }
}
