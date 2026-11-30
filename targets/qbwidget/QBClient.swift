import Foundation

struct QBConfig {
    var url: String
    var username: String
    var password: String
    var insecure: Bool
}

struct QBTorrent: Decodable, Hashable {
    let hash: String
    let name: String
    let progress: Double
    let dlspeed: Int
    let upspeed: Int
    let eta: Int
    let state: String
}

struct QBSnapshot {
    var dl: Int
    var up: Int
    var downloading: Int
    var seeding: Int
    var paused: Int
    var total: Int
    var altSpeed: Bool
    var top: [QBTorrent]

    /// Show "Resume" when nothing is transferring and something is paused.
    var shouldOfferResume: Bool { paused > 0 && downloading == 0 && seeding == 0 }
}

private struct TransferInfo: Decodable {
    let dl_info_speed: Int
    let up_info_speed: Int
}

enum QBError: LocalizedError {
    case badURL, loginFailed, http(Int)
    var errorDescription: String? {
        switch self {
        case .badURL: return "Invalid server URL"
        case .loginFailed: return "Login failed"
        case .http(let c): return "HTTP \(c)"
        }
    }
}

final class TrustDelegate: NSObject, URLSessionDelegate {
    let insecure: Bool
    init(insecure: Bool) { self.insecure = insecure }
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if insecure, challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}

final class QBClient {
    private let config: QBConfig
    private let session: URLSession
    private var loggedIn = false

    init(config: QBConfig) {
        self.config = config
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 10
        session = URLSession(configuration: cfg, delegate: TrustDelegate(insecure: config.insecure), delegateQueue: nil)
    }

    private var base: URL? {
        var s = config.url.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        return URL(string: s)
    }

    @discardableResult
    private func request(_ path: String, method: String = "GET", form: String? = nil) async throws -> Data {
        guard let base, let url = URL(string: base.absoluteString + path) else { throw QBError.badURL }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(base.absoluteString, forHTTPHeaderField: "Referer")
        req.setValue(base.absoluteString, forHTTPHeaderField: "Origin")
        if let form {
            req.httpBody = form.data(using: .utf8)
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        }
        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw QBError.http(http.statusCode)
        }
        return data
    }

    private func login() async throws {
        guard !config.username.isEmpty else { loggedIn = true; return }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let u = config.username.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        let p = config.password.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        let data = try await request("/api/v2/auth/login", method: "POST", form: "username=\(u)&password=\(p)")
        guard String(data: data, encoding: .utf8)?.contains("Ok") == true else { throw QBError.loginFailed }
        loggedIn = true
    }

    func snapshot() async throws -> QBSnapshot {
        if !loggedIn { try await login() }
        async let infoData = request("/api/v2/transfer/info")
        async let listData = request("/api/v2/torrents/info")
        async let altData = try? request("/api/v2/transfer/speedLimitsMode")
        let info = try JSONDecoder().decode(TransferInfo.self, from: try await infoData)
        let list = try JSONDecoder().decode([QBTorrent].self, from: try await listData)
        let alt = (await altData).flatMap { String(data: $0, encoding: .utf8) }?
            .trimmingCharacters(in: .whitespacesAndNewlines) == "1"

        let dlStates: Set<String> = ["downloading", "stalledDL", "metaDL", "forcedDL", "queuedDL", "checkingDL", "forcedMetaDL"]
        let upStates: Set<String> = ["uploading", "stalledUP", "forcedUP", "queuedUP"]
        let pausedStates: Set<String> = ["pausedDL", "pausedUP", "stoppedDL", "stoppedUP"]
        let downloading = list.filter { dlStates.contains($0.state) }
        let seeding = list.filter { upStates.contains($0.state) }
        let paused = list.filter { pausedStates.contains($0.state) }
        let top = downloading.sorted { $0.dlspeed > $1.dlspeed }.prefix(3)
        return QBSnapshot(dl: info.dl_info_speed, up: info.up_info_speed,
                          downloading: downloading.count, seeding: seeding.count,
                          paused: paused.count, total: list.count, altSpeed: alt, top: Array(top))
    }

    // MARK: Actions

    /// qBittorrent 5.x renamed pause/resume to stop/start; try new name first, fall back on 404.
    private func postAll(_ newPath: String, _ oldPath: String) async throws {
        if !loggedIn { try await login() }
        do {
            try await request(newPath, method: "POST", form: "hashes=all")
        } catch QBError.http(404) {
            try await request(oldPath, method: "POST", form: "hashes=all")
        }
    }

    func pauseAll() async throws { try await postAll("/api/v2/torrents/stop", "/api/v2/torrents/pause") }
    func resumeAll() async throws { try await postAll("/api/v2/torrents/start", "/api/v2/torrents/resume") }

    func toggleAltSpeed() async throws {
        if !loggedIn { try await login() }
        try await request("/api/v2/transfer/toggleSpeedLimitsMode", method: "POST")
    }
}

enum Fmt {
    static func speed(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .binary) + "/s"
    }
    static func short(_ bytes: Int) -> String {
        let b = Double(bytes)
        switch b {
        case 1_048_576...: return String(format: "%.1fM", b / 1_048_576)
        case 1024...: return String(format: "%.0fK", b / 1024)
        default: return "0"
        }
    }
}
