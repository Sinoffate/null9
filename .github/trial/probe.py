"""Trial, never merged: what lets an Android emulator hear something?"""
import array, math, os, subprocess, sys, time
sys.path.insert(0, "tests/battery")
import microphone
ADB = os.environ["ANDROID_HOME"] + "/platform-tools/adb"
def sh(*c, **k):
    d = subprocess.run(c, capture_output=True, text=True, **k); return (d.stdout + d.stderr).strip()
def adb(c): return sh(ADB, "shell", c)
tone = array.array("h", (int(9000 * math.sin(i * 440 * 2 * math.pi / 48000)) for i in range(48000))).tobytes()
def loud(tag):
    adb("tinycap /data/local/tmp/x.wav -D 0 -d 0 -r 48000 -c 1 -b 16 -p 480 -n 4 -T 3")
    sh(ADB, "pull", "/data/local/tmp/x.wav", "/tmp/x.wav")
    data = open("/tmp/x.wav", "rb").read()[44:]
    s = array.array("h", data[:len(data) // 2 * 2])
    print("   ", tag, len(s), "samples, loudest", max(map(abs, s), default=None), flush=True)
class Counting(microphone.Microphone):
    n = 0
    def _packets(self):
        for p in super()._packets():
            self.n += 1; yield p
host = subprocess.Popen(["pacat", "-d", "moves-voice", "--raw", "--rate=48000", "--channels=1", "--format=s16le"], stdin=subprocess.PIPE)
import threading
def feed():
    while True: host.stdin.write(tone)
threading.Thread(target=feed, daemon=True).start()
base = {**os.environ, "PULSE_SINK": "moves", "PULSE_SOURCE": "moves-voice.monitor"}
for name, extra, env in (
    ("host audio allowed", ["-allow-host-audio"], {}),
    ("plain", [], {}),
    ("asked for pa", ["-allow-host-audio", "-audio", "pa"], {}),
    ("no driver", [], {"QEMU_AUDIO_DRV": "none"}),
    ("wav driver", [], {"QEMU_AUDIO_DRV": "wav", "QEMU_WAV_PATH": "/tmp/out.wav"}),
):
    print("=====", name, flush=True)
    log = open("/tmp/one.log", "w+")
    e = subprocess.Popen([os.environ["ANDROID_HOME"] + "/emulator/emulator", "-avd", "phone", "-no-window", "-grpc", "8554", "-no-boot-anim", "-no-snapshot", "-gpu", "swiftshader_indirect", "-memory", "4096", "-cores", "3", *extra], env={**base, **env}, stdout=log, stderr=log, start_new_session=True)
    for _ in range(100):
        try:
            if sh(ADB, "shell", "getprop", "sys.boot_completed", timeout=10) == "1": break
        except subprocess.TimeoutExpired: pass
        time.sleep(2)
    time.sleep(5); sh(ADB, "root"); time.sleep(3)
    print("   ", sh("pactl", "list", "short", "source-outputs") or "nobody records here")
    loud("host")
    sh(ADB, "emu", "avd", "hostmicon"); loud("host, hostmicon"); sh(ADB, "emu", "avd", "hostmicoff")
    m = Counting(tone, tone); time.sleep(2); a = m.n
    loud("injected"); print("    taken", a, m.n, m.problem)
    log.seek(0); print("\n".join("    | " + l.strip()[:200] for l in log if any(w in l.lower() for w in ("audio", "mic", "pulse")))[:1500], flush=True)
    sh(ADB, "emu", "kill"); time.sleep(6)
    try: os.killpg(e.pid, 9)
    except ProcessLookupError: pass
    time.sleep(3)
os._exit(0)
