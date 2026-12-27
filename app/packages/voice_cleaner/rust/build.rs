//! Gets DeepFilterNet3's low-delay model, which is too big for the repository, and checks
//! that it is the one we measured.

use std::path::Path;
use std::process::Command;
use std::{env, fs};

use flate2::read::GzDecoder;
use sha2::{Digest, Sha256};

const ADDRESS: &str = "https://raw.githubusercontent.com/Rikorose/DeepFilterNet/7b14b895fe7fc42cab72b4a4c1e49c982bd6404b/models/DeepFilterNet3_ll_onnx.tar.gz";
const HASH: &str = "5998e58e8ba0e09bb76986ef97b84afa065a571ef282d4a1222f341e3251cf3a";
/// Next to this file, so that a clean build doesn't need the download again.
const SAVED: &str = "model/DeepFilterNet3_ll_onnx.tar.gz";

fn main() {
    println!("cargo::rerun-if-changed=build.rs");
    let folder = env::var("OUT_DIR").expect("Cargo sets this");
    let folder = Path::new(&folder);

    let packed = match fs::read(SAVED) {
        Ok(saved) if hash(&saved) == HASH => saved,
        _ => download(folder),
    };

    for file in tar::Archive::new(GzDecoder::new(&packed[..])).entries().unwrap() {
        let mut file = file.unwrap();
        let path = file.path().unwrap().into_owned();
        if path.extension().is_some_and(|extension| extension == "onnx") {
            file.unpack(folder.join(path.file_name().unwrap())).unwrap();
        }
    }
}

/// Waits for up to four minutes in all, because GitHub sometimes refuses for a while.
fn download(folder: &Path) -> Vec<u8> {
    let archive = folder.join("model.tar.gz");
    let done = Command::new("curl")
        .args(["--fail", "--silent", "--show-error", "--location"])
        .args(["--retry", "8", "--retry-all-errors", "--connect-timeout", "20", "--output"])
        .arg(&archive)
        .arg(ADDRESS)
        .status()
        .expect("could not run curl, which downloads the noise model");
    assert!(done.success(), "could not download the noise model");

    let packed = fs::read(&archive).expect("curl just wrote it");
    assert_eq!(hash(&packed), HASH, "this is not the noise model that we measured");
    // Moved, so that another build never finds half of it. Without it, the next one downloads
    // it again.
    let _ = fs::create_dir_all(Path::new(SAVED).parent().unwrap());
    if fs::rename(&archive, SAVED).is_err() {
        let _ = fs::remove_file(&archive);
    }
    packed
}

fn hash(bytes: &[u8]) -> String {
    Sha256::digest(bytes).iter().map(|byte| format!("{byte:02x}")).collect()
}
