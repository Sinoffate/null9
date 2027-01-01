use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::atomic::{AtomicBool, AtomicU8, AtomicU64, Ordering::SeqCst};
use std::sync::{Mutex, MutexGuard, PoisonError};
use std::thread;
use std::time::{Duration, Instant};

use crate::model::{Model, PIECE};

/// WebRTC needs time for its own work within each 10 ms.
const MOST_ON_AVERAGE: Duration = Duration::from_millis(7);
/// A second. Some headsets record at 16 kHz only, and the built-in suppression suits them.
const MOST_MISFITS: u32 = 100;
const FULL_SCALE: f32 = 32768.0;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Status {
    Off = 0,
    Starting = 1,
    Cleaning = 2,
    TooSlow = 3,
    Failed = 4,
}

/// Something that takes a piece of sound, from -1 to 1, and writes a cleaned one.
pub trait Clean: Send + 'static {
    fn clean(&mut self, sound: &[f32], cleaned: &mut [f32]) -> Result<(), String>;

    /// Hears a piece that nobody else will hear, so that it still knows the room later.
    fn listen(&mut self, sound: &[f32]) -> Result<(), String>;
}

impl Clean for Model {
    fn clean(&mut self, sound: &[f32], cleaned: &mut [f32]) -> Result<(), String> {
        Model::clean(self, sound, cleaned).map_err(|e| e.to_string())
    }

    fn listen(&mut self, sound: &[f32]) -> Result<(), String> {
        Model::listen(self, sound).map_err(|e| e.to_string())
    }
}

struct Work {
    model: Option<Box<dyn Clean>>,
    average: Duration,
    /// How many pieces in a row had another sample rate.
    misfits: u32,
    /// Goes up with every start and stop, so that a model that loads late is dropped.
    turn: u64,
}

/// The sound thread never waits: while someone else holds the lock, sound passes unchanged.
/// So hold it only to put a model in or take one out.
pub struct Cleaner {
    work: Mutex<Work>,
    status: AtomicU8,
    slowest: AtomicU64,
    rests: AtomicBool,
}

impl Cleaner {
    pub const fn new() -> Self {
        Self {
            work: Mutex::new(Work { model: None, average: Duration::ZERO, misfits: 0, turn: 0 }),
            status: AtomicU8::new(Status::Off as u8),
            slowest: AtomicU64::new(0),
            rests: AtomicBool::new(false),
        }
    }

    pub fn start<M: Clean>(
        &'static self,
        load: impl FnOnce() -> Result<M, String> + Send + 'static,
    ) {
        let mut work = self.lock();
        if matches!(self.status(), Status::Starting | Status::Cleaning) {
            return;
        }
        work.turn += 1;
        let turn = work.turn;
        self.slowest.store(0, SeqCst);
        self.rests.store(false, SeqCst);
        self.set(Status::Starting);
        drop(work);
        thread::spawn(move || {
            let model =
                catch_unwind(AssertUnwindSafe(load)).unwrap_or_else(|_| Err("panic".into()));
            let mut work = self.lock();
            if work.turn != turn {
                return;
            }
            match model {
                Ok(model) => {
                    work.model = Some(Box::new(model));
                    work.average = Duration::ZERO;
                    work.misfits = 0;
                    self.set(Status::Cleaning);
                }
                Err(_) => self.set(Status::Failed),
            }
        });
    }

    pub fn stop(&self) {
        let mut work = self.lock();
        work.turn += 1;
        self.set(Status::Off);
        let model = work.model.take();
        drop(work);
        // Freeing it takes a while, so do that without the lock.
        drop(model);
    }

    /// While nobody hears the microphone, only silence comes out, which costs much less.
    /// Counts from the next piece on, until the next start.
    pub fn rest(&self, rests: bool) {
        self.rests.store(rests, SeqCst);
    }

    pub fn status(&self) -> Status {
        match self.status.load(SeqCst) {
            0 => Status::Off,
            1 => Status::Starting,
            2 => Status::Cleaning,
            3 => Status::TooSlow,
            _ => Status::Failed,
        }
    }

    pub fn slowest(&self) -> Duration {
        Duration::from_nanos(self.slowest.load(SeqCst))
    }

    pub fn process(&self, sound: &mut [f32]) {
        let rests = self.rests.load(SeqCst) && self.status() != Status::Off;
        self.work_on(sound, rests);
        // Here, so that nothing that goes wrong above lets a sound through.
        if rests {
            sound.fill(0.0);
        }
    }

    fn work_on(&self, sound: &mut [f32], rests: bool) {
        if self.status() != Status::Cleaning {
            return;
        }
        let Ok(mut work) = self.work.try_lock() else { return };
        let work = &mut *work;
        if sound.len() != PIECE {
            work.misfits += 1;
            if work.misfits >= MOST_MISFITS {
                self.set(Status::Failed);
            }
            return;
        }
        work.misfits = 0;
        let Some(model) = &mut work.model else { return };

        let start = Instant::now();
        let mut cleaned = [0.0; PIECE];
        let mut scaled = [0.0; PIECE];
        for (to, from) in scaled.iter_mut().zip(&*sound) {
            *to = from / FULL_SCALE;
        }
        // A panic must not reach WebRTC, which is not written in Rust.
        let result = catch_unwind(AssertUnwindSafe(|| {
            if rests { model.listen(&scaled) } else { model.clean(&scaled, &mut cleaned) }
        }));
        tidy_processor();
        if !matches!(result, Ok(Ok(()))) || cleaned.iter().any(|sample| !sample.is_finite()) {
            self.set(Status::Failed);
            return;
        }
        for (to, from) in sound.iter_mut().zip(&cleaned) {
            *to = (from * FULL_SCALE).clamp(-FULL_SCALE, FULL_SCALE - 1.0);
        }

        if rests {
            // It says nothing about how long a whole piece takes.
            return;
        }

        let took = start.elapsed();
        self.slowest.fetch_max(took.as_nanos().try_into().unwrap_or(u64::MAX), SeqCst);
        // Follows about the last second.
        work.average = (work.average * 99 + took) / 100;
        if work.average > MOST_ON_AVERAGE {
            self.set(Status::TooSlow);
        }
    }

    fn set(&self, status: Status) {
        self.status.store(status as u8, SeqCst);
    }

    fn lock(&self) -> MutexGuard<'_, Work> {
        self.work.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

/// The model can leave something in the upper halves of the processor's wide registers. Until
/// they are empty, some sums of WebRTC after us on this thread take many times as long.
fn tidy_processor() {
    #[cfg(target_arch = "x86_64")]
    if is_x86_feature_detected!("avx") {
        #[target_feature(enable = "avx")]
        fn empty() {
            std::arch::x86_64::_mm256_zeroupper();
        }
        // SAFETY: the processor knows AVX, as checked right before.
        unsafe { empty() };
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    type Function = fn(&[f32], &mut [f32]) -> Result<(), String>;

    struct Fake(Function);

    impl Clean for Fake {
        fn clean(&mut self, sound: &[f32], cleaned: &mut [f32]) -> Result<(), String> {
            self.0(sound, cleaned)
        }

        fn listen(&mut self, sound: &[f32]) -> Result<(), String> {
            self.0(sound, &mut [])
        }
    }

    fn quieter(sound: &[f32], cleaned: &mut [f32]) -> Result<(), String> {
        for (to, from) in cleaned.iter_mut().zip(sound) {
            *to = from / 2.0;
        }
        Ok(())
    }

    fn started(clean: Function) -> &'static Cleaner {
        let cleaner: &'static Cleaner = Box::leak(Box::new(Cleaner::new()));
        cleaner.start(move || Ok(Fake(clean)));
        wait(cleaner);
        cleaner
    }

    fn wait(cleaner: &Cleaner) {
        while cleaner.status() == Status::Starting {
            thread::sleep(Duration::from_millis(1));
        }
    }

    fn after(cleaner: &Cleaner, value: f32, length: usize) -> Vec<f32> {
        let mut sound = vec![value; length];
        cleaner.process(&mut sound);
        sound
    }

    #[test]
    fn cleans_in_place_and_keeps_the_scale() {
        let cleaner = started(quieter);
        assert_eq!(cleaner.status(), Status::Cleaning);
        assert_eq!(after(cleaner, 8000.0, PIECE), [4000.0; PIECE]);
    }

    #[test]
    fn passes_sound_unchanged_before_it_starts_and_after_it_stops() {
        assert_eq!(after(&Cleaner::new(), 8000.0, PIECE), [8000.0; PIECE]);
        let cleaner = started(quieter);
        cleaner.stop();
        assert_eq!(cleaner.status(), Status::Off);
        assert_eq!(after(cleaner, 8000.0, PIECE), [8000.0; PIECE]);
    }

    #[test]
    fn stopping_while_it_loads_leaves_it_off() {
        let cleaner: &'static Cleaner = Box::leak(Box::new(Cleaner::new()));
        cleaner.start(|| {
            thread::sleep(Duration::from_millis(50));
            Ok(Fake(quieter))
        });
        cleaner.stop();
        thread::sleep(Duration::from_millis(100));
        assert_eq!(cleaner.status(), Status::Off);
        assert_eq!(after(cleaner, 8000.0, PIECE), [8000.0; PIECE]);
    }

    #[test]
    fn gives_up_on_a_microphone_with_another_sample_rate() {
        let cleaner = started(quieter);
        assert_eq!(after(cleaner, 8000.0, 160), [8000.0; 160]);
        after(cleaner, 8000.0, PIECE);
        assert_eq!(cleaner.status(), Status::Cleaning, "it can change while it opens");
        for _ in 0..100 {
            assert_eq!(after(cleaner, 8000.0, 160), [8000.0; 160]);
        }
        assert_eq!(cleaner.status(), Status::Failed);
    }

    #[test]
    fn a_model_that_does_not_load_is_a_failure() {
        let cleaner: &'static Cleaner = Box::leak(Box::new(Cleaner::new()));
        cleaner.start(|| Err::<Fake, _>("no".into()));
        wait(cleaner);
        assert_eq!(cleaner.status(), Status::Failed);
    }

    #[test]
    fn an_error_a_panic_or_nonsense_passes_the_original_from_then_on() {
        let broken: [Function; 3] = [
            |_, _| Err("no".into()),
            |_, _| panic!("no"),
            |_, cleaned| {
                cleaned[7] = f32::NAN;
                Ok(())
            },
        ];
        for clean in broken {
            let cleaner = started(clean);
            assert_eq!(after(cleaner, 8000.0, PIECE), [8000.0; PIECE]);
            assert_eq!(cleaner.status(), Status::Failed);
        }
    }

    #[test]
    fn rests_with_silence_and_wakes_with_the_next_piece() {
        let cleaner = started(quieter);
        assert_eq!(after(cleaner, 32000.0, PIECE), [16000.0; PIECE]);
        cleaner.rest(true);
        for _ in 0..3 {
            assert_eq!(after(cleaner, 32000.0, PIECE), [0.0; PIECE]);
        }
        assert_eq!(cleaner.status(), Status::Cleaning);
        cleaner.rest(false);
        assert_eq!(after(cleaner, 8000.0, PIECE), [4000.0; PIECE]);
    }

    #[test]
    fn always_starts_awake() {
        let cleaner = started(quieter);
        cleaner.rest(true);
        cleaner.stop();
        cleaner.start(|| Ok(Fake(quieter)));
        wait(cleaner);
        assert_eq!(after(cleaner, 8000.0, PIECE), [4000.0; PIECE]);
    }

    #[test]
    fn nothing_passes_while_it_rests_whatever_goes_wrong() {
        let broken: [Function; 3] = [
            |_, _| Err("no".into()),
            |_, _| panic!("no"),
            |_, cleaned| {
                cleaned.fill(f32::NAN);
                Ok(())
            },
        ];
        for (i, clean) in broken.into_iter().enumerate() {
            let cleaner = started(clean);
            cleaner.rest(true);
            assert_eq!(after(cleaner, 8000.0, PIECE), [0.0; PIECE]);
            // Nothing comes out of a resting model, so its numbers can't be nonsense.
            if i < 2 {
                assert_eq!(cleaner.status(), Status::Failed);
            }
            assert_eq!(after(cleaner, 8000.0, PIECE), [0.0; PIECE], "also after it failed");
        }
        let cleaner = started(quieter);
        cleaner.rest(true);
        for _ in 0..200 {
            assert_eq!(after(cleaner, 8000.0, 160), [0.0; 160], "another sample rate");
        }
        let cleaner = started(quieter);
        cleaner.rest(true);
        let lock = cleaner.lock();
        assert_eq!(after(cleaner, 8000.0, PIECE), [0.0; PIECE], "while something changes");
        drop(lock);
    }

    #[test]
    fn a_failure_while_it_rests_is_one_after_waking() {
        let cleaner = started(|_, _| Err("no".into()));
        cleaner.rest(true);
        after(cleaner, 8000.0, PIECE);
        cleaner.rest(false);
        assert_eq!(cleaner.status(), Status::Failed);
        assert_eq!(after(cleaner, 8000.0, PIECE), [8000.0; PIECE]);
    }

    #[test]
    fn resting_does_nothing_while_it_is_off() {
        let cleaner = Cleaner::new();
        cleaner.rest(true);
        assert_eq!(after(&cleaner, 8000.0, PIECE), [8000.0; PIECE]);
    }

    #[test]
    fn resting_does_not_hide_that_it_is_too_slow() {
        let cleaner = started(|sound, cleaned| {
            // Only what comes out takes long.
            if !cleaned.is_empty() {
                thread::sleep(Duration::from_millis(12));
                return quieter(sound, cleaned);
            }
            Ok(())
        });
        // Not yet too slow.
        for _ in 0..60 {
            after(cleaner, 8000.0, PIECE);
        }
        assert_eq!(cleaner.status(), Status::Cleaning);
        cleaner.rest(true);
        for _ in 0..1000 {
            after(cleaner, 8000.0, PIECE);
        }
        cleaner.rest(false);
        for _ in 0..60 {
            after(cleaner, 8000.0, PIECE);
        }
        assert_eq!(cleaner.status(), Status::TooSlow);
    }

    #[test]
    fn gives_up_when_it_is_too_slow_for_long() {
        let cleaner = started(|sound, cleaned| {
            thread::sleep(Duration::from_millis(12));
            quieter(sound, cleaned)
        });
        after(cleaner, 8000.0, PIECE);
        assert_eq!(cleaner.status(), Status::Cleaning, "one slow piece is fine");
        for _ in 0..200 {
            after(cleaner, 8000.0, PIECE);
        }
        assert_eq!(cleaner.status(), Status::TooSlow);
        assert_eq!(after(cleaner, 8000.0, PIECE), [8000.0; PIECE]);
        assert!(cleaner.slowest() >= Duration::from_millis(12));
    }

    /// Whether the upper halves of the processor's wide registers are empty.
    #[cfg(target_arch = "x86_64")]
    fn tidy() -> bool {
        #[target_feature(enable = "avx")]
        fn all_registers() -> [[u128; 2]; 16] {
            let mut all = [[0; 2]; 16];
            // SAFETY: it writes 16 registers of 32 bytes each, which is the size of `all`.
            unsafe {
                std::arch::asm!(
                    "vmovups [{all}], ymm0",
                    "vmovups [{all} + 32], ymm1",
                    "vmovups [{all} + 64], ymm2",
                    "vmovups [{all} + 96], ymm3",
                    "vmovups [{all} + 128], ymm4",
                    "vmovups [{all} + 160], ymm5",
                    "vmovups [{all} + 192], ymm6",
                    "vmovups [{all} + 224], ymm7",
                    "vmovups [{all} + 256], ymm8",
                    "vmovups [{all} + 288], ymm9",
                    "vmovups [{all} + 320], ymm10",
                    "vmovups [{all} + 352], ymm11",
                    "vmovups [{all} + 384], ymm12",
                    "vmovups [{all} + 416], ymm13",
                    "vmovups [{all} + 448], ymm14",
                    "vmovups [{all} + 480], ymm15",
                    all = in(reg) &mut all,
                    options(nostack, preserves_flags),
                );
            }
            all
        }
        // SAFETY: the processor knows AVX, as checked right before.
        !is_x86_feature_detected!("avx")
            || unsafe { all_registers() }.iter().all(|register| register[1] == 0)
    }

    #[cfg(target_arch = "x86_64")]
    #[test]
    fn leaves_the_processor_tidy_for_webrtc() {
        let cleaner: &'static Cleaner = Box::leak(Box::new(Cleaner::new()));
        cleaner.start(|| Model::load().map_err(|e| e.to_string()));
        wait(cleaner);
        for rests in [false, true] {
            cleaner.rest(rests);
            let mut sound = [1000.0; PIECE];
            cleaner.process(&mut sound);
            assert!(tidy(), "with rests = {rests}");
        }
        assert_eq!(cleaner.status(), Status::Cleaning);
    }

    #[test]
    fn the_real_model_removes_a_hiss() {
        let cleaner: &'static Cleaner = Box::leak(Box::new(Cleaner::new()));
        cleaner.start(|| Model::load().map_err(|e| e.to_string()));
        wait(cleaner);
        assert_eq!(cleaner.status(), Status::Cleaning);
        // The same every time, and spread evenly from -1000 to 1000.
        let mut seed = 1_u32;
        let mut hiss = || {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (seed >> 16) as f32 / 65535.0 * 2000.0 - 1000.0
        };
        let mut left = 0.0;
        for _ in 0..200 {
            let mut sound: Vec<f32> = (0..PIECE).map(|_| hiss()).collect();
            cleaner.process(&mut sound);
            left = sound.iter().map(|s| s * s).sum::<f32>() / PIECE as f32;
        }
        assert!(left.sqrt() < 58.0, "20 dB quieter than 577, got {}", left.sqrt());
    }
}
