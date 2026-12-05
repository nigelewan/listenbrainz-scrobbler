import Foundation
import os

private let logger = Logger(subsystem: "io.github.nge.listenbrainz-scrobbler", category: "playing-now")

public final class StopSignal {
    private let condition = NSCondition()
    private var flag = false

    public init() {}

    public var isSet: Bool {
        condition.lock()
        defer { condition.unlock() }
        return flag
    }

    public func set() {
        condition.lock()
        flag = true
        condition.broadcast()
        condition.unlock()
    }

    /// Waits up to `timeout` seconds and returns whether the signal is set.
    @discardableResult
    public func wait(timeout: Double) -> Bool {
        let deadline = Date(timeIntervalSinceNow: timeout)
        condition.lock()
        defer { condition.unlock() }
        while !flag {
            if !condition.wait(until: deadline) { break }
        }
        return flag
    }
}

public struct Playback {
    public let generation: Int
    public let sessionId: String
    public let sample: Sample
    public let observedAt: Double
}

/// Shared between the monitor and submission threads.
public final class PlaybackState {
    private let lock = NSLock()
    private var current: Playback?
    private var generation = 0

    public init() {}

    public func update(session: Session?, now: Double) {
        lock.lock()
        defer { lock.unlock() }

        guard let session, session.sample.state == "playing" else {
            current = nil
            return
        }
        if let previous = current,
            previous.sessionId == session.id, now - previous.observedAt <= maxGap
        {
            // Same continuous playback.
        } else {
            generation += 1
        }
        current = Playback(
            generation: generation, sessionId: session.id, sample: session.sample, observedAt: now
        )
    }

    public func snapshot(now: Double) -> Playback? {
        lock.lock()
        defer { lock.unlock() }
        guard let current, now - current.observedAt <= maxGap else { return nil }
        return current
    }
}

/// Keeps this client's playing-now entry fresh and clears only its own entry.
/// ListenBrainz ignores a repeated title/artist update while the entry is live.
public final class PlayingNowSender {
    struct Shown: Equatable {
        let title: String
        let artist: String
    }

    private let playback: PlaybackState
    private let clock: () -> Double

    private var generation = 0
    private var sentGeneration = 0

    private var attempts = 0
    private var retryAt = 0.0
    private var blocked = false

    private var shown: Shown?
    private var refreshAt = 0.0

    public init(playback: PlaybackState, clock: @escaping () -> Double = monotonic) {
        self.playback = playback
        self.clock = clock
    }

    private func currentPlayback(_ now: Double) -> Playback? {
        let current = playback.snapshot(now: now)
        let latest = current?.generation ?? 0
        if latest != generation {
            generation = latest
            attempts = 0
            retryAt = 0
            blocked = false
        }
        return current
    }

    /// Updates or clears fresh playback and returns an API-wide cooldown in seconds.
    public func send(_ transport: HTTPTransport) -> Double {
        let now = clock()
        var current = currentPlayback(now)
        if blocked || now < retryAt { return 0 }

        guard let first = current else {
            return shown != nil ? clear(transport) : 0
        }
        if sentGeneration == first.generation && now < refreshAt { return 0 }

        if shown == Shown(title: first.sample.title, artist: first.sample.artist) {
            let cooldown = clear(transport)
            if shown != nil { return cooldown }

            current = currentPlayback(clock())
            if current == nil { return 0 }
        }
        guard let target = current else { return 0 }
        return submit(transport, target)
    }

    private func submit(_ transport: HTTPTransport, _ current: Playback) -> Double {
        let body = try? JSONEncoder().encode(
            SubmitBody(
                listenType: "playing_now",
                payload: [PlayingNowItem(trackMetadata: current.sample.metadata())]
            )
        )
        let response = transport.send(method: "POST", path: "submit-listens", body: body)
        guard let response, response.status == 200 else { return fail(response) }

        refreshAt = clock() + current.sample.duration.rounded(.up) + 1
        shown = Shown(title: current.sample.title, artist: current.sample.artist)
        sentGeneration = current.generation
        attempts = 0
        logger.info("Sent playing-now update")
        return 0
    }

    private func clear(_ transport: HTTPTransport) -> Double {
        let body = try? JSONSerialization.data(withJSONObject: ["client": submissionClient])
        let response = transport.send(method: "POST", path: "playing-now/delete", body: body)
        guard let response, response.status == 200 || response.status == 404 else {
            return fail(response)
        }

        shown = nil
        sentGeneration = 0
        logger.info("Cleared playing-now update")
        return 0
    }

    private func fail(_ response: HTTPResult?) -> Double {
        let failure = classify(response, attempts: attempts)
        retryAt = clock() + failure.retryIn
        attempts += 1
        if let response {
            blocked = (400..<500).contains(response.status)
                && response.status != 408 && failure.cooldown == 0
        } else {
            blocked = false
        }
        logger.warning("Playing-now update failed: \(failure.error, privacy: .public)")
        return failure.cooldown
    }
}

/// Submission thread body: playing-now updates first, then queued listens.
public func runSubmissionLoop(
    store: Store, transport: HTTPTransport, playback: PlaybackState, stop: StopSignal
) {
    let playing = PlayingNowSender(playback: playback)
    while !stop.isSet {
        var delay = playing.send(transport)
        if delay == 0 && !stop.isSet {
            delay = sendOne(store: store, transport: transport, now: Date().timeIntervalSince1970)
        }
        stop.wait(timeout: delay > 0 ? delay : sampleInterval)
    }
}
