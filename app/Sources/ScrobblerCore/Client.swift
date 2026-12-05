import Foundation
import os

private let logger = Logger(subsystem: "io.github.nge.listenbrainz-scrobbler", category: "client")

public struct HTTPResult {
    public let status: Int
    public let headers: [String: String]
    public let body: Data

    public init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }
}

public protocol HTTPTransport {
    /// Returns nil on a transport failure such as a timeout or lost connection.
    func send(method: String, path: String, body: Data?) -> HTTPResult?
}

/// Blocking ListenBrainz transport that never follows redirects, so the token is not forwarded.
public final class URLSessionTransport: NSObject, HTTPTransport, URLSessionTaskDelegate {
    private static let base = URL(string: "https://api.listenbrainz.org/1/")!
    private let token: String
    private lazy var session = URLSession(
        configuration: .ephemeral, delegate: self, delegateQueue: nil
    )

    public init(token: String) {
        self.token = token
    }

    public func send(method: String, path: String, body: Data?) -> HTTPResult? {
        guard let url = URL(string: path, relativeTo: Self.base)?.absoluteURL else { return nil }

        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = method
        request.setValue("Token \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("\(submissionClient)/\(submissionClientVersion)", forHTTPHeaderField: "User-Agent")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let done = DispatchSemaphore(value: 0)
        var result: HTTPResult?
        session.dataTask(with: request) { data, response, _ in
            if let http = response as? HTTPURLResponse {
                var headers: [String: String] = [:]
                for (key, value) in http.allHeaderFields {
                    headers["\(key)".lowercased()] = "\(value)"
                }
                result = HTTPResult(status: http.statusCode, headers: headers, body: data ?? Data())
            }
            done.signal()
        }.resume()
        done.wait()
        return result
    }

    public func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

// MARK: - Policy

let blockedStatuses: Set<Int> = [400, 404, 413, 422]

public struct Failure: Equatable {
    public let error: String
    public let blocked: Bool
    public let cooldown: Double
    public let retryIn: Double
}

public func retryDelay(attempts: Int) -> Double {
    min(900, 10 * pow(2, Double(min(attempts, 7))))
}

func rateLimitDelay(_ headers: [String: String]) -> Double {
    let raw = headers["retry-after"] ?? headers["x-ratelimit-reset-in"] ?? "60"
    guard let delay = Double(raw), delay.isFinite, delay >= 0 else { return 60 }
    return max(1, delay)
}

func apiCooldown(_ response: HTTPResult) -> Double {
    switch response.status {
    case 429: return rateLimitDelay(response.headers)
    case 401, 403: return 300
    default: return 0
    }
}

public func classify(_ response: HTTPResult?, attempts: Int) -> Failure {
    let delay = retryDelay(attempts: attempts)
    guard let response else {
        return Failure(error: "Network request failed", blocked: false, cooldown: 0, retryIn: delay)
    }

    let cooldown = apiCooldown(response)
    return Failure(
        error: "HTTP \(response.status)",
        blocked: blockedStatuses.contains(response.status),
        cooldown: cooldown,
        retryIn: cooldown > 0 ? cooldown : delay
    )
}

struct SubmitBody<Item: Encodable>: Encodable {
    let listenType: String
    let payload: [Item]

    enum CodingKeys: String, CodingKey {
        case listenType = "listen_type"
        case payload
    }
}

struct PlayingNowItem: Encodable {
    let trackMetadata: TrackMetadata

    enum CodingKeys: String, CodingKey { case trackMetadata = "track_metadata" }
}

/// Submits the next due listen and returns a cooldown in seconds before the next attempt (0 for none).
public func sendOne(store: Store, transport: HTTPTransport, now: Double) -> Double {
    guard let pending = store.next(now: now) else { return 0 }

    guard let listen = try? JSONDecoder().decode(Listen.self, from: Data(pending.payload.utf8)),
        let body = try? JSONEncoder().encode(SubmitBody(listenType: "single", payload: [listen]))
    else {
        try? store.fail(pending.id, error: "invalid payload", retryAt: now + 900, blocked: true)
        return 0
    }

    let response = transport.send(method: "POST", path: "submit-listens", body: body)
    if let response, response.status == 200 {
        try? store.acknowledge(pending.id)
        logger.info("Submitted listen \(pending.id, privacy: .public)")
        return 0
    }

    let failure = classify(response, attempts: pending.attempts)
    try? store.fail(pending.id, error: failure.error, retryAt: now + failure.retryIn, blocked: failure.blocked)
    logger.warning("Submission failed: \(failure.error, privacy: .public)")
    return failure.cooldown
}

/// Returns the ListenBrainz user name for a valid token.
public func validateToken(_ token: String) throws -> String {
    let transport = URLSessionTransport(token: token)
    guard let response = transport.send(method: "GET", path: "validate-token", body: nil) else {
        throw ScrobblerError("Could not reach ListenBrainz")
    }
    guard response.status == 200,
        let object = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
        object["valid"] as? Bool == true,
        let name = object["user_name"] as? String
    else {
        throw ScrobblerError("ListenBrainz rejected the token")
    }
    return name
}
