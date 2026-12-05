# listenbrainz-scrobbler

[![CI](https://github.com/nge/listenbrainz-scrobbler/actions/workflows/ci.yml/badge.svg)](https://github.com/nge/listenbrainz-scrobbler/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

Automatically submit Apple Music listens on macOS to ListenBrainz, including streamed songs outside your library. Tracks from local ALAC/AAC files are submitted with the MusicBrainz IDs Picard wrote into their tags.

## Menu bar app

The native app in [`app/`](app/README.md) is the supported way to run this. It adds a ♪ menu bar item, a Settings window, and AirPlay speaker metadata.

```sh
cd app
scripts/build-app.sh --install
```

See [`app/README.md`](app/README.md) for building, signing, settings, and migrating from the Python agent.

## Python agent (legacy)

The original background service is still in `src/` and is being replaced by the app. Install it from this repository, not from PyPI:

```sh
git clone https://github.com/nge/listenbrainz-scrobbler.git && cd listenbrainz-scrobbler
uv tool install --python 3.13 .
lb-scrobbler install --dry-run
lb-scrobbler status
```

Play a song and allow the background Python process to control Music when macOS asks. If access is denied, enable it in System Settings → Privacy & Security → Automation, then reinstall the agent. After the dry run works, quit other scrobblers to avoid duplicate submissions, then save your [ListenBrainz token](https://listenbrainz.org/settings/) in the login Keychain:

```sh
lb-scrobbler auth
lb-scrobbler install
lb-scrobbler retry       # Retry retained failures after fixing their cause
lb-scrobbler menubar install   # Optional menu bar helper for the Python agent
```

State and logs live in `~/Library/Application Support/listenbrainz-scrobbler/`. Queued listens are stored there with user-only permissions. The submission token is held separately in the login Keychain under `io.github.nge.listenbrainz-scrobbler`.

## Behavior

The current song appears on ListenBrainz as soon as playback is observed. Pausing or stopping playback clears this service's playing-now notification. These temporary updates are not saved as listening history and are discarded when playback changes. If the service is stopped or offline, an existing notification remains until ListenBrainz expires it.

A listen is submitted after observing half a track or four minutes of playback, whichever comes first, following [ListenBrainz's submission rule](https://listenbrainz.readthedocs.io/en/latest/users/api/core.html). Pauses, seeks, and observation gaps longer than ten seconds do not contribute listening time. Starting the service halfway through a song does not credit playback it did not observe.

Failed submissions stay queued with their original timestamps. Network and server errors are retried automatically. Inspect other failures with `status`, fix their cause, then run `retry`. After changing the token, run `lb-scrobbler install` to restart a manual installation. A crash during submission can occasionally cause a duplicate listen.

## Limits

Only playback observed on this Mac is captured. There is no history import or iPhone synchronization.

Polling cannot distinguish a natural repeat from manually seeking from the very end to the very beginning. It also cannot identify different recordings with identical title, artist, and album metadata. Track-start timestamps are estimated from the observed position, so seeking before the first observation can skew that estimate. Missing metadata is skipped.

For tracks backed by a local ALAC/AAC (`.m4a`) file, the scrobbler reads the MusicBrainz tags written by Picard and submits `recording_mbid`, `release_mbid`, `artist_mbids`, `release_group_mbid`, and `track_mbid` with each listen and playing-now update. Streamed tracks and untagged files are submitted by name only.

## License

Copyright (c) 2026 nge and Hakula. Licensed under the [MIT License](LICENSE).
