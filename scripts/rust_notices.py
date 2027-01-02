#!/usr/bin/env python3
"""Collects the licence notices of all Rust code in the app into app/licenses/rust.txt.

Flutter adds that file to the app's licence page. Run this after a change in a Cargo.lock
or of the Rust version. With --check it changes nothing, and fails if the file is out of
date. It needs the part of Rust that holds the source of its standard library, and the
parts of the share part that Cargo doesn't fetch:

    rustup component add rust-src
    python3 -I app/share_part/prepare_kit.py
"""

import hashlib
import json
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RESULT = ROOT / "app/licenses/rust.txt"
GIVEN = ROOT / "app/licenses/given"

COMPUTERS = ["x86_64-pc-windows-msvc", "x86_64-unknown-linux-gnu"]
PHONES = ["aarch64-linux-android", "armv7-linux-androideabi", "x86_64-linux-android"]
# Each library that the app ships, and the systems that it is built for.
LIBRARIES = {
    "call-keys/bridge": COMPUTERS + PHONES,
    "app/packages/voice_cleaner/rust": COMPUTERS,
    "app/packages/camera_background/rust": COMPUTERS,
    "app/packages/soundboard/rust": COMPUTERS,
    "app/packages/speech/rust": COMPUTERS,
    "app/packages/call_recorder/rust": COMPUTERS,
    "app/packages/voice_messages/rust": COMPUTERS + PHONES,
    "app/share_part": COMPUTERS,
    "app/terminal_part": COMPUTERS,
    "app/words_part": COMPUTERS,
}
# What app/share_part/prepare_kit.py gets. Cargo sees our patched kit as our own code.
KIT = ROOT / "app/share_part/kit"

# Crates that are published without the text of their licence. The texts come from their
# repositories, at the commit that the crate was made from. anymap3, from_variants and
# hpke-rs only name their licences there too, so theirs are the standard texts.
WITHOUT_A_LICENCE = {
    "anymap3": "anymap3",
    "bmrng": "bmrng",
    "dart-sys": "dart-sys",
    "device-info": "livekit",
    "flatbuffers": "flatbuffers",
    "flutter_rust_bridge": "flutter_rust_bridge",
    "from_variants": "from_variants",
    "hpke-rs": "hpke-rs",
    "hpke-rs-crypto": "hpke-rs",
    "hpke-rs-rust-crypto": "hpke-rs",
    "is": "str0m",
    "libcrux-intrinsics": "libcrux",
    "libcrux-secrets": "libcrux",
    "libcrux-sha3": "libcrux",
    "libcrux-traits": "libcrux",
    "libwebrtc": "livekit",
    "livekit": "livekit",
    "livekit-common": "livekit",
    "livekit-data-stream": "livekit",
    "livekit-datatrack": "livekit",
    "livekit-net": "livekit",
    "livekit-protocol": "livekit",
    "livekit-region": "livekit",
    "livekit-rpc": "livekit",
    "livekit-signaling": "livekit",
    "nom-language": "nom-language",
    "openmls": "openmls",
    "openmls_basic_credential": "openmls",
    "openmls_memory_storage": "openmls",
    "openmls_rust_crypto": "openmls",
    "openmls_sqlite_storage": "openmls",
    "openmls_traits": "openmls",
    "pbjson": "pbjson",
    "pbjson-types": "pbjson",
    "refinery": "refinery",
    "refinery-core": "refinery",
    "str0m-proto": "str0m",
    "str0m-rust-crypto": "str0m",
    "tract-extra": "tract",
    "tract-tflite": "tract",
    "tract-transformers": "tract",
}

# Crates that only help to build, but bring C code that ends up in the app. Cargo doesn't count
# them as part of it.
BUILT_IN = {
    "openssl-src": ("OpenSSL", ["openssl/LICENSE.txt"]),
    "sqlcipher-src": ("SQLCipher", ["sqlcipher/LICENSE-sqlcipher"]),
}

# The notices of Opus and seccompiler stay out of the repository. scripts/opus_notice.sh puts
# these very texts into the app.
ADDED_LATER = {
    "01e1167d54a096d123cf6dfbbeb19587278845c6481d2d66d545669846079551",
    "051a73a9b3811f17c6b6ba5659d0258cee303a47af0e79ec4b05e6566e021750",
}

STANDARD_LIBRARY = "Rust standard library"
# Parts of it with notices of their own, from the folder of its source.
STANDARD_LIBRARY_NOTICES = [
    "library/backtrace/LICENSE-MIT",
    "library/compiler-builtins/LICENSE.txt",
    "library/portable-simd/LICENSE-MIT",
    "library/stdarch/LICENSE-MIT",
    "src/llvm-project/libunwind/LICENSE.TXT",
]
# And from the folder of its documents, for its tables of characters.
UNICODE_NOTICE = "share/doc/rust/licenses/Unicode-3.0.txt"

NOTICE = re.compile(r"(un)?licen[cs]e|copying|copyright|notice", re.IGNORECASE)
# Some crates keep one file for each licence here, with the name of the licence.
LICENCES = "LICENSES"
# A file can also only say where to find the licence. These are in the licences themselves.
WHOLE_LICENCE = re.compile(
    r"Permission is hereby granted, free of charge"
    r"|TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION"
    r"|Redistribution and use in source and binary forms"
    r"|Permission is granted to anyone to use this software"
    r"|Mozilla Public License Version 2\.0"
    r"|Permission to use, copy, modify, and/or distribute this software"
)
# What Flutter puts between two notices.
SEPARATOR = "\n" + "-" * 80 + "\n"


def run(*command, folder, **more):
    done = subprocess.run(
        command, cwd=folder, stdout=subprocess.PIPE, encoding="utf-8", check=True, **more
    )
    return done.stdout


def shipped_crates(folder, systems, *options, **more):
    """The packages that end up in the library, without those that only help to build it."""
    metadata = json.loads(
        run(
            "cargo", "metadata", "--locked", "--format-version", "1", *options,
            folder=folder, **more,
        )
    )
    packages = {(package["name"], package["version"]): package for package in metadata["packages"]}
    found = set()
    for system in systems:
        tree = run(
            "cargo", "tree", "--locked", "--edges", "normal,no-proc-macro", "--target", system,
            "--prefix", "none", "--format", "{p}", *options, folder=folder, **more,
        )
        for line in filter(None, tree.splitlines()):
            name, version = line.split()[:2]
            found.add((name, version.removeprefix("v")))
    return [packages[crate] for crate in sorted(found)]


def notices_of(package, unused):
    """The texts in a crate that name its licence or its authors."""
    folder = Path(package["manifest_path"]).parent
    files = sorted(
        path
        for path in folder.rglob("*")
        if path.is_file() and (NOTICE.match(path.name) or path.parent == folder / LICENCES)
    )
    # A program that is called something like "license.rs" is no notice.
    files = [path for path in files if path.suffix not in (".rs", ".py", ".toml")]
    texts = [path.read_text(encoding="utf-8") for path in files]
    if not any(is_whole_licence(path, folder) for path in files):
        name = package["name"]
        if name not in WITHOUT_A_LICENCE:
            sys.exit(
                f"{name} {package['version']} comes without the text of its licence. Get it from its "
                f"repository, {package['repository']}, and add it to {Path(__file__).name}."
            )
        unused.discard(name)
        texts.append((GIVEN / f"{WITHOUT_A_LICENCE[name]}.txt").read_text(encoding="utf-8"))
    return texts


def is_whole_licence(path, folder):
    """Whether this is for the whole crate, and more than the name of a licence."""
    text = " ".join(path.read_text(encoding="utf-8").split())
    return path.parent in (folder, folder / LICENCES) and WHOLE_LICENCE.search(text)


def tidy(text):
    lines = [line.rstrip() for line in text.replace("\r\n", "\n").replace("\f", "").split("\n")]
    # Flutter would take such a line as the start of another notice.
    lines = ["-" * 79 if line == "-" * 80 else line for line in lines]
    return "\n".join(lines).strip("\n")


def collect():
    notices = {}  # From the text without its spacing, to the text and whose it is.

    def add(name, text):
        text = tidy(text)
        _, names = notices.setdefault(" ".join(text.split()), (text, set()))
        names.add(name)

    unused = set(WITHOUT_A_LICENCE)
    source_wanted = set()
    if not KIT.is_dir():
        sys.exit("Run app/share_part/prepare_kit.py first.")
    for library, systems in LIBRARIES.items():
        for package in shipped_crates(ROOT / library, systems):
            is_from_kit = KIT in Path(package["manifest_path"]).parents
            if package["source"] is None and not is_from_kit:
                continue  # Our own.
            for text in notices_of(package, unused):
                if hashlib.sha256(text.encode()).hexdigest() not in ADDED_LATER:
                    add(package["name"], text)
            if "MPL" in (package["license"] or ""):
                source_wanted.add((package["name"], package["version"]))
    if unused:
        sys.exit(f"No longer needed in {Path(__file__).name}: {', '.join(sorted(unused))}")

    metadata = json.loads(
        run("cargo", "metadata", "--locked", "--format-version", "1",
            folder=ROOT / "call-keys/bridge")
    )
    for crate, (name, files) in BUILT_IN.items():
        for package in metadata["packages"]:
            if package["name"] == crate:
                for path in files:
                    folder = Path(package["manifest_path"]).parent
                    add(name, (folder / path).read_text(encoding="utf-8"))
                break
        else:
            sys.exit(f"No longer needed in {Path(__file__).name}: {crate}")

    # The licence asks us to say where the source code is.
    for name, version in source_wanted:
        add(name, f"Null9 uses {name} {version} unchanged. Its source code is at\n"
                  f"https://crates.io/crates/{name}/{version}")

    # It comes with the notices of everything in it. The one of Opus stays out of the
    # repository: scripts/opus_notice.sh puts it into the app.
    webrtc = (KIT / "webrtc/LICENSE.md").read_text(encoding="utf-8")
    webrtc, count = re.subn(r"^# opus\n```\n.*?^```\n+", "", webrtc, flags=re.M | re.S)
    if count != 1:
        sys.exit("The notice of Opus is not where it was in the notices of WebRTC.")
    add("WebRTC", webrtc)

    # Every Rust library holds a part of the standard library, and of the crates in that.
    sysroot = Path(run("rustc", "--print", "sysroot", folder=ROOT / "call-keys/bridge").strip())
    source = sysroot / "lib/rustlib/src/rust"
    if not source.is_dir():
        sys.exit("The source of Rust's standard library is missing. See the top of this file.")
    add(STANDARD_LIBRARY, (GIVEN / "rust-standard-library.txt").read_text(encoding="utf-8"))
    for path in STANDARD_LIBRARY_NOTICES:
        add(STANDARD_LIBRARY, (source / path).read_text(encoding="utf-8"))
    add(STANDARD_LIBRARY, (sysroot / UNICODE_NOTICE).read_text(encoding="utf-8"))
    # Only a nightly Cargo reads its Cargo.toml, unless told that this is fine. Nothing is built.
    environment = {**os.environ, "RUSTC_BOOTSTRAP": "1"}
    crates = shipped_crates(
        source / "library/std", COMPUTERS + PHONES, "--features", "backtrace,panic-unwind",
        env=environment,
    )
    for package in crates:
        if package["source"] is not None:
            for text in notices_of(package, unused):
                add(package["name"], text)

    entries = ["\n".join(sorted(names)) + "\n\n" + text for text, names in notices.values()]
    return SEPARATOR.join(sorted(entries)) + "\n"


def main():
    notices = collect()
    if sys.argv[1:] == ["--check"]:
        if not RESULT.exists() or RESULT.read_text(encoding="utf-8") != notices:
            sys.exit(f"{RESULT.relative_to(ROOT)} is out of date. Run scripts/rust_notices.py.")
        print("The notices are up to date.")
    elif sys.argv[1:]:
        sys.exit(__doc__)
    else:
        RESULT.write_text(notices, encoding="utf-8", newline="\n")
        print(f"Wrote {RESULT.relative_to(ROOT)}.")


if __name__ == "__main__":
    main()
