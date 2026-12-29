#!/usr/bin/env python3
"""Drop the files of tools/ci/coverage-excludes.txt from an LCOV file, in place.

    coverage_excludes.py EXCLUDES LCOV

Fails on a line of EXCLUDES without a reason, and on an excluded path that is not a file of the
repository any more, so the list cannot outlive what it names.
"""

import os
import sys


def excluded(text: str) -> list[str]:
    paths = []
    for number, raw in enumerate(text.splitlines(), start=1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        path, mark, reason = line.partition("#")
        if not mark or not reason.strip() or not path.strip():
            raise ValueError(f"line {number}: expected `<path> # <reason>`, got {raw!r}")
        paths.append(path.strip())
    return paths


def drop(lcov: str, paths: list[str]) -> str:
    out: list[str] = []
    skipping = False
    for line in lcov.splitlines():
        if line.startswith("SF:"):
            skipping = line[3:] in paths
        if not skipping:
            out.append(line)
        if line == "end_of_record":
            skipping = False
    return "\n".join(out) + ("\n" if out else "")


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(argv[1]))))
    with open(argv[1], encoding="utf-8") as handle:
        paths = excluded(handle.read())
    missing = [path for path in paths if not os.path.isfile(os.path.join(root, path))]
    if missing:
        print(f"excluded from coverage but not in the repository: {', '.join(missing)}", file=sys.stderr)
        return 1
    with open(argv[2], encoding="utf-8") as handle:
        text = handle.read()
    with open(argv[2], "w", encoding="utf-8") as handle:
        handle.write(drop(text, paths))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
