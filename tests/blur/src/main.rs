//! Measures the effect, or runs it on pictures for `score/`.

mod beside;

use std::io::{ErrorKind, Read, Write, stdin, stdout};
use std::time::{Duration, Instant};

use blur::effect::{Effect, Instead, Picture, Turn};
use blur::model::{Kind, Model};

const GRAY: [u8; 3] = [90, 128, 128];

fn main() {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    let arguments: Vec<&str> = arguments.iter().map(String::as_str).collect();
    match arguments[..] {
        ["measure"] => measure(),
        ["beside"] => beside::beside(),
        ["hold", lines, a_second, minutes] => {
            let number = |text: &str| text.parse::<u32>().expect("a number");
            beside::hold(number(lines) as usize, number(a_second), number(minutes));
        }
        // Only for "beside", which starts it.
        ["game", rounds, threads, limit] => {
            let threads = threads.parse().expect("a number");
            beside::game(rounds.parse().expect("a number"), threads, limit == "60");
        }
        ["play", kind, what, width, height] => {
            let size = (width.parse().expect("a width"), height.parse().expect("a height"));
            play(kind_from(kind), what, size);
        }
        _ => {
            eprintln!(
                "blur-trial measure\n\
                 blur-trial beside\n\
                 blur-trial hold <lines> <pictures a second> <minutes>\n\
                 blur-trial play <square|wide> <blur|color|mask> <width> <height>\n\n\
                 play takes I420 pictures from standard input and writes the changed ones, or\n\
                 how much of each dot is kept."
            );
            std::process::exit(2);
        }
    }
}

fn kind_from(name: &str) -> Kind {
    match name {
        "square" => Kind::Square,
        "wide" => Kind::Wide,
        _ => panic!("{name} is no model"),
    }
}

fn play(kind: Kind, what: &str, (width, height): (usize, usize)) {
    let mut effect = Effect::load(kind).expect("the model is part of the program");
    let mut dots = vec![0; Picture::length(width, height)];
    let mut out = vec![0; if what == "mask" { width * height } else { dots.len() }];
    let (mut from, mut to) = (stdin().lock(), stdout().lock());
    loop {
        match from.read_exact(&mut dots) {
            Ok(()) => {}
            Err(error) if error.kind() == ErrorKind::UnexpectedEof => break,
            Err(error) => panic!("{error}"),
        }
        let picture = Picture::packed(width, height, &dots);
        match what {
            "blur" => effect.run(&picture, Turn::None, Instead::Blur, &mut out),
            "color" => effect.run(&picture, Turn::None, Instead::Color(GRAY), &mut out),
            "mask" => effect.mask(&picture, Turn::None, &mut out),
            _ => panic!("{what} is not one of the three"),
        }
        .expect("the effect runs");
        to.write_all(&out).expect("somebody reads this");
    }
}

/// The middle one, and the one that 95 of 100 stay below.
fn times(mut run: impl FnMut()) -> (Duration, Duration) {
    (0..10).for_each(|_| run());
    let mut all: Vec<Duration> = (0..200)
        .map(|_| {
            let start = Instant::now();
            run();
            start.elapsed()
        })
        .collect();
    all.sort();
    (all[100], all[190])
}

fn measure() {
    let ms = |time: Duration| time.as_secs_f64() * 1000.0;
    println!("{:<8} {:>12} {:>9} {:>9}", "model", "picture", "middle", "95 %");
    for kind in [Kind::Wide, Kind::Square] {
        let start = Instant::now();
        let mut model = Model::load(kind).expect("the model is part of the program");
        let loaded = ms(start.elapsed());
        let (width, height) = kind.size();
        let (picture, mut person) = (vec![0.5; width * height * 3], vec![0.0; width * height]);
        let (middle, most) = times(|| model.find(&picture, &mut person).expect("it runs"));
        let kind_name = format!("{kind:?}").to_lowercase();
        println!("{kind_name:<8} {:>12} {:>6.1} ms {:>6.1} ms", "model only", ms(middle), ms(most));
        let mut effect = Effect::load(kind).expect("the model is part of the program");
        for (width, height) in [(640, 360), (1280, 720), (1920, 1080)] {
            let dots: Vec<u8> =
                (0..Picture::length(width, height)).map(|at| (at * 31 / 7) as u8).collect();
            let mut out = vec![0; dots.len()];
            let picture = Picture::packed(width, height, &dots);
            let (middle, most) = times(|| {
                effect.run(&picture, Turn::None, Instead::Blur, &mut out).expect("it runs");
            });
            let size = format!("{width}x{height}");
            println!("{kind_name:<8} {size:>12} {:>6.1} ms {:>6.1} ms", ms(middle), ms(most));
        }
        println!("{kind_name:<8} {:>12} {loaded:>6.0} ms", "loading");
    }
}
