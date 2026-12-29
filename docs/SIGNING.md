# Signing and distribution

Nothing is signed today. CI builds for the iOS simulator only, with no development team and no
identity, and makes no release or tag. `project.yml` has an empty `DEVELOPMENT_TEAM`.

A build on a device or on TestFlight needs, from the owner of the Apple developer account:

1. Apple Developer Program membership and its Team ID.
2. The bundle identifiers: `io.github.plasmabigscreensuite.couchloomcast` (the app) and
   `io.github.plasmabigscreensuite.couchloomcast.share` (the share extension). They cannot change
   after the first upload.
3. Two capabilities on both identifiers: the App Group
   `group.io.github.plasmabigscreensuite.couchloomcast` (the list of paired TVs, shared with the
   extension) and Keychain Sharing (the credential). Nothing else: the local network, the camera
   and the microphone are usage descriptions in `App/Info.plist`, not capabilities, and the app has
   no push, background mode, multicast entitlement or associated domain. The entitlement files are in
   place (`App/CouchloomCast.entitlements`, `ShareExtension/ShareExtension.entitlements`); the
   Keychain group is `$(AppIdentifierPrefix)io.github.plasmabigscreensuite.couchloomcast.shared`,
   and the build puts the team's prefix into it and into `Info.plist`.
4. For CI: an App Store Connect API key (issuer id, key id and the `.p8` file) stored as Actions
   secrets. Never commit signing material; `.gitignore` refuses the usual files.
5. An App Store Connect record for the app, and "Data not collected" as its privacy answer
   (`App/PrivacyInfo.xcprivacy` says the same).
