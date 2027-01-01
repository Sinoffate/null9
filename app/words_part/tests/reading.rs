//! The whole program, with good pictures and bad ones.

mod program;

use std::{
    io::Write,
    path::Path,
    sync::atomic::{AtomicU32, Ordering},
    thread,
    time::{Duration, Instant},
};

use program::{Grey, PROGRAM, picture, read, request, send, start};
use words_part::{LONGEST_SIDE, MOST_PIXELS};

/// The three seconds of the locked half, and some for a busy computer to start and end it.
const LONGEST: Duration = Duration::from_secs(5);

#[test]
fn it_reads_dark_and_light_pictures() {
    let right = "Raid starts tonight at 20:30\nBring healing potions and a torch\n\
                 error 4071: connection refused";
    assert_eq!(read("light", "en-US").unwrap(), right);
    assert_eq!(read("dark", "").unwrap(), right);
}

#[test]
fn it_reads_the_language_of_the_system_too() {
    let german = read("german", "de_DE.UTF-8").unwrap();
    for word in ["größere", "Übung", "Anfänger", "Türme"] {
        assert!(german.contains(word), "{german}");
    }
    // English is still there.
    assert!(read("light", "de").unwrap().contains("healing potions"));
}

#[test]
fn a_picture_without_words_has_none() {
    let empty = Grey { width: 300, height: 200, pixels: vec![255; 60_000] };
    assert_eq!(send(Path::new(PROGRAM), &request(&empty, "en")).unwrap(), "");
}

/// 4096 x 4096 pixels, full of letters. Reading it takes much longer than there is time.
fn wall() -> Grey {
    let small = picture("light");
    let side = 4096;
    let row = |y: usize| {
        let width = small.width as usize;
        let start = y % small.height as usize * width;
        small.pixels[start..start + width].iter().copied().cycle().take(side)
    };
    let pixels: Vec<u8> = (0..side).flat_map(row).collect();
    assert_eq!(pixels.len(), MOST_PIXELS);
    Grey { width: side as u32, height: side as u32, pixels }
}

#[test]
fn a_wall_of_letters_ends_in_time() {
    let begin = Instant::now();
    assert_eq!(send(Path::new(PROGRAM), &request(&wall(), "en")), None);
    assert!(begin.elapsed() < LONGEST, "{:?}", begin.elapsed());
}

#[test]
fn a_picture_that_lies_about_its_size_is_refused() {
    let honest = picture("light");
    for (width, height) in [
        (honest.width, honest.height + 1),
        (u32::MAX, u32::MAX),
        (LONGEST_SIDE + 1, 1),
        (0, honest.height),
    ] {
        let liar = Grey { width, height, pixels: honest.pixels.clone() };
        assert_eq!(send(Path::new(PROGRAM), &request(&liar, "en")), None, "{width}x{height}");
    }
    assert_eq!(send(Path::new(PROGRAM), &[]), None);
    assert_eq!(send(Path::new(PROGRAM), &[255; 300]), None);
}

/// Every one of them gets an answer. If one crashed Tesseract, or made it call something that
/// the lock forbids, there would be none, and at once. Windows can take seconds to make a
/// container while it is busy, whatever the picture. So one without an answer because the time
/// was over gets two more tries. None of these pictures takes long to read.
#[test]
fn thousands_of_odd_pictures_do_no_harm() {
    let next = AtomicU32::new(0);
    let words = picture("light");
    thread::scope(|scope| {
        for _ in 0..thread::available_parallelism().map_or(2, usize::from) {
            scope.spawn(|| {
                loop {
                    let number = next.fetch_add(1, Ordering::Relaxed);
                    if number >= 2_000 {
                        break;
                    }
                    let odd = odd_picture(number, &words);
                    let bytes = request(&odd, "en");
                    let answer = (0..3).find_map(|_| {
                        let begin = Instant::now();
                        let answer = send(Path::new(PROGRAM), &bytes);
                        let was_cut_off = begin.elapsed() >= Duration::from_secs(3);
                        (answer.is_some() || !was_cut_off).then_some(answer)
                    });
                    let answer = answer.flatten();
                    assert!(answer.is_some(), "number {number}, {}x{}", odd.width, odd.height);
                }
            });
        }
    });
}

/// The same for the same number: noise, stripes, boxes, or a damaged picture of words, in
/// sizes from a single pixel to long and thin ones.
fn odd_picture(number: u32, words: &Grey) -> Grey {
    let mut state = u64::from(number) + 1;
    let mut random = |below: u32| {
        // SplitMix64.
        state = state.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut mixed = (state ^ (state >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        mixed = (mixed ^ (mixed >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        ((mixed ^ (mixed >> 31)) % u64::from(below)) as u32
    };
    if number.is_multiple_of(4) {
        let mut damaged =
            Grey { width: words.width, height: words.height, pixels: words.pixels.clone() };
        for _ in 0..1 << random(12) {
            let place = random(damaged.pixels.len() as u32) as usize;
            let end = (place + 1 + random(300) as usize).min(damaged.pixels.len());
            let color = random(256) as u8;
            damaged.pixels[place..end].fill(color);
        }
        return damaged;
    }
    let (width, height) = match random(5) {
        0 => (1 + random(4), 1 + random(4)),
        1 => (1 + random(3), 1 + random(LONGEST_SIDE)),
        2 => (1 + random(LONGEST_SIDE), 1 + random(3)),
        _ => (1 + random(300), 1 + random(300)),
    };
    let (kind, step, color) = (random(4), 1 + random(12), random(256) as u8);
    let mut pixels = Vec::with_capacity((width * height) as usize);
    for y in 0..height {
        for x in 0..width {
            pixels.push(match kind {
                0 => random(256) as u8,
                1 if (x / step).is_multiple_of(2) => color,
                2 if (x / step + y / step).is_multiple_of(2) => color,
                3 if random(step * 20) == 0 => color,
                _ => 255 - color,
            });
        }
    }
    Grey { width, height, pixels }
}

/// The app ends the first half if the person presses "Send" or it takes too long. The locked one
/// must not go on.
#[test]
fn both_halves_end_together() {
    let mut running = start(Path::new(PROGRAM));
    running.stdin.take().unwrap().write_all(&request(&wall(), "en")).unwrap();
    let locked = system::wait_for_child(running.id());
    running.kill().unwrap();
    running.wait().unwrap();
    system::wait_for_end(locked, Duration::from_secs(1));
}

/// In the folder of a person, which Windows lets no locked program read.
#[test]
fn it_works_in_a_folder_of_the_person() {
    let folder = std::env::temp_dir().join(format!("null9 wörds {}", std::process::id()));
    std::fs::create_dir_all(&folder).unwrap();
    let copy = folder.join(Path::new(PROGRAM).file_name().unwrap());
    std::fs::copy(PROGRAM, &copy).unwrap();
    let words = send(&copy, &request(&picture("light"), "en"));
    // The virus protection of Windows can still be looking at the copy.
    let mut tries = 0;
    while std::fs::remove_dir_all(&folder).is_err() && tries < 50 {
        tries += 1;
        thread::sleep(Duration::from_millis(100));
    }
    assert!(words.unwrap().contains("healing"));
}

#[cfg(target_os = "linux")]
mod system {
    use std::{fs, path::PathBuf, thread, time::Duration};

    pub fn wait_for_child(of: u32) -> u32 {
        loop {
            let children = fs::read_to_string(format!("/proc/{of}/task/{of}/children"));
            if let Some(child) = children.unwrap().split_whitespace().next() {
                return child.parse().unwrap();
            }
            thread::sleep(Duration::from_millis(1));
        }
    }

    pub fn wait_for_end(program: u32, patience: Duration) {
        let status = PathBuf::from(format!("/proc/{program}/stat"));
        for _ in 0..patience.as_millis() / 10 {
            // One that has ended can stay in the list until someone asks for its result.
            let state = fs::read_to_string(&status).unwrap_or_default();
            let state = state.rsplit(')').next().unwrap_or_default().trim_start().to_owned();
            if state.is_empty() || state.starts_with('Z') {
                return;
            }
            thread::sleep(Duration::from_millis(10));
        }
        panic!("the locked half still runs");
    }
}

#[cfg(windows)]
mod system {
    use std::{mem, ptr, thread, time::Duration};

    use windows_sys::Win32::{
        Foundation::{CloseHandle, HANDLE, WAIT_OBJECT_0},
        System::{
            Diagnostics::ToolHelp::{
                CreateToolhelp32Snapshot, PROCESSENTRY32W, Process32FirstW, Process32NextW,
                TH32CS_SNAPPROCESS,
            },
            Threading::{OpenProcess, PROCESS_SYNCHRONIZE, WaitForSingleObject},
        },
    };

    /// Holds on to the program, because Windows gives its number to another one later.
    pub fn wait_for_child(of: u32) -> HANDLE {
        loop {
            if let Some(child) = find_child(of) {
                // SAFETY: it only opens a handle.
                let program = unsafe { OpenProcess(PROCESS_SYNCHRONIZE, 0, child) };
                assert_ne!(program, ptr::null_mut(), "can't open the locked half");
                return program;
            }
            thread::sleep(Duration::from_millis(1));
        }
    }

    fn find_child(of: u32) -> Option<u32> {
        // SAFETY: the handle is new and closed here, and the entry says how large it is.
        unsafe {
            let all = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
            let mut entry = PROCESSENTRY32W {
                dwSize: mem::size_of::<PROCESSENTRY32W>() as u32,
                ..Default::default()
            };
            let mut found = None;
            let mut is_one = Process32FirstW(all, &mut entry) != 0;
            while is_one && found.is_none() {
                found = (entry.th32ParentProcessID == of).then_some(entry.th32ProcessID);
                is_one = Process32NextW(all, &mut entry) != 0;
            }
            CloseHandle(all);
            found
        }
    }

    pub fn wait_for_end(program: HANDLE, patience: Duration) {
        // SAFETY: the handle is open until here.
        unsafe {
            let ended = WaitForSingleObject(program, patience.as_millis() as u32);
            CloseHandle(program);
            assert_eq!(ended, WAIT_OBJECT_0, "the locked half still runs");
        }
    }
}
