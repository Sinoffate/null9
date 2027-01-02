use std::{cmp::Ordering, sync::Arc};

use openmls::prelude::{
    ContentType, CreateMessageError, LeafNodeIndex, MlsGroup, MlsGroupCreateConfig,
    MlsGroupJoinConfig, MlsMessageBodyIn, OpenMlsProvider, PURE_PLAINTEXT_WIRE_FORMAT_POLICY,
    ProcessMessageError, ProcessedMessage, ProcessedMessageContent, Proposal, ProtocolMessage,
    Sender, StageCommitError, StagedWelcome, tls_codec::Serialize as _,
};
use zeroize::Zeroizing;

use crate::{
    codes,
    device::{Device, write},
    pointing::MAX_POINTING,
    rules::{
        CIPHERSUITE, Call, Error, Identity, MAX_MESSAGE, check_commit, check_members,
        check_proposal, read,
    },
};

const MEDIA_LABEL: &str = "null9 media v1";
const SHARE_LABEL: &str = "null9 share v1";
const SOUND_LABEL: &str = "null9 sound v1";
const CAMERA_LABEL: &str = "null9 camera v1";
const CODE_LABEL: &str = "null9 call code v1";
const PERSON_LABEL: &str = "null9 person code v1";

/// This device's place in the group of one call. After any [`Error`] from
/// [`Group::receive_commit`], or [`Outcome::OutOfStep`], it gives out no more keys, so that
/// the app cannot carry on by mistake.
pub struct Group {
    device: Arc<Device>,
    /// Holds the epoch's secrets, so it is gone once this has stopped.
    group: Option<MlsGroup>,
    /// Our own commit that the server has not accepted yet.
    sent: Option<Vec<u8>>,
    /// The server's list for this epoch, as it came.
    listed: Vec<Vec<u8>>,
    /// The only place in the group that may commit, or `None` if any may.
    committer: Option<LeafNodeIndex>,
}

/// The place of whoever made the group. Nobody else can ever get it, because nobody can
/// commit their own removal.
pub(crate) fn first() -> LeafNodeIndex {
    LeafNodeIndex::new(0)
}

/// Someone in the call.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Person {
    pub identity: Identity,
    pub device_key: Vec<u8>,
}

/// A commit for the server, with a welcome if it adds someone. Not `Debug`, so that no log
/// can hold it.
pub struct Commit {
    pub commit: Vec<u8>,
    pub welcome: Option<Vec<u8>>,
}

/// The welcome, and what the server says it leads to.
pub struct Welcome {
    pub epoch: u64,
    pub confirmation_tag: Vec<u8>,
    pub message: Vec<u8>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Outcome {
    /// There are new keys.
    NewEpoch,
    /// This device is no longer in the call, and has no keys any more.
    Removed,
    /// For an epoch that is over. Nothing changed.
    AlreadyUsed,
    /// For a later epoch, so this app missed something. Someone who was removed since may
    /// know its keys, so it has none any more.
    OutOfStep,
}

/// What came of a sealed message. Not `Debug`, so that no log can hold it.
pub enum Opened {
    Content(Zeroizing<Vec<u8>>),
    /// For a later epoch. It can be opened once the commit for that has come.
    Early,
    /// For an epoch that is over. Its keys are gone.
    Late,
}

impl Group {
    /// Starts the group of a call, alone in it. Also returns the group information for
    /// the server.
    pub fn create(device: Arc<Device>, call: Call) -> Result<(Self, Vec<u8>), Error> {
        let config = MlsGroupCreateConfig::builder()
            .ciphersuite(CIPHERSUITE)
            .wire_format_policy(PURE_PLAINTEXT_WIRE_FORMAT_POLICY)
            .use_ratchet_tree_extension(true)
            .with_group_context_extensions(call.settings()?)
            .build();
        let group = MlsGroup::new_with_group_id(
            &device.provider,
            &*device.signer,
            &config,
            call.mls_group_id(),
            device.credential(),
        )
        .map_err(|_| Error::Internal)?;
        let info = group
            .export_group_info(device.provider.crypto(), &*device.signer, true)
            .map_err(|_| Error::Internal)?;
        let info = write(&info)?;
        Ok((Self::holding(device, group), info))
    }

    fn holding(device: Arc<Device>, group: MlsGroup) -> Self {
        Self { device, group: Some(group), sent: None, listed: vec![], committer: None }
    }

    /// From now on, refuses commits from anyone but whoever made the group.
    pub(crate) fn follow_only_the_first(&mut self) {
        self.committer = Some(first());
    }

    /// Joins with a welcome, and checks that it leads where the server says.
    pub fn join(device: Arc<Device>, call: Call, welcome: &Welcome) -> Result<Self, Error> {
        Self::join_if(device, call, welcome, |_| Ok(()))
    }

    /// The same, if `check` agrees too.
    pub(crate) fn join_if(
        device: Arc<Device>,
        call: Call,
        welcome: &Welcome,
        check: impl FnOnce(&StagedWelcome) -> Result<(), Error>,
    ) -> Result<Self, Error> {
        let MlsMessageBodyIn::Welcome(message) = read(&welcome.message, MAX_MESSAGE)? else {
            return Err(Error::Invalid);
        };
        let config = MlsGroupJoinConfig::builder()
            .wire_format_policy(PURE_PLAINTEXT_WIRE_FORMAT_POLICY)
            .use_ratchet_tree_extension(true)
            .build();
        let staged = StagedWelcome::new_from_welcome(&device.provider, &config, message, None)
            .map_err(|_| Error::Invalid)?;
        call.check_group(staged.group_context())?;
        check_members(staged.members(), std::iter::empty())?;
        check(&staged)?;
        let group = staged.into_group(&device.provider).map_err(|_| Error::Invalid)?;

        let joined = Self::holding(device, group);
        if joined.epoch()? != welcome.epoch
            || joined.confirmation_tag()? != welcome.confirmation_tag
        {
            return Err(Error::WrongGroup);
        }
        let own = joined.group()?.own_leaf_node().ok_or(Error::NotInGroup)?;
        if *own.credential() != joined.device.identity.credential()
            || own.signature_key().as_slice() != joined.device.signer.public()
        {
            return Err(Error::NotInGroup);
        }
        Ok(joined)
    }

    pub fn own_identity(&self) -> Identity {
        self.device.identity
    }

    pub fn epoch(&self) -> Result<u64, Error> {
        Ok(self.group()?.epoch().as_u64())
    }

    /// A short value that only this exact group and epoch can have.
    pub fn confirmation_tag(&self) -> Result<Vec<u8>, Error> {
        self.group()?.confirmation_tag().tls_serialize_detached().map_err(|_| Error::Internal)
    }

    /// Everyone in the group, in order of their place in it. Show all of them.
    pub fn members(&self) -> Result<Vec<Person>, Error> {
        self.group()?
            .members()
            .map(|member| {
                Ok(Person {
                    identity: Identity::from_credential(&member.credential)?,
                    device_key: member.signature_key,
                })
            })
            .collect()
    }

    /// Takes the server's complete list for this epoch, which replaces the last one. If
    /// anything in it is refused, the list counts as empty.
    pub fn set_proposals(&mut self, epoch: u64, proposals: &[Vec<u8>]) -> Result<(), Error> {
        self.set_proposals_if(epoch, proposals, |_| Ok(()))
    }

    /// The same, if `check` agrees with each of them. It is not asked again about a list
    /// that is the same as the last one.
    pub(crate) fn set_proposals_if(
        &mut self,
        epoch: u64,
        proposals: &[Vec<u8>],
        check: impl FnMut(&Proposal) -> Result<(), Error>,
    ) -> Result<(), Error> {
        if epoch != self.epoch()? {
            return Err(Error::WrongGroup);
        }
        // The server sends it again after a gap, and may have accepted our commit since.
        if proposals == self.listed {
            return Ok(());
        }
        self.drop_commit()?;
        self.clear_proposals()?;
        self.listed.clear();
        let taken = self.take_proposals(proposals, check);
        if taken.is_ok() {
            self.listed = proposals.to_vec();
        } else {
            self.clear_proposals()?;
        }
        taken
    }

    /// Makes a commit of every listed proposal, or only new keys if there are none. It
    /// takes effect when the server sends it back through [`Group::receive_commit`].
    pub fn commit(&mut self) -> Result<Commit, Error> {
        self.drop_commit()?;
        let (group, device) = self.parts()?;
        let (commit, welcome, _) = group
            .commit_to_pending_proposals(&device.provider, &*device.signer)
            .map_err(|_| Error::Internal)?;
        let commit = write(&commit)?;
        let welcome = welcome.as_ref().map(write).transpose()?;
        self.sent = Some(commit.clone());
        Ok(Commit { commit, welcome })
    }

    /// Takes the commit that the server accepted for `epoch`.
    pub fn receive_commit(&mut self, epoch: u64, commit: &[u8]) -> Result<Outcome, Error> {
        let used = match epoch.cmp(&self.epoch()?) {
            Ordering::Less => return Ok(Outcome::AlreadyUsed),
            Ordering::Equal => self.use_commit(commit),
            Ordering::Greater => Ok(Outcome::OutOfStep),
        };
        self.listed.clear();
        if used != Ok(Outcome::NewEpoch) {
            self.stop();
        }
        used
    }

    /// The key for what `sender` sends in this epoch.
    pub fn media_key(&self, sender: Identity) -> Result<Zeroizing<[u8; 32]>, Error> {
        self.export_for(MEDIA_LABEL, sender)
    }

    /// The key for the screen that `sender` shares in this epoch from a separate program.
    /// That is another connection, and two of them must never encrypt with one key.
    pub fn share_key(&self, sender: Identity) -> Result<Zeroizing<[u8; 32]>, Error> {
        self.export_for(SHARE_LABEL, sender)
    }

    /// The key for the sounds that `sender` plays from a soundboard in this epoch. They go
    /// out at the same time as the voice, and two tracks must never encrypt with one key.
    pub fn sound_key(&self, sender: Identity) -> Result<Zeroizing<[u8; 32]>, Error> {
        self.export_for(SOUND_LABEL, sender)
    }

    /// The key for the picture from the camera of `sender` in this epoch. It goes out at the
    /// same time as the voice, and two tracks must never encrypt with one key.
    pub fn camera_key(&self, sender: Identity) -> Result<Zeroizing<[u8; 32]>, Error> {
        self.export_for(CAMERA_LABEL, sender)
    }

    fn export_for(&self, label: &str, sender: Identity) -> Result<Zeroizing<[u8; 32]>, Error> {
        if !self.members()?.iter().any(|person| person.identity == sender) {
            return Err(Error::NotInGroup);
        }
        self.export(label, sender.to_string().as_bytes())
    }

    pub(crate) fn id(&self) -> Result<Vec<u8>, Error> {
        Ok(self.group()?.group_id().to_vec())
    }

    /// Seals and signs `content` for everyone in the group. `heading` can be read by the
    /// server, and is checked with the rest. The caller fills the content up.
    pub(crate) fn seal(&mut self, heading: Vec<u8>, content: &[u8]) -> Result<Vec<u8>, Error> {
        let (group, device) = self.parts()?;
        group.set_aad(heading);
        let sealed = group.create_message(&device.provider, &*device.signer, content);
        let sealed = sealed.map_err(|error| match error {
            // Someone is about to come or go.
            CreateMessageError::GroupStateError(_) => Error::NotAllowed,
            _ => Error::Internal,
        })?;
        write(&sealed)
    }

    /// Opens a message from whoever made the group, with exactly this heading.
    pub(crate) fn open_from_first(
        &mut self,
        heading: &[u8],
        message: &[u8],
    ) -> Result<Opened, Error> {
        let MlsMessageBodyIn::PrivateMessage(message) = read(message, MAX_MESSAGE)? else {
            return Err(Error::Invalid);
        };
        let message = ProtocolMessage::PrivateMessage(message);
        let (group, device) = self.parts()?;
        if message.group_id() != group.group_id() {
            return Err(Error::WrongGroup);
        }
        match message.epoch().cmp(&group.epoch()) {
            Ordering::Less => return Ok(Opened::Late),
            Ordering::Greater => return Ok(Opened::Early),
            Ordering::Equal => {}
        }
        // Commits and proposals are never sealed here, so nothing else is even looked at.
        if message.content_type() != ContentType::Application {
            return Err(Error::NotAllowed);
        }
        let opened =
            group.process_message(&device.provider, message).map_err(|_| Error::Invalid)?;
        if *opened.sender() != Sender::Member(first()) || opened.aad() != heading {
            return Err(Error::NotAllowed);
        }
        match opened.into_content() {
            ProcessedMessageContent::ApplicationMessage(content) => {
                Ok(Opened::Content(Zeroizing::new(content.into_bytes())))
            }
            _ => Err(Error::NotAllowed),
        }
    }

    /// Six groups of five digits. Two people who see the same code share this group.
    pub fn call_code(&self) -> Result<[u32; 6], Error> {
        self.code::<30, 6>(CODE_LABEL, b"")
    }

    /// Twelve groups of five digits for this device and one other. Both see the same code
    /// only if each has the other's true name and device key. It is longer than the call
    /// code, because what people confirm with it lasts.
    pub fn person_code(&self, other: Identity) -> Result<[u32; 12], Error> {
        self.person_code_with(PERSON_LABEL, other)
    }

    pub(crate) fn person_code_with(
        &self,
        label: &str,
        other: Identity,
    ) -> Result<[u32; 12], Error> {
        let own = Person {
            identity: self.device.identity,
            device_key: self.device.signer.to_public_vec(),
        };
        let other = self
            .members()?
            .into_iter()
            .find(|person| person.identity == other && *person != own)
            .ok_or(Error::NotInGroup)?;
        self.code::<60, 12>(label, &codes::context(&own, &other))
    }

    /// Makes each group of digits from five bytes.
    pub(crate) fn code<const BYTES: usize, const GROUPS: usize>(
        &self,
        label: &str,
        context: &[u8],
    ) -> Result<[u32; GROUPS], Error> {
        Ok(codes::digits(&*self.export::<BYTES>(label, context)?))
    }

    /// Forgets the group's secrets. Call this when leaving, and before joining again.
    pub fn stop(&mut self) {
        self.sent = None;
        // Only once, because this device may already be back in the same group.
        if let Some(mut group) = self.group.take() {
            // Only memory is behind this, so it cannot fail in a way that matters.
            let _ = group.delete(self.device.provider.storage());
        }
    }

    fn group(&self) -> Result<&MlsGroup, Error> {
        self.group.as_ref().ok_or(Error::Stopped)
    }

    fn parts(&mut self) -> Result<(&mut MlsGroup, &Device), Error> {
        Ok((self.group.as_mut().ok_or(Error::Stopped)?, &self.device))
    }

    pub(crate) fn export<const N: usize>(
        &self,
        label: &str,
        context: &[u8],
    ) -> Result<Zeroizing<[u8; N]>, Error> {
        let secret = self
            .group()?
            .export_secret(self.device.provider.crypto(), label, context, N)
            .map_err(|_| Error::Internal)?;
        let mut key = Zeroizing::new([0; N]);
        key.copy_from_slice(secret.as_slice());
        Ok(key)
    }

    fn drop_commit(&mut self) -> Result<(), Error> {
        self.sent = None;
        let (group, device) = self.parts()?;
        group.clear_pending_commit(device.provider.storage()).map_err(|_| Error::Internal)
    }

    fn clear_proposals(&mut self) -> Result<(), Error> {
        let (group, device) = self.parts()?;
        group.clear_pending_proposals(device.provider.storage()).map_err(|_| Error::Internal)
    }

    fn take_proposals(
        &mut self,
        proposals: &[Vec<u8>],
        mut check: impl FnMut(&Proposal) -> Result<(), Error>,
    ) -> Result<(), Error> {
        for proposal in proposals {
            let proposal = check_proposal(
                self.process(proposal, |from| matches!(from, Sender::External(_)))?,
            )?;
            check(proposal.proposal())?;
            let (group, device) = self.parts()?;
            group
                .store_pending_proposal(device.provider.storage(), proposal)
                .map_err(|_| Error::Internal)?;
        }
        let group = self.group()?;
        check_members(group.members(), group.pending_proposals())
    }

    /// Checks a message's signature, group and epoch. `from` is who may send it: MLS also
    /// lets an outsider commit itself into a group, and nobody may do that here.
    fn process(
        &mut self,
        message: &[u8],
        from: impl Fn(&Sender) -> bool,
    ) -> Result<ProcessedMessage, Error> {
        let MlsMessageBodyIn::PublicMessage(message) = read(message, MAX_MESSAGE)? else {
            return Err(Error::Invalid);
        };
        if !from(message.sender()) {
            return Err(Error::NotAllowed);
        }
        let message = ProtocolMessage::PublicMessage(Box::new(message));
        let (group, device) = self.parts()?;
        group.process_message(&device.provider, message).map_err(|error| match error {
            ProcessMessageError::InvalidCommit(StageCommitError::MissingProposal) => {
                Error::MissingProposal
            }
            _ => Error::Invalid,
        })
    }

    /// Opens a short message about pointing from this epoch, once, and says who signed it. It has
    /// no heading. Nothing that goes wrong here changes the group.
    pub(crate) fn open(&mut self, message: &[u8]) -> Result<(LeafNodeIndex, Vec<u8>), Error> {
        let MlsMessageBodyIn::PrivateMessage(message) = read(message, MAX_POINTING)? else {
            return Err(Error::Invalid);
        };
        let (group, device) = self.parts()?;
        // It refuses a commit or a proposal of this kind, as `PURE_PLAINTEXT` says.
        let message = group
            .process_message(&device.provider, ProtocolMessage::from(message))
            .map_err(|_| Error::Invalid)?;
        let &Sender::Member(place) = message.sender() else { return Err(Error::NotAllowed) };
        if !message.aad().is_empty() {
            return Err(Error::NotAllowed);
        }
        let ProcessedMessageContent::ApplicationMessage(text) = message.into_content() else {
            return Err(Error::NotAllowed);
        };
        Ok((place, text.into_bytes()))
    }

    pub(crate) fn place_of(&self, who: Identity) -> Result<LeafNodeIndex, Error> {
        let members = self.group()?.members();
        let mut places = members.filter_map(|member| {
            (Identity::from_credential(&member.credential) == Ok(who)).then_some(member.index)
        });
        places.next().ok_or(Error::NotInGroup)
    }

    fn use_commit(&mut self, commit: &[u8]) -> Result<Outcome, Error> {
        if self.sent.as_deref() == Some(commit) {
            self.sent = None;
            let (group, device) = self.parts()?;
            group.merge_pending_commit(&device.provider).map_err(|_| Error::Internal)?;
            return Ok(Outcome::NewEpoch);
        }
        self.drop_commit()?;
        let only = self.committer;
        let message = self.process(
            commit,
            |from| matches!(from, Sender::Member(place) if only.is_none_or(|only| only == *place)),
        )?;
        let &Sender::Member(place) = message.sender() else {
            return Err(Error::NotAllowed);
        };
        let ProcessedMessageContent::StagedCommitMessage(staged) = message.into_content() else {
            return Err(Error::NotAllowed);
        };
        let (group, device) = self.parts()?;
        let before = group.public_group().leaf(place).ok_or(Error::NotInGroup)?;
        check_commit(&staged, before, group.pending_proposals())?;
        let removed = staged.self_removed();
        group.merge_staged_commit(&device.provider, *staged).map_err(|_| Error::Internal)?;
        Ok(if removed { Outcome::Removed } else { Outcome::NewEpoch })
    }
}

impl Drop for Group {
    fn drop(&mut self) {
        self.stop();
    }
}
