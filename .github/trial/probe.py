"""Trial, never merged: what lets an Android emulator hear something?"""
import array, math, subprocess, sys, threading, time
sys.path.insert(0, "tests/battery")
import microphone
def sh(*c):
    d = subprocess.run(c, capture_output=True, text=True); return (d.stdout + d.stderr).strip()
def adb(c): return sh("adb", "shell", c)
tone = array.array("h", (int(9000 * math.sin(i * 440 * 2 * math.pi / 48000)) for i in range(48000))).tobytes()
def loud(tag):
    print(tag, adb("tinycap /data/local/tmp/x.wav -D 0 -d 0 -r 48000 -c 1 -b 16 -p 480 -n 4 -T 3")[-200:], flush=True)
    subprocess.run(["adb", "pull", "/data/local/tmp/x.wav", "/tmp/x.wav"], capture_output=True)
    data = open("/tmp/x.wav", "rb").read()[44:]
    s = array.array("h", data[:len(data) // 2 * 2])
    print("   ", len(s), "samples, loudest", max(map(abs, s), default=None), flush=True)
sh("adb", "root"); time.sleep(3)
print(adb("which tinycap; tinypcminfo -D 0 | head -20; ls /dev/snd; cat /proc/asound/cards; pm list features | grep micro"))
loud("nothing injected")
class Counting(microphone.Microphone):
    n = 0
    def _packets(self):
        for p in super()._packets():
            self.n += 1; yield p
m = Counting(tone, tone); time.sleep(2)
print("taken before recording", m.n, m.problem)
loud("injected"); print("taken", m.n, m.problem)
print("hostmicon", sh("adb", "emu", "avd", "hostmicon")); loud("injected, host mic on"); print("taken", m.n, m.problem)
print("hostmicoff", sh("adb", "emu", "avd", "hostmicoff")); loud("injected, host mic off"); print("taken", m.n, m.problem)
