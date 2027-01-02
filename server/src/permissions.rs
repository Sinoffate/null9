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
    MAKE_CHANNELS = 22, "make_channels";
    DELETE_CHANNELS = 23, "delete_channels";
    ARRANGE_CHANNELS = 24, "arrange_channels";
    CHANGE_CHANNEL_SOUND = 25, "change_channel_sound";
    GIVE_ROLES = 26, "give_roles";
    CHANGE_CHANNEL_PERMISSIONS = 27, "change_channel_permissions";
    EXPLAIN_ACCESS = 28, "explain_access";
    LIMIT_SHARES = 29, "limit_shares";
    SWITCH_RECORDING = 30, "switch_recording";
    SET_AWAY_CHANNEL = 31, "set_away_channel";
    MANAGE_INVITES = 32, "manage_invites";
    VIEW_BANS = 33, "view_bans";
    UNDO_BANS = 34, "undo_bans";
    TAKE_OUT_MEMBERS = 35, "take_out_members";
    JOIN_FULL_CHANNELS = 36, "join_full_channels";
    TURN_OFF_JOIN_SOUNDS = 37, "turn_off_join_sounds";
    START_STREAMS = 38, "start_streams";
    SHARE_SOUND = 39, "share_sound";
    REMOVE_REACTIONS = 40, "remove_reactions";
    REMOVE_THEMES = 41, "remove_themes";
    SHARE_THEMES = 42, "share_themes";
    RECORD_CALLS = 43, "record_calls";
    USE_JOIN_SOUND = 44, "use_join_sound";
    POKE = 45, "poke";
    PIN_MESSAGES = 46, "pin_messages";
    USE_CAMERA = 47, "use_camera";
    MANAGE_EMOJI = 48, "manage_emoji";
    HANDLE_REPORTS = 49, "handle_reports";
    RESTART_GAME_SERVERS = 50, "restart_game_servers";
    MAKE_EVENTS = 51, "make_events";
    GIVE_BADGES = 52, "give_badges";
    TURN_OFF_BANNERS = 53, "turn_off_banners";
    EDIT_SHELF = 54, "edit_shelf";
    EDIT_WELCOME = 55, "edit_welcome";
    INVITE_GUESTS = 56, "invite_guests";
    LOCK_DOWN = 57, "lock_down";
    OPEN_INCIDENTS = 58, "open_incidents";
    SAVE_COPIES = 59, "save_copies";
    LET_IN_MEMBERS = 60, "let_in_members";
}

impl Permissions {
    pub const NONE: Self = Self(0);

    /// The broad permissions, each with the parts that were split off. Older apps know only the
    /// broad ones.
    pub const PARTS: [(Self, Self); 9] = [
        (
            Self::MANAGE_CHANNELS,
            Self(
                Self::MAKE_CHANNELS.0
                    | Self::DELETE_CHANNELS.0
                    | Self::ARRANGE_CHANNELS.0
                    | Self::CHANGE_CHANNEL_SOUND.0,
            ),
        ),
        (
            Self::MANAGE_ROLES,
            Self(Self::GIVE_ROLES.0 | Self::CHANGE_CHANNEL_PERMISSIONS.0 | Self::EXPLAIN_ACCESS.0),
        ),
        (
            Self::MANAGE_SERVER,
            Self(
                Self::LIMIT_SHARES.0
                    | Self::SWITCH_RECORDING.0
                    | Self::SET_AWAY_CHANNEL.0
                    | Self::MANAGE_INVITES.0
                    | Self::MANAGE_EMOJI.0
                    | Self::EDIT_WELCOME.0,
            ),
        ),
        (Self::BAN_MEMBERS, Self(Self::VIEW_BANS.0 | Self::UNDO_BANS.0)),
        (Self::MOVE_MEMBERS, Self(Self::TAKE_OUT_MEMBERS.0 | Self::JOIN_FULL_CHANNELS.0)),
        (Self::MUTE_MEMBERS, Self::TURN_OFF_JOIN_SOUNDS),
        (Self::SHARE_SCREEN, Self(Self::START_STREAMS.0 | Self::SHARE_SOUND.0)),
        (
            Self::MANAGE_MESSAGES,
            Self(
                Self::REMOVE_REACTIONS.0
                    | Self::REMOVE_THEMES.0
                    | Self::PIN_MESSAGES.0
                    | Self::TURN_OFF_BANNERS.0,
            ),
        ),
        (Self::ATTACH_FILES, Self::SHARE_THEMES),
    ];

    /// What everyone can do on a new server.
    pub const DEFAULT: Self = Self(
        Self::VIEW_CHANNEL.0
            | Self::SEND_MESSAGES.0
            | Self::ADD_REACTIONS.0
            | Self::ATTACH_FILES.0
            | Self::CONNECT.0
            | Self::SPEAK.0
            | Self::WHISPER.0
            | Self::USE_CAMERA.0
            | Self::SHARE_SCREEN.0
            | Self::START_STREAMS.0
            | Self::SHARE_SOUND.0
            | Self::SHARE_THEMES.0
            | Self::RECORD_CALLS.0
            | Self::USE_JOIN_SOUND.0
            | Self::POKE.0,
    );

    /// The ready-made role for people who keep order.
    pub const MODERATOR: Self = Self(
        Self::CREATE_INVITES.0
            | Self::MANAGE_MESSAGES.0
            | Self::REMOVE_REACTIONS.0
            | Self::PIN_MESSAGES.0
            | Self::REMOVE_THEMES.0
            | Self::TURN_OFF_BANNERS.0
            | Self::MUTE_MEMBERS.0
            | Self::TURN_OFF_JOIN_SOUNDS.0
            | Self::MOVE_MEMBERS.0
            | Self::TAKE_OUT_MEMBERS.0
            | Self::JOIN_FULL_CHANNELS.0
            | Self::TIME_OUT_MEMBERS.0
            | Self::KICK_MEMBERS.0
            | Self::HANDLE_REPORTS.0
            | Self::LOCK_DOWN.0
            | Self::LET_IN_MEMBERS.0
            | Self::VIEW_LOG.0
            | Self::MAKE_EVENTS.0
            | Self::MANAGE_EMOJI.0,
    );

    /// The ones that can be changed for a single channel.
    pub const CHANNEL: Self = Self(
        Self::VIEW_CHANNEL.0
            | Self::SEND_MESSAGES.0
            | Self::ADD_REACTIONS.0
            | Self::ATTACH_FILES.0
            | Self::MANAGE_MESSAGES.0
            | Self::REMOVE_REACTIONS.0
            | Self::PIN_MESSAGES.0
            | Self::CONNECT.0
            | Self::SPEAK.0
            | Self::WHISPER.0
            | Self::PRIORITY_SPEAKER.0
            | Self::RECORD_CALLS.0
            | Self::USE_CAMERA.0
            | Self::SHARE_SCREEN.0
            | Self::START_STREAMS.0
            | Self::SHARE_SOUND.0
            | Self::MUTE_MEMBERS.0
            | Self::MOVE_MEMBERS.0
            | Self::TAKE_OUT_MEMBERS.0
            | Self::JOIN_FULL_CHANNELS.0
            | Self::MAKE_TEMPORARY_CHANNELS.0
            | Self::MANAGE_ROLES.0
            | Self::GIVE_ROLES.0
            | Self::CHANGE_CHANNEL_PERMISSIONS.0
            | Self::EXPLAIN_ACCESS.0
            | Self::INVITE_GUESTS.0
            | Self::SAVE_COPIES.0
            | Self::ANY_OF_CHANNELS.0,
    );

    /// Managing channels, with every part of it.
    pub const ANY_OF_CHANNELS: Self = Self(
        Self::MANAGE_CHANNELS.0
            | Self::MAKE_CHANNELS.0
            | Self::DELETE_CHANNELS.0
            | Self::ARRANGE_CHANNELS.0
            | Self::CHANGE_CHANNEL_SOUND.0,
    );

    /// What nobody has in a channel that is closed for writing, not even the owner. Taking
    /// something away takes none of these.
    pub const CHANGING: Self = Self(
        Self::SEND_MESSAGES.0 | Self::ATTACH_FILES.0 | Self::ADD_REACTIONS.0 | Self::PIN_MESSAGES.0,
    );

    /// What a lockdown can leave to moderators.
    pub const WRITING: Self = Self(Self::SEND_MESSAGES.0 | Self::ATTACH_FILES.0);

    /// The ready-made roles for one channel or group. Each has what the one before it has.
    pub const VOICE: Self =
        Self(Self::VIEW_CHANNEL.0 | Self::SEND_MESSAGES.0 | Self::CONNECT.0 | Self::SPEAK.0);
    pub const OPERATOR: Self = Self(
        Self::VOICE.0
            | Self::MANAGE_MESSAGES.0
            | Self::REMOVE_REACTIONS.0
            | Self::PIN_MESSAGES.0
            | Self::MUTE_MEMBERS.0
            | Self::MOVE_MEMBERS.0
            | Self::TAKE_OUT_MEMBERS.0
            | Self::JOIN_FULL_CHANNELS.0,
    );
    pub const CHANNEL_ADMIN: Self = Self(
        Self::OPERATOR.0
            | Self::MANAGE_CHANNELS.0
            | Self::CHANGE_CHANNEL_SOUND.0
            | Self::GIVE_ROLES.0
            | Self::CHANGE_CHANNEL_PERMISSIONS.0
            | Self::EXPLAIN_ACCESS.0,
    );

    /// All that is left to someone during a timeout.
    pub const TIMED_OUT: Self = Self::VIEW_CHANNEL;

    /// What it takes to share a screen in a call.
    pub const SHARE_IN_CALL: Self = Self(Self::CONNECT.0 | Self::SHARE_SCREEN.0);

    /// What it takes to stream a screen, in the call or not.
    pub const STREAM: Self = Self(Self::SHARE_IN_CALL.0 | Self::START_STREAMS.0);

    /// What it takes to send the sound of a share. Nobody can check what is in it, so without
    /// `speak` it would be a way around a mute.
    pub const SEND_SHARE_SOUND: Self = Self(Self::SPEAK.0 | Self::SHARE_SOUND.0);

    /// What everyone in a private conversation may do in its calls.
    pub const PRIVATE_CALL: Self = Self(
        Self::VIEW_CHANNEL.0
            | Self::SHARE_IN_CALL.0
            | Self::SEND_SHARE_SOUND.0
            | Self::USE_CAMERA.0
            | Self::RECORD_CALLS.0,
    );

    pub fn contains(self, other: Self) -> bool {
        self.0 & other.0 == other.0
    }

    pub const fn and(self, other: Self) -> Self {
        Self(self.0 | other.0)
    }

    pub fn has_any(self, other: Self) -> bool {
        self.0 & other.0 != 0
    }

    /// Each permission in the set, with its name.
    pub fn each(self) -> impl Iterator<Item = (Self, &'static str)> {
        Self::NAMES.iter().copied().filter(move |(bit, _)| self.contains(*bit))
    }

    pub fn is_empty(self) -> bool {
        self.0 == 0
    }
}

/// What is allowed and denied somewhere. Nothing is denied in a role itself.
#[derive(Clone, Copy, Debug, Default, PartialEq, sqlx::FromRow)]
pub struct Rules {
    pub allow: Permissions,
    pub deny: Permissions,
}

impl Rules {
    /// Reads what an app sent that doesn't know the parts. It sends back every name it was
    /// given, so the names don't say what the person meant. Only a broad permission that they
    /// changed says something about its parts, and everything else stays as it is in `stored`.
    pub fn read_older_app(self, stored: Self, settable: Permissions) -> Self {
        // These came later and are no part of anything. An app that doesn't know them sends them
        // back as they were, so for these the names do say what the person meant.
        let later = Permissions::POKE
            | Permissions::HANDLE_REPORTS
            | Permissions::GIVE_BADGES
            | Permissions::RESTART_GAME_SERVERS
            | Permissions::MAKE_EVENTS
            | Permissions::INVITE_GUESTS
            | Permissions::LOCK_DOWN
            | Permissions::OPEN_INCIDENTS
            | Permissions::SAVE_COPIES
            | Permissions::LET_IN_MEMBERS;
        let unknown = !(Permissions((1 << 22) - 1) | later);
        let mut new = Self {
            allow: self.allow & !unknown | stored.allow & unknown,
            deny: self.deny & !unknown | stored.deny & unknown,
        };
        for (broad, parts) in Permissions::PARTS {
            let says = |rules: Self| (rules.allow.contains(broad), rules.deny.contains(broad));
            if says(self) == says(stored) {
                continue;
            }
            let (allowed, denied) = says(self);
            let only_if = |yes| if yes { parts & settable } else { Permissions::NONE };
            new.allow = new.allow & !parts | only_if(allowed);
            new.deny = new.deny & !parts | only_if(denied);
        }
        new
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

#[cfg(test)]
mod tests {
    use super::*;

    fn allow(allow: Permissions) -> Rules {
        Rules { allow, ..Rules::default() }
    }

    #[test]
    fn every_new_permission_has_one_origin() {
        assert_eq!(Permissions::ALL.each().count(), 61);
        // Cameras and pokes are new, and were never part of anything.
        let everyone = Permissions::RECORD_CALLS
            | Permissions::USE_JOIN_SOUND
            | Permissions::USE_CAMERA
            | Permissions::POKE;
        // Planning events is new too, but it also lets someone change those of others.
        let new = everyone | Permissions::MAKE_EVENTS;
        // Nobody but the owner and administrators has these until someone gives them.
        let nobody = Permissions::HANDLE_REPORTS
            | Permissions::GIVE_BADGES
            | Permissions::EDIT_SHELF
            | Permissions::RESTART_GAME_SERVERS
            | Permissions::INVITE_GUESTS
            | Permissions::LOCK_DOWN
            | Permissions::OPEN_INCIDENTS
            | Permissions::SAVE_COPIES
            | Permissions::LET_IN_MEMBERS;
        for (permission, name) in
            Permissions::ALL.each().filter(|(p, _)| p.0 >= 1 << 22 && !nobody.contains(*p))
        {
            let origins =
                Permissions::PARTS.iter().filter(|(_, parts)| parts.contains(permission)).count();
            assert_eq!(origins + usize::from(new.contains(permission)), 1, "{name}");
        }
        // Nobody would get less from a new server or role than before the split.
        for (broad, parts) in Permissions::PARTS {
            for set in [Permissions::DEFAULT, Permissions::MODERATOR] {
                // Emoji are newer than the split, and moderators have them alone.
                let parts =
                    if set.contains(broad) { parts } else { parts & !Permissions::MANAGE_EMOJI };
                assert_eq!(set.contains(broad), set.contains(parts));
                assert_eq!(set.contains(broad), set.has_any(parts));
            }
        }
        assert!(Permissions::DEFAULT.contains(everyone));
        assert!(!Permissions::DEFAULT.contains(Permissions::MAKE_EVENTS));
        let given = Permissions::DEFAULT | Permissions::MODERATOR;
        assert!(!given.contains(Permissions::EDIT_SHELF));
    }

    #[test]
    fn an_older_app_changes_only_the_parts_of_what_it_changed() {
        let (broad, one) = (Permissions::MANAGE_CHANNELS, Permissions::MAKE_CHANNELS);
        let all = Permissions::ANY_OF_CHANNELS;
        let other = Permissions::KICK_MEMBERS;
        let save = |stored, sent| allow(sent).read_older_app(allow(stored), Permissions::ALL).allow;
        let none = Permissions::NONE;
        // It adds or takes away the broad one, and sends back the names it does not know.
        assert_eq!(save(none, broad), all);
        assert_eq!(save(one, broad | one), all);
        assert_eq!(save(all, all & !broad), none);
        assert_eq!(save(broad | one, one), none);
        // It changes something else. What was given in part stays given in part.
        assert_eq!(save(one, one | other), one | other);
        assert_eq!(save(broad | one, broad | one | other), broad | one | other);
        assert_eq!(save(broad | one, broad | other), broad | one | other);
        let recording = Permissions::RECORD_CALLS;
        assert_eq!(save(recording, other), recording | other);
        assert_eq!(save(none, recording | other), other);
        // It can't give or take what it does not know.
        let shelf = Permissions::EDIT_SHELF;
        assert_eq!(save(shelf, other), shelf | other);
        assert_eq!(save(none, shelf | other), other);
        // Poking is no part of anything, so the names say what is meant.
        let poke = Permissions::POKE;
        assert_eq!(save(poke | recording, other), recording | other);
        assert_eq!(save(none, poke), poke);
        assert_eq!(save(poke | one, poke | one | other), poke | one | other);
    }

    #[test]
    fn an_older_app_sets_a_channel_only_to_what_fits_there() {
        let (broad, part) = (Permissions::MANAGE_ROLES, Permissions::EXPLAIN_ACCESS);
        let here = part | Permissions::CHANGE_CHANNEL_PERMISSIONS | Permissions::GIVE_ROLES;
        let deny = |deny| Rules { deny, ..Rules::default() };
        let save = |stored: Rules, sent: Rules| sent.read_older_app(stored, Permissions::CHANNEL);
        assert_eq!(save(deny(broad | here), allow(broad | here)), allow(broad | here));
        assert_eq!(save(allow(broad | part), deny(broad)), deny(broad | here));
        assert_eq!(save(deny(broad | here), Rules::default()), Rules::default());
        assert_eq!(save(deny(part), Rules::default()), deny(part));
    }
}
