use std::{
    env,
    ffi::c_void,
    fs::{self, File},
    io, mem,
    os::windows::{
        ffi::OsStrExt,
        io::{AsRawHandle, FromRawHandle, OwnedHandle},
    },
    path::{Path, PathBuf},
    ptr,
    sync::atomic::{AtomicU32, Ordering},
    time::Duration,
};

use windows_sys::Win32::{
    Foundation::{HANDLE, HANDLE_FLAG_INHERIT, SetHandleInformation},
    Security::{
        FreeSid,
        Isolation::{CreateAppContainerProfile, DeleteAppContainerProfile},
        PSID, SECURITY_ATTRIBUTES, SECURITY_CAPABILITIES,
    },
    System::{
        JobObjects::{
            CreateJobObjectW, JOB_OBJECT_LIMIT_ACTIVE_PROCESS,
            JOB_OBJECT_LIMIT_DIE_ON_UNHANDLED_EXCEPTION, JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE,
            JOB_OBJECT_LIMIT_PROCESS_MEMORY, JOB_OBJECT_UILIMIT_DESKTOP,
            JOB_OBJECT_UILIMIT_DISPLAYSETTINGS, JOB_OBJECT_UILIMIT_EXITWINDOWS,
            JOB_OBJECT_UILIMIT_GLOBALATOMS, JOB_OBJECT_UILIMIT_HANDLES,
            JOB_OBJECT_UILIMIT_READCLIPBOARD, JOB_OBJECT_UILIMIT_SYSTEMPARAMETERS,
            JOB_OBJECT_UILIMIT_WRITECLIPBOARD, JOBOBJECT_BASIC_UI_RESTRICTIONS,
            JOBOBJECT_EXTENDED_LIMIT_INFORMATION, JobObjectBasicUIRestrictions,
            JobObjectExtendedLimitInformation, SetInformationJobObject, TerminateJobObject,
        },
        Pipes::CreatePipe,
        SystemInformation::GetSystemDirectoryW,
        Threading::{
            BELOW_NORMAL_PRIORITY_CLASS, CREATE_UNICODE_ENVIRONMENT, CreateProcessW,
            DETACHED_PROCESS, DeleteProcThreadAttributeList, EXTENDED_STARTUPINFO_PRESENT,
            InitializeProcThreadAttributeList, LPPROC_THREAD_ATTRIBUTE_LIST,
            PROC_THREAD_ATTRIBUTE_ALL_APPLICATION_PACKAGES_POLICY,
            PROC_THREAD_ATTRIBUTE_CHILD_PROCESS_POLICY, PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
            PROC_THREAD_ATTRIBUTE_JOB_LIST, PROC_THREAD_ATTRIBUTE_MITIGATION_POLICY,
            PROC_THREAD_ATTRIBUTE_SECURITY_CAPABILITIES, PROCESS_INFORMATION,
            STARTF_FORCEOFFFEEDBACK, STARTF_USESTDHANDLES, STARTUPINFOEXW,
            UpdateProcThreadAttribute, WaitForSingleObject,
        },
        WindowsProgramming::{
            PROCESS_CREATION_ALL_APPLICATION_PACKAGES_OPT_OUT,
            PROCESS_CREATION_CHILD_PROCESS_RESTRICTED,
        },
    },
};
use windows_sys::core::{BOOL, HRESULT};

use crate::PROGRAM_MEMORY;

/// The start of the names under which Windows locks the program in.
const NAME: &str = "Null9.Words";

/// From `winbase.h`, which the `windows-sys` crate leaves out. In this order: handles that
/// don't exist end the program, no calls to the windows and graphics part of the kernel, no
/// old ways to get into every program, no new machine code, no fonts, and libraries neither
/// from the network nor from places that anyone can write to, but from Windows first.
const PROTECTIONS: u64 =
    1 << 24 | 1 << 28 | 1 << 32 | 1 << 36 | 1 << 48 | 1 << 52 | 1 << 56 | 1 << 60;

/// How long Windows gets to end it, in milliseconds.
const LONGEST_END: u32 = 500;

/// A running program. Windows ends it when this goes out of scope, and when we end.
pub struct Started {
    job: OwnedHandle,
    process: OwnedHandle,
    pipes: Option<(File, File)>,
}

impl Started {
    pub fn code(&self) -> u32 {
        let mut code = 0;
        // SAFETY: the handle is open.
        unsafe {
            windows_sys::Win32::System::Threading::GetExitCodeProcess(
                self.process.as_raw_handle(),
                &mut code,
            )
        };
        code
    }

    pub fn take_pipes(&mut self) -> Option<(File, File)> {
        self.pipes.take()
    }
}

impl Drop for Started {
    /// Waits for its end, so that nothing of it is left when we end.
    fn drop(&mut self) {
        // SAFETY: both handles are open.
        unsafe {
            TerminateJobObject(self.job.as_raw_handle(), 0);
            WaitForSingleObject(self.process.as_raw_handle(), LONGEST_END);
        }
    }
}

/// Starts the program in a container without any permission.
pub fn start(program: &Path, arguments: &[&str]) -> io::Result<Started> {
    let begin = std::time::Instant::now();
    let mut container = Container::new().map_err(|e| why("create profile", begin, e))?;
    let job = make_job()?;
    let (its_input, to_program) = pipe()?;
    let (from_program, its_output) = pipe()?;
    // Only these two reach the program, whatever else we have open.
    for handle in [&its_input, &its_output] {
        // SAFETY: the handle is open.
        must(unsafe {
            SetHandleInformation(handle.as_raw_handle(), HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT)
        })?;
    }

    let no_permissions =
        SECURITY_CAPABILITIES { AppContainerSid: container.sid, ..Default::default() };
    let handles: [HANDLE; 2] = [its_input.as_raw_handle(), its_output.as_raw_handle()];
    let jobs: [HANDLE; 1] = [job.as_raw_handle()];
    // Also without what Windows lets every other container read.
    let no_common_files = PROCESS_CREATION_ALL_APPLICATION_PACKAGES_OPT_OUT;
    let no_programs = PROCESS_CREATION_CHILD_PROCESS_RESTRICTED;
    let mut rules = Rules::new(6)?;
    rules.add(PROC_THREAD_ATTRIBUTE_SECURITY_CAPABILITIES, &no_permissions)?;
    rules.add(PROC_THREAD_ATTRIBUTE_ALL_APPLICATION_PACKAGES_POLICY, &no_common_files)?;
    rules.add(PROC_THREAD_ATTRIBUTE_HANDLE_LIST, &handles)?;
    rules.add(PROC_THREAD_ATTRIBUTE_JOB_LIST, &jobs)?;
    rules.add(PROC_THREAD_ATTRIBUTE_CHILD_PROCESS_POLICY, &no_programs)?;
    rules.add(PROC_THREAD_ATTRIBUTE_MITIGATION_POLICY, &PROTECTIONS)?;

    let mut information = STARTUPINFOEXW::default();
    information.StartupInfo.cb = mem::size_of::<STARTUPINFOEXW>() as u32;
    // No busy mouse pointer.
    information.StartupInfo.dwFlags = STARTF_USESTDHANDLES | STARTF_FORCEOFFFEEDBACK;
    information.StartupInfo.hStdInput = handles[0];
    information.StartupInfo.hStdOutput = handles[1];
    information.lpAttributeList = rules.list();

    let path = wide(program.as_os_str());
    let mut command = format!("\"{}\"", program.display());
    for argument in arguments {
        command += &format!(" \"{argument}\"");
    }
    let mut command = wide(command.as_ref());
    let environment = environment();
    let folder = system_folder()?;
    let mut process = PROCESS_INFORMATION::default();
    // SAFETY: every pointer is to something above that stays until the call is over. The texts
    // end with a zero, and the environment with two.
    must(unsafe {
        CreateProcessW(
            path.as_ptr(),
            command.as_mut_ptr(),
            ptr::null(),
            ptr::null(),
            1,
            CREATE_UNICODE_ENVIRONMENT
                | EXTENDED_STARTUPINFO_PRESENT
                | DETACHED_PROCESS
                // A call or a game goes first.
                | BELOW_NORMAL_PRIORITY_CLASS,
            environment.as_ptr().cast(),
            folder.as_ptr(),
            &information.StartupInfo,
            &mut process,
        )
    })
    .map_err(|e| why("create process", begin, e))?;
    // SAFETY: both are new and ours.
    let process = unsafe {
        drop(OwnedHandle::from_raw_handle(process.hThread));
        OwnedHandle::from_raw_handle(process.hProcess)
    };
    // If this fails, the program ends with the job, and nothing has run.
    container.delete_profile().map_err(|e| why("delete profile", begin, e))?;
    if begin.elapsed().as_millis() > 1000 { why("slow start", begin, io::Error::other("")); }
    Ok(Started { job, process, pipes: Some((to_program.into(), from_program.into())) })
}

fn why(step: &str, begin: std::time::Instant, error: io::Error) -> io::Error {
    eprintln!("WHY {step}: {error:?} after {} ms", begin.elapsed().as_millis());
    error
}

fn must(worked: BOOL) -> io::Result<()> {
    if worked == 0 { Err(io::Error::last_os_error()) } else { Ok(()) }
}

fn wide(text: &std::ffi::OsStr) -> Vec<u16> {
    text.encode_wide().chain([0]).collect()
}

/// What Windows locks the program into. Windows starts a program in a container only if the
/// container has a profile, which comes with a folder that the program may write to. One run
/// could leave something for the next there. So each run has a container of its own, and its
/// profile is gone again before the program gets a picture.
struct Container {
    name: Vec<u16>,
    sid: PSID,
    has_profile: bool,
}

impl Container {
    fn new() -> io::Result<Self> {
        static COUNT: AtomicU32 = AtomicU32::new(0);
        let count = COUNT.fetch_add(1, Ordering::Relaxed);
        let name = wide(format!("{NAME}.{}.{count}", std::process::id()).as_ref());
        let mut sid = ptr::null_mut();
        // SAFETY: the names end with a zero, and `sid` gets a new number.
        let made = unsafe {
            let shown = name.as_ptr();
            CreateAppContainerProfile(shown, shown, shown, ptr::null(), 0, &mut sid)
        };
        worked(made)?;
        Ok(Self { name, sid, has_profile: true })
    }

    fn delete_profile(&mut self) -> io::Result<()> {
        self.has_profile = false;
        // SAFETY: the name ends with a zero.
        worked(unsafe { DeleteAppContainerProfile(self.name.as_ptr()) })
    }
}

impl Drop for Container {
    fn drop(&mut self) {
        if self.has_profile {
            let _ = self.delete_profile();
        }
        // SAFETY: it is ours, and nothing uses it any more.
        unsafe { FreeSid(self.sid) };
    }
}

fn worked(result: HRESULT) -> io::Result<()> {
    if result < 0 { Err(io::Error::from_raw_os_error(result)) } else { Ok(()) }
}

fn make_job() -> io::Result<OwnedHandle> {
    // SAFETY: a new job without a name.
    let job = unsafe { CreateJobObjectW(ptr::null(), ptr::null()) };
    must(BOOL::from(!job.is_null()))?;
    // SAFETY: it is new and ours.
    let job = unsafe { OwnedHandle::from_raw_handle(job) };

    let mut limits = JOBOBJECT_EXTENDED_LIMIT_INFORMATION::default();
    limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
        | JOB_OBJECT_LIMIT_ACTIVE_PROCESS
        | JOB_OBJECT_LIMIT_PROCESS_MEMORY
        | JOB_OBJECT_LIMIT_DIE_ON_UNHANDLED_EXCEPTION;
    limits.BasicLimitInformation.ActiveProcessLimit = 1;
    limits.ProcessMemoryLimit = PROGRAM_MEMORY;
    let screen = JOBOBJECT_BASIC_UI_RESTRICTIONS {
        UIRestrictionsClass: JOB_OBJECT_UILIMIT_DESKTOP
            | JOB_OBJECT_UILIMIT_DISPLAYSETTINGS
            | JOB_OBJECT_UILIMIT_EXITWINDOWS
            | JOB_OBJECT_UILIMIT_GLOBALATOMS
            | JOB_OBJECT_UILIMIT_HANDLES
            | JOB_OBJECT_UILIMIT_READCLIPBOARD
            | JOB_OBJECT_UILIMIT_SYSTEMPARAMETERS
            | JOB_OBJECT_UILIMIT_WRITECLIPBOARD,
    };
    // SAFETY: each pointer goes with the size and the kind of what it points to.
    unsafe {
        must(SetInformationJobObject(
            job.as_raw_handle(),
            JobObjectExtendedLimitInformation,
            ptr::from_ref(&limits).cast(),
            mem::size_of_val(&limits) as u32,
        ))?;
        must(SetInformationJobObject(
            job.as_raw_handle(),
            JobObjectBasicUIRestrictions,
            ptr::from_ref(&screen).cast(),
            mem::size_of_val(&screen) as u32,
        ))?;
    }
    Ok(job)
}

/// The end to read from and the end to write to. Programs that we start get neither.
fn pipe() -> io::Result<(OwnedHandle, OwnedHandle)> {
    let (mut read, mut write) = (ptr::null_mut(), ptr::null_mut());
    let nobody = SECURITY_ATTRIBUTES {
        nLength: mem::size_of::<SECURITY_ATTRIBUTES>() as u32,
        ..Default::default()
    };
    // SAFETY: both get a new handle, which is ours.
    unsafe {
        must(CreatePipe(&mut read, &mut write, &nobody, 0))?;
        Ok((OwnedHandle::from_raw_handle(read), OwnedHandle::from_raw_handle(write)))
    }
}

/// The rules under which a program starts.
struct Rules<'a> {
    space: Vec<usize>,
    values: std::marker::PhantomData<&'a ()>,
}

impl<'a> Rules<'a> {
    fn new(count: u32) -> io::Result<Self> {
        let mut size = 0;
        // SAFETY: the first call only says how much space the second one needs.
        unsafe { InitializeProcThreadAttributeList(ptr::null_mut(), count, 0, &mut size) };
        let mut space = vec![0_usize; size.div_ceil(mem::size_of::<usize>())];
        let list = space.as_mut_ptr().cast();
        // SAFETY: as above.
        must(unsafe { InitializeProcThreadAttributeList(list, count, 0, &mut size) })?;
        Ok(Self { space, values: std::marker::PhantomData })
    }

    /// Windows reads the value only when the program starts, so it has to stay until then.
    fn add<T>(&mut self, rule: u32, value: &'a T) -> io::Result<()> {
        let (value, size) = (ptr::from_ref(value).cast::<c_void>(), mem::size_of::<T>());
        // SAFETY: the value outlives the list, and has this size.
        must(unsafe {
            UpdateProcThreadAttribute(
                self.list(),
                0,
                rule as usize,
                value,
                size,
                ptr::null_mut(),
                ptr::null(),
            )
        })
    }

    fn list(&mut self) -> LPPROC_THREAD_ATTRIBUTE_LIST {
        self.space.as_mut_ptr().cast()
    }
}

impl Drop for Rules<'_> {
    fn drop(&mut self) {
        // SAFETY: `new` has made the list.
        unsafe { DeleteProcThreadAttributeList(self.list()) };
    }
}

/// Our own environment can hold private things. Windows needs LOCALAPPDATA to start a
/// program in a container, and SystemRoot to find its own parts.
fn environment() -> Vec<u16> {
    // In the order of the alphabet, as Windows wants it.
    let mut result = Vec::new();
    for name in ["LOCALAPPDATA", "SystemRoot"] {
        if let Some(value) = env::var_os(name) {
            result.extend(name.encode_utf16().chain(['=' as u16]));
            result.extend(wide(&value));
        }
    }
    result.extend([0, 0]);
    result
}

fn system_folder() -> io::Result<Vec<u16>> {
    let mut path = vec![0; 260];
    // SAFETY: the size is that of `path`.
    let length = unsafe { GetSystemDirectoryW(path.as_mut_ptr(), path.len() as u32) } as usize;
    must(BOOL::from(length > 0 && length < path.len()))?;
    path.truncate(length + 1);
    Ok(path)
}

/// Deletes the profiles of containers from programs that were ended before they could do it.
/// A run that is still going has a young one, which stays.
pub fn tidy() {
    const OLD: Duration = Duration::from_secs(60);
    let Some(settings) = env::var_os("LOCALAPPDATA") else { return };
    let Ok(folders) = fs::read_dir(PathBuf::from(settings).join("Packages")) else { return };
    let ours = format!("{NAME}.").to_lowercase();
    for folder in folders.flatten() {
        let name = folder.file_name();
        let is_ours = name.to_string_lossy().to_lowercase().starts_with(&ours);
        let age = folder.metadata().and_then(|about| about.created()).map(|made| made.elapsed());
        if is_ours && age.is_ok_and(|age| age.is_ok_and(|age| age > OLD)) {
            eprintln!("WHY tidy {name:?} says it is older than {OLD:?}");
            // SAFETY: the name ends with a zero.
            unsafe { DeleteAppContainerProfile(wide(&name).as_ptr()) };
        }
    }
}
