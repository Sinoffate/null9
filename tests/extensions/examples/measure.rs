//! Measures what a run costs. The README has the results.
//!
//! `cargo run --release --example measure`

use std::{
    env,
    time::{Duration, Instant},
};

use extension_trial::launch::{Given, Launcher};

const RUNS: usize = 200;

fn main() {
    let ending = env::consts::EXE_SUFFIX;
    let example = env::current_exe().unwrap();
    let release = example.parent().and_then(|folder| folder.parent()).unwrap();
    let program = release.join(format!("null9-extension{ending}"));
    let size = program.metadata().expect("build it first, with cargo build --release").len();
    println!("size of the program: {} KB", size / 1000);
    let launcher = Launcher::new(&program);

    let shout = wat::parse_str(include_str!("../tests/shout.wat")).unwrap();
    println!("size of the add-on: {} bytes", shout.len());
    let short = "a".repeat(200);
    let given = Given { typed: Some(&short), message: None };
    report("reading the rights", || drop(launcher.look(&shout).unwrap()));
    report("a run with 200 letters", || drop(launcher.run(&shout, given).unwrap()));

    // 7 steps for each turn.
    let count = wat::parse_str(
        r#"(module (memory (export "memory") 1) (func (export "run") (local i32)
            (loop (br_if 0 (i32.lt_u
                (local.tee 0 (i32.add (local.get 0) (i32.const 1)))
                (i32.const 50000000))))))"#,
    )
    .unwrap();
    let start = Instant::now();
    launcher.run(&count, Given::default()).unwrap();
    println!("50 million turns of a small loop: {:?}", start.elapsed());

    let endless = wat::parse_str(
        r#"(module (memory (export "memory") 1) (func (export "run") (loop (br 0))))"#,
    )
    .unwrap();
    let start = Instant::now();
    launcher.run(&endless, Given::default()).unwrap_err();
    println!("an endless loop is stopped after: {:?}", start.elapsed());
}

fn report(what: &str, run: impl Fn()) {
    let mut times: Vec<Duration> = (0..RUNS)
        .map(|_| {
            let start = Instant::now();
            run();
            start.elapsed()
        })
        .collect();
    times.sort();
    println!("{what}: middle {:?}, slowest {:?}", times[RUNS / 2], times[RUNS - 1]);
}
