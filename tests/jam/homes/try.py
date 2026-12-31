"""Two of the programs find each other on this machine and measure with made-up sound cards and cables.

    python3 try.py <the program>
"""

import re
import subprocess
import sys
import threading
import time

# Input and output of each card in blocks of so many samples, and its clock off by so many millionths.
CARDS = (("128", "40"), ("64", "-60"))
CABLE_MS = 5
TOGETHER_SECONDS = 15


class Program:
    def __init__(self, *command):
        self.text, self.read_to = "", 0
        self.process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        while piece := self.process.stdout.read1():
            self.text += piece.decode().replace("\r\n", "\n")

    def say(self, line):
        self.process.stdin.write(line.encode() + b"\n")
        self.process.stdin.flush()

    def until(self, words, seconds=60):
        """Waits for the words after everything that was waited for before."""
        end = time.monotonic() + seconds
        while (place := self.text.find(words, self.read_to)) < 0:
            if time.monotonic() > end or (self.process.poll() is not None and words not in self.text[self.read_to:]):
                sys.exit(f"The program never said: {words}\n{self.text}")
            time.sleep(0.05)
        self.read_to = place + len(words)

    def code(self, server=""):
        self.until("Which input")
        self.say("1")
        self.until("Address of the server")
        self.say(server)
        if server:
            self.until("Ask it?")
            self.say("y")
        self.until("Paste the other person's code")
        return re.search(r"^jam1\.\S+$", self.text, re.MULTILINE)[0]

    def use(self, code):
        self.say(code)
        self.until("Tell each other")

    def digits(self):
        self.until("Are all of them the same?")
        return re.search(r"^    (\d{4}(?: \d{4}){4})$", self.text, re.MULTILINE)[1]

    def together(self):
        self.say("y")
        self.until("Ready.")
        self.say("30")
        self.say("p")

    def cable(self):
        self.say("c")
        self.until("Type cable")
        self.say("cable")

    def result(self):
        for question in ("Could you", "Would you"):
            self.until(question)
            self.say("1")
        self.until("-----\n")
        self.until("-----\n")
        self.process.wait(10)
        return self.text[self.text.index("----- Null9 jam try"):]


def number(result, line):
    return float(re.search(rf"^{re.escape(line)}: ([\d.]+)", result, re.MULTILINE)[1])


def check(result, codes):
    print(result)
    assert not re.search(r"jam1\.|\d+\.\d+\.\d+\.\d+|[0-9a-f]+:[0-9a-f]+:", result), "the result holds an address"
    assert not any(code in result for code in codes)
    assert abs(number(result, "Out of the own sound card and back in") - CABLE_MS) < 3
    # The cable, one packet and what Opus looks ahead take 10 ms. A busy machine makes it more.
    assert 10 < number(result, "Whole delay, one way, with cables") < 80
    assert "result 1" in result and "yes" in result


def main(program):
    pair = [Program(program, "--made-up", *card) for card in CARDS]
    codes = [each.code() for each in pair]
    for each, code in zip(pair, reversed(codes)):
        each.use(code)
    pair[0].say("")
    time.sleep(2)  # Nobody presses Enter at the same moment.
    pair[1].say("")
    first, second = (each.digits() for each in pair)
    assert first == second, "the two show other digits"
    for each in pair:
        each.together()
    time.sleep(TOGETHER_SECONDS)
    for each in pair:
        each.cable()
    for each in pair:
        each.until("Take the cable out")
    pair[0].say("q")
    pair[1].until("has ended it")
    pair[1].say("q")
    for each in pair:
        check(each.result(), codes)


if __name__ == "__main__":
    main(sys.argv[1])
