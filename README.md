# Couchloom Cast for iPhone and iPad

The iOS and iPadOS companion to [Couchloom Cast](https://github.com/Plasma-Bigscreen-Suite/couchloom-cast),
the local casting receiver for KDE Plasma Bigscreen: pair with a TV, share links, photos and videos to
it, use the phone as its remote, manage the shared queue and talk to the TV's assistant.

Everything stays on your network. The app talks to the TV directly over TLS, checks the TV's own
certificate against the identity it learned at pairing, and uses no account, no cloud service, no
analytics and no third-party SDK.

**Status:** the foundation is in place (the package, the connection to a TV and its proofs, the
Keychain, discovery, microphone and camera behind the app, CI). The app shows a welcome screen and
nothing else yet, and nothing is installable.

The Android app is [couchloom-cast-android](https://github.com/Plasma-Bigscreen-Suite/couchloom-cast-android).
Mirroring an iPhone's screen needs no app: the TV takes AirPlay.

## Build and test

Almost everything is a Swift package, so a Mac with the Command Line Tools is enough for it:

    tools/test.sh                 # every level of the package's tests, with coverage
    tools/test.sh unit            # one level

For the app itself, with Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen):

    sh tools/generate-project.sh  # writes CouchloomCast.xcodeproj from project.yml
    open CouchloomCast.xcodeproj

The project is never committed. iOS and iPadOS 17 or later.

## How it talks to the TV

HTTPS and WebSockets to the TV's address on port 8771. The TV's certificate is self-signed; the app
accepts it only when its public key has the pin learned at pairing, and sends its credential only
after that. `docs/TRANSPORT.md` has the details, the App Transport Security setting and the tests
that prove them.

## What it asks for

The local network (to reach the TV), the camera (only to read the pairing code) and the microphone
(only while you speak to the TV's assistant). Photos are picked in the system's own picker, which
needs no permission. It asks for nothing else and runs nothing in the background.

## Contract fixtures

`contract/` is a stamped copy of the receiver's fixtures and contract. Refresh it with

    sh tools/refresh-contract.sh ../couchloom-cast

## Layout

`Sources/` the package's modules · `App/` the app target · `ShareExtension/` "Cast to TV" in the share
sheet · `Tests/` by level · `contract/` the
receiver's contract · `tools/` scripts · `docs/` architecture, transport, CI, coverage, signing and
the checks that need a real device.

## License

MIT, see [LICENSE](LICENSE).
