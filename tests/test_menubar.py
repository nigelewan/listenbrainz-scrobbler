import json
import plistlib
import stat
from unittest.mock import Mock

import pytest

from lb_scrobbler import cli, menubar


NOW = 1_000_000.0


def status(**overrides):
    data = {
        'updated_at': NOW - 2,
        'dry_run': False,
        'sample': {'state': 'playing', 'title': 'Song', 'artist': 'Band', 'path': ''},
        'error': None,
        'pending': 0,
        'blocked': 0,
    }
    return {**data, **overrides}


def test_playing_track_summary():
    summary = menubar.summarize(status(), True, NOW)

    assert summary.icon == menubar.ICON
    assert summary.playback == 'Playing: Band – Song'
    assert summary.queue == 'Queue: 0 pending'
    assert summary.mbids == ''


@pytest.mark.parametrize(
    ('mbids', 'expected'),
    [
        ({'recording_mbid': 'x'}, 'MusicBrainz IDs: found'),
        ({}, 'MusicBrainz IDs: missing'),
    ],
)
def test_local_file_reports_musicbrainz_ids(mbids, expected):
    sample = {'state': 'playing', 'title': 'S', 'artist': 'A', 'path': '/a.m4a'}
    summary = menubar.summarize(status(sample={**sample, 'mbids': mbids}), True, NOW)

    assert summary.mbids == expected


def test_streamed_track_has_no_musicbrainz_line():
    assert menubar.summarize(status(), True, NOW).mbids == ''


@pytest.mark.parametrize(
    ('data', 'loaded', 'text'),
    [
        (status(), False, 'Service not running'),
        (None, True, 'Waiting for first observation'),
        (status(updated_at=NOW - 120), True, 'No recent observations'),
        (
            status(error='Music Automation access denied (-1743)'),
            True,
            'Error: Music Automation access denied (-1743)',
        ),
        (status(sample={'state': 'paused'}), True, 'Paused'),
        (status(sample={'state': 'stopped'}), True, 'Idle'),
        (status(dry_run=True), True, 'Dry run · Playing: Band – Song'),
    ],
)
def test_service_states(data, loaded, text):
    assert menubar.summarize(data, loaded, NOW).playback == text


@pytest.mark.parametrize('loaded', [False, True])
def test_problems_flag_the_icon(loaded):
    broken = status(error='boom') if loaded else status()
    assert menubar.summarize(broken, loaded, NOW).icon == menubar.ICON_ALERT


def test_blocked_submissions_flag_the_icon_and_queue():
    summary = menubar.summarize(status(pending=3, blocked=2), True, NOW)

    assert summary.icon == menubar.ICON_ALERT
    assert summary.queue == 'Queue: 3 pending, 2 blocked'


@pytest.mark.parametrize(
    'garbage', [{'sample': 'x', 'pending': 'many'}, {'updated_at': 'x'}]
)
def test_malformed_status_never_raises(garbage):
    assert menubar.summarize(garbage, True, NOW).queue == 'Queue: 0 pending'


def test_read_status(monkeypatch, tmp_path):
    monkeypatch.setattr('lb_scrobbler.menubar.service.STATE', tmp_path)
    assert menubar.read_status() is None

    (tmp_path / 'status.json').write_text('[1]')
    assert menubar.read_status() is None

    (tmp_path / 'status.json').write_text('{')
    assert menubar.read_status() is None

    (tmp_path / 'status.json').write_text(json.dumps({'pending': 1}))
    assert menubar.read_status() == {'pending': 1}


def test_token_is_validated_before_saving(monkeypatch):
    save = Mock()
    monkeypatch.setattr('lb_scrobbler.menubar.validate_token', Mock(return_value='me'))
    monkeypatch.setattr('lb_scrobbler.menubar.save_token', save)

    assert menubar.save_validated_token('  tok\n') == 'me'
    save.assert_called_once_with('tok')


def test_invalid_token_is_not_saved(monkeypatch):
    save = Mock()
    monkeypatch.setattr(
        'lb_scrobbler.menubar.validate_token', Mock(side_effect=RuntimeError('bad'))
    )
    monkeypatch.setattr('lb_scrobbler.menubar.save_token', save)

    with pytest.raises(RuntimeError, match='bad'):
        menubar.save_validated_token('tok')
    with pytest.raises(RuntimeError, match='No ListenBrainz token'):
        menubar.save_validated_token('   ')
    save.assert_not_called()


def test_failure_text_hides_unexpected_exception_detail():
    assert menubar.failure_text(RuntimeError('known')) == 'known'
    assert menubar.failure_text(ValueError('token abc')) == 'ValueError'


def test_bundle_is_a_hidden_agent_app_that_execs_the_tool_python(tmp_path):
    app = tmp_path / 'App.app'
    executable = menubar.write_bundle(app, '/opt/my python/bin/python')

    info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
    assert info['LSUIElement'] is True
    assert info['CFBundleExecutable'] == executable.name
    assert executable.stat().st_mode & stat.S_IXUSR
    assert "exec '/opt/my python/bin/python' -m lb_scrobbler.cli menubar" in (
        executable.read_text()
    )


@pytest.fixture
def installed(monkeypatch, tmp_path):
    run = Mock()
    monkeypatch.setattr('lb_scrobbler.menubar.subprocess.run', run)
    monkeypatch.setattr('lb_scrobbler.menubar.APP_PATH', tmp_path / 'App.app')
    monkeypatch.setattr('lb_scrobbler.menubar.MENUBAR_PLIST', tmp_path / 'm.plist')
    monkeypatch.setattr('lb_scrobbler.menubar.service.STATE', tmp_path / 'state')
    monkeypatch.setattr('lb_scrobbler.menubar.service.from_nix_store', lambda: False)
    monkeypatch.setitem(__import__('sys').modules, 'rumps', Mock())
    return run


def test_install_writes_login_agent_and_bootstraps(installed, tmp_path):
    menubar.install()

    config = plistlib.loads((tmp_path / 'm.plist').read_bytes())
    assert config['Label'] == menubar.MENUBAR_LABEL
    assert config['RunAtLoad'] is True
    assert config['KeepAlive'] == {'SuccessfulExit': False}
    assert config['ProgramArguments'] == [
        str(tmp_path / 'App.app/Contents/MacOS/launch')
    ]
    assert installed.call_args.args[0][:2] == ['launchctl', 'bootstrap']


def test_install_refuses_the_nix_package(installed, monkeypatch):
    monkeypatch.setattr('lb_scrobbler.menubar.service.from_nix_store', lambda: True)

    with pytest.raises(RuntimeError, match='Nix'):
        menubar.install()
    installed.assert_not_called()


def test_uninstall_removes_app_and_agent(installed, tmp_path):
    menubar.install()
    menubar.uninstall()

    assert not (tmp_path / 'App.app').exists()
    assert not (tmp_path / 'm.plist').exists()


def test_cli_routes_menubar_actions(monkeypatch):
    install = Mock()
    monkeypatch.setattr('lb_scrobbler.menubar.install', install)

    cli.dispatch(cli.build_parser().parse_args(['menubar', 'install']))

    install.assert_called_once_with()
