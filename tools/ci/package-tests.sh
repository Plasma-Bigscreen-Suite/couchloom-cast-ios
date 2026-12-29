#!/bin/bash
# Runs one level of the package's tests on this Mac and writes its results and coverage:
#
#   tools/ci/package-tests.sh unit|component|integration [RESULTS_DIR [COVERAGE_DIR]]
#
# A level is every test target under Tests/<Level>/, selected by the suffix of its name
# (UnitTests, ComponentTests, IntegrationTests). Results are JUnit XML; coverage is LCOV with
# paths relative to the repository, of the sources under Sources/ only.
set -euo pipefail
level=${1:?usage: package-tests.sh unit|component|integration [RESULTS_DIR [COVERAGE_DIR]]}
case "$level" in
  unit) suffix=UnitTests ;;
  component) suffix=ComponentTests ;;
  integration) suffix=IntegrationTests ;;
  *) echo "unknown level: $level" >&2; exit 2 ;;
esac
root=$(cd "$(dirname "$0")/../.." && pwd)
results=${2:-${CI_RESULTS_DIR:-$root/ci-out/$level/results}}
coverage=${3:-${CI_COVERAGE_DIR:-$root/ci-out/$level/coverage}}
mkdir -p "$results" "$coverage"
cd "$root"

# With the Command Line Tools alone (no Xcode) the compiler does not always find the plugin of the
# test macros by itself, so it is told where it is.
flags=()
developer=$(xcode-select -p 2> /dev/null || true)
case "$developer" in
  */CommandLineTools)
    plugins="$developer/usr/lib/swift/host/plugins/testing"
    if [ -d "$plugins" ]; then flags=(-Xswiftc -plugin-path -Xswiftc "$plugins"); fi
    ;;
esac

# SwiftPM keeps the evaluated manifest, and Package.swift finds the test targets by looking at the
# folders: from the cache a new folder would be missed.
flags+=(--manifest-cache none)

swift build --build-tests --enable-code-coverage "${flags[@]}"
swift test --skip-build --enable-code-coverage "${flags[@]}" \
  --filter "${suffix}\\." --xunit-output "$results/$level.xml"
python3 tools/ci/targets_ran.py "$results/$level.xml" "$level"

bin=$(swift build --show-bin-path "${flags[@]}")
objects=()
for bundle in "$bin"/*.xctest; do
  binary="$bundle/Contents/MacOS/$(basename "$bundle" .xctest)"
  if [ -f "$binary" ]; then objects+=(-object "$binary"); fi
done
if [ "${#objects[@]}" -eq 0 ]; then echo "no test binary under $bin" >&2; exit 1; fi
xcrun llvm-cov export -format=lcov -instr-profile "$bin/codecov/default.profdata" "${objects[@]}" \
  -ignore-filename-regex '(/\.build/|/Tests/|/contract/)' \
  | sed "s|^SF:$root/|SF:|" > "$coverage/lcov-$level.info"
python3 tools/ci/coverage_excludes.py tools/ci/coverage-excludes.txt "$coverage/lcov-$level.info"
grep -q '^SF:Sources/' "$coverage/lcov-$level.info" || { echo "no coverage of Sources/ was written" >&2; exit 1; }
