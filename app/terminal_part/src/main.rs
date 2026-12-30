// Without this, Windows would open a black window for it.
#![cfg_attr(windows, windows_subsystem = "windows")]

// The settings in .cargo/ are left out when someone sets RUSTFLAGS, or builds from elsewhere.
#[cfg(all(target_env = "msvc", not(target_feature = "crt-static")))]
compile_error!("build with -Ctarget-feature=+crt-static, as in .cargo/config.toml");

fn main() {
    null9_terminal::run::run(&null9_terminal::run::Options {
        shell: None,
        refuses_administrators: true,
    });
}
