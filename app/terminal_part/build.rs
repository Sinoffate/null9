//! Windows then loads every library of the program from its own folder only, also those that it
//! loads before our first line runs.

fn main() {
    println!("cargo::rerun-if-changed=build.rs");
    if std::env::var("TARGET").is_ok_and(|target| target.ends_with("-windows-msvc")) {
        println!("cargo::rustc-link-arg=/DEPENDENTLOADFLAG:0x800");
    }
}
