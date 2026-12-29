# Couchloom Cast for iPhone and iPad: notes for contributors

The iOS and iPadOS client of Couchloom Cast. Read `docs/ARCHITECTURE.md`, `docs/TRANSPORT.md`,
`docs/CI.md` and `contract/CONTRACT.md` (the receiver's contract, a stamped copy) first.

## Rules

- Conventional commit messages. Never mention an AI assistant or its vendor in commits, pull
  requests, code, comments or docs; no co-author trailers or tool-attribution lines.
- No account, cloud relay, analytics, crash reporter or third-party SDK. The app has **no
  dependency**; adding one needs a written reason and the maintainers' agreement first.
- The contract belongs to
  [couchloom-cast](https://github.com/Plasma-Bigscreen-Suite/couchloom-cast). Never edit
  `contract/` by hand: `tools/refresh-contract.sh` copies it. Ask for a change in that repository's
  `protocol/CHANGES.md`.
- Sample data (Living Room TV, Alpine Light, 7KQ4-MXD2) is for tests and rendered screens only. The
  app starts empty and private.
- No tokens, pins beyond their first 16 characters, typed requests, transcripts, answers or audio
  in logs or on disk. The credential lives in the Keychain only.
- No signing keys, certificates or provisioning profiles in the repository.
- Seconds on every wire and interface, as the contract says.
- The name on every user-facing surface is **Couchloom Cast**.

## Code

- Swift 6 language mode, SwiftUI, iOS and iPadOS 17 or later. `swift format` with `.swift-format`.
- Everything except the app's entry point is in the Swift package at the root, so it builds and
  its tests run on a Mac without Xcode: `tools/test.sh`.
- `Package.swift` lists the library targets only. A test target is a folder under `Tests/Unit`,
  `Tests/Component` or `Tests/Integration` whose name ends in `UnitTests`, `ComponentTests` or
  `IntegrationTests`.
- The Xcode project is generated from `project.yml` (`tools/generate-project.sh`) and never
  committed.
- `Sources/CouchloomCore` holds the seams between the parts. Change one only with the people who
  build on it.

## Tests

Swift Testing for everything in the package; XCTest only for the UI tests. Three levels, each test
in the one it belongs to:

- **unit**: pure logic. No socket, file or system service.
- **component**: one part with real TLS sockets on loopback and fakes of the other side (the
  transport against the loopback server, the client against the fake receiver).
- **integration**: the parts together against the fake receiver; the UI tests on the simulator.

Every line of `Sources/` and `App/` is covered by the union of the levels on macOS and on the iOS
simulator (`gates: combined=100`). Files only a device can run are listed with a reason each in
`tools/ci/coverage-excludes.txt` and `docs/COVERAGE.md`; make the line testable first, and delete
dead code rather than cover it. Write real assertions. What only a device can show goes into
`docs/DEVICE-CHECKS.md`.

## CI rules (shared CI, shreyasajj/ci)

- Third-party actions are pinned to a full commit SHA. Every tool CI installs is pinned by version
  and checksum.
- The required check is `report / CI passed`; keep the job id `report` in `ci.yml`.
- Never weaken a check to make CI pass.
- Nothing is signed or released by CI yet (`docs/SIGNING.md`).
