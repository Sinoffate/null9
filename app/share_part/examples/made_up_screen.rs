//! The share part with a made-up screen that tests/covered.rs finds again in what a viewer sees.
//!
//! `GIVEN` names a file. The program writes down in it when it gave which picture to the share
//! part.
//!
//! `made_up_screen draw 300` prints that many pictures, to make tests/covered/screen.h264 from.

use std::collections::VecDeque;
use std::fs::File;
use std::io::Write;
use std::thread;
use std::time::{Duration, Instant, SystemTime};

use livekit::webrtc::prelude::I420Buffer;
use null9_share::apps::Apps;
use null9_share::area::Scope;
use null9_share::capture::{Picture, Show, Source};
use null9_share::cover::Mark;
use null9_share::obs::h264::{Frame, Rebuilder};
use null9_share::previews::Previews;
use null9_share::protocol::{Encoder, Format, Settings, Why};
use null9_share::zoom::{Part, Zoom};

#[path = "../tests/covered/pattern.rs"]
mod pattern;

use pattern::{HEIGHT, WIDTH, draw};

/// Pictures 0 to 299, that x264 made. Only the first is a key frame.
const CLIP: &[u8] = include_bytes!("../tests/covered/screen.h264");

/// The same in half the size.
const SMALL_CLIP: &[u8] = include_bytes!("../tests/covered/screen_small.h264");
const SMALL_COVER: &[u8] = include_bytes!("../tests/covered/cover_small.h264");

/// 30 pictures of the cover in tests/covered.rs, made in the same way.
const COVER: &[u8] = include_bytes!("../tests/covered/cover.h264");

struct MadeUp {
    given: File,
    /// How long a graphics card encodes, before it fails.
    encoded_for: Duration,
    /// Whether that card goes on with the screen when it should draw the cover.
    draws_no_cover: bool,
    /// Whether it gives nothing at all then.
    gives_no_cover: bool,
    /// How many pictures a slow capture is behind.
    behind: usize,
}

impl MadeUp {
    fn write_down(&mut self, number: u16) {
        let now = SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).unwrap();
        // In one piece, because the test reads it meanwhile.
        self.given.write_all(format!("{number} {}\n", now.as_micros()).as_bytes()).unwrap();
    }
}

impl Source for MadeUp {
    fn run(mut self, _: &Settings, mut show: Show, _: &Previews, _: &Apps) -> Why {
        let card = if self.encoded_for.is_zero() { vec![] } else { frames(CLIP) };
        let covers = frames(COVER);
        // They always go along with the larger ones, and begin anew together with them.
        let (small_card, small_covers) = (frames(SMALL_CLIP), frames(SMALL_COVER));
        let mut has_light = false;
        let start = Instant::now();
        let mut waiting = VecDeque::new();
        // Numbers of the card's clip are never used again, so that nobody mixes them up.
        let mut number = card.len() as u16;
        let mut next = 0;
        let mut mark = Mark::default();
        let mut zoom = Zoom::default();
        let mut part = Part::WHOLE;
        loop {
            let wanted = if mark.is_cover && self.gives_no_cover {
                let wanted = show(None);
                mark = wanted.mark();
                next = 0;
                wanted
            } else if start.elapsed() < self.encoded_for {
                // The first picture after a change still shows what came before.
                let (clip, small) =
                    if mark.is_cover { (&covers, &small_covers) } else { (&card, &small_card) };
                if !mark.is_cover {
                    self.write_down(next as u16);
                }
                let mut give = |Frame { data, is_key }: &Frame, scale, is_light| {
                    show(Some(Picture::Encoded {
                        encoder: Encoder::Nvenc,
                        format: Format::H264,
                        frame: Frame { data: data.clone(), is_key: *is_key },
                        size: (WIDTH / scale, HEIGHT / scale),
                        captured: (WIDTH, HEIGHT),
                        time: start.elapsed().as_micros() as i64,
                        mark,
                        is_light,
                    }))
                };
                let before = has_light.then(|| give(&small[next], 2, true));
                let wanted = give(&clip[next], 1, false);
                let wanted = match before {
                    Some(before) => before.then(wanted),
                    None => wanted,
                };
                has_light = wanted.light.is_some();
                let before = mark;
                mark = wanted.mark();
                mark.is_cover &= !self.draws_no_cover;
                next = match () {
                    () if wanted.key_frame => 0,
                    () if wanted.light.is_some_and(|light| light.key_frame) => 0,
                    // Like a real encoder, it makes no key frame of its own for this.
                    () if mark.is_cover != before.is_cover => 1,
                    () => (next + 1) % clip.len(),
                };
                wanted
            } else {
                waiting.push_back((number, draw(number)));
                number += 1;
                if waiting.len() <= self.behind {
                    continue;
                }
                let (number, picture) = waiting.pop_front().unwrap();
                self.write_down(number);
                show(Some(Picture::Plain { picture: enlarged(picture, part), scope: Scope::Whole }))
            };
            part = zoom.next(wanted.zoom, None, Instant::now());
            thread::sleep(Duration::from_secs(1) / wanted.frame_rate);
        }
    }
}

/// The same picture with only this part of it, in the size of the whole.
fn enlarged(picture: I420Buffer, part: Part) -> I420Buffer {
    if part == Part::WHOLE {
        return picture;
    }
    let pixels = part.in_pixels((WIDTH, HEIGHT));
    let (left, top) = (pixels.left as usize / 2, pixels.top as usize / 2);
    let mut cut = I420Buffer::new(pixels.size.0, pixels.size.1);
    let (strides, cut_strides) = (picture.strides(), cut.strides());
    let (from, to) = (picture.data(), cut.data_mut());
    for (from, line, to, cut_line, scale) in [
        (from.0, strides.0, to.0, cut_strides.0, 2),
        (from.1, strides.1, to.1, cut_strides.1, 1),
        (from.2, strides.2, to.2, cut_strides.2, 1),
    ] {
        let from = from[top * scale * line as usize..].chunks(line as usize);
        for (from, to) in from.zip(to.chunks_mut(cut_line as usize)) {
            to.copy_from_slice(&from[left * scale..][..to.len()]);
        }
    }
    cut.scale(WIDTH as i32, HEIGHT as i32)
}

fn frames(clip: &[u8]) -> Vec<Frame> {
    let mut rebuilder = Rebuilder::default();
    let mut starts: Vec<_> =
        (0..clip.len() - 3).filter(|at| clip[*at..].starts_with(&[0, 0, 1])).collect();
    starts.push(clip.len());
    // It remembers the parameter sets, which come before the first picture.
    let units = starts.windows(2).map(|ends| &clip[ends[0]..ends[1]]);
    units.filter_map(|unit| rebuilder.rebuild(unit).unwrap()).collect()
}

fn main() {
    let mut words = std::env::args().skip(1);
    if words.next().as_deref() == Some("draw") {
        let count: u16 = words.next().unwrap().parse().unwrap();
        let mut out = std::io::stdout().lock();
        for number in 0..count {
            let picture = draw(number);
            let (y, u, v) = picture.data();
            [y, u, v].into_iter().for_each(|plane| out.write_all(plane).unwrap());
        }
        return;
    }
    let count = |name| std::env::var(name).ok().map_or(0, |text| text.parse().unwrap());
    null9_share::run::run(MadeUp {
        given: File::create(std::env::var_os("GIVEN").expect("GIVEN names a file")).unwrap(),
        encoded_for: Duration::from_secs(count("ENCODED_FOR")),
        gives_no_cover: std::env::var_os("GIVES_NO_COVER").is_some(),
        draws_no_cover: std::env::var_os("DRAWS_NO_COVER").is_some(),
        behind: count("BEHIND") as usize,
    });
}
