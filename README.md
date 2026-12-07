# listenbrainz-scrobbler

[![CI](https://github.com/nge/listenbrainz-scrobbler/actions/workflows/ci.yml/badge.svg)](https://github.com/nge/listenbrainz-scrobbler/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

A macOS menu bar app that submits your Apple Music listens to ListenBrainz, including streamed songs outside your library. Tracks from local ALAC and MP3 files are submitted with the MusicBrainz IDs Picard wrote into their tags.

One process observes Music, queues listens, and submits them. The ♪ menu shows what is playing, and Settings holds everything else.

Requires macOS 13 or later and Swift 5.9 or later (Xcode or the Command Line Tools).

## Build and install

```sh
scripts/build-app.sh --install   # builds build/ListenBrainz Scrobbler.app and copies it to ~/Applications
swift test                       # needs full Xcode for XCTest; CI runs it on every push
```

Open the app, allow Music Automation when macOS asks, then open Settings, paste your [ListenBrainz token](https://listenbrainz.org/settings/), and choose Validate and Save. Turn on Launch at login there too.

By default the app is ad-hoc signed, and macOS forgets its Automation and Keychain approvals after every rebuild. For a stable identity, create a certificate in Keychain Access (Certificate Assistant, Create a Certificate, type Code Signing, for example "LB Scrobbler Local"), then:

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
- **Scrobble tracks after** sets the share of a track that must play, from 20% to 90% in steps of 10. The four-minute cap still applies, matching [ListenBrainz's rule](https://listenbrainz.readthedocs.io/en/latest/users/api/core.html) of half a track or four minutes.
- **Minimum track length** (10 seconds, 30 seconds, or 1 minute; default 30 seconds) ignores shorter tracks.
- **Include AirPlay speaker names** adds the speakers Music is playing to as `airplay_devices` in each listen and playing-now update. ListenBrainz keeps unrecognized `additional_info` fields, but its website does not display them. Listens are public by default, so speaker names are too.
- **Exclusions** skip tracks by title, album, artist, or genre. A rule matches the whole value, ignoring case, accents, and surrounding spaces. Excluded tracks are neither scrobbled nor shown as playing now.

## Rockbox scrobbles

Choose **Submit Rockbox Scrobbles…** to send the `.scrobbler.log` written by Rockbox's Last.fm plugin. The first time, pick the file with the file chooser (press ⇧⌘. to show hidden files; Rockbox names it `.scrobbler.log` in the player's root). The app remembers the location, and asks again if the player is not mounted.

A review window lists every scrobble. Untick any you do not want, then choose Submit, or Cancel to close without sending anything.

- Entries Rockbox marked as skipped start unticked, and entries already submitted or with an invalid time cannot be ticked.
- Rockbox records the player's local time instead of UTC, so choose the timezone the player's clock was set to. It defaults to this Mac's timezone, and the app remembers your choice.
- Rockbox logs only one MusicBrainz ID per track, the recording ID, and none for FLAC or Ogg files. To submit the release, release group, track, and artist IDs too, choose your Music library folder in the window. The app indexes the MusicBrainz tags in your files once (later scans read only changed files) and matches log entries to files by recording ID. When one recording appears on several releases in your library, the release is left out rather than guessed. Library files in `.m4a`, `.mp4`, and `.mp3` (ID3v2.3 or v2.4) are indexed. FLAC and other formats are not.
- Listens are submitted as `Rockbox` listens.
- The app never changes or deletes the log. It remembers what it sent, so reopening the same log will not offer those entries again.

## Behavior

The current song appears on ListenBrainz as soon as playback is observed. Pausing or stopping playback clears this app's playing-now notification. These temporary updates are not saved as listening history and are discarded when playback changes. If the app is closed or offline, an existing notification remains until ListenBrainz expires it.

Pauses, seeks, and observation gaps longer than ten seconds do not contribute listening time. Starting the app halfway through a song does not credit playback it did not observe.

Failed submissions stay queued with their original timestamps. Network and server errors are retried automatically. Choose Retry Failed Submissions in the menu after fixing the cause of other failures, such as a rejected token. Without a token, listens queue and are submitted once one is set. A crash during submission can occasionally cause a duplicate listen.

State lives in `~/Library/Application Support/listenbrainz-scrobbler/`, with user-only permissions. The token is held in the login Keychain under `io.github.nge.listenbrainz-scrobbler`. Logs go to the unified log:

```sh
log stream --predicate 'subsystem == "io.github.nge.listenbrainz-scrobbler"'
```

## Limits

Only playback observed on this Mac is captured. There is no history import or iPhone synchronization.

Polling cannot distinguish a natural repeat from manually seeking from the very end to the very beginning. It also cannot identify different recordings with identical title, artist, and album metadata. Track-start timestamps are estimated from the observed position, so seeking before the first observation can skew that estimate. Tracks with missing metadata are skipped.

## Moving from the Python agent

Earlier versions were a Python background service. This app reads its queue, but not its token or Keychain item, so enter your token again in Settings. Only one scrobbler may run, so remove the old agents first, using the `lb-scrobbler` command still installed on your Mac:

```sh
lb-scrobbler menubar uninstall   # skip if you never installed the menu bar helper
lb-scrobbler uninstall
uv tool uninstall listenbrainz-scrobbler
```

## License

Copyright (c) 2026 nge and Hakula. Licensed under the [MIT License](LICENSE).
