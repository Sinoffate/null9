//! Hands a sound to WebRTC in pieces of 10 ms, as a microphone would.

use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::thread;
use std::time::{Duration, Instant};

use crate::sound::RATE;

/// Samples in 10 ms.
const PIECE: usize = RATE as usize / 100;
const PIECE_TIME: Duration = Duration::from_millis(10);

/// Pieces of silence after the last sound, 5 seconds. Encryption is checked on them when a
/// call has just begun, and then it costs nothing any more.
const QUIET_FOR: u32 = 500;

pub type Capture = Arc<dyn Fn(&[i16]) + Send + Sync>;

/// Plays one sound at a time.
pub struct Player {
    state: Arc<Mutex<State>>,
}

#[derive(Default)]
struct State {
    playing: Option<Playing>,
    next: Option<Playing>,
    is_ending: bool,
    /// Pieces without a sound so far.
    quiet: u32,
    is_running: bool,
}

struct Playing {
    sound: Vec<i16>,
    position: usize,
}

impl State {
    /// The next 10 ms, or `None` when it has been quiet for long enough.
    fn piece(&mut self) -> Option<[i16; PIECE]> {
        let mut piece = [0; PIECE];
        if self.playing.is_none() {
            self.playing = self.next.take();
            self.is_ending = false;
        }
        let Some(playing) = &mut self.playing else {
            self.quiet += 1;
            return (self.quiet <= QUIET_FOR).then_some(piece);
        };
        self.quiet = 0;
        let rest = &playing.sound[playing.position..];
        let length = rest.len().min(PIECE);
        piece[..length].copy_from_slice(&rest[..length]);
        playing.position += length;
        if self.is_ending {
            // Stopping at once would click.
            for (i, sample) in piece.iter_mut().enumerate() {
                *sample = (i32::from(*sample) * (PIECE - i) as i32 / PIECE as i32) as i16;
            }
        }
        if self.is_ending || playing.position == playing.sound.len() {
            self.playing = None;
        }
        Some(piece)
    }
}

impl Default for Player {
    fn default() -> Self {
        Self::new()
    }
}

impl Player {
    pub fn new() -> Self {
        Self { state: Arc::default() }
    }

    fn state(&self) -> MutexGuard<'_, State> {
        lock(&self.state)
    }

    /// Hands over silence for a while, until there is a sound.
    pub fn prepare(&self, capture: Capture) {
        let mut state = self.state();
        state.quiet = 0;
        if state.is_running {
            return;
        }
        state.is_running = true;
        let shared = self.state.clone();
        thread::spawn(move || run(&shared, &capture));
    }

    /// Plays `sound` instead of the one that plays now.
    pub fn play(&self, sound: Vec<i16>, capture: Capture) {
        {
            let mut state = self.state();
            state.next = Some(Playing { sound, position: 0 });
            state.is_ending = true;
        }
        self.prepare(capture);
    }

    pub fn stop(&self) {
        let mut state = self.state();
        state.next = None;
        state.is_ending = true;
    }

    /// How many samples have been handed over, or `None` when no sound plays.
    pub fn position(&self) -> Option<usize> {
        let state = self.state();
        if state.next.is_some() {
            return Some(0);
        }
        state.playing.as_ref().map(|playing| playing.position)
    }
}

fn lock(state: &Mutex<State>) -> MutexGuard<'_, State> {
    state.lock().unwrap_or_else(PoisonError::into_inner)
}

fn run(state: &Mutex<State>, capture: &Capture) {
    let mut due = Instant::now();
    loop {
        let piece = {
            let mut state = lock(state);
            let piece = state.piece();
            // Under the same lock, so that a sound that comes now starts this again.
            state.is_running = piece.is_some();
            piece
        };
        let Some(piece) = piece else { return };
        capture(&piece);
        due += PIECE_TIME;
        match due.checked_duration_since(Instant::now()) {
            Some(wait) => thread::sleep(wait),
            // After this computer slept, don't rush to catch up.
            None if due.elapsed() > PIECE_TIME * 10 => due = Instant::now(),
            None => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn state(sound: Vec<i16>) -> State {
        State { next: Some(Playing { sound, position: 0 }), ..State::default() }
    }

    #[test]
    fn plays_all_of_a_sound_and_then_silence_for_a_while() {
        let mut state = state(vec![7; PIECE * 2 + 5]);
        assert_eq!(state.piece().unwrap(), [7; PIECE]);
        assert_eq!(state.piece().unwrap(), [7; PIECE]);
        let last = state.piece().unwrap();
        assert_eq!(last[..5], [7; 5]);
        assert_eq!(last[5..], [0; PIECE - 5]);
        for _ in 0..QUIET_FOR {
            assert_eq!(state.piece().unwrap(), [0; PIECE]);
        }
        assert!(state.piece().is_none());
    }

    #[test]
    fn a_stopped_sound_fades_and_a_new_one_follows_in_full() {
        let mut state = state(vec![1000; PIECE * 9]);
        state.piece();
        state.is_ending = true;
        state.next = Some(Playing { sound: vec![5; PIECE], position: 0 });
        let last = state.piece().unwrap();
        assert_eq!(last[0], 1000);
        assert!(last[PIECE - 1] < 10);
        assert_eq!(state.piece().unwrap(), [5; PIECE]);
        assert_eq!(state.piece().unwrap(), [0; PIECE]);
    }

    #[test]
    fn keeps_the_pace_of_a_microphone_and_starts_again() {
        let heard = Arc::new(Mutex::new(Vec::new()));
        let capture: Capture = {
            let heard = heard.clone();
            Arc::new(move |piece| heard.lock().unwrap().extend_from_slice(piece))
        };
        let player = Player::new();
        assert_eq!(player.position(), None);
        let start = Instant::now();
        player.play(vec![3; PIECE * 30], capture.clone());
        assert!(player.position().is_some());
        while player.position().is_some() {
            thread::sleep(Duration::from_millis(1));
        }
        assert!(start.elapsed() >= Duration::from_millis(280));
        assert_eq!(heard.lock().unwrap()[..PIECE * 30], [3; PIECE * 30]);

        player.play(vec![4; PIECE * 1000], capture);
        thread::sleep(Duration::from_millis(50));
        player.stop();
        thread::sleep(Duration::from_millis(50));
        assert_eq!(player.position(), None);
        assert!(heard.lock().unwrap().contains(&4));
    }
}
