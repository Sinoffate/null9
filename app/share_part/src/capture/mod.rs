//! Captures what the person chose in the desktop's own window.

use livekit::webrtc::prelude::I420Buffer;

use crate::protocol::{Settings, Why};

#[cfg(target_os = "linux")]
mod linux;

/// Gets each captured picture, and says how many to capture in a second from now on.
pub type Show = Box<dyn FnMut(I420Buffer) -> u32 + Send>;

/// Where the pictures come from. The tests use a made-up source.
pub trait Source: Send + 'static {
    /// Gives each picture to `show` until the capture ends, and returns why it ended.
    fn run(self, settings: &Settings, show: Show) -> Why;
}

/// Linux under Wayland: the desktop asks the person what to share.
pub struct Desktop;

/// On Windows, the app itself shares screens and windows. Nobody would be asked here.
#[cfg(target_os = "windows")]
impl Source for Desktop {
    fn run(self, _: &Settings, _: Show) -> Why {
        Why::CannotCapture
    }
}
