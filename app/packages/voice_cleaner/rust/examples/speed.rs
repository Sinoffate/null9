#[allow(dead_code)]
#[path = "../src/model.rs"]
mod model;

use std::time::Instant;

use model::{Model, PIECE};

/// Twenty seconds of noise that swells and falls like speech.
fn main() {
    let mut seed = 1u32;
    let sound: Vec<f32> = (0..48_000 * 20)
        .map(|n| {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            let noise = (seed >> 8) as f32 / 8_388_608.0 - 1.0;
            let time = n as f32 / 48_000.0;
            let voice = (time * 150.0 * 6.283).sin() * (time * 3.0 * 6.283).sin().max(0.0);
            noise * 0.02 + voice * 0.2
        })
        .collect();
    let started = Instant::now();
    let mut model = Model::load().unwrap();
    let load = started.elapsed().as_millis();
    let mut cleaned = [0.0; PIECE];
    let mut out = Vec::new();
    let mut times = Vec::new();
    for piece in sound.chunks_exact(PIECE) {
        let started = Instant::now();
        model.clean(piece, &mut cleaned).unwrap();
        times.push(started.elapsed().as_secs_f64() * 1000.0);
        for x in cleaned {
            out.extend_from_slice(&x.to_le_bytes());
        }
    }
    std::fs::write(std::env::args().nth(1).unwrap(), out).unwrap();
    times.sort_by(f64::total_cmp);
    println!(
        "mean {:.3} ms, middle {:.3} ms, slowest hundredth {:.3} ms, load {load} ms, {} ms a piece",
        times.iter().sum::<f64>() / times.len() as f64,
        times[times.len() / 2],
        times[times.len() * 99 / 100],
        PIECE as f64 / 48.0
    );
}
