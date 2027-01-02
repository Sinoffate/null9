//! The share part with a made-up picture instead of a screen, for the tests.

use std::thread;
use std::time::{Duration, Instant};

use livekit::webrtc::prelude::I420Buffer;
use null9_share::apps::Apps;
use null9_share::area::Scope;
use null9_share::capture::{Picture, Show, Source};
use null9_share::cover::Mark;
use null9_share::obs::h264::Frame;
use null9_share::previews::{Previews, Small};
use null9_share::protocol::{Encoder, Format, Settings, Why};
use null9_share::rebuild::Rebuilder;

/// 600 times the same picture of 640x360, that x264 made. Only the first is a key frame.
const STILL: &[u8] = include_bytes!("../tests/still.h264");
/// The same in half the size.
const STILL_SMALL: &[u8] = include_bytes!("../tests/still_small.h264");
/// The same, made by SVT-AV1.
const STILL_AV1: &[u8] = include_bytes!("../tests/still.av1");
const STILL_SMALL_AV1: &[u8] = include_bytes!("../tests/still_small.av1");
/// A single key frame, made by x265. The media library can't decode it, so it is only sent.
const KEY_H265: &[u8] = include_bytes!("../tests/key.h265");

struct MadeUp {
    chosen_after: Duration,
    ends_after: Duration,
    /// How long a graphics card encodes, before it fails.
    encoded_for: Duration,
    /// Whether every tenth picture comes late, together with the next one. A graphics card
    /// that is busy with a game does that.
    in_pairs: bool,
    /// How long it also makes the smaller of two sizes, if that is wanted.
    light_for: Duration,
}

impl Source for MadeUp {
    fn run(self, _: &Settings, mut show: Show, previews: &Previews, _: &Apps) -> Why {
        thread::sleep(self.chosen_after);
        let mut format = Format::default();
        let mut card = if self.encoded_for.is_zero() { vec![] } else { frames(format) };
        let mut small = small_frames(format);
        let mut next_small = 0;
        let mut has_light = false;
        let start = Instant::now();
        let mut count = 0_usize;
        // It can't draw a cover.
        let mut mark = Mark::default();
        let mut next = 0;
        while start.elapsed() < self.ends_after {
            let wanted = if start.elapsed() < self.encoded_for {
                if let Some(most) = previews.is_due(Instant::now()) {
                    previews.give(Small::of(&mut draw(count), most));
                }
                let mut give = |frame: &Frame, size, is_light| {
                    show(Some(Picture::Encoded {
                        encoder: Encoder::Nvenc,
                        format,
                        frame: Frame { data: frame.data.clone(), is_key: frame.is_key },
                        size,
                        captured: (640, 360),
                        time: start.elapsed().as_micros() as i64,
                        mark,
                        is_light,
                    }))
                };
                let before =
                    has_light.then(|| give(&small[next_small % small.len()], (320, 180), true));
                let wanted = give(&card[next % card.len()], (640, 360), false);
                match before {
                    Some(before) => before.then(wanted),
                    None => wanted,
                }
            } else {
                show(Some(Picture::Plain { picture: draw(count), scope: Scope::Whole }))
            };
            count += 1;
            mark.turn = wanted.turn;
            next = if wanted.key_frame { 0 } else { next + 1 };
            has_light = wanted.light.is_some() && start.elapsed() < self.light_for;
            let is_key = wanted.light.is_some_and(|light| light.key_frame);
            next_small = if is_key { 0 } else { next_small + 1 };
            if format != wanted.format && !card.is_empty() {
                format = wanted.format;
                card = frames(format);
                small = small_frames(format);
                next_small = 0;
                next = 0;
            }
            let turn = Duration::from_secs(1) / wanted.frame_rate;
            match count % 10 {
                0 if self.in_pairs => {}
                1 if self.in_pairs => thread::sleep(turn * 2),
                _ => thread::sleep(turn),
            }
        }
        Why::CaptureEnded
    }
}

fn draw(count: usize) -> I420Buffer {
    let mut picture = I420Buffer::new(640, 360);
    let (y, u, v) = picture.data_mut();
    for (i, light) in y.iter_mut().enumerate() {
        *light = (i / 7 + count * 5) as u8;
    }
    // The tests know the picture by this. A black or blank one has 128 or 0.
    u.fill(40);
    v.fill(count as u8);
    picture
}

fn frames(format: Format) -> Vec<Frame> {
    let mut rebuilder = Rebuilder::new(format);
    let parts = match format {
        Format::H264 => return split_h264(STILL),
        Format::H265 => vec![KEY_H265],
        Format::Av1 => return split_av1(STILL_AV1),
    };
    parts.into_iter().filter_map(|part| rebuilder.rebuild(part).unwrap()).collect()
}

/// The same for the smaller of two sizes. Nobody asks for two in H.265.
fn small_frames(format: Format) -> Vec<Frame> {
    match format {
        Format::Av1 => split_av1(STILL_SMALL_AV1),
        _ => split_h264(STILL_SMALL),
    }
}

fn split_av1(all: &[u8]) -> Vec<Frame> {
    let mut rebuilder = Rebuilder::new(Format::Av1);
    let starts = starts_of_av1(all);
    let parts = split(all, |at| starts.contains(&at));
    parts.into_iter().filter_map(|part| rebuilder.rebuild(part).unwrap()).collect()
}

fn split_h264(all: &[u8]) -> Vec<Frame> {
    let mut rebuilder = Rebuilder::new(Format::H264);
    // It remembers the parameter sets, which come before the first picture.
    let parts = split(all, |at| all[at..].starts_with(&[0, 0, 1]));
    parts.into_iter().filter_map(|part| rebuilder.rebuild(part).unwrap()).collect()
}

fn split(all: &[u8], is_start: impl Fn(usize) -> bool) -> Vec<&[u8]> {
    let mut starts: Vec<_> = (0..all.len()).filter(|at| is_start(*at)).collect();
    starts.push(all.len());
    starts.windows(2).map(|ends| &all[ends[0]..ends[1]]).collect()
}

/// Where the pictures begin, each with a temporal delimiter.
fn starts_of_av1(all: &[u8]) -> Vec<usize> {
    let (mut starts, mut at) = (vec![], 0);
    while at < all.len() {
        if all[at] == 0x12 {
            starts.push(at);
        }
        // The units have no extension, and their size comes in groups of 7 bits.
        let (mut size, mut shift) = (0, 0);
        loop {
            at += 1;
            size |= usize::from(all[at] & 0x7f) << shift;
            shift += 7;
            if all[at] & 0x80 == 0 {
                break;
            }
        }
        at += 1 + size;
    }
    starts
}

fn main() {
    let seconds = |name, usual| {
        let given = std::env::var(name).ok().and_then(|text| text.parse().ok());
        Duration::from_secs(given.unwrap_or(usual))
    };
    null9_share::run::run(MadeUp {
        chosen_after: seconds("CHOSEN_AFTER", 0),
        ends_after: seconds("ENDS_AFTER", 600),
        encoded_for: seconds("ENCODED_FOR", 0),
        in_pairs: std::env::var_os("IN_PAIRS").is_some(),
        light_for: seconds("LIGHT_FOR", 600),
    });
}
