# ListenBrainz Scrobbler (Swift menu bar app)

A native replacement for the Python launch agent and menu bar helper. One process observes Music, queues
listens, and submits them. The ♪ menu shows what is playing, and Settings holds everything else. Tracks from
local ALAC files are submitted with the MusicBrainz IDs Picard wrote into their tags.

Requires macOS 13+ and Swift 5.9+ (Xcode or the Command Line Tools).

## Build and test

```sh
cd app
swift test                       # needs full Xcode for XCTest; CI runs it on every push
scripts/build-app.sh --install   # builds build/ListenBrainz Scrobbler.app and copies it to ~/Applications
```

By default the app is ad-hoc signed, and macOS forgets its Automation and Keychain approvals after every rebuild.
For a stable identity, create a certificate in Keychain Access (Certificate Assistant, Create a Certificate,
type Code Signing, for example "LB Scrobbler Local"), then:

```sh
SIGN_IDENTITY="LB Scrobbler Local" scripts/build-app.sh --install
```

## Menu bar icon

| Icon | Meaning |
| --- | --- |
| ♪ | Idle, or scrobbling a track with a recognized MusicBrainz recording ID |
| ♪ at 60% opacity | Scrobbling a track without a recognized recording ID (streamed or untagged) |
| ♪ with a slash | Scrobbling is paused |
| ♪ with lines | A problem needs attention: no token, a Music error, or blocked submissions |

## Settings

- **Launch at login** registers the app as a login item.
- **ListenBrainz account** validates a token before saving it to the Keychain.
- **Scrobble tracks after** sets the share of a track that must play, from 20% to 90% in steps of 10. The
  four-minute cap still applies, matching ListenBrainz's rule of half a track or four minutes.
- **Minimum track length** (10 seconds, 30 seconds, or 1 minute; default 30 seconds) ignores shorter tracks.
- **Include AirPlay speaker names** adds the speakers Music is playing to as `airplay_devices` in each listen
  and playing-now update. ListenBrainz keeps unrecognized `additional_info` fields, but its website does not
  display them. Listens are public by default, so speaker names are too.
- **Exclusions** skip tracks by title, album, artist, or genre. A rule matches the whole value, ignoring case,
  accents, and surrounding spaces. Excluded tracks are neither scrobbled nor shown as playing now.

## Migrating from the Python agent

The app uses the same state folder and database, so your queue carries over. Its Keychain item and bundle
identifier changed with the move to the `nge` namespace, so enter your token again in Settings, and allow
Music Automation when macOS asks.

Only one scrobbler may run. Remove the Python agents first, using the `lb-scrobbler` already installed on your
Mac, since it knows the old agent labels:

```sh
lb-scrobbler menubar uninstall   # skip if you never installed the menu bar helper
lb-scrobbler uninstall
```

## Differences from the Python agent

- No dry-run mode. Without a token, listens queue and are submitted once a token is set.
- Logs go to the unified log: `log stream --predicate 'subsystem == "io.github.nge.listenbrainz-scrobbler"'`.
- Status is in memory, not in `status.json`.
