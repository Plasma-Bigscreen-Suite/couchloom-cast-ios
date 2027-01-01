# Architecture

The app is a Swift package with a thin app target on top. The package builds and its tests run on a
Mac with the Command Line Tools alone and on the iOS simulator in CI.

## Modules

| Module | Holds | May import |
|---|---|---|
| `CouchloomCore` | The seams: protocols and their value types for the transport, the stores, discovery and the microphone; the TV's pin; an endpoint | Foundation, CryptoKit |
| `CouchloomTransport` | `URLSessionReceiverTransport`: HTTPS and WebSockets to one TV, accepted only by its pin (`docs/TRANSPORT.md`) | Core |
| `CouchloomProtocol` | The contract's wire models, constants, pairing maths, QR and link parsing | Core |
| `CouchloomClient` | The typed API over a transport, the events stream and snapshot, the pairing engine, transfers | Core, Protocol |
| `CouchloomVoice` | One voice turn: messages, the tap and hold state machine, the start buffer, framing | Core, Protocol |
| `CouchloomShare` | What a share is and what to do with it; the quick share decision | Core, Protocol, Client |
| `CouchloomPlatform` | The system behind the seams: Keychain, files, defaults, `NWBrowser`, name resolution, the microphone, the camera QR reader | Core |
| `CouchloomFeatures` | An `@Observable` model per feature. No SwiftUI, no system framework beyond Foundation and Observation | Core, Protocol, Client, Voice, Share |
| `CouchloomUI` | SwiftUI screens and components | Core, Protocol, Features |
| `App/` | `@main`, the composition root that hands `CouchloomPlatform` to the features (`AppEnvironment`), the Home Screen quick actions, `Info.plist`, the entitlements, the privacy manifest | everything |
| `ShareExtension/` | "Cast to TV" in the share sheet: a thin view controller, its `Info.plist` and entitlements | everything |

Not shipped: `CouchloomContract` (the stamped copy in `contract/`, as test resources) and
`CouchloomTestSupport` (`Tests/CouchloomTestSupport`: a TLS server on loopback, two test
identities, the fixture reader).

## Seams

`Sources/CouchloomCore/`:

- `Transport.swift`: `ReceiverTransport` (`HTTPTransport`, `WebSocketTransport`), `WebSocketConnection`,
  `ReceiverTransportFactory`, `ReceiverTrust`, `TransportError`, `WebSocketClose`.
- `ReceiverEndpoint.swift`: `ReceiverEndpoint`, `HostResolver`. Connections always go to an IP
  literal; a stored name is resolved by the app first.
- `Stores.swift`: `PairedTV`, `PairedTVStore`, `CredentialStore`, `SettingsStore`.
- `Discovery.swift`: `DiscoveredTV`, `DiscoveryState`, `TVDiscovery`.
- `Microphone.swift`: `MicrophoneCapture`, `VoiceAudioFormat`.
- `TVPin.swift`: the pin of a certificate, for any key type.

## The app shell

- `AppEnvironment` holds one implementation of every seam. `live()` is the device's own; nothing else
  makes a store, a transport or a microphone.
- `CouchloomPlatform` puts each system service behind a small protocol of its own (`KeychainItems`,
  `ServiceBrowser`, `AudioInput`, `QRCamera`), so what the app makes of the service is tested without
  it and the file with the bare calls stays small.
- The app and the extension share the app group's container (`FilePairedTVStore`), its defaults
  (`DefaultsSettingsStore`) and a Keychain group (`KeychainCredentialStore`). Both `Info.plist` files
  carry the two names (`CouchloomAppGroup`, `CouchloomKeychainGroup`).
- `QuickActions.shared.take()` gives the Home Screen action the person chose, once.
- Discovery finds a TV's address by opening a TCP connection to it and closing it again: that is how
  the Network framework resolves a service.

## A UI test's app

`App/UITesting` is in debug builds only. A UI test (`CastUITestCase` in
`Tests/UI/CouchloomCastUITests/Support`) starts a receiver on loopback in its own process and the app
with a `UITestScenario` in the launch environment (`COUCHLOOM_UI_TEST`): which TVs discovery lists,
what is paired, what the QR scanner reads. Everything is kept in memory, or with `storage` under a name,
so that it survives a relaunch. Connections are real. Declined permissions: `cameraAllowed = false`,
`microphoneAllowed = false`, `localNetworkDenied = true`.

## Colours and texts are in code

`CouchloomUI` has no resources. Its colours are in `Components/Palette.swift` and its texts are English
literals. An asset catalogue would add nothing the code does not do and would cost something: it is
compiled by `actool`, which the Command Line Tools do not have, so the package's tests on such a Mac
would run without the colours; and every process that shows a screen (the app, the share extension,
the hosted tests) would have to carry the package's resource bundle. The app target has a catalogue
for what the system itself reads: the icon and the accent colour. The package gets resources with the
second language, for its String Catalog.

## Tests

```
Tests/
  CouchloomTestSupport/              shared test doubles (a library target)
  Unit/<Name>UnitTests/              a test target per folder, level by suffix
  Component/<Name>ComponentTests/
  Integration/<Name>IntegrationTests/
  Hosted/                            compiled into the tests that run inside the app (project.yml)
  Hosts/ATSProbeHost/                an app without ATS keys, for the transport proofs
  UI/CouchloomCastUITests/           XCUITest
```

`tools/test.sh [unit] [component] [integration]` runs the package's levels on a Mac with coverage.
CI runs the package's integration level on the simulator only (`docs/CI.md`). Test code is built for the
simulator with the package's minimum, **iOS 17**, although the Mac builds it for macOS 15: what came
with iOS 18, such as `Mutex`, compiles on the Mac and fails in CI. Use a lock.
`Tests/Component/TransportComponentTests` is compiled twice more by the Xcode project: into the
tests hosted by the app and into the ones hosted by `ATSProbeHost`.

## The Xcode project

`project.yml` is the source; `tools/generate-project.sh` writes `CouchloomCast.xcodeproj` with
XcodeGen. It is generated in CI and by developers and never committed: a `project.pbxproj` cannot be
reviewed, merges badly, and could not be checked on a machine without Xcode. Schemes:
`CouchloomCast` (the app and its hosted tests), `CouchloomCastUI` (UI tests), `ATSProbe`.

## The contract copy

`contract/` holds `fixtures/`, `CONTRACT.md`, `STAMP` and `SHA256SUMS`, written by

    sh tools/refresh-contract.sh ../couchloom-cast

`ContractCopyTests` fails when the files and the manifest disagree or the stamp names another
protocol. `ContractFixtures.value("responses/info.json")` reads a fixture in a test.

## Follow-ups

Known, and not done yet:

- `EventStream` has no heartbeat: a TV that lost its power may go on showing as connected while nothing is
  sent (D43). `WebSocketConnection.ping()` is there for it.
- The sentences about how far a cast is exist twice, in `QuickShareWords` (the share sheet) and `CastWords`
  (the app's screens).
- `FileOffer(PickedFile)` sets `isCopy = false`, so the copies of picked files stay in the temporary folder
  `picked` after they were sent, for up to a day.
- `ShareExtension/ShareViewController.swift` is built but no test runs it.
- On iOS 27 a screen that is pushed while another is still sliding in loses its title and shows a back
  button it should not have. A TV's code that the camera reads at once would do that to the pairing screen.
- `VoiceUITests.testSpeaking` can fail when a runner stands still for more than 400 ms in the middle of a tap:
  the tap then counts as holding.
- Three UI tests each lost one tap on a loaded runner: `ShareUITests.testTheSettingsOfSharing`,
  `PairingUITests.testDeclinedThenClosedThenCanceled` and, on iOS 27,
  `TVsUITests.testTheConnectionIsLostAndComesBack`. Each time the tap was on a line of a list. In the first
  two the recording shows a screen that had been at rest for more than a second and did not react. Xcode's recording, which loaded the runner most of what
  could be taken away, is off since then (`docs/CI.md`). If it happens again, look for a cause in the lists.
