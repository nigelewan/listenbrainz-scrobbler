import Foundation

/// Reads the MusicBrainz identifiers Picard stores in ID3v2.3 and ID3v2.4 tags of MP3 files.
/// ID3v2.2 and ID3v1 tags are not read.
public enum ID3Tags {
    static let maxTagSize = 16 * 1024 * 1024
    static let recordingOwner = "http://musicbrainz.org"

    public static func read(path: String) -> MBIDs {
        guard !path.isEmpty, let handle = FileHandle(forReadingAtPath: path) else { return MBIDs() }
        defer { try? handle.close() }

        guard let header = try? handle.read(upToCount: 10), header.count == 10 else { return MBIDs() }
        let bytes = [UInt8](header)
        guard bytes[0] == 0x49, bytes[1] == 0x44, bytes[2] == 0x33,  // "ID3"
            bytes[3] == 3 || bytes[3] == 4
        else { return MBIDs() }

        let size = synchsafe(bytes, 6)
        guard size > 0, size <= maxTagSize,
            let body = try? handle.read(upToCount: size), body.count == size
        else { return MBIDs() }

        return parse(major: Int(bytes[3]), flags: bytes[5], body: [UInt8](body))
    }

    // MARK: - Parsing

    private struct Found {
        var recording: String?
        var track: String?
        var release: String?
        var releaseGroup: String?
        var artists: [String] = []
    }

    static func parse(major: Int, flags: UInt8, body input: [UInt8]) -> MBIDs {
        // ID3v2.3 unsynchronises the whole tag, ID3v2.4 does it frame by frame.
        let body = major == 3 && flags & 0x80 != 0 ? unsynchronise(input) : input

        var position = 0
        if flags & 0x40 != 0 {
            guard body.count >= 4 else { return MBIDs() }
            position = major == 4 ? synchsafe(body, 0) : 4 + Int(be32(body, 0))
        }

        var found = Found()
        while position + 10 <= body.count, body[position] != 0 {
            let id = String(bytes: body[position..<(position + 4)], encoding: .isoLatin1) ?? ""
            let size = major == 4 ? synchsafe(body, position + 4) : Int(be32(body, position + 4))
            let formatFlags = body[position + 9]
            let start = position + 10
            guard size >= 0, start + size <= body.count else { break }
            var data = Array(body[start..<(start + size)])
            position = start + size

            if major == 4 {
                if formatFlags & 0x0C != 0 { continue }  // compressed or encrypted
                if formatFlags & 0x40 != 0, !data.isEmpty { data.removeFirst() }  // group id
                if formatFlags & 0x01 != 0 {  // data length indicator
                    guard data.count >= 4 else { continue }
                    data.removeFirst(4)
                }
                if formatFlags & 0x02 != 0 { data = unsynchronise(data) }
            } else {
                if formatFlags & 0xC0 != 0 { continue }  // compressed or encrypted
                if formatFlags & 0x20 != 0, !data.isEmpty { data.removeFirst() }  // group id
            }

            switch id {
            case "UFID": readUFID(data, into: &found)
            case "TXXX": readTXXX(data, into: &found)
            default: break
            }
        }

        return MBIDs(
            recordingMbid: found.recording,
            trackMbid: found.track,
            releaseMbid: found.release,
            releaseGroupMbid: found.releaseGroup,
            artistMbids: found.artists.isEmpty ? nil : found.artists
        )
    }

    private static func readUFID(_ data: [UInt8], into found: inout Found) {
        guard let end = data.firstIndex(of: 0) else { return }
        let owner = String(bytes: data[..<end], encoding: .isoLatin1) ?? ""
        guard owner == recordingOwner else { return }

        let identifier = String(decoding: data[(end + 1)...], as: UTF8.self)
        found.recording = MP4Tags.ids([identifier]).first
    }

    private static func readTXXX(_ data: [UInt8], into found: inout Found) {
        guard let encoding = data.first else { return }
        let strings = split(Array(data.dropFirst()), encoding: encoding)
        guard strings.count >= 2 else { return }

        let values = MP4Tags.ids(Array(strings.dropFirst()))
        switch strings[0].lowercased() {
        case "musicbrainz release track id": found.track = values.first
        case "musicbrainz album id": found.release = values.first
        case "musicbrainz release group id": found.releaseGroup = values.first
        case "musicbrainz artist id":
            for id in values where !found.artists.contains(id) { found.artists.append(id) }
        default: break
        }
    }

    // MARK: - Text

    /// Splits null-terminated strings. UTF-16 strings end at an aligned pair of zero bytes.
    static func split(_ bytes: [UInt8], encoding: UInt8) -> [String] {
        let wide = encoding == 1 || encoding == 2
        let step = wide ? 2 : 1

        var strings: [String] = []
        var start = 0
        var index = 0
        while index < bytes.count {
            let terminator =
                wide
                ? index + 1 < bytes.count && bytes[index] == 0 && bytes[index + 1] == 0
                : bytes[index] == 0
            if terminator {
                strings.append(decode(Array(bytes[start..<index]), encoding: encoding))
                index += step
                start = index
            } else {
                index += step
            }
        }
        if start < bytes.count {
            strings.append(decode(Array(bytes[start...]), encoding: encoding))
        }
        return strings
    }

    static func decode(_ bytes: [UInt8], encoding: UInt8) -> String {
        switch encoding {
        case 0:
            return String(bytes: bytes, encoding: .isoLatin1) ?? ""
        case 1:
            if bytes.count >= 2, bytes[0] == 0xFF, bytes[1] == 0xFE {
                return String(bytes: bytes.dropFirst(2), encoding: .utf16LittleEndian) ?? ""
            }
            if bytes.count >= 2, bytes[0] == 0xFE, bytes[1] == 0xFF {
                return String(bytes: bytes.dropFirst(2), encoding: .utf16BigEndian) ?? ""
            }
            return String(bytes: bytes, encoding: .utf16LittleEndian) ?? ""
        case 2:
            return String(bytes: bytes, encoding: .utf16BigEndian) ?? ""
        default:
            return String(decoding: bytes, as: UTF8.self)
        }
    }

    // MARK: - Bytes

    static func synchsafe(_ b: [UInt8], _ i: Int) -> Int {
        (Int(b[i] & 0x7F) << 21) | (Int(b[i + 1] & 0x7F) << 14) | (Int(b[i + 2] & 0x7F) << 7)
            | Int(b[i + 3] & 0x7F)
    }

    static func be32(_ b: [UInt8], _ i: Int) -> UInt32 {
        MP4Tags.be32(b, i)
    }

    /// Reverses unsynchronisation: every 0xFF 0x00 pair becomes 0xFF.
    static func unsynchronise(_ bytes: [UInt8]) -> [UInt8] {
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            output.append(bytes[index])
            if bytes[index] == 0xFF, index + 1 < bytes.count, bytes[index + 1] == 0 {
                index += 2
            } else {
                index += 1
            }
        }
        return output
    }
}
