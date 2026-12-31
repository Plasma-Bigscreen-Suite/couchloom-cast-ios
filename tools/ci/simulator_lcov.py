#!/usr/bin/env python3
"""Write the coverage of the last xcodebuild test run on a simulator as LCOV.

    simulator_lcov.py DERIVED_DATA SIMULATOR-ID ROOT OUT.info

Uses llvm-cov on the counters and binaries in DERIVED_DATA, as tools/ci/package-tests.sh does on
macOS, and not `xccov view --archive`: with Xcode 26 the result bundle leaves out files of package
modules that are linked statically into the app and its tests. Only files under ROOT/Sources and
ROOT/App are kept, with paths relative to ROOT.
"""

import os
import re
import subprocess
import sys

KEPT = ("Sources/", "App/")


def binaries(products: str) -> list[str]:
    """Every linked binary with a coverage map: apps, their debug dylibs, test bundles, extensions."""
    found = []
    for folder, _, names in os.walk(products):
        for name in names:
            path = os.path.join(folder, name)
            if name.endswith(".o") or os.path.islink(path) or not os.access(path, os.X_OK):
                continue
            listing = subprocess.run(["xcrun", "otool", "-l", path], capture_output=True, text=True)
            if "__llvm_covmap" in listing.stdout:
                found.append(path)
    return sorted(found)


def counted(line: str) -> str:
    """The line with 0 for a count below zero.

    llvm-cov works some counts out by subtraction, and for a few SwiftUI bodies that gives less than
    nothing, written as almost 2^64. The report cannot read that and then takes the line as not run,
    whatever the other levels say. 0 claims nothing: another level still has to run the line.
    """
    match = re.fullmatch(r"(DA:\d+,|FNDA:)(\d+)(.*)", line)
    if match and int(match[2]) >= 2**63:
        return f"{match[1]}0{match[3]}"
    return line


def keep(lcov: str, root: str) -> str:
    prefix = os.path.realpath(root) + "/"
    out: list[str] = []
    keeping = False
    for line in lcov.splitlines():
        if line.startswith("SF:"):
            path = os.path.realpath(line[3:])
            relative = path[len(prefix) :] if path.startswith(prefix) else ""
            keeping = relative.startswith(KEPT)
            line = f"SF:{relative}"
        if keeping:
            out.append(counted(line))
    return "\n".join(out) + ("\n" if out else "")


def main(argv: list[str]) -> int:
    if len(argv) != 5:
        print(__doc__, file=sys.stderr)
        return 2
    derived, simulator, root, out = argv[1:]
    counters = os.path.join(derived, "Build", "ProfileData", simulator, "Coverage.profdata")
    objects = binaries(os.path.join(derived, "Build", "Products"))
    if not os.path.isfile(counters) or not objects:
        print(f"no counters at {counters}, or no binary with coverage ({len(objects)})", file=sys.stderr)
        return 1
    command = ["xcrun", "llvm-cov", "export", "-format=lcov", "-instr-profile", counters]
    for path in objects:
        command += ["-object", path]
    text = keep(subprocess.run(command, check=True, stdout=subprocess.PIPE, text=True).stdout, root)
    if "SF:" not in text:
        print(f"no coverage of {root}/Sources or {root}/App", file=sys.stderr)
        return 1
    with open(out, "w", encoding="utf-8") as handle:
        handle.write(text)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
