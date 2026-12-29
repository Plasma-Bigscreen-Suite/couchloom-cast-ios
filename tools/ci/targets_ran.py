#!/usr/bin/env python3
"""Fail when a test target on disk has no test in the JUnit files of a folder.

    targets_ran.py RESULTS_DIR LEVEL [LEVEL ...]

A test target is a folder under Tests/<Level>/ (Package.swift finds them by looking), and a test's
class name starts with its target. A target the build did not notice would otherwise be left out
while the run reports success. A folder, because the file's name depends on the Swift version:
`unit.xml` or `unit-swift-testing.xml`.
"""

import glob
import os
import sys
import xml.etree.ElementTree as ET


def ran(results: str) -> set[str]:
    found = set()
    for path in glob.glob(os.path.join(results, "*.xml")):
        for case in ET.parse(path).iter("testcase"):
            if case.find("skipped") is None:
                found.add(case.get("classname", "").split(".")[0])
    return found


def targets(root: str, levels: list[str]) -> set[str]:
    found = set()
    for level in levels:
        folder = os.path.join(root, "Tests", level.capitalize())
        if os.path.isdir(folder):
            found.update(name for name in os.listdir(folder) if not name.startswith("."))
    return found


def main(argv: list[str]) -> int:
    if len(argv) < 3:
        print(__doc__, file=sys.stderr)
        return 2
    root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(argv[0]))))
    expected = targets(root, argv[2:])
    missing = sorted(expected - ran(argv[1]))
    if missing or not expected:
        print(f"no test ran of: {', '.join(missing) or 'any target on disk'}", file=sys.stderr)
        return 1
    print(f"ran: {', '.join(sorted(expected))}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
