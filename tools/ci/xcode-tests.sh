#!/bin/bash
# Runs one set of tests on the iOS simulator with xcodebuild and writes its results and coverage:
#
#   tools/ci/xcode-tests.sh package|CouchloomCast|CouchloomCastUI|ATSProbe SIMULATOR-ID [nocoverage]
#
# `package` runs every test target of the Swift package on the simulator (it must run before the
# Xcode project is generated: with a project in the folder xcodebuild no longer sees the package's
# own scheme). The others are schemes of the generated project (project.yml). Results are JUnit XML
# in CI_RESULTS_DIR, coverage is LCOV in CI_COVERAGE_DIR, the full log and the result bundle stay
# in ci-out/xcode/. RUN_NAME names them instead of the scheme, for a scheme that runs twice. With
# WAIT_UNTIL_IDLE=1 the UI tests start when the machine has come to rest.
set -uo pipefail
scheme=${1:?usage: xcode-tests.sh SCHEME SIMULATOR-ID [nocoverage]}
simulator=${2:?usage: xcode-tests.sh SCHEME SIMULATOR-ID [nocoverage]}
coverage=${3:-coverage}
name=${RUN_NAME:-$scheme}
root=$(cd "$(dirname "$0")/../.." && pwd)
results=${CI_RESULTS_DIR:-$root/ci-out/xcode/results-$name}
lcov=${CI_COVERAGE_DIR:-$root/ci-out/xcode/coverage-$name}
out="$root/ci-out/xcode"
bundle="$out/$name.xcresult"
mkdir -p "$results" "$lcov" "$out"
cd "$root"
if [ -e "$bundle" ]; then mv "$bundle" "$out/$name.previous.$$.xcresult"; fi

arguments=(-destination "id=$simulator"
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

# A UI test that hangs is ended after ten minutes, and the next one starts.
if [ "$scheme" = CouchloomCastUI ]; then
  arguments+=(-test-timeouts-enabled YES -default-test-execution-time-allowance 600
    -maximum-test-execution-time-allowance 600)
  # Handed to the tests without the prefix: they remember a failure under this name (CastUITestCase).
  export TEST_RUNNER_UI_TEST_RUN="$name-$$-$(date +%s)"
fi

# So that counters of an earlier run are never taken for this one's.
counters="$out/DerivedData/Build/ProfileData/$simulator/Coverage.profdata"
if [ -e "$counters" ]; then mv "$counters" "$counters.previous"; fi

if [ "$scheme" = CouchloomCastUI ]; then
  # Built first, so that a simulator that was just booted can come to rest before the tests: it can stand
  # still for minutes, and then the tests wait in vain.
  xcodebuild build-for-testing "${arguments[@]}" > "$out/$name.log" 2>&1
  status=$?
  if [ "$status" -eq 0 ]; then
    if [ "${WAIT_UNTIL_IDLE:-0}" = 1 ]; then tools/ci/wait-until-idle.sh; fi
    xcodebuild test-without-building "${arguments[@]}" -resultBundlePath "$bundle" >> "$out/$name.log" 2>&1
    status=$?
  fi
else
  xcodebuild test "${arguments[@]}" -resultBundlePath "$bundle" > "$out/$name.log" 2>&1
  status=$?
fi
grep -E '^PROOF |Test run with|\*\* TEST|error:' "$out/$name.log" | sort -u | head -200
if [ "$status" -ne 0 ]; then
  echo "::group::xcodebuild log (last 200 lines)"
  tail -n 200 "$out/$name.log"
  echo "::endgroup::"
fi

python3 tools/ci/xcresult_junit.py "$bundle" "$results/$name.xml" || status=1
if [ "$scheme" = package ]; then
  python3 tools/ci/targets_ran.py "$results" unit component integration || status=1
fi
if [ "$coverage" = coverage ]; then
  python3 tools/ci/simulator_lcov.py "$out/DerivedData" "$simulator" "$root" "$lcov/lcov-$name.info" \
    && python3 tools/ci/coverage_excludes.py tools/ci/coverage-excludes.txt "$lcov/lcov-$name.info" \
    || status=1
fi
exit "$status"
