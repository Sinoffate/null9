import argparse
import sys
from pathlib import Path

from . import bench, files
from .engines import ENGINES


def main():
    parser = argparse.ArgumentParser(
        prog="voicebench", description="Turns a line into speech, or compares the voices."
    )
    parser.add_argument("line", nargs="?", help="a line to read out into line.wav")
    parser.add_argument("--voice", choices=ENGINES, action="append", help="default: all here")
    parser.add_argument("--save", default="samples", help="folder for the sound")
    parser.add_argument("--download", action="store_true", help="only fetch what is needed")
    parser.add_argument("--no-listening", action="store_true", help="skip the count of mistakes")
    parser.add_argument("--read-all", choices=ENGINES, help=argparse.SUPPRESS)
    parser.add_argument("--read-line", choices=ENGINES, help=argparse.SUPPRESS)
    options = parser.parse_args()

    folder = Path(options.save)
    folder.mkdir(parents=True, exist_ok=True)
    if options.read_all:
        bench.read_all(options.read_all, folder)
        return
    if options.read_line:
        bench.read_line(options.read_line, folder)
        return
    names = options.voice or [name for name, kind in ENGINES.items() if kind.available()]
    for name in names:
        for part in ENGINES[name].needs:
            files.fetch(part)
    if options.download:
        if not options.no_listening:
            files.fetch("whisper")
        return
    if options.line:
        for name in names:
            bench.closed_off(["--read-line", name, "--save", str(folder)], options.line)
            print(folder / f"{name}-line.wav")
        return

    results = {}
    for name in names:
        print(f"Measuring {name}", file=sys.stderr)
        results[name] = bench.measure(name, folder)
    heard = {} if options.no_listening else bench.understand(names, folder)
    print("| Voice | First line | Ready after | Sound | Memory | Wrong, plain | Wrong, chat |")
    print("| --- | --- | --- | --- | --- | --- | --- |")
    for name, result in results.items():
        wrong = ["", ""]
        if heard:
            split = len(bench.PLAIN)
            wrong = [f"{bench.share(part):.0%}" for part in (heard[name][:split], heard[name][split:])]
        print(
            f"| {name} | {result['first']:.2f} s | {result['ready']:.2f} s | "
            f"{result['length']:.1f} s at {result['rate'] / 1000:g} kHz | "
            f"{result['memory']:.0f} MB | {wrong[0]} | {wrong[1]} |"
        )
    for name, pairs in heard.items():
        for line, text in pairs:
            if bench.mistakes(line, text):
                print(f"{name}: {line!r} heard as {text!r}")
    for voice in results.get("windows", {}).get("voices", []):
        print("Windows voice:", *voice)


if __name__ == "__main__":
    sys.exit(main())
