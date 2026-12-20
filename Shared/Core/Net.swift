import Foundation
import Starkwg

/// Router SSH and agent HTTPS, straight or through the WireGuard tunnel that runs inside the app.
enum Net {
    /// Which way worked last: when we just reached home through the tunnel, try that first next time.
    enum Route {
        private static let key = "route.tunnelUntil", homeKey = "route.homeUntil", remoteKey = "route.remoteUntil"
        /// The public address (router port forward) worked a moment ago.
        static var preferRemote: Bool {
            (Shared.defaults.object(forKey: remoteKey) as? Date).map { $0 > Date() } ?? false
        }
        static func worked(remote: Bool) {
            Shared.defaults.set(remote ? Date().addingTimeInterval(15 * 60) : Date.distantPast, forKey: remoteKey)
            if remote { Shared.defaults.set(Date.distantPast, forKey: homeKey) }
        }
        /// We reached home through the tunnel a moment ago (we're away): try that first.
        static var preferTunnel: Bool {
            (Shared.defaults.object(forKey: key) as? Date).map { $0 > Date() } ?? false
        }
        /// A direct connection worked a moment ago (we're on the home network).
        static var atHome: Bool {
            (Shared.defaults.object(forKey: homeKey) as? Date).map { $0 > Date() } ?? false
        }
        static func worked(tunnel: Bool) {
            Shared.defaults.set(tunnel ? Date().addingTimeInterval(15 * 60) : Date.distantPast, forKey: key)
            Shared.defaults.set(tunnel ? Date.distantPast : Date().addingTimeInterval(10 * 60), forKey: homeKey)
        }
    }

    /// True when an error means "the network answered, the machine is just off".
    static func isOffline(_ error: Error) -> Bool {
        if error.localizedDescription.hasPrefix("unreachable:") { return true }
        if let u = error as? URLError, u.code == .cannotConnectToHost { return true }
        return false
    }

    static func probe(_ conf: String, host: String, port: Int, timeout: Int) async throws {
        try await Task.detached(priority: .userInitiated) {
            var err: NSError?
            StarkwgProbe(conf, "\(host):\(port)", timeout, &err)
            if let err { throw AgentError(code: 0, message: err.localizedDescription) }
        }.value
    }

    static func ssh(_ cfg: Config, command: String, tunnel: Bool, timeout: Int) async throws -> String {
        let conf = tunnel ? cfg.wgConf : ""
        return try await Task.detached(priority: .userInitiated) {
            var err: NSError?
            let out = StarkwgSSH(conf, cfg.routerHost, cfg.sshPort, cfg.sshUser, cfg.sshPassword, command, timeout, &err)
            if let err { throw AgentError(code: 0, message: err.localizedDescription) }
            return out
        }.value
    }

    /// One HTTPS request to the agent through the tunnel. Returns (status code, body).
    static func https(_ cfg: Config, method: String, path: String, auth: Bool, pin: String,
                      body: Data?, timeout: Int) async throws -> (Int, Data) {
        let url = "https://\(cfg.host):\(cfg.port)\(path)"
        let text = body.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let token = auth ? cfg.token : ""
        let out: String = try await Task.detached(priority: .userInitiated) {
            var err: NSError?
            let r = StarkwgHTTPS(cfg.wgConf, method, url, token, pin, text, timeout, &err)
            if let err { throw AgentError(code: 0, message: err.localizedDescription) }
            return r
        }.value
        guard let nl = out.firstIndex(of: "\n"), let code = Int(out[..<nl]) else { throw AgentError(code: 0, message: "Trả lời lạ từ PC") }
        return (code, Data(out[out.index(after: nl)...].utf8))
    }

    static func closeTunnel() { StarkwgClose() }

    /// Short, key-free description of a WireGuard file for the settings screen.
    static func describe(_ conf: String) -> String? {
        var endpoint = "", address = ""
        for raw in conf.split(whereSeparator: \.isNewline) {
            let parts = raw.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            switch parts[0].lowercased() {
            case "endpoint": endpoint = parts[1]
            case "address": address = parts[1]
            default: break
            }
        }
        guard conf.lowercased().contains("privatekey"), !endpoint.isEmpty else { return nil }
        return "\(address) → \(endpoint)"
    }
}
