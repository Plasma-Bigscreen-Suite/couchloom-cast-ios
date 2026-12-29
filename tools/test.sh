#!/bin/bash
# Runs the package's tests on this Mac, every level or the ones named, with coverage:
#
#   tools/test.sh [unit] [component] [integration]
#
# Results and coverage go to ci-out/<level>/. The tests that need the iOS simulator (the ones
# inside the app, the UI tests) run in CI only (docs/CI.md).
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
if [ "$#" -eq 0 ]; then
  for level in unit component integration; do
    folder=$(echo "$level" | awk '{print toupper(substr($0,1,1)) substr($0,2)}')
    if [ -n "$(ls "$root/Tests/$folder" 2> /dev/null)" ]; then set -- "$@" "$level"; fi
  done
fi
for level in "$@"; do "$root/tools/ci/package-tests.sh" "$level"; done
