//! Follows the public side of the MLS group of a conversation, and lets nobody break its
//! rules. Those that the apps check as well are in `null9_call_keys::direct`. Nothing here
//! is secret: this server can't work out a key.

use null9_call_keys::{
    Identity, MAX_MESSAGE,
    direct::{self, Changes, Kind},
    rules::read,
};
use openmls::prelude::{
    ContentType, ExternalProposal, KeyPackage, LeafNodeIndex, MlsMessageBodyIn, OpenMlsCrypto,
    OpenMlsProvider, ProcessedMessageContent, Proposal, ProtocolMessage, PublicGroup,
    QueuedProposal, Sender, SenderExtensionIndex, StagedCommit, tls_codec::Serialize as _,
};
use openmls_rust_crypto::OpenMlsRustCrypto;
use uuid::Uuid;

use crate::keys::{
    ServerKey,
    group::{
        self, Refusal, check_encryption_key, check_leaf, check_shared_keys, check_welcome,
        encryption_key,
    },
};

type Result<T, E = Refusal> = std::result::Result<T, E>;

/// Largest sealed message, in bytes.
pub const MAX_SEALED: usize = 44 * 1024;

pub struct Group {
    provider: OpenMlsRustCrypto,
    public: PublicGroup,
}

/// A commit that keeps the rules, but that has not been used yet.
pub struct Checked {
    pub changes: Changes,
    staged: Box<StagedCommit>,
}

/// A key package that others can add a device with.
pub struct Package {
    /// The name that MLS has for it.
    pub reference: Vec<u8>,
    pub device_key: Vec<u8>,
    pub is_last_resort: bool,
    /// Seconds since 1970.
    pub expires_at: u64,
}

fn invalid<T>(broken: &'static str) -> Result<T> {
    Err(Refusal::Invalid(broken))
}

/// Checks a key package by itself, before any group is known that it could be for.
pub fn check_package(owner: Identity, bytes: &[u8]) -> Result<Package> {
    let provider = OpenMlsRustCrypto::default();
    let crypto = provider.crypto();
    let package = direct::check_key_package(crypto, owner, bytes)?;
    let leaf = package.leaf_node();
    check_leaf(leaf)?;
    // With one of these, everyone who tries to add the device would fail.
    check_encryption_key(crypto, &encryption_key(leaf)?)?;
    check_encryption_key(crypto, package.hpke_init_key().as_slice())?;
    Ok(Package {
        reference: reference(crypto, &package)?,
        device_key: leaf.signature_key().as_slice().to_vec(),
        is_last_resort: package.last_resort(),
        expires_at: package.life_time().not_after(),
    })
}

fn reference(crypto: &impl OpenMlsCrypto, package: &KeyPackage) -> Result<Vec<u8>> {
    let reference = package.hash_ref(crypto);
    reference
        .map(|reference| reference.as_slice().to_vec())
        .map_err(|_| Refusal::Invalid("a broken key package"))
}

/// Checks the outside of a sealed message. Nobody but the members can check the inside.
pub fn check_message(group_id: Uuid, epoch: u64, message: &[u8]) -> Result<()> {
    let MlsMessageBodyIn::PrivateMessage(message) = read(message, MAX_SEALED)? else {
        return invalid("not a sealed message");
    };
    let message = ProtocolMessage::PrivateMessage(message);
    if message.content_type() != ContentType::Application {
        return invalid("a sealed commit or proposal");
    }
    if message.group_id().as_slice() != group_id.as_bytes() || message.epoch().as_u64() != epoch {
        return invalid("a message for another group or epoch");
    }
    Ok(())
}

impl Group {
    /// Checks a group that `creator` made, alone in it.
    pub fn start(server: &ServerKey, id: Uuid, creator: Identity, info: &[u8]) -> Result<Self> {
        let (provider, public) = group::Group::start(server, id, creator, info)?.into_parts();
        Ok(Self { provider, public })
    }

    /// Everything needed to go on later, with the proposals that are open.
    pub fn save(&self) -> Option<Vec<u8>> {
        group::save(&self.provider)
    }

    /// `None` if the saved copy is damaged, or of another group.
    pub fn load(id: Uuid, saved: &[u8]) -> Option<Self> {
        let (provider, public) = group::load(id, saved)?;
        Some(Self { provider, public })
    }

    pub fn epoch(&self) -> u64 {
        self.public.group_context().epoch().as_u64()
    }

    /// A short value that only this exact group and epoch can have.
    pub fn confirmation_tag(&self) -> Vec<u8> {
        self.public.confirmation_tag().tls_serialize_detached().unwrap_or_default()
    }

    fn open(&self) -> Result<Vec<QueuedProposal>> {
        let open = self.public.queued_proposals(self.provider.storage());
        let open = open.map_err(|_| Refusal::Invalid("could not read the open proposals"))?;
        Ok(open.into_iter().map(|(_, proposal)| proposal).collect())
    }

    /// Asks the members to remove a device. Gives the proposal to pass on, or nothing if its
    /// removal is open already or it is not there.
    pub fn propose_remove(
        &mut self,
        server: &ServerKey,
        device: Identity,
    ) -> Result<Option<Vec<u8>>> {
        let Some(place) = self.find(device) else { return Ok(None) };
        if self.is_going(place)? {
            return Ok(None);
        }
        let proposal = ExternalProposal::new_remove::<OpenMlsRustCrypto>(
            place,
            self.public.group_id().clone(),
            self.public.group_context().epoch(),
            server.pair(),
            SenderExtensionIndex::new(0),
        )
        .map_err(|_| Refusal::Invalid("could not propose the removal"))?;
        let proposal = proposal
            .tls_serialize_detached()
            .map_err(|_| Refusal::Invalid("could not write the proposal"))?;
        self.propose(&proposal)?;
        Ok(Some(proposal))
    }

    /// Takes the proposal of a device to remove itself.
    pub fn leave(&mut self, device: Identity, proposal: &[u8]) -> Result<()> {
        let Some(place) = self.find(device) else { return invalid("not in the group") };
        if self.is_going(place)? {
            return Err(Refusal::Stale);
        }
        let MlsMessageBodyIn::PublicMessage(message) = read(proposal, MAX_MESSAGE)? else {
            return invalid("not a plain proposal");
        };
        if *message.sender() != Sender::Member(place) {
            return invalid("a proposal by another device");
        }
        self.propose(proposal)
    }

    /// Through the same checks as in the apps.
    fn propose(&mut self, proposal: &[u8]) -> Result<()> {
        let MlsMessageBodyIn::PublicMessage(message) = read(proposal, MAX_MESSAGE)? else {
            return invalid("not a plain proposal");
        };
        let processed = self
            .public
            .process_message(self.provider.crypto(), ProtocolMessage::from(message))
            .map_err(|_| Refusal::Invalid("the proposal does not check out"))?;
        let (queued, _) = direct::check_proposal(processed, self.open()?.iter())?;
        self.public
            .add_proposal(self.provider.storage(), queued)
            .map_err(|_| Refusal::Invalid("could not keep the proposal"))
    }

    fn is_going(&self, place: LeafNodeIndex) -> Result<bool> {
        Ok(self.open()?.iter().any(
            |open| matches!(open.proposal(), Proposal::Remove(remove) if remove.removed() == place),
        ))
    }

    fn find(&self, device: Identity) -> Option<LeafNodeIndex> {
        let credential = device.credential();
        self.public.members().find(|m| m.credential == credential).map(|m| m.index)
    }

    /// Checks a commit by `maker`, and the welcome that belongs to it.
    pub fn check(
        &self,
        kind: Kind,
        maker: Identity,
        commit: &[u8],
        welcome: Option<&[u8]>,
    ) -> Result<Checked> {
        let crypto = self.provider.crypto();
        let MlsMessageBodyIn::PublicMessage(commit) = read(commit, MAX_MESSAGE)? else {
            return invalid("not a plain commit");
        };
        // An outsider can commit itself into a group in MLS. Nobody may do that here.
        let &Sender::Member(place) = commit.sender() else {
            return invalid("a commit from outside the group");
        };
        if self.find(maker) != Some(place) {
            return invalid("a commit by another device");
        }
        let processed = self
            .public
            .process_message(crypto, ProtocolMessage::from(commit))
            .map_err(|_| Refusal::Invalid("the commit does not check out"))?;
        let ProcessedMessageContent::StagedCommitMessage(staged) = processed.into_content() else {
            return invalid("not a commit");
        };
        let changes =
            direct::check_commit(kind, &self.public, self.open()?.iter(), place, &staged)?;
        for new in &changes.added {
            check_leaf(new.key_package.leaf_node())?;
        }
        if let Some(after) = staged.update_path_leaf_node() {
            check_encryption_key(crypto, &encryption_key(after)?)?;
        }
        check_welcome(crypto, &staged, welcome)?;
        Ok(Checked { changes, staged })
    }

    /// The names of the key packages that a commit uses.
    pub fn references(&self, commit: &Checked) -> Result<Vec<Vec<u8>>> {
        let added = commit.changes.added.iter();
        added.map(|new| reference(self.provider.crypto(), &new.key_package)).collect()
    }

    /// Moves on to the epoch after a commit. This group is of no use any more if that fails.
    pub fn accept(&mut self, commit: Checked) -> Result<Changes> {
        self.public
            .merge_commit(self.provider.storage(), *commit.staged)
            .map_err(|_| Refusal::Invalid("could not use the commit"))?;
        check_shared_keys(self.provider.crypto(), &self.public)?;
        Ok(commit.changes)
    }
}
