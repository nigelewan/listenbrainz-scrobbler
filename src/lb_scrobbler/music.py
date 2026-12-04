"""Read Music.app through a persistent scripting process."""

import json
import os
import select
import subprocess
import time
from contextlib import closing
from dataclasses import replace
from pathlib import Path
from typing import Any

from .mbtags import read_mbids
from .tracking import Sample


class MusicReader:
    def __init__(self) -> None:
        self.process: subprocess.Popen[bytes] | None = None
        self.buffer = bytearray()
        self.tags: tuple[str, dict[str, Any]] | None = None

    def close(self) -> None:
        self.buffer.clear()
        if self.process:
            self.process.terminate()
            try:
                self.process.wait(timeout=2)
            except subprocess.TimeoutExpired:
                self.process.kill()
                self.process.wait()
            assert self.process.stdout is not None
            self.process.stdout.close()
            self.process = None

    def read(self) -> Sample:
        timeout = 10
        if self.process is None:
            self.process = subprocess.Popen(
                [
                    '/usr/bin/osascript',
                    '-l',
                    'JavaScript',
                    str(Path(__file__).with_name('music.js')),
                ],
                stdout=subprocess.PIPE,
                bufsize=0,
                stderr=subprocess.DEVNULL,
            )
            timeout = 60
        return self.with_mbids(parse_sample(self._read_line(timeout)))

    def with_mbids(self, sample: Sample) -> Sample:
        """Attach tag identifiers, reading each file once while it keeps playing."""
        if not sample.path:
            return sample

        if self.tags is None or self.tags[0] != sample.path:
            self.tags = (sample.path, read_mbids(sample.path))
        return replace(sample, mbids=self.tags[1])

    def _read_line(self, timeout: float) -> bytes:
        assert self.process is not None and self.process.stdout is not None
        deadline = time.monotonic() + timeout
        while b'\n' not in self.buffer:
            remaining = deadline - time.monotonic()
            ready, _, _ = select.select(
                [self.process.stdout], [], [], max(0, remaining)
            )
            if remaining <= 0 or not ready:
                self.close()
                raise RuntimeError(
                    'Music query timed out. Check Automation access and Music.'
                )

            chunk = os.read(self.process.stdout.fileno(), 65536)
            if not chunk:
                self.close()
                raise RuntimeError('Music observer exited')

            self.buffer.extend(chunk)

        end = self.buffer.index(b'\n') + 1
        line = bytes(self.buffer[:end])
        del self.buffer[:end]
        return line


def parse_sample(line: bytes) -> Sample:
    try:
        data = json.loads(line)
        if not isinstance(data, dict):
            raise ValueError('Expected a playback object')
        if 'error' in data:
            if not isinstance(data['error'], str):
                raise ValueError('Expected an error message')
            raise RuntimeError(data['error'])

        sample = Sample(**data)
        if not isinstance(sample.state, str):
            raise ValueError('Expected a playback state')

        return sample
    except (ValueError, TypeError) as error:
        raise RuntimeError(
            f'Music returned invalid playback metadata: {error}'
        ) from error


def read_sample() -> Sample:
    with closing(MusicReader()) as reader:
        return reader.read()
