import Foundation

public enum ExclusionField: String, Codable, CaseIterable, Identifiable {
    case title, album, artist, genre

    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
}

public struct Exclusion: Codable, Equatable, Identifiable {
    public var id: UUID
    public var field: ExclusionField
    public var value: String

    public init(id: UUID = UUID(), field: ExclusionField, value: String) {
        self.id = id
        self.field = field
        self.value = value
    }
}

/// User-adjustable rules for what counts as a listen and what is submitted with it.
public struct ScrobblePolicy: Equatable {
    public var thresholdFraction: Double
    public var minimumDuration: Double
    public var exclusions: [Exclusion]
    public var includeAirPlay: Bool

    public init(
        thresholdFraction: Double = 0.5,
        minimumDuration: Double = 30,
        exclusions: [Exclusion] = [],
        includeAirPlay: Bool = true
    ) {
        self.thresholdFraction = thresholdFraction
        self.minimumDuration = minimumDuration
        self.exclusions = exclusions
        self.includeAirPlay = includeAirPlay
    }

    /// Matches whole values, ignoring case, accents, and surrounding spaces.
    public func excludes(_ sample: Sample) -> Bool {
        exclusions.contains { rule in
            let wanted = Self.normalize(rule.value)
            guard !wanted.isEmpty else { return false }

            let actual: String
            switch rule.field {
            case .title: actual = sample.title
            case .album: actual = sample.album
            case .artist: actual = sample.artist
            case .genre: actual = sample.genre
            }
            return Self.normalize(actual) == wanted
        }
    }

    static func normalize(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
