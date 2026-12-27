use std::fs::File;
use std::io;
use std::net::{Ipv4Addr, SocketAddr, TcpListener};
use std::os::windows::io::{AsHandle, AsRawHandle, AsRawSocket};
use std::ptr::null_mut;
use std::thread;
use std::time::{Duration, Instant};

use socket2::{Domain, Socket, Type};
use windows_sys::Win32::Foundation::LocalFree;
use windows_sys::Win32::Networking::WinSock::{SO_EXCLUSIVEADDRUSE, SOL_SOCKET, setsockopt};
use windows_sys::Win32::Security::Authorization::{
    ConvertStringSecurityDescriptorToSecurityDescriptorW, SDDL_REVISION_1,
};
use windows_sys::Win32::Security::{
    DACL_SECURITY_INFORMATION, PROTECTED_DACL_SECURITY_INFORMATION, SetKernelObjectSecurity,
};
use windows_sys::Win32::System::Diagnostics::Debug::{
    SEM_FAILCRITICALERRORS, SEM_NOGPFAULTERRORBOX, SetErrorMode,
};
use windows_sys::Win32::System::Pipes::PeekNamedPipe;
use windows_sys::Win32::System::Threading::{GetCurrentProcess, TerminateProcess};
use windows_sys::w;

/// How often to look whether the app has said something.
const LOOK: Duration = Duration::from_millis(5);

/// Takes the pipes to and from the app. After this, nothing else can write into them: what
/// the libraries print goes nowhere, because it can hold addresses and tokens.
pub fn take_pipes() -> io::Result<(File, File)> {
    // Programs that we start don't get these copies.
    let from_app = io::stdin().as_handle().try_clone_to_owned()?;
    let to_app = io::stdout().as_handle().try_clone_to_owned()?;
    // SAFETY: the name ends with a zero, and nothing else runs yet.
    let nowhere = unsafe { libc::open(c"NUL".as_ptr(), libc::O_RDWR) };
    for old in 0..3 {
        // This also changes what the system knows as our input and output.
        // SAFETY: `nowhere` was checked, and nothing else runs yet.
        if nowhere < 0 || unsafe { libc::dup2(nowhere, old) } < 0 {
            return Err(io::Error::last_os_error());
        }
    }
    Ok((from_app.into(), to_app.into()))
}

/// Keeps other programs of the same person from reading our memory, and the system from
/// writing it to disk after a crash. Call it before the first secret arrives.
pub fn hide_memory() {
    // Windows itself may do everything. The person's other programs (OW, the owner) may only
    // end us, wait for that, and see that we run. Naming the owner also takes away their right
    // to change this back.
    let rules = w!("D:P(A;;GA;;;SY)(A;;0x101001;;;OW)");
    let mut descriptor = null_mut();
    // SAFETY: the rules end with a zero. The descriptor is freed once, and only if it was made.
    let hidden = unsafe {
        SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX);
        let is_made = ConvertStringSecurityDescriptorToSecurityDescriptorW(
            rules,
            SDDL_REVISION_1,
            &mut descriptor,
            null_mut(),
        );
        let what = DACL_SECURITY_INFORMATION | PROTECTED_DACL_SECURITY_INFORMATION;
        let hidden =
            is_made != 0 && SetKernelObjectSecurity(GetCurrentProcess(), what, descriptor) != 0;
        LocalFree(descriptor);
        hidden
    };
    if !hidden {
        end();
    }
}

/// Waits until there is something to read, or the other side has closed. False if there was
/// nothing in time.
pub fn wait_for_input(pipe: &File, time: Duration) -> bool {
    let deadline = Instant::now() + time;
    loop {
        let mut count = 0;
        // SAFETY: it reads nothing, and only writes how much there is.
        let is_open = unsafe {
            PeekNamedPipe(pipe.as_raw_handle(), null_mut(), 0, null_mut(), &mut count, null_mut())
        };
        if is_open == 0 || count > 0 {
            return true;
        }
        if Instant::now() >= deadline {
            return false;
        }
        thread::sleep(LOOK);
    }
}

/// Waits for connections from this computer only.
pub fn listen(port: u16) -> io::Result<TcpListener> {
    let socket = Socket::new(Domain::IPV4, Type::STREAM, None)?;
    // Without this, another program could take the same port and get what OBS sends.
    let yes = 1_i32;
    // SAFETY: it reads the 4 bytes of `yes`.
    let result = unsafe {
        setsockopt(
            socket.as_raw_socket() as _,
            SOL_SOCKET,
            SO_EXCLUSIVEADDRUSE,
            (&raw const yes).cast(),
            4,
        )
    };
    if result != 0 {
        return Err(io::Error::last_os_error());
    }
    socket.bind(&SocketAddr::from((Ipv4Addr::LOCALHOST, port)).into())?;
    socket.listen(16)?;
    Ok(socket.into())
}

/// Ends the process at once. The media library's own clean-up could hang or crash.
pub fn end() -> ! {
    // SAFETY: it ends us, and nothing after it runs.
    unsafe { TerminateProcess(GetCurrentProcess(), 0) };
    std::process::abort();
}
