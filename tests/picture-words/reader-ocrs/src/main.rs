//! Reads the words in grey pictures with ocrs, for the trial. Usage:
//! `reader-ocrs [--tiles] [--scale 2] [--limit ms] [--ticks] <folder with models> <picture.pgm>...`
//! Prints one line of JSON for each picture, and one for the whole run.

use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

use ocrs::{ImageSource, OcrEngine, OcrEngineParams};
use rten_imageproc::{RetrievalMode, RotatedRect, find_contours, min_area_rect, simplify_polygon};
use rten_tensor::NdTensor;
use rten_tensor::prelude::*;

type Failure = Box<dyn std::error::Error + Send + Sync>;

/// What the model for finding words takes at once. ocrs shrinks anything larger to this.
const TILE: (usize, usize) = (800, 600);
const OVERLAP: usize = 80;

struct Picture {
    width: usize,
    height: usize,
    grey: Vec<u8>,
}

/// Reads a grey picture ("P5"). Wrong sizes are refused before anything else sees them.
fn open(path: &str) -> Result<Picture, Failure> {
    let bytes = std::fs::read(path)?;
    let mut at = 0;
    let mut word = || {
        let start = at;
        while bytes.get(at).is_some_and(|b| !b.is_ascii_whitespace()) {
            at += 1;
        }
        at += 1;
        std::str::from_utf8(bytes.get(start..at - 1).unwrap_or_default()).unwrap_or_default()
    };
    if word() != "P5" {
        return Err("not a grey picture".into());
    }
    let (width, height): (usize, usize) = (word().parse()?, word().parse()?);
    if word() != "255" || width == 0 || height == 0 || width > 16384 || height > 16384 {
        return Err("a size or depth we don't read".into());
    }
    let grey = bytes.get(at..at + width * height).ok_or("the picture is cut short")?.to_vec();
    Ok(Picture { width, height, grey })
}

/// Makes a picture larger, straight between the pixels.
fn enlarge(from: Picture, scale: f32) -> Picture {
    if scale == 1.0 {
        return from;
    }
    let (width, height) = ((from.width as f32 * scale) as usize, (from.height as f32 * scale) as usize);
    let mut grey = Vec::with_capacity(width * height);
    for y in 0..height {
        let fy = ((y as f32 + 0.5) / scale - 0.5).clamp(0.0, (from.height - 1) as f32);
        let (y0, y1) = (fy as usize, (fy as usize + 1).min(from.height - 1));
        for x in 0..width {
            let fx = ((x as f32 + 0.5) / scale - 0.5).clamp(0.0, (from.width - 1) as f32);
            let (x0, x1) = (fx as usize, (fx as usize + 1).min(from.width - 1));
            let at = |x: usize, y: usize| f32::from(from.grey[y * from.width + x]);
            let (dx, dy) = (fx.fract(), fy.fract());
            let top = at(x0, y0) * (1.0 - dx) + at(x1, y0) * dx;
            let low = at(x0, y1) * (1.0 - dx) + at(x1, y1) * dx;
            grey.push((top * (1.0 - dy) + low * dy).round() as u8);
        }
    }
    Picture { width, height, grey }
}

fn starts(length: usize, tile: usize) -> Vec<usize> {
    let mut all = vec![0];
    while all[all.len() - 1] + tile < length {
        all.push((all[all.len() - 1] + tile - OVERLAP).min(length - tile));
    }
    all
}

/// Looks for words in pieces of the size the model takes, so that small letters stay readable.
fn find_in_tiles(engine: &OcrEngine, picture: &Picture) -> Result<Vec<RotatedRect>, Failure> {
    let mut mask = NdTensor::<bool, 2>::full([picture.height, picture.width], false);
    for top in starts(picture.height, TILE.1) {
        for left in starts(picture.width, TILE.0) {
            let (w, h) = (TILE.0.min(picture.width - left), TILE.1.min(picture.height - top));
            let mut piece = Vec::with_capacity(w * h);
            for y in top..top + h {
                piece.extend_from_slice(&picture.grey[y * picture.width + left..][..w]);
            }
            let input = engine.prepare_input(ImageSource::from_bytes(&piece, (w as u32, h as u32))?)?;
            let text = engine.detect_text_pixels(&input)?;
            for y in 0..h {
                for x in 0..w {
                    if text[[y, x]] > engine.detection_threshold() {
                        mask[[top + y, left + x]] = true;
                    }
                }
            }
        }
    }
    // The same steps as ocrs's own, which it keeps to itself.
    Ok(find_contours(mask.view(), RetrievalMode::External)
        .iter()
        .filter_map(|line| {
            let points: Vec<_> = simplify_polygon(&line.iter().map(|p| p.to_f32()).collect::<Vec<_>>(), 2.0);
            let rect = min_area_rect(&points)?;
            Some(RotatedRect::new(rect.center(), rect.up_axis(), rect.width() + 6.0, rect.height() + 6.0))
        })
        .filter(|rect| rect.area() >= 100.0)
        .collect())
}

fn read(engine: &OcrEngine, picture: &Picture, tiles: bool, limit: Duration) -> Result<(String, bool), Failure> {
    let begin = Instant::now();
    let size = (picture.width as u32, picture.height as u32);
    let input = engine.prepare_input(ImageSource::from_bytes(&picture.grey, size)?)?;
    let words = if tiles { find_in_tiles(engine, picture)? } else { engine.detect_words(&input)? };
    let lines = engine.find_text_lines(&input, &words);
    let mut text = String::new();
    // ocrs can't be stopped half way, so we hand it a few lines at a time.
    let step = if limit == Duration::MAX { lines.len().max(1) } else { 16 };
    for some in lines.chunks(step) {
        if begin.elapsed() > limit {
            return Ok((text, true));
        }
        for line in engine.recognize_text(&input, some)?.into_iter().flatten() {
            text.push_str(&line.to_string());
            text.push('\n');
        }
    }
    Ok((text, false))
}

fn json(text: &str) -> String {
    let mut out = String::from("\"");
    for c in text.chars() {
        match c {
            '"' | '\\' => out.extend(['\\', c]),
            c if c < ' ' => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out + "\""
}

fn work(options: Options) -> Result<(), Failure> {
    let begin = Instant::now();
    let folder = Path::new(&options.models);
    let engine = OcrEngine::new(OcrEngineParams {
        detection_model: Some(rten::Model::load_file(folder.join("text-detection.onnx"))?),
        recognition_model: Some(rten::Model::load_file(folder.join("text-recognition.onnx"))?),
        ..Default::default()
    })?;
    println!("{{\"loaded_ms\":{}}}", begin.elapsed().as_millis());
    for file in &options.files {
        let begin = Instant::now();
        let result = open(file)
            .map(|p| enlarge(p, options.scale))
            .and_then(|p| read(&engine, &p, options.tiles, options.limit));
        let ms = begin.elapsed().as_millis();
        match result {
            Ok((text, cut)) => println!("{{\"file\":{},\"ms\":{ms},\"cut\":{cut},\"text\":{}}}", json(file), json(&text)),
            Err(e) => println!("{{\"file\":{},\"ms\":{ms},\"error\":{}}}", json(file), json(&e.to_string())),
        }
    }
    Ok(())
}

/// The most memory this program ever had, as the system counts it.
#[cfg(not(windows))]
fn peak_kb() -> usize {
    let status = std::fs::read_to_string("/proc/self/status").unwrap_or_default();
    let line = status.lines().find_map(|l| l.strip_prefix("VmHWM:")).unwrap_or_default();
    line.trim().trim_end_matches(" kB").parse().unwrap_or(0)
}

#[cfg(windows)]
fn peak_kb() -> usize {
    #[repr(C)]
    #[derive(Default)]
    struct Counters {
        size: u32,
        faults: u32,
        peak: usize,
        others: [usize; 7],
    }
    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn GetCurrentProcess() -> isize;
        fn K32GetProcessMemoryInfo(process: isize, counters: *mut Counters, size: u32) -> i32;
    }
    let mut counters = Counters { size: size_of::<Counters>() as u32, ..Default::default() };
    // SAFETY: the structure has the layout Windows documents, and its size goes with it.
    unsafe { K32GetProcessMemoryInfo(GetCurrentProcess(), &mut counters, counters.size) };
    counters.peak / 1024
}

struct Options {
    tiles: bool,
    ticks: bool,
    scale: f32,
    limit: Duration,
    models: String,
    files: Vec<String>,
}

fn main() -> Result<(), Failure> {
    let mut args = std::env::args().skip(1).peekable();
    let (mut tiles, mut ticks, mut scale, mut limit) = (false, false, 1.0, Duration::MAX);
    while let Some(option) = args.next_if(|a| a.starts_with("--")) {
        match option.as_str() {
            "--tiles" => tiles = true,
            "--ticks" => ticks = true,
            "--scale" => scale = args.next().ok_or("--scale needs a number")?.parse()?,
            "--limit" => limit = Duration::from_millis(args.next().ok_or("--limit needs a number")?.parse()?),
            _ => return Err("unknown option".into()),
        }
    }
    let models = args.next().ok_or("name the folder with the models")?;
    let options = Options { tiles, ticks, scale, limit, models, files: args.collect() };
    let ticks = options.ticks;
    static DONE: AtomicBool = AtomicBool::new(false);
    let worker = std::thread::spawn(move || {
        let result = work(options);
        DONE.store(true, Ordering::Release);
        result
    });
    // Stands in for an app that draws 60 pictures a second while the other thread reads.
    let (mut worst, mut late, mut all) = (Duration::ZERO, 0, 0);
    while ticks && !DONE.load(Ordering::Acquire) {
        let begin = Instant::now();
        std::thread::sleep(Duration::from_millis(16));
        let over = begin.elapsed().saturating_sub(Duration::from_millis(16));
        worst = worst.max(over);
        late += u32::from(over > Duration::from_millis(8));
        all += 1;
    }
    worker.join().map_err(|_| "reading broke off")??;
    println!("{{\"ticks\":{all},\"late\":{late},\"worst_ms\":{},\"peak_kb\":{}}}", worst.as_millis(), peak_kb());
    Ok(())
}
