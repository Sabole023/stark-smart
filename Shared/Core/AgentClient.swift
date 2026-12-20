import Foundation
import CryptoKit

/// HTTPS client for the Stark Link/Smart agent on the PC. The agent uses a self-signed certificate,
/// so we pin its SHA-256 (learned when pairing) instead of trusting a CA.
final class AgentClient: NSObject, URLSessionDelegate {
    private let cfg: Config
    private var expectedPin: String
    /// The certificate hash seen during the last request (used while pairing).
    private(set) var seenPin = ""

    init(_ cfg: Config = Store.config, pin: String? = nil) {
        self.cfg = cfg
        self.expectedPin = (pin ?? cfg.certPin).lowercased()
    }

    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 6
        c.waitsForConnectivity = false
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first else {
            completionHandler(.cancelAuthenticationChallenge, nil); return
        }
        let der = SecCertificateCopyData(leaf) as Data
        let pin = SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
        seenPin = pin
        if expectedPin.isEmpty || expectedPin == pin {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil,
                         auth: Bool = true, timeout: TimeInterval = 6) async throws -> Data {
        guard let url = URL(string: "https://\(cfg.host):\(cfg.port)\(path)") else { throw AgentError(code: 0, message: "Địa chỉ PC không hợp lệ") }
        var r = URLRequest(url: url, timeoutInterval: timeout)
        r.httpMethod = method
        if auth { r.setValue("Bearer \(cfg.token)", forHTTPHeaderField: "Authorization") }
        if let body {
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, resp) = try await session.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw AgentError(code: code, message: msg ?? "Lỗi HTTP \(code)")
        }
        return data
    }

    func status(timeout: TimeInterval = 4) async throws -> AgentStatus {
        try JSONDecoder().decode(AgentStatus.self, from: await request("/api/status", timeout: timeout))
    }

    func power(_ action: String) async throws {
        _ = try await request("/api/power", method: "POST", body: ["action": action])
    }

    /// Ask the "PC will sleep in 2 minutes" warning: now | cancel | snooze.
    func pending(_ op: String, minutes: Int = 15) async throws {
        _ = try await request("/api/pending", method: "POST", body: ["op": op, "minutes": minutes])
    }

    func pair(pin: String, device: String) async throws -> PairResult {
        let data = try await request("/api/pair", method: "POST", body: ["pin": pin, "device": device], auth: false, timeout: 8)
        return try JSONDecoder().decode(PairResult.self, from: data)
    }
}
