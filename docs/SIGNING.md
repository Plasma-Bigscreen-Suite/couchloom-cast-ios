# Signing and distribution

Nothing is signed today. CI builds for the iOS simulator only, with no development team and no
identity, and makes no release or tag. `project.yml` has an empty `DEVELOPMENT_TEAM`.

## What the owner has to supply

| What | Where it comes from | Where it goes |
|---|---|---|
| Apple Developer Program membership, and its **Team ID** | developer.apple.com, "Membership details" | `DEVELOPMENT_TEAM` in `project.yml` |
| Two **App IDs**: `io.github.plasmabigscreensuite.couchloomcast` (the app) and `io.github.plasmabigscreensuite.couchloomcast.share` (the share extension) | Certificates, Identifiers & Profiles | They are in `project.yml` already. They cannot change after the first upload |
| The **App Group** `group.io.github.plasmabigscreensuite.couchloomcast`, turned on for both App IDs | The same place | In both entitlement files already |
| An **App Store Connect record** for the app; its privacy answer is "Data not collected", as `App/PrivacyInfo.xcprivacy` says | App Store Connect | TestFlight needs it |
| An **App Store Connect API key**: issuer id, key id and the `.p8` file, which can be downloaded once | App Store Connect, "Users and Access", "Integrations" | GitHub Actions secrets, only when CI is to sign. Never into the repository |

Without the paid membership a build can be tried on one's own device from Xcode for a few days at a time,
and there is no TestFlight.

## Capabilities

Both targets need two, and nothing else:

- **App Groups**: the list of paired TVs and the settings, shared with the extension.
- **Keychain Sharing**: the credential. The group is
  `$(AppIdentifierPrefix)io.github.plasmabigscreensuite.couchloomcast.shared`; the build puts the team's
  prefix into the entitlements and into `Info.plist`, where the app reads it.

The entitlement files are in place (`App/CouchloomCast.entitlements`,
`ShareExtension/ShareExtension.entitlements`). The local network, the camera and the microphone are usage
descriptions in `App/Info.plist`, not capabilities. The app has no push, background mode, multicast
entitlement or associated domain.

## The first build on a device

1. Put the Team ID into `project.yml` and run `sh tools/generate-project.sh`.
2. Open the project in Xcode, sign in with the account, and run the `CouchloomCast` scheme on the device.
   Signing is automatic: Xcode makes the certificate and the profiles.
3. Go through `docs/DEVICE-CHECKS.md`. D30 is the one that shows whether the groups are right.

## CI

There is no signing job. When one is wanted, `xcodebuild` can sign with the API key alone
(`-allowProvisioningUpdates` with `-authenticationKeyPath`, `-authenticationKeyID` and
`-authenticationKeyIssuerID`), so no certificate has to be stored. `.gitignore` refuses `.p8` files,
certificates and profiles.
