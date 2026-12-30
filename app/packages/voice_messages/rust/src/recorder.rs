//! Turns sound into an Ogg Opus file while it is recorded. The file is only in memory, and
//! says nothing about the person, their device or the time.

use std::mem;

use ogg::{PacketWriteEndInfo, PacketWriter};

use crate::opus::{Encoder, FRAME, Failed, RATE};

/// A second of sound goes into each page, so that a damaged page costs little.
const PACKETS_IN_PAGE: u64 = 50;

/// Which stream in the file it is. There is only one.
const SERIAL: u32 = 1;

pub struct Recorder {
    encoder: Encoder,
    file: PacketWriter<'static, Vec<u8>>,
    delay: u16,
    /// What did not fill a packet yet.
    rest: Vec<i16>,
    /// The newest packet, which waits until it is known whether it is the last one.
    held: Option<Vec<u8>>,
    /// The packets before that one.
    written: u64,
    /// How much sound came in.
    samples: u64,
}

impl Recorder {
    pub fn new() -> Result<Self, Failed> {
        let encoder = Encoder::new()?;
        let delay = encoder.delay()?;
        let mut file = PacketWriter::new(Vec::new());
        let mut write = |packet| {
            file.write_packet(packet, SERIAL, PacketWriteEndInfo::EndPage, 0).map_err(|_| Failed)
        };
        write(head(delay))?;
        write(tags())?;
        Ok(Self { encoder, file, delay, rest: Vec::new(), held: None, written: 0, samples: 0 })
    }

    pub fn take(&mut self, sound: &[i16]) -> Result<(), Failed> {
        self.samples += sound.len() as u64;
        self.add(sound)
    }

    fn add(&mut self, sound: &[i16]) -> Result<(), Failed> {
        self.rest.extend(sound);
        let all = mem::take(&mut self.rest);
        let (frames, rest) = all.as_chunks::<FRAME>();
        for frame in frames {
            let packet = self.encoder.encode(frame)?;
            if let Some(held) = self.held.replace(packet) {
                self.written += 1;
                let end = if self.written.is_multiple_of(PACKETS_IN_PAGE) {
                    PacketWriteEndInfo::EndPage
                } else {
                    PacketWriteEndInfo::NormalPacket
                };
                self.write(held, end, self.written * FRAME as u64)?;
            }
        }
        self.rest = rest.to_vec();
        Ok(())
    }

    fn write(&mut self, packet: Vec<u8>, end: PacketWriteEndInfo, at: u64) -> Result<(), Failed> {
        self.file.write_packet(packet, SERIAL, end, at).map_err(|_| Failed)
    }

    /// How large the file is so far. Up to a second of sound is not in it yet.
    pub fn size(&self) -> usize {
        self.file.inner().len()
    }

    /// Everything that was recorded, or nothing if that is nothing.
    pub fn finish(mut self) -> Result<Vec<u8>, Failed> {
        if self.samples == 0 {
            return Err(Failed);
        }
        // Silence pushes the last sound out of the encoder and fills the last packet. The
        // file says where the sound ends.
        let end = self.samples + u64::from(self.delay);
        let fill = end.next_multiple_of(FRAME as u64) - self.samples;
        self.add(&vec![0; fill as usize])?;
        let last = self.held.take().ok_or(Failed)?;
        self.write(last, PacketWriteEndInfo::EndStream, end)?;
        Ok(self.file.into_inner())
    }
}

/// The first packet, as RFC 7845 wants it.
fn head(delay: u16) -> Vec<u8> {
    let mut head = b"OpusHead".to_vec();
    head.push(1); // The version.
    head.push(1); // One channel.
    head.extend(delay.to_le_bytes());
    head.extend(RATE.to_le_bytes());
    head.extend([0, 0]); // No louder and no quieter.
    head.push(0); // One stream.
    head
}

/// The second packet, which has to be there. It could hold a title, and holds none.
fn tags() -> Vec<u8> {
    let name = b"Null9";
    let mut tags = b"OpusTags".to_vec();
    tags.extend((name.len() as u32).to_le_bytes());
    tags.extend(name);
    tags.extend(0u32.to_le_bytes());
    tags
}
