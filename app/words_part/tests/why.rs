mod program;
use program::{PROGRAM, picture, request};
use std::{io::Write, sync::atomic::{AtomicU32, Ordering}, thread, time::{Duration, Instant}};

#[test]
fn why() {
    let (next, bad, slowest) = (AtomicU32::new(0), AtomicU32::new(0), AtomicU32::new(0));
    let light = request(&picture("light"), "en");
    let small = request(&program::Grey { width: 3, height: 4, pixels: vec![200; 12] }, "en");
    let end = Instant::now() + Duration::from_secs(420);
    thread::scope(|scope| {
        for _ in 0..thread::available_parallelism().map_or(2, usize::from) {
            scope.spawn(|| {
                while Instant::now() < end {
                    let number = next.fetch_add(1, Ordering::Relaxed);
                    let begin = Instant::now();
                    let mut running = program::start(PROGRAM.as_ref());
                    let id = running.id();
                    let bytes = if number % 4 == 0 { &light } else { &small };
                    let _ = running.stdin.take().unwrap().write_all(bytes);
                    let said = running.wait_with_output().unwrap();
                    let took = begin.elapsed().as_millis() as u32;
                    slowest.fetch_max(took, Ordering::Relaxed);
                    let text = String::from_utf8_lossy(&said.stderr).into_owned();
                    if said.stdout.is_empty() || !text.is_empty() {
                        bad.fetch_add(u32::from(said.stdout.is_empty()), Ordering::Relaxed);
                        println!("FOUND number {number} id {id} took {took} ms answer {} {}", !said.stdout.is_empty(), text.trim());
                    }
                }
            });
        }
    });
    println!("FOUND {bad:?} bad of {next:?}, slowest {slowest:?} ms");
}
