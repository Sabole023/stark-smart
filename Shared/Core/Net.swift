import Foundation
import Network
import Starkwg
#if canImport(Darwin)
import Darwin
#endif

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
        /// The Mac changed network (Wi-Fi ⇄ 4G hotspot, another Wi-Fi…): forget which way worked.
        static func reset() {
            for k in [key, homeKey, remoteKey] { Shared.defaults.set(Date.distantPast, forKey: k) }
        }
    }

    /// True when one of this Mac's IPv4 addresses is in the same /24 as `host` (e.g. 192.168.1.x).
    /// On a 4G hotspot (172.20.10.x) or a company network with another range, we're clearly not at home.
    static func onSameSubnet(as host: String) -> Bool {
        let parts = host.split(separator: ".")
        guard parts.count == 4, parts.allSatisfy({ Int($0) != nil }) else { return true } // a name: can't tell, assume yes
        let prefix = parts.prefix(3).joined(separator: ".") + "."
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return true }
        defer { freeifaddrs(ifaddr) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            if let sa = cur.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) {
                var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: buf)
                    if ip.hasPrefix(prefix) { return true }
                }
            }
            p = cur.pointee.ifa_next
        }
        return false
    }

    /// Watches the Mac's network; calls back (on the main queue) when it changes.
    @MainActor final class PathWatch {
        static let shared = PathWatch()
        private let monitor = NWPathMonitor()
        private var last: String?
        var onChange: (@MainActor () -> Void)?

        func start() {
            monitor.pathUpdateHandler = { [weak self] path in
                // Interfaces + status identify "which network" well enough (Wi-Fi vs hotspot vs Ethernet).
                let sig = "\(path.status)|" + path.availableInterfaces.map { "\($0.name)" }.joined(separator: ",")
                Task { @MainActor in
                    guard let self else { return }
                    if let last = self.last, last != sig {
                        Route.reset()
                        self.onChange?()
                    }
                    self.last = sig
                }
            }
            monitor.start(queue: DispatchQueue(label: "starksmart.path"))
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
            if let err { throw AgentError(code: 0, message: err.localText) }
        }.value
    }

    static func ssh(_ cfg: Config, command: String, tunnel: Bool, timeout: Int) async throws -> String {
        let conf = tunnel ? HomeAddr.replaceEndpoint(cfg.wgConf, with: HomeAddr.active) : ""
        return try await Task.detached(priority: .userInitiated) {
            var err: NSError?
            let out = StarkwgSSH(conf, cfg.routerHost, cfg.sshPort, cfg.sshUser, cfg.sshPassword, command, timeout, &err)
            if let err { throw AgentError(code: 0, message: err.localText) }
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
            if let err { throw AgentError(code: 0, message: err.localText) }
            return r
        }.value
        guard let nl = out.firstIndex(of: "\n"), let code = Int(out[..<nl]) else { throw AgentError(code: 0, message: L("Trả lời lạ từ PC")) }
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
