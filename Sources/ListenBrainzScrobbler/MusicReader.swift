import Foundation
import ScrobblerCore

/// Reads Music.app through one persistent osascript process, avoiding a new process per sample.
final class MusicReader {
    private let scriptURL: URL
    private var process: Process?
    private let lock = NSLock()
    private var buffer = Data()
    private var ended = false
    private let arrival = DispatchSemaphore(value: 0)
    private var tags: (path: String, mbids: MBIDs)?

    init(scriptURL: URL) throws {
        self.scriptURL = scriptURL
        let current = try? String(contentsOf: scriptURL, encoding: .utf8)
        if current != musicScript {
            try musicScript.write(to: scriptURL, atomically: true, encoding: .utf8)
        }
    }

    deinit { close() }

    func close() {
        guard let running = process else { return }
        process = nil
        (running.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
        if running.isRunning { running.terminate() }
        lock.lock()
        buffer.removeAll()
        lock.unlock()
    }

    func read() throws -> Sample {
        var timeout = 10.0
        if process == nil {
            try launch()
            timeout = 60
        }
        let line = try readLine(timeout: timeout)
        return withMBIDs(try parse(line))
    }

    private func launch() throws {
        let pipe = Pipe()
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        task.arguments = ["-l", "JavaScript", scriptURL.path]
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice

        lock.lock()
        buffer.removeAll()
        ended = false
        lock.unlock()

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard let self else { return }
            self.lock.lock()
            if chunk.isEmpty {
                self.ended = true
                handle.readabilityHandler = nil
            } else {
                self.buffer.append(chunk)
            }
            self.lock.unlock()
            self.arrival.signal()
        }

        do {
            try task.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            throw ScrobblerError("Cannot start the Music observer")
        }
        process = task
    }

    private func readLine(timeout: Double) throws -> Data {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while true {
            lock.lock()
            if let newline = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[buffer.startIndex...newline])
                buffer.removeSubrange(buffer.startIndex...newline)
                lock.unlock()
                return line
            }
            let finished = ended
            lock.unlock()

            if finished {
                close()
                throw ScrobblerError("Music observer exited")
            }
            if arrival.wait(timeout: .now() + max(0, deadline.timeIntervalSinceNow)) == .timedOut {
                close()
                throw ScrobblerError("Music query timed out. Check Automation access and Music.")
            }
        }
    }

    private func parse(_ line: Data) throws -> Sample {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            throw ScrobblerError("Music returned invalid playback metadata")
        }
        if let message = object["error"] {
            throw ScrobblerError(message as? String ?? "Music returned invalid playback metadata")
        }
        guard let sample = try? JSONDecoder().decode(Sample.self, from: line) else {
            throw ScrobblerError("Music returned invalid playback metadata")
        }
        return sample
    }

    /// Attaches tag identifiers, reading each file once while it keeps playing.
    private func withMBIDs(_ sample: Sample) -> Sample {
        guard !sample.path.isEmpty else { return sample }
        if tags?.path != sample.path {
            tags = (sample.path, TrackTags.read(path: sample.path))
        }
        var enriched = sample
        enriched.mbids = tags?.mbids ?? MBIDs()
        return enriched
    }
}
