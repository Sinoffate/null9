//! Temporary: what the terminal layer of Windows hands over around whole-screen programs.
#[cfg(windows)]
fn main() {
    use alacritty_terminal::event::{OnResize, WindowSize};
    use alacritty_terminal::tty::{self, EventedReadWrite, Shell};
    use std::io::Read;
    use std::time::{Duration, Instant};
    use windows_sys::Win32::Foundation::*;
    use windows_sys::Win32::System::Console::*;
    let arguments: Vec<String> = std::env::args().collect();
    let print = |text: &str| {
        use std::io::Write;
        std::io::stdout().write_all(text.as_bytes()).unwrap();
        std::io::stdout().flush().unwrap();
    };
    let wait = |ms| std::thread::sleep(Duration::from_millis(ms));
    if arguments.get(1).map(String::as_str) == Some("inner") {
        unsafe {
            let modes = ENABLE_PROCESSED_OUTPUT
                | ENABLE_WRAP_AT_EOL_OUTPUT
                | ENABLE_VIRTUAL_TERMINAL_PROCESSING;
            SetConsoleMode(GetStdHandle(STD_OUTPUT_HANDLE), modes);
        }
        wait(700);
        let case = arguments[2].as_str();
        print("OLD ONE\r\nOLD TWO\r\nSECRET\r\n");
        if case != "fast" {
            wait(700);
        }
        if case == "buffer" {
            unsafe {
                let old = GetStdHandle(STD_OUTPUT_HANDLE);
                let new = CreateConsoleScreenBuffer(
                    GENERIC_READ | GENERIC_WRITE,
                    3,
                    std::ptr::null(),
                    1,
                    std::ptr::null(),
                );
                SetConsoleActiveScreenBuffer(new);
                let mut n = 0;
                WriteConsoleA(new, b"EDITOR".as_ptr().cast(), 6, &mut n, std::ptr::null());
                wait(1500);
                SetConsoleActiveScreenBuffer(old);
            }
        } else if case == "clear" {
            print("\x1b[2J\x1b[H");
            print("EDITOR");
            wait(1500);
            print("\x1b[2J\x1b[Hcleared");
        } else {
            print("\x1b[?1049h\x1b[2J\x1b[HEDITOR");
            wait(1500);
            print("\x1b[?1049l");
        }
        wait(700);
        print("AFTER");
        wait(700);
        return;
    }
    for case in ["slow", "fast", "buffer", "clear", "resize"] {
        println!("=== {case}");
        let me = std::env::current_exe().unwrap();
        let options = tty::Options {
            shell: Some(Shell::new(
                format!("\"{}\"", me.display()),
                vec!["inner".into(), case.into()],
            )),
            ..Default::default()
        };
        let size = |c| WindowSize { num_lines: 10, num_cols: c, cell_width: 8, cell_height: 16 };
        let mut pty = tty::new(&options, size(40), 0).unwrap();
        let start = Instant::now();
        let mut buffer = [0; 65536];
        let mut resized = false;
        while start.elapsed() < Duration::from_millis(5500) {
            if case == "resize" && !resized && start.elapsed() > Duration::from_millis(2300) {
                resized = true;
                println!("{:>5} -- resize", start.elapsed().as_millis());
                pty.on_resize(size(50));
            }
            match pty.reader().read(&mut buffer) {
                Ok(n) if n > 0 => {
                    println!("{:>5} {}", start.elapsed().as_millis(), buffer[..n].escape_ascii())
                }
                _ => wait(3),
            }
        }
    }
}
#[cfg(not(windows))]
fn main() {}
