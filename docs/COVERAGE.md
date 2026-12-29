# Coverage

Combined line coverage of `Sources/` and `App/` is gated at **100%** by the report job
(`gates: combined=100`). It is the union of every level on macOS (`swift test`) and on the iOS
simulator (the package's tests, the tests inside the app, the UI tests), merged by path.

Not measured, and why:

| What | Why |
|---|---|
| `Tests/` (the test support included) | Test code |
| `contract/ContractFiles.swift` | Reads the stamped copy for tests; never shipped |
| `Tests/Hosts/ATSProbeHost` | A host app for one CI measurement; never shipped |

## Excluded files

Files that only a device can run are listed in `tools/ci/coverage-excludes.txt`, one per line with
its reason, and repeated here. The list is checked: a line without a reason, or a path that is no
longer a file, fails CI.

| File | Reason |
|---|---|
| (none yet) | |

What such a file may hold is the call into the system and nothing else: the logic around it sits
behind a seam of `CouchloomCore` and is tested with a fake. What the excluded code does is checked
by hand: `docs/DEVICE-CHECKS.md`.
