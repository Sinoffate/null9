//! TRIAL ONLY (#627): the share part with a film from a file, plain or encoded already.
//!
//! `FILM` is raw I420 of `FILM_SIZE`. Or `SHARP` and `LIGHT` are H.264 of `SHARP_SIZE` and
//! `LIGHT_SIZE`, each with one key frame, at the start. They stand in for a graphics card.

use std::env::var;
use std::thread;
use std::time::{Duration, Instant};

use livekit::webrtc::prelude::I420Buffer;
use null9_share::capture::{Picture, Show, Source};
use null9_share::obs::h264::{Frame, Rebuilder};
use null9_share::previews::Previews;
use null9_share::protocol::{Encoder, Settings, Why};

struct Film;

fn size(name: &str) -> (u32, u32) {
    let text = var(name).unwrap();
    let (width, height) = text.split_once('x').unwrap();
    (width.parse().unwrap(), height.parse().unwrap())
}

fn frames(name: &str) -> Vec<Frame> {
    let data = std::fs::read(var(name).unwrap()).unwrap();
    let mut starts: Vec<_> =
        (0..data.len() - 3).filter(|at| data[*at..].starts_with(&[0, 0, 1])).collect();
    starts.push(data.len());
    let mut rebuilder = Rebuilder::default();
    let units = starts.windows(2).map(|ends| &data[ends[0]..ends[1]]);
    units.filter_map(|unit| rebuilder.rebuild(unit).unwrap()).collect()
}

fn copy(frame: &Frame) -> Frame {
    Frame { data: frame.data.clone(), is_key: frame.is_key }
}

impl Source for Film {
    fn run(self, _: &Settings, mut show: Show, _: &Previews) -> Why {
        let start = Instant::now();
        let mut turn = 0_u32;
        let mut wait = |rate: u32| {
            turn += 1;
            let next = start + Duration::from_secs(1) * turn / rate;
            thread::sleep(next.saturating_duration_since(Instant::now()));
        };
        if var("FILM").is_ok() {
            let film = std::fs::read(var("FILM").unwrap()).unwrap();
            let (width, height) = size("FILM_SIZE");
            let pixels = (width * height) as usize;
            for data in film.chunks_exact(pixels * 3 / 2).cycle() {
                let mut picture = I420Buffer::new(width, height);
                let (y, u, v) = picture.data_mut();
                y.copy_from_slice(&data[..pixels]);
                u.copy_from_slice(&data[pixels..pixels * 5 / 4]);
                v.copy_from_slice(&data[pixels * 5 / 4..]);
                wait(show(Picture::Plain(picture)).frame_rate);
            }
        }
        let (sharp, light) = (frames("SHARP"), var("LIGHT").map(|_| frames("LIGHT")).ok());
        let (sharp_size, light_size) =
            (size("SHARP_SIZE"), light.as_ref().map(|_| size("LIGHT_SIZE")));
        let (mut at, mut light_at) = (0, 0);
        loop {
            let wanted = show(Picture::Encoded {
                encoder: Encoder::Nvenc,
                frame: copy(&sharp[at % sharp.len()]),
                size: sharp_size,
                light: light
                    .as_ref()
                    .map(|light| (copy(&light[light_at % light.len()]), light_size.unwrap())),
                captured: sharp_size,
                time: start.elapsed().as_micros() as i64,
            });
            at = if wanted.key_frame { 0 } else { at + 1 };
            light_at =
                if wanted.light.is_some_and(|light| light.key_frame) { 0 } else { light_at + 1 };
            wait(wanted.frame_rate);
        }
    }
}

fn main() {
    null9_share::run::run(Film);
}
