"""Shows several results side by side: the median of each number, and how far they lie apart."""

import json
import statistics
import sys
from pathlib import Path


def numbers(value, name=""):
    if isinstance(value, dict):
        for key, inner in value.items():
            yield from numbers(inner, f"{name} / {key}" if name else key)
    elif isinstance(value, (int, float)):
        yield name, value


def main():
    """Each argument is a label and its files, such as before=a.json,b.json."""
    columns = {}
    for argument in sys.argv[1:]:
        label, _, files = argument.partition("=")
        found = {}
        for file in files.split(","):
            for name, value in numbers(json.loads(Path(file).read_text(encoding="utf-8"))):
                found.setdefault(name, []).append(value)
        columns[label] = found
    names = list(dict.fromkeys(name for column in columns.values() for name in column))
    print("| What | " + " | ".join(columns) + " |")
    print("| --- |" + " --- |" * len(columns))
    for name in names:
        cells = []
        for column in columns.values():
            values = column.get(name)
            if not values:
                cells.append("")
            elif min(values) == max(values):
                cells.append(f"{values[0]:g}")
            else:
                cells.append(
                    f"{statistics.median(values):g} ({min(values):g} to {max(values):g})"
                )
        print(f"| {name} | " + " | ".join(cells) + " |")


if __name__ == "__main__":
    main()
