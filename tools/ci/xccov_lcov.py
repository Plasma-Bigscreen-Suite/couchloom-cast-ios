#!/usr/bin/env python3
"""Turn the coverage of an .xcresult bundle into LCOV for the sources of this repository.

    xccov_lcov.py RESULT.xcresult ROOT OUT.info

Reads `xcrun xccov view --archive --json`. Only files under ROOT/Sources and ROOT/App are kept,
with paths relative to ROOT, the same as tools/ci/package-tests.sh writes them.
"""

import json
import os
import subprocess
import sys

KEPT = ("Sources/", "App/")


def lcov(archive: dict, root: str) -> str:
    out = []
    prefix = os.path.realpath(root) + "/"
    for path in sorted(archive):
        real = os.path.realpath(path)
        if not real.startswith(prefix):
            continue
        relative = real[len(prefix) :]
        lines = archive[path]
        if not relative.startswith(KEPT) or not isinstance(lines, list):
            continue
        out.append(f"SF:{relative}")
        for line in lines:
            if line.get("isExecutable"):
                out.append(f"DA:{line['line']},{line.get('executionCount', 0)}")
        out.append("end_of_record")
    return "\n".join(out) + ("\n" if out else "")


def main(argv: list[str]) -> int:
    if len(argv) != 4:
        print(__doc__, file=sys.stderr)
        return 2
    bundle, root, out = argv[1:]
    raw = subprocess.run(
        ["xcrun", "xccov", "view", "--archive", "--json", bundle], check=True, capture_output=True, text=True
    ).stdout
    text = lcov(json.loads(raw), root)
    if "SF:" not in text:
        print(f"{bundle} has no coverage of {root}/Sources or {root}/App", file=sys.stderr)
        return 1
    with open(out, "w", encoding="utf-8") as handle:
        handle.write(text)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
