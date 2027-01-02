//! Captures what the person chose in the desktop's own window, and encodes it on the graphics
//! card if there is an encoder that works.

use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::thread;
use std::time::{Duration, Instant};

use livekit::webrtc::desktop_capturer::{
    CaptureError, DesktopCaptureSourceType, DesktopCapturer, DesktopCapturerOptions, DesktopFrame,
    gives_mouse_apart,
};

use self::card::{Card, DriverCard, Shape};
use self::encoding::{Captured, Encoding};
use self::mouse::{Drawn, Mouse};
use super::{Picture, Show, Wanted};
use crate::cover::Mark;
use crate::previews::{Previews, Small};
use crate::protocol::{Encoder, Format, Settings, Why};
use crate::zoom::{Pixels, Zoom};

mod card;
mod encoding;
mod marks;
mod mouse;

/// How long the capture may give no picture before we take it as ended. The media library
/// repeats the last picture of a window that does not change.
const PATIENCE: Duration = Duration::from_secs(3);

pub fn encoders() -> Vec<(Encoder, Format)> {
    super::encoders_that(|encoder, format| {
        let usual = Shape { size: (1920, 1080), frame_rate: 60, format };
        DriverCard::open(encoder, usual, 8000, 5).is_some()
    })
}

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

fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

fn captured_of(frame: &DesktopFrame) -> Captured<'_> {
    let size = (frame.width().unsigned_abs(), frame.height().unsigned_abs());
    Captured { data: frame.data(), stride: frame.stride(), size, whole: size, mouse: None }
}

/// Cuts this part out of a picture, if it is not all of it. `mouse` is the mouse on that part.
fn cut<'a>(
    picture: Captured<'a>,
    part: Pixels,
    mouse: Option<Drawn<'a>>,
    to: &'a mut Vec<u8>,
) -> Captured<'a> {
    if part.size == picture.size {
        return Captured { mouse, ..picture };
    }
    to.clear();
    let length = part.size.0 as usize * 4;
    let lines = picture.data.chunks(picture.stride as usize).skip(part.top as usize);
    for line in lines.take(part.size.1 as usize) {
        to.extend_from_slice(&line[part.left as usize * 4..][..length]);
    }
    Captured { data: to, stride: part.size.0 * 4, size: part.size, mouse, ..picture }
}

/// Takes in the pictures.
struct Taker<C> {
    show: Show,
    previews: Previews,
    encoding: Encoding<C>,
    wanted: Wanted,
    /// The cover as it was drawn last, for this mark and size.
    drawn: Option<(Mark, (u32, u32), Vec<u8>)>,
    /// Nothing if the desktop draws the mouse into the picture, or doesn't tell of it.
    mouse: Option<Arc<Mutex<Mouse>>>,
    /// Whether viewers may see the mouse.
    with_mouse: bool,
    zoom: Zoom,
    /// The enlarged part, without the rest around it.
    part: Vec<u8>,
}

impl<C: Card + Send + 'static> Taker<C> {
    /// Returns how many pictures to capture in a second from now on.
    fn take(&mut self, picture: Captured) -> u32 {
        let asked = self.wanted.clone();
        self.wanted.clear_key_frames();
        let mark = asked.mark();
        let mouse = self.mouse.as_deref().map(lock);
        let picture = match &mouse {
            Some(mouse) => {
                let (now, place) = (Instant::now(), mouse.place_in(picture.size));
                let part = self.zoom.next(asked.zoom, place, now).in_pixels(picture.size);
                let mouse = if self.with_mouse { mouse.from((part.left, part.top)) } else { None };
                cut(picture, part, mouse, &mut self.part)
            }
            None => picture,
        };
        let shown = match &asked.cover {
            Some(cover) => {
                // It is never enlarged, and the mouse is not on it.
                let size = picture.whole;
                let drawn = self.drawn.take();
                let is_right = |drawn: &(_, _, _)| (drawn.0, drawn.1) == (mark, size);
                let draw = || (mark, size, cover.draw_as_captured(size));
                let (_, _, data) = self.drawn.insert(drawn.filter(is_right).unwrap_or_else(draw));
                Captured { data, stride: size.0 * 4, size, whole: size, mouse: None }
            }
            None => {
                self.drawn = None;
                picture
            }
        };
        let (show, wanted) = (&mut self.show, &mut self.wanted);
        let mut give = |picture| {
            *wanted = wanted.then(show(Some(picture)));
        };
        if self.encoding.encode(shown, mark, &asked, &mut give) {
            if let Some(most) = self.previews.is_due(Instant::now()) {
                self.previews.give(Small::of(&mut shown.to_whole_i420(), most));
            }
        } else {
            // The caller makes the small ones of these, and covers them.
            give(Picture::Plain(picture.to_whole_i420()));
        }
        self.wanted.frame_rate
    }
}

impl super::Source for super::Desktop {
    fn run(self, settings: &Settings, show: Show, previews: &Previews) -> Why {
        // This kind lets the desktop offer both screens and windows.
        let mut options = DesktopCapturerOptions::new(DesktopCaptureSourceType::Generic);
        // Asking for a way that the desktop doesn't offer would give no mouse at all.
        let mouse = (settings.may_zoom && gives_mouse_apart()).then(Arc::<Mutex<Mouse>>::default);
        options.set_include_cursor(settings.cursor && mouse.is_none());
        let Some(mut capturer) = DesktopCapturer::new(options) else {
            return Why::CannotCapture;
        };
        let state = Arc::new(Mutex::new(State::Waiting));
        let result = state.clone();
        let mut taker = Taker {
            show,
            previews: previews.clone(),
            encoding: Encoding::<DriverCard>::new(settings.encoder, settings.preset),
            wanted: Wanted::first(settings),
            drawn: None,
            mouse: mouse.clone(),
            with_mouse: settings.cursor,
            zoom: Zoom::default(),
            part: vec![],
        };
        capturer.start_capture(None, move |captured| {
            let now = match captured {
                Ok(frame) => {
                    let frame_rate = taker.take(captured_of(&frame));
                    State::Running { since: Instant::now(), frame_rate }
                }
                // The desktop has nothing new, or is still asking.
                Err(CaptureError::Temporary) => return,
                Err(CaptureError::Permanent) => State::Failed,
            };
            *lock(&result) = now;
        });
        let mut wanted = settings.limits.frame_rate;
        let mut next = Instant::now();
        let mut has_started = false;
        loop {
            if let Some(mouse) = &mouse {
                let (place, looks) = capturer.mouse();
                lock(mouse).is_now(place, looks);
            }
            // It calls the function above before it returns.
            capturer.capture_frame();
            match *lock(&state) {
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

#[cfg(test)]
mod tests {
    use super::encoding::tests::{MadeUp, WANTED, lag, sent, whole, with};
    use super::mouse::tests::looks;
    use super::*;
    use crate::cover::Cover;
    use crate::protocol::PreviewSize;
    use livekit::webrtc::prelude::{I420Buffer, VideoBuffer};

    #[test]
    fn makes_the_small_pictures_only_while_the_card_encodes() {
        // Red. The desktop gives blue first.
        let data = [0, 0, 255, 255].repeat(320 * 180);
        let picture = whole(&data, (320, 180));
        let most = Some(PreviewSize { width: 160, height: 1080 });
        for (works, size, count) in
            [(&[Encoder::Nvenc][..], most, 1), (&[Encoder::Nvenc], None, 0), (&[], most, 0)]
        {
            with(works);
            let (previews, pictures) = Previews::new();
            previews.turn(size);
            let mut taker = Taker::<MadeUp> {
                show: Box::new(|_| WANTED),
                previews,
                encoding: Encoding::new(Encoder::Automatic, 5),
                wanted: WANTED,
                drawn: None,
                mouse: None,
                with_mouse: true,
                zoom: Zoom::default(),
                part: vec![],
            };
            taker.take(picture);
            let small: Vec<_> = pictures.try_iter().collect();
            assert_eq!(small.len(), count);
            for small in small {
                assert_eq!((small.width, small.height), (160, 90));
                assert!(small.pixels[0] > 250 && small.pixels[1] < 5 && small.pixels[2] < 5);
            }
        }
    }

    #[test]
    fn encodes_the_cover_and_knows_which_frames_show_it() {
        with(&[Encoder::Nvenc]);
        lag();
        // The screen is black, and the cover white.
        let data = vec![0; 320 * 180 * 4];
        let picture = whole(&data, (320, 180));
        let (previews, pictures) = Previews::new();
        previews.turn(Some(PreviewSize { width: 320, height: 180 }));
        let screen = |turn| Wanted { turn, ..WANTED };
        let cover = Some(Arc::new(Cover::new([255; 3], None)));
        let covered = Wanted { turn: 1, cover, ..WANTED };
        let (tell, marks) = std::sync::mpsc::channel();
        let mut taker = Taker::<MadeUp> {
            show: Box::new(move |picture| {
                let Some(Picture::Encoded { mark, .. }) = picture else { panic!() };
                tell.send((mark.turn, mark.is_cover)).unwrap();
                WANTED
            }),
            previews,
            encoding: Encoding::new(Encoder::Automatic, 5),
            wanted: WANTED,
            drawn: None,
            mouse: None,
            with_mouse: true,
            zoom: Zoom::default(),
            part: vec![],
        };
        for wanted in [screen(0), covered.clone(), covered, screen(2), screen(2)] {
            taker.wanted = wanted;
            taker.take(picture);
            // So that the times differ, and a small picture is due.
            thread::sleep(Duration::from_millis(40));
        }
        assert_eq!(sent(), [16, 235, 235, 16, 16]);
        assert_eq!(
            marks.try_iter().collect::<Vec<_>>(),
            [(0, false), (1, true), (1, true), (2, false)]
        );
        // There is room for one until somebody takes it.
        assert!(pictures.try_iter().all(|small| small.pixels[0] < 5));
        taker.previews.turn(Some(PreviewSize { width: 320, height: 180 }));
        thread::sleep(Duration::from_millis(40));
        taker.wanted = Wanted { cover: Some(Arc::new(Cover::new([255; 3], None))), ..WANTED };
        taker.take(picture);
        assert!(pictures.try_iter().next().unwrap().pixels[0] > 250);
    }

    /// A screen where each pixel says where it is: blue across, and green down.
    fn places((width, height): (u32, u32)) -> Vec<u8> {
        let pixel = |x: u32, y: u32| [(x * 200 / width) as u8, (y * 200 / height) as u8, 0, 255];
        (0..height).flat_map(|y| (0..width).flat_map(move |x| pixel(x, y))).collect()
    }

    /// A taker that knows the mouse, and gives plain pictures away.
    fn zoomer(
        place: (i32, i32),
        with_mouse: bool,
    ) -> (Taker<MadeUp>, std::sync::mpsc::Receiver<Picture>) {
        with(&[]);
        let mut mouse = Mouse::default();
        mouse.is_now(Some(place), Some(looks((8, 8), (4, 4), [0, 0, 255, 255])));
        let (tell, pictures) = std::sync::mpsc::channel();
        let taker = Taker {
            show: Box::new(move |picture| {
                tell.send(picture.unwrap()).unwrap();
                WANTED
            }),
            previews: Previews::new().0,
            encoding: Encoding::new(Encoder::Processor, 5),
            wanted: WANTED,
            drawn: None,
            mouse: Some(Arc::new(Mutex::new(mouse))),
            with_mouse,
            zoom: Zoom::default(),
            part: vec![],
        };
        (taker, pictures)
    }

    /// Blue, green and red of a pixel that goes out.
    fn color_at(picture: &I420Buffer, (x, y): (u32, u32)) -> [i32; 3] {
        let (planes, strides) = (picture.data(), picture.strides());
        let y_ = f64::from(planes.0[(y * strides.0 + x) as usize]) - 16.0;
        let u = f64::from(planes.1[(y / 2 * strides.1 + x / 2) as usize]) - 128.0;
        let v = f64::from(planes.2[(y / 2 * strides.2 + x / 2) as usize]) - 128.0;
        let green = 1.164 * y_ - 0.392 * u - 0.813 * v;
        [1.164 * y_ + 2.017 * u, green, 1.164 * y_ + 1.596 * v].map(|value| value.round() as i32)
    }

    #[test]
    fn enlarges_the_part_around_the_mouse() {
        for (size, with_mouse) in [((640, 360), true), ((641, 361), false)] {
            let data = places(size);
            let (mut taker, pictures) = zoomer((480, 90), with_mouse);
            let mut last = None;
            for is_wanted in [false, true] {
                for _ in 0..30 {
                    taker.wanted.zoom = is_wanted;
                    taker.take(whole(&data, size));
                    thread::sleep(Duration::from_millis(10));
                }
                last = pictures.try_iter().last();
                let Some(Picture::Plain(picture)) = &last else { panic!() };
                // Its size never changes, or the encoder would have to begin anew.
                assert_eq!((picture.width(), picture.height()), size);
                let near = |at, expected: [i32; 3]| {
                    let color = color_at(picture, at);
                    let is_near = color.iter().zip(expected).all(|(a, b)| a.abs_diff(b) <= 6);
                    assert!(is_near, "{color:?} at {at:?}, not {expected:?}");
                };
                // Around three quarters across and one quarter down.
                let (left, top, scale) = if is_wanted { (75, 25, 2) } else { (0, 0, 1) };
                near((4, 4), [left, top, 0]);
                near((636, 356), [left + 200 / scale - 1, top + 200 / scale - 1, 0]);
                near((320, 180), [left + 100 / scale, top + 100 / scale, 0]);
                // What was under the mouse stays there, and the mouse is enlarged too.
                let mouse = if with_mouse { [0, 0, 255] } else { [150, 50, 0] };
                near((480, 90), mouse);
                near((484, 90), if is_wanted { mouse } else { [150, 50, 0] });
            }
            drop(last);
        }
    }

    #[test]
    fn shows_dots_that_a_smaller_picture_leaves_out() {
        // Columns of white and black. In half the size they are gray, and enlarged they are not.
        let size = (640, 360);
        let data: Vec<u8> = [255, 0, 0, 255].map(|value| [value; 4]).concat().repeat(160 * 360);
        let (mut taker, _pictures) = zoomer((320, 180), false);
        with(&[Encoder::Nvenc]);
        taker.encoding = Encoding::new(Encoder::Automatic, 5);
        for is_wanted in [false, true] {
            for _ in 0..30 {
                taker.wanted = Wanted { zoom: is_wanted, height: Some(180), ..WANTED };
                taker.take(whole(&data, size));
                thread::sleep(Duration::from_millis(10));
            }
            let first = *sent().last().unwrap();
            assert_eq!((100..150).contains(&first), !is_wanted, "{first}");
        }
    }

    #[test]
    fn never_enlarges_the_cover_or_lets_the_screen_through() {
        let data = vec![0; 320 * 180 * 4];
        let cover = Arc::new(Cover::new([255; 3], None));
        let (mut taker, _pictures) = zoomer((300, 10), true);
        with(&[Encoder::Nvenc]);
        taker.encoding = Encoding::new(Encoder::Automatic, 5);
        for turn in 0..40 {
            let covered = (10..30).contains(&turn).then(|| cover.clone());
            let zoom = (5..35).contains(&turn);
            taker.wanted = Wanted { zoom, cover: covered, turn, ..WANTED };
            taker.take(whole(&data, (320, 180)));
            thread::sleep(Duration::from_millis(10));
            let white = (10..30).contains(&turn);
            assert_eq!(*sent().last().unwrap(), if white { 235 } else { 16 }, "{turn}");
            assert!(taker.drawn.as_ref().is_none_or(|drawn| drawn.1 == (320, 180)));
        }
    }
}
