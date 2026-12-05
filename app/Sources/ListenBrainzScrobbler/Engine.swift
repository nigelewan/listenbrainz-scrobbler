import Foundation
import ScrobblerCore
import os

private let logger = Logger(subsystem: "io.github.nge.listenbrainz-scrobbler", category: "engine")

enum IconState: Equatable {
    case normal
    /// A track is being scrobbled without a recognized recording MBID.
    case unrecognized
    case alert
    case paused
}

struct Summary: Equatable {
    var icon = IconState.normal
    var playback = "Starting…"
    var mbids = ""
    var output = ""
    var queue = ""
    var notice: String?
}

/// Owns the playback monitor and submission worker, replacing the Python launch agent.
final class Engine {
    private let stateDir: URL
    private let databasePath: String
    private let onUpdate: (Summary) -> Void

    private let stop = StopSignal()
    private let playback = PlaybackState()
    private let control = DispatchQueue(label: "engine.control")
    private let flags = NSLock()

    private var lockDescriptor: Int32 = -1
    private var paused = false
    private var policy = ScrobblePolicy()
    private var tokenPresent = false
    private var monitorDone = DispatchSemaphore(value: 0)

    private var workerStop: StopSignal?
    private var workerDone: DispatchSemaphore?

    init(onUpdate: @escaping (Summary) -> Void) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        stateDir = support.appendingPathComponent("listenbrainz-scrobbler", isDirectory: true)
        databasePath = stateDir.appendingPathComponent("state.sqlite3").path
        self.onUpdate = onUpdate
    }

    // MARK: - Lifecycle

    func start(token: String?, policy: ScrobblePolicy) throws {
        setPolicy(policy)
        umask(0o077)
        try FileManager.default.createDirectory(
            at: stateDir, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try acquireLock()

        let reader = try MusicReader(scriptURL: stateDir.appendingPathComponent("music.js"))
        let store = try Store(path: databasePath)

        setTokenPresent(token != nil)
        if let token { startWorker(token: token) }

        let thread = Thread { [self] in
            monitor(store: store, reader: reader)
            monitorDone.signal()
        }
        thread.name = "monitor"
        thread.start()
    }

    func shutdown() {
        stop.set()
        _ = monitorDone.wait(timeout: .now() + 5)
        stopWorker()
    }

    private func acquireLock() throws {
        let path = stateDir.appendingPathComponent("run.lock").path
        let descriptor = open(path, O_CREAT | O_RDWR, 0o600)
        guard descriptor >= 0, flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            throw ScrobblerError(
                "Another scrobbler is running. Remove the Python launch agent first "
                    + "(lb-scrobbler uninstall)."
            )
        }
        lockDescriptor = descriptor
    }

    // MARK: - Controls

    func setPaused(_ value: Bool) {
        flags.lock()
        paused = value
        flags.unlock()
    }

    func setPolicy(_ value: ScrobblePolicy) {
        flags.lock()
        policy = value
        flags.unlock()
    }

    private var currentPolicy: ScrobblePolicy {
        flags.lock()
        defer { flags.unlock() }
        return policy
    }

    private var isPaused: Bool {
        flags.lock()
        defer { flags.unlock() }
        return paused
    }

    private func setTokenPresent(_ value: Bool) {
        flags.lock()
        tokenPresent = value
        flags.unlock()
    }

    private var hasToken: Bool {
        flags.lock()
        defer { flags.unlock() }
        return tokenPresent
    }

    func replaceToken(_ token: String) {
        setTokenPresent(true)
        control.async { [self] in
            stopWorker()
            startWorker(token: token)
        }
    }

    func retryFailed() throws {
        let store = try Store(path: databasePath)
        try store.retry()
    }

    // MARK: - Submission worker

    private func startWorker(token: String) {
        let signal = StopSignal()
        let done = DispatchSemaphore(value: 0)
        workerStop = signal
        workerDone = done

        let path = databasePath
        let state = playback
        let thread = Thread {
            defer { done.signal() }
            do {
                let store = try Store(path: path)
                runSubmissionLoop(
                    store: store, transport: URLSessionTransport(token: token),
                    playback: state, stop: signal
                )
            } catch {
                logger.error("Submission worker could not start")
            }
        }
        thread.name = "submission"
        thread.start()
    }

    private func stopWorker() {
        workerStop?.set()
        _ = workerDone?.wait(timeout: .now() + 12)
        workerStop = nil
        workerDone = nil
    }

    // MARK: - Monitor

    private func monitor(store: Store, reader: MusicReader) {
        let tracker = store.restore()
        var previousError: String?

        while !stop.isSet {
            let began = monotonic()
            if isPaused {
                reader.close()
                observe(Sample(state: "stopped"), error: nil, paused: true, tracker: tracker, store: store)
                previousError = nil
            } else {
                var sample: Sample
                var failure: String?
                do {
                    sample = try reader.read()
                } catch let caught {
                    sample = Sample(state: "unavailable")
                    failure = (caught as? ScrobblerError)?.message ?? "Music query failed"
                }
                if failure != previousError {
                    if let failure { logger.warning("\(failure, privacy: .public)") }
                    else { logger.info("Playback observation recovered") }
                }
                previousError = failure
                observe(sample, error: failure, paused: false, tracker: tracker, store: store)
            }
            stop.wait(timeout: max(0, sampleInterval - (monotonic() - began)))
        }
        reader.close()
    }

    private func observe(
        _ original: Sample, error: String?, paused: Bool, tracker: Tracker, store: Store
    ) {
        let policy = currentPolicy
        tracker.policy = policy

        var sample = original
        if !policy.includeAirPlay { sample.airplay = [] }

        let payload = tracker.observe(sample, now: Date().timeIntervalSince1970)
        playback.update(session: tracker.session, now: monotonic())
        do {
            try store.checkpoint(tracker, payload)
        } catch {
            logger.error("Checkpoint failed")
        }
        if payload != nil, let id = tracker.session?.id {
            logger.info("Qualified listen \(id, privacy: .public)")
        }
        publish(
            sample, error: error, paused: paused,
            scrobbling: tracker.session != nil && sample.state == "playing",
            policy: policy, store: store)
    }

    private func publish(
        _ sample: Sample, error: String?, paused: Bool, scrobbling: Bool,
        policy: ScrobblePolicy, store: Store
    ) {
        let queue = (try? store.status()) ?? QueueStatus()
        var summary = Summary()
        var alert = false

        summary.queue = "Queue: \(queue.pending) pending"
        if queue.blocked > 0 {
            summary.queue += ", \(queue.blocked) blocked"
            alert = true
        }

        if paused {
            summary.playback = "Scrobbling paused"
        } else if let error {
            summary.playback = "Error: \(error)"
            alert = true
        } else if sample.state == "playing" {
            let label = "\(sample.artist) – \(sample.title)"
            if scrobbling {
                summary.playback = "Playing: \(label)"
                if !sample.path.isEmpty {
                    summary.mbids =
                        sample.mbids.recordingMbid != nil
                        ? "MusicBrainz IDs: found" : "MusicBrainz IDs: missing"
                }
                if !sample.airplay.isEmpty {
                    summary.output = "AirPlay: " + sample.airplay.joined(separator: ", ")
                }
            } else if policy.excludes(sample) {
                summary.playback = "Excluded: \(label)"
            } else {
                summary.playback = "Not scrobbling: \(label)"
            }
        } else if sample.state == "paused" {
            summary.playback = "Paused"
        } else {
            summary.playback = "Idle"
        }

        if !hasToken {
            summary.notice = "No token set — open Settings…"
            alert = true
        }

        if paused {
            summary.icon = .paused
        } else if alert {
            summary.icon = .alert
        } else if scrobbling && sample.mbids.recordingMbid == nil {
            summary.icon = .unrecognized
        }

        let result = summary
        DispatchQueue.main.async { self.onUpdate(result) }
    }
}
