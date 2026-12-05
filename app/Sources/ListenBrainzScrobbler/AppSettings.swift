import Foundation
import ScrobblerCore

@MainActor
final class AppSettings: ObservableObject {
    static let minimumChoices: [(label: String, seconds: Int)] = [
        ("10 seconds", 10), ("30 seconds", 30), ("1 minute", 60),
    ]

    private enum Key {
        static let threshold = "scrobbleThresholdPercent"
        static let minimum = "minimumTrackSeconds"
        static let airplay = "includeAirPlay"
        static let exclusions = "exclusions"
    }

    @Published var thresholdPercent: Int { didSet { save() } }
    @Published var minimumSeconds: Int { didSet { save() } }
    @Published var includeAirPlay: Bool { didSet { save() } }
    @Published var exclusions: [Exclusion] { didSet { save() } }

    /// Called after every change so the running engine can adopt the new policy.
    var onChange: (@MainActor () -> Void)?

    init() {
        let defaults = UserDefaults.standard

        let percent = defaults.object(forKey: Key.threshold) as? Int ?? 50
        thresholdPercent = min(90, max(20, Int((Double(percent) / 10).rounded()) * 10))

        let minimum = defaults.object(forKey: Key.minimum) as? Int ?? 30
        minimumSeconds = Self.minimumChoices.contains { $0.seconds == minimum } ? minimum : 30

        includeAirPlay = defaults.object(forKey: Key.airplay) as? Bool ?? true

        if let data = defaults.data(forKey: Key.exclusions),
            let saved = try? JSONDecoder().decode([Exclusion].self, from: data)
        {
            exclusions = saved
        } else {
            exclusions = []
        }
    }

    var policy: ScrobblePolicy {
        ScrobblePolicy(
            thresholdFraction: Double(thresholdPercent) / 100,
            minimumDuration: Double(minimumSeconds),
            exclusions: exclusions,
            includeAirPlay: includeAirPlay
        )
    }

    private func save() {
        let defaults = UserDefaults.standard
        defaults.set(thresholdPercent, forKey: Key.threshold)
        defaults.set(minimumSeconds, forKey: Key.minimum)
        defaults.set(includeAirPlay, forKey: Key.airplay)
        defaults.set(try? JSONEncoder().encode(exclusions), forKey: Key.exclusions)
        onChange?()
    }
}
