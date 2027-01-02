#!/usr/bin/env python3
"""Make the small Android file, for the processor that nearly every phone has, from the large one.

python3 -I release/small_android.py app-release.apk null9-android-arm64.apk

It takes out what other processors need, and builds nothing again, so both hold the same app with
the same version. The result has no signature. Needs zip, and zipalign from Android's build tools.
"""

import os
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

KEPT = "arm64-v8a"


def zipalign():
    if found := shutil.which("zipalign"):
        return found
    tools = Path(os.environ.get("ANDROID_HOME", "")) / "build-tools"
    found = sorted(tools.glob("*/zipalign"), key=lambda file: [
        int(part) if part.isdigit() else 0 for part in file.parent.name.split(".")])
    if not found:
        sys.exit("zipalign is missing. It comes with Android's build tools.")
    return found[-1]


def make(large, small):
    with zipfile.ZipFile(large) as file:
        names = file.namelist()
    if not any(name.startswith(f"lib/{KEPT}/") for name in names):
        sys.exit(f"{large} has nothing for {KEPT}.")
    others = {name.split("/")[1] for name in names if name.startswith("lib/")} - {KEPT}
    with tempfile.TemporaryDirectory() as folder:
        copy = Path(folder) / "app.apk"
        shutil.copyfile(large, copy)
        if others:
            subprocess.run(
                ["zip", "-q", "-d", copy, *(f"lib/{name}/*" for name in sorted(others))], check=True)
        # What is not compressed has to start at a multiple of 4, or Android refuses the file.
        subprocess.run([zipalign(), "-f", "4", copy, small], check=True)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    make(Path(sys.argv[1]), Path(sys.argv[2]))
