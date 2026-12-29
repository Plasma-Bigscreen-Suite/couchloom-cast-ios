#!/usr/bin/env python3
"""Fail when a test target on disk has no test in a JUnit file.

    targets_ran.py JUNIT.xml LEVEL [LEVEL ...]

A test target is a folder under Tests/<Level>/ (Package.swift finds them by looking), and a test's
class name starts with its target. A target the build did not notice would otherwise be left out
while the run reports success.
"""

import os
import sys
import xml.etree.ElementTree as ET


def ran(junit: str) -> set[str]:
    cases = ET.parse(junit).iter("testcase")
    return {case.get("classname", "").split(".")[0] for case in cases if case.find("skipped") is None}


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
