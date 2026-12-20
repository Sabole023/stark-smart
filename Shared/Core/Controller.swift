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

    static func power(_ action: String) async throws {
        try await AgentClient().power(action)
        Store.lastSeen = LastSeen(on: false, at: Date())
    }
}
