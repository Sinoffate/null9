//! Measures the delay, the work and the loudness of each effect, and saves what it sounds
//! like: `cargo run --release --example trial -- FOLDER voice.wav...`, with 48 kHz mono
//! WAV files of 16 bits.

use std::time::{Duration, Instant};
use std::{env, fs, path::Path};

use null9_voice_effects::{Effect, Voice};

const RATE: usize = 48000;
const PIECE: usize = RATE / 100;

const EFFECTS: [(&str, Option<Effect>); 10] = [
    ("none", None),
    ("higher-4", Some(Effect::Pitch(4.0))),
    ("higher-7", Some(Effect::Pitch(7.0))),
    ("higher-12", Some(Effect::Pitch(12.0))),
    ("lower-4", Some(Effect::Pitch(-4.0))),
    ("lower-7", Some(Effect::Pitch(-7.0))),
    ("lower-12", Some(Effect::Pitch(-12.0))),
    ("radio", Some(Effect::Radio)),
    ("robot-hum", Some(Effect::HumRobot)),
    ("robot-buzz", Some(Effect::BuzzRobot)),
];
/// Points of the loudness curve in each second.
const POINTS: usize = 4000;

fn main() {
    let mut args = env::args().skip(1);
    let folder = args.next().expect("a folder for the results");
    let voices: Vec<(String, Vec<f32>)> = args
        .map(|path| {
            let name = Path::new(&path).file_stem().unwrap().to_string_lossy().into_owned();
            (name, read(&path))
        })
        .collect();
    assert!(!voices.is_empty(), "at least one voice");
    fs::create_dir_all(&folder).unwrap();

    println!(
        "effect      delay heard, each voice (ms)   waits: average, 95%, longest (ms)   \
         work per 10 ms: median, 99%, longest; in silence (us)   louder (dB)"
    );
    for (name, effect) in EFFECTS {
        let (mut heard, mut behind, mut work, mut louder) = (vec![], vec![], vec![], vec![]);
        for (voice, sound) in &voices {
            let mut out = sound.clone();
            let mut changer = effect.map(|effect| Voice::new(effect, RATE));
            if let Some(changer) = &mut changer {
                for piece in out.chunks_mut(PIECE) {
                    let start = Instant::now();
                    changer.change(piece);
                    work.push(start.elapsed());
                    behind.push(changer.behind() * 1000.0 / RATE as f32);
                }
            }
            heard.push(format!("{:.1}", delay(sound, &out)));
            louder.push(format!("{:+.1}", 20.0 * (level(&out) / level(sound)).log10()));
            write(&format!("{folder}/{voice}-{name}.wav"), &out);
        }
        let quiet = effect.map(in_silence).unwrap_or_default();
        work.sort();
        behind.sort_by(f32::total_cmp);
        let part = |of: f32, all: usize| ((all as f32 * of) as usize).min(all.saturating_sub(1));
        let work_at = |of| work.get(part(of, work.len())).map_or(0.0, micros);
        let behind_at = |of| behind.get(part(of, behind.len())).copied().unwrap_or(0.0);
        println!(
            "{name:<11} {}   {:.1} {:.1} {:.1}   {:.1} {:.1} {:.1}; {:.1}   {}",
            heard.join(" "),
            behind.iter().sum::<f32>() / behind.len().max(1) as f32,
            behind_at(0.95),
            behind_at(1.0),
            work_at(0.5),
            work_at(0.99),
            work_at(1.0),
            micros(&quiet),
            louder.join(" "),
        );
    }
}

/// The median after a second of loud sound and a minute without any.
fn in_silence(effect: Effect) -> Duration {
    let mut voice = Voice::new(effect, RATE);
    voice.change(&mut (0..RATE).map(|i| (i % 300) as f32 * 50.0).collect::<Vec<_>>());
    let mut work: Vec<Duration> = (0..6000)
        .map(|_| {
            let mut piece = [0.0; PIECE];
            let start = Instant::now();
            voice.change(&mut piece);
            start.elapsed()
        })
        .collect();
    work.sort();
    work[work.len() / 2]
}

/// How late `out` gets louder and quieter compared with `sound`, in milliseconds. An effect
/// changes the waves themselves too much to compare those.
fn delay(sound: &[f32], out: &[f32]) -> f32 {
    let (a, b) = (curve(sound), curve(out));
    let most = POINTS * 60 / 1000;
    let alike = |late: usize| -> f32 {
        a[..a.len() - most].iter().zip(&b[late..]).map(|(a, b)| a * b).sum()
    };
    let best = (0..most).max_by(|x, y| alike(*x).total_cmp(&alike(*y))).unwrap();
    best as f32 * 1000.0 / POINTS as f32
}

/// The loudness over time, smoothed over 20 ms, around its average.
fn curve(sound: &[f32]) -> Vec<f32> {
    let step = RATE / POINTS;
    let short: Vec<f32> = sound.chunks(step).map(level).collect();
    let smooth: Vec<f32> = short.windows(POINTS / 50).map(|w| w.iter().sum::<f32>()).collect();
    let average = smooth.iter().sum::<f32>() / smooth.len() as f32;
    smooth.iter().map(|x| x - average).collect()
}

fn level(sound: &[f32]) -> f32 {
    (sound.iter().map(|x| x * x).sum::<f32>() / sound.len() as f32).sqrt()
}

fn micros(time: &Duration) -> f32 {
    time.as_nanos() as f32 / 1000.0
}

fn read(path: &str) -> Vec<f32> {
    let file = fs::read(path).unwrap();
    let number = |at: usize| u32::from_le_bytes(file[at..at + 4].try_into().unwrap()) as usize;
    assert!(&file[..4] == b"RIFF" && &file[8..12] == b"WAVE", "{path} is not a WAV file");
    let mut at = 12;
    loop {
        let (name, start) = (&file[at..at + 4], at + 8);
        let end = file.len().min(start + number(at + 4));
        if name == b"fmt " {
            let format = &file[start..end];
            assert!(
                format[2..4] == [1, 0] && number(start + 4) == RATE && format[14..16] == [16, 0],
                "{path} must have one channel, 48 kHz and 16 bits"
            );
        } else if name == b"data" {
            let (samples, _) = file[start..end].as_chunks::<2>();
            return samples.iter().map(|s| i16::from_le_bytes(*s).into()).collect();
        }
        at = end + end % 2;
    }
}

fn write(path: &str, sound: &[f32]) {
    let size = sound.len() as u32 * 2;
    let rate = RATE as u32;
    let mut file = Vec::new();
    file.extend(b"RIFF");
    file.extend((36 + size).to_le_bytes());
    file.extend(b"WAVEfmt ");
    file.extend(16_u32.to_le_bytes());
    file.extend([1, 0, 1, 0]);
    file.extend(rate.to_le_bytes());
    file.extend((rate * 2).to_le_bytes());
    file.extend([2, 0, 16, 0]);
    file.extend(b"data");
    file.extend(size.to_le_bytes());
    file.extend(sound.iter().flat_map(|x| (*x as i16).to_le_bytes()));
    fs::write(path, file).unwrap();
}
