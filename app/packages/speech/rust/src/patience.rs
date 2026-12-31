//! Waits only so long for work in a library that sometimes never comes back.
#![cfg_attr(not(windows), allow(dead_code))]

use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::mpsc;
use std::thread;
use std::time::Duration;

use crate::Failure;

/// What hangs can't be ended, so its thread stays. More than this many are not begun.
const MOST: usize = 8;
static RUNNING: AtomicUsize = AtomicUsize::new(0);

struct Place;

impl Place {
    fn take() -> Option<Self> {
        let place = Self;
        (RUNNING.fetch_add(1, Ordering::Relaxed) < MOST).then_some(place)
    }
}

impl Drop for Place {
    fn drop(&mut self) {
        RUNNING.fetch_sub(1, Ordering::Relaxed);
    }
}

/// Does `work` on a thread of its own. None if it takes longer than `limit`, or if it panics.
pub(crate) fn within<T: Send + 'static>(
    limit: Duration,
    work: impl FnOnce() -> Result<T, Failure> + Send + 'static,
) -> Option<Result<T, Failure>> {
    let place = Place::take()?;
    let (tell, answer) = mpsc::sync_channel(1);
    thread::Builder::new()
        .name("speech".into())
        .spawn(move || {
            let _place = place;
            // Nobody may be waiting any more.
            let _ = tell.send(work());
        })
        .ok()?;
    answer.recv_timeout(limit).ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    /// One test, because all share the places.
    #[test]
    fn gives_up_and_lets_others_go_on() {
        let short = Duration::from_millis(20);
        let long = Duration::from_secs(20);
        assert!(matches!(within(long, || Ok(7)), Some(Ok(7))));
        assert!(matches!(within(long, || Err::<(), _>(Failure::Other)), Some(Err(_))));

        let (release, held) = mpsc::channel::<()>();
        let held = std::sync::Arc::new(std::sync::Mutex::new(held));
        let hang = || {
            let held = held.clone();
            within(short, move || {
                let _ = held.lock().map(|held| held.recv());
                Ok(())
            })
        };
        assert!(hang().is_none());
        assert!(matches!(within(long, || Ok(8)), Some(Ok(8))));
        // Those that hang don't pile up.
        for _ in 0..MOST + 2 {
            assert!(hang().is_none());
        }
        assert!(RUNNING.load(Ordering::Relaxed) <= MOST);
        assert!(within(long, || Ok(9)).is_none());

        drop(release);
        let mut tries = 0;
        while !matches!(within(long, || Ok(10)), Some(Ok(10))) {
            tries += 1;
            assert!(tries < 1000);
            thread::sleep(Duration::from_millis(10));
        }
    }
}
