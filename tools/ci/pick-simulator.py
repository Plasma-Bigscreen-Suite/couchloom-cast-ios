#!/usr/bin/env python3
"""Print an available iPhone (or, with --ipad, iPad) simulator of the newest iOS.

Reads `xcrun simctl list devices available -j` from standard input and prints
`<identifier><tab><name><tab><iOS version>`.
"""

import json
import re
import sys


def version(runtime: str) -> tuple[int, ...]:
    match = re.search(r"iOS-(\d+(?:-\d+)*)$", runtime)
    return tuple(int(part) for part in match.group(1).split("-")) if match else ()


def pick(listing: dict, kind: str) -> tuple[str, str, str] | None:
    runtimes = sorted((r for r in listing["devices"] if version(r)), key=version, reverse=True)
    for runtime in runtimes:
        devices = [
            d for d in listing["devices"][runtime] if d.get("isAvailable") and d["name"].startswith(kind)
        ]
        if devices:
            # The plain model before Pro, Air and the others, so the choice is the same every run.
            devices.sort(key=lambda d: (len(d["name"]), d["name"]))
            return devices[0]["udid"], devices[0]["name"], ".".join(map(str, version(runtime)))
    return None


def main() -> int:
    kind = "iPad" if "--ipad" in sys.argv[1:] else "iPhone"
    found = pick(json.load(sys.stdin), kind)
    if found is None:
        print(f"no available {kind} simulator", file=sys.stderr)
        return 1
    print("\t".join(found))
    return 0


if __name__ == "__main__":
    sys.exit(main())
