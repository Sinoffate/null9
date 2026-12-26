//! The messages that apps and this server exchange about call keys, as described in
//! `docs/call-key-messages.md`.

use std::sync::Arc;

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

#[derive(Deserialize)]
pub struct FromApp {
    pub channel_id: Uuid,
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
}

#[derive(Clone, Copy, Deserialize, PartialEq)]
#[serde(rename_all = "snake_case")]
pub enum What {
    Commit,
    Welcome,
}

impl Ask {
    pub const TYPES: [&str; 8] = [
        "call_join",
        "call_leave",
        "call_group_created",
        "call_commit",
        "call_ready",
        "call_rejected",
        "call_out_of_step",
        "call_resume",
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
        }]
    }
}

#[derive(Clone, Debug, Serialize)]
pub struct ToApp {
    pub channel_id: Uuid,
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
    CallRefused {
        about: &'static str,
        code: Code,
    },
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
