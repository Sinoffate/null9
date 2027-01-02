//! Captures with Windows' own means, and encodes on the graphics card. card.cc does the work.

mod guard;
mod sign;

use std::ffi::c_void;
use std::ptr::{NonNull, null};
use std::slice;
use std::thread;
use std::time::{Duration, Instant};

use livekit::webrtc::prelude::{I420Buffer, VideoBuffer};
use windows_sys::Win32::Foundation::RECT;

use super::{Picture, Ruled, Show, Wanted, number_of};
use crate::apps::{Apps, CoveringApp, Failed, Gate};
use crate::area::{Area, Scope};
use crate::cover::Mark;
use crate::previews::{LONGEST, Previews, Small, fit};
use crate::protocol::{Encoder, Format, PreviewSize, Settings, What, Why};
use crate::rebuild::Rebuilder;
use crate::zoom::{Part, Zoom};
use guard::Guard;
use sign::Shown;

// As in card.h.
const PROCESSOR: i32 = 0;
const NVENC: i32 = 1;
const OTHER_CARD: i32 = 2;
const AUTOMATIC: i32 = 3;
const SMALL: i32 = 4;
const WITHHELD: i32 = 5;
const GOES_ON: i32 = 0;
const SAME_AS_BEFORE: i32 = 2;

#[repr(C)]
struct RawSource {
    window: isize,
    screen: i32,
    with_cursor: bool,
    encoder: i32,
    preset: i32,
    frame_rate: i32,
}

#[repr(C)]
struct RawWanted {
    frame_rate: i32,
    height: i32,
    kbps: i32,
    key_frame: bool,
    small_width: i32,
    small_height: i32,
    small_is_whole: bool,
    format: i32,
    turn: u64,
    cover: *const u8,
    cover_width: i32,
    cover_height: i32,
    light_height: i32,
    light_kbps: i32,
    light_key_frame: bool,
    is_in_part: bool,
    area_left: i32,
    area_top: i32,
    area_width: i32,
    area_height: i32,
    area_of_width: i32,
    area_of_height: i32,
    part_left: f32,
    part_top: f32,
    part_size: f32,
    may_show: Option<MayShow>,
    wait_us: i64,
}

#[repr(C)]
struct RawPicture {
    encoder: i32,
    width: i32,
    height: i32,
    time: i64,
    data: *const u8,
    length: usize,
    planes: [*const u8; 3],
    strides: [i32; 3],
    format: i32,
    encoded_width: i32,
    encoded_height: i32,
    turn: u64,
    is_cover: bool,
    is_light: bool,
}

#[repr(C)]
struct RawCapture {
    _private: [u8; 0],
}

type MayShow = extern "C" fn(*mut c_void, *const i32) -> bool;
type Take = extern "C" fn(*mut c_void, *const RawPicture);

unsafe extern "C" {
    fn null9_capture_open(source: *const RawSource) -> *mut RawCapture;
    fn null9_capture_next(
        capture: *mut RawCapture,
        wanted: *const RawWanted,
        take: Take,
        context: *mut c_void,
    ) -> i32;
    fn null9_capture_renew(capture: *mut RawCapture);
    fn null9_capture_mouse(capture: *const RawCapture, across: *mut f64, down: *mut f64) -> bool;
    fn null9_capture_close(capture: *mut RawCapture);
    fn null9_encoder_works(encoder: i32, format: i32) -> bool;
}

pub fn encoders() -> Vec<(Encoder, Format)> {
    super::encoders_that(|encoder, format| {
        let number = if encoder == Encoder::Nvenc { NVENC } else { OTHER_CARD };
        // SAFETY: it takes any of the numbers above, and of `number_of`.
        unsafe { null9_encoder_works(number, number_of(format)) }
    })
}

/// A capture that runs. It stays on the thread that opened it.
struct Capture(NonNull<RawCapture>);

impl Capture {
    fn open(what: What, settings: &Settings) -> Option<Self> {
        let (window, screen) = match what {
            What::Screen(number) => (0, number),
            // 0 would mean a screen.
            What::Window(0) => return None,
            What::Window(handle) => (handle.try_into().ok()?, 0),
        };
        let source = RawSource {
            window,
            screen,
            with_cursor: settings.cursor,
            encoder: match settings.encoder {
                Encoder::Automatic => AUTOMATIC,
                Encoder::Nvenc => NVENC,
                Encoder::Card => OTHER_CARD,
                Encoder::Processor => PROCESSOR,
            },
            preset: settings.preset.into(),
            frame_rate: settings.limits.frame_rate.try_into().unwrap_or(i32::MAX),
        };
        // SAFETY: it only reads the source, before it returns.
        NonNull::new(unsafe { null9_capture_open(&raw const source) }).map(Self)
    }

    /// Where the mouse is in what is captured, from 0 to 1 across and down.
    fn mouse(&self) -> Option<(f64, f64)> {
        let (mut across, mut down) = (0.0, 0.0);
        // SAFETY: the capture is open, and both are there until it returns.
        let is_there =
            unsafe { null9_capture_mouse(self.0.as_ptr(), &raw mut across, &raw mut down) };
        is_there.then_some((across, down))
    }

    /// Begins anew, so that the next picture is from after this.
    fn renew(&mut self) {
        // SAFETY: the capture is open.
        unsafe { null9_capture_renew(self.0.as_ptr()) }
    }

    /// Gives what there is to the taker, and waits for it until `due`. Until there is a `cover`, the
    /// pictures are marked as the screen, even if the share wants one.
    fn next(
        &mut self,
        wanted: &Wanted,
        small: SmallWanted,
        cover: Option<&Drawn>,
        part: Part,
        due: Instant,
        taker: &mut Taker,
    ) -> Went {
        let wait = due.saturating_duration_since(Instant::now());
        let number = |value: u32| value.try_into().unwrap_or(i32::MAX);
        // Without a width, nothing goes out.
        let nothing = Area { left: 0, top: 0, width: 0, height: 0, of: (0, 0) };
        let area = if let Scope::Part(area) = wanted.scope { area } else { nothing };
        let wanted = RawWanted {
            frame_rate: number(wanted.frame_rate),
            height: wanted.height.map_or(0, number),
            kbps: number(wanted.kbps),
            key_frame: wanted.key_frame,
            small_width: small.most.map_or(0, |most| number(most.width)),
            small_height: small.most.map_or(0, |most| number(most.height)),
            small_is_whole: small.is_whole,
            format: number_of(wanted.format),
            turn: wanted.turn,
            cover: cover.map_or(null(), |cover| cover.data.as_ptr()),
            cover_width: cover.map_or(0, |cover| number(cover.size.0)),
            cover_height: cover.map_or(0, |cover| number(cover.size.1)),
            light_height: wanted.light.map_or(0, |light| number(light.height)),
            light_kbps: wanted.light.map_or(0, |light| number(light.kbps)),
            light_key_frame: wanted.light.is_some_and(|light| light.key_frame),
            is_in_part: wanted.scope != Scope::Whole,
            area_left: number(area.left),
            area_top: number(area.top),
            area_width: number(area.width),
            area_height: number(area.height),
            area_of_width: number(area.of.0),
            area_of_height: number(area.of.1),
            part_left: part.left as f32,
            part_top: part.top as f32,
            part_size: part.size as f32,
            may_show: taker.watch.is_needed().then_some(may_show),
            wait_us: wait.as_micros().try_into().unwrap_or(i64::MAX),
        };
        let context = std::ptr::from_mut(taker).cast();
        // SAFETY: the capture is open, `take` gets the taker only while this runs, and the cover has
        // four bytes for each pixel.
        match unsafe { null9_capture_next(self.0.as_ptr(), &raw const wanted, take, context) } {
            GOES_ON => Went::On,
            SAME_AS_BEFORE => Went::OnWithoutChange,
            _ => Went::Ended,
        }
    }
}

/// A small picture to make.
#[derive(Clone, Copy, Default)]
struct SmallWanted {
    most: Option<PreviewSize>,
    /// Of the whole screen, whatever goes out.
    is_whole: bool,
}

/// How one turn of the capture went.
#[derive(PartialEq)]
enum Went {
    On,
    /// Nothing changed, so nothing was encoded.
    OnWithoutChange,
    /// There will never be anything again.
    Ended,
}

impl Drop for Capture {
    fn drop(&mut self) {
        // SAFETY: it is open, and nothing uses it any more.
        unsafe { null9_capture_close(self.0.as_ptr()) }
    }
}

/// The cover, ready for the graphics card.
struct Drawn {
    turn: u64,
    size: (u32, u32),
    data: Vec<u8>,
}

impl Drawn {
    /// What `wanted` asks for, for a capture of this size. Keeps the one from before if it is right.
    fn next(before: Option<Self>, wanted: &Wanted, captured: Option<(u32, u32)>) -> Option<Self> {
        let cover = wanted.cover.as_ref()?;
        // The card makes it larger again. One of the full size could be too much for it.
        let size = fit(captured?, PreviewSize { width: LONGEST.0, height: LONGEST.1 });
        let is_right = |drawn: &Self| (drawn.turn, drawn.size) == (wanted.turn, size);
        let draw = || Self { turn: wanted.turn, size, data: cover.draw_as_captured(size) };
        Some(before.filter(is_right).unwrap_or_else(draw))
    }
}

/// Looks for the apps that cover the screen.
struct Watch<'a> {
    apps: &'a Apps<'a>,
    gate: Gate,
    /// Nothing if it could not start, and then no check works.
    guard: Option<Guard>,
    watched: Vec<CoveringApp>,
    /// What viewers get now.
    is_covered: bool,
    shown: Option<Shown>,
}

impl<'a> Watch<'a> {
    fn new(apps: &'a Apps<'a>) -> Self {
        Self {
            apps,
            gate: Gate::default(),
            guard: None,
            watched: vec![],
            is_covered: false,
            shown: None,
        }
    }

    /// Hears what the person wants. True if it is time for a new capture.
    fn begin_turn(&mut self) -> bool {
        let now = Instant::now();
        let wants_again = self.apps.list.wants_again();
        if let Some(apps) = self.apps.list.changed() {
            self.watched = apps;
            self.gate.list_changed();
            // The old one first, because both hear of the same windows.
            self.guard = None;
            self.guard =
                if self.watched.is_empty() { None } else { Guard::new(&self.watched).ok() };
            // It can say something else now.
            self.shown = None;
            self.gate.try_again(now);
        } else if wants_again {
            self.gate.try_again(now);
        }
        let is_over = self.gate.is_over(now);
        if is_over {
            self.shown = None;
            self.gate.open();
        }
        is_over
    }

    /// Without any app, nobody pays for the checks.
    fn is_needed(&self) -> bool {
        !self.watched.is_empty() || !self.gate.is_open()
    }

    /// Whether what was captured until now may go out.
    fn passes(&mut self, screen: Option<RECT>) -> bool {
        let found = match &mut self.guard {
            Some(guard) => guard.look(screen),
            None if !self.watched.is_empty() => Err(Failed),
            None => Ok(None),
        };
        let passes = self.gate.passes(found, Instant::now());
        // Until then, it would not be true.
        let sign = self.gate.sign().filter(|_| self.is_covered);
        self.shown = match (sign, screen) {
            (Some(sign), Some(screen)) => {
                Shown::next(self.shown.take(), sign, &self.watched, screen)
            }
            _ => None,
        };
        passes
    }

    fn tell(&mut self, is_out: bool) {
        if let Some(news) = self.gate.news(is_out) {
            (self.apps.tell)(news);
        }
    }
}

extern "C" fn may_show(taker: *mut c_void, edges: *const i32) -> bool {
    // SAFETY: `Capture::next` gave the taker and waits for us. There are four edges until we return, or
    // none.
    let (taker, edges) =
        unsafe { (&mut *taker.cast::<Taker>(), edges.cast::<[i32; 4]>().as_ref()) };
    let screen = edges.map(|&[left, top, right, bottom]| RECT { left, top, right, bottom });
    let passes = taker.watch.passes(screen);
    // At once, because the app has to cover the share.
    taker.watch.tell(false);
    passes
}

/// Takes in the pictures.
struct Taker<'a> {
    show: Show,
    watch: Watch<'a>,
    previews: &'a Previews,
    /// For the format of the last picture.
    rebuilder: (Format, Rebuilder),
    /// The same for the smaller of two sizes.
    light_rebuilder: (Format, Rebuilder),
    /// What the encoder made of these can't go on.
    ruled: Ruled,
    wanted: Wanted,
    has_started: bool,
    /// Whether a picture came since this was last cleared.
    has_new: bool,
    /// The size of the last picture, before the card made it smaller.
    captured: Option<(u32, u32)>,
    /// What may go out of the pictures that come now.
    scope: Scope,
    /// What the last call asked for. If the processor encodes, we have to make it.
    small: SmallWanted,
    /// Whether the last picture came from the graphics card.
    is_encoded: bool,
}

extern "C" fn take(taker: *mut c_void, picture: *const RawPicture) {
    // SAFETY: `Capture::next` gave the taker and waits for us. The picture is there until we
    // return.
    let (taker, picture) = unsafe { (&mut *taker.cast::<Taker>(), &*picture) };
    if picture.encoder == SMALL {
        // SAFETY: as above.
        if let Some(small) = unsafe { copy_small(picture) } {
            taker.previews.give(small);
        }
        return;
    }
    // SAFETY: as above.
    if let Some(picture) = unsafe { taker.read(picture) } {
        if !matches!(picture, Picture::Withheld { .. } | Picture::Hidden { .. }) {
            taker.is_encoded = matches!(picture, Picture::Encoded { .. });
            taker.watch.tell(true);
        }
        taker.show(Some(picture));
        taker.has_started = true;
        taker.has_new = true;
    }
}

impl Taker<'_> {
    /// Gives a picture if there is one, and hears what the share wants from now on.
    fn show(&mut self, picture: Option<Picture>) {
        self.wanted = self.wanted.then((self.show)(picture));
    }

    /// # Safety
    /// The picture must be as card.h says.
    unsafe fn read(&mut self, raw: &RawPicture) -> Option<Picture> {
        let captured = (raw.width.try_into().ok()?, raw.height.try_into().ok()?);
        let encoder = match raw.encoder {
            WITHHELD if !self.watch.gate.is_open() => {
                let size = match self.scope {
                    Scope::Whole => Some(captured),
                    Scope::Part(area) => Some(area.size()),
                    Scope::Nothing => None,
                };
                // The cover needs to know it, and it can be so from the start.
                self.captured = size.or(self.captured);
                return Some(Picture::Hidden { screen: captured });
            }
            WITHHELD => return Some(Picture::Withheld { screen: captured }),
            NVENC => Encoder::Nvenc,
            OTHER_CARD => Encoder::Card,
            _ => {
                // SAFETY: the same.
                let mut whole = unsafe { copy(raw, captured) };
                if let SmallWanted { most: Some(most), is_whole: true } = self.small {
                    self.previews.give(Small::of(&mut whole, most));
                }
                let scope = self.scope;
                let Some(picture) = scope.cut(whole) else {
                    return Some(Picture::Withheld { screen: captured });
                };
                self.captured = Some((picture.width(), picture.height()));
                return Some(Picture::Plain { picture, scope });
            }
        };
        self.captured = Some(captured);
        let format = [Format::H264, Format::H265, Format::Av1]
            .into_iter()
            .find(|format| number_of(*format) == raw.format)?;
        let rebuilder = if raw.is_light { &mut self.light_rebuilder } else { &mut self.rebuilder };
        if rebuilder.0 != format {
            *rebuilder = (format, Rebuilder::new(format));
        }
        // SAFETY: there are that many bytes.
        let data = unsafe { slice::from_raw_parts(raw.data, raw.length) };
        // It leaves out what would not be encrypted, such as the name of the encoder.
        let frame = rebuilder.1.rebuild(data).ok().flatten();
        if frame.is_none() && format != Format::H264 {
            self.ruled.out(format);
        }
        let size = (raw.encoded_width.try_into().ok()?, raw.encoded_height.try_into().ok()?);
        let mark = Mark { turn: raw.turn, is_cover: raw.is_cover };
        let time = raw.time;
        Some(Picture::Encoded {
            encoder,
            format,
            frame: frame?,
            size,
            captured,
            time,
            mark,
            is_light: raw.is_light,
        })
    }
}

/// # Safety
/// The first plane must be as large as a picture of this size, with four bytes for each pixel.
unsafe fn copy_small(raw: &RawPicture) -> Option<Small> {
    let (width, height) = (raw.width.try_into().ok()?, raw.height.try_into().ok()?);
    if width > LONGEST.0 || height > LONGEST.1 {
        return None;
    }
    let length = width as usize * 4;
    let mut pixels = Vec::with_capacity(length * height as usize);
    for row in 0..height as isize {
        // SAFETY: each row has at least that many bytes.
        pixels.extend_from_slice(unsafe {
            slice::from_raw_parts(raw.planes[0].offset(row * raw.strides[0] as isize), length)
        });
    }
    Some(Small { width, height, pixels })
}

/// # Safety
/// The planes must be as large as an I420 picture of this size.
unsafe fn copy(raw: &RawPicture, (width, height): (u32, u32)) -> I420Buffer {
    let mut picture = I420Buffer::new(width, height);
    let strides = picture.strides();
    let (y, u, v) = picture.data_mut();
    let half = (width.div_ceil(2), height.div_ceil(2));
    let planes = [(y, strides.0, (width, height)), (u, strides.1, half), (v, strides.2, half)];
    for (i, (to, stride, (width, height))) in planes.into_iter().enumerate() {
        for (row, to) in to.chunks_mut(stride as usize).take(height as usize).enumerate() {
            // SAFETY: each row has at least `width` bytes.
            let from = unsafe {
                let start = raw.planes[i].offset(row as isize * raw.strides[i] as isize);
                slice::from_raw_parts(start, width as usize)
            };
            to[..width as usize].copy_from_slice(from);
        }
    }
    picture
}

impl super::Source for super::Desktop {
    fn run(self, settings: &Settings, show: Show, previews: &Previews, apps: &Apps) -> Why {
        let Some(mut capture) = settings.what.and_then(|what| Capture::open(what, settings)) else {
            return Why::CannotCapture;
        };
        let mut taker = Taker {
            show,
            watch: Watch::new(apps),
            previews,
            rebuilder: (Format::H264, Rebuilder::new(Format::H264)),
            light_rebuilder: (Format::H264, Rebuilder::new(Format::H264)),
            ruled: Ruled::default(),
            wanted: Wanted::first(settings),
            has_started: false,
            has_new: false,
            captured: None,
            scope: Scope::Nothing,
            small: SmallWanted::default(),
            is_encoded: false,
        };
        let mut drawn = None;
        let mut zoom = Zoom::default();
        let mut next = Instant::now();
        loop {
            if taker.watch.begin_turn() {
                capture.renew();
            }
            let mut wanted = taker.wanted.clone();
            wanted.format = taker.ruled.instead_of(wanted.format);
            taker.wanted.clear_key_frames();
            let now = Instant::now();
            let small = match previews.is_whole_due(now) {
                Some(most) => SmallWanted { most: Some(most), is_whole: true },
                // The caller makes them from plain pictures.
                None if taker.is_encoded => {
                    SmallWanted { most: previews.is_due(now), is_whole: false }
                }
                None => SmallWanted::default(),
            };
            taker.watch.is_covered = wanted.cover.is_some();
            (taker.scope, taker.small) = (wanted.scope, small);
            drawn = Drawn::next(drawn, &wanted, taker.captured);
            // Nobody needs to know where the mouse is at other times.
            let mouse = if wanted.zoom { capture.mouse() } else { None };
            let mouse = mouse.and_then(|place| wanted.scope.place(place));
            let part = zoom.next(wanted.zoom, mouse, Instant::now());
            let interval = Duration::from_secs(1) / wanted.frame_rate;
            next += interval;
            let went = capture.next(&wanted, small, drawn.as_ref(), part, next, &mut taker);
            if went == Went::Ended {
                return if taker.has_started { Why::CaptureEnded } else { Why::CannotCapture };
            }
            let has_new = std::mem::take(&mut taker.has_new);
            if went == Went::OnWithoutChange {
                taker.show(Some(Picture::SameAsBefore));
            } else if !has_new {
                // There is none while the card can't draw the cover. We still have to hear that the
                // cover is gone.
                taker.show(None);
            }
            // After a slow picture, carry on from now instead of catching up. A little late is no
            // reason to move all that follow.
            let now = Instant::now();
            if now > next + interval {
                next = now;
            }
            thread::sleep(next.saturating_duration_since(now));
        }
    }
}
