//! What the app can call for whispers, shared screens and shared terminals. Every rule is in `null9-call-keys`; this only
//! changes types.
#![forbid(unsafe_code)]

use flutter_rust_bridge::frb;
use null9_call_keys::{Listening, Opened, Pointer, Pointing, Spot, Welcome, Whispering};
use null9_terminal_picture::Message;
use uuid::Uuid;
use zeroize::Zeroizing;

use crate::api::{
    CallDevice, CallKeyError, CallMember, CommitResult, NewCommit, call, members, number,
};
use crate::terminals::{TerminalNews, TerminalNewsKind};

/// A device that could hear a whisper, once the app lets it in.
pub struct WhisperOffer {
    /// Names its key package, for the server and for [`SpeakerGroup::let_in`].
    pub reference: Vec<u8>,
    pub device_key: Vec<u8>,
}

/// A place on a shared picture: 0 is the left or the top, and 1 the right or the bottom.
pub struct PointerSpot {
    pub x: f64,
    pub y: f64,
    /// The ring is larger for a moment. It presses nothing.
    pub pressed: bool,
}

/// What someone in the group of a share said about pointing. Either who may point now, as the
/// sharer says, or the dot of whoever may.
pub struct HeardPointing {
    pub is_dot: bool,
    /// Who may point, or nobody. Empty for a dot.
    pub who: Option<String>,
    /// Not at the moment, because the picture is covered.
    pub rests: bool,
    /// Where the dot is. Empty when whoever pointed gives it back.
    pub spot: Option<PointerSpot>,
}

impl From<Pointing> for HeardPointing {
    fn from(said: Pointing) -> Self {
        let part = |place: u16| f64::from(place) / f64::from(u16::MAX);
        match said {
            Pointing::May(pointer) => Self {
                is_dot: false,
                who: pointer.map(|pointer| pointer.who.to_string()),
                rests: pointer.is_some_and(|pointer| pointer.rests),
                spot: None,
            },
            Pointing::Dot(spot) => Self {
                is_dot: true,
                who: None,
                rests: false,
                spot: spot.map(|spot| PointerSpot {
                    x: part(spot.x),
                    y: part(spot.y),
                    pressed: spot.pressed,
                }),
            },
        }
    }
}

fn channel(id: &str) -> Result<Uuid, CallKeyError> {
    Uuid::try_parse(id).map_err(|_| CallKeyError::Unusable)
}

/// The group of one of this device's own whispers, or of a screen that it shares. Then the
/// listeners are those who watch. Use a new [`CallDevice::for_call`] for each.
#[frb(opaque)]
pub struct SpeakerGroup {
    group: Whispering,
    info: Option<Vec<u8>>,
}

impl SpeakerGroup {
    #[frb(sync)]
    pub fn create(
        device: &CallDevice,
        group_id: String,
        server_key: Vec<u8>,
        channel_id: String,
    ) -> Result<Self, CallKeyError> {
        let call = call(&group_id, server_key)?;
        let (group, info) = Whispering::create(device.0.clone(), call, channel(&channel_id)?)?;
        Ok(Self { group, info: Some(info) })
    }

    /// The same for a screen that this device shares in that channel.
    #[frb(sync)]
    pub fn create_for_share(
        device: &CallDevice,
        group_id: String,
        server_key: Vec<u8>,
        channel_id: String,
    ) -> Result<Self, CallKeyError> {
        let (call, channel) = (call(&group_id, server_key)?, channel(&channel_id)?);
        let (group, info) = Whispering::create_for_share(device.0.clone(), call, channel)?;
        Ok(Self { group, info: Some(info) })
    }

    /// The same for a terminal that this device shares in that channel. It has no keys, only
    /// messages.
    #[frb(sync)]
    pub fn create_for_terminal(
        device: &CallDevice,
        group_id: String,
        server_key: Vec<u8>,
        channel_id: String,
    ) -> Result<Self, CallKeyError> {
        let (call, channel) = (call(&group_id, server_key)?, channel(&channel_id)?);
        let (group, info) = Whispering::create_for_terminal(device.0.clone(), call, channel)?;
        Ok(Self { group, info: Some(info) })
    }

    /// Seals a picture from the program of the terminal for everyone who watches. Nothing
    /// that a viewer would refuse can be sealed, and nothing while someone is about to come
    /// or go.
    #[frb(sync)]
    pub fn seal_picture(&mut self, picture: Vec<u8>) -> Result<Vec<u8>, CallKeyError> {
        let mut picture = Zeroizing::new(picture);
        null9_terminal_picture::read(&picture).ok_or(CallKeyError::Unusable)?;
        null9_terminal_picture::fill(&mut picture);
        Ok(self.group.seal(&picture)?)
    }

    /// Tells everyone who watches the terminal that there is a pause.
    #[frb(sync)]
    pub fn seal_pause(&mut self) -> Result<Vec<u8>, CallKeyError> {
        Ok(self.group.seal(&null9_terminal_picture::paused())?)
    }

    /// For the server, right after [`SpeakerGroup::create`]. Empty otherwise.
    #[frb(sync)]
    pub fn take_group_info(&mut self) -> Option<Vec<u8>> {
        self.info.take()
    }

    /// Checks a key package that the server offered. It lets nobody in yet.
    #[frb(sync)]
    pub fn offer(
        &mut self,
        device: String,
        key_package: Vec<u8>,
    ) -> Result<WhisperOffer, CallKeyError> {
        let offer = self.group.offer(device.parse()?, &key_package)?;
        Ok(WhisperOffer { reference: offer.reference, device_key: offer.device_key })
    }

    /// Lets in one offered key package. It can be used once.
    #[frb(sync)]
    pub fn let_in(&mut self, reference: Vec<u8>) -> Result<(), CallKeyError> {
        Ok(self.group.let_in(&reference)?)
    }

    /// Takes back whatever a device was let in with. If it listens already, it stays until
    /// the server removes it.
    #[frb(sync)]
    pub fn withdraw(&mut self, device: String) -> Result<(), CallKeyError> {
        self.group.withdraw(device.parse()?);
        Ok(())
    }

    #[frb(sync)]
    pub fn epoch(&self) -> Result<i64, CallKeyError> {
        self.group.epoch()?.try_into().map_err(|_| CallKeyError::Unusable)
    }

    #[frb(sync)]
    pub fn confirmation_tag(&self) -> Result<Vec<u8>, CallKeyError> {
        Ok(self.group.confirmation_tag()?)
    }

    /// This device, and then everyone who hears it.
    #[frb(sync)]
    pub fn members(&self) -> Result<Vec<CallMember>, CallKeyError> {
        Ok(members(self.group.members()?))
    }

    #[frb(sync)]
    pub fn set_proposals(
        &mut self,
        epoch: i64,
        proposals: Vec<Vec<u8>>,
    ) -> Result<(), CallKeyError> {
        Ok(self.group.set_proposals(number(epoch)?, &proposals)?)
    }

    /// Whether the last list removes someone. Send nothing until that commit is accepted, and
    /// neither after [`SpeakerGroup::set_proposals`] failed.
    #[frb(sync)]
    pub fn is_removing(&self) -> bool {
        self.group.is_removing()
    }

    #[frb(sync)]
    pub fn commit(&mut self) -> Result<NewCommit, CallKeyError> {
        Ok(self.group.commit()?.into())
    }

    #[frb(sync)]
    pub fn receive_commit(
        &mut self,
        epoch: i64,
        commit: Vec<u8>,
    ) -> Result<CommitResult, CallKeyError> {
        let epoch = number(epoch).inspect_err(|_| self.group.stop())?;
        Ok(self.group.receive_commit(epoch, &commit)?.into())
    }

    /// The key to encrypt the whisper with in this epoch. Overwrite it after use.
    #[frb(sync)]
    pub fn media_key(&self) -> Result<Vec<u8>, CallKeyError> {
        Ok(self.group.media_key()?.to_vec())
    }

    /// The key for the sound of a share in this epoch. A whisper has none. Overwrite it
    /// after use.
    #[frb(sync)]
    pub fn sound_key(&self) -> Result<Vec<u8>, CallKeyError> {
        Ok(self.group.sound_key()?.to_vec())
    }

    /// The key for the voice of someone who shares, in this epoch. A whisper has none.
    /// Overwrite it after use.
    #[frb(sync)]
    pub fn voice_key(&self) -> Result<Vec<u8>, CallKeyError> {
        Ok(self.group.voice_key()?.to_vec())
    }

    /// Six groups of five digits, the same for everyone in this group. A share has none.
    #[frb(sync)]
    pub fn code(&self) -> Result<Vec<u32>, CallKeyError> {
        Ok(self.group.code()?.to_vec())
    }

    /// Twelve groups of five digits that only this device and `other` can compare.
    #[frb(sync)]
    pub fn person_code(&self, other: String) -> Result<Vec<u32>, CallKeyError> {
        Ok(self.group.person_code(other.parse()?)?.to_vec())
    }

    /// Lets one viewer point at the shared screen, in this epoch only, or nobody. Returns what
    /// to tell everyone. Whoever could before can't any more, also when this fails.
    #[frb(sync)]
    pub fn let_point(&mut self, who: Option<String>, rests: bool) -> Result<Vec<u8>, CallKeyError> {
        let pointer = match who.map(|who| who.parse()).transpose() {
            Ok(who) => who.map(|who| Pointer { who, rests }),
            Err(error) => {
                let _ = self.group.let_point(None);
                return Err(error.into());
            }
        };
        Ok(self.group.let_point(pointer)?)
    }

    /// Opens a dot. An honest server can pass one on a moment too late, so an error is only a
    /// reason to ignore it.
    #[frb(sync)]
    pub fn hear(&mut self, message: Vec<u8>) -> Result<HeardPointing, CallKeyError> {
        Ok(self.group.hear(&message)?.into())
    }

    #[frb(sync)]
    pub fn stop(&mut self) {
        self.group.stop();
    }
}

/// The group of a whisper that this device listens to, or of a share that it watches.
#[frb(opaque)]
pub struct ListenerGroup(Listening);

impl ListenerGroup {
    /// Refuses the group unless `speaker` made it and signed the welcome. Whether the
    /// speaker's device key is the right one is for the app to check.
    #[frb(sync)]
    #[allow(clippy::too_many_arguments)] // They all have names in Dart.
    pub fn join(
        device: &CallDevice,
        group_id: String,
        server_key: Vec<u8>,
        channel_id: String,
        speaker: String,
        epoch: i64,
        confirmation_tag: Vec<u8>,
        welcome: Vec<u8>,
    ) -> Result<Self, CallKeyError> {
        let welcome = Welcome { epoch: number(epoch)?, confirmation_tag, message: welcome };
        let call = call(&group_id, server_key)?;
        let (channel, speaker) = (channel(&channel_id)?, speaker.parse()?);
        Ok(Self(Listening::join(device.0.clone(), call, channel, speaker, &welcome)?))
    }

    /// The same for a screen that `sharer` shares.
    #[frb(sync)]
    #[allow(clippy::too_many_arguments)] // They all have names in Dart.
    pub fn join_share(
        device: &CallDevice,
        group_id: String,
        server_key: Vec<u8>,
        channel_id: String,
        sharer: String,
        epoch: i64,
        confirmation_tag: Vec<u8>,
        welcome: Vec<u8>,
    ) -> Result<Self, CallKeyError> {
        let welcome = Welcome { epoch: number(epoch)?, confirmation_tag, message: welcome };
        let call = call(&group_id, server_key)?;
        let (channel, sharer) = (channel(&channel_id)?, sharer.parse()?);
        Ok(Self(Listening::join_share(device.0.clone(), call, channel, sharer, &welcome)?))
    }

    /// The same for a terminal that `sharer` shares.
    #[frb(sync)]
    #[allow(clippy::too_many_arguments)] // They all have names in Dart.
    pub fn join_terminal(
        device: &CallDevice,
        group_id: String,
        server_key: Vec<u8>,
        channel_id: String,
        sharer: String,
        epoch: i64,
        confirmation_tag: Vec<u8>,
        welcome: Vec<u8>,
    ) -> Result<Self, CallKeyError> {
        let welcome = Welcome { epoch: number(epoch)?, confirmation_tag, message: welcome };
        let call = call(&group_id, server_key)?;
        let (channel, sharer) = (channel(&channel_id)?, sharer.parse()?);
        Ok(Self(Listening::join_terminal(device.0.clone(), call, channel, sharer, &welcome)?))
    }

    /// Opens a message of the terminal, and checks every value in it.
    #[frb(sync)]
    pub fn open(&mut self, message: Vec<u8>) -> TerminalNews {
        let kind = match self.0.open(&message) {
            Ok(Opened::Content(content)) => match null9_terminal_picture::read_message(&content) {
                Some(Message::Picture(picture)) => {
                    let picture = Some(picture.into());
                    return TerminalNews { kind: TerminalNewsKind::Picture, picture };
                }
                Some(Message::Paused) => TerminalNewsKind::Paused,
                None => TerminalNewsKind::Wrong,
            },
            Ok(Opened::Early) => TerminalNewsKind::Early,
            Ok(Opened::Late) => TerminalNewsKind::Late,
            Err(_) => TerminalNewsKind::Unopened,
        };
        kind.into()
    }

    #[frb(sync)]
    pub fn epoch(&self) -> Result<i64, CallKeyError> {
        self.0.epoch()?.try_into().map_err(|_| CallKeyError::Unusable)
    }

    #[frb(sync)]
    pub fn confirmation_tag(&self) -> Result<Vec<u8>, CallKeyError> {
        Ok(self.0.confirmation_tag()?)
    }

    /// The speaker, and then everyone who hears it in this channel.
    #[frb(sync)]
    pub fn members(&self) -> Result<Vec<CallMember>, CallKeyError> {
        Ok(members(self.0.members()?))
    }

    #[frb(sync)]
    pub fn set_proposals(
        &mut self,
        epoch: i64,
        proposals: Vec<Vec<u8>>,
    ) -> Result<(), CallKeyError> {
        Ok(self.0.set_proposals(number(epoch)?, &proposals)?)
    }

    #[frb(sync)]
    pub fn receive_commit(
        &mut self,
        epoch: i64,
        commit: Vec<u8>,
    ) -> Result<CommitResult, CallKeyError> {
        let epoch = number(epoch).inspect_err(|_| self.0.stop())?;
        Ok(self.0.receive_commit(epoch, &commit)?.into())
    }

    /// The key to decrypt the whisper with in this epoch. Overwrite it after use.
    #[frb(sync)]
    pub fn media_key(&self) -> Result<Vec<u8>, CallKeyError> {
        Ok(self.0.media_key()?.to_vec())
    }

    /// The key for the sound of a share in this epoch. A whisper has none. Overwrite it
    /// after use.
    #[frb(sync)]
    pub fn sound_key(&self) -> Result<Vec<u8>, CallKeyError> {
        Ok(self.0.sound_key()?.to_vec())
    }

    /// The key for the voice of someone who shares, in this epoch. A whisper has none.
    /// Overwrite it after use.
    #[frb(sync)]
    pub fn voice_key(&self) -> Result<Vec<u8>, CallKeyError> {
        Ok(self.0.voice_key()?.to_vec())
    }

    /// Six groups of five digits, the same for everyone in this group. A share has none.
    #[frb(sync)]
    pub fn code(&self) -> Result<Vec<u32>, CallKeyError> {
        Ok(self.0.code()?.to_vec())
    }

    /// Twelve groups of five digits that only this device and `other` can compare.
    #[frb(sync)]
    pub fn person_code(&self, other: String) -> Result<Vec<u32>, CallKeyError> {
        Ok(self.0.person_code(other.parse()?)?.to_vec())
    }

    /// Says where the dot of this device is, or gives the pointing back. Refuses it unless the
    /// sharer lets this device point now.
    #[frb(sync)]
    pub fn point(&mut self, spot: Option<PointerSpot>) -> Result<Vec<u8>, CallKeyError> {
        // Anything outside the picture ends at its edge.
        let place = |part: f64| (part.clamp(0.0, 1.0) * f64::from(u16::MAX)).round() as u16;
        let spot =
            spot.map(|spot| Spot { x: place(spot.x), y: place(spot.y), pressed: spot.pressed });
        Ok(self.0.point(spot)?)
    }

    /// The same as [`SpeakerGroup::hear`], and also opens what the sharer says about who may
    /// point.
    #[frb(sync)]
    pub fn hear(&mut self, message: Vec<u8>) -> Result<HeardPointing, CallKeyError> {
        Ok(self.0.hear(&message)?.into())
    }

    #[frb(sync)]
    pub fn stop(&mut self) {
        self.0.stop();
    }
}
