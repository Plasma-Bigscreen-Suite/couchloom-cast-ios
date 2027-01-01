# Checks on a real device

What CI cannot show: it has the iOS simulator only (iOS 26 on pull requests, iOS 27 on `main`), no
radio, no microphone, no camera, no local network privacy prompt and no other VLAN. Every row is
**untested-on-device** until someone runs it and writes the date, the device and the iOS version next
to it.

## Network and security

| # | Behaviour | Status | Manual check |
|---|---|---|---|
| D01 | The app connects to the TV's self-signed certificate by IP address and only by its pin | untested-on-device (proven on the simulator, `docs/TRANSPORT.md`) | Pair with a TV on the same network; the TV list shows Connected. Repeat on iOS 17 and iOS 18, and there once more with a build that has `NSAllowsLocalNetworking` removed (`docs/TRANSPORT.md`) |
| D02 | The local network prompt | untested-on-device | On a fresh install, note when the prompt appears (opening Find a TV, or the first connection) and its text. Decline: Find a TV and a typed address both say to turn on Local Network, and neither reaches the TV. "Open Settings" opens the app's page. After allowing it, "Search again" finds the TV and a typed address works |
| D03 | A TV on another VLAN by its stored address | untested-on-device | With routing but no multicast between the networks, pair by typing the address; leave and come back; the app reconnects without discovery |
| D04 | Another device answering at the TV's address | untested-on-device | Point the stored address at another TV or a machine with another certificate: "TV identity changed", nothing is sent |
| D05 | WebSocket with the credential | untested-on-device (proven on the simulator) | After pairing, the queue and now playing follow changes made at the TV within a second |
| D06 | Finding TVs with Bonjour | untested-on-device (proven on loopback on macOS and the simulator) | Open Find a TV with the TV on: it is listed with its name within seconds. Turn the TV off: it goes away. Leave the app for a minute and come back: the list still follows |
| D07 | A stored name (`tv.home.arpa`, `tv.local`) | untested-on-device (`localhost` and addresses proven) | Pair by typing the TV's name; change the address behind it; the app still connects |

## Staying connected

| # | Behaviour | Status | Manual check |
|---|---|---|---|
| D40 | The iPhone changes network | untested-on-device | With the app open, turn Wi-Fi off and on, then move to another access point: it connects again by itself and shows the current state |
| D41 | The address follows the TV | untested-on-device | Give the TV another DHCP address while the app is open: it reconnects by itself, and Your TVs still has one entry |
| D42 | Back from the background | untested-on-device | Leave the app for a minute and return: it is connected again within a few seconds and the state is current. Do it once with a cast under way: it shows its real status |
| D43 | The TV loses its power | untested-on-device | Unplug the TV while the app is open and idle, and note how long the app still shows it as connected: nothing asks an idle connection for a sign of life |
| D44 | A large video over Wi-Fi with an interruption | untested-on-device | Send one, turn Wi-Fi off for some seconds in the middle: the app says that it was not sent, the TV keeps no part of it, and "Try again" sends it from the start |
| D45 | Forget tells the TV | untested-on-device | Forget a connected TV: this iPhone is gone from the TV's own list as well |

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
| D22 | The camera prompt | untested-on-device (the declined state is tested on the simulator) | It appears when the scanner opens, not before, with the app's text. Decline: the scanner explains it, "Allow camera" opens Settings and "Enter the code instead" goes on without the camera |

## The app and its share extension

| # | Behaviour | Status | Manual check |
|---|---|---|---|
| D30 | The Keychain group and the app group with real signing | untested-on-device (the app's side is proven on the simulator) | Pair in the app, then share a link with "Cast to TV": the extension knows the TV and may talk to it. Repeat after a restart, before and after the first unlock |
| D31 | The extension under the app's local network permission | untested-on-device | Share right after allowing it in the app; after declining it; and on a fresh install before the app was ever opened |
| D32 | "Cast to TV" is offered for the right things | untested-on-device | In Safari, Photos, Files (a song) and a text with a link it is in the share sheet; for a contact it is not |
| D33 | Home Screen quick actions | untested-on-device (the handling is tested on the simulator) | Hold the app's icon: "Remote" and "Send a link" with their pictures. Each opens its screen, with the app running and not running |
| D34 | AirPlay from the same device while the app is connected | untested-on-device | Mirror the iPhone to the TV and use the app's remote meanwhile |
| D35 | Backups | untested-on-device | Restore a backup to another device: the app starts with no TV |

## Accessibility

| # | Behaviour | Status | Manual check |
|---|---|---|---|
| D50 | Pairing with VoiceOver | untested-on-device | Pair with VoiceOver on: every control is named, the codes are spelled out |
| D51 | Pairing with the largest text | untested-on-device (rendered in CI) | Pair with the largest accessibility text size: nothing is cut off and every button can be reached |

## Casting, remote, queue and photos

| # | Behaviour | Status | Manual check |
|---|---|---|---|
| D60 | What the photo picker gives | untested-on-device | Pick a photo, a HEIC photo, a GIF and a video: each arrives as a file the TV can show, HEIC as JPEG, and no permission is asked |
| D61 | Files from the Files app | untested-on-device | Choose several, one of them only in iCloud: "Preparing…" shows, then they are handed over |
| D62 | The paste button | untested-on-device | With a link copied in Safari, then with a text from Messages: the link is there, and iOS shows no paste question |
| D63 | Haptics on the remote | untested-on-device | Every key is felt once |
| D64 | Dragging a queue row | untested-on-device (the order is tested in the app on the simulator) | It follows the finger and stays where it was dropped |
| D65 | VoiceOver on the remote, the sliders and the queue | untested-on-device | Up, OK and Down are found by their names; a swipe up on Volume is louder; "Move down" is among a row's actions |
| D66 | Real playback | untested-on-device | "Now playing" appears only when the TV plays, and the position runs in step with it |

## Assistant and mirroring

| # | Behaviour | Status | Manual check |
|---|---|---|---|
| D70 | Holding the tile while the panel opens | untested-on-device | Hold "Ask" on Home, on an iPhone and an iPad, and talk for five seconds, sliding the finger a little: the panel opens, and recording goes on until the finger lifts |
| D71 | The first word on a tile in a scrolling list | untested-on-device | Speak at the moment of touching the tile: the transcript has the first word. A scroll view may hold a touch back for about 150 ms |
| D72 | Scrolling from the tile | untested-on-device | Swipe quickly, starting on the tile: the list scrolls and nothing is recorded |
| D73 | The microphone prompt | untested-on-device | On a fresh install it appears only after "Use the microphone" or the switch in More. Decline: the panel leads to Settings, and typing works |
| D74 | The assistant with VoiceOver | untested-on-device | Double-tap the tile: it records, and VoiceOver says nothing until the microphone is off; then it reads the answer |
| D75 | A film during a request | untested-on-device | Play a film on the TV and ask: it goes on, turned down, and is as loud as before afterwards |
| D76 | AirPlay by the steps of the Mirror screen | untested-on-device | Follow them on an iPhone and an iPad: the TV has the name shown there and asks for what the screen says. Home on the TV ends it, and so does Stop in the app |

## The share sheet

`ShareExtension/ShareViewController.swift` is built in CI and no test runs it. See D30 to D32 as well.

| # | Behaviour | Status | Manual check |
|---|---|---|---|
| D80 | The sheet opens from real apps | untested-on-device (shown inside the app on the simulator) | Share from Safari, YouTube, Spotify, Photos and Files: the link or the file is recognised, and a PDF is refused |
| D81 | Photos from the library | untested-on-device | Share a HEIC photo, a Live Photo, a RAW photo and a video that is only in iCloud: each arrives and shows on the TV |
| D82 | Memory with a large video | untested-on-device | Share a video of more than 2 GB: the sheet stays open to the end, and the free space is back afterwards |
| D83 | Closing ends the transfer | untested-on-device (shown inside the app on the simulator) | Close the sheet in the middle of a large video: the TV's transfer is gone within a few seconds. A swipe down does not close the sheet |
| D84 | A share waits for the first TV | untested-on-device (tested with two starts of the app on the simulator) | Without a paired TV share a link, then a photo; open the app and pair: the photo is offered, once |
| D85 | The screen locks during a transfer | untested-on-device | Lock the phone in the middle of a large video: the sheet says what happened, and "Try again" works |
