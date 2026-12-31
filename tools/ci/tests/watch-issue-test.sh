#!/bin/bash
# Checks what tools/ci/watch-issue.sh does with each result, against a stand-in for `gh` that prints
# what it is asked to do. CI runs it in the lint job.
set -uo pipefail
script=$(cd "$(dirname "$0")/.." && pwd)/watch-issue.sh
fake=$(mktemp -d)
trap 'unlink "$fake/gh"; rmdir "$fake"' EXIT
cat > "$fake/gh" <<'GH'
#!/bin/bash
if [ "$1 $2" = "issue list" ]; then echo "$OPEN_ISSUE"; else echo "gh $*"; fi
GH
chmod +x "$fake/gh"
failures=0

# expect WHAT EVENT TESTS REPORT OPEN-ISSUE TEXT: the output has TEXT, or is empty when TEXT is.
expect() {
  local output status
  output=$(PATH="$fake:$PATH" GITHUB_REPOSITORY=o/r GITHUB_SHA=abc RUN_URL=url GITHUB_EVENT_NAME=$2 \
    TESTS=$3 REPORT=$4 OPEN_ISSUE=$5 bash "$script" 2>&1)
  status=$?
  if [ "$status" -ne 0 ] || { [ -z "$6" ] && [ -n "$output" ]; } || [[ "$output" != *"$6"* ]]; then
    printf 'FAILED %s (exit %s): %s\n' "$1" "$status" "$output"
    failures=$((failures + 1))
  fi
}

expect "a pass with no issue is silent" push success success "" ""
expect "a pass closes the issue" schedule success success 7 "gh issue close 7"
expect "a failure opens an issue" push failure failure "" "gh issue create"
expect "a failure says so" push failure failure "" "failed (tests: failure"
expect "a further failure is a comment" push failure failure 7 "gh issue comment 7"
expect "a failed gate counts" push success failure "" "gh issue create"
# What the jobs after it are told: `abandoned` when the job got no runner, `cancelled` when it ran into
# its time limit. Its own page says `cancelled` for both.
expect "no runner after a push is a warning" push abandoned failure "" "::warning::"
expect "no runner after a push leaves an open issue alone" push abandoned failure 7 "::warning::"
expect "no runner at night opens an issue" schedule abandoned failure "" "did not run"
expect "no runner at night is a comment on an open one" schedule abandoned failure 7 "gh issue comment 7"
expect "a run that was stopped opens an issue" push cancelled failure "" "gh issue create"
expect "a run that was stopped says so" push cancelled failure 7 "did not finish"
[ "$failures" -eq 0 ] && echo "watch-issue.sh: all as expected"
exit "$((failures > 0))"
