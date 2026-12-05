import Foundation

/// Reads the MusicBrainz identifiers Picard stores as freeform iTunes atoms in MP4/ALAC files.
public enum MP4Tags {
    static let maxMoovSize: UInt64 = 64 * 1024 * 1024
    static let namespace = "com.apple.iTunes"

    static let uuid = try! NSRegularExpression(
        pattern: "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}",
        options: .caseInsensitive
    )

    public static func read(path: String) -> MBIDs {
        guard !path.isEmpty, let moov = readMoov(path: path) else { return MBIDs() }
        let fields = freeformFields(moov)

        let artists = ids(fields["MusicBrainz Artist Id"])
        return MBIDs(
            recordingMbid: ids(fields["MusicBrainz Track Id"]).first,
            trackMbid: ids(fields["MusicBrainz Release Track Id"]).first,
            releaseMbid: ids(fields["MusicBrainz Album Id"]).first,
            releaseGroupMbid: ids(fields["MusicBrainz Release Group Id"]).first,
            artistMbids: artists.isEmpty ? nil : artists
        )
    }

    static func ids(_ values: [String]?) -> [String] {
        var found: [String] = []
        for value in values ?? [] {
            let range = NSRange(value.startIndex..., in: value)
            for match in uuid.matches(in: value, range: range) {
                guard let swiftRange = Range(match.range, in: value) else { continue }
                let id = value[swiftRange].lowercased()
                if !found.contains(id) { found.append(id) }
            }
        }
        return found
    }

    // MARK: - Box parsing

    struct Box {
        let type: String
        let body: Range<Int>
    }

    static func be32(_ b: [UInt8], _ i: Int) -> UInt32 {
        (UInt32(b[i]) << 24) | (UInt32(b[i + 1]) << 16) | (UInt32(b[i + 2]) << 8) | UInt32(b[i + 3])
    }

    static func be64(_ b: [UInt8], _ i: Int) -> UInt64 {
        (UInt64(be32(b, i)) << 32) | UInt64(be32(b, i + 4))
    }

    static func readMoov(path: String) -> [UInt8]? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }

        do {
            let fileSize = try handle.seekToEnd()
            var offset: UInt64 = 0
            while offset + 8 <= fileSize {
                try handle.seek(toOffset: offset)
                guard let header = try handle.read(upToCount: 16), header.count >= 8 else {
                    return nil
                }
                let bytes = [UInt8](header)
                var size = UInt64(be32(bytes, 0))
                let type = String(bytes: bytes[4..<8], encoding: .isoLatin1) ?? ""
                var headerSize: UInt64 = 8
                if size == 1 {
                    guard bytes.count >= 16 else { return nil }
                    size = be64(bytes, 8)
                    headerSize = 16
                } else if size == 0 {
                    size = fileSize - offset
                }
                guard size >= headerSize else { return nil }

                if type == "moov" {
                    let bodySize = size - headerSize
                    guard bodySize <= maxMoovSize else { return nil }
                    try handle.seek(toOffset: offset + headerSize)
                    guard let body = try handle.read(upToCount: Int(bodySize)) else { return nil }
                    return [UInt8](body)
                }
                offset += size
            }
        } catch {
            return nil
        }
        return nil
    }

    static func boxes(_ b: [UInt8], in range: Range<Int>) -> [Box] {
        var result: [Box] = []
        var i = range.lowerBound
        while i + 8 <= range.upperBound {
            var size = Int(be32(b, i))
            let type = String(bytes: b[(i + 4)..<(i + 8)], encoding: .isoLatin1) ?? ""
            var header = 8
            if size == 1 {
                guard i + 16 <= range.upperBound else { break }
                let large = be64(b, i + 8)
                guard large <= UInt64(Int.max) else { break }
                size = Int(large)
                header = 16
            } else if size == 0 {
                size = range.upperBound - i
            }
            guard size >= header, i + size <= range.upperBound else { break }
            result.append(Box(type: type, body: (i + header)..<(i + size)))
            i += size
        }
        return result
    }

    static func text(_ b: [UInt8], _ range: Range<Int>, skip: Int) -> String {
        guard range.count > skip else { return "" }
        return String(decoding: b[(range.lowerBound + skip)..<range.upperBound], as: UTF8.self)
    }

    /// Freeform ("----") atoms under com.apple.iTunes, keyed by name; a name may hold several values.
    static func freeformFields(_ b: [UInt8]) -> [String: [String]] {
        var fields: [String: [String]] = [:]
        for udta in boxes(b, in: 0..<b.count) where udta.type == "udta" {
            for meta in boxes(b, in: udta.body) where meta.type == "meta" {
                guard meta.body.count >= 4 else { continue }
                let inner = (meta.body.lowerBound + 4)..<meta.body.upperBound
                for ilst in boxes(b, in: inner) where ilst.type == "ilst" {
                    for item in boxes(b, in: ilst.body) where item.type == "----" {
                        var mean = ""
                        var name = ""
                        var values: [String] = []
                        for child in boxes(b, in: item.body) {
                            switch child.type {
                            case "mean": mean = text(b, child.body, skip: 4)
                            case "name": name = text(b, child.body, skip: 4)
                            case "data": values.append(text(b, child.body, skip: 8))
                            default: break
                            }
                        }
                        if mean == namespace && !name.isEmpty {
                            fields[name, default: []] += values
                        }
                    }
                }
            }
        }
        return fields
    }
}
