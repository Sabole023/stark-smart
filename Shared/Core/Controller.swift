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

    /// Settings → "Thử đăng nhập router": log in and run a harmless command (directly, else through the tunnel).
    static func testRouter(_ cfg: Config) async throws -> String {
        guard cfg.routerReady else { throw AgentError(code: 0, message: "Điền đủ tên đăng nhập và mật khẩu router trước đã") }
        do {
            _ = try await Net.ssh(cfg, command: "echo ok", tunnel: false, timeout: 4)
            return "✅ Đăng nhập router \(cfg.routerHost) thành công (trong mạng nhà). Bấm Lưu."
        } catch {
            let direct = error.localizedDescription
            guard !cfg.wgConf.isEmpty else {
                throw AgentError(code: 0, message: "Không đăng nhập được router: \(direct). Nếu đang ở ngoài nhà, cần cấu hình WireGuard bên dưới.")
            }
            do {
                _ = try await Net.ssh(cfg, command: "echo ok", tunnel: true, timeout: 15)
                return "✅ Đăng nhập router thành công qua WireGuard (đang ở ngoài nhà). Bấm Lưu."
            } catch {
                throw AgentError(code: 0, message: "Không đăng nhập được router: \(error.localizedDescription)")
            }
        }
    }

    static func power(_ action: String) async throws {
        try await AgentClient().power(action)
        Store.lastSeen = LastSeen(on: false, at: Date())
    }
}
