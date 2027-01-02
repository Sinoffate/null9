//! What the app and the share part say to each other: one line of JSON for each message. Only
//! the pixels of a preview and of a cover are no text.
//!
//! Anything unknown, too long or out of order is an error, and the share part then stops.

use std::fmt;
use std::num::NonZeroU32;

use serde::{Deserialize, Deserializer, Serialize, de};
use zeroize::{Zeroize, ZeroizeOnDrop, Zeroizing};

use crate::apps::{self, CoveringApp};
use crate::area::Area;
use crate::previews::LONGEST;

/// Longer than any real message. A token is the longest thing in one.
pub const LONGEST_LINE: usize = 16 * 1024;

/// How many slots the app puts keys in. The slot after these never gets one.
pub const KEY_SLOTS: u8 = 16;

#[derive(Debug, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Message {
    /// Counts up from 1, without gaps.
    pub n: u64,
    #[serde(rename = "do")]
    pub command: Command,
}

#[derive(Debug, PartialEq, Deserialize)]
#[serde(rename_all = "snake_case", deny_unknown_fields)]
pub enum Command {
    /// Say which encoders work on this computer, and end.
    Encoders,
    /// Share something. On Linux, the desktop lets the person choose what.
    Start(Settings),
    /// Get ready to take a stream from OBS instead.
    Receive(Stream),
    /// Wait for OBS on this port of this computer. It must know the password.
    Open { port: u16, password: Password },
    /// Connect to the media server and share, or connect again with a new token. The picture
    /// gets the name `track`, which tells the viewers which key it uses.
    /// The sound goes along only if there is some, and this gives its track a name.
    Connect {
        address: String,
        token: Token,
        track: String,
        #[serde(default)]
        sound: Option<String>,
    },
    /// Put a key in a slot, and the one for the sound in the slot next to it.
    Key {
        slot: u8,
        key: Key,
        #[serde(default)]
        sound: Option<Key>,
    },
    /// Encrypt with this slot from now on, or with none, and then nothing is sent.
    Use {
        #[serde(deserialize_with = "Option::deserialize")] // It may be null, not missing.
        slot: Option<u8>,
    },
    /// Overwrite the key in a slot.
    Forget { slot: u8 },
    /// Send no more than this from now on.
    Limit(Limits),
    /// Encode as this from now on. The connection then ends, as when a graphics card fails.
    /// Not for a stream, which OBS encodes.
    Format(Format),
    /// Leave out all pictures, or go on. Only for a stream, which can't be made smaller.
    Hold(bool),
    /// Also give the app small pictures of what is captured, of at most this size, or stop
    /// that. Not for a stream, which OBS shows itself.
    Preview(Option<PreviewSize>),
    /// Also tell the app about every second how sending goes, or stop that.
    Measure(bool),
    /// Show this instead of the screen from now on, or the screen again. Not for a stream.
    Cover(Option<Covering>),
    /// Enlarge the part around the mouse from now on, or show everything again. It does nothing
    /// without [`Settings::may_zoom`], where the share part can't know the mouse's place, and while
    /// the processor encodes on Windows. Not for a stream.
    Zoom(bool),
    /// Let only this part of the screen out from now on. Only if the share began with
    /// [`Settings::in_part`]. Another one may only come while the share is covered, so that viewers
    /// never see the frame move.
    Area(Area),
    /// Make each preview of the whole screen, as it was captured, or of what viewers see again. The
    /// person draws the frame on it. Only for a share in part.
    Look(bool),
    /// Let nothing of the screen out while a window of one of these apps is open on it. Only for a whole screen on Windows, also if only a part of it is shared.
    Apps(Vec<CoveringApp>),
    /// Go on after [`Report::Unchecked`], once a check works and nothing was open for a while.
    CheckAgain,
    /// The app is still there.
    Alive,
    /// End the share.
    Stop,
}

impl Command {
    fn makes_sense(&self) -> bool {
        match self {
            Command::Start(settings) => {
                !settings.name.is_empty()
                    && settings.limits.make_sense()
                    && (1..=5).contains(&settings.preset)
                    && apps::make_sense(&settings.apps)
                    && (settings.apps.is_empty() || settings.may_have_apps())
            }
            Command::Receive(stream) => !stream.name.is_empty() && stream.limits.make_sense(),
            Command::Open { port, password } => *port != 0 && password.0.len() >= 32,
            // One key must never encrypt two things.
            Command::Key { slot, key, sound } => *slot < KEY_SLOTS && sound.as_ref() != Some(key),
            Command::Forget { slot } => *slot < KEY_SLOTS,
            Command::Use { slot } => slot.is_none_or(|slot| slot < KEY_SLOTS),
            Command::Limit(limits) => limits.make_sense(),
            Command::Connect { track, sound, .. } => {
                !track.is_empty() && sound.as_ref().is_none_or(|name| !name.is_empty())
            }
            Command::Preview(Some(size)) => size.makes_sense(),
            Command::Area(area) => area.makes_sense(),
            Command::Apps(apps) => apps::make_sense(apps),
            Command::Cover(Some(Covering { picture: Some(size), .. })) => size.makes_sense(),
            Command::Encoders
            | Command::Cover(_)
            | Command::Format(_)
            | Command::Hold(_)
            | Command::Zoom(_)
            | Command::Look(_)
            | Command::Preview(None)
            | Command::Measure(_)
            | Command::CheckAgain
            | Command::Alive
            | Command::Stop => true,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Settings {
    /// The name that the share part must get in the call.
    pub name: String,
    pub cursor: bool,
    pub limits: Limits,
    /// What the person chose in the app, on Windows.
    #[serde(default)]
    pub what: Option<What>,
    #[serde(default)]
    pub encoder: Encoder,
    /// NVIDIA's name for how much work goes into each picture, from P1 to P5.
    #[serde(default = "best_preset")]
    pub preset: u8,
    /// Only for the encoder of a graphics card.
    #[serde(default)]
    pub format: Format,
    /// Record sound too, but never what this process and those that it started play. It is the
    /// app, which plays the call.
    #[serde(default)]
    pub sound_without: Option<NonZeroU32>,
    /// Whether [`Command::Zoom`] may come. A desktop on Linux has to hear of it at the start, and
    /// then leaves it to us to draw the mouse.
    #[serde(default)]
    pub may_zoom: bool,
    /// The person wants to share only a part of the screen. Nothing of it goes out before
    /// [`Command::Area`] says which.
    #[serde(default)]
    pub in_part: bool,
    /// As in [`Command::Apps`], from the first picture on.
    #[serde(default)]
    pub apps: Vec<CoveringApp>,
}

impl Settings {
    /// Whether [`Command::Apps`] may come. Nowhere else can we know which windows are in the picture.
    pub fn may_have_apps(&self) -> bool {
        matches!(self.what, Some(What::Screen(_)))
    }
}

fn best_preset() -> u8 {
    5
}

/// Something to share on Windows, as the app's list names it.
#[derive(Clone, Copy, Debug, PartialEq, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum What {
    Screen(i32),
    Window(i64),
}

/// What encodes the pictures. If the chosen one does not work, the next best does it, and in
/// the end the processor.
#[derive(Clone, Copy, Debug, Default, PartialEq, Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Encoder {
    #[default]
    Automatic,
    /// NVIDIA's own.
    Nvenc,
    /// The one that Windows or VA-API has for the card of another maker.
    Card,
    Processor,
}

/// How a graphics card encodes. If none can make the chosen one, or the media server does not
/// take it, it is H.264. What the processor encodes is always VP8.
#[derive(Clone, Copy, Debug, Default, PartialEq, Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Format {
    #[default]
    H264,
    H265,
    Av1,
}

/// How large a preview may be. It keeps the shape of what is captured.
#[derive(Clone, Copy, Debug, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PreviewSize {
    pub width: u32,
    pub height: u32,
}

impl PreviewSize {
    fn makes_sense(self) -> bool {
        (1..=LONGEST.0).contains(&self.width) && (1..=LONGEST.1).contains(&self.height)
    }
}

/// What viewers see instead of the screen.
#[derive(Clone, Copy, Debug, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Covering {
    /// Red, green and blue.
    pub color: [u8; 3],
    /// The size of a picture for the middle, if there is one. Right after this line come its
    /// pixels, with four bytes for each: red, green, blue, and one that means nothing.
    #[serde(default)]
    pub picture: Option<PreviewSize>,
    /// Viewers go on hearing the computer. Otherwise they hear nothing of it meanwhile.
    #[serde(default)]
    pub keeps_sound: bool,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Stream {
    /// The name that the share part must get in the call.
    pub name: String,
    /// What the server allows. A stream with more ends.
    pub limits: Limits,
}

/// The most to send.
#[derive(Clone, Copy, Debug, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Limits {
    pub frame_rate: u32,
    /// The most lines to send. Nothing means as many as were captured.
    #[serde(deserialize_with = "Option::deserialize")] // It may be null, not missing.
    pub height: Option<u32>,
    pub kbps: u32,
    /// Also send the picture in a smaller size, for viewers whose connection is slow. Only what
    /// a graphics card encodes as H.264 goes out in two sizes.
    #[serde(default)]
    pub light: Option<Light>,
}

/// The smaller of two sizes.
#[derive(Clone, Copy, Debug, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Light {
    /// The most lines.
    pub height: u32,
    pub kbps: u32,
}

impl Limits {
    fn make_sense(&self) -> bool {
        (1..=1000).contains(&self.frame_rate)
            && self.kbps > 0
            // An encoder can't make a picture smaller than this.
            && self.height.is_none_or(|height| height >= 16)
            && self.light.is_none_or(|light| light.height >= 16 && light.kbps > 0)
    }
}

/// A key. It never shows up in text, and is overwritten when dropped.
#[derive(PartialEq, Zeroize, ZeroizeOnDrop)]
pub struct Key(pub [u8; 32]);

impl fmt::Debug for Key {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Key")
    }
}

impl<'de> Deserialize<'de> for Key {
    fn deserialize<D: Deserializer<'de>>(from: D) -> Result<Self, D::Error> {
        let text = Zeroizing::new(String::deserialize(from)?);
        let digits = text.as_bytes();
        let mut key = Key([0; 32]);
        if digits.len() != 64 {
            return Err(de::Error::custom("a key of the wrong length"));
        }
        for (byte, pair) in key.0.iter_mut().zip(digits.chunks(2)) {
            let digit = |c: u8| (c as char).to_digit(16);
            let (Some(high), Some(low)) = (digit(pair[0]), digit(pair[1])) else {
                return Err(de::Error::custom("a key that is not hexadecimal"));
            };
            *byte = (high * 16 + low) as u8;
        }
        Ok(key)
    }
}

/// What lets the share part into the call. It never shows up in text.
#[derive(PartialEq, Deserialize, ZeroizeOnDrop)]
pub struct Token(pub String);

impl fmt::Debug for Token {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Token")
    }
}

/// What OBS must say. It never shows up in text.
#[derive(PartialEq, Deserialize, ZeroizeOnDrop)]
pub struct Password(pub String);

impl fmt::Debug for Password {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Password")
    }
}

/// Reads the app's messages and checks each one.
#[derive(Default)]
pub struct Reader {
    last: u64,
}

/// A message that we do not accept. It says nothing about the message, so that no key or
/// token can end up somewhere.
#[derive(Debug, PartialEq)]
pub struct Refused;

impl Reader {
    pub fn read(&mut self, line: &[u8]) -> Result<Message, Refused> {
        if line.len() > LONGEST_LINE {
            return Err(Refused);
        }
        let message: Message = serde_json::from_slice(line).map_err(|_| Refused)?;
        if message.n != self.last + 1 || !message.command.makes_sense() {
            return Err(Refused);
        }
        self.last = message.n;
        Ok(message)
    }
}

/// What the share part tells the app.
#[derive(Debug, PartialEq, Serialize)]
#[serde(rename_all = "snake_case", tag = "is")]
pub enum Report {
    /// Did what message `n` asked, or has begun to, if it takes a while.
    Done { n: u64 },
    /// Something is wrong with what OBS sends. The share goes on, or keeps waiting.
    Problem { what: Problem },
    /// These encoders work, best first, and all of them make H.264. `newer` has each one again
    /// with every other format that it can make. `zooms` says whether [`Command::Zoom`] can work here.
    Encoders { work: Vec<Encoder>, newer: Vec<(Encoder, Format)>, zooms: bool },
    /// This encodes the pictures from now on. Before the first of these, it is the processor.
    /// The format is only there if it is newer than H.264.
    EncodedBy {
        encoder: Encoder,
        #[serde(skip_serializing_if = "Option::is_none")]
        format: Option<Format>,
    },
    /// The person chose something, or a stream has begun, and this is its size. For a share in part,
    /// it is the size of the whole screen.
    Chosen { width: u32, height: u32 },
    /// The screen of a share in part has another size now. Nothing of it goes out before there is a
    /// new [`Command::Area`].
    Resized { width: u32, height: u32 },
    /// A window of one of the [`Command::Apps`] is open on the screen, and nothing of the screen goes out.
    /// It counts by its place in that list. Without one, Windows does not say whose window it is. The
    /// share part covers nothing by itself: viewers get no new picture until the app sends a cover.
    AppOpen { app: Option<usize> },
    /// Nothing is open any more, and new pictures of the screen go out, unless the share is covered.
    AppsGone,
    /// The check for these apps did not work, and nothing of the screen goes out before
    /// [`Command::CheckAgain`].
    Unchecked,
    /// The recorded sound does not go along. The picture still does. If the recording failed,
    /// this comes before `Chosen`, and otherwise after `Connected`.
    NoSound { why: WhyNoSound },
    /// Connected to the media server, and not sending yet.
    Connected,
    /// Pictures go out, encrypted with the key in use.
    Encrypted,
    /// No picture of the screen waits for the media library's encoder any more. If the library does
    /// not confirm it, this comes after a second anyway. What was encoded before can still wait to
    /// be sent on a slow connection, or be on its way to the viewers. If it is uncovered or covered
    /// anew before this, it is left out.
    Covered,
    /// A small picture of what is captured. Right after this line come its pixels, with four
    /// bytes for each.
    Preview { width: u32, height: u32 },
    /// How sending the pictures goes. Only while they go out.
    Sent(Sending),
    /// The connection broke, and nothing is sent. The app may send a new token.
    Lost,
    /// The last thing it says.
    Ended { why: Why },
}

/// What the media library has counted on this connection. It has numbers only, and nothing
/// about the other side.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct Sending {
    /// Another one each time that it counts from the start.
    pub stream: u32,
    /// With everything that WebRTC puts around the pictures.
    pub bytes: u64,
    pub frames: u32,
    pub width: u32,
    pub height: u32,
    pub codec: Option<String>,
    /// To the media server and back, in seconds.
    pub round_trip: Option<f64>,
    /// The part that got lost lately, from 0 to 1.
    pub lost: Option<f64>,
    /// What keeps the media library from a better picture, if it encodes.
    pub limit: Option<SendLimit>,
    /// What a graphics card may send now, as the connection allows, and the most that it could
    /// get.
    pub goal_kbps: Option<u32>,
    pub most_kbps: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum SendLimit {
    Bandwidth,
    Cpu,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Problem {
    /// The service is not WHIP.
    Service,
    /// The password is wrong.
    Password,
    /// It uses something other than H.264 with 8 bits and 4:2:0, or sends several sizes.
    Settings,
    /// It has too much time between key frames.
    KeyFrames,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum WhyNoSound {
    /// This system can't record it, or something is wrong with its sound.
    Failed,
    /// The window belongs to Null9, or to a program that started it.
    IsOurs,
    /// The window has gone, or does not say whose it is.
    UnknownWindow,
    /// The token does not let us send it.
    NotAllowed,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Why {
    /// The app asked for it.
    Stopped,
    /// The person closed the window to choose, or the desktop refused.
    NothingChosen,
    /// The desktop ended the capture, for example because the window was closed.
    CaptureEnded,
    /// This desktop can't capture.
    CannotCapture,
    /// OBS stopped streaming.
    StreamEnded,
    /// Another program uses the port.
    PortTaken,
    /// The stream has more lines, frames or data than the server allows.
    TooTall,
    TooFast,
    TooMuchData,
    /// The encryption did not work, so nothing was sent.
    NotEncrypted,
    /// The media server wanted a codec that we do not allow.
    WrongCodec,
    /// The app said something unknown.
    NotUnderstood,
}

#[cfg(test)]
mod tests {
    use super::*;

    const KEY: &str = "000102030405060708090a0b0c0d0e0f101112131415161718191A1B1C1D1E1F";

    fn read(line: &str) -> Result<Command, Refused> {
        Reader::default().read(line.as_bytes()).map(|message| message.command)
    }

    /// A message with these limits, on their own and in a start.
    fn with_limits(limits: &str) -> [String; 2] {
        [
            format!(r#"{{"n":1,"do":{{"limit":{limits}}}}}"#),
            format!(
                r#"{{"n":1,"do":{{"start":{{"name":"a:b:share","cursor":true,"limits":{limits}}}}}}}"#
            ),
        ]
    }

    #[test]
    fn reads_every_command() {
        let limits = Limits { frame_rate: 60, height: Some(1080), kbps: 8000, light: None };
        let [limit, start] = with_limits(r#"{"frame_rate":60,"height":1080,"kbps":8000}"#);
        assert_eq!(read(&limit), Ok(Command::Limit(limits)));
        let settings = Settings {
            name: "a:b:share".into(),
            cursor: true,
            limits,
            what: None,
            encoder: Encoder::Automatic,
            preset: 5,
            format: Format::H264,
            sound_without: None,
            may_zoom: false,
            in_part: false,
            apps: vec![],
        };
        assert_eq!(read(&start), Ok(Command::Start(settings.clone())));
        let more = r#""name":"a:b:share","what":{"window":197412},"encoder":"nvenc","preset":3,"format":"av1","sound_without":77,"may_zoom":true,"in_part":true"#;
        let settings = Settings {
            what: Some(What::Window(197412)),
            encoder: Encoder::Nvenc,
            preset: 3,
            format: Format::Av1,
            sound_without: NonZeroU32::new(77),
            may_zoom: true,
            in_part: true,
            ..settings
        };
        assert_eq!(
            read(&start.replace(r#""name":"a:b:share""#, more)),
            Ok(Command::Start(settings))
        );
        assert_eq!(read(r#"{"n":1,"do":"encoders"}"#), Ok(Command::Encoders));
        assert_eq!(read(r#"{"n":1,"do":{"format":"h265"}}"#), Ok(Command::Format(Format::H265)));
        assert_eq!(
            read(
                r#"{"n":1,"do":{"connect":{"address":"wss://a.example","token":"t","track":"w"}}}"#
            ),
            Ok(Command::Connect {
                address: "wss://a.example".into(),
                token: Token("t".into()),
                track: "w".into(),
                sound: None
            })
        );
        assert_eq!(
            read(
                r#"{"n":1,"do":{"connect":{"address":"wss://a.example","token":"t","track":"w","sound":"s"}}}"#
            ),
            Ok(Command::Connect {
                address: "wss://a.example".into(),
                token: Token("t".into()),
                track: "w".into(),
                sound: Some("s".into())
            })
        );
        let key = Key(std::array::from_fn(|i| i as u8));
        assert_eq!(
            read(&format!(r#"{{"n":1,"do":{{"key":{{"slot":15,"key":"{KEY}"}}}}}}"#)),
            Ok(Command::Key { slot: 15, key, sound: None })
        );
        let (key, sound) = (Key(std::array::from_fn(|i| i as u8)), Some(Key([0xab; 32])));
        let other = "ab".repeat(32);
        assert_eq!(
            read(&format!(
                r#"{{"n":1,"do":{{"key":{{"slot":0,"key":"{KEY}","sound":"{other}"}}}}}}"#
            )),
            Ok(Command::Key { slot: 0, key, sound })
        );
        assert_eq!(read(r#"{"n":1,"do":{"use":{"slot":3}}}"#), Ok(Command::Use { slot: Some(3) }));
        assert_eq!(read(r#"{"n":1,"do":{"use":{"slot":null}}}"#), Ok(Command::Use { slot: None }));
        assert_eq!(read(r#"{"n":1,"do":{"forget":{"slot":3}}}"#), Ok(Command::Forget { slot: 3 }));
        let stream = Stream { name: "a:b:share".into(), limits };
        assert_eq!(
            read(
                r#"{"n":1,"do":{"receive":{"name":"a:b:share","limits":{"frame_rate":60,"height":1080,"kbps":8000}}}}"#
            ),
            Ok(Command::Receive(stream))
        );
        assert_eq!(
            read(&format!(r#"{{"n":1,"do":{{"open":{{"port":47009,"password":"{KEY}"}}}}}}"#)),
            Ok(Command::Open { port: 47009, password: Password(KEY.into()) })
        );
        assert_eq!(read(r#"{"n":1,"do":{"hold":true}}"#), Ok(Command::Hold(true)));
        assert_eq!(read(r#"{"n":1,"do":{"zoom":true}}"#), Ok(Command::Zoom(true)));
        assert_eq!(read(r#"{"n":1,"do":{"look":true}}"#), Ok(Command::Look(true)));
        let area =
            r#"{"n":1,"do":{"area":{"left":2,"top":4,"width":640,"height":360,"of":[1921,1080]}}}"#;
        assert_eq!(
            read(area),
            Ok(Command::Area(Area { left: 2, top: 4, width: 640, height: 360, of: (1921, 1080) }))
        );
        for (from, to) in [("640", "641"), ("1921", "641"), (r#""left":2,"#, "")] {
            assert_eq!(read(&area.replace(from, to)), Err(Refused), "{to}");
        }
        assert_eq!(
            read(r#"{"n":1,"do":{"preview":{"width":1920,"height":1080}}}"#),
            Ok(Command::Preview(Some(PreviewSize { width: 1920, height: 1080 })))
        );
        assert_eq!(read(r#"{"n":1,"do":{"preview":null}}"#), Ok(Command::Preview(None)));
        assert_eq!(read(r#"{"n":1,"do":{"measure":true}}"#), Ok(Command::Measure(true)));
        for (width, height) in [(0, 540), (960, 0), (1921, 1080), (1920, 1081)] {
            let line =
                format!(r#"{{"n":1,"do":{{"preview":{{"width":{width},"height":{height}}}}}}}"#);
            assert!(read(&line).is_err(), "{line}");
        }
        assert_eq!(read(r#"{"n":1,"do":{"cover":null}}"#), Ok(Command::Cover(None)));
        let mut covering = Covering { color: [255, 0, 7], picture: None, keeps_sound: false };
        assert_eq!(
            read(r#"{"n":1,"do":{"cover":{"color":[255,0,7]}}}"#),
            Ok(Command::Cover(Some(covering)))
        );
        covering.picture = Some(PreviewSize { width: 1920, height: 1080 });
        covering.keeps_sound = true;
        assert_eq!(
            read(
                r#"{"n":1,"do":{"cover":{"color":[255,0,7],"picture":{"width":1920,"height":1080},"keeps_sound":true}}}"#
            ),
            Ok(Command::Cover(Some(covering)))
        );
        assert_eq!(read(r#"{"n":1,"do":"alive"}"#), Ok(Command::Alive));
        assert_eq!(read(r#"{"n":1,"do":"stop"}"#), Ok(Command::Stop));
    }

    #[test]
    fn reads_which_apps_cover_the_screen() {
        let names = vec![CoveringApp { file: "olk.exe".into(), name: "Mail".into() }];
        let list = r#"[{"file":"olk.exe","name":"Mail"}]"#;
        assert_eq!(read(&format!(r#"{{"n":1,"do":{{"apps":{list}}}}}"#)), Ok(Command::Apps(names)));
        assert_eq!(read(r#"{"n":1,"do":{"apps":[]}}"#), Ok(Command::Apps(vec![])));
        assert_eq!(read(r#"{"n":1,"do":"check_again"}"#), Ok(Command::CheckAgain));
        assert_eq!(
            read(r#"{"n":1,"do":{"apps":[{"file":"C:\\olk.exe","name":"Mail"}]}}"#),
            Err(Refused)
        );
        let [_, start] = with_limits(r#"{"frame_rate":60,"height":1080,"kbps":8000}"#);
        let with = |more: &str| {
            let line = start.replace(r#""name""#, &format!(r#"{more}"apps":{list},"name""#));
            read(&line).is_ok()
        };
        assert!(with(r#""what":{"screen":0},"#));
        // Nobody can tell there what is in the picture.
        assert!(!with(r#""what":{"window":7},"#));
        assert!(!with(""));
    }

    #[test]
    fn refuses_what_it_does_not_know() {
        for line in [
            "",
            "stop",
            r#"{"n":1,"do":"dance"}"#,
            r#"{"n":1,"do":"stop","more":1}"#,
            r#"{"n":1,"do":"stop"} {"n":2,"do":"stop"}"#,
            r#"{"n":1,"do":{"use":{}}}"#,
            r#"{"n":1,"do":{"connect":{"address":"wss://a.example","token":"t"}}}"#,
            r#"{"n":1,"do":{"start":{"name":"a"}}}"#,
        ] {
            assert_eq!(read(line), Err(Refused), "{line}");
        }
    }

    #[test]
    fn refuses_values_that_make_no_sense() {
        for line in [
            r#"{"n":1,"do":{"connect":{"address":"wss://a.example","token":"t","track":""}}}"#,
            r#"{"n":1,"do":{"use":{"slot":16}}}"#,
            r#"{"n":1,"do":{"cover":{}}}"#,
            r#"{"n":1,"do":{"cover":{"color":[0,0]}}}"#,
            r#"{"n":1,"do":{"cover":{"color":[0,0,256]}}}"#,
            r#"{"n":1,"do":{"cover":{"color":[0,0,0],"picture":{"width":0,"height":1}}}}"#,
            r#"{"n":1,"do":{"cover":{"color":[0,0,0],"picture":{"width":1920,"height":1081}}}}"#,
            r#"{"n":1,"do":{"forget":{"slot":16}}}"#,
            r#"{"n":1,"do":{"open":{"port":47009,"password":"short"}}}"#,
            r#"{"n":1,"do":{"connect":{"address":"wss://a.example","token":"t","track":"w","sound":""}}}"#,
            &format!(r#"{{"n":1,"do":{{"key":{{"slot":1,"key":"{KEY}","sound":"0011"}}}}}}"#),
            // The same key for both.
            &format!(r#"{{"n":1,"do":{{"key":{{"slot":1,"key":"{KEY}","sound":"{KEY}"}}}}}}"#),
            &format!(r#"{{"n":1,"do":{{"open":{{"port":0,"password":"{KEY}"}}}}}}"#),
            &format!(r#"{{"n":1,"do":{{"key":{{"slot":16,"key":"{KEY}"}}}}}}"#),
            r#"{"n":1,"do":{"key":{"slot":1,"key":"0011"}}}"#,
            &format!(r#"{{"n":1,"do":{{"key":{{"slot":1,"key":"{}"}}}}}}"#, KEY.replace('A', "g")),
            &format!(r#"{{"n":1,"do":{{"key":{{"slot":1,"key":"{}é"}}}}}}"#, &KEY[2..]),
        ] {
            assert_eq!(read(line), Err(Refused), "{line}");
        }
    }

    #[test]
    fn refuses_limits_that_make_no_sense() {
        for limits in [
            r#"{"frame_rate":0,"height":1080,"kbps":1}"#,
            r#"{"frame_rate":30,"height":0,"kbps":1}"#,
            r#"{"frame_rate":30,"height":1080,"kbps":0}"#,
            r#"{"frame_rate":30,"height":1080,"kbps":-1}"#,
            r#"{"frame_rate":30,"height":1080,"kbps":1,"more":1}"#,
            r#"{"frame_rate":30,"kbps":1}"#,
        ] {
            for line in with_limits(limits) {
                assert_eq!(read(&line), Err(Refused), "{line}");
            }
        }
        let [_, start] = with_limits(r#"{"frame_rate":30,"height":null,"kbps":1}"#);
        assert!(read(&start).is_ok());
        assert_eq!(read(&start.replace("a:b:share", "")), Err(Refused));
        for more in [
            r#""preset":0"#,
            r#""preset":6"#,
            r#""encoder":"best""#,
            r#""what":{}"#,
            r#""sound_without":0"#,
        ] {
            let start = start.replace(r#""cursor":true"#, &format!(r#""cursor":true,{more}"#));
            assert_eq!(read(&start), Err(Refused), "{more}");
        }
    }

    #[test]
    fn numbers_count_up_without_gaps() {
        let mut reader = Reader::default();
        let mut number = |n: u64| reader.read(format!(r#"{{"n":{n},"do":"alive"}}"#).as_bytes());
        assert!(number(1).is_ok());
        assert!(number(2).is_ok());
        assert_eq!(number(2), Err(Refused));
        assert_eq!(number(4), Err(Refused));
        assert_eq!(read(r#"{"n":0,"do":"alive"}"#), Err(Refused));
        assert_eq!(read(r#"{"n":2,"do":"alive"}"#), Err(Refused));
    }

    #[test]
    fn refuses_a_line_that_is_too_long() {
        let line = |spaces: usize| format!(r#"{{"n":1,"do":"stop"{}}}"#, " ".repeat(spaces));
        let short = line(0).len();
        assert!(read(&line(LONGEST_LINE - short)).is_ok());
        assert_eq!(read(&line(LONGEST_LINE - short + 1)), Err(Refused));
    }

    #[test]
    fn never_shows_a_key_or_token() {
        let connect = Command::Connect {
            address: "a".into(),
            token: Token("secret".into()),
            track: "w".into(),
            sound: None,
        };
        assert!(!format!("{connect:?}").contains("secret"));
        assert_eq!(format!("{:?}", Key([7; 32])), "Key");
        let open = Command::Open { port: 1, password: Password("secret".into()) };
        assert!(!format!("{open:?}").contains("secret"));
    }

    #[test]
    fn writes_reports() {
        let text = |report| serde_json::to_string(&report).unwrap();
        assert_eq!(text(Report::Done { n: 7 }), r#"{"is":"done","n":7}"#);
        assert_eq!(
            text(Report::Chosen { width: 640, height: 360 }),
            r#"{"is":"chosen","width":640,"height":360}"#
        );
        assert_eq!(text(Report::Encrypted), r#"{"is":"encrypted"}"#);
        assert_eq!(text(Report::Covered), r#"{"is":"covered"}"#);
        assert_eq!(
            text(Report::Encoders {
                work: vec![Encoder::Nvenc, Encoder::Card],
                newer: vec![(Encoder::Nvenc, Format::Av1)],
                zooms: true,
            }),
            r#"{"is":"encoders","work":["nvenc","card"],"newer":[["nvenc","av1"]],"zooms":true}"#
        );
        assert_eq!(
            text(Report::EncodedBy { encoder: Encoder::Processor, format: None }),
            r#"{"is":"encoded_by","encoder":"processor"}"#
        );
        assert_eq!(
            text(Report::EncodedBy { encoder: Encoder::Card, format: Some(Format::H265) }),
            r#"{"is":"encoded_by","encoder":"card","format":"h265"}"#
        );
        let sent = Sending { stream: 7, bytes: 900, lost: Some(0.5), ..Sending::default() };
        let sent = Sending { limit: Some(SendLimit::Cpu), most_kbps: 8000, ..sent };
        assert_eq!(
            text(Report::Sent(sent)),
            concat!(
                r#"{"is":"sent","stream":7,"bytes":900,"frames":0,"width":0,"height":0,"#,
                r#""codec":null,"round_trip":null,"lost":0.5,"limit":"cpu","#,
                r#""goal_kbps":null,"most_kbps":8000}"#
            )
        );
        assert_eq!(
            text(Report::Ended { why: Why::NothingChosen }),
            r#"{"is":"ended","why":"nothing_chosen"}"#
        );
    }
}
