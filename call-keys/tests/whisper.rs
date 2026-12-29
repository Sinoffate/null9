//! Whisper groups: what goes as it should, and what each side must refuse.

mod common;

use std::sync::Arc;

use common::{PlainDevice, Server, device, identity};
use null9_call_keys::{
    Commit, Device, Error, Group, Identity, Listening, Outcome, Welcome, Whispering,
};
use openmls::prelude::OpenMlsProvider;
use uuid::Uuid;

/// A speaker, alone in a new group for listeners in `channel`.
struct Room {
    server: Server,
    channel: Uuid,
    speaker: Identity,
    whisper: Whispering,
}

impl Room {
    fn new() -> Self {
        let (server, channel, speaker) = (Server::new(), Uuid::new_v4(), device());
        let whisper = Whispering::create(speaker.clone(), server.call, channel).unwrap().0;
        Self { server, channel, speaker: speaker.identity(), whisper }
    }

    fn epoch(&self) -> u64 {
        self.whisper.epoch().unwrap()
    }

    /// Lets a device in, and has the server propose it.
    fn let_in(&mut self, listener: &Device) -> Vec<u8> {
        let package = listener.key_package().unwrap();
        let offer = self.whisper.offer(listener.identity(), &package).unwrap();
        self.whisper.let_in(&offer.reference).unwrap();
        self.server.add(self.epoch(), &package)
    }

    fn commit(&mut self, proposals: &[Vec<u8>]) -> Commit {
        let epoch = self.epoch();
        self.whisper.set_proposals(epoch, proposals).unwrap();
        let sent = self.whisper.commit().unwrap();
        assert_eq!(self.whisper.receive_commit(epoch, &sent.commit).unwrap(), Outcome::NewEpoch);
        sent
    }

    fn welcome(&self, sent: Commit) -> Welcome {
        Welcome {
            epoch: self.epoch(),
            confirmation_tag: self.whisper.confirmation_tag().unwrap(),
            message: sent.welcome.unwrap(),
        }
    }

    fn join(&self, listener: &Arc<Device>, welcome: &Welcome) -> Result<Listening, Error> {
        Listening::join(listener.clone(), self.server.call, self.channel, self.speaker, welcome)
    }

    /// Brings in `count` listeners at once.
    fn listeners(&mut self, count: usize) -> Vec<(Identity, Listening)> {
        let new: Vec<_> = (0..count).map(|_| device()).collect();
        let adds: Vec<_> = new.iter().map(|listener| self.let_in(listener)).collect();
        let sent = self.commit(&adds);
        let welcome = self.welcome(sent);
        new.iter().map(|one| (one.identity(), self.join(one, &welcome).unwrap())).collect()
    }
}

fn assert_same_keys(room: &Room, listeners: &[(Identity, Listening)]) {
    let people = room.whisper.members().unwrap();
    assert_eq!(people.len(), listeners.len() + 1);
    assert_eq!(people[0].identity, room.speaker);
    for (_, listener) in listeners {
        assert_eq!(listener.members().unwrap(), people);
        assert_eq!(*listener.media_key().unwrap(), *room.whisper.media_key().unwrap());
        assert_eq!(listener.code().unwrap(), room.whisper.code().unwrap());
    }
}

#[test]
fn speaker_and_listeners_share_one_key() {
    let mut room = Room::new();
    let listeners = room.listeners(3);
    assert_same_keys(&room, &listeners);
}

#[test]
fn someone_removed_gets_no_new_key() {
    let mut room = Room::new();
    let mut listeners = room.listeners(2);
    let old = room.whisper.media_key().unwrap();
    let removal = [room.server.remove(1, 2)];
    room.whisper.set_proposals(1, &removal).unwrap();
    assert!(room.whisper.is_removing());
    room.whisper.set_proposals(1, &[]).unwrap();
    assert!(!room.whisper.is_removing());
    // The same list again, as after a lost connection.
    room.whisper.set_proposals(1, &removal).unwrap();
    room.whisper.set_proposals(1, &removal).unwrap();
    assert!(room.whisper.is_removing());
    let sent = room.commit(&removal);
    assert!(!room.whisper.is_removing());

    let (_, mut gone) = listeners.pop().unwrap();
    gone.set_proposals(1, &removal).unwrap();
    assert_eq!(gone.receive_commit(1, &sent.commit).unwrap(), Outcome::Removed);
    assert_eq!(gone.media_key().err(), Some(Error::Stopped));

    let (_, stays) = &mut listeners[0];
    stays.set_proposals(1, &removal).unwrap();
    assert_eq!(stays.receive_commit(1, &sent.commit).unwrap(), Outcome::NewEpoch);
    assert_same_keys(&room, &listeners);
    assert_ne!(*room.whisper.media_key().unwrap(), *old);
}

#[test]
fn nobody_gets_in_who_was_not_let_in() {
    let mut room = Room::new();
    let stranger = device();
    let package = stranger.key_package().unwrap();
    let add = [room.server.add(0, &package)];
    // Never offered, and then offered but not let in.
    assert_eq!(room.whisper.set_proposals(0, &add), Err(Error::NotAllowed));
    room.whisper.offer(stranger.identity(), &package).unwrap();
    assert_eq!(room.whisper.set_proposals(0, &add), Err(Error::NotAllowed));

    // Another key package of a device that was let in, also next to a good one.
    let good = room.let_in(&stranger);
    let other = room.server.add(0, &stranger.key_package().unwrap());
    let list = [good, other];
    assert_eq!(room.whisper.set_proposals(0, &list), Err(Error::NotAllowed));
    assert!(Error::NotAllowed.breaks_a_rule());

    // Nothing of a refused list is left.
    room.commit(&[]);
    assert_eq!(room.whisper.members().unwrap().len(), 1);
}

#[test]
fn letting_in_counts_once() {
    let mut room = Room::new();
    let listener = device();
    let package = listener.key_package().unwrap();
    let offer = room.whisper.offer(listener.identity(), &package).unwrap();
    room.whisper.let_in(&offer.reference).unwrap();
    // The server offers it again after a lost connection.
    assert_eq!(room.whisper.offer(listener.identity(), &package).unwrap(), offer);
    room.whisper.let_in(&offer.reference).unwrap();

    let add = [room.server.add(0, &package)];
    room.commit(&add);
    let removal = [room.server.remove(1, 1)];
    room.commit(&removal);
    let again = [room.server.add(2, &package)];
    assert_eq!(room.whisper.set_proposals(2, &again), Err(Error::NotAllowed));
    room.whisper.offer(listener.identity(), &package).unwrap();
    assert_eq!(room.whisper.let_in(&offer.reference), Err(Error::NotAllowed));
}

#[test]
fn letting_in_ends_when_it_is_taken_back() {
    let mut room = Room::new();
    let listener = device();
    let add = [room.let_in(&listener)];
    room.whisper.set_proposals(0, &add).unwrap();
    room.whisper.withdraw(listener.identity());
    // The server may not know yet, so this breaks no rule.
    assert!(!Error::Withdrawn.breaks_a_rule());
    assert_eq!(room.whisper.commit().err(), Some(Error::Withdrawn));
    assert_eq!(room.whisper.set_proposals(0, &add), Err(Error::Withdrawn));
    room.whisper.set_proposals(0, &[]).unwrap();
    room.commit(&[]);
    assert_eq!(room.whisper.members().unwrap().len(), 1);
}

#[test]
fn letting_in_ends_with_a_removal() {
    let mut room = Room::new();
    let listener = device();
    let add = [room.let_in(&listener)];
    room.commit(&add);
    let next = listener.key_package().unwrap();
    let offer = room.whisper.offer(listener.identity(), &next).unwrap();
    room.whisper.let_in(&offer.reference).unwrap();
    let removal = [room.server.remove(1, 1)];
    room.commit(&removal);
    let add = [room.server.add(2, &next)];
    assert_eq!(room.whisper.set_proposals(2, &add), Err(Error::Withdrawn));
}

#[test]
fn an_offer_under_another_name() {
    let mut room = Room::new();
    let package = device().key_package().unwrap();
    assert_eq!(room.whisper.offer(identity(), &package).err(), Some(Error::NotAllowed));
}

#[test]
fn a_group_made_by_someone_else_than_the_speaker() {
    let mut room = Room::new();
    let listener = device();
    let add = [room.let_in(&listener)];
    let sent = room.commit(&add);
    let welcome = room.welcome(sent);
    room.speaker = identity();
    assert_eq!(room.join(&listener, &welcome).err(), Some(Error::NotAllowed));
}

/// Someone with a changed app, which lets it act as in a call.
fn with_rogue() -> (Room, Listening, Group) {
    let mut room = Room::new();
    let (honest, rogue) = (device(), device());
    let adds = [room.let_in(&honest), room.let_in(&rogue)];
    let sent = room.commit(&adds);
    let welcome = room.welcome(sent);
    let rogue = Group::join(rogue, room.server.call, &welcome).unwrap();
    let honest = room.join(&honest, &welcome).unwrap();
    (room, honest, rogue)
}

#[test]
fn a_commit_from_another_listener() {
    let (_, mut honest, mut rogue) = with_rogue();
    let sent = rogue.commit().unwrap();
    assert_eq!(honest.receive_commit(1, &sent.commit), Err(Error::NotAllowed));
    assert_eq!(honest.media_key().err(), Some(Error::Stopped));
}

#[test]
fn a_welcome_from_another_listener() {
    let (room, _, mut rogue) = with_rogue();
    let new = device();
    rogue.set_proposals(1, &[room.server.add(1, &new.key_package().unwrap())]).unwrap();
    let sent = rogue.commit().unwrap();
    rogue.receive_commit(1, &sent.commit).unwrap();
    let welcome = Welcome {
        epoch: 2,
        confirmation_tag: rogue.confirmation_tag().unwrap(),
        message: sent.welcome.unwrap(),
    };
    assert_eq!(room.join(&new, &welcome).err(), Some(Error::NotAllowed));
}

/// Another app has to get the same keys, so these labels can never change.
#[test]
fn keys_come_from_the_agreed_labels() {
    let (room, honest, rogue) = with_rogue();
    // The key of a call would be known to more people.
    assert_ne!(*honest.media_key().unwrap(), *rogue.media_key(room.speaker).unwrap());
    assert_ne!(honest.code().unwrap(), rogue.call_code().unwrap());

    let (server, device) = (Server::new(), device());
    let (channel, speaker) = (Uuid::from_u128(7), device.identity());
    let mut whisper = Whispering::create(device, server.call, channel).unwrap().0;
    let plain = PlainDevice::new();
    let package = plain.key_package();
    let offer = whisper.offer(plain.identity, &package).unwrap();
    whisper.let_in(&offer.reference).unwrap();
    whisper.set_proposals(0, &[server.add(0, &package)]).unwrap();
    let sent = whisper.commit().unwrap();
    whisper.receive_commit(0, &sent.commit).unwrap();
    let group = plain.join(&sent.welcome.unwrap());

    let export = |label, context: &[u8], length| {
        let crypto = plain.provider.crypto();
        group.export_secret(crypto, label, context, length).unwrap().as_slice().to_vec()
    };
    let context = [channel.as_bytes(), speaker.to_string().as_bytes()].concat();
    assert_eq!(whisper.media_key().unwrap().to_vec(), export("null9 whisper v1", &context, 32));
    // Only a share has sound and a voice besides what it is for.
    assert_eq!(whisper.sound_key().err(), Some(Error::NotAllowed));
    assert_eq!(whisper.voice_key().err(), Some(Error::NotAllowed));
    let code = export("null9 whisper code v1", b"", 30);
    let first = code[..5].iter().fold(0, |number, byte| number * 256 + u64::from(*byte));
    assert_eq!(u64::from(whisper.code().unwrap()[0]), first % 100_000);
}

/// A share uses the same groups with keys of its own, as in `docs/watch-keys.md`. Another app
/// has to get the same ones, so these labels can never change.
#[test]
fn keys_of_a_share_come_from_labels_of_their_own() {
    let (server, sharer) = (Server::new(), device());
    let (channel, name) = (Uuid::from_u128(7), sharer.identity());
    let mut share = Whispering::create_for_share(sharer, server.call, channel).unwrap().0;
    let (viewer, plain) = (device(), PlainDevice::new());
    let packages =
        [(viewer.identity(), viewer.key_package().unwrap()), (plain.identity, plain.key_package())];
    let adds = packages.map(|(identity, package)| {
        let offer = share.offer(identity, &package).unwrap();
        share.let_in(&offer.reference).unwrap();
        server.add(0, &package)
    });
    share.set_proposals(0, &adds).unwrap();
    let sent = share.commit().unwrap();
    share.receive_commit(0, &sent.commit).unwrap();
    let message = sent.welcome.unwrap();
    let group = plain.join(&message);
    let confirmation_tag = share.confirmation_tag().unwrap();
    let welcome = Welcome { epoch: 1, confirmation_tag, message };
    let watching =
        Listening::join_share(viewer.clone(), server.call, channel, name, &welcome).unwrap();

    let export = |label, context: &[u8], length| {
        let crypto = plain.provider.crypto();
        group.export_secret(crypto, label, context, length).unwrap().as_slice().to_vec()
    };
    let context = [channel.as_bytes(), name.to_string().as_bytes()].concat();
    let key = export("null9 watch v1", &context, 32);
    assert_eq!(share.media_key().unwrap().to_vec(), key);
    assert_eq!(watching.media_key().unwrap().to_vec(), key);
    assert_ne!(export("null9 whisper v1", &context, 32), key);

    // The sound goes out at the same time as the picture, so it never has the same key.
    let sound = export("null9 watch sound v1", &context, 32);
    assert_ne!(sound, key);
    assert_eq!(share.sound_key().unwrap().to_vec(), sound);
    assert_eq!(watching.sound_key().unwrap().to_vec(), sound);

    // The same goes for the voice of the one who shares.
    let voice = export("null9 watch voice v1", &context, 32);
    assert!(voice != key && voice != sound);
    assert_eq!(share.voice_key().unwrap().to_vec(), voice);
    assert_eq!(watching.voice_key().unwrap().to_vec(), voice);

    // Both see the same code for the two of them, and none for themselves or a stranger.
    let code = share.person_code(viewer.identity()).unwrap();
    assert_eq!(watching.person_code(name).unwrap(), code);
    assert_ne!(share.person_code(plain.identity).unwrap(), code);
    assert_eq!(share.person_code(name).err(), Some(Error::NotInGroup));
    assert_eq!(watching.person_code(identity()).err(), Some(Error::NotInGroup));
    let entry = |identity: Identity| {
        let people = share.members().unwrap();
        let person = people.into_iter().find(|person| person.identity == identity).unwrap();
        [identity.user.as_bytes(), identity.session.as_bytes(), &person.device_key[..]].concat()
    };
    let mut entries = [entry(name), entry(viewer.identity())];
    entries.sort();
    let bytes = export("null9 watch person code v1", &entries.concat(), 60);
    let first = bytes[..5].iter().fold(0, |number, byte| number * 256 + u64::from(*byte));
    assert_eq!(u64::from(code[0]), first % 100_000);
    // A share has no code for the whole group.
    assert_eq!(share.code().err(), Some(Error::NotAllowed));
}

#[test]
fn a_whisper_has_person_codes_of_its_own() {
    let mut room = Room::new();
    let listeners = room.listeners(2);
    let (name, listener) = &listeners[0];
    let code = room.whisper.person_code(*name).unwrap();
    assert_eq!(listener.person_code(room.speaker).unwrap(), code);
    assert_ne!(room.whisper.person_code(listeners[1].0).unwrap(), code);
}
