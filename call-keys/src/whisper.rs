use std::{collections::HashMap, sync::Arc};

use openmls::prelude::Proposal;
use openmls_rust_crypto::RustCrypto;
use uuid::Uuid;
use zeroize::Zeroizing;

use crate::{
    device::Device,
    group::{Commit, Group, Opened, Outcome, Person, Welcome, first},
    pointing::{Pointer, Pointing, Spot},
    rules::{Call, Error, Identity, check_key_package},
};

/// What a group is for. Each kind has labels of its own, so no key ever fits another.
struct Labels {
    /// `None` if nothing goes over the media server.
    media: Option<&'static str>,
    /// For a second track that is sent at the same time. No two tracks share a key.
    sound: Option<&'static str>,
    /// For what the speaker says to those who only watch.
    voice: Option<&'static str>,
    person: &'static str,
    /// For the whole group.
    code: Option<&'static str>,
    /// Whether the speaker can let one listener point.
    points: bool,
    /// What every message says, checked but readable. Only a terminal has messages.
    messages: Option<&'static str>,
}

static WHISPER: Labels = Labels {
    media: Some("null9 whisper v1"),
    sound: None,
    voice: None,
    person: "null9 whisper person code v1",
    code: Some("null9 whisper code v1"),
    points: false,
    messages: None,
};

/// A shared screen, as in `docs/watch-keys.md`. The speaker is the one who shares.
static SHARE: Labels = Labels {
    media: Some("null9 watch v1"),
    sound: Some("null9 watch sound v1"),
    voice: Some("null9 watch voice v1"),
    person: "null9 watch person code v1",
    code: None,
    points: true,
    messages: None,
};

/// A shared terminal, as in `docs/shared-terminal.md`. It has messages and no keys, so its
/// group can never open a picture or a sound.
static TERMINAL: Labels = Labels {
    media: None,
    sound: None,
    voice: None,
    person: "null9 terminal person code v1",
    code: None,
    points: false,
    messages: Some("null9 terminal v1"),
};

/// What the speaker and the listeners of a whisper have in common.
struct Whisper {
    labels: &'static Labels,
    group: Group,
    /// Where the listeners are.
    channel: Uuid,
    speaker: Identity,
    /// Who may point, and the epoch in which the speaker said so. It holds for no other.
    pointer: Option<(u64, Pointer)>,
}

impl Whisper {
    fn new(labels: &'static Labels, group: Group, channel: Uuid, speaker: Identity) -> Self {
        Self { labels, group, channel, speaker, pointer: None }
    }

    fn pointer(&self) -> Result<Option<Pointer>, Error> {
        let now = self.epoch()?;
        Ok(self.pointer.filter(|(epoch, _)| *epoch == now).map(|(_, pointer)| pointer))
    }

    fn epoch(&self) -> Result<u64, Error> {
        self.group.epoch()
    }

    fn take_pointer(&mut self, pointer: Option<Pointer>) -> Result<(), Error> {
        // Whatever comes of the new one, the one before is over.
        self.pointer = None;
        if let Some(pointer) = pointer {
            if pointer.who == self.speaker {
                return Err(Error::NotAllowed);
            }
            self.group.place_of(pointer.who)?;
            self.pointer = Some((self.epoch()?, pointer));
        }
        Ok(())
    }

    fn let_point(&mut self, pointer: Option<Pointer>) -> Result<Vec<u8>, Error> {
        if !self.labels.points {
            return Err(Error::NotAllowed);
        }
        self.take_pointer(pointer)?;
        let said = self.group.seal(Vec::new(), &Pointing::May(pointer).write());
        if said.is_err() {
            self.pointer = None;
        }
        said
    }

    fn point(&mut self, spot: Option<Spot>) -> Result<Vec<u8>, Error> {
        let own = self.group.own_identity();
        let may = |pointer: Pointer| pointer.who == own && (spot.is_none() || !pointer.rests);
        if !self.pointer()?.is_some_and(may) {
            return Err(Error::NotAllowed);
        }
        self.group.seal(Vec::new(), &Pointing::Dot(spot).write())
    }

    fn hear(&mut self, message: &[u8]) -> Result<Pointing, Error> {
        if !self.labels.points {
            return Err(Error::NotAllowed);
        }
        let (from, text) = self.group.open(message)?;
        let said = Pointing::read(&text)?;
        match said {
            Pointing::May(pointer) if from == first() => self.take_pointer(pointer)?,
            Pointing::Dot(spot) => {
                // Giving it back is right at any time.
                let pointer = self.pointer()?.filter(|pointer| spot.is_none() || !pointer.rests);
                let pointer = pointer.ok_or(Error::NotAllowed)?;
                if self.group.place_of(pointer.who)? != from {
                    return Err(Error::NotAllowed);
                }
            }
            Pointing::May(_) => return Err(Error::NotAllowed),
        }
        Ok(said)
    }

    /// The key for what the speaker sends in this epoch. Nobody else ever sends.
    fn media_key(&self) -> Result<Zeroizing<[u8; 32]>, Error> {
        self.key(self.labels.media.ok_or(Error::NotAllowed)?)
    }

    fn sound_key(&self) -> Result<Zeroizing<[u8; 32]>, Error> {
        self.key(self.labels.sound.ok_or(Error::NotAllowed)?)
    }

    fn voice_key(&self) -> Result<Zeroizing<[u8; 32]>, Error> {
        self.key(self.labels.voice.ok_or(Error::NotAllowed)?)
    }

    fn key(&self, label: &str) -> Result<Zeroizing<[u8; 32]>, Error> {
        let context = [self.channel.as_bytes(), self.speaker.to_string().as_bytes()].concat();
        self.group.export(label, &context)
    }

    /// The readable part of every message in this group.
    fn heading(&self) -> Result<Vec<u8>, Error> {
        let label = self.labels.messages.ok_or(Error::NotAllowed)?;
        Ok([label.as_bytes(), &self.group.id()?].concat())
    }

    fn code(&self) -> Result<[u32; 6], Error> {
        self.group.code::<30, 6>(self.labels.code.ok_or(Error::NotAllowed)?, b"")
    }

    fn person_code(&self, other: Identity) -> Result<[u32; 12], Error> {
        self.group.person_code_with(self.labels.person, other)
    }
}

/// The speaker's place in one whisper group. Only devices that the app let in can get in.
pub struct Whispering {
    whisper: Whisper,
    /// Every key package that was ever offered, by its reference.
    packages: HashMap<Vec<u8>, Package>,
    /// Those that the server's list for this epoch adds.
    adding: Vec<Vec<u8>>,
    /// Whether that list removes someone.
    removing: bool,
}

/// How far a key package has come. Each is used at most once.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Package {
    Offered(Identity),
    LetIn(Identity),
    Withdrawn,
    Used,
}

/// A device that could listen, once the app lets it in.
#[derive(Debug, PartialEq, Eq)]
pub struct Offer {
    /// The `KeyPackageRef` of the key package.
    pub reference: Vec<u8>,
    pub device_key: Vec<u8>,
}

impl Whispering {
    /// Starts a group for listeners in one voice channel, alone in it. Also returns the
    /// group information for the server.
    pub fn create(
        device: Arc<Device>,
        call: Call,
        channel: Uuid,
    ) -> Result<(Self, Vec<u8>), Error> {
        Self::start(&WHISPER, device, call, channel)
    }

    /// The same for a screen that this device shares in `channel`. The listeners are those
    /// who watch.
    pub fn create_for_share(
        device: Arc<Device>,
        call: Call,
        channel: Uuid,
    ) -> Result<(Self, Vec<u8>), Error> {
        Self::start(&SHARE, device, call, channel)
    }

    /// The same for a terminal that this device shares in `channel`. The listeners are those
    /// who watch.
    pub fn create_for_terminal(
        device: Arc<Device>,
        call: Call,
        channel: Uuid,
    ) -> Result<(Self, Vec<u8>), Error> {
        Self::start(&TERMINAL, device, call, channel)
    }

    fn start(
        labels: &'static Labels,
        device: Arc<Device>,
        call: Call,
        channel: Uuid,
    ) -> Result<(Self, Vec<u8>), Error> {
        let speaker = device.identity();
        let (group, info) = Group::create(device, call)?;
        let whisper = Whisper::new(labels, group, channel, speaker);
        Ok((Self { whisper, packages: HashMap::new(), adding: vec![], removing: false }, info))
    }

    /// Checks a key package that the server passed on from `owner`. It lets nobody in yet.
    pub fn offer(&mut self, owner: Identity, key_package: &[u8]) -> Result<Offer, Error> {
        let crypto = RustCrypto::default();
        let package = check_key_package(&crypto, owner, key_package)?;
        let reference = package.hash_ref(&crypto).map_err(|_| Error::Internal)?;
        let reference = reference.as_slice().to_vec();
        self.packages.entry(reference.clone()).or_insert(Package::Offered(owner));
        let device_key = package.leaf_node().signature_key().as_slice().to_vec();
        Ok(Offer { reference, device_key })
    }

    /// Lets in one key package from [`Whispering::offer`]. It can be used once.
    pub fn let_in(&mut self, reference: &[u8]) -> Result<(), Error> {
        match self.packages.get_mut(reference) {
            Some(package @ &mut Package::Offered(owner)) => {
                *package = Package::LetIn(owner);
                Ok(())
            }
            Some(Package::LetIn(_)) => Ok(()),
            Some(Package::Withdrawn) => Err(Error::Withdrawn),
            _ => Err(Error::NotAllowed),
        }
    }

    /// Takes back everything that a device offered or was let in with. This does not
    /// remove it if it listens already.
    pub fn withdraw(&mut self, device: Identity) {
        for package in self.packages.values_mut() {
            if matches!(*package, Package::Offered(owner) | Package::LetIn(owner) if owner == device)
            {
                *package = Package::Withdrawn;
            }
        }
    }

    /// The same as [`Group::set_proposals`], and refuses to add anyone who was not let in.
    pub fn set_proposals(&mut self, epoch: u64, proposals: &[Vec<u8>]) -> Result<(), Error> {
        let (mut adding, mut removing) = (None, false);
        let crypto = RustCrypto::default();
        let packages = &self.packages;
        let taken = self.whisper.group.set_proposals_if(epoch, proposals, |proposal| {
            let adding = adding.get_or_insert_with(Vec::new);
            if let Proposal::Add(add) = proposal {
                let reference = add.key_package().hash_ref(&crypto).map_err(|_| Error::Internal)?;
                check(packages, reference.as_slice())?;
                adding.push(reference.as_slice().to_vec());
            } else {
                removing = true;
            }
            Ok(())
        });
        // Not if it is the same list as before.
        if let Some(adding) = adding {
            self.adding = if taken.is_ok() { adding } else { vec![] };
            self.removing = removing && taken.is_ok();
        } else if proposals.is_empty() {
            self.adding.clear();
            self.removing = false;
        }
        taken?;
        self.check_adding()
    }

    /// A commit of every listed proposal, or only new keys if there are none.
    pub fn commit(&mut self) -> Result<Commit, Error> {
        self.check_adding()?;
        self.whisper.group.commit()
    }

    /// Takes our own commit back, once the server accepted it.
    pub fn receive_commit(&mut self, epoch: u64, commit: &[u8]) -> Result<Outcome, Error> {
        let before = self.members()?;
        let outcome = self.whisper.group.receive_commit(epoch, commit)?;
        if outcome == Outcome::NewEpoch {
            self.removing = false;
            for reference in self.adding.drain(..) {
                self.packages.insert(reference, Package::Used);
            }
            let after = self.members()?;
            for gone in before.iter().filter(|person| !after.contains(person)) {
                self.withdraw(gone.identity);
            }
        }
        Ok(outcome)
    }

    /// Whether the server's list for this epoch removes someone. The app must not whisper
    /// until that commit is accepted. After an error from [`Whispering::set_proposals`] this
    /// is not known.
    pub fn is_removing(&self) -> bool {
        self.removing
    }

    fn check_adding(&self) -> Result<(), Error> {
        self.adding.iter().try_for_each(|reference| check(&self.packages, reference))
    }

    pub fn epoch(&self) -> Result<u64, Error> {
        self.whisper.group.epoch()
    }

    pub fn confirmation_tag(&self) -> Result<Vec<u8>, Error> {
        self.whisper.group.confirmation_tag()
    }

    /// Everyone in the group. The first is this device, and the others hear the whisper.
    pub fn members(&self) -> Result<Vec<Person>, Error> {
        self.whisper.group.members()
    }

    /// The key to encrypt the whisper with.
    pub fn media_key(&self) -> Result<Zeroizing<[u8; 32]>, Error> {
        self.whisper.media_key()
    }

    /// The key for the sound of a share. A whisper has none.
    pub fn sound_key(&self) -> Result<Zeroizing<[u8; 32]>, Error> {
        self.whisper.sound_key()
    }

    /// The key for the voice of someone who shares. It is never the one of a call. A whisper
    /// has none.
    pub fn voice_key(&self) -> Result<Zeroizing<[u8; 32]>, Error> {
        self.whisper.voice_key()
    }

    /// Seals what the terminal shows for everyone who watches. Only a terminal can do this,
    /// and not while the server's list changes who is in the group: the next commit does that
    /// first.
    pub fn seal(&mut self, content: &[u8]) -> Result<Vec<u8>, Error> {
        let heading = self.whisper.heading()?;
        self.whisper.group.seal(heading, content)
    }

    /// Six groups of five digits, the same for everyone in this group. A share has none.
    pub fn code(&self) -> Result<[u32; 6], Error> {
        self.whisper.code()
    }

    /// The same as [`Group::person_code`], for someone in this group.
    pub fn person_code(&self, other: Identity) -> Result<[u32; 12], Error> {
        self.whisper.person_code(other)
    }

    /// Lets one viewer point at the shared screen, in this epoch only, or nobody. Returns what
    /// to tell everyone. Whoever could before can't any more, also when this fails, as it does
    /// while the server's list has a change.
    pub fn let_point(&mut self, pointer: Option<Pointer>) -> Result<Vec<u8>, Error> {
        self.whisper.let_point(pointer)
    }

    /// Opens a dot. Refuses everyone but the viewer who may point now. An honest server can
    /// pass one on a moment too late, so an error here is only a reason to ignore it.
    pub fn hear(&mut self, message: &[u8]) -> Result<Pointing, Error> {
        self.whisper.hear(message)
    }

    /// Forgets the group's secrets.
    pub fn stop(&mut self) {
        self.whisper.group.stop();
    }
}

fn check(packages: &HashMap<Vec<u8>, Package>, reference: &[u8]) -> Result<(), Error> {
    match packages.get(reference) {
        Some(Package::LetIn(_)) => Ok(()),
        Some(Package::Withdrawn) => Err(Error::Withdrawn),
        _ => Err(Error::NotAllowed),
    }
}

/// A listener's place in one whisper group.
pub struct Listening(Whisper);

impl Listening {
    /// Joins with a welcome. Refuses it unless `speaker` made the group and signed the
    /// welcome. Whether the speaker's device key is the right one is for the app to check.
    pub fn join(
        device: Arc<Device>,
        call: Call,
        channel: Uuid,
        speaker: Identity,
        welcome: &Welcome,
    ) -> Result<Self, Error> {
        Self::enter(&WHISPER, device, call, channel, speaker, welcome)
    }

    /// The same for a screen that `sharer` shares.
    pub fn join_share(
        device: Arc<Device>,
        call: Call,
        channel: Uuid,
        sharer: Identity,
        welcome: &Welcome,
    ) -> Result<Self, Error> {
        Self::enter(&SHARE, device, call, channel, sharer, welcome)
    }

    /// The same for a terminal that `sharer` shares.
    pub fn join_terminal(
        device: Arc<Device>,
        call: Call,
        channel: Uuid,
        sharer: Identity,
        welcome: &Welcome,
    ) -> Result<Self, Error> {
        Self::enter(&TERMINAL, device, call, channel, sharer, welcome)
    }

    fn enter(
        labels: &'static Labels,
        device: Arc<Device>,
        call: Call,
        channel: Uuid,
        speaker: Identity,
        welcome: &Welcome,
    ) -> Result<Self, Error> {
        let mut group = Group::join_if(device, call, welcome, |staged| {
            let maker = staged.members().find(|member| member.index == first());
            let made_it = maker
                .is_some_and(|maker| Identity::from_credential(&maker.credential) == Ok(speaker));
            if made_it && staged.welcome_sender_index() == first() {
                Ok(())
            } else {
                Err(Error::NotAllowed)
            }
        })?;
        group.follow_only_the_first();
        Ok(Self(Whisper::new(labels, group, channel, speaker)))
    }

    pub fn set_proposals(&mut self, epoch: u64, proposals: &[Vec<u8>]) -> Result<(), Error> {
        self.0.group.set_proposals(epoch, proposals)
    }

    /// Takes a commit that the server accepted. Refuses it from anyone but the speaker.
    pub fn receive_commit(&mut self, epoch: u64, commit: &[u8]) -> Result<Outcome, Error> {
        self.0.group.receive_commit(epoch, commit)
    }

    pub fn epoch(&self) -> Result<u64, Error> {
        self.0.group.epoch()
    }

    pub fn confirmation_tag(&self) -> Result<Vec<u8>, Error> {
        self.0.group.confirmation_tag()
    }

    /// The speaker, and then everyone who hears it in this channel.
    pub fn members(&self) -> Result<Vec<Person>, Error> {
        self.0.group.members()
    }

    /// The key to decrypt the whisper with.
    pub fn media_key(&self) -> Result<Zeroizing<[u8; 32]>, Error> {
        self.0.media_key()
    }

    /// The key for the sound of a share. A whisper has none.
    pub fn sound_key(&self) -> Result<Zeroizing<[u8; 32]>, Error> {
        self.0.sound_key()
    }

    /// The key for the voice of someone who shares. It is never the one of a call. A whisper
    /// has none.
    pub fn voice_key(&self) -> Result<Zeroizing<[u8; 32]>, Error> {
        self.0.voice_key()
    }

    /// Opens a message of a terminal. Refuses it from anyone but the one who shares, and one
    /// that was opened before. An error harms nothing: the next message can still be opened.
    pub fn open(&mut self, message: &[u8]) -> Result<Opened, Error> {
        let heading = self.0.heading()?;
        self.0.group.open_from_first(&heading, message)
    }

    /// Six groups of five digits, the same for everyone in this group. A share has none.
    pub fn code(&self) -> Result<[u32; 6], Error> {
        self.0.code()
    }

    /// The same as [`Group::person_code`], for someone in this group.
    pub fn person_code(&self, other: Identity) -> Result<[u32; 12], Error> {
        self.0.person_code(other)
    }

    /// Says where the dot of this device is on the shared screen, or gives the pointing back.
    /// Refuses it unless the sharer lets this device point now.
    pub fn point(&mut self, spot: Option<Spot>) -> Result<Vec<u8>, Error> {
        self.0.point(spot)
    }

    /// Opens what the sharer says about who may point, or the dot of whoever may. Refuses
    /// everything else, as [`Whispering::hear`] does.
    pub fn hear(&mut self, message: &[u8]) -> Result<Pointing, Error> {
        self.0.hear(message)
    }

    /// Forgets the group's secrets.
    pub fn stop(&mut self) {
        self.0.group.stop();
    }
}
