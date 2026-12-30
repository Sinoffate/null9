//! Gets the voice for Linux, Flite, which is too big for the repository, checks that it is
//! the one that we looked at, and compiles what Null9 needs of it. Windows has its own voices.

fn main() {
    println!("cargo::rerun-if-changed=build.rs");
    #[cfg(not(windows))]
    flite::build();
}

#[cfg(not(windows))]
mod flite {
    use std::path::{Path, PathBuf};
    use std::process::Command;
    use std::{env, fs};

    use flate2::read::GzDecoder;
    use sha2::{Digest, Sha256};
    use std::io::Read;

    const ADDRESS: &str =
        "https://codeload.github.com/festvox/flite/tar.gz/6c9f20dc915b17f5619340069889db0aa007fcdc";
    /// Of the archive once it is unzipped, because GitHub may zip it differently one day.
    const HASH: &str = "07cadb0cc7a479aba8f2e8ad063eb250f37fb40407619827d70862fb4f8b0a42";
    /// Next to this file, so that a clean build doesn't need the download again.
    const SAVED: &str = "flite/source.tar.gz";

    /// Flite's code for sound cards, the network and its own programs stays out.
    const PARTS: [(&str, &[&str]); 11] = [
        ("src/cg", &["cst_cg", "cst_mlpg", "cst_mlsa", "cst_spamf0", "cst_vc"]),
        ("src/hrg", &["cst_ffeature", "cst_item", "cst_relation", "cst_utterance"]),
        ("src/lexicon", &["cst_lexicon", "cst_lts"]),
        ("src/regex", &["cst_regex", "regexp"]),
        ("src/speech", &["cst_lpcres", "cst_track", "cst_wave"]),
        ("src/stats", &["cst_cart"]),
        (
            "src/synth",
            &["cst_ffeatures", "cst_phoneset", "cst_synth", "cst_utt_utils", "cst_voice"],
        ),
        (
            "src/utils",
            &[
                "cst_alloc",
                "cst_endian",
                "cst_features",
                "cst_file_stdio",
                "cst_string",
                "cst_tokenstream",
                "cst_val",
                "cst_val_const",
                "cst_val_user",
            ],
        ),
        (
            "lang/cmulex",
            &[
                "cmu_lex",
                "cmu_lex_data",
                "cmu_lex_entries",
                "cmu_lts_model",
                "cmu_lts_rules",
                "cmu_postlex",
            ],
        ),
        // These two whole.
        ("lang/cmu_us_slt", &[]),
        ("lang/usenglish", &[]),
    ];
    const HEADERS: [&str; 5] =
        ["include", "lang/usenglish", "lang/cmulex", "lang/cmu_us_slt", "src/cg"];

    pub fn build() {
        println!("cargo::rerun-if-changed=src/flite.c");
        let folder = PathBuf::from(env::var("OUT_DIR").expect("Cargo sets this"));

        let source = match fs::read(SAVED).ok().and_then(|saved| unzip(&saved)) {
            Some(saved) if hash(&saved) == HASH => saved,
            _ => download(&folder),
        };
        let unpacked = folder.join("flite");
        let _ = fs::remove_dir_all(&unpacked);
        tar::Archive::new(&source[..]).unpack(&unpacked).expect("could not unpack Flite");
        let root = fs::read_dir(&unpacked).unwrap().next().unwrap().unwrap().path();

        let headers = HEADERS.map(|part| root.join(part));
        // Its code counts on numbers that wrap around, and on looking at memory in two ways.
        let compiler = || {
            let mut compiler = cc::Build::new();
            compiler.includes(&headers).opt_level(2).flag("-fwrapv").flag("-fno-strict-aliasing");
            compiler
        };
        let mut voice = compiler();
        for (part, names) in PARTS {
            let part = root.join(part);
            if names.is_empty() {
                voice.files(all_code(&part));
            }
            voice.files(names.iter().map(|name| part.join(name).with_extension("c")));
        }
        // Ours comes first, because it needs the other.
        compiler()
            .file("src/flite.c")
            .extra_warnings(true)
            .warnings_into_errors(true)
            .compile("null9_flite");
        voice.warnings(false).flag("-w").compile("flite");
        println!("cargo::rustc-link-lib=m");
    }

    fn all_code(folder: &Path) -> Vec<PathBuf> {
        let mut code: Vec<_> = fs::read_dir(folder)
            .unwrap()
            .map(|file| file.unwrap().path())
            .filter(|path| path.extension().is_some_and(|extension| extension == "c"))
            .collect();
        code.sort();
        code
    }

    /// Waits for up to four minutes in all, because GitHub sometimes refuses for a while.
    fn download(folder: &Path) -> Vec<u8> {
        let archive = folder.join("source.tar.gz");
        let done = Command::new("curl")
            .args(["--fail", "--silent", "--show-error", "--location"])
            .args(["--retry", "8", "--retry-all-errors", "--connect-timeout", "20", "--output"])
            .arg(&archive)
            .arg(ADDRESS)
            .status()
            .expect("could not run curl, which downloads Flite");
        assert!(done.success(), "could not download Flite");

        let zipped = fs::read(&archive).expect("curl just wrote it");
        let source = unzip(&zipped).expect("this is not a zipped file");
        assert_eq!(hash(&source), HASH, "this is not the Flite that we looked at");
        // Moved, so that another build never finds half of it. Without it, the next one
        // downloads it again.
        let _ = fs::create_dir_all(Path::new(SAVED).parent().unwrap());
        if fs::rename(&archive, SAVED).is_err() {
            let _ = fs::remove_file(&archive);
        }
        source
    }

    fn unzip(zipped: &[u8]) -> Option<Vec<u8>> {
        let mut source = Vec::new();
        GzDecoder::new(zipped).read_to_end(&mut source).ok()?;
        Some(source)
    }

    fn hash(bytes: &[u8]) -> String {
        Sha256::digest(bytes).iter().map(|byte| format!("{byte:02x}")).collect()
    }
}
