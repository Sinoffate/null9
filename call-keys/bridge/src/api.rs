//! What the app can call. Every rule is in `null9-call-keys`; this only changes types.
#![forbid(unsafe_code)]

use std::sync::Arc;

use flutter_rust_bridge::frb;
use null9_call_keys::{Call, Commit, Device, Error, Group, Identity, Outcome, Person, Welcome};
use uuid::Uuid;
use zeroize::Zeroizing;

/// Why a message was refused, as far as the app has to know.
#[derive(Debug, PartialEq, Eq)]
pub enum CallKeyError {
    /// An honest server would never have passed this on. Only the person may join again.
    BrokenRule,
    /// It uses a proposal that this app never got.
    MissingProposal,
    /// It cannot be used, or the group has stopped.
    Unusable,
}

impl From<Error> for CallKeyError {
    fn from(error: Error) -> Self {
        match error {
            Error::MissingProposal => Self::MissingProposal,
            error if error.breaks_a_rule() => Self::BrokenRule,
            _ => Self::Unusable,
        }
    }
}

/// What a commit from the server led to.
pub enum CommitResult {
    NewEpoch,
    Removed,
    AlreadyUsed,
    OutOfStep,
}

impl From<Outcome> for CommitResult {
    fn from(outcome: Outcome) -> Self {
        match outcome {
            Outcome::NewEpoch => Self::NewEpoch,
            Outcome::Removed => Self::Removed,
            Outcome::AlreadyUsed => Self::AlreadyUsed,
            Outcome::OutOfStep => Self::OutOfStep,
        }
    }
}

/// One device in the call.
pub struct CallMember {
    /// `<user id>:<session id>`, the same as in LiveKit.
    pub identity: String,
    pub device_key: Vec<u8>,
}

pub struct NewCommit {
    pub commit: Vec<u8>,
    pub welcome: Option<Vec<u8>>,
}

impl From<Commit> for NewCommit {
    fn from(made: Commit) -> Self {
        Self { commit: made.commit, welcome: made.welcome }
    }
}

pub(crate) fn call(group_id: &str, server_key: Vec<u8>) -> Result<Call, CallKeyError> {
    let unusable = |_| CallKeyError::Unusable;
    Ok(Call {
        group_id: Uuid::try_parse(group_id).map_err(|_| CallKeyError::Unusable)?,
        server_key: server_key.try_into().map_err(unusable)?,
    })
}

pub(crate) fn members(people: Vec<Person>) -> Vec<CallMember> {
    let member = |person: Person| CallMember {
        identity: person.identity.to_string(),
        device_key: person.device_key,
    };
    people.into_iter().map(member).collect()
}

/// Dart has no unsigned numbers.
pub(crate) fn number(epoch: i64) -> Result<u64, CallKeyError> {
    epoch.try_into().map_err(|_| CallKeyError::Unusable)
}

/// This device and its key, which stays in here.
#[frb(opaque)]
pub struct CallDevice(pub(crate) Arc<Device>);

impl CallDevice {
    #[frb(sync)]
    pub fn new(identity: String) -> Result<Self, CallKeyError> {
        Ok(Self(Arc::new(Device::new(identity.parse::<Identity>()?)?)))
    }

    /// The device that [`CallDevice::save`] was called on. Refuses a damaged key.
    #[frb(sync)]
    pub fn load(identity: String, saved: Vec<u8>) -> Result<Self, CallKeyError> {
        let saved = Zeroizing::new(saved);
        Ok(Self(Arc::new(Device::load(identity.parse::<Identity>()?, &saved)?)))
    }

    /// The device key, for the system's key store and nothing else. Overwrite it after use.
    #[frb(sync)]
    pub fn save(&self) -> Result<Vec<u8>, CallKeyError> {
        Ok(self.0.save()?.to_vec())
    }

    /// The same device and key for one call, without anything from other calls.
    #[frb(sync)]
    pub fn for_call(&self) -> Self {
        Self(Arc::new(self.0.for_call()))
    }

    #[frb(sync)]
    pub fn key_package(&self) -> Result<Vec<u8>, CallKeyError> {
        Ok(self.0.key_package()?)
    }
}

/// This device's place in the group of one call.
#[frb(opaque)]
pub struct CallGroup {
    group: Group,
    info: Option<Vec<u8>>,
}

impl CallGroup {
    #[frb(sync)]
    pub fn create(
        device: &CallDevice,
        group_id: String,
        server_key: Vec<u8>,
    ) -> Result<Self, CallKeyError> {
        let (group, info) = Group::create(device.0.clone(), call(&group_id, server_key)?)?;
        Ok(Self { group, info: Some(info) })
    }

    #[frb(sync)]
    pub fn join(
        device: &CallDevice,
        group_id: String,
        server_key: Vec<u8>,
        epoch: i64,
        confirmation_tag: Vec<u8>,
        welcome: Vec<u8>,
    ) -> Result<Self, CallKeyError> {
        let welcome = Welcome { epoch: number(epoch)?, confirmation_tag, message: welcome };
        let group = Group::join(device.0.clone(), call(&group_id, server_key)?, &welcome)?;
        Ok(Self { group, info: None })
    }

    /// For the server, right after [`CallGroup::create`]. Empty otherwise.
    #[frb(sync)]
    pub fn take_group_info(&mut self) -> Option<Vec<u8>> {
        self.info.take()
    }

    #[frb(sync)]
    pub fn epoch(&self) -> Result<i64, CallKeyError> {
        self.group.epoch()?.try_into().map_err(|_| CallKeyError::Unusable)
    }

    #[frb(sync)]
    pub fn confirmation_tag(&self) -> Result<Vec<u8>, CallKeyError> {
        Ok(self.group.confirmation_tag()?)
    }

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
        // Like every other commit that cannot be used, this ends the group.
        let epoch = number(epoch).inspect_err(|_| self.group.stop())?;
        Ok(self.group.receive_commit(epoch, &commit)?.into())
    }

    /// The key for what `sender` sends in this epoch. Overwrite it after use.
    #[frb(sync)]
    pub fn media_key(&self, sender: String) -> Result<Vec<u8>, CallKeyError> {
        Ok(self.group.media_key(sender.parse()?)?.to_vec())
    }

    /// The key for the screen that `sender` shares in this epoch from a separate program.
    /// Overwrite it after use.
    #[frb(sync)]
    pub fn share_key(&self, sender: String) -> Result<Vec<u8>, CallKeyError> {
        Ok(self.group.share_key(sender.parse()?)?.to_vec())
    }

    /// The key for the sounds that `sender` plays from a soundboard in this epoch. Overwrite
    /// it after use.
    #[frb(sync)]
    pub fn sound_key(&self, sender: String) -> Result<Vec<u8>, CallKeyError> {
        Ok(self.group.sound_key(sender.parse()?)?.to_vec())
    }

    /// The key for the picture from the camera of `sender` in this epoch. Overwrite it after
    /// use.
    #[frb(sync)]
    pub fn camera_key(&self, sender: String) -> Result<Vec<u8>, CallKeyError> {
        Ok(self.group.camera_key(sender.parse()?)?.to_vec())
    }

    /// Six groups of five digits.
    #[frb(sync)]
    pub fn call_code(&self) -> Result<Vec<u32>, CallKeyError> {
        Ok(self.group.call_code()?.to_vec())
    }

    /// Twelve groups of five digits that only this device and `other` can compare.
    #[frb(sync)]
    pub fn person_code(&self, other: String) -> Result<Vec<u32>, CallKeyError> {
        Ok(self.group.person_code(other.parse()?)?.to_vec())
    }

    #[frb(sync)]
    pub fn stop(&mut self) {
        self.group.stop();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_app_learns_what_it_has_to_do() {
        let seen = [Error::MissingProposal, Error::WrongProposals, Error::Invalid, Error::Stopped]
            .map(CallKeyError::from);
        let does = [
            CallKeyError::MissingProposal,
            CallKeyError::BrokenRule,
            CallKeyError::Unusable,
            CallKeyError::Unusable,
        ];
        assert_eq!(seen, does);
    }

    #[test]
    fn a_commit_with_an_impossible_epoch_stops_the_group() {
        let me = format!("{}:{}", Uuid::from_u128(1), Uuid::from_u128(2));
        let device = CallDevice::new(me).unwrap();
        let id = Uuid::from_u128(3).to_string();
        let mut group = CallGroup::create(&device, id, vec![0; 32]).unwrap();
        assert!(group.epoch().is_ok());
        assert!(group.receive_commit(-1, vec![1]).is_err());
        assert!(group.epoch().is_err());
    }
}
