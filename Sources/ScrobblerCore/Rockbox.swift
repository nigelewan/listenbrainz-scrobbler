import Foundation

/// ListenBrainz rejects listens dated before this (2000-01-01 UTC).
let earliestListen = 946_684_800

public struct RockboxEntry: Identifiable, Equatable {
    public let id: Int
    public let artist: String
    public let album: String
    public let title: String
    public let trackNumber: Int?
    public let duration: Int
    public let listened: Bool
    /// Seconds as logged. Rockbox writes the player's local clock as if it were UTC.
    public let timestamp: Int
    public let mbid: String?

    /// Rockbox logs this placeholder artist, with the file path as the title, when a file has no tags.
    public var hasTags: Bool { artist != "<UNTAGGED>" }

    /// Stable across runs and time zone changes, so an entry is never submitted twice.
    public var key: String { "\(timestamp)\t\(artist)\t\(album)\t\(title)" }

    /// The listen as ListenBrainz expects it, or nil if the converted time is not a valid listen time.
    public func listen(in zone: TimeZone, now: Int, ids: MBIDs? = nil) -> Listen? {
        guard let listenedAt = RockboxLog.utcTimestamp(deviceTimestamp: timestamp, in: zone),
            listenedAt >= earliestListen, listenedAt <= now
        else { return nil }

        return Listen(
            listenedAt: listenedAt,
            trackMetadata: TrackMetadata(
                artistName: artist,
                trackName: title,
                releaseName: album,
                additionalInfo: AdditionalInfo(
                    recordingMbid: ids?.recordingMbid ?? mbid,
                    trackMbid: ids?.trackMbid,
                    releaseMbid: ids?.releaseMbid,
                    releaseGroupMbid: ids?.releaseGroupMbid,
                    artistMbids: ids?.artistMbids,
                    durationMs: duration > 0 ? duration * 1000 : nil,
                    tracknumber: trackNumber,
                    mediaPlayer: "Rockbox",
                    submissionClient: submissionClient,
                    submissionClientVersion: submissionClientVersion,
                    skipped: listened ? nil : true
                )
            )
        )
    }
}

/// Parses the Audioscrobbler portable player log (`.scrobbler.log`) that Rockbox writes.
public struct RockboxLog {
    public let entries: [RockboxEntry]
    public let client: String?
    /// True when the header says timestamps are already UTC.
    public let declaresUTC: Bool
    public let ignoredLines: Int

    public static func load(path: String) throws -> RockboxLog {
        guard let data = FileManager.default.contents(atPath: path) else {
            throw ScrobblerError("Cannot read the scrobbler log")
        }
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        return parse(text)
    }

    public static func parse(_ text: String) -> RockboxLog {
        var entries: [RockboxEntry] = []
        var client: String?
        var declaresUTC = false
        var ignored = 0

        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        for (index, substring) in lines.enumerated() {
            let line = String(substring)
            if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }

            if line.hasPrefix("#") {
                if line.hasPrefix("#CLIENT/") { client = String(line.dropFirst(8)) }
                if line.hasPrefix("#TZ/") { declaresUTC = line.dropFirst(4).uppercased() == "UTC" }
                continue
            }

            let fields = line.components(separatedBy: "\t")
            guard fields.count >= 7,
                let timestamp = Int(fields[6].trimmingCharacters(in: .whitespaces)),
                fields[5] == "L" || fields[5] == "S",
                !fields[0].isEmpty, !fields[2].isEmpty
            else {
                ignored += 1
                continue
            }

            entries.append(
                RockboxEntry(
                    id: index,
                    artist: fields[0],
                    album: fields[1],
                    title: fields[2],
                    trackNumber: Int(fields[3].trimmingCharacters(in: .whitespaces)).flatMap { $0 > 0 ? $0 : nil },
                    duration: Int(fields[4].trimmingCharacters(in: .whitespaces)) ?? 0,
                    listened: fields[5] == "L",
                    timestamp: timestamp,
                    mbid: fields.count > 7 ? MP4Tags.ids([fields[7]]).first : nil
                )
            )
        }
        return RockboxLog(
            entries: entries, client: client, declaresUTC: declaresUTC, ignoredLines: ignored)
    }

    /// Reads the logged number as a wall-clock time and returns the real UTC instant in `zone`.
    public static func utcTimestamp(deviceTimestamp: Int, in zone: TimeZone) -> Int? {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let wall = utc.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: Date(timeIntervalSince1970: TimeInterval(deviceTimestamp)))

        var local = Calendar(identifier: .gregorian)
        local.timeZone = zone
        guard let date = local.date(from: wall) else { return nil }
        return Int(date.timeIntervalSince1970)
    }
}

// MARK: - Submission

public struct ImportItem {
    public let key: String
    public let listen: Listen

    public init(key: String, listen: Listen) {
        self.key = key
        self.listen = listen
    }
}

public struct ImportOutcome: Equatable {
    public var submittedKeys: [String] = []
    public var error: String?
}

func importError(_ response: HTTPResult?) -> String {
    guard let response else { return "Could not reach ListenBrainz." }

    switch response.status {
    case 401:
        return "ListenBrainz rejected the token. Check it in Settings."
    case 429:
        return "ListenBrainz is rate limiting requests. Try again in \(Int(rateLimitDelay(response.headers))) seconds."
    default:
        var text = "ListenBrainz rejected the request (HTTP \(response.status))."
        if let object = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
            let detail = object["error"] as? String
        {
            text += " " + String(detail.prefix(200))
        }
        return text
    }
}

/// Submits listens in batches, stopping at the first failure. `onBatch` receives each accepted batch's keys.
public func submitImport(
    _ items: [ImportItem], transport: HTTPTransport, chunkSize: Int = 100,
    onBatch: (([String]) -> Void)? = nil
) -> ImportOutcome {
    var outcome = ImportOutcome()

    for start in stride(from: 0, to: items.count, by: chunkSize) {
        let batch = Array(items[start..<min(start + chunkSize, items.count)])
        guard
            let body = try? JSONEncoder().encode(
                SubmitBody(listenType: "import", payload: batch.map(\.listen)))
        else {
            outcome.error = "Could not encode the listens."
            return outcome
        }

        let response = transport.send(method: "POST", path: "submit-listens", body: body)
        guard let response, response.status == 200 else {
            outcome.error = importError(response)
            return outcome
        }

        let keys = batch.map(\.key)
        outcome.submittedKeys += keys
        onBatch?(keys)
    }
    return outcome
}
