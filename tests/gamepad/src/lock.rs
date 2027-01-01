//! Gives up everything but reading, writing and waiting, once the gamepad exists.
//!
//! Whoever holds `uinput` could turn the gamepad into a keyboard. After this, even a taken-over
//! program can't: the kernel ends it, and the gamepad goes away with it.

use std::io;

#[cfg(not(target_arch = "x86_64"))]
compile_error!("The numbers of the system calls below are checked for x86-64 only.");

const AUDIT_ARCH_X86_64: u32 = 0xc000_003e;

const ALLOWED: [libc::c_long; 13] = [
    libc::SYS_read,
    libc::SYS_write,
    libc::SYS_close,
    libc::SYS_clock_gettime,
    libc::SYS_clock_nanosleep,
    libc::SYS_nanosleep,
    libc::SYS_restart_syscall,
    libc::SYS_rt_sigreturn,
    // To end in an orderly way.
    libc::SYS_sigaltstack,
    libc::SYS_munmap,
    libc::SYS_futex,
    libc::SYS_exit,
    libc::SYS_exit_group,
];

pub fn lock() -> io::Result<()> {
    let step =
        |code: u32, k: u32, jt: u8, jf: u8| libc::sock_filter { code: code as u16, jt, jf, k };
    let load = libc::BPF_LD | libc::BPF_W | libc::BPF_ABS;
    let equal = libc::BPF_JMP | libc::BPF_JEQ | libc::BPF_K;
    let answer = libc::BPF_RET | libc::BPF_K;

    let mut filter = vec![
        step(load, std::mem::offset_of!(libc::seccomp_data, arch) as u32, 0, 0),
        step(equal, AUDIT_ARCH_X86_64, 1, 0),
        step(answer, libc::SECCOMP_RET_KILL_PROCESS, 0, 0),
        step(load, std::mem::offset_of!(libc::seccomp_data, nr) as u32, 0, 0),
    ];
    for (i, call) in ALLOWED.iter().enumerate() {
        // Jumps over the remaining comparisons and the "kill", to the "allow".
        filter.push(step(equal, *call as u32, (ALLOWED.len() - i) as u8, 0));
    }
    filter.push(step(answer, libc::SECCOMP_RET_KILL_PROCESS, 0, 0));
    filter.push(step(answer, libc::SECCOMP_RET_ALLOW, 0, 0));

    let program = libc::sock_fprog { len: filter.len() as u16, filter: filter.as_mut_ptr() };
    // SAFETY: the first call takes plain numbers. The second reads `program` and the filter
    // behind it, which both live through the call.
    let result = unsafe {
        if libc::prctl(libc::PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) == 0 {
            libc::prctl(libc::PR_SET_SECCOMP, libc::SECCOMP_MODE_FILTER, &raw const program)
        } else {
            -1
        }
    };
    if result == 0 { Ok(()) } else { Err(io::Error::last_os_error()) }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// What becomes of a copy of this process that locks itself and then does `then`.
    fn after_lock(then: impl Fn()) -> libc::c_int {
        // SAFETY: the copy only locks itself, does one system call and ends.
        unsafe {
            let child = libc::fork();
            if child == 0 {
                if lock().is_err() {
                    libc::_exit(1);
                }
                then();
                libc::_exit(42);
            }
            let mut status = 0;
            assert_eq!(libc::waitpid(child, &mut status, 0), child);
            status
        }
    }

    #[test]
    fn may_only_read_write_and_wait() {
        // SAFETY: none of these calls touches memory of this program, but for one empty text.
        unsafe {
            let status = after_lock(|| {
                libc::write(1, c"".as_ptr().cast(), 0);
            });
            assert!(libc::WIFEXITED(status) && libc::WEXITSTATUS(status) == 42);

            let forbidden: [fn(); 5] = [
                || _ = libc::ioctl(0, 0),
                || _ = libc::open(c"/dev/null".as_ptr(), libc::O_RDONLY),
                || _ = libc::socket(libc::AF_INET, libc::SOCK_STREAM, 0),
                || _ = libc::fork(),
                || _ = libc::dup(0),
            ];
            for call in forbidden {
                let status = after_lock(call);
                assert!(libc::WIFSIGNALED(status) && libc::WTERMSIG(status) == libc::SIGSYS);
            }
        }
    }
}
