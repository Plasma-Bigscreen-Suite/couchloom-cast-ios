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
| `App/` | `@main`, the composition root that hands `CouchloomPlatform` to the features, `Info.plist`, the privacy manifest | everything |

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
