# listenbrainz-scrobbler

[![CI](https://github.com/hakulab/listenbrainz-scrobbler/actions/workflows/ci.yml/badge.svg)](https://github.com/hakulab/listenbrainz-scrobbler/actions/workflows/ci.yml)
[![Coverage](https://codecov.io/gh/hakulab/listenbrainz-scrobbler/graph/badge.svg)](https://codecov.io/gh/hakulab/listenbrainz-scrobbler)
[![PyPI](https://img.shields.io/pypi/v/listenbrainz-scrobbler)](https://pypi.org/project/listenbrainz-scrobbler/)
[![Python](https://img.shields.io/badge/python-3.13%2B-blue)](https://pypi.org/project/listenbrainz-scrobbler/)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](https://github.com/hakulab/listenbrainz-scrobbler/blob/main/LICENSE)
![WakaTime coding time for listenbrainz-scrobbler](https://wakatime.com/badge/user/f4a35a1f-0e29-4093-a647-e66aad164737/project/d19a5c45-2aa5-4e45-98b7-5b65a239d070.svg)

Automatically submit Apple Music listens on macOS to ListenBrainz, including streamed songs outside your library.

## Setup

On macOS, install [uv](https://docs.astral.sh/uv/), then install the [PyPI package](https://pypi.org/project/listenbrainz-scrobbler/) with Python 3.13:

```sh
uv tool install --python 3.13 listenbrainz-scrobbler
lb-scrobbler install --dry-run
lb-scrobbler status
```

For a declaratively managed service, use [Nix / Home Manager](#nix--home-manager).

Play a song and allow the background Python process to control Music when macOS asks. Check `status` for fresh observations and an advancing playback position. If access is denied, enable it in System Settings → Privacy & Security → Automation, then reinstall the agent. A successful foreground probe may still require a separate permission for the background service.

After the dry run works, quit other scrobblers to avoid duplicate submissions. Save your [ListenBrainz token](https://listenbrainz.org/settings/) in the login Keychain:

```sh
lb-scrobbler auth
lb-scrobbler install
```

For an existing SmashTunes setup, `lb-scrobbler auth --from-smashtunes` validates its stored ListenBrainz token and copies it into this service's Keychain entry. Neither command prints the token.

`install` starts the service immediately and at future logins. The agent runs the uv tool's Python environment, so keep that installation in place and never run `install` from a temporary `uvx` environment. A Python upgrade may require fresh macOS Automation or Keychain consent.

To upgrade, restart the agent against the updated tool environment:

```sh
lb-scrobbler stop
uv tool upgrade listenbrainz-scrobbler
lb-scrobbler install
```

## Menu bar app

On macOS, `lb-scrobbler menubar install` adds a ♪ menu bar item (and `~/Applications/ListenBrainz Scrobbler.app`) that starts at login. It shows what is playing, whether MusicBrainz IDs were found, and the submission queue, and offers Set Token, Validate Token, Retry, Start/Stop, Restart, and Open Log. The menu bar app only controls the launch agent; it does not observe Music itself. Run `lb-scrobbler menubar` for a foreground session, and `lb-scrobbler menubar uninstall` to remove it.

## Operation

```sh
lb-scrobbler probe       # Read Music without submitting
lb-scrobbler status      # Last observation and submission queue
lb-scrobbler stop        # Stop until reinstalled or the next login
lb-scrobbler uninstall   # Remove the launch agent
lb-scrobbler retry       # Retry retained failures after fixing their cause
```

`lb-scrobbler run --dry-run` runs in the foreground. Stop the LaunchAgent first, since only one process may own the playback tracker.

State and logs live in `~/Library/Application Support/listenbrainz-scrobbler/`. Queued listens are stored there with user-only permissions. The submission token is held separately in login Keychain under `xyz.hakula.listenbrainz-scrobbler`. Uninstalling the agent preserves both the queue and Keychain entry.

The current song appears on ListenBrainz as soon as playback is observed. Pausing or stopping playback clears this service's playing-now notification. These temporary updates are not saved as listening history and are discarded when playback changes. If the service is stopped or offline, an existing notification remains until ListenBrainz expires it.

A listen is submitted after observing half a track or four minutes of playback, whichever comes first, following [ListenBrainz's submission rule](https://listenbrainz.readthedocs.io/en/latest/users/api/core.html). Pauses, seeks, and observation gaps longer than ten seconds do not contribute listening time. Starting the service halfway through a song does not credit playback it did not observe.

Failed submissions stay queued with their original timestamps. Network and server errors are retried automatically. Inspect other failures with `status`, fix their cause, then run `retry`. After changing the token, run `lb-scrobbler install` to restart a manual installation. A crash during submission can occasionally cause a duplicate listen.

## Limits

Only playback observed on this Mac is captured. There is no history import or iPhone synchronization.

Polling cannot distinguish a natural repeat from manually seeking from the very end to the very beginning. It also cannot identify different recordings with identical title, artist, and album metadata. Track-start timestamps are estimated from the observed position, so seeking before the first observation can skew that estimate. Missing metadata is skipped.

For tracks backed by a local ALAC/AAC (`.m4a`) file, the scrobbler reads the MusicBrainz tags written by Picard and submits `recording_mbid`, `release_mbid`, `artist_mbids`, `release_group_mbid`, and `track_mbid` with each listen and playing-now update. Streamed tracks and untagged files are submitted by name only.

## Nix / Home Manager

Add a versioned flake input such as `github:hakulab/listenbrainz-scrobbler/v0.4.1`, then import the module in your Home Manager configuration:

```nix
imports = [ inputs.listenbrainz-scrobbler.homeManagerModules.default ];
services.listenbrainz-scrobbler.enable = true;
```

Home Manager replaces the manual installer's LaunchAgent under the same label while preserving the queue and Keychain token. Activate Home Manager, then check `lb-scrobbler status` to confirm the agent loaded and observations are fresh. The package path changes, so macOS may request Automation or Keychain access again. Use `lb-scrobbler auth` if no token is stored yet. After the module is active, remove the manual installation with `uv tool uninstall listenbrainz-scrobbler`. Nix configurations can also use `overlays.default` to add `listenbrainz-scrobbler` to their own package set on macOS.

The LaunchAgent starts at login, when Music and the login Keychain are available. After changing the token, restart the loaded agent with `launchctl kickstart -k "gui/$(id -u)/xyz.hakula.listenbrainz-scrobbler"`. To change the service configuration, edit the module options and reactivate Home Manager. To remove the agent, set `services.listenbrainz-scrobbler.enable = false` and reactivate.

## Releases

Releases follow the [versioning policy](https://github.com/hakulab/listenbrainz-scrobbler/blob/main/RELEASING.md#versioning), and the [changelog](https://github.com/hakulab/listenbrainz-scrobbler/blob/main/CHANGELOG.md) lists each release's changes. [GitHub releases](https://github.com/hakulab/listenbrainz-scrobbler/releases) also provide wheels, source archives, and checksums.

## License

Copyright (c) 2026 [Hakula](https://hakula.xyz). Licensed under the [MIT License](https://github.com/hakulab/listenbrainz-scrobbler/blob/main/LICENSE).
