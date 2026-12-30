use std::ops::{BitAnd, BitOr, BitXor, Not};

use serde::{Deserialize, Deserializer, Serialize, Serializer, de::Error as _};

/// A set of permissions. Stored as a number, sent to apps as a list of names.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, sqlx::Type)]
#[sqlx(transparent)]
pub struct Permissions(i64);

macro_rules! permissions {
    ($($name:ident = $bit:literal, $text:literal;)*) => {
        impl Permissions {
            $(pub const $name: Self = Self(1 << $bit);)*
            pub const ALL: Self = Self(0 $(| 1 << $bit)*);
            const NAMES: &'static [(Self, &'static str)] = &[$((Self::$name, $text)),*];
        }
    };
}

// The numbers are stored in the database: add new ones, never reuse or renumber.
permissions! {
    ADMINISTRATOR = 0, "administrator";
    MANAGE_SERVER = 1, "manage_server";
    MANAGE_ROLES = 2, "manage_roles";
    MANAGE_CHANNELS = 3, "manage_channels";
    KICK_MEMBERS = 4, "kick_members";
    BAN_MEMBERS = 5, "ban_members";
    CREATE_INVITES = 6, "create_invites";
    VIEW_CHANNEL = 7, "view_channel";
    SEND_MESSAGES = 8, "send_messages";
    MANAGE_MESSAGES = 9, "manage_messages";
    CONNECT = 10, "connect";
    SPEAK = 11, "speak";
    SHARE_SCREEN = 12, "share_screen";
    ATTACH_FILES = 13, "attach_files";
    MUTE_MEMBERS = 14, "mute_members";
    MOVE_MEMBERS = 15, "move_members";
    TIME_OUT_MEMBERS = 16, "time_out_members";
    VIEW_LOG = 17, "view_log";
    ADD_REACTIONS = 18, "add_reactions";
    MAKE_TEMPORARY_CHANNELS = 19, "make_temporary_channels";
    WHISPER = 20, "whisper";
    PRIORITY_SPEAKER = 21, "priority_speaker";
    // 22 to 44 are for the parts in docs/plans/finer-permissions.md.
    POKE = 45, "poke";
}

impl Permissions {
    pub const NONE: Self = Self(0);

    /// What everyone can do on a new server.
    pub const DEFAULT: Self = Self(
        Self::VIEW_CHANNEL.0
            | Self::SEND_MESSAGES.0
            | Self::ADD_REACTIONS.0
            | Self::ATTACH_FILES.0
            | Self::CONNECT.0
            | Self::SPEAK.0
            | Self::WHISPER.0
            | Self::SHARE_SCREEN.0
            | Self::POKE.0,
    );

    /// The ready-made role for people who keep order.
    pub const MODERATOR: Self = Self(
        Self::CREATE_INVITES.0
            | Self::MANAGE_MESSAGES.0
            | Self::MUTE_MEMBERS.0
            | Self::MOVE_MEMBERS.0
            | Self::TIME_OUT_MEMBERS.0
            | Self::KICK_MEMBERS.0
            | Self::VIEW_LOG.0,
    );

    /// The ones that can be changed for a single channel.
    pub const CHANNEL: Self = Self(
        (Self::DEFAULT.0 & !Self::POKE.0)
            | Self::MANAGE_ROLES.0
            | Self::MANAGE_CHANNELS.0
            | Self::MAKE_TEMPORARY_CHANNELS.0
            | Self::MANAGE_MESSAGES.0
            | Self::MUTE_MEMBERS.0
            | Self::MOVE_MEMBERS.0
            | Self::PRIORITY_SPEAKER.0,
    );

    /// All that is left to someone during a timeout.
    pub const TIMED_OUT: Self = Self::VIEW_CHANNEL;

    /// What it takes to share a screen in a call.
    pub const SHARE_IN_CALL: Self = Self(Self::CONNECT.0 | Self::SHARE_SCREEN.0);

    pub fn contains(self, other: Self) -> bool {
        self.0 & other.0 == other.0
    }

    /// Each permission in the set, with its name.
    pub fn each(self) -> impl Iterator<Item = (Self, &'static str)> {
        Self::NAMES.iter().copied().filter(move |(bit, _)| self.contains(*bit))
    }

    pub fn is_empty(self) -> bool {
        self.0 == 0
    }
}

impl BitOr for Permissions {
    type Output = Self;
    fn bitor(self, other: Self) -> Self {
        Self(self.0 | other.0)
    }
}

impl BitAnd for Permissions {
    type Output = Self;
    fn bitand(self, other: Self) -> Self {
        Self(self.0 & other.0)
    }
}

impl BitXor for Permissions {
    type Output = Self;
    fn bitxor(self, other: Self) -> Self {
        Self(self.0 ^ other.0)
    }
}

impl Not for Permissions {
    type Output = Self;
    fn not(self) -> Self {
        Self(!self.0 & Self::ALL.0)
    }
}

impl Serialize for Permissions {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.collect_seq(self.each().map(|(_, name)| name))
    }
}

impl<'de> Deserialize<'de> for Permissions {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        Vec::<String>::deserialize(deserializer)?.iter().try_fold(Self::NONE, |set, wanted| {
            Self::NAMES
                .iter()
                .find(|(_, name)| name == wanted)
                .map(|(bit, _)| set | *bit)
                .ok_or_else(|| D::Error::custom(format!("unknown permission {wanted}")))
        })
    }
}
