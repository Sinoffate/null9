//! Gets Google's models for selfies, which are too big for the repository, and checks that they
//! are the ones we measured.

use std::path::Path;
use std::process::Command;
use std::{env, fs};

use sha2::{Digest, Sha256};

const FROM: &str = "https://storage.googleapis.com/mediapipe-models/image_segmenter";
const WIDE: (&str, &str) = (
    "selfie_segmenter_landscape",
    "490e9ea734313e0de10fa0cd9e3c6133e36ea4db2b7a49bde9ef019f72796b8e",
);
const SQUARE: (&str, &str) =
    ("selfie_segmenter", "191ac9529ae506ee0beefa6b2c945a172dab9d07d1e802a290a4e4038226658b");
/// Next to this file, so that a clean build doesn't need the download again.
const SAVED: &str = "model";

fn main() {
    println!("cargo::rerun-if-changed=build.rs");
    let folder = env::var("OUT_DIR").expect("Cargo sets this");
    get(WIDE, Path::new(&folder));
    if env::var_os("CARGO_FEATURE_SQUARE").is_some() {
        get(SQUARE, Path::new(&folder));
    }
}

fn get((name, hash): (&str, &str), folder: &Path) {
    let file = format!("{name}.tflite");
    let saved = Path::new(SAVED).join(&file);
    let model = match fs::read(&saved) {
        Ok(model) if hash_of(&model) == hash => model,
        _ => download(name, hash, &folder.join("download")),
    };
    fs::write(folder.join(file), &model).expect("the folder is ours");
    if !saved.exists() {
        // Moved, so that another build never finds half of it. Without it, the next one
        // downloads it again.
        let _ = fs::create_dir_all(SAVED);
        let _ = fs::rename(folder.join("download"), saved);
    }
}

/// Waits for some minutes in all, because servers sometimes refuse for a while.
fn download(name: &str, hash: &str, to: &Path) -> Vec<u8> {
    let done = Command::new("curl")
        .args(["--fail", "--silent", "--show-error", "--location"])
        .args(["--retry", "8", "--retry-all-errors", "--connect-timeout", "20", "--output"])
        .arg(to)
        .arg(format!("{FROM}/{name}/float16/1/{name}.tflite"))
        .status()
        .expect("could not run curl, which downloads the models");
    assert!(done.success(), "could not download {name}");
    let model = fs::read(to).expect("curl just wrote it");
    assert_eq!(hash_of(&model), hash, "{name} is not the model that we measured");
    model
}

fn hash_of(bytes: &[u8]) -> String {
    Sha256::digest(bytes).iter().map(|byte| format!("{byte:02x}")).collect()
}
