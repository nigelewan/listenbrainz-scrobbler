// Written to disk and run by one persistent osascript process. JXA has no Node.js APIs.
let musicScript = #"""
ObjC.import('Foundation');

function filePath(track) {
  // Streamed and cloud-only tracks have no location property.
  try {
    const location = track.location();
    return location ? String(location) : '';
  } catch (error) {
    return '';
  }
}

function airplayDevices(music) {
  // Names of the speakers Music is currently routed to, including this Mac.
  try {
    return music.currentAirPlayDevices().map((device) => device.name());
  } catch (error) {
    return [];
  }
}

function snapshot(music) {
  if (!music.running()) {
    return { state: 'stopped' };
  }

  const state = music.playerState();
  if (state !== 'playing' && state !== 'paused') {
    return { state };
  }

  const track = music.currentTrack;
  const sample = {
    state,
    title: track.name() || '',
    artist: track.artist() || '',
    album: track.album() || '',
    genre: track.genre() || '',
    duration: Math.max(0, track.duration() || 0),
    position: Math.max(0, music.playerPosition() || 0),
    path: filePath(track),
    airplay: airplayDevices(music),
  };

  // The track can change between reads, which would mix two tracks' metadata.
  if ((track.name() || '') !== sample.title) {
    return { state: 'unavailable' };
  }

  return sample;
}

function run() {
  const music = Application('com.apple.Music');
  const output = $.NSFileHandle.fileHandleWithStandardOutput;
  while (true) {
    let result;
    try {
      result = snapshot(music);
    } catch (error) {
      result = {
        error:
          error.errorNumber === -1743
            ? 'Music Automation access denied (-1743)'
            : 'Music scripting query failed',
      };
    }

    const line = $(JSON.stringify(result) + '\n');
    output.writeData(line.dataUsingEncoding($.NSUTF8StringEncoding));
    // Matches sampleInterval in Tracking.swift, which JXA cannot import.
    delay(2);
  }
}
"""#
