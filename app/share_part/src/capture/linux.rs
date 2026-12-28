use std::sync::{Arc, Mutex, PoisonError};
use std::thread;
use std::time::{Duration, Instant};

use livekit::webrtc::desktop_capturer::{
    CaptureError, DesktopCaptureSourceType, DesktopCapturer, DesktopCapturerOptions, DesktopFrame,
};
use livekit::webrtc::native::yuv_helper;
use livekit::webrtc::prelude::I420Buffer;

use super::{Picture, Show};
use crate::previews::Previews;
use crate::protocol::{Settings, Why};

/// How long the capture may give no picture before we take it as ended. The media library
/// repeats the last picture of a window that does not change.
const PATIENCE: Duration = Duration::from_secs(3);

/// How the capture is going.
enum State {
    /// The person is still choosing.
    Waiting,
    Running {
        since: Instant,
        frame_rate: u32,
    },
    Failed,
}

impl super::Source for super::Desktop {
    fn run(self, settings: &Settings, mut show: Show, _: &Previews) -> Why {
        // This kind lets the desktop offer both screens and windows.
        let mut options = DesktopCapturerOptions::new(DesktopCaptureSourceType::Generic);
        options.set_include_cursor(settings.cursor);
        let Some(mut capturer) = DesktopCapturer::new(options) else {
            return Why::CannotCapture;
        };
        let state = Arc::new(Mutex::new(State::Waiting));
        let result = state.clone();
        capturer.start_capture(None, move |captured| {
            let now = match captured {
                Ok(frame) => {
                    let frame_rate = show(Picture::Plain(convert(&frame))).frame_rate;
                    State::Running { since: Instant::now(), frame_rate }
                }
                // The desktop has nothing new, or is still asking.
                Err(CaptureError::Temporary) => return,
                Err(CaptureError::Permanent) => State::Failed,
            };
            *result.lock().unwrap_or_else(PoisonError::into_inner) = now;
        });
        let mut wanted = settings.limits.frame_rate;
        let mut next = Instant::now();
        let mut has_started = false;
        loop {
            capturer.capture_frame();
            match *state.lock().unwrap_or_else(PoisonError::into_inner) {
                State::Waiting => {}
                State::Running { since, .. } if since.elapsed() > PATIENCE => {
                    return Why::CaptureEnded;
                }
                State::Running { frame_rate, .. } => {
                    has_started = true;
                    wanted = frame_rate;
                }
                State::Failed if has_started => return Why::CaptureEnded,
                State::Failed => return Why::NothingChosen,
            }
            // After a slow picture, carry on from now instead of catching up.
            next = (next + Duration::from_secs(1) / wanted).max(Instant::now());
            thread::sleep(next.saturating_duration_since(Instant::now()));
        }
    }
}

fn convert(frame: &DesktopFrame) -> I420Buffer {
    let (width, height) = (frame.width(), frame.height());
    let mut picture = I420Buffer::new(width as u32, height as u32);
    let (stride_y, stride_u, stride_v) = picture.strides();
    let (y, u, v) = picture.data_mut();
    yuv_helper::argb_to_i420(
        frame.data(),
        frame.stride(),
        y,
        stride_y,
        u,
        stride_u,
        v,
        stride_v,
        width,
        height,
    );
    picture
}
