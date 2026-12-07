import Foundation

public let submissionClient = "listenbrainz-scrobbler"
public let submissionClientVersion = "1.0.0"

public let sampleInterval = 2.0
public let maxGap = 10.0
let positionTolerance = 2.0
let listenThresholdCap = 240.0

public struct ScrobblerError: Error, LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public func monotonic() -> Double { ProcessInfo.processInfo.systemUptime }

public struct MBIDs: Codable, Equatable {
    public var recordingMbid: String?
    public var trackMbid: String?
    public var releaseMbid: String?
    public var releaseGroupMbid: String?
    public var artistMbids: [String]?

    enum CodingKeys: String, CodingKey {
        case recordingMbid = "recording_mbid"
        case trackMbid = "track_mbid"
        case releaseMbid = "release_mbid"
        case releaseGroupMbid = "release_group_mbid"
        case artistMbids = "artist_mbids"
    }

    public init(
        recordingMbid: String? = nil,
        trackMbid: String? = nil,
        releaseMbid: String? = nil,
        releaseGroupMbid: String? = nil,
        artistMbids: [String]? = nil
    ) {
        self.recordingMbid = recordingMbid
        self.trackMbid = trackMbid
        self.releaseMbid = releaseMbid
        self.releaseGroupMbid = releaseGroupMbid
        self.artistMbids = artistMbids
    }
}

public struct Sample: Codable, Equatable {
    public var state: String
    public var title: String
    public var artist: String
    public var album: String
    public var genre: String
    public var duration: Double
    public var position: Double
    public var path: String
    public var mbids: MBIDs
    public var airplay: [String]

    public struct Identity: Hashable {
        let title: String
        let artist: String
        let album: String
    }

    public var identity: Identity { Identity(title: title, artist: artist, album: album) }

    public init(
        state: String,
        title: String = "",
        artist: String = "",
        album: String = "",
        genre: String = "",
        duration: Double = 0,
        position: Double = 0,
        path: String = "",
        mbids: MBIDs = MBIDs(),
        airplay: [String] = []
    ) {
        self.state = state
        self.title = title
        self.artist = artist
        self.album = album
        self.genre = genre
        self.duration = duration
        self.position = position
        self.path = path
        self.mbids = mbids
        self.airplay = airplay
    }

    enum CodingKeys: String, CodingKey {
        case state, title, artist, album, genre, duration, position, path, mbids, airplay
    }

    // Checkpoints saved by earlier versions lack newer fields.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        state = try values.decode(String.self, forKey: .state)
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
        artist = try values.decodeIfPresent(String.self, forKey: .artist) ?? ""
        album = try values.decodeIfPresent(String.self, forKey: .album) ?? ""
        duration = try values.decodeIfPresent(Double.self, forKey: .duration) ?? 0
        position = try values.decodeIfPresent(Double.self, forKey: .position) ?? 0
        path = try values.decodeIfPresent(String.self, forKey: .path) ?? ""
        mbids = try values.decodeIfPresent(MBIDs.self, forKey: .mbids) ?? MBIDs()
        genre = try values.decodeIfPresent(String.self, forKey: .genre) ?? ""
        airplay = try values.decodeIfPresent([String].self, forKey: .airplay) ?? []
    }

    public func metadata() -> TrackMetadata {
        TrackMetadata(
            artistName: artist,
            trackName: title,
            releaseName: album,
            additionalInfo: AdditionalInfo(
                recordingMbid: mbids.recordingMbid,
                trackMbid: mbids.trackMbid,
                releaseMbid: mbids.releaseMbid,
                releaseGroupMbid: mbids.releaseGroupMbid,
                artistMbids: mbids.artistMbids,
                airplayDevices: airplay.isEmpty ? nil : airplay,
                durationMs: Int((duration * 1000).rounded(.toNearestOrEven)),
                mediaPlayer: "Apple Music",
                submissionClient: submissionClient,
                submissionClientVersion: submissionClientVersion
            )
        )
    }
}

public struct AdditionalInfo: Codable, Equatable {
    public var recordingMbid: String?
    public var trackMbid: String?
    public var releaseMbid: String?
    public var releaseGroupMbid: String?
    public var artistMbids: [String]?
    public var airplayDevices: [String]?
    public var durationMs: Int?
    public var tracknumber: Int?
    public var mediaPlayer: String
    public var submissionClient: String
    public var submissionClientVersion: String
    public var skipped: Bool?

    enum CodingKeys: String, CodingKey {
        case recordingMbid = "recording_mbid"
        case trackMbid = "track_mbid"
        case releaseMbid = "release_mbid"
        case releaseGroupMbid = "release_group_mbid"
        case artistMbids = "artist_mbids"
        case airplayDevices = "airplay_devices"
        case durationMs = "duration_ms"
        case tracknumber
        case skipped
        case mediaPlayer = "media_player"
        case submissionClient = "submission_client"
        case submissionClientVersion = "submission_client_version"
    }
}

public struct TrackMetadata: Codable, Equatable {
    public var artistName: String
    public var trackName: String
    public var releaseName: String
    public var additionalInfo: AdditionalInfo

    enum CodingKeys: String, CodingKey {
        case artistName = "artist_name"
        case trackName = "track_name"
        case releaseName = "release_name"
        case additionalInfo = "additional_info"
    }
}

public struct Listen: Codable, Equatable {
    public var listenedAt: Int
    public var trackMetadata: TrackMetadata

    enum CodingKeys: String, CodingKey {
        case listenedAt = "listened_at"
        case trackMetadata = "track_metadata"
    }
}

public struct Session: Codable, Equatable {
    public var id: String
    public var sample: Sample
    public var observedAt: Double
    public var startedAt: Int
    public var seconds: Double
    public var queued: Bool

    enum CodingKeys: String, CodingKey {
        case id, sample, seconds, queued
        case observedAt = "observed_at"
        case startedAt = "started_at"
    }

    public init(
        id: String = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(),
        sample: Sample,
        observedAt: Double,
        startedAt: Int,
        seconds: Double = 0,
        queued: Bool = false
    ) {
        self.id = id
        self.sample = sample
        self.observedAt = observedAt
        self.startedAt = startedAt
        self.seconds = seconds
        self.queued = queued
    }

    public func payload() -> Listen {
        Listen(listenedAt: startedAt, trackMetadata: sample.metadata())
    }

    func isRepeat(_ current: Sample, now: Double) -> Bool {
        let elapsed = now - observedAt
        let remaining = sample.duration - sample.position
        let wrapped = remaining + current.position
        return sample.state == "playing"
            && current.state == "playing"
            && elapsed > 0 && elapsed <= maxGap
            && current.position < sample.position
            && remaining >= 0 && remaining <= maxGap
            && current.position >= 0 && current.position <= maxGap
            && abs(wrapped - elapsed) <= positionTolerance
    }

    mutating func advance(_ current: Sample, now: Double) {
        let elapsed = now - observedAt
        let delta = current.position - sample.position
        if sample.state == "playing"
            && elapsed > 0 && elapsed <= maxGap
            && delta >= 0 && delta <= elapsed + positionTolerance
        {
            seconds += min(delta, elapsed)
        }
        sample = current
        observedAt = now
    }
}

public final class Tracker {
    public var session: Session?
    public var policy: ScrobblePolicy

    public init(session: Session? = nil, policy: ScrobblePolicy = ScrobblePolicy()) {
        self.session = session
        self.policy = policy
    }

    /// Returns the listen to queue when the current track first qualifies.
    public func observe(_ current: Sample, now: Double) -> Listen? {
        if current.state == "unavailable" {
            session?.sample.state = "unavailable"
            return nil
        }

        guard current.state == "playing" || current.state == "paused",
            !current.title.isEmpty, !current.artist.isEmpty,
            current.duration > 0, current.duration >= policy.minimumDuration,
            !policy.excludes(current)
        else {
            session = nil
            return nil
        }

        if current.state == "paused" {
            guard let held = session, held.sample.identity == current.identity else {
                session = nil
                return nil
            }
        }

        guard var active = session,
            active.sample.identity == current.identity,
            !active.isRepeat(current, now: now)
        else {
            session = Session(
                sample: current,
                observedAt: now,
                startedAt: Int(now - current.position)
            )
            return nil
        }

        active.advance(current, now: now)
        let threshold = min(current.duration * policy.thresholdFraction, listenThresholdCap)
        var result: Listen?
        if !active.queued && active.seconds >= threshold {
            active.queued = true
            result = active.payload()
        }
        session = active
        return result
    }
}
