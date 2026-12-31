# Couchloom Cast for iPhone and iPad

The iOS and iPadOS companion to [Couchloom Cast](https://github.com/Plasma-Bigscreen-Suite/couchloom-cast),
the local casting receiver for KDE Plasma Bigscreen: pair with a TV, share links, photos and videos to
it, use the phone as its remote, manage the shared queue and talk to the TV's assistant.

Everything stays on your network. The app talks to the TV directly over TLS, checks the TV's own
certificate against the identity it learned at pairing, and uses no account, no cloud service, no
analytics and no third-party SDK.

**Status:** in development, and nothing is installable yet. The app finds a TV, pairs with it by QR code
or typed code, stays connected and manages several TVs. The screens for casting, the remote, the queue,
sharing and the assistant are being added.

The Android app is [couchloom-cast-android](https://github.com/Plasma-Bigscreen-Suite/couchloom-cast-android).
Mirroring an iPhone's screen needs no app: the TV takes AirPlay.

## Build

iOS and iPadOS 17 or later, Swift 6, no dependency. For the app, with Xcode 26 or later and
[XcodeGen](https://github.com/yonaskolb/XcodeGen):

    sh tools/generate-project.sh  # writes CouchloomCast.xcodeproj from project.yml
    open CouchloomCast.xcodeproj

The project is never committed. It builds for the simulator as it is; a device needs a signing team
(`docs/SIGNING.md`).

### Without Xcode

Everything but the app target is a Swift package, so a Mac with the Command Line Tools builds and tests
it. With the tools of macOS 27 choose the macOS 26 SDK, for every command:

    export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
    tools/test.sh

With the macOS 27 SDK SwiftUI's `@State` is a macro whose plugin only Xcode has, and the build stops with
"plugin for module 'SwiftUIMacros' not found".

## Test

    tools/test.sh                 # every level of the package's tests, with coverage
    tools/test.sh unit            # one level: unit, component or integration

Use this and not `swift test`: it tells the compiler where the test macros are, and it notices a test
folder that did not run. A new folder under `Tests/Unit`, `Tests/Component` or `Tests/Integration` is a
new test target by itself.

- Test code must build for **iOS 17**, although the Mac builds it for macOS: what came with iOS 18, such
  as `Mutex`, compiles here and fails in CI.
- What needs the simulator runs in CI: the tests inside the app (`Tests/Hosted`), the UI tests and the
  rendered screens.
- What needs a device is done by hand: `docs/DEVICE-CHECKS.md`.

## CI

Every pull request runs on one Mac with Xcode 26: the package's unit and component tests on macOS; then
all of its tests, the tests inside the app and the UI tests on an iPhone simulator, and the UI tests on an
iPad simulator. The integration tests run on the simulator only. The required check is
`report / CI passed`; it includes 100% line coverage of `Sources/` and `App/`.

The same tests run on iOS 27 after each merge and every night, because runners for it are scarce. An open
issue "CI: the iOS 27 tests fail on main" says when they fail. A job that ends with "not acquired by
Runner" was never started: run it again. `docs/CI.md` has the rest.

## How it talks to the TV

- HTTPS and WebSockets straight to the TV's address, port 8771. Nothing goes through a server elsewhere.
- The TV's certificate is self-signed. The app accepts it only when its public key has the pin learned at
  pairing, and sends its credential only after that. Another key is reported as a changed identity, and
  nothing is sent.
- TVs on the same network are found with Bonjour. A TV on another network is reached by its address or
  name, as long as the networks are routed to each other.
- The credential is in the Keychain, for this device only. The list of TVs has no secret in it and is left
  out of backups.

`docs/TRANSPORT.md` has the details, the App Transport Security setting and the tests that prove them.

## Permissions

| Permission | For | Asked |
|---|---|---|
| Local network | Finding the TV and every connection to it | The first time the app looks for a TV or connects |
| Camera | Reading the pairing code on the TV | When the scanner opens. The code can be typed instead |
| Microphone | Speaking to the TV's assistant | After turning the assistant's microphone on in the app. Requests can be typed instead |

Photos are picked in the system's own picker, which needs no permission. The app asks for nothing else and
runs nothing in the background.

## Contract fixtures

The TV's side of the protocol belongs to
[couchloom-cast](https://github.com/Plasma-Bigscreen-Suite/couchloom-cast). `contract/` is a stamped copy
of its contract and fixtures, and the tests check the app against it. Never edit it; refresh it from a
checkout with

    sh tools/refresh-contract.sh ../couchloom-cast

`contract/STAMP` says which commit it came from.

## Layout

| Folder | Holds |
|---|---|
| `Sources/` | The package's modules, from the seams (`CouchloomCore`) to the screens (`CouchloomUI`) |
| `App/` | The app target: start, composition root, `Info.plist`, entitlements, icon |
| `ShareExtension/` | "Cast to TV" in the share sheet |
| `Tests/` | By level, with the fake receiver in `CouchloomTestSupport` |
| `contract/` | The receiver's contract |
| `tools/` | Scripts, the ones of CI in `tools/ci` |
| `docs/` | [Architecture](docs/ARCHITECTURE.md), [transport](docs/TRANSPORT.md), [CI](docs/CI.md), [coverage](docs/COVERAGE.md), [signing](docs/SIGNING.md), [device checks](docs/DEVICE-CHECKS.md) |

## License

MIT, see [LICENSE](LICENSE).
