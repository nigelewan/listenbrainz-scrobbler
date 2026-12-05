import XCTest

@testable import ScrobblerCore

func sample(
    _ position: Double, state: String = "playing", title: String = "Track", duration: Double = 100
) -> Sample {
    Sample(state: state, title: title, artist: "Artist", album: "Album", duration: duration, position: position)
}

@discardableResult
func play(
    _ tracker: Tracker, start: Int = 0, end: Int = 50, offset: Double = 1000,
    state: String = "playing", title: String = "Track", duration: Double = 100
) -> [Listen] {
    var results: [Listen] = []
    for position in stride(from: start, through: end, by: 2) {
        let current = sample(Double(position), state: state, title: title, duration: duration)
        if let result = tracker.observe(current, now: offset + Double(position)) {
            results.append(result)
        }
    }
    return results
}

final class TrackingTests: XCTestCase {
    func testQualifiesAtHalfDurationCappedAtFourMinutes() {
        for (duration, threshold) in [(100.0, 50), (1000.0, 240)] {
            let tracker = Tracker()
            XCTAssertTrue(play(tracker, end: threshold - 2, duration: duration).isEmpty)

            let payload = tracker.observe(
                sample(Double(threshold), duration: duration), now: 1000 + Double(threshold))

            XCTAssertNotNil(payload, "duration \(duration)")
        }
    }

    func testZeroDurationTrackNeverQualifies() {
        let tracker = Tracker()

        XCTAssertTrue(play(tracker, duration: 0).isEmpty)
        XCTAssertNil(tracker.session)
    }

    func testPayloadMetadataAndSingleListen() {
        let tracker = Tracker()
        XCTAssertTrue(play(tracker, end: 48).isEmpty)

        let payload = tracker.observe(sample(50), now: 1050)

        XCTAssertEqual(payload?.listenedAt, 1000)
        XCTAssertEqual(payload?.trackMetadata.trackName, "Track")
        XCTAssertEqual(payload?.trackMetadata.additionalInfo.durationMs, 100_000)
        XCTAssertTrue(play(tracker, start: 52, end: 98).isEmpty)
    }

    func testMidtrackAttachDoesNotCreditUnobservedPlayback() {
        let tracker = Tracker()
        XCTAssertTrue(play(tracker, start: 60, end: 98).isEmpty)

        XCTAssertEqual(tracker.session?.seconds, 38)
    }

    func testAttachWhilePausedAnchorsTimestampOnResume() {
        let tracker = Tracker()
        _ = tracker.observe(sample(10, state: "paused"), now: 1000)
        XCTAssertNil(tracker.session)

        let payload = play(tracker, start: 10, end: 60, offset: 2000).first

        XCTAssertEqual(payload?.listenedAt, 2000)
    }

    func testPauseSeekAndSleepDoNotCount() {
        let tracker = Tracker()
        play(tracker, end: 10)
        _ = tracker.observe(sample(10, state: "paused"), now: 1012)
        _ = tracker.observe(sample(10, state: "paused"), now: 1112)
        _ = tracker.observe(sample(10), now: 1114)
        _ = tracker.observe(sample(80), now: 1116)
        _ = tracker.observe(sample(82), now: 1118)
        _ = tracker.observe(sample(90), now: 2000)
        XCTAssertEqual(tracker.session?.seconds, 12)

        _ = tracker.observe(sample(30), now: 2002)

        XCTAssertEqual(tracker.session?.seconds, 12)
    }

    func testAdvanceCreditsOnlyElapsedTime() {
        let tracker = Tracker()
        _ = tracker.observe(sample(0), now: 1000)

        _ = tracker.observe(sample(3), now: 1002)

        XCTAssertEqual(tracker.session?.seconds, 2)
    }

    func testTransientReadFailureDoesNotCreditTheGap() {
        let tracker = Tracker()
        play(tracker, end: 10)
        _ = tracker.observe(Sample(state: "unavailable"), now: 1012)
        _ = tracker.observe(sample(18), now: 1018)

        XCTAssertEqual(tracker.session?.seconds, 10)
    }

    func testRepeatCreatesANewListen() {
        let tracker = Tracker()
        let first = play(tracker, end: 98).first
        let second = play(tracker, offset: 1100).first

        XCTAssertEqual(first?.listenedAt, 1000)
        XCTAssertEqual(second?.listenedAt, 1100)
    }

    func testBackwardSeekDoesNotDuplicateQualifiedTrack() {
        for (end, seek) in [(60, 0), (96, 4)] {
            let tracker = Tracker()
            play(tracker, end: end)

            let again = play(
                tracker, start: seek, end: end, offset: Double(1000 + end + 2 - seek))

            XCTAssertTrue(again.isEmpty, "end \(end)")
        }
    }

    func testTrackChangeAndStopResetProgress() {
        let tracker = Tracker()
        play(tracker, end: 30)
        _ = tracker.observe(sample(0, title: "Other"), now: 1032)
        XCTAssertEqual(tracker.session?.seconds, 0)

        _ = tracker.observe(Sample(state: "stopped"), now: 1034)

        XCTAssertNil(tracker.session)
    }

    func testTransientReadFailurePreservesQualifiedSession() {
        let tracker = Tracker()
        play(tracker)
        _ = tracker.observe(Sample(state: "unavailable"), now: 1052)

        XCTAssertTrue(play(tracker, start: 54, end: 98).isEmpty)
        XCTAssertEqual(tracker.session?.queued, true)
    }

    func testEarlierCheckpointStillDecodes() throws {
        let json = """
            {"id":"abc","sample":{"state":"playing","title":"T","artist":"A","album":"B",\
            "duration":100,"position":4},"observed_at":1000.5,"started_at":996,\
            "seconds":4.0,"queued":false}
            """
        let session = try JSONDecoder().decode(Session.self, from: Data(json.utf8))

        XCTAssertEqual(session.sample.path, "")
        XCTAssertEqual(session.startedAt, 996)
    }

    func testMBIDsAreAddedToPayloadOnlyWhenPresent() throws {
        var tagged = sample(0)
        tagged.mbids = MBIDs(recordingMbid: "rec", artistMbids: ["a", "b"])

        let withIDs = try JSONEncoder().encode(tagged.metadata())
        let without = try JSONEncoder().encode(sample(0).metadata())

        XCTAssertTrue(String(decoding: withIDs, as: UTF8.self).contains("\"recording_mbid\":\"rec\""))
        XCTAssertFalse(String(decoding: without, as: UTF8.self).contains("mbid"))
    }
}
