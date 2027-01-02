//! The messages that apps and this server exchange about call keys, as described in
//! `docs/call-key-messages.md`.

use std::{collections::HashSet, sync::Arc};

use base64::{Engine, prelude::BASE64_STANDARD};
use serde::{Deserialize, Deserializer, Serialize, Serializer, de::Error as _};
use uuid::Uuid;

/// Bytes of an MLS message, written as base64.
#[derive(Clone, Debug, PartialEq)]
pub struct Bytes(pub Arc<[u8]>);

impl From<Vec<u8>> for Bytes {
    fn from(bytes: Vec<u8>) -> Self {
        Self(bytes.into())
    }
}

impl Serialize for Bytes {
    fn serialize<S: Serializer>(&self, to: S) -> Result<S::Ok, S::Error> {
        to.serialize_str(&BASE64_STANDARD.encode(&self.0))
    }
}

impl<'de> Deserialize<'de> for Bytes {
    fn deserialize<D: Deserializer<'de>>(from: D) -> Result<Self, D::Error> {
        let text = String::deserialize(from)?;
        BASE64_STANDARD.decode(text).map(Self::from).map_err(|_| D::Error::custom("not base64"))
    }
}

/// Where a call is. Each place has one.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum Room {
    #[serde(rename = "channel_id")]
    Channel(Uuid),
    /// Between the people of a private conversation.
    #[serde(rename = "conversation_id")]
    Conversation(Uuid),
}

impl Room {
    pub fn id(self) -> Uuid {
        let (Self::Channel(id) | Self::Conversation(id)) = self;
        id
    }
}

#[derive(Deserialize)]
pub struct FromApp {
    #[serde(flatten)]
    pub room: Room,
    #[serde(flatten)]
    pub ask: Ask,
}

#[derive(Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
#[allow(clippy::enum_variant_names)] // The names in the document.
pub enum Ask {
    CallJoin {
        key_package: Bytes,
    },
    CallLeave,
    CallGroupCreated {
        group_id: Uuid,
        group_info: Bytes,
    },
    CallCommit {
        group_id: Uuid,
        epoch: u64,
        commit: Bytes,
        welcome: Option<Bytes>,
    },
    CallReady {
        group_id: Uuid,
        epoch: u64,
    },
    CallRejected {
        group_id: Uuid,
        epoch: u64,
        what: What,
    },
    /// The app also says at which epoch, but the answer is the same for all of them.
    CallOutOfStep {
        group_id: Uuid,
    },
    CallResume {
        group_id: Uuid,
        epoch: u64,
        confirmation_tag: Bytes,
    },
    /// Starts a recording. Sent again every few seconds while it goes on.
    CallRecord {
        recording_id: Uuid,
    },
    CallRecordStop {
        recording_id: Uuid,
    },
    /// The app shows the sign.
    CallRecordSeen {
        recording_id: Uuid,
    },
}

#[derive(Clone, Copy, Deserialize, PartialEq)]
#[serde(rename_all = "snake_case")]
pub enum What {
    Commit,
    Welcome,
}

impl Ask {
    pub const TYPES: [&str; 11] = [
        "call_join",
        "call_leave",
        "call_group_created",
        "call_commit",
        "call_ready",
        "call_rejected",
        "call_out_of_step",
        "call_resume",
        "call_record",
        "call_record_stop",
        "call_record_seen",
    ];

    pub fn name(&self) -> &'static str {
        Self::TYPES[match self {
            Self::CallJoin { .. } => 0,
            Self::CallLeave => 1,
            Self::CallGroupCreated { .. } => 2,
            Self::CallCommit { .. } => 3,
            Self::CallReady { .. } => 4,
            Self::CallRejected { .. } => 5,
            Self::CallOutOfStep { .. } => 6,
            Self::CallResume { .. } => 7,
            Self::CallRecord { .. } => 8,
            Self::CallRecordStop { .. } => 9,
            Self::CallRecordSeen { .. } => 10,
        }]
    }
}

impl Ask {
    /// Whether a guest's app may ask for it. New ones have to be opened for them.
    pub fn is_for_guests(&self) -> bool {
        match self {
            Self::CallJoin { .. }
            | Self::CallLeave
            | Self::CallGroupCreated { .. }
            | Self::CallCommit { .. }
            | Self::CallReady { .. }
            | Self::CallRejected { .. }
            | Self::CallOutOfStep { .. }
            | Self::CallResume { .. }
            | Self::CallRecordSeen { .. } => true,
            Self::CallRecord { .. } | Self::CallRecordStop { .. } => false,
        }
    }
}

/// A message about a whisper group.
#[derive(Deserialize)]
pub struct WhisperFromApp {
    pub group_id: Uuid,
    #[serde(flatten)]
    pub ask: WhisperAsk,
}

#[derive(Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
#[allow(clippy::enum_variant_names)] // The names in the document.
pub enum WhisperAsk {
    WhisperStart {
        channel_id: Uuid,
        to: To,
        group_info: Bytes,
        /// The app does it by itself, because the last group ended.
        #[serde(default)]
        again: bool,
    },
    WhisperChoose {
        to: To,
    },
    WhisperLetIn {
        /// The MLS references of key packages that were on offer.
        packages: Vec<Bytes>,
    },
    WhisperCommit {
        epoch: u64,
        commit: Bytes,
        welcome: Option<Bytes>,
    },
    WhisperAccept {
        key_package: Bytes,
    },
    WhisperLeave,
    WhisperRejected {
        epoch: u64,
        what: What,
    },
    /// The app also says at which epoch, but the answer is the same for all of them.
    WhisperOutOfStep,
    WhisperResume {
        epoch: u64,
        confirmation_tag: Bytes,
    },
}

/// Whom a speaker chose in one channel.
#[derive(Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum To {
    Everyone,
    People(HashSet<Uuid>),
}

impl To {
    pub fn contains(&self, user: Uuid) -> bool {
        match self {
            Self::Everyone => true,
            Self::People(people) => people.contains(&user),
        }
    }
}

impl WhisperAsk {
    pub const TYPES: [&str; 9] = [
        "whisper_start",
        "whisper_choose",
        "whisper_let_in",
        "whisper_commit",
        "whisper_accept",
        "whisper_leave",
        "whisper_rejected",
        "whisper_out_of_step",
        "whisper_resume",
    ];

    pub fn name(&self) -> &'static str {
        Self::TYPES[match self {
            Self::WhisperStart { .. } => 0,
            Self::WhisperChoose { .. } => 1,
            Self::WhisperLetIn { .. } => 2,
            Self::WhisperCommit { .. } => 3,
            Self::WhisperAccept { .. } => 4,
            Self::WhisperLeave => 5,
            Self::WhisperRejected { .. } => 6,
            Self::WhisperOutOfStep => 7,
            Self::WhisperResume { .. } => 8,
        }]
    }
}

#[derive(Serialize)]
pub struct WhisperToApp {
    pub group_id: Uuid,
    #[serde(flatten)]
    pub say: WhisperSay,
}

/// A device is written as in its credential.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(tag = "type", rename_all = "snake_case")]
#[allow(clippy::enum_variant_names)] // The names in the document.
pub enum WhisperSay {
    WhisperStarted,
    WhisperInvite {
        channel_id: Uuid,
        speaker: String,
        server_key: Bytes,
    },
    WhisperOffer {
        device: String,
        key_package: Bytes,
    },
    WhisperOfferEnded {
        device: String,
    },
    WhisperProposals {
        epoch: u64,
        proposals: Vec<Bytes>,
        commit_now: bool,
    },
    WhisperCommit {
        epoch: u64,
        commit: Bytes,
        /// Those that it uses. Listeners see them here first.
        proposals: Vec<Bytes>,
    },
    WhisperWelcome {
        epoch: u64,
        confirmation_tag: Bytes,
        welcome: Bytes,
    },
    WhisperResumed {
        epoch: u64,
    },
    WhisperEnded {
        reason: WhisperEnd,
    },
    WhisperRefused {
        about: &'static str,
        code: Code,
    },
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum WhisperEnd {
    Over,
    Rejected,
    TimedOut,
    NotInCall,
    Removed,
}

/// A format of a share's picture that not every app can play. All of them play H.264 and VP8.
#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Format {
    H265,
    Av1,
}

/// The formats that a viewer's app can play. Names that this server doesn't know are left out,
/// so that a newer app can still watch.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct Formats(Vec<Format>);

impl Formats {
    /// More names than this, and it is no list from an app.
    const MOST: usize = 8;
}

impl<'de> Deserialize<'de> for Formats {
    fn deserialize<D: Deserializer<'de>>(from: D) -> Result<Self, D::Error> {
        let names = Vec::<String>::deserialize(from)?;
        if names.len() > Self::MOST {
            return Err(D::Error::custom("too many formats"));
        }
        let all = [("h265", Format::H265), ("av1", Format::Av1)];
        let known = all.into_iter().filter(|(name, _)| names.iter().any(|one| one == name));
        Ok(Self(known.map(|(_, format)| format).collect()))
    }
}

/// A message about a watch group.
#[derive(Deserialize)]
pub struct WatchFromApp {
    pub group_id: Uuid,
    #[serde(flatten)]
    pub ask: WatchAsk,
}

#[derive(Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
#[allow(clippy::enum_variant_names)] // The names in the document.
pub enum WatchAsk {
    WatchStart {
        #[serde(flatten)]
        room: Room,
        group_info: Bytes,
        /// The people that the sharer took out of this share before.
        #[serde(default)]
        without: HashSet<Uuid>,
        /// The stream that this is the picture of.
        stream_id: Option<Uuid>,
        /// The stream goes on whether the device is in the call or not.
        #[serde(default)]
        outside: bool,
    },
    /// A message of its own, so that a server from before does not take it for a picture.
    WatchStartTerminal {
        channel_id: Uuid,
        group_info: Bytes,
        #[serde(default)]
        without: HashSet<Uuid>,
    },
    WatchAsk {
        key_package: Bytes,
        /// Older apps don't say.
        #[serde(default)]
        formats: Formats,
        /// Whether the app can point at the picture. Older ones can't.
        #[serde(default)]
        points: bool,
    },
    WatchLetIn {
        /// The MLS references of key packages that were on offer.
        packages: Vec<Bytes>,
    },
    WatchTakeOut {
        user_id: Uuid,
    },
    WatchCommit {
        epoch: u64,
        commit: Bytes,
        welcome: Option<Bytes>,
    },
    WatchReady {
        epoch: u64,
    },
    WatchSending {
        epoch: u64,
    },
    WatchLeave,
    WatchResume {
        epoch: u64,
        confirmation_tag: Bytes,
    },
    /// Only this viewer may point at the picture from now on, or nobody.
    WatchLetPoint {
        device: Option<String>,
        /// The same for everyone who watches, encrypted.
        message: Option<Bytes>,
    },
    /// Where the dot is, encrypted.
    WatchPoint {
        message: Bytes,
    },
}

impl WatchAsk {
    pub const TYPES: [&str; 12] = [
        "watch_start",
        "watch_ask",
        "watch_let_in",
        "watch_take_out",
        "watch_commit",
        "watch_ready",
        "watch_sending",
        "watch_leave",
        "watch_resume",
        "watch_start_terminal",
        "watch_let_point",
        "watch_point",
    ];

    pub fn name(&self) -> &'static str {
        Self::TYPES[match self {
            Self::WatchStart { .. } => 0,
            Self::WatchAsk { .. } => 1,
            Self::WatchLetIn { .. } => 2,
            Self::WatchTakeOut { .. } => 3,
            Self::WatchCommit { .. } => 4,
            Self::WatchReady { .. } => 5,
            Self::WatchSending { .. } => 6,
            Self::WatchLeave => 7,
            Self::WatchResume { .. } => 8,
            Self::WatchStartTerminal { .. } => 9,
            Self::WatchLetPoint { .. } => 10,
            Self::WatchPoint { .. } => 11,
        }]
    }
}

impl WatchAsk {
    /// Whether a guest's app may ask for it. The others are for whoever shares.
    pub fn is_for_guests(&self) -> bool {
        match self {
            Self::WatchAsk { .. }
            | Self::WatchReady { .. }
            | Self::WatchLeave
            | Self::WatchResume { .. }
            | Self::WatchPoint { .. } => true,
            Self::WatchStart { .. }
            | Self::WatchStartTerminal { .. }
            | Self::WatchLetIn { .. }
            | Self::WatchTakeOut { .. }
            | Self::WatchCommit { .. }
            | Self::WatchSending { .. }
            | Self::WatchLetPoint { .. } => false,
        }
    }
}

#[derive(Serialize)]
pub struct WatchToApp {
    pub group_id: Uuid,
    #[serde(flatten)]
    pub say: WatchSay,
}

/// A device is written as in its credential.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(tag = "type", rename_all = "snake_case")]
#[allow(clippy::enum_variant_names)] // The names in the document.
pub enum WatchSay {
    WatchStarted,
    WatchOffer {
        device: String,
        key_package: Bytes,
        formats: Formats,
        points: bool,
    },
    WatchOfferEnded {
        device: String,
    },
    WatchProposals {
        epoch: u64,
        proposals: Vec<Bytes>,
        commit_now: bool,
        /// Someone who may not watch any more is among those who go.
        taken_out: bool,
    },
    WatchCommit {
        epoch: u64,
        commit: Bytes,
        /// Those that it uses. Viewers see them here first.
        proposals: Vec<Bytes>,
    },
    WatchWelcome {
        epoch: u64,
        confirmation_tag: Bytes,
        welcome: Bytes,
        sharer: String,
        server_key: Bytes,
    },
    WatchEveryoneReady {
        epoch: u64,
    },
    WatchSending {
        epoch: u64,
    },
    WatchResumed {
        epoch: u64,
    },
    /// What the sharer says about who may point, or the dot of whoever may. This server can't
    /// read it.
    WatchPointing {
        message: Bytes,
    },
    WatchEnded {
        reason: WatchEnd,
    },
    WatchRefused {
        about: &'static str,
        code: Code,
    },
}

impl WatchSay {
    /// Whether a guest hears it. The others are for whoever shares.
    pub fn is_for_guests(&self) -> bool {
        match self {
            Self::WatchCommit { .. }
            | Self::WatchWelcome { .. }
            | Self::WatchEveryoneReady { .. }
            | Self::WatchSending { .. }
            | Self::WatchResumed { .. }
            | Self::WatchPointing { .. }
            | Self::WatchEnded { .. }
            | Self::WatchRefused { .. } => true,
            Self::WatchStarted
            | Self::WatchOffer { .. }
            | Self::WatchOfferEnded { .. }
            | Self::WatchProposals { .. } => false,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum WatchEnd {
    /// The share is over.
    Over,
    /// The group is, or this device is not in it any more. The share may go on.
    Gone,
    Full,
    TakenOut,
    /// They may not watch, or not share.
    Removed,
    NotInCall,
}

#[derive(Clone, Debug, Serialize)]
pub struct ToApp {
    #[serde(flatten)]
    pub room: Room,
    #[serde(flatten)]
    pub say: Say,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(tag = "type", rename_all = "snake_case")]
#[allow(clippy::enum_variant_names)] // The names in the document.
pub enum Say {
    CallCreateGroup {
        group_id: Uuid,
        server_key: Bytes,
    },
    CallWait {
        group_id: Uuid,
        server_key: Bytes,
    },
    CallProposals {
        group_id: Uuid,
        epoch: u64,
        proposals: Vec<Bytes>,
        commit_after_ms: Option<u64>,
    },
    CallCommit {
        group_id: Uuid,
        epoch: u64,
        commit: Bytes,
        #[serde(skip_serializing_if = "Option::is_none")]
        proposals: Option<Vec<Bytes>>,
    },
    CallWelcome {
        group_id: Uuid,
        epoch: u64,
        confirmation_tag: Bytes,
        welcome: Bytes,
    },
    CallEveryoneReady {
        group_id: Uuid,
        epoch: u64,
    },
    CallResumed {
        group_id: Uuid,
        epoch: u64,
    },
    CallRejoin {
        group_id: Option<Uuid>,
        reason: Reason,
    },
    CallEnded {
        group_id: Option<Uuid>,
        reason: Reason,
    },
    /// Everyone who records now. It takes the place of the last one.
    CallRecordings {
        recordings: Vec<Sign>,
    },
    /// Only for the one who records: the devices that show the sign.
    CallRecordSeen {
        recording_id: Uuid,
        seen: Vec<String>,
    },
    CallRefused {
        about: &'static str,
        code: Code,
    },
}

impl Say {
    /// Whether a guest hears it. New ones have to be opened for them.
    pub fn is_for_guests(&self) -> bool {
        match self {
            Self::CallCreateGroup { .. }
            | Self::CallWait { .. }
            | Self::CallProposals { .. }
            | Self::CallCommit { .. }
            | Self::CallWelcome { .. }
            | Self::CallEveryoneReady { .. }
            | Self::CallResumed { .. }
            | Self::CallRejoin { .. }
            | Self::CallEnded { .. }
            | Self::CallRecordings { .. }
            | Self::CallRefused { .. } => true,
            // They can't record.
            Self::CallRecordSeen { .. } => false,
        }
    }
}

/// That someone records.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Sign {
    pub recording_id: Uuid,
    pub user_id: Uuid,
    pub session_id: Uuid,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Reason {
    NewGroup,
    OutOfStep,
    Rejected,
    TimedOut,
    Removed,
    ChannelDeleted,
    ServerProblem,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Code {
    NotInCall,
    Forbidden,
    Stale,
    Invalid,
    TooLarge,
    SlowDown,
    Full,
    Unavailable,
}
