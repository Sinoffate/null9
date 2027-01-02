//! The private messages of one account on this device: the groups with their keys, the
//! history, and what waits to be sent, all in one sealed file. What it must do, and why, is
//! in `docs/direct-messages.md`, and the exact messages are in
//! `docs/direct-message-interface.md`.
//!
//! Nothing here talks to a server. The app hands over what the server said, and sends what
//! [`Messages::next`] gives it. For each conversation it goes like this:
//!
//! 1. [`Messages::join`], if there is a welcome with a higher number than
//!    [`Messages::number`].
//! 2. [`Messages::receive`] with the entries behind that number, and then
//!    [`Messages::caught_up`]. Only now may the server hear that this device has them.
//! 3. [`Messages::next`], and after sending, [`Messages::accepted`], [`Messages::stale`] or
//!    [`Messages::refused`]. Then from the start again.

mod backup;
mod backup_code;
mod content;
mod conversation;
mod copies;
mod error;
mod groups;
mod history;
mod line;
mod news;
mod outbox;
mod packages;
mod prizes;
mod ranges;
mod sealed_file;
mod store;
mod trust;

use std::{
    collections::HashSet,
    path::{Path, PathBuf},
};

use null9_call_keys::{Device, Identity, Person, direct::Kind};
use openmls::prelude::tls_codec::Deserialize as _;
use openmls_basic_credential::SignatureKeyPair;
#[cfg(feature = "changed-app")]
use serde_json::Value;
use uuid::Uuid;

pub use backup::{BackupDraft, BackupPart, BackupPlan, DraftPart, SealedIndex, TakenBack};
pub use backup_code::{BackupCode, BackupKey};
pub use content::{Content, DeviceKey, File, Prize, Text, base64};
pub use conversation::State;
pub use copies::{Copy, Packed};
pub use error::{Error, Result};
pub use groups::{Joining, NewGroup, Offered};
pub use history::{KnownFile, Message, Page, Reaction, Shown, Summary};
pub use line::{Entry, EntryKind, Event};
pub use news::{News, NewsKind};
pub use outbox::{Next, Outgoing, Post, Wait, What};
pub use packages::Packages;
pub use sealed_file::{Opener, Sealer, sealed_size};
pub use trust::Standing;

use store::{Change, Store};

type Rule = null9_call_keys::Error;

/// All private messages of one account on this device.
pub struct Messages {
    store: Store,
    /// Conversations that were read to the end of their line since the program started. A
    /// file from an older copy shows itself before anything is sent.
    caught_up: HashSet<Uuid>,
}

impl Messages {
    /// Opens the file, or makes a new one. `key` seals it and comes from the system's key
    /// store, never from next to the file. `device` is what [`Device::save`] gave.
    ///
    /// With another sign-in than before, the history and the known devices stay, and every
    /// conversation waits until this device is added again.
    pub fn open(path: &Path, key: &[u8; 32], me: Identity, device: &[u8]) -> Result<Self> {
        // Checks that both halves of the key belong together.
        Device::load(me, device)?;
        let signer = SignatureKeyPair::tls_deserialize_exact(device).map_err(|_| Rule::Invalid)?;
        let me = Person { identity: me, device_key: signer.to_public_vec() };
        Ok(Self { store: Store::open(path, key, me, signer)?, caught_up: HashSet::new() })
    }

    /// Deletes a closed file and everything that a crash may have left next to it. Delete its
    /// key first.
    pub fn delete(path: &Path) -> Result<()> {
        store::delete(path)
    }

    fn change<T>(&mut self, work: impl FnOnce(&Change) -> Result<T>) -> Result<T> {
        self.store.change(|change| {
            let done = work(change)?;
            // It may have said whose a device is.
            change.believe()?;
            Ok(done)
        })
    }

    /// The public half of this device's key.
    pub fn device_key(&self) -> Vec<u8> {
        self.store.me.device_key.clone()
    }

    /// The key packages to send when the server has `left` unused ones. The same ones again
    /// until [`Messages::packages_kept`].
    pub fn packages(&mut self, left: u32, now: i64) -> Result<Packages> {
        self.change(|change| change.packages(left, now))
    }

    pub fn packages_kept(&mut self) -> Result<()> {
        self.change(|change| change.packages_kept())
    }

    /// Call it once every welcome that the server had was used. After that, nobody who
    /// takes over the device can open a welcome for an old last resort.
    pub fn forget_old_packages(&mut self, now: i64) -> Result<()> {
        self.change(|change| change.forget_old_packages(now))
    }

    /// Makes the group of a new conversation, with every device that the server named.
    pub fn start(
        &mut self,
        kind: Kind,
        offered: &[Offered],
        server_key: [u8; 32],
    ) -> Result<NewGroup> {
        self.change(|change| change.start(kind, offered, server_key))
    }

    /// Makes a new group for a conversation whose group is lost.
    pub fn start_again(
        &mut self,
        conversation: Uuid,
        offered: &[Offered],
        server_key: [u8; 32],
    ) -> Result<NewGroup> {
        self.change(|change| change.start_again(conversation, offered, server_key))
    }

    /// Takes the server's answer to a new group. `group_id` is the one that the conversation
    /// has now, and `before` the last number of the line before this group.
    pub fn started(
        &mut self,
        nonce: Uuid,
        conversation: Uuid,
        group_id: Uuid,
        before: u64,
        now: i64,
    ) -> Result<()> {
        self.caught_up.remove(&conversation);
        self.change(|change| change.started(nonce, conversation, group_id, before, now))
    }

    /// Forgets a new group that the server never got, or that it refused.
    pub fn never_started(&mut self, nonce: Uuid) -> Result<()> {
        self.change(|change| change.never_started(nonce))
    }

    /// The new groups that the server has not answered for. Send them again.
    pub fn unanswered(&self) -> Result<Vec<NewGroup>> {
        self.store.look(|change| change.unanswered())
    }

    /// The last entry that is safe in the file, or `None` for an unknown conversation.
    pub fn number(&self, conversation: Uuid) -> Result<Option<u64>> {
        self.store.look(|change| Ok(change.find(conversation)?.map(|found| found.number)))
    }

    pub fn state(&self, conversation: Uuid) -> Result<State> {
        self.store.look(|change| Ok(change.conversation(conversation)?.state))
    }

    /// The person wants to go on after a server broke a rule. This device then asks to be
    /// put back, like after a fault.
    pub fn try_again(&mut self, conversation: Uuid) -> Result<()> {
        self.change(|change| change.try_again(conversation))
    }

    /// Joins with a welcome, and returns whose device made it. After an error the server has
    /// to put this device back.
    pub fn join(
        &mut self,
        conversation: Uuid,
        kind: Kind,
        joining: &Joining,
        now: i64,
    ) -> Result<Identity> {
        self.caught_up.remove(&conversation);
        self.change(|change| change.join(conversation, kind, joining, now))
    }

    /// Takes the next entries of a line. The keys of a message are gone once it was read, so
    /// it is in the file by then.
    pub fn receive(
        &mut self,
        conversation: Uuid,
        entries: &[Entry],
        now: i64,
    ) -> Result<Vec<Event>> {
        let done = self.change(|change| change.receive(conversation, entries, now));
        if done.is_err() {
            self.caught_up.remove(&conversation);
        }
        done
    }

    /// Says that the line ends at `last`. Nothing is sent before that is reached.
    /// The place of a message whose contents are still on their way does not count, if only
    /// messages come after it: an app may name the entry before it, so that nobody can hold
    /// up a removal with places.
    pub fn caught_up(&mut self, conversation: Uuid, last: u64) -> Result<()> {
        if self.number(conversation)?.is_none_or(|number| number < last) {
            self.caught_up.remove(&conversation);
            return Err(Error::NotCaughtUp);
        }
        self.caught_up.insert(conversation);
        Ok(())
    }

    /// What to send next. The same again until the server's answer was handed over. `tidy`
    /// also makes the commit for a removal that is open, even if there is nothing to write.
    pub fn next(&mut self, conversation: Uuid, now: i64, tidy: bool) -> Result<Next> {
        let is_caught_up = self.caught_up.contains(&conversation);
        self.change(|change| {
            if let Some(wait) = Change::wait(&change.conversation(conversation)?) {
                return Ok(Next::Wait(wait));
            }
            if !is_caught_up {
                return Err(Error::NotCaughtUp);
            }
            change.next(conversation, now, tidy)
        })
    }

    /// The server took it as entry `number`.
    pub fn accepted(
        &mut self,
        conversation: Uuid,
        nonce: Uuid,
        number: u64,
        sent_at: i64,
    ) -> Result<()> {
        if self.change(|change| change.accepted(conversation, nonce, number, sent_at))? {
            self.caught_up.remove(&conversation);
        }
        Ok(())
    }

    /// The sealed bytes of a message of this device that the server gave a place, for as long
    /// as its entry was not read here.
    pub fn sealed(&self, conversation: Uuid, nonce: Uuid) -> Result<Option<Vec<u8>>> {
        self.store.look(|change| change.sealed(conversation, nonce))
    }

    /// The server answered `stale`. Read the line, and ask [`Messages::next`] again.
    pub fn stale(&mut self, conversation: Uuid) -> Result<()> {
        self.caught_up.remove(&conversation);
        self.change(|change| change.stale(conversation))
    }

    /// The server answered that it will never take this.
    pub fn refused(&mut self, conversation: Uuid, nonce: Uuid) -> Result<()> {
        self.change(|change| change.refused(conversation, nonce))
    }

    /// Puts a message into the outbox, and returns its id. `now` is this device's clock.
    pub fn write(&mut self, conversation: Uuid, content: &Content, now: i64) -> Result<Uuid> {
        if content.has_own_call() {
            // Those have calls of their own, which check more.
            return Err(Rule::NotAllowed.into());
        }
        self.change(|change| change.write(conversation, content, now))
    }

    /// The same with an id that the app chose, because it showed the message before it could
    /// be written, such as while its files were on their way. Does nothing if the message is
    /// here already, so an app that isn't sure can do it again.
    pub fn write_as(
        &mut self,
        conversation: Uuid,
        id: Uuid,
        content: &Content,
        now: i64,
    ) -> Result<()> {
        if content.has_own_call() {
            return Err(Rule::NotAllowed.into());
        }
        self.change(|change| {
            let waits = change.outgoing(conversation)?.iter().any(|one| one.id == id);
            if waits || change.message(conversation, id)?.is_some() {
                return Ok(());
            }
            let made = change.write(conversation, content, now)?;
            change.db.execute("UPDATE outbox SET id = ?2 WHERE id = ?1", [made, id])?;
            Ok(())
        })
    }

    /// The texts that wait in the outbox, oldest first.
    pub fn outgoing(&self, conversation: Uuid) -> Result<Vec<Outgoing>> {
        self.store.look(|change| change.outgoing(conversation))
    }

    /// Sends a refused message once more.
    pub fn retry(&mut self, conversation: Uuid, message: Uuid) -> Result<()> {
        self.change(|change| change.retry(conversation, message))
    }

    /// Drops a message that waits. Fails with [`Error::OnItsWay`] if the server may have it.
    pub fn discard(&mut self, conversation: Uuid, message: Uuid) -> Result<()> {
        self.change(|change| change.discard(conversation, message))
    }

    /// Sends a game key to the other person of a pair, as the message `id`. `agreed` are those
    /// of their devices that the giver wants to send it to without having compared codes. A
    /// device that is neither verified nor agreed to holds the key back whenever that is
    /// found out, and then it waits in [`Messages::outgoing`] as refused.
    ///
    /// Keep the key elsewhere until [`Messages::has_got`]. The history here never has it.
    pub fn give(
        &mut self,
        conversation: Uuid,
        id: Uuid,
        prize: &Prize,
        agreed: &[DeviceKey],
        now: i64,
    ) -> Result<()> {
        self.change(|change| change.give(conversation, id, prize, agreed, now))
    }

    /// The giver agreed to send a key that was held back to these devices too.
    pub fn give_anyway(
        &mut self,
        conversation: Uuid,
        id: Uuid,
        agreed: &[DeviceKey],
    ) -> Result<()> {
        self.change(|change| change.give_anyway(conversation, id, agreed))
    }

    /// The server did not take what has this nonce now, though it may later. A key that it
    /// carries waits as refused then, until the giver tries it again. Nothing else changes.
    pub fn hold_prize(&mut self, conversation: Uuid, nonce: Uuid) -> Result<()> {
        self.change(|change| change.hold_prize(conversation, nonce))
    }

    /// Whether the app of whoever won said that it has the key of this message.
    pub fn has_got(&self, conversation: Uuid, id: Uuid) -> Result<bool> {
        self.store.look(|change| change.has_got(conversation, id))
    }

    /// Tells the giver of every key that came here that it did, and returns how many were
    /// new. Not while the conversation is still a request, because an answer accepts it.
    pub fn say_got(&mut self, conversation: Uuid, now: i64) -> Result<usize> {
        self.change(|change| change.say_got(conversation, now))
    }

    /// The newest entries of a conversation, or those before the number `before`, oldest
    /// first. It can be a few more than `most`, because a number is never cut in two.
    pub fn entries(&self, conversation: Uuid, before: Option<u64>, most: u32) -> Result<Page> {
        self.store.look(|change| change.entries(conversation, before, most))
    }

    /// Messages with files, the newest first, or those before the number `before`. Voice
    /// messages are left out. Fewer than `most` means that there are no more.
    pub fn with_files(
        &self,
        conversation: Uuid,
        before: Option<u64>,
        most: u32,
    ) -> Result<Vec<Message>> {
        self.store.look(|change| change.with_files(conversation, before, most))
    }

    /// One message as it is now, or `None` if it is not here or was deleted.
    pub fn message(&self, conversation: Uuid, id: Uuid) -> Result<Option<Message>> {
        self.store.look(|change| change.message(conversation, id))
    }

    /// The files of every message that is here and was not deleted, and of those that wait.
    pub fn files(&self) -> Result<Vec<KnownFile>> {
        self.store.look(|change| change.files())
    }

    /// Finds messages with all of these whole words, the newest first. Words in quotation
    /// marks have to stand together.
    pub fn search(&self, words: &str, most: u32) -> Result<Vec<(Uuid, Message)>> {
        self.store.look(|change| change.search(words, most))
    }

    pub fn summary(&self, conversation: Uuid) -> Result<Summary> {
        self.store.look(|change| change.summary(conversation))
    }

    /// Every conversation in the file, also the own one.
    pub fn summaries(&self) -> Result<Vec<Summary>> {
        self.store.look(|change| change.summaries())
    }

    /// The person has read up to `number`, here or on another device. Never goes back.
    pub fn set_read(&mut self, conversation: Uuid, number: u64) -> Result<()> {
        self.change(|change| change.set_read(conversation, number))
    }

    /// Deletes what was written so far, on this device only.
    pub fn empty(&mut self, conversation: Uuid) -> Result<()> {
        self.change(|change| change.empty(conversation))
    }

    /// Deletes everything about a conversation, also its keys. For one that is over.
    /// Does nothing if it is gone already.
    pub fn forget(&mut self, conversation: Uuid) -> Result<()> {
        self.caught_up.remove(&conversation);
        self.change(|change| change.forget(conversation))
    }

    /// Puts news into the history that only the app knows, such as who runs the group now.
    pub fn add_news(
        &mut self,
        conversation: Uuid,
        kind: NewsKind,
        by: Option<Uuid>,
        about: &[Uuid],
        now: i64,
    ) -> Result<()> {
        self.change(|change| {
            let number = change.conversation(conversation)?.number;
            change.add_news(conversation, number, now, kind, by, about, None)
        })
    }

    /// A text that the app keeps in the sealed file.
    pub fn note(&self, name: &str) -> Result<Option<String>> {
        self.store.look(|change| change.note(name))
    }

    pub fn set_note(&mut self, name: &str, text: Option<&str>) -> Result<()> {
        self.change(|change| change.set_note(name, text))
    }

    /// Whether this is one of the person's own devices, with a key that they approved before
    /// and never revoked. It may come back without comparing codes.
    pub fn is_known(&self, offered: &Offered) -> Result<bool> {
        self.store.look(|change| change.is_known(offered))
    }

    /// Whether this person left the conversation or was taken out, and nobody has added them
    /// since. Then only the person may add them, whatever the server says.
    pub fn has_left(&self, conversation: Uuid, user: Uuid) -> Result<bool> {
        self.store.look(|change| change.has_left(conversation, user))
    }

    /// Adds devices, with the key packages that the server just gave out for them.
    pub fn add(&mut self, conversation: Uuid, offered: &[Offered]) -> Result<()> {
        self.change(|change| change.add(conversation, offered))
    }

    /// Takes the person's own other devices out, by their sessions.
    pub fn remove_own(&mut self, conversation: Uuid, sessions: &[Uuid]) -> Result<()> {
        self.change(|change| change.remove_own(conversation, sessions))
    }

    /// Takes someone else out of a group, with all their devices.
    pub fn take_out(&mut self, conversation: Uuid, user: Uuid) -> Result<()> {
        self.change(|change| change.take_out(conversation, user))
    }

    /// Leaves, with all of the person's devices. What was not sent yet never is.
    pub fn leave(&mut self, conversation: Uuid) -> Result<()> {
        self.change(|change| change.leave(conversation))
    }

    /// Everyone who can read this conversation, from the group and not from the server.
    pub fn members(&self, conversation: Uuid) -> Result<Vec<(Person, Standing)>> {
        self.store.look(|change| change.members(conversation))
    }

    /// The code to compare with another device: twelve groups of five digits.
    pub fn code(&self, conversation: Uuid, other: Identity) -> Result<[u32; 12]> {
        self.store.look(|change| change.code(&change.open(conversation)?.1, other))
    }

    /// The person compared the codes and they were the same. `key` is the device key that
    /// was shown with the code, in case the device changed since.
    pub fn compared(&mut self, conversation: Uuid, other: Identity, key: &[u8]) -> Result<()> {
        self.change(|change| {
            let (_, group) = change.open(conversation)?;
            if change.member(&group, other)?.device_key != key {
                return Err(Rule::NotInGroup.into());
            }
            change.verify(other.user, key)
        })
    }

    /// Tells the person's other devices that this one is approved, after
    /// [`Messages::compared`]. Only then may the server hear it too.
    pub fn approve(&mut self, own: Uuid, other: Identity, now: i64) -> Result<()> {
        self.change(|change| change.approve(own, other, now))
    }

    /// The person chose to send even though nobody vouched for this device, or lets someone
    /// stay who had left. See [`Standing::Returned`].
    pub fn send_anyway(&mut self, conversation: Uuid, other: Identity, key: &[u8]) -> Result<()> {
        self.change(|change| {
            let (_, group) = change.open(conversation)?;
            let person = change.member(&group, other)?;
            if person.device_key != key {
                return Err(Rule::NotInGroup.into());
            }
            change.allow(conversation, &person)
        })
    }

    /// Everyone whom this person verified in calls. Replaces what was handed over before.
    /// Their own devices are not taken from here.
    pub fn set_verified(&mut self, all: &[(Uuid, Vec<u8>)]) -> Result<()> {
        self.change(|change| change.set_verified(all))
    }

    /// The person ended the sign-in of a lost device. Tells everyone not to trust its key
    /// any more. End the sign-in first, and then read the own line, `own`, to its end: what
    /// the device did there before was still right. If the server doesn't let the app get
    /// there, revoke with `even_if_behind`. A change by that device then counts as wrong.
    ///
    /// Returns the keys that only this device had approved. Ask the person about those too.
    pub fn revoke(
        &mut self,
        own: Uuid,
        key: &[u8],
        now: i64,
        even_if_behind: bool,
    ) -> Result<Vec<Vec<u8>>> {
        if !even_if_behind && !self.caught_up.contains(&own) {
            return Err(Error::NotCaughtUp);
        }
        self.change(|change| change.revoke(key, now))
    }

    /// Packs the history for another device of this person, which they approved, into a new
    /// sealed file at `path`. Hand it to the server as it is, and then call
    /// [`Messages::send_history`]. After an error there is no file.
    pub fn pack_history(&self, own: Uuid, other: Identity, path: &Path) -> Result<Packed> {
        self.store.look(|change| change.pack_history(own, other, path))
    }

    /// Tells that device where the copy is, and gives it the key. Nobody hears it while a
    /// device that the person has not approved is in their own group.
    pub fn send_history(
        &mut self,
        own: Uuid,
        other: Identity,
        file: &File,
        now: i64,
    ) -> Result<()> {
        self.change(|change| change.send_history(own, other, file, now))
    }

    /// The copies that wait for this device, oldest first. Only from devices that the person
    /// approved, and only once they approved this one.
    ///
    /// Before taking one, read every line that has a welcome for this device.
    pub fn copies(&self, own: Uuid) -> Result<Vec<Copy>> {
        self.store.look(|change| change.copies(own))
    }

    /// Puts everything from a copy into the history that is not there, or nothing after an
    /// error. `number` is that of the [`Copy`], and `sealed` the file from the server.
    /// Returns how many messages are new.
    pub fn take_copy(&mut self, own: Uuid, number: u64, sealed: &Path) -> Result<u64> {
        self.change(|change| change.take_copy(own, number, sealed))
    }

    /// Forgets a copy that the person doesn't want, or that the server doesn't have.
    pub fn drop_copy(&mut self, own: Uuid, number: u64) -> Result<()> {
        self.change(|change| change.drop_copy(own, number))
    }

    /// Whether the person has a locked backup that this device can add to. Not after they
    /// revoked a device, until there is a new code.
    pub fn has_backup(&self, own: Uuid) -> Result<bool> {
        self.store.look(|change| change.has_backup(own))
    }

    /// Uses a new code from now on, and tells the key to the person's other devices. Only
    /// after the person wrote the code down. One that they typed is refused, because a
    /// device that they lost may know its key.
    ///
    /// Then make a whole new backup, with no index for [`Messages::pack_backup`].
    pub fn turn_on_backup(&mut self, own: Uuid, code: &BackupCode, now: i64) -> Result<()> {
        self.change(|change| change.turn_on_backup(own, code, now))
    }

    /// Tells every device to add nothing more. The app then deletes what the server has.
    pub fn turn_off_backup(&mut self, own: Uuid, now: i64) -> Result<()> {
        self.change(|change| change.turn_off_backup(own, now))
    }

    /// What there is to do. `index` is the sealed one from the server, or `None` if it has
    /// none. Fails with [`Error::WrongKey`] if this device can't open it. Never replace it
    /// then without asking the person.
    pub fn plan_backup(&self, own: Uuid, index: Option<&[u8]>) -> Result<BackupPlan> {
        self.store.look(|change| change.plan_backup(own, index))
    }

    /// Seals what is new into files in `folder`. `old` are the parts that the plan asked for,
    /// and where they are. One that could not be loaded can be left out. After an error there
    /// are no new files.
    pub fn pack_backup(
        &self,
        own: Uuid,
        index: Option<&[u8]>,
        old: &[(Uuid, PathBuf)],
        folder: &Path,
    ) -> Result<BackupDraft> {
        self.store.look(|change| change.pack_backup(own, index, old, folder))
    }

    /// Seals the new index, once the server has every part of the draft. `ids` are the ids
    /// that it gave to them, in the same order.
    pub fn seal_backup_index(
        &self,
        own: Uuid,
        draft: BackupDraft,
        ids: &[Uuid],
    ) -> Result<SealedIndex> {
        self.store.look(|change| change.seal_backup_index(own, draft, ids))
    }

    /// The parts to load, to take everything back in. `code` is what the person typed, or
    /// `None` for the key that this device has. A wrong code gives [`Error::WrongKey`].
    pub fn backup_parts(
        &self,
        own: Uuid,
        code: Option<&BackupCode>,
        index: &[u8],
    ) -> Result<Vec<BackupPart>> {
        self.store.look(|change| change.backup_parts(own, code, index))
    }

    /// Puts everything from one part into the history that is not there, or nothing after an
    /// error. What the other parts have shows as missing until they were taken in too.
    pub fn take_backup(
        &mut self,
        own: Uuid,
        code: Option<&BackupCode>,
        index: &[u8],
        part: Uuid,
        sealed: &Path,
    ) -> Result<TakenBack> {
        self.change(|change| change.take_backup(own, code, index, part, sealed))
    }
}

/// What an app does that someone changed. For tests only.
#[cfg(feature = "changed-app")]
impl Messages {
    /// Sends anything at all.
    pub fn write_raw(
        &mut self,
        conversation: Uuid,
        kind: &str,
        body: Value,
        quiet: bool,
        now: i64,
    ) -> Result<Uuid> {
        let Value::Object(mut body) = body else { return Err(Error::Internal) };
        body.insert("kind".into(), kind.into());
        let false_id = body.remove("id").and_then(|id| id.as_str()?.parse::<Uuid>().ok());
        self.change(|change| {
            let id = change.write_body(conversation, &body, quiet, true, &[], now)?;
            if let Some(false_id) = false_id {
                change.db.execute("UPDATE outbox SET id = ?2 WHERE id = ?1", [id, false_id])?;
            }
            Ok(id)
        })
    }

    /// Whether any table still has this text.
    pub fn holds(&self, text: &str) -> bool {
        let places = [
            ("message", "content"),
            ("outbox", "content"),
            ("outbox", "plan"),
            ("word_content", "c0"),
            ("word_data", "block"),
            ("note", "text"),
        ];
        places.iter().any(|(table, column)| {
            let question = format!(
                "SELECT 1 FROM {table} WHERE instr(CAST({column} AS BLOB), CAST(?1 AS BLOB)) > 0"
            );
            self.store.look(|change| Ok(change.db.prepare(&question)?.exists([text])?)).unwrap()
        })
    }

    /// Seals anything with the key of the backup.
    pub fn seal_backup_raw(&self, own: Uuid, is_index: bool, text: &str) -> Vec<u8> {
        self.store.look(|change| change.seal_backup_raw(own, is_index, text)).unwrap()
    }

    pub fn open_backup_raw(&self, own: Uuid, is_index: bool, sealed: &[u8]) -> String {
        let text = self.store.look(|change| change.open_backup_raw(own, is_index, sealed));
        String::from_utf8(text.unwrap()).unwrap()
    }

    pub fn sha256(&self, bytes: &[u8]) -> Vec<u8> {
        backup_code::sha256(bytes).unwrap()
    }

    /// Whether the next thing to send is about the backup, and sealed already.
    pub fn backup_is_on_its_way(&self, own: Uuid) -> bool {
        let question = "SELECT 1 FROM outbox WHERE conversation = ?1 AND data IS NOT NULL
            AND plan LIKE '%\"backup\"%'";
        self.store.look(|change| Ok(change.db.prepare(question)?.exists([own])?)).unwrap()
    }

    /// Takes a key for one of the person's own, without asking them.
    pub fn trust_without_asking(&mut self, user: Uuid, key: &[u8]) {
        self.change(|change| {
            if key == change.me.device_key {
                change.set_approved(true)
            } else {
                change.verify(user, key)
            }
        })
        .expect("the file can be written");
    }
}
