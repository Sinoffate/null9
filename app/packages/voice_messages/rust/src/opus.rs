//! The few parts of Opus that voice messages need. Everything unsafe about it is in here.

use std::ffi::c_int;
use std::ptr::NonNull;

use opusic_sys as sys;

/// Samples a second. Every sound here has one channel.
pub const RATE: u32 = 48_000;

/// 20 ms, which is how much goes into one packet of ours.
pub const FRAME: usize = 960;

/// The most samples that any packet can hold, which is 120 ms.
pub const LONGEST_PACKET: usize = 5760;

/// Plenty for 20 ms, and what Opus recommends.
const LARGEST_PACKET: usize = 4000;

/// Every detail of a voice, at a third of a megabyte for each minute.
const BITRATE: c_int = 48_000;

#[derive(Debug, PartialEq)]
pub struct Failed;

pub struct Encoder(NonNull<sys::OpusEncoder>);

// SAFETY: it has no ties to the thread that made it.
unsafe impl Send for Encoder {}

impl Encoder {
    pub fn new() -> Result<Self, Failed> {
        let mut status = 0;
        // SAFETY: `status` lives through the call.
        let made = unsafe {
            sys::opus_encoder_create(RATE as i32, 1, sys::OPUS_APPLICATION_AUDIO, &mut status)
        };
        let encoder = Self(NonNull::new(made).ok_or(Failed)?);
        // SAFETY: this request takes one int.
        let set = unsafe {
            sys::opus_encoder_ctl(encoder.0.as_ptr(), sys::OPUS_SET_BITRATE_REQUEST, BITRATE)
        };
        if set == sys::OPUS_OK { Ok(encoder) } else { Err(Failed) }
    }

    /// How many samples come out before the first one that went in.
    pub fn delay(&self) -> Result<u16, Failed> {
        let mut delay: i32 = 0;
        // SAFETY: this request takes a pointer to one 32-bit int.
        let got = unsafe {
            let delay: *mut i32 = &mut delay;
            sys::opus_encoder_ctl(self.0.as_ptr(), sys::OPUS_GET_LOOKAHEAD_REQUEST, delay)
        };
        if got == sys::OPUS_OK { delay.try_into().map_err(|_| Failed) } else { Err(Failed) }
    }

    pub fn encode(&mut self, sound: &[i16; FRAME]) -> Result<Vec<u8>, Failed> {
        let mut packet = vec![0; LARGEST_PACKET];
        // SAFETY: both buffers have the lengths that are given with them.
        let length = unsafe {
            sys::opus_encode(
                self.0.as_ptr(),
                sound.as_ptr(),
                FRAME as c_int,
                packet.as_mut_ptr(),
                LARGEST_PACKET as i32,
            )
        };
        packet.truncate(usize::try_from(length).map_err(|_| Failed)?);
        if packet.is_empty() { Err(Failed) } else { Ok(packet) }
    }
}

impl Drop for Encoder {
    fn drop(&mut self) {
        // SAFETY: it came from `opus_encoder_create`, and nothing uses it after this.
        unsafe { sys::opus_encoder_destroy(self.0.as_ptr()) }
    }
}

pub struct Decoder(NonNull<sys::OpusDecoder>);

// SAFETY: it has no ties to the thread that made it.
unsafe impl Send for Decoder {}

impl Decoder {
    pub fn new() -> Result<Self, Failed> {
        let mut status = 0;
        // SAFETY: `status` lives through the call.
        let made = unsafe { sys::opus_decoder_create(RATE as i32, 1, &mut status) };
        NonNull::new(made).map(Self).ok_or(Failed)
    }

    /// Puts the sound of `packet` into `sound`, and answers how many samples that are.
    pub fn decode(
        &mut self,
        packet: &[u8],
        sound: &mut [i16; LONGEST_PACKET],
    ) -> Result<usize, Failed> {
        // Without any bytes, Opus would make up sound for a lost packet.
        samples_in(packet)?;
        let length = i32::try_from(packet.len()).map_err(|_| Failed)?;
        // SAFETY: both buffers have the lengths that are given with them.
        let samples = unsafe {
            sys::opus_decode(
                self.0.as_ptr(),
                packet.as_ptr(),
                length,
                sound.as_mut_ptr(),
                LONGEST_PACKET as c_int,
                0,
            )
        };
        usize::try_from(samples).map_err(|_| Failed)
    }
}

impl Drop for Decoder {
    fn drop(&mut self) {
        // SAFETY: it came from `opus_decoder_create`, and nothing uses it after this.
        unsafe { sys::opus_decoder_destroy(self.0.as_ptr()) }
    }
}

/// How many samples a packet says that it holds.
pub fn samples_in(packet: &[u8]) -> Result<usize, Failed> {
    let length = i32::try_from(packet.len()).map_err(|_| Failed)?;
    if length == 0 {
        return Err(Failed);
    }
    // SAFETY: the length is right, and not 0.
    let samples = unsafe { sys::opus_packet_get_nb_samples(packet.as_ptr(), length, RATE as i32) };
    match usize::try_from(samples) {
        Ok(samples) if (1..=LONGEST_PACKET).contains(&samples) => Ok(samples),
        _ => Err(Failed),
    }
}
