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

    /// Settings → "Thử": reach the router through the in-app tunnel, then log in if we can.
    static func testTunnel(_ cfg: Config) async throws -> String {
        guard !cfg.wgConf.isEmpty else { throw AgentError(code: 0, message: "Chưa có cấu hình WireGuard") }
        Net.closeTunnel()
        let router = cfg.routerHost
        guard !router.isEmpty else { throw AgentError(code: 0, message: "Chưa có địa chỉ router") }
        do {
            try await Net.probe(cfg.wgConf, host: router, port: cfg.sshPort, timeout: 15)
        } catch {
            throw AgentError(code: 0, message: "Chưa tới được router \(router) qua WireGuard: \(error.localizedDescription)")
        }
        guard cfg.routerReady else {
            return "✅ Đường hầm chạy tốt (đã tới router \(router)). Còn thiếu tên đăng nhập + mật khẩu router để bật máy từ xa."
        }
        _ = try await Net.ssh(cfg, command: "echo ok", tunnel: true, timeout: 15)
        return "✅ Đường hầm chạy tốt và đăng nhập router thành công. Bấm Lưu là bật máy từ mọi nơi được."
    }

    static func power(_ action: String) async throws {
        try await AgentClient().power(action)
        Store.lastSeen = LastSeen(on: false, at: Date())
    }
}
