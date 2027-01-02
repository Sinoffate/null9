//! Turns captured pictures into frames of the graphics card, for as long as it works.

use std::thread;
use std::time::{Duration, Instant};

use livekit::webrtc::native::yuv_helper;
use livekit::webrtc::prelude::I420Buffer;

use super::card::{Card, Failed, Planes, Shape};
use super::marks::Marks;
use super::mouse::{Drawn, Piece};
use crate::capture::{Picture, Ruled, Wanted, WantedLight};
use crate::cover::{Mark, copy};
use crate::protocol::{Encoder, Format};
use crate::rebuild::Rebuilder;

/// The largest picture that every encoder takes, whichever way it lies.
const LONGEST: f64 = 4096.0;
const MOST_PIXELS: f64 = 4096.0 * 2304.0;
/// How often the encoder may fail before the processor takes over for good.
const MOST_FAILURES: u32 = 2;
/// An encoder that can't change its bitrate has to start again, but not all the time.
const SAME_BITRATE_FOR: Duration = Duration::from_secs(3);

/// A picture as the capture gives it: four bytes for each pixel, blue first.
#[derive(Clone, Copy)]
pub struct Captured<'a> {
    pub data: &'a [u8],
    pub stride: u32,
    pub size: (u32, u32),
    /// The size to show it in. It is larger than the picture if this is an enlarged part.
    pub whole: (u32, u32),
    /// Not in the picture yet.
    pub mouse: Option<Drawn<'a>>,
}

impl Captured<'_> {
    /// With the mouse drawn on it.
    pub fn to_i420(self) -> I420Buffer {
        let (width, height) = self.size;
        let mut picture = I420Buffer::new(width, height);
        let (stride_y, stride_u, stride_v) = picture.strides();
        let (y, u, v) = picture.data_mut();
        yuv_helper::argb_to_i420(
            self.data,
            self.stride,
            y,
            stride_y,
            u,
            stride_u,
            v,
            stride_v,
            width.cast_signed(),
            height.cast_signed(),
        );
        if let Some(piece) = self.piece() {
            let (strides, drawn) = (picture.strides(), piece.to_i420());
            let ((from_y, from_u, from_v), from) = (drawn.data(), drawn.strides());
            let ((y, u, v), (at, size)) = (picture.data_mut(), piece.place());
            copy(from_y, from.0, y, strides.0, at, size);
            let (at, size) = piece.place_of_colors();
            copy(from_u, from.1, u, strides.1, at, size);
            copy(from_v, from.2, v, strides.2, at, size);
        }
        picture
    }

    /// The same in the size to show it in.
    pub fn to_whole_i420(self) -> I420Buffer {
        let mut picture = self.to_i420();
        if self.size == self.whole {
            return picture;
        }
        picture.scale(self.whole.0.cast_signed(), self.whole.1.cast_signed())
    }

    /// The piece with the mouse on it.
    fn piece(self) -> Option<Piece> {
        self.mouse?.on(self.data, self.stride, self.size)
    }

    /// Writes it at another size.
    fn draw(self, (width, height): (u32, u32), to: Planes) {
        let lengths = (width.cast_signed(), height.cast_signed());
        // One line or row can be too much, because the encoder takes even lengths only.
        if (self.size.0 & !1, self.size.1 & !1) == (width, height) {
            yuv_helper::argb_to_nv12(
                self.data,
                self.stride,
                to.y,
                to.y_stride,
                to.uv,
                to.uv_stride,
                lengths.0,
                lengths.1,
            );
            if let Some(piece) = self.piece() {
                piece.put_on(to, (width, height));
            }
            return;
        }
        let small = self.to_i420().scale(lengths.0, lengths.1);
        let strides = small.strides();
        let (y, u, v) = small.data();
        yuv_helper::i420_to_nv12(
            y,
            strides.0,
            u,
            strides.1,
            v,
            strides.2,
            to.y,
            to.y_stride,
            to.uv,
            to.uv_stride,
            lengths.0,
            lengths.1,
        );
    }
}

impl Piece {
    fn to_i420(&self) -> I420Buffer {
        let (data, size) = (&self.data, self.size);
        Captured { data, stride: size.0 * 4, size, whole: size, mouse: None }.to_i420()
    }

    /// Where it goes, and its size.
    fn place(&self) -> ((u32, u32), (u32, u32)) {
        ((self.left, self.top), self.size)
    }

    /// The same in the planes of the colors, which have half the size.
    fn place_of_colors(&self) -> ((u32, u32), (u32, u32)) {
        let size = (self.size.0.div_ceil(2), self.size.1.div_ceil(2));
        ((self.left / 2, self.top / 2), size)
    }

    /// Puts it on a picture of this even size.
    fn put_on(&self, to: Planes, (width, height): (u32, u32)) {
        let fits = |(left, top): (u32, u32), (across, down): (u32, u32), room: (u32, u32)| {
            (across.min(room.0.saturating_sub(left)), down.min(room.1.saturating_sub(top)))
        };
        let drawn = self.to_i420();
        let ((y, u, v), strides) = (drawn.data(), drawn.strides());
        let (at, size) = self.place();
        copy(y, strides.0, to.y, to.y_stride, at, fits(at, size, (width, height)));
        let (at, size) = self.place_of_colors();
        let (across, down) = fits(at, size, (width / 2, height / 2));
        let both = u.chunks(strides.1 as usize).zip(v.chunks(strides.2 as usize));
        let rows = to.uv.chunks_mut(to.uv_stride as usize).skip(at.1 as usize);
        for ((u, v), to) in both.zip(rows).take(down as usize) {
            let pairs = to[at.0 as usize * 2..].as_chunks_mut::<2>().0;
            for ((u, v), to) in u.iter().zip(v).zip(pairs).take(across as usize) {
                to.copy_from_slice(&[*u, *v]);
            }
        }
    }
}

/// The size to encode, which keeps the shape. `height` is the most lines.
#[expect(clippy::cast_possible_truncation, clippy::cast_sign_loss, reason = "it is in range")]
fn fit((width, height): (u32, u32), most_lines: Option<u32>) -> (u32, u32) {
    let (across, down) = (f64::from(width.max(1)), f64::from(height.max(1)));
    let scale = most_lines
        .map_or(1.0, |most| f64::from(most) / down)
        .min(1.0)
        .min(LONGEST / across.max(down))
        .min((MOST_PIXELS / across / down).sqrt());
    let even = |length: f64| (((length * scale + 0.5) as u32) & !1).max(2);
    (even(across), even(down))
}

struct Open<C> {
    card: C,
    encoder: Encoder,
    shape: Shape,
    kbps: u32,
    since: Instant,
    rebuilder: Rebuilder,
    marks: Marks,
    is_key_due: bool,
    /// How many pictures went in and did not come out yet.
    pending: u32,
}

impl<C: Card + Send + 'static> Open<C> {
    fn new(encoder: Encoder, shape: Shape, kbps: u32, preset: u8) -> Option<Self> {
        Some(Self {
            card: C::open(encoder, shape, kbps, preset)?,
            encoder,
            shape,
            kbps,
            since: Instant::now(),
            rebuilder: Rebuilder::new(shape.format),
            marks: Marks::default(),
            // Nobody can use anything of a new encoder before its first key frame.
            is_key_due: true,
            pending: 0,
        })
    }

    /// Goes on with this shape and bitrate. False if that takes a new encoder.
    fn goes_on(&mut self, shape: Shape, kbps: u32) -> bool {
        if self.shape != shape {
            return false;
        }
        let change = f64::from(kbps) / f64::from(self.kbps.max(1));
        // The estimate of the connection moves a little all the time.
        if (0.95..1.05).contains(&change) {
            return true;
        }
        if self.card.set_bitrate(kbps) == Ok(true) {
            self.kbps = kbps;
            return true;
        }
        (0.75..1.5).contains(&change) || self.since.elapsed() < SAME_BITRATE_FOR
    }

    /// Encodes a picture, unless the card is too busy for it. Then this is false.
    fn send(&mut self, picture: Captured, mark: Mark, time: i64) -> Result<bool, Failed> {
        let size = self.shape.size;
        self.marks.goes_in(time, mark);
        let has_room =
            self.card.send(time, self.is_key_due, |planes| picture.draw(size, planes))?;
        self.is_key_due &= !has_room;
        self.pending += u32::from(has_room);
        Ok(has_room)
    }

    /// The next picture that is done.
    fn take(
        &mut self,
        captured: (u32, u32),
        is_light: bool,
        patience: Duration,
    ) -> Result<Option<Picture>, Failed> {
        let Some((data, time)) = self.card.take(patience)? else { return Ok(None) };
        self.pending = self.pending.saturating_sub(1);
        // It leaves out what would not be encrypted, such as the name of the encoder.
        let frame = self.rebuilder.rebuild(data).map_err(|_| Failed)?.ok_or(Failed)?;
        Ok(Some(Picture::Encoded {
            encoder: self.encoder,
            format: self.shape.format,
            frame,
            size: self.shape.size,
            captured,
            time,
            mark: self.marks.comes_out(time),
            is_light,
        }))
    }
}

/// Closes an encoder that failed. A driver that hangs may never end, which must not hold up the
/// share.
fn close<C: Send + 'static>(open: &mut Option<Open<C>>) {
    if let Some(open) = open.take() {
        thread::spawn(move || drop(open));
    }
}

pub struct Encoding<C> {
    chosen: Encoder,
    preset: u8,
    open: Option<Open<C>>,
    /// The smaller of two sizes. The larger one never waits for it, or ends with it.
    light: Option<Open<C>>,
    /// Set once the card can't do both.
    has_no_light: bool,
    failures: u32,
    /// Once this is false, the processor has to do it.
    works: bool,
    /// The format that the failures were with.
    format: Format,
    ruled: Ruled,
    start: Instant,
}

impl<C: Card + Send + 'static> Encoding<C> {
    pub fn new(chosen: Encoder, preset: u8) -> Self {
        let works = chosen != Encoder::Processor;
        let start = Instant::now();
        Self {
            chosen,
            preset,
            open: None,
            light: None,
            has_no_light: false,
            failures: 0,
            works,
            format: Format::H264,
            ruled: Ruled::default(),
            start,
        }
    }

    /// Gives what the encoder has done to `show`. False if the graphics card can't do it, now
    /// or ever. Then give the picture as it is. `mark` says what it shows.
    pub fn encode(
        &mut self,
        picture: Captured,
        mark: Mark,
        wanted: &Wanted,
        show: impl FnMut(Picture),
    ) -> bool {
        if self.works && !self.prepare(picture.whole, wanted) {
            self.works = false;
        }
        if self.works {
            self.prepare_light(picture.whole, wanted.frame_rate, wanted.light);
        }
        if self.works && self.give(picture, mark, wanted.frame_rate, show).is_err() {
            // The next picture tries again.
            close(&mut self.open);
            close(&mut self.light);
            self.failures += 1;
            if self.failures == MOST_FAILURES && self.format != Format::H264 {
                self.ruled.out(self.format);
                self.failures = 0;
            }
            self.works = self.failures < MOST_FAILURES;
        }
        self.works
    }

    fn give(
        &mut self,
        picture: Captured,
        mark: Mark,
        frame_rate: u32,
        mut show: impl FnMut(Picture),
    ) -> Result<(), Failed> {
        let Some(open) = &mut self.open else { return Err(Failed) };
        // The rest of the time is for capturing the next picture. Some encoders keep a frame until
        // then, so this can't wait for every one.
        let ends = Instant::now() + Duration::from_secs(1) / frame_rate.max(1) * 4 / 5;
        let time = self.start.elapsed().as_micros().try_into().unwrap_or(i64::MAX);
        let has_room = open.send(picture, mark, time)?;
        if has_room && let Some(light) = &mut self.light {
            self.has_no_light = light.send(picture, mark, time).is_err();
        }
        // Each frame goes on as soon as it is done.
        while open.pending > 0
            && let Some(frame) =
                open.take(picture.whole, false, ends.saturating_duration_since(Instant::now()))?
        {
            // First, because it goes out together with the larger one.
            while let Some(light) = &mut self.light
                && !self.has_no_light
            {
                match light.take(picture.whole, true, Duration::ZERO) {
                    Ok(Some(frame)) => show(frame),
                    Ok(None) => break,
                    Err(Failed) => self.has_no_light = true,
                }
            }
            show(frame);
        }
        if self.has_no_light {
            close(&mut self.light);
        }
        Ok(())
    }

    /// Makes sure that there is an encoder for this. False if none works.
    fn prepare(&mut self, captured: (u32, u32), wanted: &Wanted) -> bool {
        let format = self.ruled.instead_of(wanted.format);
        if self.format != format {
            self.format = format;
            self.failures = 0;
        }
        let size = fit(captured, wanted.height);
        let shape = Shape { size, frame_rate: wanted.frame_rate, format };
        if let Some(open) = &mut self.open
            && open.goes_on(shape, wanted.kbps)
        {
            open.is_key_due |= wanted.key_frame;
            return true;
        }
        // Some cards have room for few at once.
        self.open = None;
        self.light = None;
        // NVENC comes first, unless the person chose otherwise.
        let order = if self.chosen == Encoder::Card {
            [Encoder::Card, Encoder::Nvenc]
        } else {
            [Encoder::Nvenc, Encoder::Card]
        };
        let find = |shape: Shape| {
            order
                .into_iter()
                .find_map(|encoder| Open::new(encoder, shape, wanted.kbps, self.preset))
        };
        self.open = find(shape);
        if self.open.is_none() && format != Format::H264 {
            // It would only look again for every change of the size.
            self.ruled.out(format);
            self.format = Format::H264;
            self.open = find(Shape { format: Format::H264, ..shape });
        }
        self.open.is_some()
    }

    /// Makes sure that there is an encoder for the smaller size, if one is wanted and the card can
    /// do both.
    fn prepare_light(
        &mut self,
        captured: (u32, u32),
        frame_rate: u32,
        wanted: Option<WantedLight>,
    ) {
        let (Some(open), Some(wanted), false) = (&self.open, wanted, self.has_no_light) else {
            self.light = None;
            return;
        };
        let size = fit(captured, Some(wanted.height));
        let shape = Shape { size, frame_rate, format: open.shape.format };
        if let Some(light) = &mut self.light
            && light.goes_on(shape, wanted.kbps)
        {
            light.is_key_due |= wanted.key_frame;
            return;
        }
        self.light = None;
        self.light = Open::new(open.encoder, shape, wanted.kbps, self.preset);
        self.has_no_light = self.light.is_none();
    }
}

#[cfg(test)]
pub(super) mod tests {
    use std::cell::RefCell;
    use std::collections::VecDeque;
    use std::sync::mpsc;

    use super::*;
    use crate::area::Scope;

    /// Its first frame, a key frame, ends at the zeros here.
    const STILL: &[u8] = include_bytes!("../../../tests/still.h264").split_at(2300).0;
    /// Each is a single key frame.
    const STILL_H265: &[u8] = include_bytes!("../../../tests/key.h265");
    const STILL_AV1: &[u8] = include_bytes!("../../../tests/key.av1");

    #[derive(Default)]
    struct Plan {
        /// Which of them can be opened.
        works: Vec<Encoder>,
        opened: Vec<(Encoder, Shape, u32)>,
        /// How many can be open at once.
        most_open: Option<usize>,
        open: usize,
        /// What can only be opened for H.264.
        only_h264: Vec<Encoder>,
        /// The time, whether it is a key frame, and the first of the brightness.
        sent: Vec<(i64, bool, u8)>,
        bitrates: Vec<u32>,
        fails: bool,
        /// Only those with so many lines or fewer fail.
        small_fails: u32,
        /// None has room for another picture.
        is_busy: bool,
        newer_fail: bool,
        /// Each frame comes out only once the next picture is in.
        lags: bool,
        /// Closing one takes until the other end is gone.
        hangs: Option<mpsc::Receiver<()>>,
    }

    thread_local! {
        static PLAN: RefCell<Plan> = RefCell::default();
    }

    fn plan<T>(use_it: impl FnOnce(&mut Plan) -> T) -> T {
        PLAN.with_borrow_mut(use_it)
    }

    pub struct MadeUp {
        shape: Shape,
        done: VecDeque<i64>,
        hangs: Option<mpsc::Receiver<()>>,
    }

    impl Drop for MadeUp {
        fn drop(&mut self) {
            plan(|plan| plan.open = plan.open.saturating_sub(1));
            if let Some(end) = &self.hangs {
                let _ = end.recv();
            }
        }
    }

    impl Card for MadeUp {
        fn open(encoder: Encoder, shape: Shape, kbps: u32, _: u8) -> Option<Self> {
            plan(|plan| {
                plan.opened.push((encoder, shape, kbps));
                let is_newer = shape.format != Format::H264;
                let has_place = plan.most_open.is_none_or(|most| plan.open < most);
                let works = has_place
                    && plan.works.contains(&encoder)
                    && !(is_newer && plan.only_h264.contains(&encoder));
                plan.open += usize::from(works);
                works.then(|| Self { shape, done: VecDeque::new(), hangs: plan.hangs.take() })
            })
        }

        fn send(
            &mut self,
            time: i64,
            is_key: bool,
            draw: impl FnOnce(Planes),
        ) -> Result<bool, Failed> {
            let is_newer = self.shape.format != Format::H264;
            if plan(|plan| plan.fails || is_newer && plan.newer_fail) {
                return Err(Failed);
            }
            if plan(|plan| plan.small_fails >= self.shape.size.1) {
                return Err(Failed);
            }
            if plan(|plan| plan.is_busy) {
                return Ok(false);
            }
            let stride = self.shape.size.0 + 10;
            let lines = self.shape.size.1 as usize;
            let mut y = vec![0; stride as usize * lines];
            let mut uv = vec![0; stride as usize * lines / 2];
            draw(Planes { y: &mut y, y_stride: stride, uv: &mut uv, uv_stride: stride });
            // The last pixel is there, and what lies between the lines is left alone.
            let end = y.len() - 10;
            assert!(y[end - 1] != 0 && y[end] == 0);
            plan(|plan| plan.sent.push((time, is_key, y[0])));
            self.done.push_back(time);
            Ok(true)
        }

        fn take(&mut self, patience: Duration) -> Result<Option<(&[u8], i64)>, Failed> {
            let frame = match self.shape.format {
                Format::H264 => STILL,
                Format::H265 => STILL_H265,
                Format::Av1 => STILL_AV1,
            };
            let waits = plan(|plan| plan.lags) && self.done.len() < 2;
            let done = if waits { None } else { self.done.pop_front() };
            if done.is_none() {
                thread::sleep(patience);
            }
            Ok(done.map(|time| (frame, time)))
        }

        fn set_bitrate(&mut self, kbps: u32) -> Result<bool, Failed> {
            plan(|plan| plan.bitrates.push(kbps));
            Ok(true)
        }
    }

    pub const WANTED: Wanted = Wanted {
        scope: Scope::Whole,
        frame_rate: 60,
        height: None,
        kbps: 8000,
        key_frame: false,
        format: Format::H264,
        turn: 0,
        cover: None,
        zoom: false,
        light: None,
    };

    /// The brightness of each picture that went into the encoder.
    pub fn sent() -> Vec<u8> {
        plan(|plan| plan.sent.iter().map(|sent| sent.2).collect())
    }

    /// A captured picture as it is, without gaps.
    pub fn whole(data: &[u8], size: (u32, u32)) -> Captured<'_> {
        Captured { data, stride: size.0 * 4, size, whole: size, mouse: None }
    }

    pub fn lag() {
        plan(|plan| plan.lags = true);
    }

    /// Encodes one white picture. Gives what came out, and whether the card did it.
    fn encode(
        encoding: &mut Encoding<MadeUp>,
        (width, height): (u32, u32),
        wanted: Wanted,
    ) -> (Vec<(Encoder, bool)>, bool) {
        let (out, done) = encode_as(encoding, (width, height), wanted);
        (out.into_iter().map(|(encoder, _, is_key)| (encoder, is_key)).collect(), done)
    }

    /// The same, and says the format of each.
    fn encode_as(
        encoding: &mut Encoding<MadeUp>,
        (width, height): (u32, u32),
        wanted: Wanted,
    ) -> (Vec<(Encoder, Format, bool)>, bool) {
        let data = vec![255; (width * height * 4) as usize];
        let mut out = vec![];
        let picture = whole(&data, (width, height));
        let done = encoding.encode(picture, Mark::default(), &wanted, |picture| {
            let Picture::Encoded { encoder, format, frame, captured, .. } = picture else {
                panic!()
            };
            assert_eq!(captured, (width, height));
            out.push((encoder, format, frame.is_key));
        });
        (out, done)
    }

    pub fn with(works: &[Encoder]) {
        plan(|plan| *plan = Plan { works: works.to_vec(), ..Plan::default() });
    }

    #[test]
    fn keeps_the_shape_and_what_every_encoder_takes() {
        assert_eq!(fit((1920, 1080), None), (1920, 1080));
        assert_eq!(fit((1921, 1081), None), (1920, 1080));
        assert_eq!(fit((2560, 1440), Some(1080)), (1920, 1080));
        assert_eq!(fit((1280, 720), Some(1080)), (1280, 720));
        assert_eq!(fit((5120, 1440), None), (4096, 1152));
        assert_eq!(fit((1440, 5120), None), (1152, 4096));
        let (width, height) = fit((4096, 4096), None);
        assert!(width == height && width * height <= 4096 * 2304 && width > 3000);
        assert_eq!(fit((1, 3000), None), (2, 3000));
    }

    #[test]
    fn takes_nvenc_first_unless_the_person_chose_otherwise() {
        for (chosen, first) in [
            (Encoder::Automatic, Encoder::Nvenc),
            (Encoder::Nvenc, Encoder::Nvenc),
            (Encoder::Card, Encoder::Card),
        ] {
            with(&[Encoder::Nvenc, Encoder::Card]);
            let (out, done) = encode(&mut Encoding::new(chosen, 5), (320, 180), WANTED);
            assert!(done);
            assert_eq!(out, [(first, true)]);
        }
        with(&[Encoder::Card]);
        let (out, _) = encode(&mut Encoding::new(Encoder::Nvenc, 5), (320, 180), WANTED);
        assert_eq!(out, [(Encoder::Card, true)]);
    }

    #[test]
    fn waits_only_for_what_is_still_in_the_encoder() {
        let encode = |encoding: &mut _| {
            let start = Instant::now();
            let (out, _) = encode(encoding, (320, 180), Wanted { frame_rate: 5, ..WANTED });
            (out.len(), start.elapsed())
        };
        with(&[Encoder::Nvenc]);
        let mut encoding = Encoding::new(Encoder::Automatic, 5);
        let (count, took) = encode(&mut encoding);
        assert!(count == 1 && took < Duration::from_millis(100), "{count} in {took:?}");
        plan(|plan| plan.is_busy = true);
        let (count, took) = encode(&mut encoding);
        assert!(count == 0 && took < Duration::from_millis(100), "{count} in {took:?}");
        // This one keeps each frame until the next picture, so there is time left for that.
        with(&[Encoder::Nvenc]);
        lag();
        let (count, took) = encode(&mut Encoding::new(Encoder::Automatic, 5));
        assert!(count == 0 && took >= Duration::from_millis(150), "{count} in {took:?}");
    }

    #[test]
    fn leaves_it_to_the_processor_if_nothing_works() {
        with(&[]);
        let mut encoding = Encoding::new(Encoder::Automatic, 5);
        assert_eq!(encode(&mut encoding, (320, 180), WANTED), (vec![], false));
        assert_eq!(encode(&mut encoding, (320, 180), WANTED), (vec![], false));
        // It does not look again for every picture.
        assert_eq!(plan(|plan| plan.opened.len()), 2);

        with(&[Encoder::Nvenc]);
        let mut encoding = Encoding::new(Encoder::Processor, 5);
        assert!(!encode(&mut encoding, (320, 180), WANTED).1);
        assert!(plan(|plan| plan.opened.is_empty()));
    }

    #[test]
    fn tries_once_more_after_a_failure_and_then_gives_up() {
        with(&[Encoder::Nvenc]);
        let mut encoding = Encoding::new(Encoder::Automatic, 5);
        assert!(encode(&mut encoding, (320, 180), WANTED).1);
        plan(|plan| plan.fails = true);
        assert_eq!(encode(&mut encoding, (320, 180), WANTED), (vec![], true));
        assert_eq!(encode(&mut encoding, (320, 180), WANTED), (vec![], false));
        plan(|plan| plan.fails = false);
        assert_eq!(encode(&mut encoding, (320, 180), WANTED), (vec![], false));
    }

    #[test]
    fn makes_the_format_that_is_wanted() {
        with(&[Encoder::Nvenc, Encoder::Card]);
        plan(|plan| plan.only_h264 = vec![Encoder::Nvenc]);
        let mut encoding = Encoding::new(Encoder::Automatic, 5);
        for (format, encoder) in [
            (Format::H264, Encoder::Nvenc),
            (Format::Av1, Encoder::Card),
            (Format::H265, Encoder::Card),
            (Format::H264, Encoder::Nvenc),
        ] {
            let (out, done) = encode_as(&mut encoding, (320, 180), Wanted { format, ..WANTED });
            assert!(done);
            // Each one begins with a key frame.
            assert_eq!(out, [(encoder, format, true)]);
        }
    }

    #[test]
    fn makes_h264_if_no_card_can_make_the_wanted_format() {
        with(&[Encoder::Nvenc, Encoder::Card]);
        plan(|plan| plan.only_h264 = plan.works.clone());
        let mut encoding = Encoding::new(Encoder::Automatic, 5);
        let wanted = Wanted { format: Format::Av1, ..WANTED };
        for size in [(320, 180), (640, 360)] {
            let (out, done) = encode_as(&mut encoding, size, wanted.clone());
            assert_eq!((out, done), (vec![(Encoder::Nvenc, Format::H264, true)], true));
        }
        // It looked for one only once.
        assert_eq!(plan(|plan| plan.opened.len()), 4);
    }

    #[test]
    fn tries_every_format_that_did_not_fail() {
        with(&[Encoder::Nvenc]);
        plan(|plan| plan.newer_fail = true);
        let mut encoding = Encoding::new(Encoder::Automatic, 5);
        let [av1, h265] = [Format::Av1, Format::H265].map(|format| Wanted { format, ..WANTED });
        // Each may fail once, and a failure of one does not count for the other.
        for wanted in [av1.clone(), h265.clone()] {
            assert_eq!(encode_as(&mut encoding, (320, 180), wanted), (vec![], true));
        }
        for _ in 0..2 {
            assert_eq!(encode_as(&mut encoding, (320, 180), av1.clone()), (vec![], true));
        }
        let made = |format| (vec![(Encoder::Nvenc, format, true)], true);
        assert_eq!(encode_as(&mut encoding, (320, 180), av1), made(Format::H264));
        plan(|plan| plan.newer_fail = false);
        assert_eq!(encode_as(&mut encoding, (320, 180), h265), made(Format::H265));
    }

    #[test]
    fn makes_h264_after_the_wanted_format_failed_twice() {
        with(&[Encoder::Nvenc]);
        plan(|plan| plan.newer_fail = true);
        let mut encoding = Encoding::new(Encoder::Automatic, 5);
        let wanted = Wanted { format: Format::H265, ..WANTED };
        for _ in 0..2 {
            assert_eq!(encode_as(&mut encoding, (320, 180), wanted.clone()), (vec![], true));
        }
        let made = (vec![(Encoder::Nvenc, Format::H264, true)], true);
        assert_eq!(encode_as(&mut encoding, (320, 180), wanted.clone()), made);
        // If that fails too, the processor has to do it.
        plan(|plan| plan.fails = true);
        assert!(encode_as(&mut encoding, (320, 180), wanted.clone()).1);
        assert!(!encode_as(&mut encoding, (320, 180), wanted.clone()).1);
    }

    #[test]
    fn goes_on_while_a_driver_hangs() {
        with(&[Encoder::Nvenc]);
        let (end, hangs) = mpsc::channel();
        plan(|plan| plan.hangs = Some(hangs));
        let mut encoding = Encoding::new(Encoder::Automatic, 5);
        encode(&mut encoding, (320, 180), WANTED);
        plan(|plan| plan.fails = true);
        // Without a thread for it, this never comes back.
        assert_eq!(encode(&mut encoding, (320, 180), WANTED), (vec![], true));
        plan(|plan| plan.fails = false);
        assert_eq!(encode(&mut encoding, (320, 180), WANTED), (vec![(Encoder::Nvenc, true)], true));
        drop(end);
    }

    #[test]
    fn begins_again_for_another_size_and_only_then() {
        with(&[Encoder::Nvenc]);
        let mut encoding = Encoding::new(Encoder::Automatic, 5);
        encode(&mut encoding, (320, 180), WANTED);
        encode(&mut encoding, (320, 180), Wanted { key_frame: true, ..WANTED });
        encode(&mut encoding, (320, 180), WANTED);
        // A little more or less changes nothing.
        encode(&mut encoding, (320, 180), Wanted { kbps: 8100, ..WANTED });
        encode(&mut encoding, (320, 180), Wanted { kbps: 4000, ..WANTED });
        encode(&mut encoding, (640, 360), Wanted { kbps: 4000, height: Some(90), ..WANTED });
        plan(|plan| {
            let shape = |size| Shape { size, frame_rate: 60, format: Format::H264 };
            assert_eq!(
                plan.opened,
                [
                    (Encoder::Nvenc, shape((320, 180)), 8000),
                    (Encoder::Nvenc, shape((160, 90)), 4000)
                ]
            );
            assert_eq!(plan.bitrates, [4000]);
            let keys: Vec<_> = plan.sent.iter().map(|sent| sent.1).collect();
            assert_eq!(keys, [true, true, false, false, false, true]);
            assert!(plan.sent.is_sorted_by_key(|sent| sent.0));
            // White, also after it was made smaller.
            assert!(plan.sent.iter().all(|sent| sent.2 == 235));
        });
    }

    const LIGHT: WantedLight = WantedLight { height: 90, kbps: 500, key_frame: false };

    /// Encodes a picture in two sizes. Gives the lines of each frame that came out.
    fn encode_twice(encoding: &mut Encoding<MadeUp>, wanted: Wanted) -> Vec<u32> {
        let data = vec![255; 320 * 180 * 4];
        let mut out = vec![];
        let picture = whole(&data, (320, 180));
        let mark = Mark { turn: 7, is_cover: true };
        assert!(encoding.encode(picture, mark, &wanted, |picture| {
            let Picture::Encoded { size, mark, is_light, encoder, .. } = picture else { panic!() };
            assert_eq!((mark.turn, mark.is_cover, encoder), (7, true, Encoder::Nvenc));
            assert_eq!(is_light, size == (160, 90));
            out.push(size.1);
        }));
        out
    }

    #[test]
    fn makes_two_sizes_while_both_are_wanted() {
        with(&[Encoder::Nvenc, Encoder::Card]);
        let mut encoding = Encoding::new(Encoder::Automatic, 5);
        let both = Wanted { light: Some(LIGHT), ..WANTED };
        assert_eq!(encode_twice(&mut encoding, WANTED), [180]);
        // The smaller one first, because they go out together.
        assert_eq!(encode_twice(&mut encoding, both.clone()), [90, 180]);
        // A key frame of one size is none of the other's business.
        let light = Some(WantedLight { kbps: 200, key_frame: true, ..LIGHT });
        encode_twice(&mut encoding, Wanted { light, ..WANTED });
        plan(|plan| {
            let keys: Vec<_> = plan.sent.iter().map(|sent| sent.1).collect();
            assert_eq!(keys, [true, false, true, false, true]);
            assert_eq!(plan.bitrates, [200]);
            assert_eq!(plan.opened.len(), 2);
            plan.is_busy = true;
        });
        // Without room for the larger one, there is none of the smaller one.
        assert!(encode_twice(&mut encoding, both).is_empty());
        plan(|plan| plan.is_busy = false);
        assert_eq!(encode_twice(&mut encoding, WANTED).len(), 1);
        assert_eq!(plan(|plan| plan.open), 1);
    }

    #[test]
    fn goes_on_with_one_size_when_the_other_does_not_work() {
        let both = Wanted { light: Some(LIGHT), ..WANTED };
        let too_many: fn(&mut Plan) = |plan| plan.most_open = Some(1);
        for set in [too_many, |plan| plan.small_fails = 90] {
            with(&[Encoder::Nvenc]);
            plan(set);
            let mut encoding = Encoding::new(Encoder::Automatic, 5);
            for _ in 0..3 {
                assert_eq!(encode_twice(&mut encoding, both.clone()), [180]);
            }
            // It tried only once.
            assert_eq!(plan(|plan| plan.opened.len()), 2);
        }
    }
}
