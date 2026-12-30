use std::sync::Arc;

use ogg::{PacketWriteEndInfo, PacketWriter};

use crate::Playing;
use crate::message::{LARGEST, LONGEST, Message, Player};
use crate::opus::RATE;
use crate::recorder::Recorder;

fn tone(pitch: f64, samples: usize) -> Vec<i16> {
    (0..samples)
        .map(|at| {
            let turn = at as f64 * pitch * std::f64::consts::TAU / f64::from(RATE);
            (turn.sin() * 8000.0) as i16
        })
        .collect()
}

fn record(sound: &[i16]) -> Vec<u8> {
    let mut recorder = Recorder::new().unwrap();
    // WebRTC hands over 10 ms at a time.
    for piece in sound.chunks(480) {
        recorder.take(piece).unwrap();
    }
    recorder.finish().unwrap()
}

fn play(file: &[u8], from: u64) -> Vec<i16> {
    let mut player = Player::new(Arc::new(Message::read(file).unwrap()), from).unwrap();
    let mut sound = Vec::new();
    let mut piece = [0; 1000];
    loop {
        let count = player.read(&mut piece).unwrap();
        sound.extend(&piece[..count]);
        if count < piece.len() {
            return sound;
        }
    }
}

/// How far two sounds are apart, against how loud the first one is.
fn difference(one: &[i16], other: &[i16]) -> f64 {
    assert_eq!(one.len(), other.len());
    let power = |sum: f64, x: f64| sum + x * x;
    let apart = one.iter().zip(other).map(|(a, b)| f64::from(*a) - f64::from(*b)).fold(0.0, power);
    (apart / one.iter().map(|a| f64::from(*a)).fold(0.0, power)).sqrt()
}

#[test]
fn what_was_said_comes_back_whole_and_in_time() {
    for samples in [1, 959, 960, 961, 47_999, 123_456] {
        let sound = tone(440.0, samples);
        let played = play(&record(&sound), 0);
        assert_eq!(played.len(), samples);
        if samples > 40_000 {
            assert!(difference(&sound, &played) < 0.1, "{}", difference(&sound, &played));
        }
    }
}

#[test]
fn jumping_gives_the_same_sound_from_there() {
    let sound = [tone(440.0, 48_000), tone(700.0, 48_000), tone(300.0, 30_000)].concat();
    let file = record(&sound);
    let whole = play(&file, 0);
    for from in [1, 100, 3839, 3840, 50_000, 95_999, 125_999] {
        let part = play(&file, from as u64);
        assert_eq!(part.len(), sound.len() - from);
        if part.len() > 20_000 {
            assert!(difference(&whole[from..], &part) < 0.02, "{from}");
        }
    }
    assert!(play(&file, 126_000).is_empty());
    assert!(play(&file, u64::MAX).is_empty());
}

/// Something like a voice: a wave with overtones that slowly gets higher and louder.
fn voice(samples: usize) -> Vec<i16> {
    let mut turn = 0.0f64;
    (0..samples)
        .map(|at| {
            turn += (110.0 + at as f64 / 2000.0) * std::f64::consts::TAU / f64::from(RATE);
            let wave = turn.sin() + (turn * 2.0).sin() * 0.3 + (turn * 5.0).sin() * 0.1;
            (wave * (2000.0 + at as f64 / 100.0)) as i16
        })
        .collect()
}

#[test]
fn faster_is_shorter_but_no_higher() {
    let file = record(&voice(200_000));
    let message = Arc::new(Message::read(&file).unwrap());
    for (percent, from) in [(150, 0), (200, 0), (200, 50_000)] {
        let mut playing = Playing::new(message.clone(), from, percent).unwrap();
        let mut sound = Vec::new();
        let mut piece = [0; 2400];
        while let Ok(count @ 1..) = playing.read(&mut piece) {
            sound.extend(&piece[..count]);
        }
        assert_eq!(playing.left(), 0);
        let wanted = (200_000 - from as usize) * 100 / percent as usize;
        assert!(sound.len().abs_diff(wanted) <= 1440, "{} {wanted}", sound.len());
        // The deepest wave at the same place of the message, and how smooth the joints are.
        let waves =
            |sound: &[i16]| sound.windows(2).filter(|two| two[0] < 0 && two[1] >= 0).count();
        let whole = voice(200_000);
        let middle = from as usize + 40_000 * percent as usize / 100;
        let (before, after) =
            (waves(&whole[middle..middle + 24_000]), waves(&sound[40_000..64_000]));
        assert!(before.abs_diff(after) <= before / 10, "{before} {after}");
        let step =
            |sound: &[i16]| sound.windows(2).map(|two| two[0].abs_diff(two[1])).max().unwrap();
        // The message itself ends in the middle of a wave.
        let (joints, before) = (step(&sound[..sound.len() - 1500]), step(&whole));
        assert!(joints <= before * 5 / 4, "{joints} {before}");
    }
}

#[test]
fn faster_also_works_for_the_shortest() {
    for samples in [1, 700, 2000] {
        let message = Arc::new(Message::read(&record(&voice(samples))).unwrap());
        let mut playing = Playing::new(message, 0, 200).unwrap();
        let mut piece = [0; 48_000];
        let count = playing.read(&mut piece).unwrap();
        assert!((1..=samples + 720).contains(&count));
        assert_eq!(playing.read(&mut piece), Ok(0));
    }
}

#[test]
fn nothing_recorded_gives_no_file() {
    assert!(Recorder::new().unwrap().finish().is_err());
}

#[test]
fn holds_nothing_but_the_sound() {
    // The same sound gives the same file, so no time or random name is in it.
    let sound = tone(440.0, 10_000);
    assert_eq!(record(&sound), record(&sound));
}

#[test]
fn the_longest_message_fits() {
    // Noise takes the most room.
    let mut random = 1u32;
    let sound: Vec<i16> = (0..RATE as u64 * LONGEST)
        .map(|_| {
            random = random.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (random >> 18) as i16 - 8192
        })
        .collect();
    let file = record(&sound);
    assert!(file.len() < LARGEST * 3 / 4, "{}", file.len());
    assert_eq!(Message::read(&file).unwrap().length(), sound.len() as u64);
}

/// A file with any packets.
fn file(packets: &[(&[u8], u32)]) -> Vec<u8> {
    let mut writer = PacketWriter::new(Vec::new());
    for (at, (packet, serial)) in packets.iter().enumerate() {
        let end = if at + 1 == packets.len() {
            PacketWriteEndInfo::EndStream
        } else {
            PacketWriteEndInfo::EndPage
        };
        writer.write_packet(packet.to_vec(), *serial, end, u64::MAX / 2).unwrap();
    }
    writer.into_inner()
}

const HEAD: &[u8] = b"OpusHead\x01\x01\x00\x00\x80\xbb\x00\x00\x00\x00\x00";
const TAGS: &[u8] = b"OpusTags\0\0\0\0\0\0\0\0";
/// 20 ms of silence.
const SILENCE: &[u8] = &[0xf8, 0xff, 0xfe];

#[test]
fn takes_only_what_the_recorder_could_have_made() {
    let read = |packets: &[(&[u8], u32)]| Message::read(&file(packets)).is_ok();
    assert!(read(&[(HEAD, 7), (TAGS, 7), (SILENCE, 7)]));
    assert!(!read(&[(HEAD, 7)]));
    assert!(!read(&[(HEAD, 7), (TAGS, 7)]));
    assert!(!read(&[(HEAD, 7), (SILENCE, 7), (SILENCE, 7)]));
    assert!(!read(&[(TAGS, 7), (HEAD, 7), (SILENCE, 7)]));
    // An empty packet, one that is cut off, and more than one stream.
    assert!(!read(&[(HEAD, 7), (TAGS, 7), (&[], 7)]));
    assert!(!read(&[(HEAD, 7), (TAGS, 7), (&[0xff], 7)]));
    assert!(!read(&[(HEAD, 7), (TAGS, 7), (SILENCE, 7), (SILENCE, 8)]));
    let whole = file(&[(HEAD, 7), (TAGS, 7), (SILENCE, 7)]);
    assert!(Message::read(&[whole.clone(), whole].concat()).is_err());
    // Another version, two channels, louder than recorded, and several streams in one.
    for (at, byte) in [(8, 2), (9, 2), (16, 1), (17, 20), (18, 1)] {
        let mut head = HEAD.to_vec();
        head[at] = byte;
        assert!(!read(&[(&head, 7), (TAGS, 7), (SILENCE, 7)]), "{at}");
    }
    // Nothing is left to hear after what it says to skip.
    let mut head = HEAD.to_vec();
    head[10..12].fill(0xff);
    assert!(!read(&[(&head, 7), (TAGS, 7), (SILENCE, 7)]));
}

#[test]
fn refuses_what_is_too_long_or_too_large() {
    // 120 ms of silence in a few bytes.
    let long: &[u8] =
        &[0xfb, 6, 0xff, 0xfe, 0xff, 0xfe, 0xff, 0xfe, 0xff, 0xfe, 0xff, 0xfe, 0xff, 0xfe];
    let with = |count: usize| {
        let mut packets = vec![(HEAD, 7), (TAGS, 7)];
        packets.extend(std::iter::repeat_n((long, 7), count));
        Message::read(&file(&packets))
    };
    assert_eq!(with(5000).ok().unwrap().length(), LONGEST * u64::from(RATE));
    assert!(with(5100).is_err());
    assert!(Message::read(&vec![0; LARGEST + 1]).is_err());
}

/// Files with changed, missing and repeated bytes. Whatever comes of them, it ends, and is
/// no longer than a message can be.
#[test]
fn survives_damaged_files() {
    let mut random = 1u64;
    let mut below = |limit: usize| {
        // Knuth's generator, so that every run is the same.
        random =
            random.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        (random >> 33) as usize % limit
    };
    let whole = record(&tone(440.0, 60_000));
    let head = Message::read(&whole).unwrap();
    assert_eq!(head.length(), 60_000);
    let count = std::env::var("DAMAGED_FILES").map_or(2000, |count| count.parse().unwrap());
    let mut played = 0;
    for turn in 0..count {
        let bytes = if turn % 2 == 0 {
            // The checksums of the pages catch nearly all of these.
            let mut bytes = whole.clone();
            for _ in 0..=below(4) {
                let place = below(bytes.len());
                match below(4) {
                    0 => bytes[place] = below(256) as u8,
                    1 => bytes[place] = 0xff,
                    2 => bytes.truncate(place.max(1)),
                    _ => {
                        let end = (place + 1 + below(500)).min(bytes.len());
                        let piece = bytes[place..end].to_vec();
                        bytes.splice(place..place, piece);
                    }
                }
            }
            bytes
        } else {
            // These have good pages around bad packets, as someone who means harm would.
            let bad: Vec<Vec<u8>> = (0..1 + below(8))
                .map(|_| (0..1 + below(300)).map(|_| below(256) as u8).collect())
                .collect();
            let mut packets = vec![(HEAD, 7), (TAGS, 7)];
            packets.extend(bad.iter().map(|packet| (packet.as_slice(), 7)));
            file(&packets)
        };
        let Ok(message) = Message::read(&bytes) else { continue };
        assert!(message.length() <= (LONGEST + 2) * u64::from(RATE));
        let from = below(message.length() as usize) as u64 / 2;
        let mut player = Player::new(Arc::new(message), from).unwrap();
        let mut piece = [0; 960];
        while let Ok(1..) = player.read(&mut piece) {}
        played += 1;
    }
    assert!(played > 0);
}
