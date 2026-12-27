#!/usr/bin/env python3
"""Gets the two foreign parts of the share part into kit/, and checks their hashes.

- LiveKit's Rust kit, with our small patch from patches/.
- The WebRTC library. Without this, the kit's own build downloads it unchecked.

Run it before the first build, and after a change here or in patches/.
"""

import hashlib
import io
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
KIT = HERE / "kit"

# From the crates.io index, which Cargo.lock would hold if we did not patch it.
KIT_VERSION = "0.15.0"
KIT_URL = f"https://static.crates.io/crates/livekit/livekit-{KIT_VERSION}.crate"
KIT_SHA256 = "fbf8598a862e3e47b872dc1352c0f532feac5e9904a11476d02d546f47d00b6f"

# The version that webrtc-sys names in WEBRTC_TAG, as downloaded on 2026-12-27.
WEBRTC_TAG = "webrtc-a6e4448"
WEBRTC_URL = (
    "https://github.com/livekit/rust-sdks/releases/download/"
    f"{WEBRTC_TAG}/webrtc-linux-x64-release.zip"
)
WEBRTC_SHA256 = "f132b5744dc5b3d0a4a5cf5e06b8331a0a71fc955e73901cacb9f0ca027031fa"


def download(url: str, sha256: str) -> bytes:
    with urllib.request.urlopen(url, timeout=300) as answer:
        data = answer.read()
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


def main() -> None:
    KIT.mkdir(exist_ok=True)
    patch = HERE / "patches" / f"livekit-{KIT_VERSION}.patch"

    def fill_livekit(folder: Path) -> Path:
        data = download(KIT_URL, KIT_SHA256)
        with tarfile.open(fileobj=io.BytesIO(data)) as archive:
            archive.extractall(folder, filter="data")
        source = folder / f"livekit-{KIT_VERSION}"
        # No fuzz: a patch that does not fit exactly must stop the build.
        subprocess.run(
            ["patch", "--strip=1", "--fuzz=0", "--batch", "--input", str(patch)],
            cwd=source,
            check=True,
        )
        return source

    def fill_webrtc(folder: Path) -> Path:
        data = download(WEBRTC_URL, WEBRTC_SHA256)
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            archive.extractall(folder)
        return folder / "linux-x64-release"

    patch_hash = hashlib.sha256(patch.read_bytes()).hexdigest()
    replace("livekit", f"{KIT_SHA256} {patch_hash}", fill_livekit)
    replace("webrtc", WEBRTC_SHA256, fill_webrtc)


if __name__ == "__main__":
    main()
