//! Windows gives each locked program a folder. None may be there for the next run. This is a
//! file of its own because the other tests start programs at the same time.
#![cfg(windows)]

use std::{env, fs, path::PathBuf};

mod program;

#[test]
fn a_run_leaves_no_folder() {
    assert!(program::read("light", "en").is_some());
    let folders = PathBuf::from(env::var_os("LOCALAPPDATA").unwrap()).join("Packages");
    // Without the folder of folders, there is none of ours either.
    for folder in fs::read_dir(folders).into_iter().flatten() {
        let name = folder.unwrap().file_name().to_string_lossy().to_lowercase();
        assert!(!name.contains("null9.words"), "{name} is still there");
    }
}
