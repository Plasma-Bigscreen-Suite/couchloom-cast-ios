# Checks on a real device

What CI cannot show: it has the iOS simulator only (iOS 26 on pull requests, iOS 27 on `main`), no
radio, no microphone, no camera, no local network privacy prompt and no other VLAN. Every row is
**untested-on-device** until someone runs it and writes the date, the device and the iOS version next
to it.

## Network and security

| # | Behaviour | Status | Manual check |
|---|---|---|---|
| D01 | The app connects to the TV's self-signed certificate by IP address and only by its pin | untested-on-device (proven on the simulator, `docs/TRANSPORT.md`) | Pair with a TV on the same network; the TV list shows Connected. Repeat on iOS 17 and iOS 18, and there once more with a build that has `NSAllowsLocalNetworking` removed (`docs/TRANSPORT.md`) |
| D02 | The local network prompt | untested-on-device | On a fresh install, note when the prompt appears (opening Find a TV, or the first connection) and its text. Decline: the app says what to do; neither discovery nor a typed address reaches the TV. Allow in Settings: both work |
| D03 | A TV on another VLAN by its stored address | untested-on-device | With routing but no multicast between the networks, pair by typing the address; leave and come back; the app reconnects without discovery |
| D04 | Another device answering at the TV's address | untested-on-device | Point the stored address at another TV or a machine with another certificate: "TV identity changed", nothing is sent |
| D05 | WebSocket with the credential | untested-on-device (proven on the simulator) | After pairing, the queue and now playing follow changes made at the TV within a second |
| D06 | Finding TVs with Bonjour | untested-on-device (proven on loopback on macOS and the simulator) | Open Find a TV with the TV on: it is listed with its name within seconds. Turn the TV off: it goes away. Leave the app for a minute and come back: the list still follows |
| D07 | A stored name (`tv.home.arpa`, `tv.local`) | untested-on-device (`localhost` and addresses proven) | Pair by typing the TV's name; change the address behind it; the app still connects |

## Microphone

| # | Behaviour | Status | Manual check |
|---|---|---|---|
| D10 | Recording works and starts fast enough | untested-on-device | Say a sentence the moment the button goes down: its first word reaches the TV. The delay until the first audio is far below the 2 s buffer |
| D11 | A Bluetooth headset's microphone is not used | untested-on-device (the rule is tested, the route is not) | With AirPods connected and in the ears, speak to the iPhone from arm's length and whisper into them: the iPhone's own microphone is heard. Repeat with a wired and a USB headset: theirs is used |
| D12 | What takes the microphone away ends the turn | untested-on-device (the notifications are tested on the simulator) | While recording: receive a call, start Siri, press the lock button, go to the Home Screen, unplug a wired headset. Each time the orange dot goes out and the app says the turn ended |
| D13 | Other audio comes back | untested-on-device | Play music, make a voice request: the music pauses and goes on afterwards |
| D14 | Haptics while recording | untested-on-device | The press and the hold are felt while the microphone is on; an iPad feels nothing and works the same |
| D15 | The first word is heard | untested-on-device (the start buffer is tested with a fake microphone) | Speak at the moment of the press, once by tapping and once by holding: the transcript on the TV starts with the first word |
| D16 | The last syllable is heard | untested-on-device (the end of a recording is tested with a fake input) | Hold, speak, and let go on the last syllable: the transcript has it |
| D17 | What interrupts a turn cancels it on the TV too | untested-on-device | While listening: a call, Siri, the lock button, leaving the app. Each time the recording indicator goes out and the TV stops listening |
| D18 | Speech on weak Wi-Fi | untested-on-device | Speak at the edge of the Wi-Fi's range: the TV hears it in time or the turn ends with a message; speech never arrives late |
| D19 | The Wi-Fi goes after speaking | untested-on-device | Turn the Wi-Fi off right after the end of a request: the app says that it may have been carried out, and does not send it again |

## Camera

| # | Behaviour | Status | Manual check |
|---|---|---|---|
| D20 | The QR code on the TV is read | untested-on-device | From the sofa, point the iPhone at the TV's pairing code: it is read within two seconds, once |
| D21 | The picture is upright | untested-on-device | Turn the iPhone and an iPad through all orientations while scanning |
| D22 | The camera prompt | untested-on-device | It appears when the scanner opens, not before, with the app's text. Decline: the app says how to allow it and offers the typed code |

## The app and its share extension

| # | Behaviour | Status | Manual check |
|---|---|---|---|
| D30 | The Keychain group and the app group with real signing | untested-on-device (the app's side is proven on the simulator) | Pair in the app, then share a link with "Cast to TV": the extension knows the TV and may talk to it. Repeat after a restart, before and after the first unlock |
| D31 | The extension under the app's local network permission | untested-on-device | Share right after allowing it in the app; after declining it; and on a fresh install before the app was ever opened |
| D32 | "Cast to TV" is offered for the right things | untested-on-device | In Safari, Photos, Files (a song) and a text with a link it is in the share sheet; for a contact it is not |
| D33 | Home Screen quick actions | untested-on-device (the handling is tested on the simulator) | Hold the app's icon: "Remote" and "Send a link" with their pictures. Each opens its screen, with the app running and not running |
| D34 | AirPlay from the same device while the app is connected | untested-on-device | Mirror the iPhone to the TV and use the app's remote meanwhile |
| D35 | Backups | untested-on-device | Restore a backup to another device: the app starts with no TV |
