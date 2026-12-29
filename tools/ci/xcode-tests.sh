#!/bin/bash
# Runs one set of tests on the iOS simulator with xcodebuild and writes its results and coverage:
#
#   tools/ci/xcode-tests.sh package|CouchloomCast|CouchloomCastUI|ATSProbe SIMULATOR-ID [nocoverage]
#
# `package` runs every test target of the Swift package on the simulator (it must run before the
# Xcode project is generated: with a project in the folder xcodebuild no longer sees the package's
# own scheme). The others are schemes of the generated project (project.yml). Results are JUnit XML
# in CI_RESULTS_DIR, coverage is LCOV in CI_COVERAGE_DIR, the full log and the result bundle stay
# in ci-out/xcode/.
set -uo pipefail
scheme=${1:?usage: xcode-tests.sh SCHEME SIMULATOR-ID [nocoverage]}
simulator=${2:?usage: xcode-tests.sh SCHEME SIMULATOR-ID [nocoverage]}
coverage=${3:-coverage}
root=$(cd "$(dirname "$0")/../.." && pwd)
results=${CI_RESULTS_DIR:-$root/ci-out/xcode/results-$scheme}
lcov=${CI_COVERAGE_DIR:-$root/ci-out/xcode/coverage-$scheme}
out="$root/ci-out/xcode"
bundle="$out/$scheme.xcresult"
mkdir -p "$results" "$lcov" "$out"
cd "$root"
if [ -e "$bundle" ]; then mv "$bundle" "$out/$scheme.previous.$$.xcresult"; fi

arguments=(-destination "id=$simulator" -resultBundlePath "$bundle"
  -derivedDataPath "$out/DerivedData" -skipPackagePluginValidation -skipMacroValidation)
if [ "$coverage" = coverage ]; then
  arguments+=(-enableCodeCoverage YES)
else
  arguments+=(-enableCodeCoverage NO)
fi
if [ "$scheme" = package ]; then
  if ls -d ./*.xcodeproj > /dev/null 2>&1; then
    echo "run the package tests before generating the project" >&2
    exit 2
  fi
  arguments+=(-scheme CouchloomCast-Package)
else
  arguments+=(-project CouchloomCast.xcodeproj -scheme "$scheme")
fi

xcodebuild test "${arguments[@]}" > "$out/$scheme.log" 2>&1
status=$?
grep -E '^PROOF |Test run with|\*\* TEST|error:' "$out/$scheme.log" | sort -u | head -200
if [ "$status" -ne 0 ]; then
  echo "::group::xcodebuild log (last 200 lines)"
  tail -n 200 "$out/$scheme.log"
  echo "::endgroup::"
fi

python3 tools/ci/xcresult_junit.py "$bundle" "$results/$scheme.xml" || status=1
if [ "$coverage" = coverage ]; then
  python3 tools/ci/xccov_lcov.py "$bundle" "$root" "$lcov/lcov-$scheme.info" \
    && python3 tools/ci/coverage_excludes.py tools/ci/coverage-excludes.txt "$lcov/lcov-$scheme.info" \
    || status=1
fi
exit "$status"
