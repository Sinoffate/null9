//! Builds what captures and encodes on Windows, which is in C++.

use std::path::Path;

fn main() {
    println!("cargo::rerun-if-changed=build.rs");
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("windows") {
        return;
    }
    let native = Path::new("../native");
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
        .files(["media_foundation.cc", "nvenc.cc", "to_nv12.cc"].map(|name| hw.join(name)))
        .file(ours.join("card.cc"))
        .warnings(true)
        .extra_warnings(true)
        .warnings_into_errors(true)
        .compile("null9_card");
    for library in [
        "d3d11",
        "d3dcompiler",
        "dxgi",
        "mfplat",
        "mfuuid",
        "ole32",
        "runtimeobject",
        "strmiids",
        "user32",
    ] {
        println!("cargo::rustc-link-lib={library}");
    }
}
