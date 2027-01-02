//! The messages of a shared terminal: who can open them, and what must be refused.

mod common;

use std::sync::Arc;

use common::{PlainDevice, Server, bytes, device};
use null9_call_keys::{Commit, Device, Error, Identity, Listening, Opened, Welcome, Whispering};
use openmls::prelude::{MlsMessageBodyIn, ProcessedMessageContent, ProtocolMessage};
use uuid::Uuid;

/// Someone who shares a terminal.
struct Terminal {
    server: Server,
    channel: Uuid,
    sharer: Identity,
    group: Whispering,
}

impl Terminal {
    fn new() -> Self {
        let (server, channel, sharer) = (Server::new(), Uuid::new_v4(), device());
        let group = Whispering::create_for_terminal(sharer.clone(), server.call, channel);
        Self { server, channel, sharer: sharer.identity(), group: group.unwrap().0 }
    }

    fn add(&mut self, owner: Identity, package: &[u8]) -> Vec<u8> {
        let offer = self.group.offer(owner, package).unwrap();
        self.group.let_in(&offer.reference).unwrap();
        self.server.add(self.group.epoch().unwrap(), package)
    }

    fn commit(&mut self, proposals: &[Vec<u8>]) -> Commit {
        let epoch = self.group.epoch().unwrap();
        self.group.set_proposals(epoch, proposals).unwrap();
        let sent = self.group.commit().unwrap();
        self.group.receive_commit(epoch, &sent.commit).unwrap();
        sent
    }

    fn join(&self, device: Arc<Device>, sent: Commit) -> Listening {
        let welcome = Welcome {
            epoch: self.group.epoch().unwrap(),
            confirmation_tag: self.group.confirmation_tag().unwrap(),
            message: sent.welcome.unwrap(),
        };
        let (call, channel) = (self.server.call, self.channel);
        Listening::join_terminal(device, call, channel, self.sharer, &welcome).unwrap()
    }

    /// Lets one more device watch.
    fn viewer(&mut self) -> Listening {
        let new = device();
        let add = self.add(new.identity(), &new.key_package().unwrap());
        let sent = self.commit(&[add]);
        self.join(new, sent)
    }
}

fn open(viewer: &mut Listening, message: &[u8]) -> Result<String, String> {
    match viewer.open(message) {
        Ok(Opened::Content(content)) => Ok(String::from_utf8(content.to_vec()).unwrap()),
        Ok(Opened::Early) => Err("early".into()),
        Ok(Opened::Late) => Err("late".into()),
        Err(error) => Err(error.to_string()),
    }
}

#[test]
fn viewers_open_each_message_once() {
    let mut terminal = Terminal::new();
    let mut viewer = terminal.viewer();
    let [first, _lost, third] = ["one", "two", "three"].map(|content| {
        let sealed = terminal.group.seal(content.as_bytes()).unwrap();
        assert!(!sealed.windows(content.len()).any(|part| part == content.as_bytes()));
        sealed
    });
    assert_eq!(open(&mut viewer, &first), Ok("one".into()));
    assert!(open(&mut viewer, &first).is_err(), "sent twice");
    // The second one is lost.
    assert_eq!(open(&mut viewer, &third), Ok("three".into()));
    let mut damaged = terminal.group.seal(b"four").unwrap();
    *damaged.last_mut().unwrap() ^= 1;
    assert!(open(&mut viewer, &damaged).is_err());
    // One that is refused harms nothing.
    let next = terminal.group.seal(b"five").unwrap();
    assert_eq!(open(&mut viewer, &next), Ok("five".into()));
}

#[test]
fn after_a_thousand_lost_messages_only_a_change_of_the_group_helps() {
    let mut terminal = Terminal::new();
    let mut viewer = terminal.viewer();
    let mut skip = |count| {
        (0..count).for_each(|_| drop(terminal.group.seal(b"lost").unwrap()));
        terminal.group.seal(b"next").unwrap()
    };
    assert_eq!(open(&mut viewer, &skip(1000)), Ok("next".into()));
    assert_eq!(open(&mut viewer, &skip(1001)), Err("Invalid".into()));
    assert_eq!(
        open(&mut terminal.viewer(), &terminal.group.seal(b"new").unwrap()),
        Ok("new".into())
    );
}

#[test]
fn whoever_comes_later_or_was_taken_out_opens_nothing() {
    let mut terminal = Terminal::new();
    let mut first = terminal.viewer();
    let before = terminal.group.seal(b"before").unwrap();

    let new = device();
    let add = terminal.add(new.identity(), &new.key_package().unwrap());
    let epoch = terminal.group.epoch().unwrap();
    first.set_proposals(epoch, std::slice::from_ref(&add)).unwrap();
    terminal.group.set_proposals(epoch, std::slice::from_ref(&add)).unwrap();
    // Someone is about to come, so the content waits for the commit.
    assert_eq!(terminal.group.seal(b"x"), Err(Error::NotAllowed));
    let sent = terminal.commit(&[add]);
    let commit = sent.commit.clone();
    let mut second = terminal.join(new, sent);
    let after = terminal.group.seal(b"after").unwrap();
    assert_eq!(open(&mut second, &before), Err("late".into()));
    // The message can overtake the commit.
    assert_eq!(open(&mut first, &after), Err("early".into()));
    first.receive_commit(epoch, &commit).unwrap();
    assert_eq!(open(&mut first, &after), Ok("after".into()));
    assert_eq!(open(&mut first, &before), Err("late".into()));

    let epoch = terminal.group.epoch().unwrap();
    let sent = terminal.commit(&[terminal.server.remove(epoch, 1)]);
    let secret = terminal.group.seal(b"secret").unwrap();
    assert_eq!(open(&mut first, &secret), Err("early".into()));
    // Even with the commit that takes it out.
    let _ = first.receive_commit(epoch, &sent.commit);
    assert_eq!(open(&mut first, &secret), Err("Stopped".into()));
}

#[test]
fn only_the_one_who_shares_is_believed() {
    let mut terminal = Terminal::new();
    let (viewer, plain) = (device(), PlainDevice::new());
    let adds = [
        terminal.add(viewer.identity(), &viewer.key_package().unwrap()),
        terminal.add(plain.identity, &plain.key_package()),
    ];
    let sent = terminal.commit(&adds);
    let mut faker = plain.join(sent.welcome.as_ref().unwrap());
    let mut watching = terminal.join(viewer, sent);

    // Another viewer with a changed app does all of it right, but is not the first.
    let heading = [b"null9 terminal v1", &terminal.server.call.group_id.as_bytes()[..]].concat();
    faker.set_aad(heading.clone());
    let fake = bytes(faker.create_message(&plain.provider, &plain.signer, b"fake").unwrap());
    assert_eq!(open(&mut watching, &fake), Err("NotAllowed".into()));

    // Another app has to find exactly this, so the heading can never change.
    let real = terminal.group.seal(b"real").unwrap();
    let message = null9_call_keys::rules::read(&real, null9_call_keys::MAX_MESSAGE).unwrap();
    let MlsMessageBodyIn::PrivateMessage(message) = message else { panic!("not sealed") };
    let message = ProtocolMessage::PrivateMessage(message);
    let opened = faker.process_message(&plain.provider, message).unwrap();
    assert_eq!(opened.aad(), heading);
    let ProcessedMessageContent::ApplicationMessage(content) = opened.into_content() else {
        panic!("not a message")
    };
    assert_eq!(content.into_bytes(), b"real");
    assert_eq!(open(&mut watching, &real), Ok("real".into()));
}

#[test]
fn nothing_fits_another_kind_of_group() {
    let (mut terminal, mut other) = (Terminal::new(), Terminal::new());
    let (mut viewer, mut stranger) = (terminal.viewer(), other.viewer());
    let sealed = terminal.group.seal(b"text").unwrap();
    assert_eq!(open(&mut stranger, &sealed), Err("WrongGroup".into()));
    // There are no keys for a picture or a sound.
    assert_eq!(terminal.group.media_key().err(), Some(Error::NotAllowed));
    assert_eq!(terminal.group.sound_key().err(), Some(Error::NotAllowed));
    assert_eq!(viewer.media_key().err(), Some(Error::NotAllowed));
    assert_eq!(viewer.voice_key().err(), Some(Error::NotAllowed));

    // A shared screen has no messages, and takes none, not even with the same members.
    let new = device();
    let add = terminal.add(new.identity(), &new.key_package().unwrap());
    let sent = terminal.commit(&[add]);
    let welcome = Welcome {
        epoch: terminal.group.epoch().unwrap(),
        confirmation_tag: terminal.group.confirmation_tag().unwrap(),
        message: sent.welcome.unwrap(),
    };
    let (call, channel) = (terminal.server.call, terminal.channel);
    let mut screen = Listening::join_share(new, call, channel, terminal.sharer, &welcome).unwrap();
    let sealed = terminal.group.seal(b"text").unwrap();
    assert_eq!(open(&mut screen, &sealed), Err("NotAllowed".into()));
    let mut share = Whispering::create_for_share(device(), call, channel).unwrap().0;
    assert_eq!(share.seal(b"text"), Err(Error::NotAllowed));

    // Commits and damaged messages are not content.
    assert!(open(&mut viewer, &sent.commit).is_err());
    for length in 0..sealed.len() {
        assert!(open(&mut viewer, &sealed[..length]).is_err());
    }
}
