//! Plays the share part: takes each picture of the screen, checks after it, and writes down both what
//! the check said and whether the picture really shows the app.

use std::collections::HashSet;
use std::io::{BufWriter, Read, Write, stdin, stdout};
use std::mem::size_of;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::thread;

use windows::Foundation::TypedEventHandler;
use windows::Graphics::Capture::{Direct3D11CaptureFramePool, GraphicsCaptureItem};
use windows::Graphics::DirectX::Direct3D11::IDirect3DDevice;
use windows::Graphics::DirectX::DirectXPixelFormat;
use windows::Win32::Foundation::{FILETIME, HANDLE, HMODULE, HWND, LPARAM, POINT, RECT, WPARAM};
use windows::Win32::Graphics::Direct3D::{D3D_DRIVER_TYPE_HARDWARE, D3D_DRIVER_TYPE_WARP};
use windows::Win32::Graphics::Direct3D11::*;
use windows::Win32::Graphics::Dxgi::IDXGIDevice;
use windows::Win32::Graphics::Gdi::{MONITOR_DEFAULTTOPRIMARY, MonitorFromPoint};
use windows::Win32::System::Threading::*;
use windows::Win32::System::WinRT::Direct3D11::{
    CreateDirect3D11DeviceFromDXGIDevice, IDirect3DDxgiInterfaceAccess,
};
use windows::Win32::System::WinRT::Graphics::Capture::IGraphicsCaptureItemInterop;
use windows::Win32::System::WinRT::{RO_INIT_MULTITHREADED, RoInitialize};
use windows::Win32::UI::WindowsAndMessaging::{EnumWindows, FindWindowW, PostMessageW, WM_NULL};
use windows::core::{BOOL, Interface, Result, factory, w};

use crate::guard::{Found, Guard};
use crate::judge::{Judge, Picture, Rule, at};
use crate::sys;

/// How long nothing of the app is on the screen at first. What looks like its color then is not it.
pub const BEFORE_IT_STARTS_US: i64 = 1_500_000;

/// So many points in a row must have the color of the app.
const SHORTEST: usize = 12;

struct Screen {
    context: ID3D11DeviceContext,
    copy: ID3D11Texture2D,
    pool: Direct3D11CaptureFramePool,
    size: (usize, usize),
}

impl Screen {
    /// Sets the event for every new picture.
    fn open(new_picture: HANDLE) -> Result<Self> {
        // SAFETY: ordinary calls of Direct3D with pointers to things that live here.
        unsafe {
            let (mut device, mut context) = (None, None);
            for kind in [D3D_DRIVER_TYPE_HARDWARE, D3D_DRIVER_TYPE_WARP] {
                let flags = D3D11_CREATE_DEVICE_BGRA_SUPPORT;
                let result = D3D11CreateDevice(
                    None,
                    kind,
                    HMODULE::default(),
                    flags,
                    None,
                    D3D11_SDK_VERSION,
                    Some(&raw mut device),
                    None,
                    Some(&raw mut context),
                );
                if result.is_ok() {
                    break;
                }
            }
            let (device, context) = (device.expect("no Direct3D"), context.expect("no Direct3D"));
            let _ = device.cast::<ID3D11Multithread>()?.SetMultithreadProtected(true);
            let for_capture: IDirect3DDevice =
                CreateDirect3D11DeviceFromDXGIDevice(&device.cast::<IDXGIDevice>()?)?.cast()?;
            let monitor = MonitorFromPoint(POINT::default(), MONITOR_DEFAULTTOPRIMARY);
            let item: GraphicsCaptureItem =
                factory::<GraphicsCaptureItem, IGraphicsCaptureItemInterop>()?
                    .CreateForMonitor(monitor)?;
            let size = item.Size()?;
            let pool = Direct3D11CaptureFramePool::CreateFreeThreaded(
                &for_capture,
                DirectXPixelFormat::B8G8R8A8UIntNormalized,
                2,
                size,
            )?;
            let new_picture = new_picture.0 as isize;
            pool.FrameArrived(&TypedEventHandler::new(move |_, _| {
                SetEvent(HANDLE(new_picture as *mut _))
            }))?;
            let about = D3D11_TEXTURE2D_DESC {
                Width: size.Width as u32,
                Height: size.Height as u32,
                MipLevels: 1,
                ArraySize: 1,
                Format: windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT_B8G8R8A8_UNORM,
                SampleDesc: windows::Win32::Graphics::Dxgi::Common::DXGI_SAMPLE_DESC {
                    Count: 1,
                    Quality: 0,
                },
                Usage: D3D11_USAGE_STAGING,
                CPUAccessFlags: D3D11_CPU_ACCESS_READ.0 as u32,
                ..Default::default()
            };
            let mut copy = None;
            device.CreateTexture2D(&raw const about, None, Some(&raw mut copy))?;
            let session = pool.CreateCaptureSession(&item)?;
            session.StartCapture()?;
            // It has to go on until the program ends.
            std::mem::forget(session);
            Ok(Self {
                context,
                copy: copy.expect("no copy"),
                pool,
                size: (size.Width as usize, size.Height as usize),
            })
        }
    }

    /// DEBUG: one point in each 4 x 4, as three hex digits.
    fn dump(&self) -> Result<String> {
        let mut mapped = D3D11_MAPPED_SUBRESOURCE::default();
        let mut text = format!("{} ", self.size.0 / 4);
        // SAFETY: as in `search`.
        unsafe {
            self.context.Map(&self.copy, 0, D3D11_MAP_READ, 0, Some(&raw mut mapped))?;
            for y in (0..self.size.1 / 4 * 4).step_by(4) {
                let start = mapped.pData.cast::<u8>().add(y * mapped.RowPitch as usize);
                let row = std::slice::from_raw_parts(start, self.size.0 * 4);
                for point in row.as_chunks::<4>().0.iter().step_by(4) {
                    text += &format!("{:x}{:x}{:x}", point[2] >> 4, point[1] >> 4, point[0] >> 4);
                }
            }
            self.context.Unmap(&self.copy, 0);
        }
        Ok(text)
    }

    /// Calls `see` with the place of each point that has the color of the app.
    fn search(&self, picture: &ID3D11Texture2D, mut see: impl FnMut(i32, i32)) -> Result<()> {
        let mut mapped = D3D11_MAPPED_SUBRESOURCE::default();
        // SAFETY: the copy has the size of the picture. It is read only while it is mapped.
        unsafe {
            self.context.CopyResource(&self.copy, picture);
            self.context.Map(&self.copy, 0, D3D11_MAP_READ, 0, Some(&raw mut mapped))?;
            for y in 0..self.size.1 {
                let start = mapped.pData.cast::<u8>().add(y * mapped.RowPitch as usize);
                let row = std::slice::from_raw_parts(start, self.size.0 * 4);
                let mut run = 0;
                for (x, point) in row.as_chunks::<4>().0.iter().enumerate() {
                    // Also when it is faded to a tenth.
                    let is_like_it = point[0].min(point[2]) > point[1].saturating_add(16);
                    run = if is_like_it { run + 1 } else { 0 };
                    // Not the colored edge of a letter.
                    if run >= SHORTEST {
                        see(x as i32, y as i32);
                    }
                }
            }
            self.context.Unmap(&self.copy, 0);
        }
        Ok(())
    }
}

/// Goes on until its input ends.
pub fn run(chosen: &str) -> Result<()> {
    let is_over = Arc::new(AtomicBool::new(false));
    let tell_over = is_over.clone();
    thread::spawn(move || {
        let _ = stdin().read_to_end(&mut Vec::new());
        tell_over.store(true, Ordering::Relaxed);
    });
    let mut out = BufWriter::new(stdout().lock());
    // SAFETY: the event stays open until the program ends.
    let new_picture = unsafe {
        RoInitialize(RO_INIT_MULTITHREADED)?;
        CreateEventW(None, false, false, None)?
    };
    let mut guard = Guard::new(chosen, sys::screen())?;
    let screen = Screen::open(new_picture)?;
    let started = sys::now();
    let mut ignored: HashSet<(i32, i32)> = HashSet::new();
    let mut before: Vec<RECT> = Vec::new();
    let mut number = 0u64;
    // Windows forbids it if the app runs as administrator and this doesn't.
    let mut may_send = None;
    let mut strict = Judge::new(Rule::STRICT);
    let (mut dumps, mut last_dump) = ([0; 2], 0);
    while !is_over.load(Ordering::Relaxed) {
        let Ok(frame) = screen.pool.TryGetNextFrame() else {
            // SAFETY: the event is open. It was set if one came after we asked.
            unsafe { WaitForSingleObject(new_picture, 100) };
            continue;
        };
        let got = sys::now();
        // This is where the share part would hold the picture back.
        let Found { window, view, told, unknown, places } = guard.look()?;
        let checked = sys::now();
        let mut picture = Picture {
            made: frame.SystemRelativeTime()?.duration / 10,
            got,
            checked,
            window,
            view,
            told,
            unknown,
            place: [i32::MAX, i32::MAX, -1, -1],
            ..Default::default()
        };
        // SAFETY: the texture is used only while the frame is open.
        let texture: ID3D11Texture2D =
            unsafe { frame.Surface()?.cast::<IDirect3DDxgiInterfaceAccess>()?.GetInterface()? };
        let is_learning = got - started < BEFORE_IT_STARTS_US;
        screen.search(&texture, |x, y| {
            if is_learning {
                ignored.insert((x, y));
            } else if !ignored.contains(&(x, y)) {
                let [left, top, right, bottom] = picture.place;
                picture.place = [left.min(x), top.min(y), right.max(x), bottom.max(y)];
                picture.points += 1;
                let is_inside = |r: &RECT| x >= r.left && x < r.right && y >= r.top && y < r.bottom;
                if !places.iter().chain(&before).any(is_inside) {
                    picture.outside += 1;
                }
            }
        })?;
        frame.Close()?;
        if window && may_send.is_none() {
            // SAFETY: a message of this kind does nothing.
            may_send = unsafe { FindWindowW(w!("ChosenApp"), None) }.ok().map(|app| {
                unsafe { PostMessageW(Some(app), WM_NULL, WPARAM(0), LPARAM(0)) }.is_ok()
            });
        }
        before = places;
        let leaks = strict.passes(&picture) && picture.shows();
        let which = usize::from(!leaks);
        if (leaks || view) && dumps[which] < 6 && got - last_dump > 200_000 {
            dumps[which] += 1;
            last_dump = got;
            writeln!(out, "D {leaks} {got} {}", screen.dump()?).unwrap();
        }
        writeln!(out, "{}", picture.to_line()).expect("cannot write");
        number += 1;
        if number.is_multiple_of(256) {
            guard.forget_ended();
        }
    }
    let mut views: Vec<_> = guard.seen_views.iter().collect();
    views.sort();
    writeln!(out, "V {} points at the start look like the app", ignored.len()).unwrap();
    writeln!(out, "V This program may send messages to the app: {may_send:?}").unwrap();
    writeln!(out, "V Windows of explorer.exe that were seen: {views:?}").unwrap();
    out.flush().expect("cannot write");
    // The capture still runs.
    std::process::exit(0);
}

/// Checks 60 times a second without any capture, and says what that costs.
pub fn cost(chosen: &str, seconds: i64) -> Result<()> {
    let mut guard = Guard::new(chosen, sys::screen())?;
    let mut times = Vec::new();
    let mut windows = 0;
    guard.look()?;
    let (started, used) = (sys::now(), processor_time()?);
    let mut next = started;
    while next < started + seconds * 1_000_000 {
        let before = sys::now();
        guard.look()?;
        times.push(sys::now() - before);
        next += 1_000_000 / 60;
        let rest = (next - sys::now()).max(0);
        thread::sleep(std::time::Duration::from_micros(rest as u64));
    }
    let share = (processor_time()? - used) as f64 / (sys::now() - started) as f64;
    // SAFETY: it only counts.
    unsafe {
        let _ = EnumWindows(Some(count), LPARAM(&raw mut windows as isize));
    }
    times.sort_unstable();
    println!(
        "| {windows} | {} | {} | {} | {:.2} % | {} |",
        at(&times, 0.5),
        at(&times, 0.99),
        at(&times, 1.0),
        share * 100.0,
        guard.events / seconds as u64,
    );
    Ok(())
}

unsafe extern "system" fn count(_: HWND, number: LPARAM) -> BOOL {
    // SAFETY: `cost` gave us its number.
    unsafe { *(number.0 as *mut i32) += 1 };
    true.into()
}

/// What this program used of the processor so far, in microseconds.
fn processor_time() -> Result<i64> {
    let mut times = [FILETIME::default(); 4];
    let [a, b, kernel, user] = &mut times;
    // SAFETY: Windows writes the four times.
    unsafe { GetProcessTimes(GetCurrentProcess(), a, b, kernel, user)? };
    let number =
        |t: &FILETIME| (i64::from(t.dwHighDateTime) << 32 | i64::from(t.dwLowDateTime)) / 10;
    Ok(number(kernel) + number(user))
}

const _: () = assert!(size_of::<HANDLE>() == size_of::<isize>());
