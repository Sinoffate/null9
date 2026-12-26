//! Gets DeepFilterNet3's low-delay model, which is too big for the repository, and checks
//! that it is the one we measured.

use std::path::Path;
use std::process::Command;
use std::{env, fs};

use flate2::read::GzDecoder;
use sha2::{Digest, Sha256};

const ADDRESS: &str = "https://raw.githubusercontent.com/Rikorose/DeepFilterNet/7b14b895fe7fc42cab72b4a4c1e49c982bd6404b/models/DeepFilterNet3_ll_onnx.tar.gz";
const HASH: &str = "5998e58e8ba0e09bb76986ef97b84afa065a571ef282d4a1222f341e3251cf3a";

fn main() {
    println!("cargo::rerun-if-changed=build.rs");
    let folder = env::var("OUT_DIR").expect("Cargo sets this");
    let folder = Path::new(&folder);
    let archive = folder.join("model.tar.gz");

    let done = Command::new("curl")
        .args(["--fail", "--silent", "--show-error", "--location", "--retry", "3", "--output"])
        .arg(&archive)
        .arg(ADDRESS)
        .status()
        .expect("could not run curl, which downloads the noise model");
    assert!(done.success(), "could not download the noise model");

    let packed = fs::read(&archive).expect("curl just wrote it");
    let hash: String = Sha256::digest(&packed).iter().map(|byte| format!("{byte:02x}")).collect();
    assert_eq!(hash, HASH, "this is not the noise model that we measured");

    for file in tar::Archive::new(GzDecoder::new(&packed[..])).entries().unwrap() {
        let mut file = file.unwrap();
        let path = file.path().unwrap().into_owned();
        if path.extension().is_some_and(|extension| extension == "onnx") {
            file.unpack(folder.join(path.file_name().unwrap())).unwrap();
        }
    }
    fs::remove_file(archive).unwrap();
}
