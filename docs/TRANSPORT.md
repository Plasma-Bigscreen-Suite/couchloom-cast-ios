# The connection to a TV, and what proves it

The app talks to the receiver's native listener: TLS on port 8771, HTTP/1.1 and WebSockets, with the
TV's own long-lived self-signed certificate (P-256, name `couchloom-cast.local`, not a CA, ten
years). There is no certificate authority and no name to verify. What identifies the TV is its
**pin**: the SHA-256 of the certificate's SubjectPublicKeyInfo, base64url without padding, learned
at pairing.

`Sources/CouchloomTransport/URLSessionReceiverTransport.swift` is the only code that opens a
connection. It is the `ReceiverTransport` of `Sources/CouchloomCore/Transport.swift`.

## Rules

1. **Connect to an IP literal, always.** A name the person stored (`tv.home.arpa`) is resolved by
   the app (`HostResolver`) and the connection is made to the address. The pin is the identity, so
   the name adds nothing, and App Transport Security applies its rules for certificates to names.
2. **The pin decides, nothing else.** In the session's authentication challenge the transport takes
   the leaf certificate, cuts its SubjectPublicKeyInfo out of the DER (`TVPin(certificateDER:)`,
   any key type), hashes it and compares. Equal: the connection goes on. Anything else, and every
   other kind of challenge: cancelled. The system's own trust and name evaluation is not run.
3. **The credential follows the pin.** `ReceiverTrust.pinned(pin, bearerToken:)` sends
   `Authorization: Bearer …` on every request and WebSocket upgrade; with another key the TLS
   handshake is cancelled before any request exists. `ReceiverTrust.firstContact` (before pairing)
   accepts any key, cannot carry a credential, and reports the key as `HTTPResponse.peerPin` for the
   caller to compare with `info.pin`, the QR code and discovery.
4. **Redirects are never followed**, cookies and caches are off, the session is ephemeral, TLS 1.2
   is the minimum.
5. **Act on the message before the close code.** A voice session's `cancelled` and `error` messages
   say why it ended; the close code is for when no such message came.

## App Transport Security

`App/Info.plist`:

```xml
<key>NSAppTransportSecurity</key>
<dict>
    <key>NSAllowsLocalNetworking</key>
    <true/>
</dict>
```

What it is for: App Transport Security refuses, for public names, any certificate the system does
not trust, and a session delegate cannot loosen that. `NSAllowsLocalNetworking` is Apple's
exemption for local destinations: IP addresses, `.local` names and unqualified names. A TV is
always such a destination, and the app only ever makes `https` requests to it.

What was measured: on the iOS 26 and iOS 27 simulators the pinned connection by IP address works
**with this key and also without any ATS key** (the `ATSProbeHost` runs below). So on those systems
the key is not what makes the connection possible. It is kept because the measurement does not
cover iOS 17 and 18, which CI cannot run, and because Apple documents it as the setting for exactly
this traffic. It is safe: it loosens nothing for public names, and what it loosens for local
addresses (the system's certificate rules, which the pin replaces, and cleartext `http`, which the
transport never uses) the app does not rely on the system for. Check D01 of
`docs/DEVICE-CHECKS.md` asks for the same run on a device with iOS 17; if it also passes without
the key there, the key can go.

Not set, on purpose: `NSAllowsArbitraryLoads` (the app never needs a connection ATS would refuse to
a public name), `NSExceptionDomains` (there is no domain: TVs are reached by address).

With it go `NSLocalNetworkUsageDescription` (the system's local network prompt) and
`NSBonjourServices` with `_couchloom-cast._tcp` (finding TVs).

## The proofs

`Tests/Component/TransportComponentTests/TransportProofTests.swift`, against the TLS server of
`Tests/CouchloomTestSupport/LoopbackServer.swift`, which presents a certificate shaped like a
receiver's (`tools/make-test-identities.sh`) on every interface of the machine. CI runs them

- as package tests on macOS,
- as package tests on the iOS simulator (not inside an app),
- **inside the app** on the iOS simulator (`CouchloomCastHostedTests`), where the app's `Info.plist`
  applies,
- inside `ATSProbeHost`, an app with no ATS key,

on the newest iOS simulator of Xcode 26, and of Xcode 27 on `main` and every night (`docs/CI.md`).
Each prints `PROOF …` lines, which the
job summary shows.

### Results

Run on the simulators "iPhone 17, iOS 26.5" (Xcode 26.6) and "iPhone 17, iOS 27.2" (Xcode 27.1),
and on macOS 26 and 27.
The outcome was the same in all four ways of running on each.

| | Question | Test | Result |
|---|---|---|---|
| a | Does `URLSession` connect by IP address to a self-signed certificate, accepted only by the pin in the session delegate? | `pinnedHTTPSByLoopbackAddress` (127.0.0.1), `pinnedHTTPSByNetworkAddress` and `aWebSocketConnectsByNetworkAddress` (the machine's private IPv4 address, not loopback) | **Yes**, for HTTPS and for WebSockets, inside the app with the `Info.plist` above and inside an app without ATS keys |
| a | Is a different certificate refused? | `anotherCertificateIsRefusedAndNothingIsSent` | **Yes.** `TransportError.identityMismatch` with the pin that was presented; the server saw no request, so no credential left the device. Also for a WebSocket |
| a | Is the pin the only thing that lets it in? | `withoutThePinTheSystemRefusesTheCertificate` | **Yes.** A session without the delegate fails with `NSURLErrorServerCertificateUntrusted` (-1202) |
| b | Is `Authorization: Bearer …` delivered on a WebSocket upgrade? | `theBearerTokenArrivesOnAWebSocketUpgrade` | **Yes.** The server reads it from the upgrade request. `URLSessionWebSocketTask` made from a `URLRequest` keeps the header |
| c | Can close codes 4401, 4403, 4408, 4409, 1009 (and 1000, 1001, 1008) be read? | `theCloseCodeOfTheTVCanBeRead` | **Yes, all of them**, with the reason text, through `urlSession(_:webSocketTask:didCloseWith:reason:)`: `CloseCode.rawValue` carries codes that have no case. The message sent before the close frame is delivered first |
| c | What does a refused upgrade look like? | `aRefusedUpgradeShowsItsStatus` | The status (401, 403, 429) is in `task.response`, with `Retry-After`. The error body is not available: `TransportError.upgradeRefused(status:retryAfter:)` |
| c | A connection that breaks off without a close frame? | `aConnectionThatBreaksOffHasNoCloseCode` | `WebSocketClose(code: nil)` |

So the Network framework fallback is not needed, and a client may read the close code; the
contract's rule to act on the `cancelled` message's `reason` first still stands (rule 5), because
the message says more and arrives first.

## What the simulator cannot show

The local network privacy prompt and what a declined prompt does to connections by address; a TV
on another VLAN; a real radio; iOS 17 and 18 (the runners carry iOS 26 and 27). These are the first
rows of `docs/DEVICE-CHECKS.md`.

## If URLSession ever stops doing this

The fallback is Network framework: `NWConnection` with `NWProtocolTLS` and
`sec_protocol_options_set_verify_block` for the pin, and `NWProtocolWebSocket` for the sockets. App
Transport Security does not apply to it. It costs an HTTP/1.1 client of our own for the REST calls
(request writing, response and chunked-body parsing, connection reuse, timeouts) and gives no HTTP
status for a refused WebSocket upgrade. The test support's server is written on Network framework
and shows the TLS half of it working. It is not needed today.
