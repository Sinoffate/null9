use std::os::fd::AsRawFd;

use seccompiler::{
    BpfProgram, SeccompAction, SeccompCmpArgLen, SeccompCmpOp, SeccompCondition, SeccompFilter,
    SeccompRule,
};

use crate::PROGRAM_MEMORY;

/// Seconds of work for the processor. The other half stops it sooner, unless that is gone.
const LONGEST_WORK: u64 = 4;
/// How far a call or a game goes first. 19 is the furthest.
const PATIENT: i32 = 10;

/// Gives up everything but the two pipes to the other half and some memory. There is no way back.
/// False if the system doesn't let us.
pub fn lock() -> bool {
    end_together() && drop_messages() && limit() && close_the_rest() && forbid().is_ok()
}

/// Ends this program when the other half does.
fn end_together() -> bool {
    // SAFETY: neither touches our memory. If the other half has ended before this, the pipe
    // is closed, and we end too.
    unsafe {
        libc::setpriority(libc::PRIO_PROCESS, 0, PATIENT);
        libc::prctl(libc::PR_SET_PDEATHSIG, libc::SIGKILL, 0, 0, 0) == 0
    }
}

/// Nothing of the picture goes to the disk after a crash, or to another program that looks into
/// our memory. False if the system doesn't let us.
pub fn keep_no_crashes() -> bool {
    let none = libc::rlimit { rlim_cur: 0, rlim_max: 0 };
    // SAFETY: neither touches our memory.
    unsafe {
        libc::setrlimit(libc::RLIMIT_CORE, &none) == 0
            && libc::prctl(libc::PR_SET_DUMPABLE, 0, 0, 0, 0) == 0
    }
}

fn limit() -> bool {
    let limits = [(libc::RLIMIT_AS, PROGRAM_MEMORY as u64), (libc::RLIMIT_CPU, LONGEST_WORK)];
    limits.into_iter().all(|(what, most)| {
        let most = libc::rlimit { rlim_cur: most, rlim_max: most };
        // SAFETY: it only reads `most`.
        unsafe { libc::setrlimit(what, &most) == 0 }
    })
}

/// Tesseract prints messages about the picture. They go nowhere.
fn drop_messages() -> bool {
    let Ok(nowhere) = std::fs::File::options().write(true).open("/dev/null") else {
        return false;
    };
    // SAFETY: both are open, and nothing else runs yet.
    unsafe { libc::dup2(nowhere.as_raw_fd(), libc::STDERR_FILENO) >= 0 }
}

/// Closes what may have been left open for us by mistake.
fn close_the_rest() -> bool {
    // SAFETY: nothing here uses a file other than the pipes.
    unsafe { libc::syscall(libc::SYS_close_range, 3, u32::MAX, 0) == 0 }
}

/// Allows a short list of calls to the system. Any other one ends the program at once. The
/// list has none that opens, connects or starts something, or that looks at another program.
fn forbid() -> Result<(), Box<dyn std::error::Error>> {
    let only = |place, value| {
        SeccompCondition::new(place, SeccompCmpArgLen::Dword, SeccompCmpOp::Eq, value)
    };
    // No memory that could hold new machine code. Tesseract makes none.
    let no_code = |place| {
        let exec = SeccompCmpOp::MaskedEq(libc::PROT_EXEC as u64);
        SeccompCondition::new(place, SeccompCmpArgLen::Dword, exec, 0)
    };
    let rules = [
        (libc::SYS_read, vec![SeccompRule::new(vec![only(0, libc::STDIN_FILENO as u64)?])?]),
        (
            libc::SYS_write,
            vec![
                SeccompRule::new(vec![only(0, libc::STDOUT_FILENO as u64)?])?,
                // Goes nowhere, see `drop_messages`.
                SeccompRule::new(vec![only(0, libc::STDERR_FILENO as u64)?])?,
            ],
        ),
        (libc::SYS_mmap, vec![SeccompRule::new(vec![no_code(2)?])?]),
        (libc::SYS_mprotect, vec![SeccompRule::new(vec![no_code(2)?])?]),
        (libc::SYS_mremap, vec![]),
        (libc::SYS_munmap, vec![]),
        (libc::SYS_madvise, vec![]),
        (libc::SYS_brk, vec![]),
        (libc::SYS_exit_group, vec![]),
    ];
    let filter = SeccompFilter::new(
        rules.into_iter().collect(),
        SeccompAction::KillProcess,
        SeccompAction::Allow,
        std::env::consts::ARCH.try_into()?,
    )?;
    let filter: BpfProgram = filter.try_into()?;
    // This also gives up getting more rights by starting another program.
    seccompiler::apply_filter(&filter)?;
    Ok(())
}

/// Ends the program at once, without the clean-up that the filter would forbid.
pub fn end() -> ! {
    // SAFETY: it never returns.
    unsafe { libc::_exit(0) }
}
