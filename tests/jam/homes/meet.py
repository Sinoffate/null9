"""Only for one try on two of GitHub's machines. Not to be merged."""
import pathlib
import subprocess
import sys
import time
import importlib.util

here = pathlib.Path(__file__).parent
spec = importlib.util.spec_from_file_location("two", here / "try.py")
two = importlib.util.module_from_spec(spec)
spec.loader.exec_module(two)

if sys.argv[1] == "start":
    log = open("log.txt", "w")
    subprocess.Popen([sys.executable, __file__, "run", sys.argv[2]], stdin=subprocess.DEVNULL, stdout=log, stderr=log, start_new_session=True)
    for _ in range(60):
        if pathlib.Path("mine.txt").exists():
            sys.exit()
        time.sleep(1)
    sys.exit(pathlib.Path("log.txt").read_text())
program = two.Program(sys.argv[2], "--made-up", "128", "30")
mine = program.code("stun.l.google.com:19302")
pathlib.Path("mine.tmp").write_text(mine)
pathlib.Path("mine.tmp").rename("mine.txt")
while not pathlib.Path("theirs.txt").exists():
    time.sleep(0.2)
program.use(pathlib.Path("theirs.txt").read_text().strip())
# Both begin at the next full half minute.
time.sleep(30 - time.time() % 30)
program.say("")
program.together()
time.sleep(60)
program.say("s")
program.cable()
program.until("Take the cable out", 120)
time.sleep(5)
program.say("q")
print(program.result(), flush=True)
pathlib.Path("done.txt").write_text("done")
