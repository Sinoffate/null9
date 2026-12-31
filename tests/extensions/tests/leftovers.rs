//! Windows gives each locked program a folder. None may be there for the next run. This is a
//! file of its own because the other tests start programs at the same time.
#![cfg(windows)]

use std::{env, fs, path::PathBuf};

use extension_trial::launch::Launcher;

#[test]
fn a_run_leaves_no_folder() {
    let launcher = Launcher::new(env!("CARGO_BIN_EXE_null9-extension"));
    assert_eq!(launcher.look(&wat::parse_str("(module)").unwrap()).unwrap(), []);
    let folders = PathBuf::from(env::var_os("LOCALAPPDATA").unwrap()).join("Packages");
    // Without the folder of folders, there is none of ours either.
    for folder in fs::read_dir(folders).into_iter().flatten() {
        let name = folder.unwrap().file_name().to_string_lossy().to_lowercase();
        assert!(!name.contains("null9.extension"), "{name} is still there");
    }
}
