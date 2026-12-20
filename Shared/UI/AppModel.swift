import Foundation
import SwiftUI
#if canImport(WidgetKit)
import WidgetKit
#endif

enum PCState: Equatable {
    case notPaired, checking, on(name: String, since: Int64), off, starting(Date)
}

@MainActor
final class AppModel: ObservableObject {
    @Published var config = Store.config
    @Published var state: PCState = .checking
    @Published var status: AgentStatus?
    @Published var busy: String?
    @Published var toast: String?
    @Published var lastChecked: Date?
    @Published var isChecking = false
    @Published var occasion: Occasion = ThemeStore.current

    private var loop: Task<Void, Never>?
    private var fastUntil = Date.distantPast

    init() {
        state = config.paired ? .checking : .notPaired
        applyTheme()
    }

    /// Re-pick the mascot (auto by date, or the user's choice) and update the Dock icon.
    func applyTheme() {
        occasion = ThemeStore.current
        #if os(macOS)
        ThemeStore.applyDockIcon(occasion)
        #endif
    }

    /// The "Làm mới" button / ⌘R: check right now, then keep checking every 3 s for a minute.
    func refreshNow() {
        fastUntil = Date().addingTimeInterval(60)
        start()
    }

    func save(_ c: Config) {
        config = c
        Store.config = c
        reloadWidgets()
        refresh()
    }

    /// Check now, then while the app is open: every 10 s when the PC is on (so a shutdown from Windows
    /// shows within seconds), every 20 s when off, every 3 s right after a command.
    func start() {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.check()
                let secs: UInt64 = {
                    if case .starting = self.state { return 3 }
                    if self.fastUntil > Date() || (self.status?.schedule?.pendingAt ?? 0) > 0 { return 3 }
                    if case .on = self.state { return 10 }
                    return 20
                }()
                try? await Task.sleep(nanoseconds: secs * 1_000_000_000)
            }
        }
    }

    func stop() { loop?.cancel() }
    func refresh() { start() }

    private func check() async {
        guard config.paired else { state = .notPaired; return }
        if case .starting(let since) = state, Date().timeIntervalSince(since) > 120 { state = .off }
        let before = state
        isChecking = true
        let st = await PC.status(timeout: 3)
        isChecking = false
        lastChecked = Date()
        if occasion != ThemeStore.current { applyTheme() } // the date moved into another occasion
        status = st
        if let st {
            state = .on(name: st.name, since: st.sessionStart ?? 0)
        } else if case .starting = state {
            // keep "starting" until the PC answers or 2 minutes pass
        } else {
            state = .off
        }
        if Self.kind(before) != Self.kind(state) { reloadWidgets() }
    }

    private static func kind(_ s: PCState) -> Int {
        switch s { case .notPaired: 0; case .checking: 1; case .on: 2; case .off: 3; case .starting: 4 }
    }

    func wake() {
        busy = "Đang gửi lệnh bật…"
        Task {
            defer { busy = nil }
            do {
                let hint = try await PC.wake()
                state = .starting(Date())
                show(hint ?? "Đã gửi lệnh bật. Windows thường mất 15–40 giây để lên.")
                start()
            } catch {
                show(error.localizedDescription)
            }
        }
    }

    func power(_ action: String) {
        busy = "Đang gửi lệnh…"
        Task {
            defer { busy = nil }
            do {
                try await PC.power(action)
                state = action == "restart" ? .starting(Date()) : .off
                fastUntil = Date().addingTimeInterval(60)
                show(["sleep": "Đã cho PC ngủ", "shutdown": "PC đang tắt", "restart": "PC đang khởi động lại"][action] ?? "Đã gửi lệnh")
                start()
            } catch {
                show(error.localizedDescription)
            }
        }
    }

    func answerPending(_ op: String) {
        Task {
            do { try await AgentClient(config).pending(op); show(op == "cancel" ? "Giữ PC bật lần này" : op == "now" ? "PC sẽ ngủ ngay" : "Đã hoãn 15 phút") }
            catch { show(error.localizedDescription) }
            start()
        }
    }

    /// Pair with the PC using the 6-digit code shown by "MA GHEP NOI.bat".
    func pair(host: String, pin: String, completion: @escaping (String?) -> Void) {
        var c = config
        c.host = host.trimmingCharacters(in: .whitespaces)
        c.token = ""
        c.certPin = ""
        Task {
            do {
                let client = AgentClient(c, pin: "")
                let r = try await client.pair(pin: pin.trimmingCharacters(in: .whitespaces), device: deviceName())
                if let want = r.certSha256?.lowercased(), !want.isEmpty, want != client.seenPin {
                    completion("Chứng chỉ của PC không khớp. Hãy thử lại trong mạng nhà.")
                    return
                }
                c.token = r.token
                c.certPin = client.seenPin
                c.pcName = r.name
                if let mac = r.mac, !mac.isEmpty { c.mac = mac }
                if let p = r.port { c.port = p }
                if let ip = r.ip, c.broadcast == "255.255.255.255", let b = Self.guessBroadcast(ip) { c.broadcast = b }
                // router address = the usual .1 gateway (used for "Nhờ router"; iPhone apps can't broadcast)
                if c.sshHost.isEmpty, let ip = r.ip { let p = ip.split(separator: "."); if p.count == 4 { c.sshHost = "\(p[0]).\(p[1]).\(p[2]).1" } }
                save(c)
                completion(nil)
            } catch {
                completion(error.localizedDescription)
            }
        }
    }

    private static func guessBroadcast(_ ip: String) -> String? {
        let p = ip.split(separator: ".")
        guard p.count == 4 else { return nil }
        return "\(p[0]).\(p[1]).\(p[2]).255"
    }

    func unpair() {
        var c = config
        c.token = ""; c.certPin = ""
        save(c)
        state = .notPaired
    }

    func show(_ s: String) {
        toast = s
        Task { try? await Task.sleep(nanoseconds: 3_500_000_000); if toast == s { toast = nil } }
    }

    private func reloadWidgets() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    private func deviceName() -> String {
        #if os(iOS)
        return "Stark Smart (iPhone)"
        #else
        return "Stark Smart (Mac)"
        #endif
    }
}
