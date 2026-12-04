from pathlib import Path
from unittest.mock import Mock

import pytest
from mutagen.mp4 import MP4, MP4FreeForm

from lb_scrobbler.mbtags import NAMESPACE, read_mbids
from lb_scrobbler.music import MusicReader
from lb_scrobbler.tracking import Sample


# A 0.1 s ALAC clip with no tags, so tests exercise a real MP4 container.
SILENCE = Path(__file__).with_name('data') / 'silence.m4a'

RECORDING = '11111111-1111-4111-8111-111111111111'
TRACK = '22222222-2222-4222-8222-222222222222'
RELEASE = '33333333-3333-4333-8333-333333333333'
GROUP = '44444444-4444-4444-8444-444444444444'
ARTIST_A = '55555555-5555-4555-8555-555555555555'
ARTIST_B = '66666666-6666-4666-8666-666666666666'


def write_tags(path, **tags):
    path.write_bytes(SILENCE.read_bytes())
    audio = MP4(path)
    if audio.tags is None:
        audio.add_tags()
    for name, values in tags.items():
        audio.tags[NAMESPACE + name] = [MP4FreeForm(value.encode()) for value in values]
    audio.save()


def test_reads_picard_mp4_identifiers(tmp_path):
    path = tmp_path / 'track.m4a'
    write_tags(
        path,
        **{
            'MusicBrainz Track Id': [RECORDING],
            'MusicBrainz Release Track Id': [TRACK],
            'MusicBrainz Album Id': [RELEASE],
            'MusicBrainz Release Group Id': [GROUP],
            'MusicBrainz Artist Id': [ARTIST_A, ARTIST_B.upper()],
        },
    )

    assert read_mbids(str(path)) == {
        'recording_mbid': RECORDING,
        'track_mbid': TRACK,
        'release_mbid': RELEASE,
        'release_group_mbid': GROUP,
        'artist_mbids': [ARTIST_A, ARTIST_B],
    }


def test_splits_artist_ids_stored_in_one_value(tmp_path):
    path = tmp_path / 'track.m4a'
    write_tags(path, **{'MusicBrainz Artist Id': [f'{ARTIST_A}; {ARTIST_B}']})

    assert read_mbids(str(path))['artist_mbids'] == [ARTIST_A, ARTIST_B]


def test_ignores_malformed_identifiers(tmp_path):
    path = tmp_path / 'track.m4a'
    write_tags(path, **{'MusicBrainz Track Id': ['not-a-uuid']})

    assert read_mbids(str(path)) == {}


@pytest.mark.parametrize('name', ['', 'missing.m4a', 'plain.m4a'])
def test_unreadable_or_untagged_files_yield_nothing(tmp_path, name):
    (tmp_path / 'plain.m4a').write_bytes(b'not audio')

    assert read_mbids(str(tmp_path / name) if name else '') == {}


def test_metadata_carries_identifiers_into_both_payloads():
    sample = Sample(
        'playing', 'T', 'A', 'B', 120, 0, '/x.m4a', {'recording_mbid': RECORDING}
    )

    info = sample.metadata()['additional_info']
    assert info['recording_mbid'] == RECORDING
    assert info['media_player'] == 'Apple Music'


def test_identifiers_do_not_change_track_identity():
    plain = Sample('playing', 'T', 'A', 'B')
    tagged = Sample('playing', 'T', 'A', 'B', 0, 0, '/x.m4a', {'recording_mbid': 'x'})

    assert plain.identity == tagged.identity


def test_reader_reads_tags_once_per_file(monkeypatch):
    read = Mock(return_value={'recording_mbid': RECORDING})
    monkeypatch.setattr('lb_scrobbler.music.read_mbids', read)
    reader = MusicReader()

    first = reader.with_mbids(Sample('playing', 'T', 'A', path='/a.m4a'))
    reader.with_mbids(Sample('playing', 'T', 'A', path='/a.m4a', position=4))
    assert first.mbids == {'recording_mbid': RECORDING}
    assert read.call_count == 1

    reader.with_mbids(Sample('playing', 'U', 'A', path='/b.m4a'))
    assert read.call_count == 2


def test_streamed_track_is_submitted_without_identifiers(monkeypatch):
    read = Mock()
    monkeypatch.setattr('lb_scrobbler.music.read_mbids', read)

    sample = MusicReader().with_mbids(Sample('playing', 'T', 'A'))

    read.assert_not_called()
    assert sample.mbids == {}
    assert 'recording_mbid' not in sample.metadata()['additional_info']
