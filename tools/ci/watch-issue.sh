#!/bin/bash
# Makes the result of the iOS 27 run on main noticeable: one open issue while it fails, closed by the
# next run that passes. Called by .github/workflows/ios-27.yml with
#
#   TESTS, REPORT                                the results of its two jobs (success, failure, …)
#   GH_TOKEN, GITHUB_REPOSITORY, GITHUB_SHA, GITHUB_EVENT_NAME, RUN_URL
#
# A run whose Mac never came (`abandoned`) proves nothing. At night that counts as a failure, or nobody
# would learn that the tests have not run; after a push the next night makes up for it. `cancelled` is a
# run that was stopped, by its time limit or by hand: a failure like any other.
set -euo pipefail
title="CI: the iOS 27 tests fail on main"
export GH_REPO="$GITHUB_REPOSITORY"

issue=$(gh issue list --state open --limit 200 --json number,title,author \
  --jq ".[] | select(.title == \"$title\" and .author.is_bot) | .number" | head -n 1)

if [ "$TESTS" = success ] && [ "$REPORT" = success ]; then
  if [ -n "$issue" ]; then
    gh issue close "$issue" --comment "Passed again at $GITHUB_SHA: $RUN_URL"
  fi
  exit 0
fi

if [ "$TESTS" = abandoned ] && [ "$GITHUB_EVENT_NAME" != schedule ]; then
  echo "::warning::The iOS 27 tests did not run: no runner. Re-run them: $RUN_URL"
  exit 0
fi

case "$TESTS" in
  abandoned) what="did not run: GitHub had no \`xcode-27\` runner. Re-run it" ;;
  cancelled) what="did not finish: they ran into the job's time limit, or were stopped by hand" ;;
  *) what="failed (tests: $TESTS, report: $REPORT)" ;;
esac
body="The iOS 27 tests at $GITHUB_SHA $what: $RUN_URL"
if [ -n "$issue" ]; then
  gh issue comment "$issue" --body "$body"
else
  gh issue create --title "$title" --label bug --body "$body

Pull requests are tested on iOS 26 only, so this is the only place where iOS 27 shows
(docs/CI.md). The next run that passes closes this issue."
fi
