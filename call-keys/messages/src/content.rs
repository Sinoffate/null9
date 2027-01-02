//! What is inside a message, as in `docs/direct-message-interface.md`. Everything here can
//! come from an app that someone changed.

use base64ct::{Base64, Encoding as _};
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};
use uuid::Uuid;

use crate::{
    backup_code::BackupKey,
    error::{Error, Result},
};

const VERSION: u64 = 1;
/// Largest readable message, in bytes.
const MAX_MESSAGE: usize = 40_000;
/// Longest text, in characters, as in channels.
const MAX_TEXT: usize = 8_000;
const MAX_NAME: usize = 100;
pub(crate) const MAX_FILES: usize = 10;
/// Longest text that was read in a picture, in characters, as in channels.
const MAX_WORDS: usize = 8_000;
/// What [`seal`] adds to a content, at most, in bytes.
const AROUND: usize = 300;

/// Standard base64 with padding, as everywhere in the interface.
pub fn base64(bytes: &[u8]) -> String {
    Base64::encode_string(bytes)
}

pub(crate) mod key {
    use super::*;

    pub fn serialize<S: serde::Serializer>(
        key: &[u8],
        serializer: S,
    ) -> std::result::Result<S::Ok, S::Error> {
        serializer.serialize_str(&base64(key))
    }

    pub fn deserialize<'de, D: serde::Deserializer<'de>>(
        deserializer: D,
    ) -> std::result::Result<Vec<u8>, D::Error> {
        let text = String::deserialize(deserializer)?;
        let key = Base64::decode_vec(&text).map_err(serde::de::Error::custom)?;
        if key.len() == 32 { Ok(key) } else { Err(serde::de::Error::custom("not a key")) }
    }
}

/// A public device key.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct DeviceKey(#[serde(with = "key")] pub Vec<u8>);

/// A sealed file. Not `Debug`, so that no log can hold its key.
#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct File {
    pub id: Uuid,
    pub name: String,
    /// Of the readable file.
    pub size: u64,
    #[serde(rename = "type")]
    pub media_type: String,
    #[serde(with = "key")]
    pub key: Vec<u8>,
    /// What the sender's device read in a picture, for search and screen readers only. They
    /// can have made it up, so it is never more than plain text.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub words: Option<String>,
}

#[derive(Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Text {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub body: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub reply_to: Option<Uuid>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub files: Vec<File>,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub voice: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub length_ms: Option<u64>,
}

/// Not `Debug`, so that no log can hold it.
#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum Content {
    Text(Text),
    Edit {
        of: Uuid,
        body: String,
    },
    Delete {
        of: Uuid,
    },
    React {
        of: Uuid,
        emoji: String,
        on: bool,
    },
    Name {
        name: String,
    },
    Nothing,
    /// Made by [`crate::Messages::approve`] only.
    DeviceApproved {
        user_id: Uuid,
        session_id: Uuid,
        device_key: DeviceKey,
    },
    /// Made by the library itself.
    MyDevices {
        device_keys: Vec<DeviceKey>,
    },
    /// Made by [`crate::Messages::revoke`] only.
    DeviceRevoked {
        device_keys: Vec<DeviceKey>,
    },
    /// A copy of the history for one device. Made by [`crate::Messages::send_history`] only.
    History {
        session_id: Uuid,
        file: File,
    },
    /// The key of the locked backup, or nothing once there is none to add to. Made by
    /// [`crate::Messages::turn_on_backup`] and its like only.
    Backup {
        key: Option<BackupKey>,
    },
}

impl Content {
    pub fn text(body: &str) -> Self {
        Self::Text(Text { body: Some(body.to_owned()), ..Text::default() })
    }

    /// Whether it makes no notice and does not count as unread.
    pub fn is_quiet(&self) -> bool {
        !matches!(self, Self::Text(_))
    }

    /// Whether it says whose a device is. That goes out even while everything else waits,
    /// because it is what others wait for. That a key is given up is as urgent, and tells
    /// nobody anything.
    pub fn is_about_devices(&self) -> bool {
        matches!(
            self,
            Self::DeviceApproved { .. }
                | Self::MyDevices { .. }
                | Self::DeviceRevoked { .. }
                | Self::Backup { key: None }
        )
    }

    /// Whether only a call of its own may write it, because that one checks more.
    pub(crate) fn has_own_call(&self) -> bool {
        self.is_about_devices() || matches!(self, Self::History { .. } | Self::Backup { .. })
    }

    /// How the history sorts it, and the message that it is about.
    pub(crate) fn place(&self) -> (&'static str, Option<Uuid>) {
        match self {
            Self::Text(_) => ("text", None),
            Self::Edit { of, .. } => ("edit", Some(*of)),
            Self::Delete { of } => ("delete", Some(*of)),
            Self::React { of, .. } => ("react", Some(*of)),
            Self::Name { .. } => ("name", None),
            Self::History { .. } => ("history", None),
            Self::Backup { .. } => ("backup", None),
            _ => ("other", None),
        }
    }

    pub(crate) fn file_ids(&self) -> Vec<Uuid> {
        match self {
            Self::Text(text) => text.files.iter().map(|file| file.id).collect(),
            Self::History { file, .. } => vec![file.id],
            _ => vec![],
        }
    }

    pub(crate) fn check(&self) -> Result<()> {
        let fits = |text: &str, most| text.chars().take(most + 1).count() <= most;
        let is_fine = match self {
            Self::Text(text) => {
                text.body.as_ref().is_none_or(|body| fits(body, MAX_TEXT))
                    && text.files.len() <= MAX_FILES
                    && text
                        .files
                        .iter()
                        .flat_map(|file| &file.words)
                        .all(|one| fits(one, MAX_WORDS))
            }
            Self::Edit { body, .. } => fits(body, MAX_TEXT),
            Self::Name { name } => fits(name, MAX_NAME),
            Self::React { emoji, .. } => fits(emoji, MAX_NAME),
            _ => true,
        };
        if is_fine { Ok(()) } else { Err(Error::TooLarge) }
    }
}

impl Text {
    /// Leaves out signs that nobody can see. What a device read is no reason to lose a message.
    fn clean_words(&mut self) {
        for file in &mut self.files {
            file.words =
                file.words.take().map(|words| visible(&words)).filter(|one| !one.is_empty());
        }
    }

    /// For sending. The words in pictures take what room the rest leaves them, so that the
    /// message goes in any case.
    pub(crate) fn to_send(&self) -> Result<Self> {
        let mut text = self.clone();
        text.clean_words();
        loop {
            let size = serde_json::to_string(&Content::Text(text.clone()))?.len();
            let over = (size + AROUND).saturating_sub(MAX_MESSAGE);
            let longest = text.files.iter_mut().map(|file| &mut file.words);
            let longest = longest.max_by_key(|words| words.as_ref().map_or(0, String::len));
            let Some(words) = longest.filter(|words| over > 0 && words.is_some()) else {
                return Ok(text);
            };
            // Little by little, so that the next longest one gives its part too.
            *words = words.take().and_then(|all| {
                let end = all.floor_char_boundary(all.len().saturating_sub(over.min(500)));
                let end = all[..end].rfind(char::is_whitespace)?;
                Some(all[..end].trim_end().to_owned()).filter(|rest| !rest.is_empty())
            });
        }
    }
}

/// As `words_in_picture` on the server, which never sees these.
fn visible(words: &str) -> String {
    let words = words.chars().map(|c| if c == '\t' { ' ' } else { c });
    let words: String =
        words.filter(|&c| c == '\n' || !c.is_control() && !is_invisible(c)).collect();
    words.trim().to_owned()
}

/// Text direction controls, blank letters and characters without a picture. The same list as
/// in the server's `text.rs`.
fn is_invisible(c: char) -> bool {
    matches!(c, '\u{AD}' | '\u{34F}' | '\u{61C}' | '\u{115F}' | '\u{1160}'
        | '\u{17B4}' | '\u{17B5}' | '\u{180B}'..='\u{180F}' | '\u{200B}' | '\u{200E}'
        | '\u{200F}' | '\u{2028}'..='\u{202E}' | '\u{2060}'..='\u{206F}' | '\u{2800}'
        | '\u{3164}' | '\u{FE00}'..='\u{FE0D}' | '\u{FEFF}' | '\u{FFA0}'
        | '\u{FFF0}'..='\u{FFFC}' | '\u{13430}'..='\u{13442}' | '\u{16FE4}'
        | '\u{1BCA0}'..='\u{1BCA3}' | '\u{1D159}' | '\u{1D173}'..='\u{1D17A}'
        | '\u{E0000}'..='\u{E0FFF}')
}

/// A message after it was opened.
pub(crate) struct Opened {
    pub id: Option<Uuid>,
    pub count: Option<u64>,
    pub quiet: bool,
    /// The time by the sender's clock, as they wrote it.
    pub said_at: Option<String>,
    /// `None` for what this version doesn't know, and for what is broken.
    pub content: Option<Content>,
}

#[derive(Deserialize)]
struct Outside {
    v: u64,
    id: Uuid,
    count: u64,
    #[serde(default)]
    quiet: bool,
    #[serde(default)]
    sent_at: Option<String>,
}

/// The bytes to encrypt. `body` holds the kind and what belongs to it.
pub(crate) fn seal(
    body: &Map<String, Value>,
    id: Uuid,
    count: u64,
    sent_at: i64,
    quiet: bool,
) -> Result<String> {
    let mut all = body.clone();
    all.insert("v".into(), VERSION.into());
    all.insert("id".into(), id.to_string().into());
    all.insert("count".into(), count.into());
    all.insert("sent_at".into(), rfc3339(sent_at).into());
    // Whoever doesn't know the kind learns from this whether to say anything.
    if quiet {
        all.insert("quiet".into(), true.into());
    }
    let text = Value::Object(all).to_string();
    if text.len() > MAX_MESSAGE { Err(Error::TooLarge) } else { Ok(text) }
}

pub(crate) fn open(text: &[u8]) -> Opened {
    let broken = Opened { id: None, count: None, quiet: false, said_at: None, content: None };
    if text.len() > MAX_MESSAGE {
        return broken;
    }
    let Ok(all) = serde_json::from_slice::<Value>(text) else {
        return broken;
    };
    let Ok(outside) = Outside::deserialize(&all) else {
        return broken;
    };
    let mut content = (outside.v == VERSION)
        .then(|| Content::deserialize(&all).ok())
        .flatten()
        .filter(|content| content.check().is_ok());
    if let Some(Content::Text(text)) = &mut content {
        text.clean_words();
    }
    // SQLite counts only this far.
    let count = Some(outside.count).filter(|count| i64::try_from(*count).is_ok());
    let quiet = content.as_ref().map_or(outside.quiet, Content::is_quiet);
    // Only a time, and nothing longer.
    let said_at = outside.sent_at.filter(|time| time.len() <= 40);
    Opened { id: Some(outside.id), count, quiet, said_at, content }
}

/// Milliseconds since 1970 as `2026-12-30T08:00:00Z`.
fn rfc3339(time: i64) -> String {
    let seconds = time.div_euclid(1000);
    let (days, rest) = (seconds.div_euclid(86_400), seconds.rem_euclid(86_400));
    // Years here start in March, so that a leap day is the last one.
    let days = days + 719_468;
    let era = days.div_euclid(146_097);
    let day_of_era = days.rem_euclid(146_097);
    let year_of_era =
        (day_of_era - day_of_era / 1_460 + day_of_era / 36_524 - day_of_era / 146_096) / 365;
    let day_of_year = day_of_era - (365 * year_of_era + year_of_era / 4 - year_of_era / 100);
    let shifted = (5 * day_of_year + 2) / 153;
    let day = day_of_year - (153 * shifted + 2) / 5 + 1;
    let month = if shifted < 10 { shifted + 3 } else { shifted - 9 };
    let year = year_of_era + era * 400 + i64::from(month <= 2);
    let (hour, minute, second) = (rest / 3_600, rest / 60 % 60, rest % 60);
    format!("{year:04}-{month:02}-{day:02}T{hour:02}:{minute:02}:{second:02}Z")
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[test]
    fn times_are_written_as_in_the_interface() {
        assert_eq!(rfc3339(0), "1970-01-01T00:00:00Z");
        assert_eq!(rfc3339(-1), "1969-12-31T23:59:59Z");
        assert_eq!(rfc3339(951_782_400_000), "2000-02-29T00:00:00Z");
        assert_eq!(rfc3339(1_798_617_600_999), "2026-12-30T08:00:00Z");
        assert_eq!(rfc3339(4_107_542_399_000), "2100-02-28T23:59:59Z");
        assert_eq!(rfc3339(4_107_542_400_000), "2100-03-01T00:00:00Z");
    }

    #[test]
    fn a_text_has_the_fields_of_the_interface() {
        let body = serde_json::to_value(Content::text("Dinner?")).unwrap();
        assert_eq!(body, json!({ "kind": "text", "body": "Dinner?" }));
        let text = seal(body.as_object().unwrap(), Uuid::nil(), 17, 0, false).unwrap();
        let read: Value = serde_json::from_str(&text).unwrap();
        let expected = json!({
            "v": 1, "id": Uuid::nil(), "count": 17, "sent_at": "1970-01-01T00:00:00Z",
            "kind": "text", "body": "Dinner?",
        });
        assert_eq!(read, expected);
        let opened = open(text.as_bytes());
        assert!(opened.content == Some(Content::text("Dinner?")));
        assert_eq!((opened.id, opened.count), (Some(Uuid::nil()), Some(17)));
    }

    #[test]
    fn what_is_broken_or_new_is_no_content() {
        let id = Uuid::nil();
        for broken in [
            json!([]),
            json!({ "v": 1, "count": 1, "kind": "nothing" }),
            json!({ "v": 1, "id": id, "count": -1, "kind": "nothing" }),
            json!({ "v": 2, "id": id, "count": 1, "kind": "nothing" }),
            json!({ "v": 1, "id": id, "count": 1, "kind": "sparkle" }),
            json!({ "v": 1, "id": id, "count": 1, "kind": "text", "body": "x".repeat(8_001) }),
            json!({ "v": 1, "id": id, "count": 1, "kind": "my_devices", "device_keys": ["AAAA"] }),
        ] {
            assert!(open(broken.to_string().as_bytes()).content.is_none(), "{broken}");
        }
        assert!(open(b"{").content.is_none());
    }
}
