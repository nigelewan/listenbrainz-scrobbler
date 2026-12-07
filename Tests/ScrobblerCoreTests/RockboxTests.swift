import XCTest

@testable import ScrobblerCore

final class RockboxTests: XCTestCase {
    let mbid = "11111111-1111-4111-8111-111111111111"

    var log: String {
        """
        #AUDIOSCROBBLER/1.1
        #TZ/UNKNOWN
        #CLIENT/Rockbox fiiom3k $Revision$
        50 Cent\tGet Rich Or Die Tryin'\tIntro\t1\t6\tL\t1579643454
        Some Band\t\tNo Album Song\t\t200\tS\t1579643462\t\(mbid)
        Bad Line Without Enough Fields
        Other\tAlbum\tUnknown Rating\t1\t100\tX\t1579643470

        """
    }

    func zone(_ id: String) -> TimeZone { TimeZone(identifier: id)! }

    // MARK: - Parsing

    func testParsesEntriesHeaderAndIgnoredLines() {
        let parsed = RockboxLog.parse(log)

        XCTAssertEqual(parsed.client, "Rockbox fiiom3k $Revision$")
        XCTAssertEqual(parsed.entries.count, 2)
        XCTAssertEqual(parsed.ignoredLines, 2)
        XCTAssertFalse(parsed.declaresUTC)

        let first = parsed.entries[0]
        XCTAssertEqual(first.artist, "50 Cent")
        XCTAssertEqual(first.album, "Get Rich Or Die Tryin'")
        XCTAssertEqual(first.title, "Intro")
        XCTAssertEqual(first.trackNumber, 1)
        XCTAssertEqual(first.duration, 6)
        XCTAssertTrue(first.listened)
        XCTAssertEqual(first.timestamp, 1_579_643_454)
        XCTAssertNil(first.mbid)
    }

    func testSkippedEntryWithEmptyAlbumAndMusicBrainzId() {
        let second = RockboxLog.parse(log).entries[1]

        XCTAssertFalse(second.listened)
        XCTAssertEqual(second.album, "")
        XCTAssertNil(second.trackNumber)
        XCTAssertEqual(second.mbid, mbid)
    }

    func testUntaggedFileIsFlaggedAndNegativeTrackNumberDropped() {
        let entry = RockboxLog.parse("<UNTAGGED>\t\t/Music/x.mp3\t-1\t200\tL\t1579643454").entries[0]

        XCTAssertFalse(entry.hasTags)
        XCTAssertNil(entry.trackNumber)
        XCTAssertTrue(RockboxLog.parse(log).entries[0].hasTags)
    }

    func testHeaderCanDeclareUTC() {
        XCTAssertTrue(RockboxLog.parse("#AUDIOSCROBBLER/1.1\n#TZ/UTC\n").declaresUTC)
    }

    func testWindowsLineEndingsAreHandled() {
        let text = "A\tB\tC\t1\t100\tL\t1579643454\r\nD\tE\tF\t2\t100\tL\t1579643460\r\n"

        XCTAssertEqual(RockboxLog.parse(text).entries.count, 2)
    }

    func testEntryKeyIgnoresTimeZone() {
        let entry = RockboxLog.parse(log).entries[0]

        XCTAssertEqual(entry.key, "1579643454\t50 Cent\tGet Rich Or Die Tryin'\tIntro")
    }

    // MARK: - Time zones

    func testPlayerClockIsConvertedFromLocalTime() {
        let cases: [(String, Int, Int)] = [
            ("UTC", 1_579_643_454, 1_579_643_454),
            ("America/New_York", 1_579_643_454, 1_579_661_454),
            ("America/New_York", 1_593_561_600, 1_593_576_000),
            ("Asia/Tokyo", 1_579_643_454, 1_579_611_054),
        ]
        for (id, logged, expected) in cases {
            XCTAssertEqual(
                RockboxLog.utcTimestamp(deviceTimestamp: logged, in: zone(id)), expected, id)
        }
    }

    // MARK: - Listens

    func testListenMapsFieldsAndMarksTheClient() throws {
        let entry = RockboxLog.parse(log).entries[0]

        let listen = try XCTUnwrap(
            entry.listen(in: zone("UTC"), now: 1_700_000_000))

        XCTAssertEqual(listen.listenedAt, 1_579_643_454)
        XCTAssertEqual(listen.trackMetadata.artistName, "50 Cent")
        XCTAssertEqual(listen.trackMetadata.releaseName, "Get Rich Or Die Tryin'")
        let info = listen.trackMetadata.additionalInfo
        XCTAssertEqual(info.mediaPlayer, "Rockbox")
        XCTAssertEqual(info.durationMs, 6000)
        XCTAssertEqual(info.tracknumber, 1)
        XCTAssertNil(info.recordingMbid)
        XCTAssertNil(info.skipped)
    }

    func testSkippedEntryCarriesTheMarkerAndRecordingId() throws {
        let entry = RockboxLog.parse(log).entries[1]

        let info = try XCTUnwrap(entry.listen(in: zone("UTC"), now: 1_700_000_000)).trackMetadata
            .additionalInfo

        XCTAssertEqual(info.skipped, true)
        XCTAssertEqual(info.recordingMbid, mbid)
    }

    func testInvalidTimesAreRejected() {
        let noClock = RockboxLog.parse("A\tB\tC\t1\t100\tL\t0").entries[0]
        let future = RockboxLog.parse("A\tB\tC\t1\t100\tL\t1579643454").entries[0]

        XCTAssertNil(noClock.listen(in: zone("UTC"), now: 1_700_000_000))
        XCTAssertNil(future.listen(in: zone("UTC"), now: 1_579_643_000))
    }

    func testUnknownDurationIsOmittedFromTheListen() throws {
        let entry = RockboxLog.parse("A\tB\tC\t1\t0\tL\t1579643454").entries[0]

        let info = try XCTUnwrap(entry.listen(in: zone("UTC"), now: 1_700_000_000)).trackMetadata
            .additionalInfo

        XCTAssertNil(info.durationMs)
    }

    // MARK: - Submission

    func items(_ count: Int) -> [ImportItem] {
        let base = RockboxLog.parse("A\tB\tC\t1\t100\tL\t1579643454").entries[0]
        let listen = base.listen(in: zone("UTC"), now: 1_700_000_000)!
        return (0..<count).map { ImportItem(key: "k\($0)", listen: listen) }
    }

    func testSubmitsInBatchesAsImportType() throws {
        var bodies: [Data] = []
        let transport = MockTransport { _, path, body in
            XCTAssertEqual(path, "submit-listens")
            bodies.append(body ?? Data())
            return HTTPResult(status: 200)
        }
        var reported: [String] = []

        let outcome = submitImport(items(250), transport: transport) { reported += $0 }

        XCTAssertNil(outcome.error)
        XCTAssertEqual(outcome.submittedKeys.count, 250)
        XCTAssertEqual(reported.count, 250)
        XCTAssertEqual(bodies.count, 3)
        let object = try JSONSerialization.jsonObject(with: bodies[0]) as? [String: Any]
        XCTAssertEqual(object?["listen_type"] as? String, "import")
        XCTAssertEqual((object?["payload"] as? [Any])?.count, 100)
    }

    func testStopsAtTheFirstFailureAndKeepsAcceptedBatches() {
        var calls = 0
        let transport = MockTransport { _, _, _ in
            calls += 1
            return calls == 1 ? HTTPResult(status: 200) : HTTPResult(status: 503)
        }

        let outcome = submitImport(items(250), transport: transport)

        XCTAssertEqual(calls, 2)
        XCTAssertEqual(outcome.submittedKeys.count, 100)
        XCTAssertEqual(outcome.error, "ListenBrainz rejected the request (HTTP 503).")
    }

    func testFailureMessagesAreActionable() {
        XCTAssertEqual(importError(nil), "Could not reach ListenBrainz.")
        XCTAssertTrue(importError(HTTPResult(status: 401)).contains("Settings"))
        XCTAssertTrue(
            importError(HTTPResult(status: 429, headers: ["retry-after": "42"])).contains("42 seconds"))
        XCTAssertTrue(
            importError(HTTPResult(status: 400, body: Data(#"{"error":"bad listen"}"#.utf8)))
                .hasSuffix("bad listen"))
    }

    // MARK: - Imported keys

    func testImportedKeysPersist() throws {
        let path = NSTemporaryDirectory() + UUID().uuidString + ".sqlite3"
        defer {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
        }

        try Store(path: path).markImported(["a", "b"])
        try Store(path: path).markImported(["b", "c"])

        XCTAssertEqual(try Store(path: path).importedKeys(), ["a", "b", "c"])
    }
}
