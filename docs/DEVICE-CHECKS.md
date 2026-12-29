# Checks on a real device

What CI cannot show: it has the iOS simulator only (iOS 26 and 27), no radio, no microphone, no
camera, no local network privacy prompt and no other VLAN. Every row is **untested-on-device** until
someone runs it and writes the date, the device and the iOS version next to it.

## Network and security

| # | Behaviour | Status | Manual check |
|---|---|---|---|
| D01 | The app connects to the TV's self-signed certificate by IP address and only by its pin | untested-on-device (proven on the simulator, `docs/TRANSPORT.md`) | Pair with a TV on the same network; the TV list shows Connected. Repeat on iOS 17 and iOS 18, and there once more with a build that has `NSAllowsLocalNetworking` removed (`docs/TRANSPORT.md`) |
| D02 | The local network prompt | untested-on-device | On a fresh install, note when the prompt appears (opening Find a TV, or the first connection) and its text. Decline: the app says what to do; neither discovery nor a typed address reaches the TV. Allow in Settings: both work |
| D03 | A TV on another VLAN by its stored address | untested-on-device | With routing but no multicast between the networks, pair by typing the address; leave and come back; the app reconnects without discovery |
| D04 | Another device answering at the TV's address | untested-on-device | Point the stored address at another TV or a machine with another certificate: "TV identity changed", nothing is sent |
| D05 | WebSocket with the credential | untested-on-device (proven on the simulator) | After pairing, the queue and now playing follow changes made at the TV within a second |
