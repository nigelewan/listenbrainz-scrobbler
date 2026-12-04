"""Menu bar state and installation, free of UI imports so tests run anywhere."""

import json
import math
import plistlib
import shlex
import shutil
import subprocess
import sys
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from . import service
from .client import validate_token
from .credentials import load_token, save_token


MENUBAR_LABEL = f'{service.LABEL}.menubar'
MENUBAR_PLIST = Path.home() / 'Library/LaunchAgents' / f'{MENUBAR_LABEL}.plist'
MENUBAR_TARGET = f'{service.DOMAIN}/{MENUBAR_LABEL}'
APP_PATH = Path.home() / 'Applications' / 'ListenBrainz Scrobbler.app'
APP_EXECUTABLE = 'launch'

STALE_AFTER = 30.0
ICON = '♪'
ICON_ALERT = '♪!'


@dataclass(frozen=True)
class Summary:
    icon: str
    playback: str
    mbids: str
    queue: str


def read_status() -> dict[str, Any] | None:
    """Return the daemon's last status, or nothing if absent or unreadable."""
    try:
        status = json.loads((service.STATE / service.STATUS).read_text('utf-8'))
    except (OSError, ValueError):
        return None
    return status if isinstance(status, dict) else None


def summarize(status: dict[str, Any] | None, loaded: bool, now: float) -> Summary:
    """Describe the service for the menu without trusting the status file's shape."""
    status = status or {}
    sample = status.get('sample')
    sample = sample if isinstance(sample, dict) else {}
    raw_updated = status.get('updated_at')
    updated_at = (
        float(raw_updated)
        if isinstance(raw_updated, int | float) and math.isfinite(raw_updated)
        else None
    )
    error = status.get('error')

    pending = status.get('pending') if isinstance(status.get('pending'), int) else 0
    blocked = status.get('blocked') if isinstance(status.get('blocked'), int) else 0
    queue = f'Queue: {pending} pending'
    if blocked:
        queue += f', {blocked} blocked'

    icon = ICON
    mbids = ''
    if not loaded:
        icon = ICON_ALERT
        playback = 'Service not running'
    elif updated_at is None:
        playback = 'Waiting for first observation'
    elif isinstance(error, str) and error:
        icon = ICON_ALERT
        playback = f'Error: {error}'
    elif now - updated_at > STALE_AFTER:
        icon = ICON_ALERT
        playback = 'No recent observations'
    elif sample.get('state') == 'playing':
        playback = f'Playing: {sample.get("artist", "")} – {sample.get("title", "")}'
    elif sample.get('state') == 'paused':
        playback = 'Paused'
    else:
        playback = 'Idle'

    if status.get('dry_run') and loaded:
        playback = f'Dry run · {playback}'
    if sample.get('state') == 'playing' and sample.get('path'):
        found = isinstance(sample.get('mbids'), dict) and sample['mbids'].get(
            'recording_mbid'
        )
        mbids = 'MusicBrainz IDs: found' if found else 'MusicBrainz IDs: missing'
    if blocked:
        icon = ICON_ALERT
    return Summary(icon, playback, mbids, queue)


def failure_text(error: Exception) -> str:
    # Transport and Keychain exceptions may carry sensitive context.
    return str(error) if isinstance(error, RuntimeError) else type(error).__name__


def save_validated_token(token: str) -> str:
    """Validate a token, store it in the Keychain, and return the user name."""
    token = token.strip()
    if not token:
        raise RuntimeError('No ListenBrainz token supplied')

    username = validate_token(token)
    save_token(token)
    return username


def validate_stored_token() -> str:
    return validate_token(load_token())


def write_bundle(app: Path, python: str) -> Path:
    """Create a minimal agent-style app that launches the menu bar module."""
    contents = app / 'Contents'
    executable = contents / 'MacOS' / APP_EXECUTABLE
    executable.parent.mkdir(parents=True, exist_ok=True)

    info = {
        'CFBundleName': 'ListenBrainz Scrobbler',
        'CFBundleIdentifier': MENUBAR_LABEL,
        'CFBundleExecutable': APP_EXECUTABLE,
        'CFBundlePackageType': 'APPL',
        'CFBundleVersion': '1',
        'LSUIElement': True,
    }
    (contents / 'Info.plist').write_bytes(plistlib.dumps(info))
    executable.write_text(
        f'#!/bin/sh\nexec {shlex.quote(python)} -m lb_scrobbler.cli menubar\n'
    )
    executable.chmod(0o755)
    return executable


def install() -> None:
    if service.from_nix_store():
        raise RuntimeError(
            'Install the menu bar app from a uv tool, not the Nix package'
        )

    try:
        import rumps  # noqa: F401
    except ImportError as error:
        raise RuntimeError('The rumps package is not installed') from error

    executable = write_bundle(APP_PATH, sys.executable)
    service.STATE.mkdir(parents=True, exist_ok=True, mode=0o700)
    log = str(service.STATE / 'menubar.log')
    config = {
        'Label': MENUBAR_LABEL,
        'ProgramArguments': [str(executable)],
        'WorkingDirectory': str(service.STATE),
        'RunAtLoad': True,
        'KeepAlive': {'SuccessfulExit': False},
        'ThrottleInterval': 30,
        'StandardOutPath': log,
        'StandardErrorPath': log,
    }
    MENUBAR_PLIST.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(['launchctl', 'bootout', MENUBAR_TARGET], capture_output=True)
    MENUBAR_PLIST.write_bytes(plistlib.dumps(config))
    subprocess.run(
        ['launchctl', 'bootstrap', service.DOMAIN, str(MENUBAR_PLIST)], check=True
    )


def uninstall() -> None:
    subprocess.run(['launchctl', 'bootout', MENUBAR_TARGET], capture_output=True)
    MENUBAR_PLIST.unlink(missing_ok=True)
    shutil.rmtree(APP_PATH, ignore_errors=True)


def now() -> float:
    return time.time()
