//! Plays a made-up game next to a camera with the effect, and counts what the game loses.
//!
//! The game keeps the processor busy the way games do: each of its pictures needs work on
//! several threads, and is done when the last of them is. It draws nothing.

use std::hint::black_box;
use std::process::Command;
use std::sync::Barrier;
use std::sync::atomic::{AtomicBool, Ordering};
use std::thread;
use std::time::{Duration, Instant};

use blur::effect::{Effect, Instead, Picture, Turn};
use blur::model::Kind;
use blur::shared::{Background, Choice, Out};

const SECONDS: u64 = 5;
const ROUNDS: usize = 3;
/// What one picture of the game takes on each thread, when nothing else runs.
const WORK: Duration = Duration::from_micros(10_500);

fn work(rounds: u64) {
    let mut number = 1_u64;
    for _ in 0..rounds {
        number = black_box(number.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1));
    }
}

/// How many rounds of work fit into [`WORK`].
fn rounds() -> u64 {
    let fastest = (0..20)
        .map(|_| {
            let start = Instant::now();
            work(1_000_000);
            start.elapsed()
        })
        .min()
        .expect("there are 20");
    (1e6 * WORK.as_secs_f64() / fastest.as_secs_f64()) as u64
}

/// Runs in a process of its own. Prints how many pictures it made, and how many came too late.
pub fn game(rounds: u64, threads: usize, is_limited: bool) {
    let (start, end) = (Barrier::new(threads), Barrier::new(threads));
    let stops = AtomicBool::new(false);
    thread::scope(|scope| {
        for _ in 1..threads {
            scope.spawn(|| {
                loop {
                    start.wait();
                    if stops.load(Ordering::Acquire) {
                        return;
                    }
                    work(rounds);
                    end.wait();
                }
            });
        }
        let each = Duration::from_secs(1) / 60;
        let (began, mut next) = (Instant::now(), Instant::now() + each);
        let (mut made, mut late) = (0, 0);
        while began.elapsed() < Duration::from_secs(SECONDS) {
            start.wait();
            work(rounds);
            end.wait();
            made += 1;
            if !is_limited {
                continue;
            }
            let now = Instant::now();
            if now > next {
                late += 1;
                // As on a real screen, it goes on with the next picture that it can reach.
                while next < now {
                    next += each;
                }
            }
            thread::sleep(next - now.min(next));
            next += each;
        }
        stops.store(true, Ordering::Release);
        start.wait();
        println!("{made} {late}");
    });
}

/// Lets everything else on the computer go first, from now on and for this thread only.
fn step_back() {
    #[cfg(unix)]
    {
        unsafe extern "C" {
            fn nice(step: i32) -> i32;
        }
        // SAFETY: it only takes a number, and on Linux it changes this thread alone.
        unsafe { nice(10) };
    }
    #[cfg(windows)]
    {
        #[link(name = "kernel32")]
        unsafe extern "system" {
            fn GetCurrentThread() -> isize;
            fn SetThreadPriority(thread: isize, priority: i32) -> i32;
        }
        // SAFETY: the first gives a name for this thread that is always right. -2 is "lowest".
        unsafe { SetThreadPriority(GetCurrentThread(), -2) };
    }
}

#[derive(Clone, Copy)]
struct Camera {
    lines: usize,
    a_second: u32,
    steps_back: bool,
    /// With the guard of the app, which steps back by itself and leaves out pictures.
    as_in_app: bool,
}

/// Changes pictures at the speed of a camera until `stops`, and gives how long each took.
fn film(camera: Camera, stops: &AtomicBool) -> Vec<Duration> {
    if camera.steps_back {
        step_back();
    }
    let (width, height) = (camera.lines * 16 / 9 / 2 * 2, camera.lines);
    let load = || Effect::load(Kind::Wide);
    let mut effect = load().expect("the model is part of the program");
    let app = camera.as_in_app.then(|| Background::new(Choice::Change(Instead::Blur), load));
    let dots: Vec<u8> = (0..Picture::length(width, height)).map(|at| (at * 31 / 7) as u8).collect();
    let picture = Picture::packed(width, height, &dots);
    let mut out = vec![0; dots.len()];
    let mut all = Vec::new();
    let mut next = Instant::now();
    while !stops.load(Ordering::Acquire) {
        let start = Instant::now();
        let is_shown = match &app {
            Some(app) => app.picture(&picture, &mut out) == Out::Changed,
            None => effect.run(&picture, Turn::None, Instead::Blur, &mut out).is_ok(),
        };
        if is_shown {
            all.push(start.elapsed());
        }
        next = (next + Duration::from_secs(1) / camera.a_second).max(Instant::now());
        thread::sleep(next.saturating_duration_since(Instant::now()));
    }
    all.sort();
    all
}

/// Plays a camera for some minutes, as a call would, and says each minute how it goes. A phone
/// that gets hot becomes slower.
pub fn hold(lines: usize, a_second: u32, minutes: u32) {
    let camera = Camera { lines, a_second, steps_back: false, as_in_app: false };
    for minute in 1..=minutes {
        let stops = AtomicBool::new(false);
        let times = thread::scope(|scope| {
            let film = scope.spawn(|| film(camera, &stops));
            thread::sleep(Duration::from_secs(60));
            stops.store(true, Ordering::Release);
            film.join().expect("it runs")
        });
        let at = |part: usize| times[times.len() * part / 100].as_secs_f64() * 1000.0;
        println!(
            "minute {minute}: {} pictures, middle {:.1} ms, 95 % {:.1} ms",
            times.len(),
            at(50),
            at(95)
        );
    }
}

pub fn beside() {
    let rounds = rounds().to_string();
    let cores = thread::available_parallelism().expect("it is known").get();
    let play = |threads: usize, limit: &str| -> (f64, f64) {
        let program = std::env::current_exe().expect("it runs");
        let threads = threads.to_string();
        let said = Command::new(program).args(["game", &rounds, &threads, limit]).output();
        let said = String::from_utf8(said.expect("it starts").stdout).expect("two numbers");
        let mut numbers = said.split_whitespace().map(|number| number.parse().expect("a number"));
        (numbers.next().expect("one"), numbers.next().expect("another"))
    };
    let usual = Camera { lines: 720, a_second: 30, steps_back: false, as_in_app: false };
    let cameras = [
        None,
        Some(Camera { lines: 360, ..usual }),
        Some(usual),
        Some(Camera { lines: 1080, ..usual }),
        Some(Camera { steps_back: true, ..usual }),
        Some(Camera { steps_back: true, a_second: 15, ..usual }),
        Some(Camera { as_in_app: true, ..usual }),
    ];
    // The rounds take turns, so that a busy minute of the machine hits all of them.
    let mut results = vec![<[Vec<f64>; 5]>::default(); cameras.len()];
    for _ in 0..ROUNDS {
        for (camera, [some, all, free, made, took]) in cameras.iter().zip(&mut results) {
            let stops = AtomicBool::new(false);
            thread::scope(|scope| {
                let start = Instant::now();
                let film = camera.map(|camera| {
                    let stops = &stops;
                    scope.spawn(move || film(camera, stops))
                });
                for (late, threads) in [(some, cores - 1), (all, cores)] {
                    let (made, missed) = play(threads, "60");
                    late.push(missed / made * 100.0);
                }
                free.push(play(cores, "none").0 / SECONDS as f64);
                stops.store(true, Ordering::Release);
                if let Some(film) = film {
                    let times = film.join().expect("it runs");
                    made.push(times.len() as f64 / start.elapsed().as_secs_f64());
                    let slow = times.get(times.len() * 95 / 100).copied();
                    took.push(slow.unwrap_or_default().as_secs_f64() * 1000.0);
                }
            });
        }
    }
    let middle = |numbers: &mut Vec<f64>| {
        numbers.sort_by(f64::total_cmp);
        numbers.get(numbers.len() / 2).copied().unwrap_or_default()
    };
    println!("Late pictures of a game at 60 a second, pictures of one without a limit, and how");
    println!("many pictures a second the camera really gave, with the time that 95 of 100 took.\n");
    println!("| Camera | Game on {} threads | On all {cores} | No limit | Camera |", cores - 1);
    println!("| --- | --- | --- | --- | --- |");
    let alone = middle(&mut results[0][2]);
    for (camera, [some, all, free, made, took]) in cameras.iter().zip(&mut results) {
        let name = camera.map_or("None".into(), |camera| {
            let way = match camera {
                Camera { as_in_app: true, .. } => ", as in the app",
                Camera { steps_back: true, .. } => ", steps back",
                _ => "",
            };
            format!("{} lines, {} a second{way}", camera.lines, camera.a_second)
        });
        println!(
            "| {name} | {:.1} % late | {:.1} % late | {:+.1} % | {:.0} a second, {:.0} ms |",
            middle(some),
            middle(all),
            (middle(free) / alone - 1.0) * 100.0,
            middle(made),
            middle(took),
        );
    }
}
