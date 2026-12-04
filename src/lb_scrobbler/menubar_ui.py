"""The rumps menu bar app, which only controls the launch agent."""

import logging
import subprocess
import threading
from collections.abc import Callable
from contextlib import closing

import rumps
from AppKit import (
    NSApplication,
    NSApplicationActivationPolicyAccessory,
)

from . import menubar, service
from .store import Store


logger = logging.getLogger(__name__)

REFRESH_SECONDS = 5


def background(action: Callable[[], None]) -> None:
    def work() -> None:
        try:
            action()
        except Exception as error:
            logger.warning('Menu action failed: %s', menubar.failure_text(error))

    threading.Thread(target=work, daemon=True).start()


def front() -> None:
    NSApplication.sharedApplication().activateIgnoringOtherApps_(True)


class MenuBarApp(rumps.App):  # type: ignore[misc]
    def __init__(self) -> None:
        super().__init__(
            'ListenBrainz Scrobbler', title=menubar.ICON, quit_button='Quit'
        )
        self.playback = rumps.MenuItem('Starting…')
        self.mbids = rumps.MenuItem('')
        self.queue = rumps.MenuItem('')
        self.toggle = rumps.MenuItem('Stop Service', callback=self.on_toggle)
        self.menu = [
            self.playback,
            self.mbids,
            self.queue,
            None,
            rumps.MenuItem('Set Token…', callback=self.on_set_token),
            rumps.MenuItem('Validate Token', callback=self.on_validate),
            None,
            rumps.MenuItem('Retry Failed Submissions', callback=self.on_retry),
            self.toggle,
            rumps.MenuItem('Restart Service', callback=self.on_restart),
            rumps.MenuItem('Open Log', callback=self.on_open_log),
        ]
        self.timer = rumps.Timer(self.refresh, REFRESH_SECONDS)
        self.timer.start()
        self.refresh(None)

    def refresh(self, _: object) -> None:
        loaded = service.loaded()
        summary = menubar.summarize(menubar.read_status(), loaded, menubar.now())
        self.title = summary.icon
        self.playback.title = summary.playback
        self.mbids.title = summary.mbids
        self.mbids.hidden = not summary.mbids
        self.queue.title = summary.queue
        self.toggle.title = 'Stop Service' if loaded else 'Start Service'

    def on_set_token(self, _: object) -> None:
        front()
        window = rumps.Window(
            message='Paste your ListenBrainz user token.',
            title='Set Token',
            ok='Validate and Save',
            cancel='Cancel',
            dimensions=(320, 24),
            secure=True,
        )
        response = window.run()
        if not response.clicked:
            return

        try:
            username = menubar.save_validated_token(response.text)
        except Exception as error:
            rumps.alert('Token not saved', menubar.failure_text(error))
            return

        restarted = ''
        if service.loaded():
            background(service.restart)
            restarted = ' The service is restarting.'
        rumps.alert('Token saved', f'Validated for {username}.{restarted}')
        self.refresh(None)

    def on_validate(self, _: object) -> None:
        front()
        try:
            username = menubar.validate_stored_token()
        except Exception as error:
            rumps.alert('Token check failed', menubar.failure_text(error))
            return
        rumps.alert('Token is valid', f'Signed in as {username}.')

    def on_retry(self, _: object) -> None:
        try:
            with closing(Store(service.STATE / service.DATABASE)) as store:
                store.retry()
        except Exception as error:
            front()
            rumps.alert('Retry failed', menubar.failure_text(error))
            return
        self.refresh(None)

    def on_toggle(self, _: object) -> None:
        background(service.stop if service.loaded() else service.start)

    def on_restart(self, _: object) -> None:
        background(service.restart)

    def on_open_log(self, _: object) -> None:
        subprocess.run(['open', str(service.STATE / 'service.log')], check=False)


def run() -> None:
    # Hide the Dock icon even when started outside an app bundle.
    NSApplication.sharedApplication().setActivationPolicy_(
        NSApplicationActivationPolicyAccessory
    )
    MenuBarApp().run()
