# CI

`.github/workflows/ci.yml`, on every pull request and every push to `main`. The required check is
`report / CI passed`.

| Job | Runner | What |
|---|---|---|
| `lint` | ubuntu | `swift format lint --strict`; the shell and Python scripts parse; `tools/ci/tests/` |
| `apple` | macos-26 (Xcode 26, iOS 26) | `apple.yml`: the package's `unit` and `component` levels on macOS with coverage (`tools/ci/package-tests.sh`, the same as `tools/test.sh`). Then on the newest iPhone simulator of that Xcode: every package test; the tests inside the app (`Tests/Hosted` and the transport proofs); the proofs inside an app without ATS keys; the UI tests (`tools/ci/xcode-tests.sh`). At the same time, in a second macOS job of the same workflow, the UI tests on an iPad simulator |
| `report` | ubuntu | The shared report: every level's results, coverage merged over all of them, `gates: combined=100` |

A test target is a folder, found by `Package.swift` when it is evaluated. Two things keep a new one from
being left out while a run reports success: `package-tests.sh` evaluates the manifest afresh
(`--manifest-cache none`), and `tools/ci/targets_ran.py` fails when a folder of the level has no test in
the results, on macOS and on the simulator.

The package's **integration** level (`Tests/Integration`) runs on the simulator only, with every other
package test in the step "Package tests on the simulator"; there is no macOS step for it, to keep that
job short. `tools/test.sh integration` runs it on a Mac.

## iOS 27

`.github/workflows/ios-27.yml` runs the same `apple.yml` on the `xcode-27` runner (Xcode 27, iOS 27)
**on every push to `main` and every night** at 02:23 UTC, with its own report and the same gate. It is
not part of a pull request: GitHub often has no such runner to give and cancels the job unstarted
("not acquired by Runner"), and a required check would wait for it. So a pull request is proven on
iOS 26, and what breaks on iOS 27 only shows after the merge.

How it is watched: its last job (`tools/ci/watch-issue.sh`) opens the issue **"CI: the iOS 27 tests
fail on main"** when a run on `main` fails, adds a comment to it while it goes on failing, and closes
it with the first run that passes. It uses the workflow's own token, no secret. So:

- An open issue of that name means `main` is broken on iOS 27, or that a night's run got no runner;
  the text says which. A run that got none is not a pass: re-run it.
- After a push a run without a runner only leaves a warning, because the next night runs again. The run
  itself is red all the same. (GitHub's page calls such a job cancelled, like one that ran into
  its time limit. The jobs after it are told `abandoned` and `cancelled`, and the script treats the
  second as a failure.)
- No issue and no recent run in the Actions tab means the schedule is off: GitHub disables the
  schedules of a public repository after 60 days without activity. Turn it on again there.

To try a branch on iOS 27, start the workflow by hand: `gh workflow run ios-27.yml --ref BRANCH`.
A run on a branch touches no issue.

## Rendered screens

`Tests/Hosted/Screens` renders screens at iPhone and iPad size, light and dark, with the default and
the largest text. The PNG files are the artifact `files-screens` of each run. Nothing compares pixels
in CI, because the drawing changes with every Xcode; to compare before and after, take the artifacts
of two runs on the same runner. `ScreenRenderer.render` says how a feature adds its screens.

## Accessibility

`AccessibilityUITests` goes through pairing, the sections, sending a link, the share sheet and the
assistant with the largest text, on the iPhone and the iPad: every step is done, and the main buttons can
be scrolled to and are not cut off. On each screen Apple's audit checks names, traits and the size of what
can be touched. Contrast and clipped text are for a person to judge, from the rendered screens.

## Why the jobs are written here

The shared CI (`shreyasajj/ci`) has reusable workflows for Gradle, Node, Python and C++, none for
Swift, Xcode or macOS runners. Its language-independent parts are used as they are: the
`actions/test-level` action runs each level and uploads JUnit XML and LCOV under the names the
report reads, and `report.yml` renders the report and applies the gate. So the check means the same
as in the other repositories.

For the shared CI to take this over it would need: a `swift.yml` workflow with a `runs-on` input
for macOS images and an Xcode version input; a pinned XcodeGen install; the converters
`tools/ci/xcresult_junit.py` (result bundle to JUnit) and `tools/ci/simulator_lcov.py` (the
simulator's coverage to LCOV); and a `runs-on` input on `codeql.yml`, because CodeQL analyses Swift on macOS
only. Until then `codeql.yml` analyses the workflows.

## Pinned tools

- Xcode: the default of each runner image (26.x on macos-26, 27.x on xcode-27). swift-format is
  part of the Swift toolchain; the lint job uses the one of the Linux image.
- macOS runners are scarce, so there are two macOS jobs per run at most and nothing else runs on macOS.
  With about 60 UI tests they took 37 to 60 (`Apple`) and 33 to 42 minutes (`iPad`), depending on the runner.
  Each is stopped after 75, on the slower `xcode-27` runners after 150 minutes.
- Every UI test runs twice, on the iPhone and the iPad, so check what needs no whole app in `Tests/Hosted`
  or in the integration level. What keeps the UI tests short is in `Tests/UI/CouchloomCastUITests/Support`:
  `waitForExistence` looks at once (XCTest's own waits a second first), and after a failure the rest of
  that test class is skipped, so fix the first failure and look again. On the iPad the tests
  wait up to five minutes for the runner to come to rest (`tools/ci/wait-until-idle.sh`): a simulator that
  was just booted can stand still for minutes. The iPhone's has been up for long enough by then. A test that hangs is ended after ten
  minutes (`tools/ci/xcode-tests.sh`).
- A load of 100 to 500 on the three processors is the simulator itself. Measured with nothing else of ours
  running, a boot takes it from 25 to over 500 within five minutes: 120 to 155 processes of iOS wait for a
  processor at once, and it sinks slowly. The UI tests run one after another on one simulator, and the build
  is over before they start. Leaving out Xcode's recording was tried: the same tests, in turns on one
  runner, took 8% less time at the same load, so it stays, because it shows what went wrong.
- XcodeGen: `XCODEGEN_VERSION` and `XCODEGEN_SHA256` in `apple.yml`.
- Actions by commit SHA; Dependabot proposes updates weekly after a 7-day cooldown.

## Not here yet

- Signing, device builds, TestFlight, releases and tags: `docs/SIGNING.md`.
- The repository's ruleset (required check, CodeQL results) and the Dependabot auto-merge and
  CodeQL fix workflows: they need the CI app's credentials, which the repository does not have.
- An iOS 17 or 18 simulator: the runner images carry iOS 26 and 27 only.
