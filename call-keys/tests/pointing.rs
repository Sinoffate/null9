//! Pointing at a shared screen: only the viewer whom the sharer chose, and only for now.

mod common;

use std::sync::Arc;

use common::{PlainDevice, Server, device};
use null9_call_keys::{
    Device, Error, Identity, Listening, MAX_POINTING, Outcome, Pointer, Pointing, Spot, Welcome,
    Whispering,
};
use uuid::Uuid;

const SPOT: Spot = Spot { x: 12_345, y: 54_321, pressed: false };

struct Share {
    server: Server,
    channel: Uuid,
    sharer: Identity,
    keys: Whispering,
    viewers: Vec<Listening>,
    who: Vec<Identity>,
}

impl Share {
    fn with(count: usize) -> Self {
        let (server, channel, sharer) = (Server::new(), Uuid::new_v4(), device());
        let keys = Whispering::create_for_share(sharer.clone(), server.call, channel).unwrap().0;
        let sharer = sharer.identity();
        let mut share = Self { server, channel, sharer, keys, viewers: vec![], who: vec![] };
        for _ in 0..count {
            share.join(&device());
        }
        share
    }

    fn change(&mut self, proposals: &[Vec<u8>]) -> Option<Vec<u8>> {
        let epoch = self.keys.epoch().unwrap();
        self.keys.set_proposals(epoch, proposals).unwrap();
        let sent = self.keys.commit().unwrap();
        assert_eq!(self.keys.receive_commit(epoch, &sent.commit).unwrap(), Outcome::NewEpoch);
        for viewer in &mut self.viewers {
            viewer.set_proposals(epoch, proposals).unwrap();
            viewer.receive_commit(epoch, &sent.commit).unwrap();
        }
        sent.welcome
    }

    fn propose(&mut self, who: Identity, package: &[u8]) -> Vec<u8> {
        let offer = self.keys.offer(who, package).unwrap();
        self.keys.let_in(&offer.reference).unwrap();
        self.server.add(self.keys.epoch().unwrap(), package)
    }

    fn join(&mut self, device: &Arc<Device>) {
        let add = self.propose(device.identity(), &device.key_package().unwrap());
        let message = self.change(&[add]).unwrap();
        let welcome = Welcome {
            epoch: self.keys.epoch().unwrap(),
            confirmation_tag: self.keys.confirmation_tag().unwrap(),
            message,
        };
        let (call, channel) = (self.server.call, self.channel);
        let joined =
            Listening::join_share(device.clone(), call, channel, self.sharer, &welcome).unwrap();
        self.viewers.push(joined);
        self.who.push(device.identity());
    }

    fn choose(&mut self, viewer: usize) {
        self.say(Some(Pointer { who: self.who[viewer], rests: false }));
    }

    fn say(&mut self, pointer: Option<Pointer>) {
        let said = self.keys.let_point(pointer).unwrap();
        for viewer in &mut self.viewers {
            assert_eq!(viewer.hear(&said), Ok(Pointing::May(pointer)));
        }
    }
}

#[test]
fn everyone_sees_the_dot_of_the_chosen_viewer() {
    let mut share = Share::with(3);
    share.choose(1);
    let pressed = Spot { x: 0, y: u16::MAX, pressed: true };
    let mut lengths = vec![];
    for spot in [Some(SPOT), Some(pressed), None] {
        let dot = share.viewers[1].point(spot).unwrap();
        assert!(dot.len() <= MAX_POINTING);
        lengths.push(dot.len());
        assert_eq!(share.keys.hear(&dot), Ok(Pointing::Dot(spot)));
        for other in [0, 2] {
            assert_eq!(share.viewers[other].hear(&dot), Ok(Pointing::Dot(spot)));
            assert_eq!(share.viewers[other].hear(&dot), Err(Error::Invalid), "only once");
        }
    }
    lengths.dedup();
    assert_eq!(lengths.len(), 1, "the length tells the server nothing");
}

#[test]
fn nobody_else_can_point() {
    let mut share = Share::with(2);
    assert_eq!(share.viewers[0].point(Some(SPOT)), Err(Error::NotAllowed), "nobody was chosen");
    share.choose(0);
    assert_eq!(share.viewers[1].point(Some(SPOT)), Err(Error::NotAllowed));

    // Each of them believes for now that it may.
    let dot = share.viewers[0].point(Some(SPOT)).unwrap();
    share.choose(1);
    assert_eq!(share.keys.hear(&dot), Err(Error::NotAllowed), "passed on to someone else");
    assert_eq!(share.viewers[1].hear(&dot), Err(Error::NotAllowed));
    assert_eq!(share.viewers[0].point(Some(SPOT)), Err(Error::NotAllowed));
    let dot = share.viewers[1].point(Some(SPOT)).unwrap();
    assert_eq!(share.keys.hear(&dot), Ok(Pointing::Dot(Some(SPOT))));
}

#[test]
fn it_ends_when_the_sharer_says_so() {
    let mut share = Share::with(2);
    share.choose(0);
    let late = share.viewers[0].point(Some(SPOT)).unwrap();
    share.say(None);
    assert_eq!(share.keys.hear(&late), Err(Error::NotAllowed));
    assert_eq!(share.viewers[1].hear(&late), Err(Error::NotAllowed));
    assert_eq!(share.viewers[0].point(Some(SPOT)), Err(Error::NotAllowed));
}

#[test]
fn nobody_points_while_the_picture_is_covered() {
    let mut share = Share::with(2);
    share.choose(0);
    let late = share.viewers[0].point(Some(SPOT)).unwrap();
    share.say(Some(Pointer { who: share.who[0], rests: true }));
    assert_eq!(share.keys.hear(&late), Err(Error::NotAllowed));
    assert_eq!(share.viewers[1].hear(&late), Err(Error::NotAllowed));
    assert_eq!(share.viewers[0].point(Some(SPOT)), Err(Error::NotAllowed));
    let back = share.viewers[0].point(None).unwrap();
    assert_eq!(share.keys.hear(&back), Ok(Pointing::Dot(None)), "they can give it back");
    share.choose(0);
    let dot = share.viewers[0].point(Some(SPOT)).unwrap();
    assert_eq!(share.viewers[1].hear(&dot), Ok(Pointing::Dot(Some(SPOT))));
}

#[test]
fn each_epoch_needs_a_new_word() {
    let mut share = Share::with(2);
    share.choose(0);
    let old = share.viewers[0].point(Some(SPOT)).unwrap();
    share.change(&[]);
    assert_eq!(share.keys.hear(&old), Err(Error::Invalid));
    assert_eq!(share.viewers[1].hear(&old), Err(Error::Invalid));
    assert_eq!(share.viewers[0].point(Some(SPOT)), Err(Error::NotAllowed));
    share.choose(0);
    let dot = share.viewers[0].point(Some(SPOT)).unwrap();
    assert_eq!(share.keys.hear(&dot), Ok(Pointing::Dot(Some(SPOT))));
}

#[test]
fn only_a_viewer_can_be_chosen() {
    let mut share = Share::with(1);
    share.choose(0);
    let may = |who| Some(Pointer { who, rests: false });
    assert_eq!(share.keys.let_point(may(share.sharer)), Err(Error::NotAllowed));
    assert_eq!(share.keys.let_point(may(common::identity())), Err(Error::NotInGroup));
    // The one before is over in any case.
    let dot = share.viewers[0].point(Some(SPOT)).unwrap();
    assert_eq!(share.keys.hear(&dot), Err(Error::NotAllowed));
}

#[test]
fn it_also_ends_while_a_change_waits() {
    let mut share = Share::with(2);
    share.choose(0);
    let dot = share.viewers[0].point(Some(SPOT)).unwrap();
    let new = device();
    let add = share.propose(new.identity(), &new.key_package().unwrap());
    share.keys.set_proposals(share.keys.epoch().unwrap(), &[add]).unwrap();
    assert_eq!(share.keys.let_point(None), Err(Error::NotAllowed), "no message in between");
    assert_eq!(share.keys.hear(&dot), Err(Error::NotAllowed));
}

#[test]
fn a_changed_app_cannot_choose_itself_or_send_anything_else() {
    let mut share = Share::with(1);
    let rogue = PlainDevice::new();
    let add = share.propose(rogue.identity, &rogue.key_package());
    let welcome = share.change(&[add]).unwrap();
    let mut group = rogue.join(&welcome);
    let mut send = |text: &[u8]| {
        common::bytes(group.create_message(&rogue.provider, &rogue.signer, text).unwrap())
    };

    let mut may = vec![1, 1, 1];
    may.extend(rogue.identity.user.as_bytes());
    may.extend(rogue.identity.session.as_bytes());
    let itself = send(&may);
    assert_eq!(share.viewers[0].hear(&itself), Err(Error::NotAllowed));
    assert_eq!(share.keys.hear(&itself), Err(Error::NotAllowed));
    let dot = send(&[1, 2, 1, 0, 0, 0, 0]);
    assert_eq!(share.viewers[0].hear(&dot), Err(Error::NotAllowed));

    share.say(Some(Pointer { who: rogue.identity, rests: false }));
    for broken in [&b""[..], &[1], &[2, 2, 1, 0, 0, 0, 0], &[1, 2, 3, 0, 0, 0, 0], &[1, 2, 1, 0]] {
        let message = send(broken);
        assert_eq!(share.viewers[0].hear(&message), Err(Error::Invalid));
    }
    assert_eq!(share.viewers[0].hear(&send(&[0; 2000])), Err(Error::TooLarge));
    // With a part that the server could read.
    group.set_aad(b"here".to_vec());
    let dot = group.create_message(&rogue.provider, &rogue.signer, &[1, 2, 1, 0, 0, 0, 0]);
    assert_eq!(share.viewers[0].hear(&common::bytes(dot.unwrap())), Err(Error::NotAllowed));
    // And none of that did any harm.
    let dot = group.create_message(&rogue.provider, &rogue.signer, &[1, 2, 1, 0, 0, 0, 0]);
    let dot = common::bytes(dot.unwrap());
    let spot = Spot { x: 0, y: 0, pressed: false };
    assert_eq!(share.viewers[0].hear(&dot), Ok(Pointing::Dot(Some(spot))));
}

#[test]
fn a_hidden_commit_is_refused() {
    use openmls::prelude::{MIXED_CIPHERTEXT_WIRE_FORMAT_POLICY, MlsGroupJoinConfig};
    let mut share = Share::with(1);
    let rogue = PlainDevice::new();
    let add = share.propose(rogue.identity, &rogue.key_package());
    let welcome = share.change(&[add]).unwrap();
    let mut group = rogue.join(&welcome);
    let config = MlsGroupJoinConfig::builder()
        .wire_format_policy(MIXED_CIPHERTEXT_WIRE_FORMAT_POLICY)
        .build();
    group
        .set_configuration(openmls::prelude::OpenMlsProvider::storage(&rogue.provider), &config)
        .unwrap();
    let commit = group
        .self_update(
            &rogue.provider,
            &rogue.signer,
            openmls::prelude::LeafNodeParameters::default(),
        )
        .unwrap();
    let commit = common::bytes(commit.into_commit());
    let before = share.viewers[0].epoch().unwrap();
    for refused in [share.viewers[0].hear(&commit), share.keys.hear(&commit)] {
        assert!(refused.is_err());
    }
    assert_eq!(share.viewers[0].epoch().unwrap(), before);
}

#[test]
fn whispers_and_terminals_have_no_pointing() {
    let (server, channel) = (Server::new(), Uuid::new_v4());
    for create in [Whispering::create, Whispering::create_for_terminal] {
        let mut keys = create(device(), server.call, channel).unwrap().0;
        assert_eq!(keys.let_point(None), Err(Error::NotAllowed));
        assert_eq!(keys.hear(&[]), Err(Error::NotAllowed));
    }
}
