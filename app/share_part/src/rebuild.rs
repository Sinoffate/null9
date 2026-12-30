//! Rebuilds the frames of a graphics card, whatever their format is.

use crate::obs::h264::{self, Frame, Unsupported};
use crate::protocol::Format;
use crate::{av1, h265};

/// Only for the frames of one encoder.
pub enum Rebuilder {
    H264(h264::Rebuilder),
    H265(h265::Rebuilder),
    Av1(av1::Rebuilder),
}

impl Rebuilder {
    pub fn new(format: Format) -> Self {
        match format {
            Format::H264 => Self::H264(h264::Rebuilder::default()),
            Format::H265 => Self::H265(h265::Rebuilder::default()),
            Format::Av1 => Self::Av1(av1::Rebuilder::default()),
        }
    }

    /// What goes on of a frame. An error means that nothing better will come.
    pub fn rebuild(&mut self, frame: &[u8]) -> Result<Option<Frame>, Unsupported> {
        match self {
            Self::H264(rebuilder) => rebuilder.rebuild(frame),
            Self::H265(rebuilder) => rebuilder.rebuild(frame).ok_or(Unsupported).map(Some),
            Self::Av1(rebuilder) => rebuilder.rebuild(frame),
        }
    }
}
