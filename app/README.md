# ListenBrainz Scrobbler (Swift menu bar app)

A native replacement for the Python launch agent and menu bar helper. One process observes Music, queues
listens, and submits them, with a ♪ menu for token setup and controls. It reads MusicBrainz IDs from Picard's
ALAC tags exactly as the Python version does.

Requires macOS 13+ and Swift 5.9+ (Xcode or the Command Line Tools).

## Build and test

```sh
cd app
swift test                       # tracking, store, client, playing-now, MP4 tag tests
scripts/build-app.sh --install   # builds build/ListenBrainz Scrobbler.app and copies it to ~/Applications
```

By default the app is ad-hoc signed, and macOS forgets its Automation and Keychain approvals after every rebuild.
For a stable identity, create a certificate in Keychain Access (Certificate Assistant, Create a Certificate,
type Code Signing, for example "LB Scrobbler Local"), then:

```sh
SIGN_IDENTITY="LB Scrobbler Local" scripts/build-app.sh --install
```

## Migrating from the Python agent

The app uses the same state directory, database, and Keychain item, so the queue and token carry over.
Only one scrobbler may run, so remove the Python agents first:

```sh
lb-scrobbler menubar uninstall
lb-scrobbler uninstall
```

Then open the app, allow Music Automation when macOS asks, and allow Keychain access to the existing token
(choose Always Allow). Turn on Launch at Login from the menu.

## Differences from the Python agent

- No dry-run mode. Without a token, listens queue and are submitted once a token is set.
- Logs go to the unified log: `log stream --predicate 'subsystem == "io.github.nge.listenbrainz-scrobbler"'`.
- Status is in memory, not in `status.json`.
