import XCTest

@testable import ScrobblerCore

final class ID3TagsTests: XCTestCase {
    func resource(_ name: String, _ ext: String = "mp3") throws -> String {
        try XCTUnwrap(
            Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Resources")
        ).path
    }

    func testReadsPicardIdentifiersFromID3v24WithUTF8() throws {
        let ids = ID3Tags.read(path: try resource("tagged-v24"))

        XCTAssertEqual(ids.recordingMbid, "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")
        XCTAssertEqual(ids.trackMbid, "dddddddd-dddd-4ddd-8ddd-dddddddddddd")
        XCTAssertEqual(ids.releaseMbid, "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")
        XCTAssertEqual(ids.releaseGroupMbid, "cccccccc-cccc-4ccc-8ccc-cccccccccccc")
        XCTAssertEqual(
            ids.artistMbids,
            ["eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee", "ffffffff-ffff-4fff-8fff-ffffffffffff"])
    }

    func testReadsID3v23WithUTF16AndSlashJoinedArtists() throws {
        let ids = ID3Tags.read(path: try resource("tagged-v23"))

        XCTAssertEqual(ids.recordingMbid, "12121212-1212-4212-8212-121212121212")
        XCTAssertEqual(ids.trackMbid, "34343434-3434-4434-8434-343434343434")
        XCTAssertEqual(ids.releaseMbid, "56565656-5656-4656-8656-565656565656")
        XCTAssertEqual(ids.releaseGroupMbid, "78787878-7878-4878-8878-787878787878")
        XCTAssertEqual(
            ids.artistMbids,
            ["9a9a9a9a-9a9a-49a9-89a9-9a9a9a9a9a9a", "bcbcbcbc-bcbc-4cbc-8cbc-bcbcbcbcbcbc"])
    }

    func testFileWithoutATagYieldsNothing() throws {
        XCTAssertEqual(ID3Tags.read(path: try resource("untagged")), MBIDs())
    }

    func testMissingEmptyAndTruncatedInputYieldNothing() throws {
        XCTAssertEqual(ID3Tags.read(path: ""), MBIDs())
        XCTAssertEqual(ID3Tags.read(path: "/nonexistent.mp3"), MBIDs())

        let source = try Data(contentsOf: URL(fileURLWithPath: try resource("tagged-v24")))
        let path = NSTemporaryDirectory() + UUID().uuidString + ".mp3"
        try source.prefix(100).write(to: URL(fileURLWithPath: path))
        defer { try? FileManager.default.removeItem(atPath: path) }

        XCTAssertEqual(ID3Tags.read(path: path), MBIDs())
    }

    func testID3v22IsNotRead() throws {
        let path = NSTemporaryDirectory() + UUID().uuidString + ".mp3"
        var data = Data("ID3".utf8)
        data.append(contentsOf: [2, 0, 0, 0, 0, 0, 20])
        data.append(Data(count: 20))
        try data.write(to: URL(fileURLWithPath: path))
        defer { try? FileManager.default.removeItem(atPath: path) }

        XCTAssertEqual(ID3Tags.read(path: path), MBIDs())
    }

    func testUnsynchronisationIsReversed() {
        XCTAssertEqual(
            ID3Tags.unsynchronise([0x41, 0xFF, 0x00, 0xE0, 0xFF, 0x00]), [0x41, 0xFF, 0xE0, 0xFF])
        XCTAssertEqual(ID3Tags.unsynchronise([0xFF]), [0xFF])
    }

    func testSynchsafeSizes() {
        XCTAssertEqual(ID3Tags.synchsafe([0, 0, 0x02, 0x01], 0), 257)
    }

    func testUTF16StringsSplitAtAlignedTerminators() {
        // "A" and "B" in UTF-16LE with BOMs, where the first ends in a 0x00 byte that is not a terminator.
        let bytes: [UInt8] = [0xFF, 0xFE, 0x41, 0x00, 0x00, 0x00, 0xFF, 0xFE, 0x42, 0x00]

        XCTAssertEqual(ID3Tags.split(bytes, encoding: 1), ["A", "B"])
    }

    func testTrackTagsChoosesTheReaderByExtensionAndSniffsUnknownOnes() throws {
        let mp3 = try resource("tagged-v24")
        let m4a = try resource("tagged", "m4a")
        XCTAssertNotNil(TrackTags.read(path: mp3).recordingMbid)
        XCTAssertNotNil(TrackTags.read(path: m4a).recordingMbid)

        let odd = NSTemporaryDirectory() + UUID().uuidString + ".audio"
        try FileManager.default.copyItem(atPath: mp3, toPath: odd)
        defer { try? FileManager.default.removeItem(atPath: odd) }
        XCTAssertNotNil(TrackTags.read(path: odd).recordingMbid)
    }
}
