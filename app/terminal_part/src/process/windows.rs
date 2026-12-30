use std::collections::HashMap;
use std::ffi::OsString;
use std::fs::File;
use std::io;
use std::os::windows::ffi::OsStringExt;
use std::os::windows::io::AsHandle;
use std::path::PathBuf;
use std::ptr::{null, null_mut};
use std::thread;
use std::time::Duration;

use alacritty_terminal::tty::{Pty, Shell};
use windows_sys::Win32::Foundation::{CloseHandle, HANDLE};
use windows_sys::Win32::Security::{
    GetTokenInformation, TOKEN_ELEVATION, TOKEN_QUERY, TokenElevation,
};
use windows_sys::Win32::System::Diagnostics::Debug::{
    SEM_FAILCRITICALERRORS, SEM_NOGPFAULTERRORBOX, SetErrorMode,
};
use windows_sys::Win32::System::JobObjects::{
    AssignProcessToJobObject, CreateJobObjectW, JOB_OBJECT_LIMIT,
    JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE, JOB_OBJECT_LIMIT_PROCESS_MEMORY,
    JOBOBJECT_BASIC_ACCOUNTING_INFORMATION, JOBOBJECT_EXTENDED_LIMIT_INFORMATION,
    JobObjectBasicAccountingInformation, JobObjectExtendedLimitInformation,
    QueryInformationJobObject, SetInformationJobObject,
};
use windows_sys::Win32::System::LibraryLoader::{
    LOAD_LIBRARY_SEARCH_SYSTEM32, SetDefaultDllDirectories,
};
use windows_sys::Win32::System::SystemInformation::GetSystemDirectoryW;
use windows_sys::Win32::System::Threading::{
    GetCurrentProcess, OpenProcessToken, TerminateProcess,
};

// The settings in .cargo/ are left out when someone sets RUSTFLAGS, or builds from elsewhere.
#[cfg(all(target_env = "msvc", not(target_feature = "crt-static")))]
compile_error!("build with -Ctarget-feature=+crt-static, as in .cargo/config.toml");

use super::{LAST_WORDS, MEMORY, forget_variables};

/// Call it first, before anything else runs. What the app gave us is forgotten, apart from the
/// two pipes. Handles need no closing: the library gives the shell none.
pub fn start_clean() {
    // From now on, libraries come from the folder of Windows only. The terminal library looks
    // for a "conpty.dll", and would take it from any folder in PATH.
    // SAFETY: it only changes a setting.
    if unsafe { SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_SYSTEM32) } == 0 {
        end();
    }
    forget_variables();
}

/// Takes the pipes to and from the app. After this, nothing else can write into them.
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

fn check(result: i32) -> io::Result<()> {
    if result == 0 { Err(io::Error::last_os_error()) } else { Ok(()) }
}

/// Whether we run with an administrator's rights. If nobody can say, yes.
pub fn is_administrator() -> bool {
    let mut token = null_mut();
    let mut rights = TOKEN_ELEVATION { TokenIsElevated: 1 };
    let mut length = 0;
    // SAFETY: there is room for what it writes, and the token is closed once.
    unsafe {
        if OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut token) != 0 {
            GetTokenInformation(
                token,
                TokenElevation,
                (&raw mut rights).cast(),
                size_of::<TOKEN_ELEVATION>() as u32,
                &mut length,
            );
            CloseHandle(token);
        }
    }
    rights.TokenIsElevated != 0
}

/// PowerShell, which every Windows has. With its whole path, or Windows would look for it in
/// the folder of the app and in the current one first.
pub fn usual_shell() -> Option<Shell> {
    let mut folder = [0; 260];
    // SAFETY: it writes no more than fits, and returns how much.
    let length = unsafe { GetSystemDirectoryW(folder.as_mut_ptr(), folder.len() as u32) } as usize;
    let folder = OsString::from_wide(folder.get(..length).filter(|name| !name.is_empty())?);
    let program = PathBuf::from(folder).join(r"WindowsPowerShell\v1.0\powershell.exe");
    // The library passes this on as it is, so spaces need quotes.
    Some(Shell::new(format!("\"{}\"", program.to_str()?), vec![]))
}

pub fn home() -> Option<PathBuf> {
    std::env::var_os("USERPROFILE").map(PathBuf::from)
}

pub fn shell_environment() -> HashMap<String, String> {
    HashMap::new()
}

/// A job that ends every process in it with us, however we end. The shell and all that it
/// starts are in it.
pub struct Guard {
    /// Never closed by us. Windows does that once we are gone, and that ends them.
    job: HANDLE,
}

impl Guard {
    /// Call it before the shell starts.
    pub fn new() -> io::Result<Guard> {
        Ok(Guard { job: join_job(JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE)? })
    }

    /// There is nothing more to do here.
    pub fn watch(&mut self, _: &Pty) -> io::Result<()> {
        Ok(())
    }

    /// Whether anything runs beside the shell.
    pub fn is_busy(&self, _: &Pty) -> bool {
        // The others are we, and the part of Windows that belongs to each terminal.
        self.count() > 3
    }

    fn count(&self) -> u32 {
        let mut all = JOBOBJECT_BASIC_ACCOUNTING_INFORMATION::default();
        // SAFETY: there is room for what it writes.
        unsafe {
            QueryInformationJobObject(
                self.job,
                JobObjectBasicAccountingInformation,
                (&raw mut all).cast(),
                size_of_val(&all) as u32,
                null_mut(),
            );
        }
        all.ActiveProcesses
    }

    /// Tells the shell and its programs that their terminal is gone, and ends all of them
    /// soon after that.
    pub fn close(self, pty: Pty) -> ! {
        thread::spawn(|| {
            thread::sleep(LAST_WORDS);
            end();
        });
        // On some versions of Windows, this waits for the programs.
        drop(pty);
        while self.count() > 1 {
            thread::sleep(Duration::from_millis(20));
        }
        end();
    }
}

fn join_job(limit: JOB_OBJECT_LIMIT) -> io::Result<HANDLE> {
    let mut limits = JOBOBJECT_EXTENDED_LIMIT_INFORMATION::default();
    limits.BasicLimitInformation.LimitFlags = limit;
    limits.ProcessMemoryLimit = MEMORY;
    // SAFETY: nobody else gets the handle, and it reads the limits only during the call.
    unsafe {
        let job = CreateJobObjectW(null(), null());
        if job.is_null() {
            return Err(io::Error::last_os_error());
        }
        check(SetInformationJobObject(
            job,
            JobObjectExtendedLimitInformation,
            (&raw const limits).cast(),
            size_of_val(&limits) as u32,
        ))?;
        check(AssignProcessToJobObject(job, GetCurrentProcess()))?;
        Ok(job)
    }
}

/// Call it after the shell has started, which would get the same limit otherwise. Beyond the
/// limit, the program ends.
pub fn limit_memory() -> io::Result<()> {
    // SAFETY: it only changes a setting. No window about a crash then stays open.
    unsafe { SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX) };
    join_job(JOB_OBJECT_LIMIT_PROCESS_MEMORY).map(|_| ())
}

/// Ends the process at once, and with it all that is in the job.
pub fn end() -> ! {
    // SAFETY: it ends us, and nothing after it runs.
    unsafe { TerminateProcess(GetCurrentProcess(), 0) };
    std::process::abort();
}
