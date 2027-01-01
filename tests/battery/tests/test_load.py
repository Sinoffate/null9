import unittest

import load
import microphone


def said(uptime, app, thread, other, waits, packets):
    def stat(number, name, ticks):
        return f"{number} ({name}) S 1 1 0 0 -1 0 0 0 0 0 {ticks} 0 0 0 20 0 1 0 5 0 0"

    return f"""@uptime {uptime} 1.0
@hz 100
@cpu cpu 1 2 3
@switches ctxt {waits * 10}
@process {stat(50, "null9 (x) y", app)}
@process {stat(7, "audioserver", other)}
@thread {stat(50, "main", thread)}
@thread {stat(51, "Worker-1", thread)}
@waits 50 voluntary_ctxt_switches: {waits}
@waits 51 voluntary_ctxt_switches: {waits}
@network lo: 9 9 0 0 0 0 0 0 9 9 0 0 0 0 0 0
@network wlan0: {packets * 100} {packets} 0 0 0 0 0 0 {packets * 50} {packets} 0 0 0 0 0 0
"""


class LoadTest(unittest.TestCase):
    def test_work_in_each_second(self):
        before, after = said(100, 200, 50, 10, 1000, 10), said(110, 300, 70, 60, 2000, 510)
        found = load.between(load.read(before), load.read(after), 50)
        self.assertEqual(found["app ms"], 100)
        self.assertEqual(found["other ms"], 50)
        self.assertEqual(found["wakes"], 200)
        self.assertEqual(found["threads"], {"main": 20, "Worker": 20})
        self.assertEqual(found["others"], {"audioserver": 50})
        self.assertEqual(found["packets in"], 50)
        self.assertEqual(found["bytes out"], 2500)

    def test_a_thread_that_began_meanwhile(self):
        before = said(100, 200, 50, 10, 1000, 10).replace("@thread 51", "@thread 99")
        found = load.between(load.read(before), load.read(said(110, 300, 70, 60, 2000, 10)), 50)
        self.assertEqual(found["threads"]["Worker"], 70)


class MicrophoneTest(unittest.TestCase):
    def test_writes_a_packet(self):
        sound = bytes(300)
        self.assertEqual(microphone.packet(sound)[:11], bytes.fromhex("0a06 0880f702 1801 1aac02"))
        self.assertEqual(len(microphone.packet(sound)), 311)


if __name__ == "__main__":
    unittest.main()
