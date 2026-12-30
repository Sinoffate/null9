//! Checks and plays Ogg Opus files. They come from other people, so nothing in them is
//! believed.

use std::io::Cursor;
use std::ops::Range;
use std::sync::Arc;

use ogg::PacketReader;

use crate::opus::{Decoder, Failed, LONGEST_PACKET, RATE, samples_in};

/// How long a message can be, in seconds.
pub const LONGEST: u64 = 600;

/// The last sound can come in after the app stopped recording.
const SPARE: u64 = 2;

/// Ten minutes of ours have 3.6 MB.
pub const LARGEST: usize = 6_000_000;

/// How much before a place the decoder has to begin, so that it sounds right from there on.
/// RFC 7845 asks for 80 ms.
const RUN_UP: u64 = 80 * RATE as u64 / 1000;

/// A file whose shape was checked. Only decoding shows whether there is sound in it.
pub struct Message {
    sound: Vec<u8>,
    packets: Vec<Packet>,
    /// How many samples to leave out at the start.
    skip: u64,
    /// How many can be heard after those.
    length: u64,
}

struct Packet {
    place: Range<usize>,
    /// The number of its first sample.
    start: u64,
}

impl Message {
    pub fn read(file: &[u8]) -> Result<Self, Failed> {
        if file.len() > LARGEST {
            return Err(Failed);
        }
        let mut packets = PacketReader::new(Cursor::new(file));
        let mut next = || packets.read_packet().map_err(|_| Failed);

        let first = next()?.ok_or(Failed)?;
        let serial = first.stream_serial();
        let skip = u64::from(read_head(&first.data)?);
        let second = next()?.ok_or(Failed)?;
        if second.stream_serial() != serial || !second.data.starts_with(b"OpusTags") {
            return Err(Failed);
        }

        let mut message = Self { sound: Vec::new(), packets: Vec::new(), skip, length: 0 };
        let mut end = 0;
        while let Some(packet) = next()? {
            if packet.stream_serial() != serial || packet.first_in_stream() {
                return Err(Failed);
            }
            let place = message.sound.len()..message.sound.len() + packet.data.len();
            message.packets.push(Packet { place, start: end });
            end += samples_in(&packet.data)? as u64;
            message.sound.extend(&packet.data);
            if end > skip + (LONGEST + SPARE) * u64::from(RATE) {
                return Err(Failed);
            }
            if packet.last_in_stream() {
                // Some of the last packet can be there only to fill it.
                end = end.min(packet.absgp_page());
                if next()?.is_some() {
                    return Err(Failed);
                }
                break;
            }
        }
        message.length = end.saturating_sub(skip);
        if message.length == 0 { Err(Failed) } else { Ok(message) }
    }

    /// In samples.
    pub fn length(&self) -> u64 {
        self.length
    }
}

/// Answers how many samples to skip. Refuses what our own recorder never writes.
fn read_head(head: &[u8]) -> Result<u16, Failed> {
    match head {
        [
            b'O',
            b'p',
            b'u',
            b's',
            b'H',
            b'e',
            b'a',
            b'd',
            1, // The version.
            1, // One channel.
            low,
            high,
            _,
            _,
            _,
            _, // What it was recorded with, which changes nothing.
            0,
            0, // A file could ask to be played much louder.
            0,
        ] => Ok(u16::from_le_bytes([*low, *high])),
        _ => Err(Failed),
    }
}

/// Plays a message from one place to its end.
pub struct Player {
    message: Arc<Message>,
    decoder: Decoder,
    /// The number of the next packet.
    next: usize,
    /// Samples to leave out before the first one that is wanted.
    skip: u64,
    /// Samples that are still wanted.
    left: u64,
    piece: Box<[i16; LONGEST_PACKET]>,
    ready: Range<usize>,
}

impl Player {
    /// `from` is in samples.
    pub fn new(message: Arc<Message>, from: u64) -> Result<Self, Failed> {
        let from = from.min(message.length);
        let wanted = message.skip + from;
        let begin = wanted.saturating_sub(RUN_UP);
        let next = message.packets.partition_point(|packet| packet.start <= begin) - 1;
        let skip = wanted - message.packets[next].start;
        let left = message.length - from;
        let piece = Box::new([0; LONGEST_PACKET]);
        Ok(Self { decoder: Decoder::new()?, message, next, skip, left, piece, ready: 0..0 })
    }

    /// How many samples are still to come.
    pub fn left(&self) -> u64 {
        self.left
    }

    /// Fills `sound`, or its beginning at the end of the message. Answers how much that is.
    pub fn read(&mut self, sound: &mut [i16]) -> Result<usize, Failed> {
        let mut filled = 0;
        while filled < sound.len() && self.left > 0 {
            if self.ready.is_empty() {
                let packet = self.message.packets.get(self.next).ok_or(Failed)?;
                let bytes = &self.message.sound[packet.place.clone()];
                let samples = self.decoder.decode(bytes, &mut self.piece)?;
                self.next += 1;
                let skipped = self.skip.min(samples as u64);
                self.skip -= skipped;
                self.ready = skipped as usize..samples;
                continue;
            }
            let count = self.ready.len().min(sound.len() - filled).min(self.left as usize);
            let from = self.ready.start;
            sound[filled..filled + count].copy_from_slice(&self.piece[from..from + count]);
            self.ready.start += count;
            filled += count;
            self.left -= count as u64;
        }
        Ok(filled)
    }
}
