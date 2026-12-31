"""Builds the trial against the WebRTC library that app/share_part/prepare_kit.py got.

build.py <folder for the programs>. On Linux, CXX has to name clang 21 or newer. On Windows,
run it in a Visual Studio prompt.
"""

import os
import re
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
APP = HERE.parent.parent / "app"
KIT = APP / "share_part/kit/webrtc"
INCLUDE = KIT / "include"
# Not for programs that only use the library.
LEFT_OUT = re.compile(r"LIBRARY_IMPL|FORTIFY|CR_|USE_UDEV|USE_AURA|USE_GLIB|USE_OZONE")


def defines():
    first = re.search(r"^\s*defines = (.*)$", (KIT / "webrtc.ninja").read_text(), re.M)[1]
    found = re.findall(r"-D(\S+)", first.replace("\\", ""))
    return [f"-D{one}" for one in found if not LEFT_OUT.search(one)]


def main():
    out = Path(sys.argv[1]).resolve()
    out.mkdir(parents=True, exist_ok=True)
    source = HERE / "src"
    folders = [INCLUDE, INCLUDE / "third_party/abseil-cpp", INCLUDE / "third_party/libyuv/include",
               source, APP / "native"]

    def run(*command):
        subprocess.run([str(part) for part in command], check=True, cwd=out)

    if os.name == "nt":
        libraries = ["msdmo", "wmcodecdspuuid", "dmoguids", "crypt32", "iphlpapi", "ole32",
                     "secur32", "winmm", "ws2_32", "strmiids", "d3d11", "gdi32", "dxgi", "dwmapi",
                     "shcore", "user32", "advapi32", "oleaut32"]
        run("cl", "/nologo", "/std:c++20", "/O2", "/EHsc", "/MT", "/w", *defines(),
            *[f"/I{folder}" for folder in folders], source / "trial.cc",
            source / "device_windows.cc", "/Fe:trial.exe", "/link", KIT / "lib/webrtc.lib",
            *[f"{name}.lib" for name in libraries])
        return
    clang = os.environ.get("CXX", "clang++")
    parts = INCLUDE / "third_party"
    glib = subprocess.run(["pkg-config", "--libs", "glib-2.0", "gio-2.0"], check=True,
                          capture_output=True, text=True).stdout.split()
    run(clang, "-std=c++20", "-O2", "-w", *defines(), "-nostdinc++",
        f"-isystem{parts}/libc++/src/include", f"-isystem{parts}/libc++abi/src/include",
        f"-I{INCLUDE}/buildtools/third_party/libc++", *[f"-I{folder}" for folder in folders],
        source / "trial.cc", source / "device_linux.cc", "-nostdlib++", "-fuse-ld=lld",
        "-Wl,--start-group", KIT / "lib/libwebrtc.a", "-Wl,--end-group", "-lpthread", "-ldl",
        "-lrt", "-lm", "-lX11", "-lpulse-simple", "-lpulse", *glib, "-o", "trial")
    run("g++", "-std=c++20", "-O3", "-march=native", "-ffast-math", source / "room.cc", "-o",
        "room", "-lpthread")


if __name__ == "__main__":
    main()
