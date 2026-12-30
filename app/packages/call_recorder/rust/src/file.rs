//! Writes a FLAC file that can be played at any moment, also when nothing closed it.

use std::{
    fs::{File, OpenOptions},
    io::{self, Error, Seek, SeekFrom, Write},
    path::Path,
};

use flacenc::{
    bitsink::ByteSink,
    component::{BitRepr, Stream, StreamInfo},
    config::Encoder,
    encode_fixed_size_frame,
    error::{Verified, Verify},
    source::{Fill, FrameBuf},
};

use crate::RATE;

/// Samples in one FLAC frame, 85 ms. A crash loses at most the frame that is being filled.
pub const FRAME: usize = 4096;
const BITS: usize = 16;

pub struct Recording {
    file: File,
    /// The bytes up to the end of the last whole frame.
    length: u64,
    frames: usize,
    info: StreamInfo,
    encoder: Verified<Encoder>,
    waiting: Vec<i32>,
}

fn broken(problem: impl std::fmt::Debug) -> Error {
    Error::other(format!("{problem:?}"))
}

impl Recording {
    /// Never replaces a file. Only this person may read it, where the system knows that.
    pub fn create(path: &Path) -> io::Result<Self> {
        let mut options = OpenOptions::new();
        options.write(true).create_new(true);
        #[cfg(unix)]
        std::os::unix::fs::OpenOptionsExt::mode(&mut options, 0o600);
        let mut encoder = Encoder::default();
        encoder.block_size = FRAME;
        encoder.multithread = false;
        let encoder = encoder.into_verified().map_err(|(_, problem)| broken(problem))?;
        let mut info = StreamInfo::new(RATE as usize, 1, BITS).map_err(broken)?;
        info.set_block_sizes(FRAME, FRAME).map_err(broken)?;
        // 0 stands for not known. It is what a crash leaves.
        info.set_frame_sizes(0, 0).map_err(broken)?;
        let file = options.open(path)?;
        let mut this =
            Self { file, length: 0, frames: 0, info, encoder, waiting: Vec::with_capacity(FRAME) };
        this.length = this.write_start()?;
        Ok(this)
    }

    fn write_start(&mut self) -> io::Result<u64> {
        let mut sink = ByteSink::new();
        Stream::with_stream_info(self.info.clone()).write(&mut sink).map_err(broken)?;
        self.file.seek(SeekFrom::Start(0))?;
        self.file.write_all(sink.as_slice())?;
        Ok(sink.as_slice().len() as u64)
    }

    /// Samples that are in the file.
    pub fn samples(&self) -> u64 {
        (self.frames * FRAME) as u64
    }

    pub fn write(&mut self, samples: &[i32]) -> io::Result<()> {
        self.waiting.extend_from_slice(samples);
        while self.waiting.len() >= FRAME {
            let rest = self.waiting.split_off(FRAME);
            let frame = std::mem::replace(&mut self.waiting, rest);
            self.write_frame(&frame)?;
        }
        Ok(())
    }

    fn write_frame(&mut self, samples: &[i32]) -> io::Result<()> {
        let mut buffer = FrameBuf::with_size(1, FRAME).map_err(broken)?;
        buffer.fill_interleaved(samples).map_err(broken)?;
        let frame = encode_fixed_size_frame(&self.encoder, &buffer, self.frames, &self.info)
            .map_err(broken)?;
        let mut sink = ByteSink::new();
        frame.write(&mut sink).map_err(broken)?;
        self.file.write_all(sink.as_slice())?;
        self.length += sink.as_slice().len() as u64;
        self.frames += 1;
        Ok(())
    }

    /// Makes sure that a power cut takes nothing of what was written.
    pub fn save(&self) -> io::Result<()> {
        self.file.sync_data()
    }

    /// Fills the last frame with silence, unless `is_broken`. Then it takes away what was
    /// written of a frame, so this works on a full disk too.
    pub fn close(mut self, is_broken: bool) -> io::Result<()> {
        if !is_broken && !self.waiting.is_empty() {
            self.waiting.resize(FRAME, 0);
            let last = std::mem::take(&mut self.waiting);
            if self.write_frame(&last).is_err() {
                return self.close(true);
            }
        }
        self.file.set_len(self.length)?;
        // Players show how long it is.
        self.info.set_total_samples(self.frames * FRAME);
        self.write_start()?;
        self.save()
    }
}

#[cfg(test)]
pub mod tests {
    use std::{env, fs, path::PathBuf, process};

    use flacenc::component::{Decode, parser};

    use super::*;

    /// A path in a folder that is there for this test only.
    pub struct Place(pub PathBuf);

    impl Place {
        pub fn new(name: &str) -> Self {
            let folder = env::temp_dir().join(format!("null9-{name}-{}", process::id()));
            fs::create_dir_all(&folder).unwrap();
            Self(folder.join("test.flac"))
        }

        /// Everything in the file, and how long it says that it is.
        pub fn read(&self) -> (Vec<i32>, usize) {
            let bytes = fs::read(&self.0).unwrap();
            let (rest, stream) = parser::stream::<()>(&bytes).unwrap();
            assert!(rest.is_empty());
            let frames = (0..stream.frame_count()).flat_map(|i| stream.frame(i).unwrap().decode());
            (frames.collect(), stream.stream_info().total_samples())
        }
    }

    impl Drop for Place {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(self.0.parent().unwrap());
        }
    }

    fn noise(length: usize) -> Vec<i32> {
        (0..length as i32).map(|i| (i * 7919) % 20011 - 10005).collect()
    }

    #[test]
    fn a_closed_file_holds_everything() {
        let place = Place::new("closed");
        let sound = noise(FRAME * 5 + 100);
        let mut file = Recording::create(&place.0).unwrap();
        for piece in sound.chunks(777) {
            file.write(piece).unwrap();
        }
        file.close(false).unwrap();
        let (read, length) = place.read();
        assert_eq!(length, FRAME * 6);
        assert_eq!(read[..sound.len()], sound);
        assert!(read[sound.len()..].iter().all(|s| *s == 0));
    }

    #[test]
    fn a_crash_leaves_every_frame_that_was_full() {
        let place = Place::new("crash");
        let sound = noise(FRAME * 3 + 100);
        let mut file = Recording::create(&place.0).unwrap();
        file.write(&sound).unwrap();
        drop(file);
        let (read, length) = place.read();
        assert_eq!(length, 0);
        assert_eq!(read, sound[..FRAME * 3]);
    }

    #[test]
    fn half_a_frame_is_taken_away() {
        let place = Place::new("half");
        let sound = noise(FRAME * 2);
        let mut file = Recording::create(&place.0).unwrap();
        file.write(&sound).unwrap();
        // As a full disk leaves it.
        file.file.write_all(&[1; 50]).unwrap();
        file.close(true).unwrap();
        assert_eq!(place.read(), (sound, FRAME * 2));
    }

    #[test]
    fn never_replaces_a_file_and_keeps_others_out() {
        let place = Place::new("replace");
        let file = Recording::create(&place.0).unwrap();
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            assert_eq!(file.file.metadata().unwrap().permissions().mode() & 0o777, 0o600);
        }
        drop(file);
        let again = Recording::create(&place.0).err().unwrap();
        assert_eq!(again.kind(), io::ErrorKind::AlreadyExists);
    }

    /// Linux has a device on which every write fails as on a full disk.
    #[cfg(target_os = "linux")]
    #[test]
    fn a_full_disk_is_told_apart() {
        let place = Place::new("full");
        let mut file = Recording::create(&place.0).unwrap();
        file.file = OpenOptions::new().write(true).open("/dev/full").unwrap();
        let problem = file.write(&noise(FRAME)).unwrap_err();
        assert_eq!(problem.kind(), io::ErrorKind::StorageFull);
    }
}
