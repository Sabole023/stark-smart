import Foundation
import CryptoKit

/// HTTPS client for the Stark Link/Smart agent on the PC. The agent uses a self-signed certificate,
/// so we pin its SHA-256 (learned when pairing) instead of trusting a CA.
final class AgentClient: NSObject, URLSessionDelegate {
    private let cfg: Config
    private var expectedPin: String
    /// The certificate hash seen during the last request (used while pairing).
    private(set) var seenPin = ""
    private var extraHeaders: [String: String] = [:]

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

    /// Ways to reach the agent: the PC's home address, the public address (router forwards the port),
    /// and the in-app WireGuard tunnel.
    private enum Way { case direct, remote, tunnel }

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil,
                         auth: Bool = true, timeout: TimeInterval = 6,
                         raw: Data? = nil, headers: [String: String] = [:]) async throws -> Data {
        let bodyData = try raw ?? body.map { try JSONSerialization.data(withJSONObject: $0) }
        extraHeaders = headers
        var ways: [Way] = [.direct]
        if auth, cfg.remoteHost != nil { ways.append(.remote) }  // pairing only works at home
        if !cfg.wgConf.isEmpty && raw == nil { ways.append(.tunnel) }
        if ways.count == 1 {
            return try await direct(path, host: cfg.host, port: cfg.port, method: method, body: bodyData, auth: auth, timeout: timeout)
        }
        let slow = raw != nil // uploads: give each way the full time
        // Try the way that worked last first.
        if Net.Route.preferRemote, let i = ways.firstIndex(of: .remote) { ways.insert(ways.remove(at: i), at: 0) }
        if Net.Route.preferTunnel, let i = ways.firstIndex(of: .tunnel) { ways.insert(ways.remove(at: i), at: 0) }
        var firstError: Error?
        /// nil = the configured name; else an address the PC reported, tried only after the name failed.
        var tries: [(way: Way, ip: String?)] = ways.map { ($0, $0 == .direct ? nil : HomeAddr.active) }
        var askedPC = false
        var i = 0
        while i < tries.count {
            let (way, ip) = tries[i]
            i += 1
            do {
                let data: Data
                switch way {
                case .direct:
                    data = try await direct(path, host: cfg.host, port: cfg.port, method: method, body: bodyData, auth: auth, timeout: slow ? timeout : min(timeout, 3))
                case .remote:
                    data = try await direct(path, host: ip ?? cfg.remoteHost ?? "", port: cfg.remotePort, method: method, body: bodyData, auth: auth, timeout: max(timeout, 6))
                case .tunnel:
                    data = try await viaTunnel(path, method: method, body: bodyData, auth: auth, timeout: max(timeout, 8), ip: ip)
                }
                Net.Route.worked(tunnel: way == .tunnel)
                Net.Route.worked(remote: way == .remote)
                if way != .direct {
                    HomeAddr.use(ip)
                    HomeAddr.ddnsWrong = ip != nil
                }
                return data
            } catch let e as AgentError where e.code >= 400 {
                throw e // the PC answered: no point trying another way
            } catch {
                if firstError == nil { firstError = error }
                // The network answered "nobody there" (at home, or through the router/tunnel) → the PC is off.
                // "At home" only counts while this Mac is still on the PC's subnet (not just switched to 4G).
                // The public address refusing doesn't count: an old home IP may belong to somebody else by now.
                if Net.isOffline(error) && (way == .tunnel || (Net.Route.atHome && Net.onSameSubnet(as: cfg.host))) { throw error }
                let away = ways.filter { $0 != .direct }
                if i == tries.count, !askedPC, auth, !away.isEmpty {
                    askedPC = true
                    if HomeAddr.active != nil { // the address used lately stopped working: the name may be right again
                        HomeAddr.use(nil)
                        tries += away.map { ($0, nil) }
                    }
                    await HomeAddr.refresh(token: cfg.token)
                    let tried = Set(tries.compactMap(\.ip))
                    if let newest = HomeAddr.known.first(where: { !tried.contains($0) }) { tries += away.map { ($0, newest) } }
                }
            }
        }
        if ways.count > 1, let newest = HomeAddr.known.first {
            let now = await HomeAddr.resolve(HomeAddr.name(of: cfg))
            if !now.isEmpty { HomeAddr.ddnsWrong = !now.contains(newest) }
        }
        throw firstError ?? AgentError(code: 0, message: L("Không kết nối được PC"))
    }

    private func check(_ code: Int, _ data: Data) throws {
        guard (200..<300).contains(code) else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw AgentError(code: code, message: msg.map(Lang.raw) ?? L("Lỗi HTTP \(code)"))
        }
    }

    private func direct(_ path: String, host: String, port: Int, method: String, body: Data?, auth: Bool, timeout: TimeInterval) async throws -> Data {
        guard let url = URL(string: "https://\(host):\(port)\(path)") else { throw AgentError(code: 0, message: L("Địa chỉ PC không hợp lệ")) }
        var r = URLRequest(url: url, timeoutInterval: timeout)
        r.httpMethod = method
        for (k, v) in extraHeaders { r.setValue(v, forHTTPHeaderField: k) }
        if auth { r.setValue("Bearer \(cfg.token)", forHTTPHeaderField: "Authorization") }
        if let body {
            r.httpBody = body
            if r.value(forHTTPHeaderField: "Content-Type") == nil { r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        }
        let (data, resp) = try await session.data(for: r)
        try check((resp as? HTTPURLResponse)?.statusCode ?? 0, data)
        return data
    }

    private func viaTunnel(_ path: String, method: String, body: Data?, auth: Bool, timeout: TimeInterval, ip: String?) async throws -> Data {
        var cfg = cfg
        cfg.wgConf = HomeAddr.replaceEndpoint(cfg.wgConf, with: ip)
        let (code, data) = try await Net.https(cfg, method: method, path: path, auth: auth, pin: expectedPin,
                                               body: body, timeout: Int(timeout))
        try check(code, data)
        return data
    }

    /// Send a new pcagent.exe to the PC program; it checks the SHA-256, swaps itself and restarts.
    func updateAgent(_ exe: Data, sha256: String) async throws {
        _ = try await request("/api/update", method: "POST", timeout: 120, raw: exe,
                              headers: ["X-Sha256": sha256, "Content-Type": "application/octet-stream"])
    }

    func status(timeout: TimeInterval = 4) async throws -> AgentStatus {
        let st = try JSONDecoder().decode(AgentStatus.self, from: await request("/api/status", timeout: timeout))
        HomeAddr.note(st.publicIp)
        if let ok = st.ddnsOk { HomeAddr.ddnsWrong = !ok }
        return st
    }

    /// Tell the PC which name leads home, so it can notice when the name is wrong (PC program ≥ 1.4.4).
    func watchDdns(_ name: String) async throws {
        _ = try await request("/api/addr", method: "POST", body: ["ddns": name])
    }

    func power(_ action: String) async throws {
        _ = try await request("/api/power", method: "POST", body: ["action": action])
    }

    /// Ask the "PC will sleep in 2 minutes" warning: now | cancel | snooze.
    func pending(_ op: String, minutes: Int = 15) async throws {
        _ = try await request("/api/pending", method: "POST", body: ["op": op, "minutes": minutes])
    }

    // MARK: AutoBro

    func autoStatus() async throws -> AutoStatus {
        try JSONDecoder().decode(AutoStatus.self, from: await request("/api/autobro/status", timeout: 8))
    }

    func autoPlan(_ events: [AutoEvent]) async throws {
        let list: [[String: Any]] = events.map {
            ["at": $0.at, "label": $0.label, "sleepAfterMin": $0.sleepAfterMin, "endAction": $0.endAction,
             "wakeLeadMin": $0.wakeLeadMin, "nap": $0.nap]
        }
        _ = try await request("/api/autobro/plan", method: "POST", body: ["events": list], timeout: 10)
    }

    func autoSettings(noPasswordOnWake: Bool) async throws {
        _ = try await request("/api/autobro/settings", method: "POST", body: ["noPasswordOnWake": noPasswordOnWake])
    }

    func autoLaunch(_ app: String) async throws {
        _ = try await request("/api/autobro/launch", method: "POST", body: ["app": app])
    }

    func reports() async throws -> [AutoReport] {
        struct R: Codable { var reports: [AutoReport]? }
        return try JSONDecoder().decode(R.self, from: await request("/api/autobro/reports", timeout: 10)).reports ?? []
    }

    func pair(pin: String, device: String) async throws -> PairResult {
        let data = try await request("/api/pair", method: "POST", body: ["pin": pin, "device": device], auth: false, timeout: 8)
        return try JSONDecoder().decode(PairResult.self, from: data)
    }
}
