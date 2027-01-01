//! Gets Tesseract, Leptonica and the data of each language, which are too big for the
//! repository, checks that they are the ones that we looked at, and compiles both libraries
//! without anything that reads files or the network.

use std::{
    env, fs,
    io::Read,
    path::{Path, PathBuf},
    process::Command,
};

use flate2::read::GzDecoder;
use sha2::{Digest, Sha256};

/// Where a source comes from, and its hash once it is unzipped, because GitHub may zip it
/// differently one day.
struct Source {
    name: &'static str,
    project: &'static str,
    commit: &'static str,
    hash: &'static str,
}

/// Not the release 1.87.0, which lacks a year of fixes for its memory. See the README.
const LEPTONICA: Source = Source {
    name: "leptonica",
    project: "DanBloomberg/leptonica",
    commit: "0597961a44c9d4b17e28102b2aeab0fe14c6ebcd",
    hash: "084827017145967420d68d92e91eb13d97414fb0c1913ce12f061d08fd835723",
};
/// The release 5.5.6.
const TESSERACT: Source = Source {
    name: "tesseract",
    project: "tesseract-ocr/tesseract",
    commit: "fd17c671c51d6f752f5497345b8cd789297042a6",
    hash: "61827efc50d16168ff2612565754ba59295f13beb1b624a1594a105aefa8aaa7",
};

const DATA: &str = "https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/88169441a5a6de8aa40939d709b3db1ab4270774";
/// `src/languages.rs` builds these into the program.
const LANGUAGES: [(&str, &str); 10] = [
    ("chi_sim", "a5fcb6f0db1e1d6d8522f39db4e848f05984669172e584e8d76b6b3141e1f730"),
    ("deu", "19d219bbb6672c869d20a9636c6816a81eb9a71796cb93ebe0cb1530e2cdb22d"),
    ("eng", "7d4322bd2a7749724879683fc3912cb542f19906c83bcc1a52132556427170b2"),
    ("fra", "ced037562e8c80c13122dece28dd477d399af80911a28791a66a63ac1e3445ca"),
    ("ita", "b8f89e1e785118dac4d51ae042c029a64edb5c3ee42ef73027a6d412748d8827"),
    ("jpn", "1f5de9236d2e85f5fdf4b3c500f2d4926f8d9449f28f5394472d9e8d83b91b4d"),
    ("kor", "6b85e11d9bbf07863b97b3523b1b112844c43e713df8b66418a081fd1060b3b2"),
    ("por", "c4932b937207a9514b7514d518b931a99938c02a28a5a5a553f8599ed58b7deb"),
    ("rus", "e16e5e036cce1d9ec2b00063cf8b54472625b9e14d893a169e2b0dedeb4df225"),
    ("spa", "6f2e04d02774a18f01bed44b1111f2cd7f3ba7ac9dc4373cd3f898a40ea6b464"),
];

/// Next to this file, so that a clean build doesn't need the downloads again.
const SAVED: &str = "sources";

fn main() {
    println!("cargo::rerun-if-changed=build.rs");
    println!("cargo::rerun-if-changed=src/reader.cpp");
    let windows = env::var("CARGO_CFG_TARGET_ENV").is_ok_and(|target| target == "msvc");
    if windows {
        assert!(
            env::var("CARGO_CFG_TARGET_FEATURE").is_ok_and(|on| on.contains("crt-static")),
            "run Cargo in app/words_part, because a setting in its .cargo folder is needed"
        );
        // Windows then loads every library of the program from its own folder only.
        println!("cargo::rustc-link-arg=/DEPENDENTLOADFLAG:0x800");
    }
    let folder = PathBuf::from(env::var_os("OUT_DIR").expect("Cargo sets this"));

    for (language, hash) in LANGUAGES {
        let name = format!("{language}.traineddata");
        let data = get(&name, &format!("{DATA}/{name}"), hash, Some);
        fs::write(folder.join(name), data).expect("could not write the data of a language");
    }

    let done = folder.join("done");
    build(&LEPTONICA, &folder, &done, &LEPTONICA_WITHOUT);
    build(&TESSERACT, &folder, &done, &TESSERACT_WITHOUT);

    let mut reader = cc::Build::new();
    reader
        .cpp(true)
        .std("c++17")
        .file("src/reader.cpp")
        .flag_if_supported("/EHsc")
        .warnings(true)
        .extra_warnings(true)
        .warnings_into_errors(true);
    // Theirs have warnings.
    for headers in ["include", "include/leptonica"] {
        let headers = done.join(headers);
        if windows {
            reader.flag("/external:W0").flag(format!("/external:I{}", headers.display()));
        } else {
            reader.flag("-isystem").flag(headers.to_str().expect("a plain path"));
        }
    }
    // Not every Linux has the one that we build with.
    reader.cpp_link_stdlib_static(!windows).compile("null9_reader");

    println!("cargo::rustc-link-search=native={}", done.join("lib").display());
    for start in ["tesseract", "lept"] {
        println!("cargo::rustc-link-lib=static={}", library(&done.join("lib"), start));
    }
}

/// Every reader and writer of picture files.
const LEPTONICA_WITHOUT: [&str; 7] = [
    "-DENABLE_ZLIB=OFF",
    "-DENABLE_PNG=OFF",
    "-DENABLE_GIF=OFF",
    "-DENABLE_JPEG=OFF",
    "-DENABLE_TIFF=OFF",
    "-DENABLE_WEBP=OFF",
    "-DENABLE_OPENJPEG=OFF",
];
/// Downloads, archives, windows, its old engine, its tools, and threads of its own.
const TESSERACT_WITHOUT: [&str; 12] = [
    "-DDISABLE_CURL=ON",
    "-DDISABLE_ARCHIVE=ON",
    "-DDISABLE_TIFF=ON",
    "-DGRAPHICS_DISABLED=ON",
    "-DDISABLED_LEGACY_ENGINE=ON",
    "-DBUILD_TRAINING_TOOLS=OFF",
    "-DBUILD_TESTS=OFF",
    "-DINSTALL_CONFIGS=OFF",
    "-DOPENMP_BUILD=OFF",
    // Else it only runs on processors like the one that builds it.
    "-DENABLE_NATIVE=OFF",
    // It would try to run a program that reads a TIFF file.
    "-DLEPT_TIFF_RESULT=1",
    "-DLEPT_TIFF_RESULT__TRYRUN_OUTPUT=",
];

fn build(source: &Source, folder: &Path, done: &Path, without: &[&str]) {
    let Source { name, project, commit, hash } = source;
    let address = format!("https://codeload.github.com/{project}/tar.gz/{commit}");
    let archive = get(&format!("{name}.tar.gz"), &address, hash, |zipped| {
        let mut source = Vec::new();
        GzDecoder::new(&zipped[..]).read_to_end(&mut source).ok()?;
        Some(source)
    });
    let unpacked = folder.join(name);
    // It takes a minute, so a change in our own code doesn't build it again.
    let stamp = unpacked.join("built");
    let wanted = format!("{hash} {} {without:?}", env!("CARGO_PKG_VERSION"));
    if fs::read_to_string(&stamp).is_ok_and(|built| built == wanted) {
        return;
    }
    let _ = fs::remove_dir_all(&unpacked);
    tar::Archive::new(&archive[..]).unpack(&unpacked).expect("could not unpack a source");
    // Theirs has the name of the commit, which makes paths too long for Windows.
    let theirs = fs::read_dir(&unpacked).unwrap().next().unwrap().unwrap().path();
    let code = unpacked.join("code");
    fs::rename(theirs, &code).expect("could not rename a source");

    let made = unpacked.join("made");
    let mut prepare = Command::new("cmake");
    prepare
        .arg("-S")
        .arg(&code)
        .arg("-B")
        .arg(&made)
        .arg(format!("-DCMAKE_INSTALL_PREFIX={}", done.display()))
        .arg(format!("-DCMAKE_PREFIX_PATH={}", done.display()))
        .args([
            "-DCMAKE_INSTALL_LIBDIR=lib",
            "-DCMAKE_BUILD_TYPE=Release",
            "-DBUILD_SHARED_LIBS=OFF",
            "-DCMAKE_POSITION_INDEPENDENT_CODE=ON",
            // As the setting in .cargo does for ours.
            "-DCMAKE_POLICY_DEFAULT_CMP0091=NEW",
            "-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded",
            "-DSW_BUILD=OFF",
            "-DENABLE_CCACHE=OFF",
        ])
        .args(without);
    run(&mut prepare);
    let jobs = env::var("NUM_JOBS").unwrap_or_else(|_| "2".to_owned());
    run(Command::new("cmake").arg("--build").arg(&made).args([
        "--config",
        "Release",
        "--target",
        "install",
        "--parallel",
        &jobs,
    ]));
    fs::write(stamp, wanted).expect("could not write next to a source");
}

fn run(command: &mut Command) {
    // Cargo's own settings for `make` are not for CMake's.
    command.env_remove("MAKEFLAGS").env_remove("MFLAGS").env_remove("CARGO_MAKEFLAGS");
    let done = command.status().expect("could not run cmake, which builds Tesseract");
    assert!(done.success(), "cmake failed");
}

/// The name of a library without what comes before and after it on each system.
fn library(folder: &Path, start: &str) -> String {
    let files = fs::read_dir(folder).expect("the libraries were just installed");
    let mut names = files
        .filter_map(|file| {
            let path = file.unwrap().path();
            let ending = path.extension()?.to_str()?.to_owned();
            let name = path.file_stem()?.to_str()?.to_owned();
            let name = if ending == "a" { name.strip_prefix("lib")?.to_owned() } else { name };
            (["a", "lib"].contains(&&*ending) && name.starts_with(start)).then_some(name)
        })
        .collect::<Vec<_>>();
    assert_eq!(names.len(), 1, "expected one library {start}, not {names:?}");
    names.remove(0)
}

/// Takes the saved file if it is right, or else downloads it, for up to four minutes in all,
/// because GitHub sometimes refuses for a while.
fn get(
    name: &str,
    address: &str,
    right: &str,
    open: impl Fn(Vec<u8>) -> Option<Vec<u8>>,
) -> Vec<u8> {
    let saved = Path::new(SAVED).join(name);
    if let Some(opened) = fs::read(&saved).ok().and_then(&open)
        && hash(&opened) == right
    {
        return opened;
    }
    let new = PathBuf::from(env::var_os("OUT_DIR").unwrap()).join(name);
    let done = Command::new("curl")
        .args(["--fail", "--silent", "--show-error", "--location"])
        .args(["--retry", "8", "--retry-all-errors", "--connect-timeout", "20", "--output"])
        .arg(&new)
        .arg(address)
        .status()
        .expect("could not run curl, which downloads the sources");
    assert!(done.success(), "could not download {name}");
    let opened = open(fs::read(&new).expect("curl just wrote it")).expect("not a zipped file");
    assert_eq!(hash(&opened), right, "this is not the {name} that we looked at");
    // Moved, so that another build never finds half of it. Without it, the next one downloads
    // it again.
    let _ = fs::create_dir_all(SAVED);
    if fs::rename(&new, &saved).is_err() {
        let _ = fs::remove_file(&new);
    }
    opened
}

fn hash(bytes: &[u8]) -> String {
    Sha256::digest(bytes).iter().map(|byte| format!("{byte:02x}")).collect()
}
