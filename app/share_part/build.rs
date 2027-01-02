//! Builds what records sound, what captures on Windows, and what encodes on the graphics card.
//! All of it is in C++.

use std::path::Path;

fn main() {
    println!("cargo::rerun-if-changed=build.rs");
    let native = Path::new("../native");
    let is_windows = std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows");
    build_recorder(&native.join("share_sound"), is_windows);
    if is_windows {
        build_card(native);
    } else {
        build_linux_card(&native.join("hw_share"));
    }
}

fn build_recorder(sound: &Path, is_windows: bool) {
    let ours = Path::new("src/recorder");
    for folder in [sound, ours] {
        println!("cargo::rerun-if-changed={}", folder.display());
    }
    let (system, libraries): (_, &[_]) = if is_windows {
        ("windows.cc", &["mmdevapi", "ole32", "runtimeobject", "user32", "winmm"])
    } else {
        ("linux.cc", &["pulse", "xcb"])
    };
    // As in its CMakeLists.txt.
    let mut build = cc::Build::new();
    build
        .cpp(true)
        .std("c++17")
        .flag_if_supported("/EHsc")
        .include(sound)
        .files([sound.join("mixer.cc"), sound.join(system), ours.join("recorder.cc")])
        .warnings(true)
        .extra_warnings(true)
        .warnings_into_errors(true);
    if is_windows {
        build.define("NOMINMAX", None).define("UNICODE", None).define("_UNICODE", None);
    }
    build.compile("null9_recorder");
    for library in libraries {
        println!("cargo::rustc-link-lib={library}");
    }
}

fn build_card(native: &Path) {
    let ours = Path::new("src/capture/windows");
    let [hdr, hw] = ["hdr_share", "hw_share"].map(|name| native.join(name));
    for folder in [&hdr, &hw, &ours.to_path_buf()] {
        println!("cargo::rerun-if-changed={}", folder.display());
    }
    let mut build = cc::Build::new();
    if std::env::var_os("CARGO_FEATURE_TEST_ENCODER").is_some() {
        build.define("NULL9_TEST_ENCODER", None);
    }
    // As in the CMakeLists.txt of both.
    build
        .cpp(true)
        .std("c++20")
        .flag("/EHsc")
        .flag("/external:W0")
        .flag("/external:Ikit/nvenc")
        .define("NOMINMAX", None)
        .define("UNICODE", None)
        .define("_UNICODE", None)
        .includes([&hdr, &hw])
        .files(["displays.cc", "hdr_share.cc", "to_sdr.cc"].map(|name| hdr.join(name)))
        .files(
            ["media_foundation.cc", "nvenc.cc", "small_picture.cc", "to_nv12.cc"]
                .map(|name| hw.join(name)),
        )
        .files(["card.cc", "line.cc", "sign.cc"].map(|name| ours.join(name)))
        .warnings(true)
        .extra_warnings(true)
        .warnings_into_errors(true)
        .compile("null9_card");
    for library in [
        "d3d11",
        "d3dcompiler",
        "dwmapi",
        "dxgi",
        "gdi32",
        "mfplat",
        "mfuuid",
        "ole32",
        "runtimeobject",
        "strmiids",
        "user32",
        "winmm",
    ] {
        println!("cargo::rustc-link-lib={library}");
    }
}

fn build_linux_card(hw: &Path) {
    let ours = Path::new("src/capture/linux");
    for folder in [hw, ours] {
        println!("cargo::rerun-if-changed={}", folder.display());
    }
    let linux = hw.join("linux");
    // As in its CMakeLists.txt. The kit has the headers of VA-API for itself.
    let mut build = cc::Build::new();
    build
        .cpp(true)
        .std("c++17")
        .include(&linux)
        .files(["h264_headers.cc", "nvenc.cc", "vaapi.cc"].map(|name| linux.join(name)))
        .file(ours.join("card.cc"))
        .warnings(true)
        .extra_warnings(true)
        .warnings_into_errors(true);
    for folder in ["kit/nvenc", "kit/va"] {
        build.flag("-isystem").flag(folder);
    }
    build.compile("null9_card");
}
