# AGENTS.md: listenbrainz-scrobbler

`listenbrainz-scrobbler` is a macOS menu bar app, written in Swift, that submits Apple Music listens to ListenBrainz. `ScrobblerCore` holds the platform-independent logic and is the only target with tests. `ListenBrainzScrobbler` holds the app, Music observation, the Keychain, and the UI.

## Playback and persistence

Count observed playback only. Pauses, seeks, and observation gaps must not manufacture listening time. Preserve the original listen timestamp when retrying submissions.

Commit the playback checkpoint and a newly qualified listen in the same SQLite transaction. Changes to tracking or persistence need regression tests for the affected repeat, restart, or interruption behavior. The database schema and state folder (`~/Library/Application Support/listenbrainz-scrobbler/`) match the earlier Python agent so an existing queue carries over, so keep them compatible.

Rockbox import keys each entry by its raw logged timestamp, artist, album, and title, never by the converted time, so changing the timezone cannot cause a resubmission. The importer is read-only for the log file and records accepted batches in the `imported` table.

The library index caches tags by path, size, and modification date in the `library` table. Merge IDs by recording only where every file agrees, so a recording on several releases never receives a guessed release.

Only one process may own the tracker. The app holds `run.lock` for its lifetime.

## Music observation

The embedded script runs under macOS JavaScript for Automation, which has no Node.js APIs, so keep it free of Node.js modules and build steps. Preserve the persistent `osascript` process: starting a new process for every sample repeatedly initializes macOS input services. Keep control-flow bodies braced, including single-line returns.

Automation and Keychain consent attach to the app's code signature. A changed bundle identifier or signature can prompt again, so keep the identifier `io.github.nge.listenbrainz-scrobbler` stable.

## Settings and submitted data

Policy lives in `ScrobblePolicy` in `ScrobblerCore` and is read each sample, so a change applies without a restart. Anything added to `additional_info` is public on ListenBrainz by default, so new fields need a setting when they could identify a person or place.

Log submission identifiers and sanitized failure details only. Never log tokens, raw requests, or error descriptions that could contain them. UI messages for unexpected errors stay generic.

## Verification

```sh
swift test                    # needs full Xcode for XCTest; CI runs it on macOS
scripts/build-app.sh --install
```

No automated check reads Music. For a change to observation, check on macOS that streamed tracks outside the library are observed, that the signed app has Automation access, and that a local ALAC file shows "MusicBrainz IDs: found" in the menu.

Use absolute GitHub URLs for repository files in README links.
