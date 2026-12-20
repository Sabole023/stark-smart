import Foundation

/// The few things both the app and the widget do.
enum PC {
    /// nil when the PC doesn't answer (off, asleep, or unreachable).
    static func status(timeout: TimeInterval = 4) async -> AgentStatus? {
        let cfg = Store.config
        guard cfg.paired else { return nil }
        let st = try? await AgentClient(cfg).status(timeout: timeout)
        Store.lastSeen = LastSeen(on: st != nil, at: Date(), sessionStart: st?.sessionStart ?? 0)
        return st
    }

    @discardableResult
    static func wake() async throws -> String? {
        let hint = try await Wake.send()
        Store.lastSeen = LastSeen(on: false, at: Date())
        return hint
    }

    /// Settings → "Thử": reach the router through the in-app tunnel.
    static func testTunnel(_ cfg: Config) async throws -> String {
        guard !cfg.wgConf.isEmpty else { throw AgentError(code: 0, message: "Chưa có cấu hình WireGuard") }
        Net.closeTunnel()
        if !cfg.sshHost.isEmpty && !cfg.sshUser.isEmpty {
            _ = try await Net.ssh(cfg, command: "echo ok", tunnel: true, timeout: 15)
            return "Đường hầm chạy tốt: đã vào được router qua WireGuard."
        }
        let (code, _) = try await Net.https(cfg, method: "GET", path: "/api/status", auth: true, pin: cfg.certPin, body: nil, timeout: 12)
        return "Đường hầm chạy tốt: PC trả lời (\(code))."
    }

    static func power(_ action: String) async throws {
        try await AgentClient().power(action)
        Store.lastSeen = LastSeen(on: false, at: Date())
    }
}
