//! Gets Google's models for selfies, and checks that they are the ones we measured.

use std::path::Path;
use std::process::Command;
use std::{env, fs};

use sha2::{Digest, Sha256};

const FROM: &str = "https://storage.googleapis.com/mediapipe-models/image_segmenter";
const MODELS: [(&str, &str); 2] = [
    ("selfie_segmenter", "191ac9529ae506ee0beefa6b2c945a172dab9d07d1e802a290a4e4038226658b"),
    (
        "selfie_segmenter_landscape",
        "490e9ea734313e0de10fa0cd9e3c6133e36ea4db2b7a49bde9ef019f72796b8e",
    ),
];

fn main() {
    println!("cargo::rerun-if-changed=build.rs");
    let folder = env::var("OUT_DIR").expect("Cargo sets this");
    for (name, hash) in MODELS {
        let file = Path::new(&folder).join(format!("{name}.tflite"));
        let done = Command::new("curl")
            .args(["--fail", "--silent", "--show-error", "--location"])
            .args(["--retry", "8", "--retry-all-errors", "--connect-timeout", "20", "--output"])
            .arg(&file)
            .arg(format!("{FROM}/{name}/float16/1/{name}.tflite"))
            .status()
            .expect("could not run curl, which downloads the models");
        assert!(done.success(), "could not download {name}");
        let found: String = Sha256::digest(fs::read(&file).expect("curl just wrote it"))
            .iter()
            .map(|byte| format!("{byte:02x}"))
            .collect();
        assert_eq!(found, hash, "{name} is not the model that we measured");
    }
}
