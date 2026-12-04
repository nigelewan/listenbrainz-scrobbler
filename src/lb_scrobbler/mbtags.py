"""Read MusicBrainz identifiers that Picard wrote into MP4/ALAC tags."""

import logging
import re
from pathlib import Path
from typing import Any

from mutagen import MutagenError
from mutagen.mp4 import MP4


logger = logging.getLogger(__name__)

NAMESPACE = '----:com.apple.iTunes:'
MBID = re.compile(
    r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}', re.IGNORECASE
)

# Picard stores the recording MBID under "MusicBrainz Track Id" in MP4 files.
SINGLE = {
    'recording_mbid': 'MusicBrainz Track Id',
    'track_mbid': 'MusicBrainz Release Track Id',
    'release_mbid': 'MusicBrainz Album Id',
    'release_group_mbid': 'MusicBrainz Release Group Id',
}
MULTIPLE = {'artist_mbids': 'MusicBrainz Artist Id'}


def ids(tags: Any, name: str) -> list[str]:
    found: list[str] = []
    for raw in tags.get(NAMESPACE + name, []):
        text = bytes(raw).decode('utf-8', 'ignore')
        for match in MBID.findall(text):
            mbid = match.lower()
            if mbid not in found:
                found.append(mbid)
    return found


def read_mbids(path: str) -> dict[str, Any]:
    """Return ListenBrainz additional_info keys, or nothing if unreadable."""
    if not path:
        return {}

    try:
        tags = MP4(Path(path)).tags
    except (MutagenError, OSError) as error:
        logger.warning('Cannot read MusicBrainz tags: %s', type(error).__name__)
        return {}
    if not tags:
        return {}

    info: dict[str, Any] = {}
    for key, name in SINGLE.items():
        if found := ids(tags, name):
            info[key] = found[0]
    for key, name in MULTIPLE.items():
        if found := ids(tags, name):
            info[key] = found
    return info
