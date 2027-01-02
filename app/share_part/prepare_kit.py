#!/usr/bin/env python3
"""Gets the foreign parts of the share part into kit/, and checks their hashes.

- LiveKit's Rust kit, its two connections to WebRTC, and the encryption for the connection
  from OBS, each with our small patch from patches/.
- NVIDIA's description of its driver's functions.
- The WebRTC library. Without this, the kit's own build downloads it unchecked.
- For Linux, the headers of VA-API, which come with that library.
- For Linux, one file of that library's source with our small patch, and the headers it needs.

Run it before the first build, and after a change here or in patches/.
"""

import hashlib
import io
import platform
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.error
import urllib.request
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
KIT = HERE / "kit"

# The version and hash of each patched crate. The hash is from the crates.io index, and
# Cargo.lock would hold it if we did not patch the crate.
CRATES = {
    "libwebrtc": ("0.5.2", "d5b5ed20500bf16a6b0574153de34bc487f5c50a54a0d8ac84d44c7e8a8f4cea"),
    "livekit": ("0.15.0", "fbf8598a862e3e47b872dc1352c0f532feac5e9904a11476d02d546f47d00b6f"),
    "str0m-rust-crypto": ("0.7.0", "298554811ee24adbfee0bf8628c2e220989543c83c55c3869437dc1f3a43e340"),
    "webrtc-sys": ("0.4.2", "1b84005da1a0089470a5f3ff18b99ac1166f8feee5bd5d6e802059697befba09"),
}

# Our own files that a patch uses. They go into the folder of the same name in include/.
ADDED = {
    "webrtc-sys": [
        HERE.parent / "native/av1_frames/av1_frames.h",
        HERE.parent / "native/av1_frames/av1_steps.h",
    ],
}

# The version that webrtc-sys names in WEBRTC_TAG, as downloaded on 2026-12-27.
WEBRTC_TAG = "webrtc-a6e4448"
WEBRTC_URL = f"https://github.com/livekit/rust-sdks/releases/download/{WEBRTC_TAG}"
WEBRTC = {
    "Linux": (
        "linux-x64-release",
        "f132b5744dc5b3d0a4a5cf5e06b8331a0a71fc955e73901cacb9f0ca027031fa",
    ),
    "Windows": (
        "win-x64-release",
        "464c2aff2ff84f78e08c205a21cff82ef093a2532cf0bd800bb34347a0f0360c",
    ),
}

# What reads a share from PipeWire, from the branch m150_release that the library was built from.
# It has to change together with WEBRTC_TAG.
SCREENCAST_URL = (
    "https://raw.githubusercontent.com/webrtc-sdk/webrtc/"
    "02b23792db1a0b33902ef2a9fa6707c9b01e5966/"
    "modules/desktop_capture/linux/wayland/shared_screencast_stream.cc"
)
SCREENCAST_SHA256 = "ac52752731847d9e66ff45b2e80ac56e77746b5b9cb63b5835d4552eadc1092e"

# NVIDIA's header, under the MIT licence, as FFmpeg keeps it. The same as in
# ../native/hw_share/CMakeLists.txt, where a comment says more.
NVENC_URL = (
    "https://raw.githubusercontent.com/FFmpeg/nv-codec-headers/n12.0.16.1/"
    "include/ffnvcodec/nvEncodeAPI.h"
)
NVENC_SHA256 = "808db2a21232839ee8a6057601f1964e90b20385f6dbf080f3cd33f6470c66c4"


def fetch(url: str) -> bytes:
    """Tries again when the server is busy, as GitHub's now and then is."""
    for wait in (5, 20, 60):
        try:
            with urllib.request.urlopen(url, timeout=300) as answer:
                return answer.read()
        except urllib.error.HTTPError as error:
            if error.code < 500:
                raise
            print(f"{url} answers {error.code}. Trying again in {wait} s.")
        time.sleep(wait)
    with urllib.request.urlopen(url, timeout=300) as answer:
        return answer.read()


def download(url: str, sha256: str) -> bytes:
    data = fetch(url)
    found = hashlib.sha256(data).hexdigest()
    if found != sha256:
        sys.exit(f"{url} has the hash {found}, not {sha256}.")
    return data


def replace(name: str, stamp: str, fill) -> None:
    """Fills kit/<name>, unless what is there was made from the same parts."""
    target = KIT / name
    mark = KIT / f"{name}.stamp"
    if target.is_dir() and mark.is_file() and mark.read_text() == stamp:
        return
    mark.unlink(missing_ok=True)
    shutil.rmtree(target, ignore_errors=True)
    with tempfile.TemporaryDirectory(dir=KIT) as folder:
        fill(Path(folder)).rename(target)
    mark.write_text(stamp)


def apply(patch: Path, folder: Path) -> None:
    # No fuzz: a patch that does not fit exactly must stop the build.
    subprocess.run(
        ["patch", "--strip=1", "--fuzz=0", "--batch", "--input", str(patch)],
        cwd=folder,
        check=True,
    )


def get_crate(name: str, version: str, sha256: str) -> None:
    patch = HERE / "patches" / f"{name}-{version}.patch"

    def fill(folder: Path) -> Path:
        data = download(f"https://static.crates.io/crates/{name}/{name}-{version}.crate", sha256)
        with tarfile.open(fileobj=io.BytesIO(data)) as archive:
            archive.extractall(folder, filter="data")
        source = folder / f"{name}-{version}"
        apply(patch, source)
        for file in added:
            target = source / "include" / file.parent.name
            target.mkdir(exist_ok=True)
            shutil.copy(file, target)
        return source

    added = ADDED.get(name, [])
    ours = [hashlib.sha256(file.read_bytes()).hexdigest() for file in (patch, *added)]
    replace(name, " ".join([sha256, *ours]), fill)


def main() -> None:
    KIT.mkdir(exist_ok=True)

    webrtc, webrtc_sha256 = WEBRTC[platform.system()]

    def fill_webrtc(folder: Path) -> Path:
        data = download(f"{WEBRTC_URL}/webrtc-{webrtc}.zip", webrtc_sha256)
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            archive.extractall(folder)
        return folder / webrtc

    for name, (version, sha256) in CRATES.items():
        get_crate(name, version, sha256)
    replace("webrtc", webrtc_sha256, fill_webrtc)

    def fill_nvenc(folder: Path) -> Path:
        target = folder / "nvenc"
        target.mkdir()
        (target / "nvEncodeAPI.h").write_bytes(download(NVENC_URL, NVENC_SHA256))
        return target

    replace("nvenc", NVENC_SHA256, fill_nvenc)

    # Only parts of it, because the rest of that folder is an older system's.
    system = KIT / "webrtc/include/build/linux/debian_bullseye_amd64-sysroot/usr/include"
    screencast = HERE / "patches/screencast.patch"

    def fill_va(folder: Path) -> Path:
        shutil.copytree(system / "va", folder / "va/va")
        return folder / "va"

    def fill_screencast(folder: Path) -> Path:
        target = folder / "screencast"
        target.mkdir()
        name = SCREENCAST_URL.rpartition("/")[2]
        (target / name).write_bytes(download(SCREENCAST_URL, SCREENCAST_SHA256))
        apply(screencast, target)
        pipewire = ("pipewire-0.3/pipewire", "spa-0.2/spa")
        for headers in (*pipewire, "libdrm", "EGL", "GL", "KHR", "X11"):
            shutil.copytree(system / headers, target / Path(headers).name)
        shutil.copy(system / "gbm.h", target)
        return target

    if platform.system() == "Linux":
        replace("va", webrtc_sha256, fill_va)
        ours = hashlib.sha256(screencast.read_bytes()).hexdigest()
        replace("screencast", f"{webrtc_sha256} {SCREENCAST_SHA256} {ours}", fill_screencast)


if __name__ == "__main__":
    main()
