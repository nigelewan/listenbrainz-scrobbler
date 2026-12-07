import XCTest

@testable import ScrobblerCore

final class LibraryIndexTests: XCTestCase {
    let recording = "11111111-1111-4111-8111-111111111111"
    var root: URL!
    var databasePath = ""

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Artist/Album"), withIntermediateDirectories: true)
        databasePath = NSTemporaryDirectory() + UUID().uuidString + ".sqlite3"
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: databasePath + suffix)
        }
    }

    @discardableResult
    func add(_ resource: String, ext: String = "m4a", as name: String) throws -> URL {
        let source = try XCTUnwrap(
            Bundle.module.url(forResource: resource, withExtension: ext, subdirectory: "Resources"))
        let destination = root.appendingPathComponent("Artist/Album/\(name)")
        try FileManager.default.copyItem(at: source, to: destination)
        return destination
    }

    func refresh(_ store: Store, cancel: StopSignal = StopSignal()) -> LibraryIndex.Result {
        LibraryIndex.refresh(root: root, store: store, cancel: cancel) { _ in }
    }

    func testIndexesTaggedFilesByRecordingId() throws {
        try add("tagged", as: "one.m4a")
        try add("untagged", as: "two.m4a")
        let store = try Store(path: databasePath)

        let result = refresh(store)

        XCTAssertEqual(result.files, 2)
        let match = try XCTUnwrap(store.libraryMatches()[recording])
        XCTAssertEqual(match.ids.releaseMbid, "33333333-3333-4333-8333-333333333333")
        XCTAssertEqual(match.ids.releaseGroupMbid, "44444444-4444-4444-8444-444444444444")
        XCTAssertEqual(match.ids.trackMbid, "22222222-2222-4222-8222-222222222222")
        XCTAssertEqual(match.ids.artistMbids?.count, 2)
        XCTAssertFalse(match.releaseAmbiguous)
        XCTAssertEqual(store.libraryMatches().count, 1)
    }

    func testIndexesMP3FilesAlongsideALAC() throws {
        try add("tagged", as: "one.m4a")
        try add("tagged-v24", ext: "mp3", as: "two.mp3")
        try add("tagged-v23", ext: "mp3", as: "three.mp3")
        try add("untagged", ext: "mp3", as: "four.mp3")
        let store = try Store(path: databasePath)

        let result = refresh(store)

        XCTAssertEqual(result.files, 4)
        let matches = store.libraryMatches()
        XCTAssertEqual(matches.count, 3)
        XCTAssertEqual(
            matches["aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"]?.ids.releaseMbid,
            "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")
        XCTAssertEqual(
            matches["12121212-1212-4212-8212-121212121212"]?.ids.artistMbids?.count, 2)
    }

    func testRescanOnlyReadsChangedFiles() throws {
        let file = try add("tagged", as: "one.m4a")
        let store = try Store(path: databasePath)
        XCTAssertEqual(refresh(store).read, 1)

        XCTAssertEqual(refresh(store).read, 0)

        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -5000)], ofItemAtPath: file.path)
        XCTAssertEqual(refresh(store).read, 1)
    }

    func testDeletedFilesLeaveTheIndex() throws {
        let file = try add("tagged", as: "one.m4a")
        let store = try Store(path: databasePath)
        _ = refresh(store)
        XCTAssertNotNil(store.libraryMatches()[recording])

        try FileManager.default.removeItem(at: file)
        _ = refresh(store)

        XCTAssertNil(store.libraryMatches()[recording])
    }

    func testSameRecordingOnTwoReleasesDoesNotGuessTheRelease() throws {
        try add("tagged", as: "album.m4a")
        try add("tagged-other-release", as: "single.m4a")
        let store = try Store(path: databasePath)

        _ = refresh(store)

        let match = try XCTUnwrap(store.libraryMatches()[recording])
        XCTAssertNil(match.ids.releaseMbid)
        XCTAssertNil(match.ids.releaseGroupMbid)
        XCTAssertNil(match.ids.trackMbid)
        XCTAssertTrue(match.releaseAmbiguous)
        XCTAssertEqual(match.ids.recordingMbid, recording)
        XCTAssertEqual(match.ids.artistMbids?.count, 2)
    }

    func testCancelledScanStopsAndKeepsTheCache() throws {
        try add("tagged", as: "one.m4a")
        let store = try Store(path: databasePath)
        _ = refresh(store)
        let stop = StopSignal()
        stop.set()

        let result = refresh(store, cancel: stop)

        XCTAssertTrue(result.cancelled)
        XCTAssertEqual(result.files, 0)
        XCTAssertNotNil(store.libraryMatches()[recording])
    }

    func testNonAudioAndHiddenFilesAreIgnored() throws {
        try Data("x".utf8).write(to: root.appendingPathComponent("notes.txt"))
        try add("tagged", as: ".hidden.m4a")
        let store = try Store(path: databasePath)

        XCTAssertEqual(refresh(store).files, 0)
    }

    // MARK: - Merging into a Rockbox listen

    func testLibraryIdsFillTheListen() throws {
        try add("tagged", as: "one.m4a")
        let store = try Store(path: databasePath)
        _ = refresh(store)
        let log = "Band\tAlbum\tSong\t1\t100\tL\t1579643454\t\(recording)"
        let entry = RockboxLog.parse(log).entries[0]
        let match = try XCTUnwrap(store.libraryMatches()[try XCTUnwrap(entry.mbid)])

        let info = try XCTUnwrap(
            entry.listen(in: TimeZone(identifier: "UTC")!, now: 1_700_000_000, ids: match.ids)
        ).trackMetadata.additionalInfo

        XCTAssertEqual(info.recordingMbid, recording)
        XCTAssertEqual(info.releaseMbid, "33333333-3333-4333-8333-333333333333")
        XCTAssertEqual(info.artistMbids?.count, 2)
    }

    func testListenWithoutLibraryMatchKeepsTheLogId() throws {
        let entry = RockboxLog.parse("Band\tAlbum\tSong\t1\t100\tL\t1579643454\t\(recording)").entries[0]

        let info = try XCTUnwrap(entry.listen(in: TimeZone(identifier: "UTC")!, now: 1_700_000_000))
            .trackMetadata.additionalInfo

        XCTAssertEqual(info.recordingMbid, recording)
        XCTAssertNil(info.releaseMbid)
        XCTAssertNil(info.artistMbids)
    }
}
