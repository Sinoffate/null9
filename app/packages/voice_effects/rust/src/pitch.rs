use crate::filter::Filter;

/// About 85 ms. A power of two, so that places wrap around cheaply.
const KEPT: usize = 4096;
/// What it looks for a wave with: two places in a sound with only low tones, compared at so
/// many points per second.
const POINTS: usize = 6000;
/// Room for the longest wave at the highest rate.
const MOST_ROUGH: usize = 128;
/// The curve between samples needs two newer ones.
const CLOSEST: f32 = 2.0;
/// Two places in the sound that are this alike can be joined without a click.
const ALIKE: f32 = 0.85;

/// Makes a voice higher or lower by playing it faster or slower. Whenever it gets too close
/// to the newest sound, or a whole wave behind, it jumps by one wave of the voice. So it
/// only ever waits for about one wave, and not for a fixed window.
pub struct Pitch {
    /// One wave of the highest and the lowest voice it looks for: 400 and 71 Hz.
    shortest: usize,
    longest: usize,
    fade_length: usize,
    /// How much sound it compares to find a wave, and how finely at first.
    compared: usize,
    step: usize,
    speed: f32,
    /// Without it, high tones that no longer fit would come back as wrong ones.
    too_high: [Filter; 2],
    sound: Box<[f32; KEPT]>,
    /// The same sound with only the tones that show the length of a wave.
    waves: Box<[f32; KEPT]>,
    only_waves: Filter,
    newest: usize,
    /// How far behind the newest sound it plays, in samples.
    behind: f32,
    look_at: f32,
    fade: Option<Fade>,
}

struct Fade {
    old: f32,
    alike: f32,
    done: usize,
}

impl Pitch {
    /// `speed` is 2 for an octave higher, and 0.5 for an octave lower.
    pub fn new(rate: usize, speed: f32) -> Self {
        assert!((0.5..=2.0).contains(&speed));
        let highest = 0.45 * rate as f32 / speed.max(1.0);
        let fade_length = rate / 200;
        Self {
            shortest: rate / 400,
            longest: rate * 14 / 1000,
            fade_length,
            compared: rate / 100,
            step: rate / POINTS,
            speed,
            too_high: [Filter::low_pass(rate, highest); 2],
            sound: Box::new([0.0; KEPT]),
            waves: Box::new([0.0; KEPT]),
            only_waves: Filter::low_pass(rate, 900.0),
            newest: 0,
            behind: CLOSEST + fade_length as f32 + 1.0,
            look_at: 0.0,
            fade: None,
        }
    }

    /// How late the sound is right now, in samples.
    pub fn behind(&self) -> f32 {
        self.behind
    }

    pub fn next(&mut self, x: f32) -> f32 {
        self.newest = (self.newest + 1) % KEPT;
        self.waves[self.newest] = self.only_waves.next(x);
        self.sound[self.newest] =
            if self.speed > 1.0 { self.too_high.iter_mut().fold(x, |x, f| f.next(x)) } else { x };

        self.behind += 1.0 - self.speed;
        if self.fade.is_none() {
            self.jump_if_needed();
        }
        let new = self.at(self.behind);
        let Some(fade) = &mut self.fade else { return new };
        fade.old += 1.0 - self.speed;
        fade.done += 1;
        let (old, alike, done) = (fade.old, fade.alike, fade.done);
        if done == self.fade_length {
            self.fade = None;
        }
        let a = done as f32 / self.fade_length as f32;
        let b = 1.0 - a;
        // Two sounds that are not alike would be quieter halfway through.
        (new * a + self.at(old) * b) / (a * a + b * b + 2.0 * a * b * alike).sqrt()
    }

    fn jump_if_needed(&mut self) {
        if self.speed > 1.0 {
            // The old place goes on moving closer while it fades out, and so does the new one.
            let closer = self.fade_length as f32 * (self.speed - 1.0) + 1.0;
            if self.behind < CLOSEST + closer {
                let shortest = self.shortest.max(closer.ceil() as usize);
                let (wave, alike) = self.find_wave(shortest, self.longest, 1);
                self.jump(self.behind + wave as f32, alike);
            }
        } else if self.behind >= self.look_at {
            let room = (self.behind - CLOSEST) as usize;
            if room < self.shortest {
                return;
            }
            let (wave, alike) = self.find_wave(self.shortest, room.min(self.longest), -1);
            if alike >= ALIKE || room >= self.longest {
                self.look_at = 0.0;
                self.jump(self.behind - wave as f32, alike);
            } else {
                self.look_at = self.behind + self.step as f32;
            }
        }
    }

    fn jump(&mut self, to: f32, alike: f32) {
        self.fade = Some(Fade { old: self.behind, alike: alike.max(0.0), done: 0 });
        self.behind = to;
    }

    /// The shortest distance at which the sound is nearly as much alike as it gets anywhere,
    /// looking at older sound (1) or newer (-1).
    fn find_wave(&self, shortest: usize, longest: usize, side: isize) -> (usize, f32) {
        let here = self.behind as isize;
        let alike = |wave: usize| self.alike(here, here + side * wave as isize);
        let mut best = (shortest, -1.0);
        let mut rough = [0.0; MOST_ROUGH];
        let places = || (shortest..=longest).step_by(self.step);
        for (value, wave) in rough.iter_mut().zip(places()) {
            *value = alike(wave);
            if *value > best.1 {
                best = (wave, *value);
            }
        }
        // Two waves are as much alike as one, but take twice as long.
        let enough = best.1 * 0.93;
        if let Some(i) = rough.iter().zip(places()).position(|(value, _)| *value >= enough) {
            let count = places().count();
            let mut i = i;
            while i + 1 < count && rough[i + 1] > rough[i] {
                i += 1;
            }
            best = (shortest + i * self.step, rough[i]);
        }
        for wave in best.0.saturating_sub(self.step - 1).max(shortest)
            ..=(best.0 + self.step - 1).min(longest)
        {
            let value = alike(wave);
            if value > best.1 {
                best = (wave, value);
            }
        }
        best
    }

    /// From -1 to 1, for the sound that leads up to two places.
    fn alike(&self, one: isize, other: isize) -> f32 {
        let (mut both, mut first, mut second) = (0.0, 1e-9, 1e-9);
        for back in (0..self.compared as isize).step_by(self.step) {
            let a = self.waves[self.place(one + back)];
            let b = self.waves[self.place(other + back)];
            both += a * b;
            first += a * a;
            second += b * b;
        }
        both / (first * second).sqrt()
    }

    fn place(&self, behind: isize) -> usize {
        debug_assert!((0..KEPT as isize).contains(&behind), "{behind}");
        (self.newest + KEPT - behind as usize) % KEPT
    }

    /// The sound between samples, on a curve through the four around it.
    fn at(&self, behind: f32) -> f32 {
        let whole = behind.ceil();
        let t = whole - behind;
        let whole = whole as isize;
        let [p, q, r, s] = [1, 0, -1, -2].map(|i| self.sound[self.place(whole + i)]);
        q + 0.5 * t * (r - p + t * (2.0 * p - 5.0 * q + 4.0 * r - s + t * (3.0 * (q - r) + s - p)))
    }
}
