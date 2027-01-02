//! What waits for the server. A thing keeps its nonce and its bytes until the server
//! answered, so nothing goes out twice, also after the program ended in between.

use null9_call_keys::{Identity, Person, direct::Kind};
use openmls::prelude::{MlsGroup, OpenMlsProvider as _};
use rusqlite::{OptionalExtension as _, params};
use serde_json::{Map, Value};
use uuid::Uuid;

use crate::{
    content::{self, Content, DeviceKey, Text},
    conversation::{Conversation, State},
    error::{Error, Result},
    groups::{Offered, Plan, bytes, leaving},
    store::Change,
    trust::people,
};

type Rule = null9_call_keys::Error;

const DAY: i64 = 24 * 60 * 60 * 1000;
/// A device makes new keys with the first message after this long.
const KEYS_LAST: i64 = 7 * DAY;

/// Something to send, with the nonce that it keeps.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Post {
    pub nonce: Uuid,
    pub group_id: Uuid,
    pub epoch: u64,
    pub what: What,
}

/// Everything in it is sealed or public.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum What {
    Message { message: Vec<u8>, quiet: bool, file_ids: Vec<Uuid> },
    Commit { commit: Vec<u8>, welcome: Option<Vec<u8>>, taken_out: Vec<Uuid> },
    Leave { proposal: Vec<u8> },
}

/// A text of this device that the server does not have yet. Not `Debug`, so that no log can
/// hold it.
#[derive(Clone)]
pub struct Outgoing {
    pub id: Uuid,
    /// By this device's clock.
    pub written_at: i64,
    pub text: Text,
    /// It does not go again by itself.
    pub is_refused: bool,
}

/// What to do for a conversation now.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Next {
    Nothing,
    /// Send this, and then say how it went before asking again.
    Post(Post),
    Wait(Wait),
}

/// Why nothing can be sent.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Wait {
    /// A device is there that nobody vouched for.
    Held,
    /// Ask the server with `put-back`.
    PutBack {
        group_id: Uuid,
        number: u64,
    },
    NotPrivate,
    /// This device is about to be taken out, and someone else has to make that commit.
    Leaving,
    /// The person has not approved this device in their own group yet.
    NotApproved,
    /// This device is not in the group.
    Out,
}

struct Row {
    seq: i64,
    nonce: Uuid,
    what: String,
    plan: String,
    quiet: bool,
    file_ids: String,
    id: Option<Uuid>,
    sent_at: i64,
    count: Option<u64>,
    content: Option<String>,
    data: Option<Vec<u8>>,
    epoch: Option<u64>,
    welcome: Option<Vec<u8>>,
    taken_out: String,
}

/// What takes a place in the line, as it is encrypted and as it stands in the outbox.
fn nothing() -> Result<(Map<String, Value>, String)> {
    let Value::Object(body) = serde_json::to_value(Content::Nothing)? else {
        return Err(Error::Internal);
    };
    let plan = serde_json::to_string(&body)?;
    Ok((body, plan))
}

impl Change<'_> {
    /// The first thing that waits, of those that `which` allows.
    fn waiting(&self, id: Uuid, which: &str) -> Result<Option<Row>> {
        let question = format!(
            "SELECT seq, nonce, what, plan, quiet, file_ids, id, sent_at, count, content, data,
                    epoch, welcome, taken_out
             FROM outbox WHERE conversation = ?1 AND refused = 0 AND {which}
             ORDER BY seq LIMIT 1"
        );
        let row = self
            .db
            .prepare_cached(&question)?
            .query_row([id], |row| {
                Ok(Row {
                    seq: row.get(0)?,
                    nonce: row.get(1)?,
                    what: row.get(2)?,
                    plan: row.get(3)?,
                    quiet: row.get(4)?,
                    file_ids: row.get(5)?,
                    id: row.get(6)?,
                    sent_at: row.get(7)?,
                    count: row.get(8)?,
                    content: row.get(9)?,
                    data: row.get(10)?,
                    epoch: row.get(11)?,
                    welcome: row.get(12)?,
                    taken_out: row.get(13)?,
                })
            })
            .optional()?;
        Ok(row)
    }

    /// Puts a message into the outbox, and returns its id.
    pub fn write(&self, id: Uuid, content: &Content, now: i64) -> Result<Uuid> {
        content.check()?;
        let Value::Object(body) = serde_json::to_value(content)? else {
            return Err(Error::Internal);
        };
        let (quiet, about_devices) = (content.is_quiet(), content.is_about_devices());
        self.write_body(id, &body, quiet, about_devices, &content.file_ids(), now)
    }

    pub fn write_body(
        &self,
        id: Uuid,
        body: &Map<String, Value>,
        quiet: bool,
        about_devices: bool,
        file_ids: &[Uuid],
        now: i64,
    ) -> Result<Uuid> {
        self.conversation(id)?;
        let message = Uuid::new_v4();
        // Fails now if it will be too large, and not when it is its turn.
        content::seal(body, message, u64::MAX, now, quiet)?;
        self.db.execute(
            "INSERT INTO outbox
                (conversation, nonce, what, plan, about_devices, quiet, file_ids, id, sent_at)
             VALUES (?1, ?2, 'message', ?3, ?4, ?5, ?6, ?7, ?8)",
            params![
                id,
                Uuid::new_v4(),
                serde_json::to_string(body)?,
                about_devices,
                quiet,
                serde_json::to_string(file_ids)?,
                message,
                now
            ],
        )?;
        Ok(message)
    }

    /// The texts that wait here, oldest first.
    pub fn outgoing(&self, id: Uuid) -> Result<Vec<Outgoing>> {
        let mut found = self.db.prepare_cached(
            "SELECT id, sent_at, plan, refused FROM outbox
             WHERE conversation = ?1 AND what = 'message' ORDER BY seq",
        )?;
        let rows = found.query_map([id], |row| {
            Ok((row.get(0)?, row.get(1)?, row.get::<_, String>(2)?, row.get(3)?))
        })?;
        let mut all = Vec::new();
        for row in rows {
            let (id, written_at, plan, is_refused) = row?;
            if let Ok(Content::Text(mut text)) = serde_json::from_str(&plan) {
                // Nothing shows it here, because its giver has it elsewhere.
                if let Some(prize) = &mut text.prize {
                    prize.key = None;
                }
                all.push(Outgoing { id, written_at, text, is_refused });
            }
        }
        Ok(all)
    }

    /// Sends a refused message once more.
    pub fn retry(&self, id: Uuid, message: Uuid) -> Result<()> {
        self.db.execute(
            "UPDATE outbox SET refused = 0 WHERE conversation = ?1 AND id = ?2",
            [id, message],
        )?;
        Ok(())
    }

    /// Drops a message that waits, unless the server may have it already.
    pub fn discard(&self, id: Uuid, message: Uuid) -> Result<()> {
        let found: Option<(i64, bool, Option<u64>)> = self
            .db
            .query_row(
                "SELECT seq, data IS NOT NULL, count FROM outbox
                 WHERE conversation = ?1 AND id = ?2",
                [id, message],
                |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
            )
            .optional()?;
        let Some((seq, is_made, count)) = found else { return Ok(()) };
        if is_made {
            return Err(Error::OnItsWay);
        }
        self.forget_agreed(message)?;
        let Some(count) = count else {
            self.db.execute("DELETE FROM outbox WHERE seq = ?1", [seq])?;
            return Ok(());
        };
        // Others would think that the server held it back, so something empty takes its place.
        let (body, plan) = nothing()?;
        self.db.execute(
            "UPDATE outbox SET plan = ?2, content = ?3, quiet = 1, file_ids = '[]', refused = 0
             WHERE seq = ?1",
            params![seq, plan, content::seal(&body, message, count, 0, true)?],
        )?;
        Ok(())
    }

    fn plan(&self, id: Uuid, plan: &Plan) -> Result<()> {
        self.db.execute(
            "INSERT INTO outbox (conversation, nonce, what, plan) VALUES (?1, ?2, 'commit', ?3)",
            params![id, Uuid::new_v4(), serde_json::to_string(plan)?],
        )?;
        Ok(())
    }

    /// In the own group, only an approved device may make commits.
    fn check_may_change(&self, conversation: &Conversation) -> Result<()> {
        if matches!(conversation.kind, Kind::Own(_)) && !self.am_approved()? {
            return Err(Error::NotApproved);
        }
        Ok(())
    }

    /// Adds devices with the key packages that the server just gave out for them.
    pub fn add(&self, id: Uuid, offered: &[Offered]) -> Result<()> {
        let (conversation, group) = self.open(id)?;
        self.check_may_change(&conversation)?;
        for one in offered {
            self.check_offer(conversation.kind, one)?;
        }
        let me = self.me.identity.user;
        // It wouldn't know about the warning, and would send.
        if !matches!(conversation.kind, Kind::Own(_))
            && offered.iter().any(|one| one.identity.user == me)
            && self.is_held(id, &group)?
        {
            return Err(Error::Held);
        }
        let add =
            offered.iter().map(|one| (one.identity.to_string(), one.key_package.clone())).collect();
        self.plan(id, &Plan { add, ..Plan::default() })
    }

    /// Takes the person's own other devices out.
    pub fn remove_own(&self, id: Uuid, sessions: &[Uuid]) -> Result<()> {
        let (conversation, _) = self.open(id)?;
        self.check_may_change(&conversation)?;
        if sessions.contains(&self.me.identity.session) {
            return Err(Rule::NotAllowed.into());
        }
        self.plan(id, &Plan { remove: sessions.to_vec(), ..Plan::default() })
    }

    /// Takes someone else out of a group, with all their devices.
    pub fn take_out(&self, id: Uuid, user: Uuid) -> Result<()> {
        let (conversation, _) = self.open(id)?;
        if conversation.kind != Kind::Group || user == self.me.identity.user {
            return Err(Rule::NotAllowed.into());
        }
        self.plan(id, &Plan { take_out: Some(user), ..Plan::default() })
    }

    /// The person leaves, with all their devices. What was not sent yet never is.
    pub fn leave(&self, id: Uuid) -> Result<()> {
        let (conversation, group) = self.open(id)?;
        if matches!(conversation.kind, Kind::Own(_)) {
            return Err(Rule::NotAllowed.into());
        }
        if self.waiting(id, "what = 'leave'")?.is_some() {
            return Ok(());
        }
        self.db.execute("DELETE FROM outbox WHERE conversation = ?1 AND data IS NULL", [id])?;
        let Identity { user, session } = self.me.identity;
        let others: Vec<_> = people(&group)?
            .into_iter()
            .map(|person| person.identity)
            .filter(|other| other.user == user && other.session != session)
            .map(|other| other.session)
            .collect();
        if !others.is_empty() {
            self.plan(id, &Plan { remove: others, ..Plan::default() })?;
        }
        self.db.execute(
            "INSERT INTO outbox (conversation, nonce, what, plan) VALUES (?1, ?2, 'leave', '')",
            params![id, Uuid::new_v4()],
        )?;
        Ok(())
    }

    /// Tells the own group that a device was approved, and which others are.
    pub fn approve(&self, id: Uuid, other: Identity, now: i64) -> Result<()> {
        let (conversation, group) = self.open(id)?;
        if !matches!(conversation.kind, Kind::Own(_)) {
            return Err(Rule::NotAllowed.into());
        }
        let key = self.member(&group, other)?.device_key;
        if !self.am_approved()? || !self.is_own(&key)? {
            return Err(Error::NotApproved);
        }
        for Person { identity, device_key } in people(&group)? {
            if self.is_own(&device_key)? {
                let Identity { user: user_id, session: session_id } = identity;
                let device_key = DeviceKey(device_key);
                self.write(id, &Content::DeviceApproved { user_id, session_id, device_key }, now)?;
            }
        }
        self.share_backup(id, now)
    }

    /// The person ended the sign-in of one of their devices, and nobody should trust its key
    /// any more. Returns those that only it had approved.
    pub fn revoke(&self, key: &[u8], now: i64) -> Result<Vec<Vec<u8>>> {
        if key == self.me.device_key {
            return Err(Rule::NotAllowed.into());
        }
        let approved = self.approved_only_by(key)?;
        self.give_up_backup(now)?;
        self.distrust(self.me.identity.user, key)?;
        let mut found =
            self.db.prepare("SELECT id FROM conversation WHERE state IN ('open', 'put_back')")?;
        let all: Vec<Uuid> =
            found.query_map([], |row| row.get(0))?.collect::<rusqlite::Result<_>>()?;
        for id in all {
            let device_keys = vec![DeviceKey(key.to_vec())];
            self.write(id, &Content::DeviceRevoked { device_keys }, now)?;
        }
        Ok(approved)
    }

    pub fn wait(conversation: &Conversation) -> Option<Wait> {
        let (group_id, number) = (conversation.group_id, conversation.stopped_at);
        match conversation.state {
            State::Open => None,
            State::PutBack => Some(Wait::PutBack { group_id, number }),
            State::NotPrivate => Some(Wait::NotPrivate),
            State::Out => Some(Wait::Out),
        }
    }

    /// What to send next. With `tidy`, also a removal that nobody has made the commit for,
    /// even if there is nothing to write.
    pub fn next(&self, id: Uuid, now: i64, tidy: bool) -> Result<Next> {
        let (conversation, mut group) = self.open(id)?;
        if let Some(row) = self.waiting(id, "data IS NOT NULL")? {
            return self.post(&conversation, row);
        }
        if leaving(&group).contains(&group.own_leaf_index()) {
            return Ok(Next::Wait(Wait::Leaving));
        }
        if matches!(conversation.kind, Kind::Own(_)) && !self.am_approved()? {
            let has_something = self.waiting(id, "1")?.is_some();
            return Ok(if has_something { Next::Wait(Wait::NotApproved) } else { Next::Nothing });
        }
        while let Some(row) = self.waiting(id, "what = 'commit'")? {
            if let Some(post) = self.make_planned(&conversation, &mut group, row)? {
                return Ok(Next::Post(post));
            }
        }
        if let Some(row) = self.waiting(id, "what = 'leave'")? {
            return self.make_leave(&conversation, &mut group, row);
        }

        self.tell_own_devices(&conversation, &group, now)?;
        if matches!(conversation.kind, Kind::Own(_)) {
            self.correct_backup(id, now)?;
        }
        let held = self.is_held(id, &group)?;
        let message = loop {
            let next =
                self.waiting(id, if held { "about_devices = 1" } else { "what = 'message'" })?;
            // Who may have a key is asked again each time it is sealed. A device that came in
            // between holds it back, and nothing else.
            match next {
                Some(row) if self.holds_back_prize(id, &group, &row)? => {
                    self.refused(id, row.nonce)?;
                }
                next => break next,
            }
        };
        let has_open = group.pending_proposals().next().is_some();
        let has_old_keys = conversation.keys_at.is_none_or(|made| (now - made).abs() > KEYS_LAST);
        let must_commit = conversation.owes_keys
            || (tidy && has_open)
            || (message.is_some() && (has_open || has_old_keys));
        if must_commit {
            self.plan(id, &Plan::default())?;
            let row = self.waiting(id, "what = 'commit'")?.ok_or(Error::Storage)?;
            let post = self.make_planned(&conversation, &mut group, row)?;
            return Ok(Next::Post(post.ok_or(Error::Internal)?));
        }
        if let Some(row) = message {
            return self.encrypt(&conversation, &mut group, row);
        }
        let is_waiting = held && self.waiting(id, "1")?.is_some();
        Ok(if is_waiting { Next::Wait(Wait::Held) } else { Next::Nothing })
    }

    fn holds_back_prize(&self, id: Uuid, group: &MlsGroup, row: &Row) -> Result<bool> {
        let body: Map<String, Value> = serde_json::from_str(&row.plan)?;
        match row.id {
            Some(message) if body.contains_key("prize") => self.is_not_for_all(id, group, message),
            _ => Ok(false),
        }
    }

    fn post(&self, conversation: &Conversation, row: Row) -> Result<Next> {
        let data = row.data.ok_or(Error::Storage)?;
        let what = match row.what.as_str() {
            "message" => What::Message {
                message: data,
                quiet: row.quiet,
                file_ids: serde_json::from_str(&row.file_ids)?,
            },
            "commit" => What::Commit {
                commit: data,
                welcome: row.welcome,
                taken_out: serde_json::from_str(&row.taken_out)?,
            },
            _ => What::Leave { proposal: data },
        };
        let epoch = row.epoch.ok_or(Error::Storage)?;
        let group_id = conversation.group_id;
        Ok(Next::Post(Post { nonce: row.nonce, group_id, epoch, what }))
    }

    /// Makes the commit of a plan, or drops the plan if there is nothing left to do.
    fn make_planned(
        &self,
        conversation: &Conversation,
        group: &mut MlsGroup,
        row: Row,
    ) -> Result<Option<Post>> {
        let plan: Plan = serde_json::from_str(&row.plan)?;
        let is_empty = plan.add.is_empty() && plan.remove.is_empty() && plan.take_out.is_none();
        let Some(made) = self.commit_plan(conversation, group, &plan, is_empty)? else {
            self.db.execute("DELETE FROM outbox WHERE seq = ?1", [row.seq])?;
            return Ok(None);
        };
        let epoch = group.epoch().as_u64();
        self.db.execute(
            "UPDATE outbox SET data = ?2, epoch = ?3, welcome = ?4, taken_out = ?5
             WHERE seq = ?1",
            params![
                row.seq,
                made.commit,
                epoch,
                made.welcome,
                serde_json::to_string(&made.taken_out)?
            ],
        )?;
        let (group_id, nonce) = (conversation.group_id, row.nonce);
        let (commit, welcome, taken_out) = (made.commit, made.welcome, made.taken_out);
        let what = What::Commit { commit, welcome, taken_out };
        Ok(Some(Post { nonce, group_id, epoch, what }))
    }

    fn make_leave(
        &self,
        conversation: &Conversation,
        group: &mut MlsGroup,
        row: Row,
    ) -> Result<Next> {
        let made = group.leave_group(&self.provider, self.signer).map_err(|_| Error::Internal)?;
        let proposal = bytes(&made)?;
        // It counts once it is in the line. Until then, the commits of others are right not
        // to hold it.
        let ours = group
            .pending_proposals()
            .last()
            .map(|proposal| proposal.proposal_reference_ref().clone())
            .ok_or(Error::Internal)?;
        group
            .remove_pending_proposal(self.provider.storage(), &ours)
            .map_err(|_| Error::Storage)?;
        let epoch = group.epoch().as_u64();
        self.db.execute(
            "UPDATE outbox SET data = ?2, epoch = ?3 WHERE seq = ?1",
            params![row.seq, proposal, epoch],
        )?;
        let (group_id, nonce) = (conversation.group_id, row.nonce);
        Ok(Next::Post(Post { nonce, group_id, epoch, what: What::Leave { proposal } }))
    }

    fn encrypt(&self, conversation: &Conversation, group: &mut MlsGroup, row: Row) -> Result<Next> {
        let content = match row.content {
            Some(content) => content,
            None => {
                let count: u64 = self.db.query_row(
                    "UPDATE conversation SET count = count + 1 WHERE id = ?1 RETURNING count",
                    [conversation.id],
                    |row| row.get(0),
                )?;
                debug_assert!(row.count.is_none());
                let id = row.id.ok_or(Error::Storage)?;
                let body: Map<String, Value> = serde_json::from_str(&row.plan)?;
                let content = content::seal(&body, id, count, row.sent_at, row.quiet)?;
                self.db.execute(
                    "UPDATE outbox SET count = ?2, content = ?3 WHERE seq = ?1",
                    params![row.seq, count, content],
                )?;
                content
            }
        };
        let made = group
            .create_message(&self.provider, self.signer, content.as_bytes())
            .map_err(|_| Error::Internal)?;
        let message = bytes(&made)?;
        let epoch = group.epoch().as_u64();
        self.db.execute(
            "UPDATE outbox SET data = ?2, epoch = ?3 WHERE seq = ?1",
            params![row.seq, message, epoch],
        )?;
        let (group_id, nonce) = (conversation.group_id, row.nonce);
        let file_ids = serde_json::from_str(&row.file_ids)?;
        let what = What::Message { message, quiet: row.quiet, file_ids };
        Ok(Next::Post(Post { nonce, group_id, epoch, what }))
    }

    /// After joining, says which other devices here are this person's, and which are not to be
    /// trusted any more.
    fn tell_own_devices(
        &self,
        conversation: &Conversation,
        group: &MlsGroup,
        now: i64,
    ) -> Result<()> {
        // An app that nobody approved has no word on that.
        if !conversation.owes_devices || !self.am_approved()? {
            return Ok(());
        }
        let others: Vec<_> = people(group)?
            .into_iter()
            .filter(|other| other.identity.user == self.me.identity.user && other != self.me)
            .map(|other| other.device_key)
            .collect();
        let (mut known, mut revoked) = (Vec::new(), Vec::new());
        for key in &others {
            if self.is_own(key)? {
                known.push(DeviceKey(key.clone()));
            } else if self.is_revoked(self.me.identity.user, key)? {
                revoked.push(DeviceKey(key.clone()));
            }
        }
        // The own conversation may tell more about the rest later.
        if others.is_empty() || !known.is_empty() || !revoked.is_empty() {
            self.db.execute(
                "UPDATE conversation SET owes_devices = 0 WHERE id = ?1",
                [conversation.id],
            )?;
        }
        if !known.is_empty() {
            self.write(conversation.id, &Content::MyDevices { device_keys: known }, now)?;
        }
        if !revoked.is_empty() {
            self.write(conversation.id, &Content::DeviceRevoked { device_keys: revoked }, now)?;
        }
        Ok(())
    }

    /// The server took it. Returns whether that entry is still to be read.
    pub fn accepted(&self, id: Uuid, nonce: Uuid, number: u64, now: i64) -> Result<bool> {
        let conversation = self.conversation(id)?;
        if number > conversation.number {
            return Ok(true);
        }
        // This device joined again behind that entry, so it never comes.
        let what: Option<String> = self
            .db
            .query_row(
                "SELECT what FROM outbox WHERE conversation = ?1 AND nonce = ?2",
                params![id, nonce],
                |row| row.get(0),
            )
            .optional()?;
        match what.as_deref() {
            // Not a number that is taken: the server is wrong, so it goes again.
            Some("message") if self.is_taken(id, nonce, number)? => self.stale(id)?,
            Some("message") => self.keep_missed(&conversation, nonce, number, now)?,
            Some(_) => self.drop_made(&conversation, nonce)?,
            None => {}
        }
        Ok(false)
    }

    /// The sealed bytes of a message that waits here, for whoever did not get them directly.
    pub fn sealed(&self, id: Uuid, nonce: Uuid) -> Result<Option<Vec<u8>>> {
        let found: Option<Option<Vec<u8>>> = self
            .db
            .query_row(
                "SELECT data FROM outbox
                 WHERE conversation = ?1 AND nonce = ?2 AND what = 'message'",
                [id, nonce],
                |row| row.get(0),
            )
            .optional()?;
        Ok(found.flatten())
    }

    /// The place of this message has ended, so it is sealed again and gets another one. It
    /// keeps its id and its count, for those who have it already.
    pub fn send_again(&self, id: Uuid, nonce: Option<Uuid>) -> Result<()> {
        self.db.execute(
            "UPDATE outbox SET data = NULL, epoch = NULL
             WHERE conversation = ?1 AND nonce = ?2 AND what = 'message'",
            params![id, nonce],
        )?;
        Ok(())
    }

    fn drop_made(&self, conversation: &Conversation, nonce: Uuid) -> Result<()> {
        self.db.execute("DELETE FROM outbox WHERE nonce = ?1", [nonce])?;
        self.drop_commit(conversation)
    }

    fn drop_commit(&self, conversation: &Conversation) -> Result<()> {
        if let Some(mut group) = self.group(conversation.group_id)? {
            group.clear_pending_commit(self.provider.storage())?;
        }
        Ok(())
    }

    /// The line has moved on, so it has to be made again for another epoch.
    pub fn stale(&self, id: Uuid) -> Result<()> {
        self.drop_commit(&self.conversation(id)?)?;
        // Whether new keys are needed at all is asked again.
        self.db.execute(
            "DELETE FROM outbox WHERE conversation = ?1 AND what = 'commit' AND plan = ?2",
            params![id, serde_json::to_string(&Plan::default())?],
        )?;
        self.make_again(id)
    }

    /// The server will never take it. A message stays, marked, for the person to see.
    pub fn refused(&self, id: Uuid, nonce: Uuid) -> Result<()> {
        let conversation = self.conversation(id)?;
        // Its place in the count is free again, if nothing came after it. Otherwise the next
        // message would look as if one was held back.
        let given_back = self.db.execute(
            "UPDATE conversation SET count = count - 1 WHERE id = ?1 AND count =
                (SELECT count FROM outbox WHERE conversation = ?1 AND nonce = ?2)",
            params![id, nonce],
        )?;
        if given_back > 0 {
            self.db.execute(
                "UPDATE outbox SET count = NULL, content = NULL WHERE nonce = ?1",
                [nonce],
            )?;
            // What only filled that place is of no use then.
            self.db.execute(
                "DELETE FROM outbox WHERE nonce = ?1 AND plan = ?2",
                params![nonce, nothing()?.1],
            )?;
        }
        self.db.execute(
            "UPDATE outbox SET refused = 1, data = NULL
             WHERE conversation = ?1 AND nonce = ?2 AND what = 'message'",
            params![id, nonce],
        )?;
        self.db.execute(
            "DELETE FROM outbox WHERE conversation = ?1 AND nonce = ?2 AND what <> 'message'",
            params![id, nonce],
        )?;
        self.drop_commit(&conversation)
    }
}
