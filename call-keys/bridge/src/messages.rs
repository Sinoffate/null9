//! What the app can call for private messages. Every rule is in `null9-messages`; this only
//! changes types. Nothing here may be printed or logged, because it holds what people wrote.
#![forbid(unsafe_code)]

use std::{
    path::Path,
    sync::{Mutex, MutexGuard},
};

use flutter_rust_bridge::frb;
use null9_call_keys::{Call, Identity, direct::Kind};
use null9_messages as library;
use null9_messages::{
    Content, DeviceKey, Error, Event, Messages, Shown, Standing, State, Wait, What,
};
use uuid::Uuid;
use zeroize::Zeroizing;

use crate::api::CallDevice;

/// Why something was not done, as far as the app has to know.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MessageError {
    /// The key does not open the file, or the file is damaged.
    WrongKey,
    /// Another program has the file open.
    InUse,
    /// The server broke a rule, or gave something that can't be used.
    Refused,
    /// This device is not in that conversation.
    NotInConversation,
    /// Entries are missing. Read the line again from where the file ends.
    NotCaughtUp,
    /// An unknown device holds back sending.
    Held,
    /// Only comparing codes helps.
    OnlyCodes,
    /// The person has not approved that device, or not this one.
    NotApproved,
    TooLarge,
    /// The server may have this message already.
    OnItsWay,
    /// A sealed file was changed, or cut short.
    Damaged,
    /// A copy of the history was packed by a later version of the app.
    NewerApp,
    /// The file can't be written, such as when the disk is full. Nothing changed.
    Failed,
}

impl From<Error> for MessageError {
    fn from(error: Error) -> Self {
        match error {
            Error::WrongKey | Error::NotYours => Self::WrongKey,
            Error::InUse => Self::InUse,
            Error::Rule(_) | Error::NotPrivate => Self::Refused,
            Error::NotInConversation => Self::NotInConversation,
            Error::NotCaughtUp | Error::Gap(_) => Self::NotCaughtUp,
            Error::Held => Self::Held,
            Error::OnlyCodes => Self::OnlyCodes,
            Error::NotApproved => Self::NotApproved,
            Error::TooLarge => Self::TooLarge,
            Error::OnItsWay => Self::OnItsWay,
            Error::Damaged => Self::Damaged,
            Error::NewerApp => Self::NewerApp,
            Error::Storage | Error::Internal => Self::Failed,
        }
    }
}

type Answer<T> = Result<T, MessageError>;

fn id(text: &str) -> Answer<Uuid> {
    Uuid::try_parse(text).map_err(|_| MessageError::Refused)
}

fn ids(texts: &[String]) -> Answer<Vec<Uuid>> {
    texts.iter().map(|text| id(text)).collect()
}

fn texts(ids: Vec<Uuid>) -> Vec<String> {
    ids.into_iter().map(|id| id.to_string()).collect()
}

fn device(text: &str) -> Answer<Identity> {
    text.parse().map_err(|_| MessageError::Refused)
}

fn device_keys(keys: Vec<Vec<u8>>) -> Vec<DeviceKey> {
    keys.into_iter().map(DeviceKey).collect()
}

/// Dart has no unsigned numbers.
fn number(number: i64) -> Answer<u64> {
    number.try_into().map_err(|_| MessageError::Refused)
}

/// Every number in the file fits, because SQLite has no larger ones.
fn signed(number: u64) -> i64 {
    number.try_into().unwrap_or(i64::MAX)
}

/// What kind of conversation it is.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ConversationKind {
    /// Only the person's own devices.
    Own,
    Pair,
    Group,
}

fn kind(me: Uuid, kind: ConversationKind, other: Option<&str>) -> Answer<Kind> {
    Ok(match kind {
        ConversationKind::Own => Kind::Own(me),
        ConversationKind::Pair => Kind::Pair(me, id(other.ok_or(MessageError::Refused)?)?),
        ConversationKind::Group => Kind::Group,
    })
}

/// For `PUT /me/key-packages`.
pub struct NewPackages {
    pub packages: Vec<Vec<u8>>,
    pub last_resort: Option<Vec<u8>>,
}

/// A device, as `<user id>:<session id>`, and the key package that the server gave for it.
pub struct OfferedDevice {
    pub identity: String,
    pub key_package: Vec<u8>,
}

fn offered(devices: Vec<OfferedDevice>) -> Answer<Vec<library::Offered>> {
    let one = |one: OfferedDevice| {
        Ok(library::Offered { identity: device(&one.identity)?, key_package: one.key_package })
    };
    devices.into_iter().map(one).collect()
}

/// A `group` for the server, with its `nonce`.
pub struct StartedGroup {
    pub nonce: String,
    pub group_id: String,
    pub group_info: Vec<u8>,
    pub commit: Option<Vec<u8>>,
    pub welcome: Option<Vec<u8>>,
}

impl From<library::NewGroup> for StartedGroup {
    fn from(new: library::NewGroup) -> Self {
        Self {
            nonce: new.nonce.to_string(),
            group_id: new.group_id.to_string(),
            group_info: new.group_info,
            commit: new.commit,
            welcome: new.welcome,
        }
    }
}

/// What `GET /conversations/{id}/welcome` gave.
pub struct ReceivedWelcome {
    pub group_id: String,
    pub epoch: i64,
    pub confirmation_tag: Vec<u8>,
    pub welcome: Vec<u8>,
    pub number: i64,
}

#[derive(Clone, Copy)]
pub enum LineKind {
    Proposal,
    Commit,
    Message,
    Erased,
    Ended,
}

/// One entry of the line, as the server gives it. Times are milliseconds since 1970.
pub struct LineEntry {
    pub number: i64,
    pub kind: LineKind,
    pub group_id: String,
    pub epoch: i64,
    pub from: Option<String>,
    pub nonce: Option<String>,
    pub sent_at: i64,
    pub data: Vec<u8>,
}

impl LineEntry {
    fn read(self) -> Answer<library::Entry> {
        Ok(library::Entry {
            number: number(self.number)?,
            kind: match self.kind {
                LineKind::Proposal => library::EntryKind::Proposal,
                LineKind::Commit => library::EntryKind::Commit,
                LineKind::Message => library::EntryKind::Message,
                LineKind::Erased => library::EntryKind::Erased,
                LineKind::Ended => library::EntryKind::Ended,
            },
            group_id: id(&self.group_id)?,
            epoch: number(self.epoch)?,
            from: self.from.as_deref().map(device).transpose()?,
            nonce: self.nonce.as_deref().map(id).transpose()?,
            sent_at: self.sent_at,
            data: self.data,
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LineEventKind {
    /// Someone else wrote something that notifies. `message_id` is set if it can be read.
    Arrived,
    /// Something quiet from someone else.
    Quiet,
    /// A message of this device has its place now.
    Sent,
    /// Devices came or went.
    Changed,
    Erased,
    /// `user_id` says that `device_keys` are not to be trusted any more, also in calls.
    Revoked,
    /// This device can't use an entry, and has to be put back.
    Stopped,
    /// The server broke a rule.
    NotPrivate,
    /// This device is out.
    Out,
}

/// What happened while reading the line. The history has it already.
pub struct LineEvent {
    pub kind: LineEventKind,
    pub number: i64,
    pub message_id: Option<String>,
    pub user_id: Option<String>,
    pub device_keys: Vec<Vec<u8>>,
}

impl From<Event> for LineEvent {
    fn from(event: Event) -> Self {
        let plain = |kind, number| Self {
            kind,
            number: signed(number),
            message_id: None,
            user_id: None,
            device_keys: vec![],
        };
        match event {
            Event::Message { number, from, id, content, quiet, .. } => {
                let is_text = matches!(content, Some(Content::Text(_)));
                let kind = if quiet { LineEventKind::Quiet } else { LineEventKind::Arrived };
                Self {
                    message_id: id.filter(|_| is_text).map(|id| id.to_string()),
                    user_id: Some(from.identity.user.to_string()),
                    ..plain(kind, number)
                }
            }
            Event::Sent { number, id, .. } => {
                Self { message_id: Some(id.to_string()), ..plain(LineEventKind::Sent, number) }
            }
            Event::Changed { number, .. } => plain(LineEventKind::Changed, number),
            Event::Erased { number, .. } => plain(LineEventKind::Erased, number),
            Event::Revoked { user, keys } => Self {
                user_id: Some(user.to_string()),
                device_keys: keys,
                ..plain(LineEventKind::Revoked, 0)
            },
            Event::Stopped { number } => plain(LineEventKind::Stopped, number),
            Event::NotPrivate { number, .. } => plain(LineEventKind::NotPrivate, number),
            Event::Out { number } => plain(LineEventKind::Out, number),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NextKind {
    Nothing,
    /// Send `post`, and then say how it went.
    Message,
    Commit,
    Leave,
    /// A device is there that nobody vouched for.
    Held,
    /// Ask to be put back, with `group_id` and `number`.
    PutBack,
    NotPrivate,
    /// Someone else has to take this device out.
    Leaving,
    NotApproved,
    Out,
}

/// What to do for a conversation now. The fields that its kind needs are set.
pub struct NextStep {
    pub kind: NextKind,
    pub nonce: String,
    pub group_id: String,
    pub epoch: i64,
    pub number: i64,
    /// The message, the commit or the proposal.
    pub data: Vec<u8>,
    pub quiet: bool,
    pub file_ids: Vec<String>,
    pub welcome: Option<Vec<u8>>,
    pub taken_out: Vec<String>,
}

impl From<library::Next> for NextStep {
    fn from(next: library::Next) -> Self {
        let plain = |kind| Self {
            kind,
            nonce: String::new(),
            group_id: String::new(),
            epoch: 0,
            number: 0,
            data: vec![],
            quiet: false,
            file_ids: vec![],
            welcome: None,
            taken_out: vec![],
        };
        let post = match next {
            library::Next::Nothing => return plain(NextKind::Nothing),
            library::Next::Wait(wait) => {
                return match wait {
                    Wait::Held => plain(NextKind::Held),
                    Wait::PutBack { group_id, number } => Self {
                        group_id: group_id.to_string(),
                        number: signed(number),
                        ..plain(NextKind::PutBack)
                    },
                    Wait::NotPrivate => plain(NextKind::NotPrivate),
                    Wait::Leaving => plain(NextKind::Leaving),
                    Wait::NotApproved => plain(NextKind::NotApproved),
                    Wait::Out => plain(NextKind::Out),
                };
            }
            library::Next::Post(post) => post,
        };
        let step = match post.what {
            What::Message { message, quiet, file_ids } => {
                Self { data: message, quiet, file_ids: texts(file_ids), ..plain(NextKind::Message) }
            }
            What::Commit { commit, welcome, taken_out } => Self {
                data: commit,
                welcome,
                taken_out: texts(taken_out),
                ..plain(NextKind::Commit)
            },
            What::Leave { proposal } => Self { data: proposal, ..plain(NextKind::Leave) },
        };
        Self {
            nonce: post.nonce.to_string(),
            group_id: post.group_id.to_string(),
            epoch: signed(post.epoch),
            ..step
        }
    }
}

/// A sealed file in a message. Whoever has `key` can open it.
pub struct SealedFile {
    pub id: String,
    pub name: String,
    pub size: i64,
    pub media_type: String,
    pub key: Vec<u8>,
}

impl SealedFile {
    fn read(self) -> Answer<library::File> {
        Ok(library::File {
            id: id(&self.id)?,
            name: self.name,
            size: number(self.size)?,
            media_type: self.media_type,
            key: self.key,
        })
    }
}

impl From<library::File> for SealedFile {
    fn from(file: library::File) -> Self {
        Self {
            id: file.id.to_string(),
            name: file.name,
            size: signed(file.size),
            media_type: file.media_type,
            key: file.key,
        }
    }
}

/// A file of a message that is here, or that waits to be sent.
pub struct KnownFile {
    pub conversation_id: String,
    /// `<user id>:<session id>`, or nothing while the message waits on this device.
    pub from: Option<String>,
    /// By the server's clock, or 0 while the message waits.
    pub sent_at: i64,
    pub file: SealedFile,
}

/// A game key that someone gives away.
pub struct GivenKey {
    /// The message in the channel that gave it away.
    pub giveaway_id: String,
    pub game: String,
    /// The name of that channel, as the giver saw it.
    pub channel: String,
    /// Null in everything that the giver's own devices keep.
    pub key: Option<String>,
}

impl GivenKey {
    fn read(self) -> Answer<library::Prize> {
        Ok(library::Prize {
            giveaway: id(&self.giveaway_id)?,
            game: self.game,
            channel: self.channel,
            key: self.key,
        })
    }
}

impl From<library::Prize> for GivenKey {
    fn from(prize: library::Prize) -> Self {
        Self {
            giveaway_id: prize.giveaway.to_string(),
            game: prize.game,
            channel: prize.channel,
            key: prize.key,
        }
    }
}

/// What someone wrote.
pub struct WrittenText {
    pub body: Option<String>,
    pub reply_to: Option<String>,
    pub files: Vec<SealedFile>,
    /// Set for a voice message.
    pub voice_ms: Option<i64>,
    /// Set if the message brought a game key. Only `give` writes one.
    pub given: Option<GivenKey>,
}

impl WrittenText {
    fn read(self) -> Answer<library::Text> {
        Ok(library::Text {
            body: self.body,
            reply_to: self.reply_to.as_deref().map(id).transpose()?,
            files: self.files.into_iter().map(SealedFile::read).collect::<Answer<_>>()?,
            voice: self.voice_ms.is_some(),
            length_ms: self.voice_ms.map(number).transpose()?,
            prize: self.given.map(GivenKey::read).transpose()?,
        })
    }
}

impl From<library::Text> for WrittenText {
    fn from(text: library::Text) -> Self {
        Self {
            body: text.body,
            reply_to: text.reply_to.map(|id| id.to_string()),
            files: text.files.into_iter().map(SealedFile::from).collect(),
            voice_ms: text.voice.then(|| signed(text.length_ms.unwrap_or(0))),
            given: text.prize.map(GivenKey::from),
        }
    }
}

pub struct StoredReaction {
    pub emoji: String,
    pub user_ids: Vec<String>,
}

pub struct StoredMessage {
    pub number: i64,
    pub sent_at: i64,
    pub id: Option<String>,
    /// `<user id>:<session id>`.
    pub from: String,
    pub text: WrittenText,
    pub is_edited: bool,
    /// The time by the sender's clock, as they wrote it. It may be anything.
    pub said_at: Option<String>,
    pub reactions: Vec<StoredReaction>,
}

impl From<library::Message> for StoredMessage {
    fn from(message: library::Message) -> Self {
        let reaction = |one: library::Reaction| StoredReaction {
            emoji: one.emoji,
            user_ids: texts(one.users),
        };
        Self {
            number: signed(message.number),
            sent_at: message.sent_at,
            id: message.id.map(|id| id.to_string()),
            from: message.from.identity.to_string(),
            text: message.text.into(),
            is_edited: message.is_edited,
            said_at: message.said_at,
            reactions: message.reactions.into_iter().map(reaction).collect(),
        }
    }
}

/// See `NewsKind` in `null9-messages`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StoredNewsKind {
    Added,
    TakenOut,
    Left,
    Renamed,
    RunsGroup,
    DeviceConfirmed,
    StartedOver,
    DeviceEnded,
    Missing,
    Gap,
    Unreadable,
    NewerApp,
    Erased,
    NoOlder,
}

impl From<library::NewsKind> for StoredNewsKind {
    fn from(kind: library::NewsKind) -> Self {
        use library::NewsKind as From;
        match kind {
            From::Added => Self::Added,
            From::TakenOut => Self::TakenOut,
            From::Left => Self::Left,
            From::Renamed => Self::Renamed,
            From::RunsGroup => Self::RunsGroup,
            From::DeviceConfirmed => Self::DeviceConfirmed,
            From::StartedOver => Self::StartedOver,
            From::DeviceEnded => Self::DeviceEnded,
            From::Missing => Self::Missing,
            From::Gap => Self::Gap,
            From::Unreadable => Self::Unreadable,
            From::NewerApp => Self::NewerApp,
            From::Erased => Self::Erased,
            From::NoOlder => Self::NoOlder,
        }
    }
}

pub struct StoredNews {
    pub number: i64,
    pub at: i64,
    pub kind: StoredNewsKind,
    pub by: Option<String>,
    pub about: Vec<String>,
    pub name: String,
    pub until: Option<i64>,
}

/// Has one of the two.
pub struct StoredEntry {
    pub message: Option<StoredMessage>,
    pub news: Option<StoredNews>,
}

impl From<Shown> for StoredEntry {
    fn from(shown: Shown) -> Self {
        match shown {
            Shown::Message(message) => Self { message: Some(message.into()), news: None },
            Shown::News(news) => Self {
                message: None,
                news: Some(StoredNews {
                    number: signed(news.number),
                    at: news.sent_at,
                    kind: news.kind.into(),
                    by: news.by.map(|by| by.to_string()),
                    about: texts(news.about),
                    name: news.name,
                    until: news.until,
                }),
            },
        }
    }
}

/// Oldest first.
pub struct StoredPage {
    pub entries: Vec<StoredEntry>,
    pub has_older: bool,
}

pub struct FoundMessage {
    pub conversation_id: String,
    pub message: StoredMessage,
}

/// A text that waits in the outbox.
pub struct WaitingMessage {
    pub id: String,
    pub written_at: i64,
    pub text: WrittenText,
    pub is_refused: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ConversationState {
    Open,
    PutBack,
    NotPrivate,
    Out,
}

pub struct StoredConversation {
    pub id: String,
    pub kind: ConversationKind,
    /// Both people of a pair. Empty for the other kinds.
    pub people: Vec<String>,
    pub state: ConversationState,
    pub number: i64,
    pub name: String,
    pub last_at: Option<i64>,
    pub unread: i64,
}

impl From<library::Summary> for StoredConversation {
    fn from(one: library::Summary) -> Self {
        Self {
            id: one.id.to_string(),
            kind: match one.kind {
                Kind::Own(_) => ConversationKind::Own,
                Kind::Pair(..) => ConversationKind::Pair,
                Kind::Group => ConversationKind::Group,
            },
            people: match one.kind {
                Kind::Pair(one, other) => texts(vec![one, other]),
                Kind::Own(_) | Kind::Group => vec![],
            },
            state: match one.state {
                State::Open => ConversationState::Open,
                State::PutBack => ConversationState::PutBack,
                State::NotPrivate => ConversationState::NotPrivate,
                State::Out => ConversationState::Out,
            },
            number: signed(one.number),
            name: one.name,
            last_at: one.last_at,
            unread: signed(one.unread),
        }
    }
}

/// A copy of the history that was packed for another device.
pub struct PackedHistory {
    /// Goes into the message to that device, and nowhere else.
    pub key: Vec<u8>,
    /// Of the readable file.
    pub size: i64,
    pub messages: i64,
}

/// What there is to do for the locked backup.
pub struct BackupPlan {
    /// The parts to load first, because they are packed again.
    pub again: Vec<String>,
    /// Whether this device has something that isn't in the backup.
    pub has_new: bool,
}

/// A part of the locked backup that was loaded into a file.
pub struct LoadedPart {
    pub id: String,
    pub path: String,
}

/// A sealed file for the server.
pub struct DraftPart {
    pub path: String,
    pub size: i64,
}

/// What to put in place of the old index.
pub struct SealedIndex {
    pub index: Vec<u8>,
    /// The ids of all parts that it names.
    pub parts: Vec<String>,
}

/// A part of the locked backup on the server.
pub struct BackupPart {
    pub id: String,
    pub size: i64,
}

/// What came back from one part.
pub struct TakenBack {
    /// How many messages are new here.
    pub messages: i64,
    /// When the newest one in it was sent.
    pub newest: Option<i64>,
}

/// A copy of the history that waits for this device.
pub struct HistoryCopy {
    /// Its entry in the own conversation.
    pub number: i64,
    pub sent_at: i64,
    /// `<user id>:<session id>`.
    pub from: String,
    pub file: SealedFile,
}

/// How this app sees a device. Never show one of them as another.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DeviceStanding {
    Verified,
    Confirmed,
    NotCompared,
    /// Nobody vouched for it, and the person chose to send anyway.
    Allowed,
    /// Nobody vouched for it, so nothing is sent.
    Unvouched,
    /// The same, and only comparing codes helps.
    OnlyCodes,
    Own,
    /// This person left or was taken out, and is there again. Nothing is sent until the
    /// person takes them out or lets them stay. Also for a verified device.
    Returned,
    /// Under the person's own name, and not approved. Nothing is sent.
    OwnUnknown,
}

pub struct ConversationMember {
    /// `<user id>:<session id>`.
    pub identity: String,
    pub device_key: Vec<u8>,
    pub standing: DeviceStanding,
}

/// Someone whom the person verified in calls.
pub struct VerifiedKey {
    pub user_id: String,
    pub device_key: Vec<u8>,
}

/// The sealed file with the private messages of one account. See `Messages` in
/// `null9-messages` for what each of these does and in which order.
#[frb(opaque)]
pub struct MessageStore {
    /// For Rust, which can't see that only one call at a time gets here.
    messages: Mutex<Messages>,
    me: Uuid,
}

impl MessageStore {
    /// `key` has 32 bytes and comes from the system's key store. Overwrite it after use.
    pub fn open(path: String, key: Vec<u8>, device: &CallDevice) -> Answer<Self> {
        let given = Zeroizing::new(key);
        let mut key = Zeroizing::new([0; 32]);
        if given.len() != key.len() {
            return Err(MessageError::WrongKey);
        }
        key.copy_from_slice(&given);
        let me = device.0.identity();
        let saved = device.0.save().map_err(|_| MessageError::Failed)?;
        let messages = Messages::open(Path::new(&path), &key, me, &saved)?;
        Ok(Self { messages: Mutex::new(messages), me: me.user })
    }

    /// Fails for good after a fault in the middle of a call. Open the file again then.
    fn library(&self) -> Answer<MutexGuard<'_, Messages>> {
        self.messages.lock().map_err(|_| MessageError::Failed)
    }

    /// Deletes the file of a store that is closed. Delete its key first.
    pub fn delete(path: String) -> Answer<()> {
        Ok(Messages::delete(Path::new(&path))?)
    }

    pub fn device_key(&self) -> Answer<Vec<u8>> {
        Ok(self.library()?.device_key())
    }

    pub fn packages(&mut self, left: u32, now: i64) -> Answer<NewPackages> {
        let new = self.library()?.packages(left, now)?;
        Ok(NewPackages { packages: new.packages, last_resort: new.last_resort })
    }

    pub fn packages_kept(&mut self) -> Answer<()> {
        Ok(self.library()?.packages_kept()?)
    }

    pub fn forget_old_packages(&mut self, now: i64) -> Answer<()> {
        Ok(self.library()?.forget_old_packages(now)?)
    }

    /// `other` is the other person of a pair.
    pub fn start(
        &mut self,
        kind: ConversationKind,
        other: Option<String>,
        devices: Vec<OfferedDevice>,
        server_key: Vec<u8>,
    ) -> Answer<StartedGroup> {
        let kind = self::kind(self.me, kind, other.as_deref())?;
        Ok(self.library()?.start(kind, &offered(devices)?, server(server_key)?)?.into())
    }

    pub fn start_again(
        &mut self,
        conversation: String,
        devices: Vec<OfferedDevice>,
        server_key: Vec<u8>,
    ) -> Answer<StartedGroup> {
        let (conversation, devices) = (id(&conversation)?, offered(devices)?);
        Ok(self.library()?.start_again(conversation, &devices, server(server_key)?)?.into())
    }

    pub fn started(
        &mut self,
        nonce: String,
        conversation: String,
        group_id: String,
        before: i64,
        now: i64,
    ) -> Answer<()> {
        let (nonce, conversation, group_id) = (id(&nonce)?, id(&conversation)?, id(&group_id)?);
        Ok(self.library()?.started(nonce, conversation, group_id, number(before)?, now)?)
    }

    /// Forgets a new group that the server never got, or did not want.
    pub fn never_started(&mut self, nonce: String) -> Answer<()> {
        Ok(self.library()?.never_started(id(&nonce)?)?)
    }

    pub fn unanswered(&self) -> Answer<Vec<StartedGroup>> {
        Ok(self.library()?.unanswered()?.into_iter().map(StartedGroup::from).collect())
    }

    /// The last entry in the file, or null for an unknown conversation.
    pub fn number(&self, conversation: String) -> Answer<Option<i64>> {
        Ok(self.library()?.number(id(&conversation)?)?.map(signed))
    }

    pub fn try_again(&mut self, conversation: String) -> Answer<()> {
        Ok(self.library()?.try_again(id(&conversation)?)?)
    }

    /// Answers which device made the welcome.
    pub fn join(
        &mut self,
        conversation: String,
        kind: ConversationKind,
        other: Option<String>,
        server_key: Vec<u8>,
        welcome: ReceivedWelcome,
        now: i64,
    ) -> Answer<String> {
        let kind = self::kind(self.me, kind, other.as_deref())?;
        let joining = library::Joining {
            call: Call { group_id: id(&welcome.group_id)?, server_key: server(server_key)? },
            epoch: number(welcome.epoch)?,
            confirmation_tag: welcome.confirmation_tag,
            message: welcome.welcome,
            number: number(welcome.number)?,
        };
        Ok(self.library()?.join(id(&conversation)?, kind, &joining, now)?.to_string())
    }

    pub fn receive(
        &mut self,
        conversation: String,
        entries: Vec<LineEntry>,
        now: i64,
    ) -> Answer<Vec<LineEvent>> {
        let entries = entries.into_iter().map(LineEntry::read).collect::<Answer<Vec<_>>>()?;
        let events = self.library()?.receive(id(&conversation)?, &entries, now)?;
        Ok(events.into_iter().map(LineEvent::from).collect())
    }

    pub fn caught_up(&mut self, conversation: String, last: i64) -> Answer<()> {
        Ok(self.library()?.caught_up(id(&conversation)?, number(last)?)?)
    }

    pub fn next(&mut self, conversation: String, now: i64, tidy: bool) -> Answer<NextStep> {
        Ok(self.library()?.next(id(&conversation)?, now, tidy)?.into())
    }

    pub fn accepted(
        &mut self,
        conversation: String,
        nonce: String,
        number: i64,
        sent_at: i64,
    ) -> Answer<()> {
        let number = self::number(number)?;
        Ok(self.library()?.accepted(id(&conversation)?, id(&nonce)?, number, sent_at)?)
    }

    pub fn sealed(&self, conversation: String, nonce: String) -> Answer<Option<Vec<u8>>> {
        Ok(self.library()?.sealed(id(&conversation)?, id(&nonce)?)?)
    }

    pub fn stale(&mut self, conversation: String) -> Answer<()> {
        Ok(self.library()?.stale(id(&conversation)?)?)
    }

    pub fn refused(&mut self, conversation: String, nonce: String) -> Answer<()> {
        Ok(self.library()?.refused(id(&conversation)?, id(&nonce)?)?)
    }

    /// The server did not take this now. Holds it back if it carries a key.
    pub fn hold_key(&mut self, conversation: String, nonce: String) -> Answer<()> {
        Ok(self.library()?.hold_prize(id(&conversation)?, id(&nonce)?)?)
    }

    fn write(&mut self, conversation: &str, content: &Content, now: i64) -> Answer<()> {
        Ok(self.library()?.write(id(conversation)?, content, now).map(drop)?)
    }

    /// Puts a text into the outbox. `message` is its id, a new UUID.
    pub fn write_text(
        &mut self,
        conversation: String,
        message: String,
        text: WrittenText,
        now: i64,
    ) -> Answer<()> {
        let (conversation, message) = (id(&conversation)?, id(&message)?);
        let content = Content::Text(text.read()?);
        Ok(self.library()?.write_as(conversation, message, &content, now)?)
    }

    /// Sends a game key to the other person of a pair. `message` is its id, a new UUID, and
    /// `agreed` are the keys of those devices that the giver wants to send it to without
    /// having compared codes. Where another one is, it waits in `outgoing` as refused.
    pub fn give(
        &mut self,
        conversation: String,
        message: String,
        given: GivenKey,
        agreed: Vec<Vec<u8>>,
        now: i64,
    ) -> Answer<()> {
        let (conversation, message) = (id(&conversation)?, id(&message)?);
        let (given, agreed) = (given.read()?, device_keys(agreed));
        Ok(self.library()?.give(conversation, message, &given, &agreed, now)?)
    }

    /// Sends one that was held back, also to these devices.
    pub fn give_anyway(
        &mut self,
        conversation: String,
        message: String,
        agreed: Vec<Vec<u8>>,
    ) -> Answer<()> {
        let (conversation, message) = (id(&conversation)?, id(&message)?);
        Ok(self.library()?.give_anyway(conversation, message, &device_keys(agreed))?)
    }

    /// Whether the winner's app said that it has the key of this message.
    pub fn has_got(&self, conversation: String, message: String) -> Answer<bool> {
        Ok(self.library()?.has_got(id(&conversation)?, id(&message)?)?)
    }

    /// Tells the givers of all keys that came here that they did. Answers whether there is
    /// something new to send.
    pub fn say_got(&mut self, conversation: String, now: i64) -> Answer<bool> {
        Ok(self.library()?.say_got(id(&conversation)?, now)? > 0)
    }

    pub fn write_edit(
        &mut self,
        conversation: String,
        message: String,
        body: String,
        now: i64,
    ) -> Answer<()> {
        self.write(&conversation, &Content::Edit { of: id(&message)?, body }, now)
    }

    pub fn write_delete(&mut self, conversation: String, message: String, now: i64) -> Answer<()> {
        self.write(&conversation, &Content::Delete { of: id(&message)? }, now)
    }

    pub fn write_reaction(
        &mut self,
        conversation: String,
        message: String,
        emoji: String,
        on: bool,
        now: i64,
    ) -> Answer<()> {
        self.write(&conversation, &Content::React { of: id(&message)?, emoji, on }, now)
    }

    pub fn write_name(&mut self, conversation: String, name: String, now: i64) -> Answer<()> {
        self.write(&conversation, &Content::Name { name }, now)
    }

    pub fn outgoing(&self, conversation: String) -> Answer<Vec<WaitingMessage>> {
        let waiting = |one: library::Outgoing| WaitingMessage {
            id: one.id.to_string(),
            written_at: one.written_at,
            text: one.text.into(),
            is_refused: one.is_refused,
        };
        Ok(self.library()?.outgoing(id(&conversation)?)?.into_iter().map(waiting).collect())
    }

    pub fn retry(&mut self, conversation: String, message: String) -> Answer<()> {
        Ok(self.library()?.retry(id(&conversation)?, id(&message)?)?)
    }

    pub fn discard(&mut self, conversation: String, message: String) -> Answer<()> {
        Ok(self.library()?.discard(id(&conversation)?, id(&message)?)?)
    }

    pub fn entries(
        &self,
        conversation: String,
        before: Option<i64>,
        most: u32,
    ) -> Answer<StoredPage> {
        let before = before.map(number).transpose()?;
        let page = self.library()?.entries(id(&conversation)?, before, most)?;
        let entries = page.entries.into_iter().map(StoredEntry::from).collect();
        Ok(StoredPage { entries, has_older: page.has_older })
    }

    /// Messages with files, but no voice messages, the newest first. Fewer than `most` means
    /// that there are no more.
    pub fn with_files(
        &self,
        conversation: String,
        before: Option<i64>,
        most: u32,
    ) -> Answer<Vec<StoredMessage>> {
        let before = before.map(number).transpose()?;
        let found = self.library()?.with_files(id(&conversation)?, before, most)?;
        Ok(found.into_iter().map(StoredMessage::from).collect())
    }

    pub fn message(&self, conversation: String, message: String) -> Answer<Option<StoredMessage>> {
        let found = self.library()?.message(id(&conversation)?, id(&message)?)?;
        Ok(found.map(StoredMessage::from))
    }

    /// The files of every message that is here and was not deleted, and of those that wait.
    pub fn files(&self) -> Answer<Vec<KnownFile>> {
        let all = self.library()?.files()?.into_iter();
        Ok(all
            .map(|one| KnownFile {
                conversation_id: one.conversation.to_string(),
                from: one.from.map(|from| from.to_string()),
                sent_at: one.sent_at,
                file: one.file.into(),
            })
            .collect())
    }

    pub fn search(&self, words: String, most: u32) -> Answer<Vec<FoundMessage>> {
        let found = self.library()?.search(&words, most)?.into_iter();
        Ok(found
            .map(|(conversation, message)| FoundMessage {
                conversation_id: conversation.to_string(),
                message: message.into(),
            })
            .collect())
    }

    pub fn conversations(&self) -> Answer<Vec<StoredConversation>> {
        let all = self.library()?.summaries()?.into_iter();
        Ok(all.map(StoredConversation::from).collect())
    }

    /// Null for an unknown conversation.
    pub fn conversation(&self, conversation: String) -> Answer<Option<StoredConversation>> {
        match self.library()?.summary(id(&conversation)?) {
            Ok(one) => Ok(Some(one.into())),
            Err(Error::NotInConversation) => Ok(None),
            Err(error) => Err(error.into()),
        }
    }

    pub fn set_read(&mut self, conversation: String, number: i64) -> Answer<()> {
        Ok(self.library()?.set_read(id(&conversation)?, self::number(number)?)?)
    }

    pub fn empty(&mut self, conversation: String) -> Answer<()> {
        Ok(self.library()?.empty(id(&conversation)?)?)
    }

    pub fn forget(&mut self, conversation: String) -> Answer<()> {
        Ok(self.library()?.forget(id(&conversation)?)?)
    }

    /// Notes who may take people out of the group from now on.
    pub fn add_runs_group(
        &mut self,
        conversation: String,
        user_id: String,
        now: i64,
    ) -> Answer<()> {
        let (conversation, about) = (id(&conversation)?, [id(&user_id)?]);
        let kind = library::NewsKind::RunsGroup;
        Ok(self.library()?.add_news(conversation, kind, None, &about, now)?)
    }

    pub fn note(&self, name: String) -> Answer<Option<String>> {
        Ok(self.library()?.note(&name)?)
    }

    pub fn set_note(&mut self, name: String, text: Option<String>) -> Answer<()> {
        Ok(self.library()?.set_note(&name, text.as_deref())?)
    }

    /// Whether the person approved this device of theirs before, with the same key.
    pub fn is_known(&self, device: OfferedDevice) -> Answer<bool> {
        let all = offered(vec![device])?;
        Ok(self.library()?.is_known(all.first().ok_or(MessageError::Refused)?)?)
    }

    /// Whether someone left or was taken out, and nobody has added them since. Then only the
    /// person may add them again, whatever the server says.
    pub fn has_left(&self, conversation: String, user_id: String) -> Answer<bool> {
        Ok(self.library()?.has_left(id(&conversation)?, id(&user_id)?)?)
    }

    pub fn add(&mut self, conversation: String, devices: Vec<OfferedDevice>) -> Answer<()> {
        Ok(self.library()?.add(id(&conversation)?, &offered(devices)?)?)
    }

    pub fn remove_own(&mut self, conversation: String, session_ids: Vec<String>) -> Answer<()> {
        Ok(self.library()?.remove_own(id(&conversation)?, &ids(&session_ids)?)?)
    }

    pub fn take_out(&mut self, conversation: String, user_id: String) -> Answer<()> {
        Ok(self.library()?.take_out(id(&conversation)?, id(&user_id)?)?)
    }

    pub fn leave(&mut self, conversation: String) -> Answer<()> {
        Ok(self.library()?.leave(id(&conversation)?)?)
    }

    pub fn members(&self, conversation: String) -> Answer<Vec<ConversationMember>> {
        let members = self.library()?.members(id(&conversation)?)?.into_iter();
        Ok(members
            .map(|(person, standing)| ConversationMember {
                identity: person.identity.to_string(),
                device_key: person.device_key,
                standing: match standing {
                    Standing::Verified => DeviceStanding::Verified,
                    Standing::Confirmed => DeviceStanding::Confirmed,
                    Standing::NotCompared => DeviceStanding::NotCompared,
                    Standing::Allowed => DeviceStanding::Allowed,
                    Standing::Unvouched { only_codes: false } => DeviceStanding::Unvouched,
                    Standing::Unvouched { only_codes: true } => DeviceStanding::OnlyCodes,
                    Standing::Own => DeviceStanding::Own,
                    Standing::Returned => DeviceStanding::Returned,
                    Standing::OwnUnknown => DeviceStanding::OwnUnknown,
                },
            })
            .collect())
    }

    /// Twelve groups of five digits.
    pub fn code(&self, conversation: String, other: String) -> Answer<Vec<u32>> {
        Ok(self.library()?.code(id(&conversation)?, device(&other)?)?.to_vec())
    }

    pub fn compared(
        &mut self,
        conversation: String,
        other: String,
        device_key: Vec<u8>,
    ) -> Answer<()> {
        Ok(self.library()?.compared(id(&conversation)?, device(&other)?, &device_key)?)
    }

    pub fn approve(&mut self, own: String, other: String, now: i64) -> Answer<()> {
        Ok(self.library()?.approve(id(&own)?, device(&other)?, now)?)
    }

    pub fn send_anyway(
        &mut self,
        conversation: String,
        other: String,
        device_key: Vec<u8>,
    ) -> Answer<()> {
        Ok(self.library()?.send_anyway(id(&conversation)?, device(&other)?, &device_key)?)
    }

    pub fn set_verified(&mut self, all: Vec<VerifiedKey>) -> Answer<()> {
        let one = |one: VerifiedKey| Ok((id(&one.user_id)?, one.device_key));
        let all = all.into_iter().map(one).collect::<Answer<Vec<_>>>()?;
        Ok(self.library()?.set_verified(&all)?)
    }

    /// Answers the keys that only this device had approved.
    pub fn revoke(
        &mut self,
        own: String,
        device_key: Vec<u8>,
        now: i64,
        even_if_behind: bool,
    ) -> Answer<Vec<Vec<u8>>> {
        Ok(self.library()?.revoke(id(&own)?, &device_key, now, even_if_behind)?)
    }

    /// Packs the history for another device of this person into a new file at `path`. It is
    /// sealed already, so upload it as it is.
    pub fn pack_history(&self, own: String, other: String, path: String) -> Answer<PackedHistory> {
        let (own, other) = (id(&own)?, device(&other)?);
        let packed = self.library()?.pack_history(own, other, Path::new(&path))?;
        Ok(PackedHistory {
            key: packed.key.to_vec(),
            size: signed(packed.size),
            messages: signed(packed.messages),
        })
    }

    pub fn send_history(
        &mut self,
        own: String,
        other: String,
        file: SealedFile,
        now: i64,
    ) -> Answer<()> {
        let (own, other) = (id(&own)?, device(&other)?);
        Ok(self.library()?.send_history(own, other, &file.read()?, now)?)
    }

    /// Oldest first. Read every line that has a welcome for this device before taking one.
    pub fn copies(&self, own: String) -> Answer<Vec<HistoryCopy>> {
        let copy = |one: library::Copy| HistoryCopy {
            number: signed(one.number),
            sent_at: one.sent_at,
            from: one.from.to_string(),
            file: one.file.into(),
        };
        Ok(self.library()?.copies(id(&own)?)?.into_iter().map(copy).collect())
    }

    /// Takes everything from the sealed file at `path`, or nothing after an error. Answers how
    /// many messages are new.
    pub fn take_copy(&mut self, own: String, number: i64, path: String) -> Answer<i64> {
        let number = self::number(number)?;
        Ok(signed(self.library()?.take_copy(id(&own)?, number, Path::new(&path))?))
    }

    pub fn drop_copy(&mut self, own: String, number: i64) -> Answer<()> {
        let number = self::number(number)?;
        Ok(self.library()?.drop_copy(id(&own)?, number)?)
    }

    /// Whether this device can add to the locked backup. Not after a device was revoked,
    /// until there is a new code.
    pub fn has_backup(&self, own: String) -> Answer<bool> {
        Ok(self.library()?.has_backup(id(&own)?)?)
    }

    /// Only after the person wrote the code down. Refuses one that they typed. Make a whole
    /// new backup then, without an index.
    pub fn turn_on_backup(&mut self, own: String, code: &BackupCode, now: i64) -> Answer<()> {
        Ok(self.library()?.turn_on_backup(id(&own)?, &code.0, now)?)
    }

    pub fn turn_off_backup(&mut self, own: String, now: i64) -> Answer<()> {
        Ok(self.library()?.turn_off_backup(id(&own)?, now)?)
    }

    /// `index` is the sealed one from the server, if it has one. Fails with `wrongKey` if
    /// this device can't open it. Never replace it then without asking the person.
    pub fn plan_backup(&self, own: String, index: Option<Vec<u8>>) -> Answer<BackupPlan> {
        let plan = self.library()?.plan_backup(id(&own)?, index.as_deref())?;
        Ok(BackupPlan { again: texts(plan.again), has_new: plan.has_new })
    }

    /// Seals what is new into files in `folder`. `old` are the parts that the plan asked for,
    /// as far as they could be loaded.
    pub fn pack_backup(
        &self,
        own: String,
        index: Option<Vec<u8>>,
        old: Vec<LoadedPart>,
        folder: String,
    ) -> Answer<BackupDraft> {
        let one = |one: LoadedPart| Ok((id(&one.id)?, one.path.into()));
        let old = old.into_iter().map(one).collect::<Answer<Vec<_>>>()?;
        let (own, folder) = (id(&own)?, Path::new(&folder));
        let draft = self.library()?.pack_backup(own, index.as_deref(), &old, folder)?;
        Ok(BackupDraft(Some(draft)))
    }

    /// `ids` are those that the server gave to the parts of the draft, in the same order. The
    /// draft can't be used again.
    pub fn seal_backup_index(
        &self,
        own: String,
        draft: &mut BackupDraft,
        ids: Vec<String>,
    ) -> Answer<SealedIndex> {
        let draft = draft.0.take().ok_or(MessageError::Failed)?;
        let sealed = self.library()?.seal_backup_index(id(&own)?, draft, &self::ids(&ids)?)?;
        Ok(SealedIndex { index: sealed.index, parts: texts(sealed.parts) })
    }

    /// The parts to load. `typed` is the code from the person, or nothing for the key that this
    /// device has. A wrong one gives `wrongKey`.
    pub fn backup_parts(
        &self,
        own: String,
        typed: Option<String>,
        index: Vec<u8>,
    ) -> Answer<Vec<BackupPart>> {
        let code = typed_code(typed)?;
        let parts = self.library()?.backup_parts(id(&own)?, code.as_ref(), &index)?;
        let part = |one: library::BackupPart| BackupPart {
            id: one.id.to_string(),
            size: signed(one.size),
        };
        Ok(parts.into_iter().map(part).collect())
    }

    /// Takes everything from the sealed part at `path`, or nothing after an error.
    pub fn take_backup(
        &mut self,
        own: String,
        typed: Option<String>,
        index: Vec<u8>,
        part: String,
        path: String,
    ) -> Answer<TakenBack> {
        let (own, part, path) = (id(&own)?, id(&part)?, Path::new(&path));
        let code = typed_code(typed)?;
        let taken = self.library()?.take_backup(own, code.as_ref(), &index, part, path)?;
        Ok(TakenBack { messages: signed(taken.new), newest: taken.newest })
    }
}

fn typed_code(typed: Option<String>) -> Answer<Option<library::BackupCode>> {
    let Some(typed) = typed.map(Zeroizing::new) else { return Ok(None) };
    library::BackupCode::read(&typed).map(Some).ok_or(MessageError::WrongKey)
}

/// Whether this can be the code of a locked backup. Only opening one shows if it is right.
#[frb(sync)]
pub fn can_be_backup_code(typed: String) -> bool {
    library::BackupCode::read(&Zeroizing::new(typed)).is_some()
}

/// A new code for the locked backup, see `BackupCode` in `null9-messages`.
#[frb(opaque)]
pub struct BackupCode(library::BackupCode);

impl BackupCode {
    #[frb(sync)]
    pub fn new() -> Answer<Self> {
        Ok(Self(library::BackupCode::new()?))
    }

    /// Eight groups of four. Show it once, and keep it nowhere.
    #[frb(sync)]
    pub fn text(&self) -> String {
        self.0.text().to_string()
    }

    /// Whether this is the group at `place`, counted from 0.
    #[frb(sync)]
    pub fn is_group(&self, place: u32, typed: String) -> bool {
        self.0.is_group(place as usize, &typed)
    }
}

/// New parts for the server, see `BackupDraft` in `null9-messages`.
#[frb(opaque)]
pub struct BackupDraft(Option<library::BackupDraft>);

impl BackupDraft {
    /// Upload them as they are, and then delete the files.
    #[frb(sync)]
    pub fn parts(&self) -> Vec<DraftPart> {
        let part = |one: &library::DraftPart| DraftPart {
            path: one.path.to_string_lossy().into_owned(),
            size: signed(one.size),
        };
        self.0.iter().flat_map(library::BackupDraft::parts).map(part).collect()
    }
}

fn server(key: Vec<u8>) -> Answer<[u8; 32]> {
    key.try_into().map_err(|_| MessageError::Refused)
}

/// How large a file is once it was sealed.
#[frb(sync)]
pub fn sealed_file_size(size: i64) -> i64 {
    signed(library::sealed_size(size.max(0).unsigned_abs()))
}

/// Seals one file with a new key, see `Sealer` in `null9-messages`.
#[frb(opaque)]
pub struct FileSealer(Option<library::Sealer>);

impl FileSealer {
    #[frb(sync)]
    pub fn new() -> Answer<Self> {
        Ok(Self(Some(library::Sealer::new()?)))
    }

    /// Goes into the message, and nowhere else.
    #[frb(sync)]
    pub fn key(&self) -> Answer<Vec<u8>> {
        Ok(self.0.as_ref().ok_or(MessageError::Failed)?.key().to_vec())
    }

    pub fn push(&mut self, bytes: Vec<u8>) -> Answer<Vec<u8>> {
        Ok(self.0.as_mut().ok_or(MessageError::Failed)?.push(&bytes)?)
    }

    /// The end of the file. Nothing can follow.
    pub fn finish(&mut self) -> Answer<Vec<u8>> {
        Ok(self.0.take().ok_or(MessageError::Failed)?.finish()?)
    }
}

/// Opens a sealed file, see `Opener` in `null9-messages`.
#[frb(opaque)]
pub struct FileOpener(Option<library::Opener>);

impl FileOpener {
    #[frb(sync)]
    pub fn new(key: Vec<u8>) -> Answer<Self> {
        Ok(Self(Some(library::Opener::new(&Zeroizing::new(key))?)))
    }

    pub fn push(&mut self, bytes: Vec<u8>) -> Answer<Vec<u8>> {
        Ok(self.0.as_mut().ok_or(MessageError::Damaged)?.push(&bytes)?)
    }

    /// Only after this is it the whole file.
    pub fn finish(&mut self) -> Answer<Vec<u8>> {
        Ok(self.0.take().ok_or(MessageError::Damaged)?.finish()?)
    }
}
