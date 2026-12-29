# CI

`.github/workflows/ci.yml`, on every push and pull request. The required check is
`report / CI passed`.

| Job | Runner | What |
|---|---|---|
| `lint` | ubuntu | `swift format lint --strict`; the shell and Python scripts parse |
| `apple` | macos-26 and xcode-27 | The package's `unit` and `component` levels on macOS with coverage (`tools/ci/package-tests.sh`, the same as `tools/test.sh`). Then on the newest iPhone simulator of that Xcode: every package test; the transport proofs inside the app; the same inside an app without ATS keys; the UI tests (`tools/ci/xcode-tests.sh`) |
| `report` | ubuntu | The shared report: every level's results, coverage merged over all jobs, `gates: combined=100` |

## Why the jobs are written here

The shared CI (`shreyasajj/ci`) has reusable workflows for Gradle, Node, Python and C++, none for
Swift, Xcode or macOS runners. Its language-independent parts are used as they are: the
`actions/test-level` action runs each level and uploads JUnit XML and LCOV under the names the
report reads, and `report.yml` renders the report and applies the gate. So the check means the same
as in the other repositories.

For the shared CI to take this over it would need: a `swift.yml` workflow with a `runs-on` input
for macOS images and an Xcode version input; a pinned XcodeGen install; the converters
`tools/ci/xcresult_junit.py` (result bundle to JUnit) and `tools/ci/xccov_lcov.py` (result bundle
coverage to LCOV); and a `runs-on` input on `codeql.yml`, because CodeQL analyses Swift on macOS
only. Until then `codeql.yml` analyses the workflows.

## Pinned tools

- Xcode: the default of each runner image (26.x on macos-26, 27.x on xcode-27). swift-format is
  part of the Swift toolchain; the lint job uses the one of the Linux image.
- macOS runners are scarce (jobs wait, and GitHub cancels one it cannot start), so there is one
  macOS job per Xcode generation and nothing else runs on macOS.
- XcodeGen: `XCODEGEN_VERSION` and `XCODEGEN_SHA256` in `ci.yml`.
- Actions by commit SHA; Dependabot proposes updates weekly after a 7-day cooldown.

## Not here yet

- Signing, device builds, TestFlight, releases and tags: `docs/SIGNING.md`.
- The repository's ruleset (required check, CodeQL results) and the Dependabot auto-merge and
  CodeQL fix workflows: they need the CI app's credentials, which the repository does not have.
- An iOS 17 or 18 simulator: the runner images carry iOS 26 and 27 only.
