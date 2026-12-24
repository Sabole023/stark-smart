import Foundation
import SwiftUI
import CryptoKit
#if os(macOS)
import AppKit
#endif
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
    /// Sáng / Tối / Theo hệ thống (footer switch).
    @Published var appearance: Appearance = Appearance(rawValue: UserDefaults.standard.string(forKey: "ui.appearance") ?? "") ?? .system {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "ui.appearance") }
    }
    /// Show the menu bar icon.
    @Published var showMenuBar: Bool = UserDefaults.standard.object(forKey: "ui.menubar") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showMenuBar, forKey: "ui.menubar") }
    }
    /// Keep the main window above other windows (pin button).
    @Published var pinned: Bool = UserDefaults.standard.bool(forKey: "ui.pinned") {
        didSet { if pinned != oldValue { UserDefaults.standard.set(pinned, forKey: "ui.pinned"); applyPin() } }
    }
    // PC program updates
    @Published var agentLatest: String?
    @Published var agentUpdateMsg: String?
    @Published var agentUpdating = false
    private var agentChecked = Date.distantPast

    private var ddnsSent: String?

    // Language
    @Published var language = Lang.current
    var languageJustChanged = false

    func setLanguage(_ l: Lang) {
        guard l != Lang.current else { return }
        Lang.set(l)
        agentUpdateMsg = nil
        calendarError = nil
        #if os(macOS)
        Updater.shared.status = nil // written in the old language
        #endif
        languageJustChanged = true
        language = l
        WidgetCenter.shared.reloadAllTimelines()
    }

    // AutoBro
    @Published var auto = AutoBroSettings.current
    @Published var autoStatus: AutoStatus?
    @Published var autoSynced = false
    @Published var calendarError: String?
    @Published var calendarVersion = 0
    @Published var reports: [AutoReport] = AppModel.cachedReports()
    private var wakeWatch: Task<Void, Never>?
    private var lastAutoFetch = Date.distantPast
    #if os(macOS)
    private var napGuard: NSObjectProtocol?
    #endif

    private var loop: Task<Void, Never>?
    private var fastUntil = Date.distantPast

    init() {
        Lang.settle()
        Net.PathWatch.shared.onChange = { [weak self] in
            // Wi-Fi ⇄ 4G etc.: re-check right away through whichever way works now.
            self?.refreshNow()
        }
        Net.PathWatch.shared.start()
        state = config.paired ? .checking : .notPaired
        applyTheme()
        startWakeWatch()
        Task { await refreshCalendar(force: true) }
    }

    // MARK: AutoBro

    func setAuto(_ s: AutoBroSettings) {
        auto = s
        AutoBroSettings.current = s
        autoSynced = false
        updateNapGuard()
        Task { await pushPlan() }
    }

    var upcoming: [AutoEvent] { _ = calendarVersion; return ShopeeHunt.events(auto, days: 40) }

    func refreshCalendar(force: Bool) async {
        let r = await SaleCalendar.refresh(force: force)
        calendarError = r.error
        calendarVersion += 1
        // New sale days/hours: the PC needs the new slots (its wake timers + Claude's "is there a slot?").
        if force || r.changed { autoSynced = false; await pushPlan() }
    }

    /// Send the planned slots to the PC (it sets its own wake timers from them).
    func pushPlan() async {
        guard config.paired, case .on = state else { return }
        do {
            try await AgentClient(config).autoPlan(ShopeeHunt.plan(auto))
            autoSynced = true
            Shared.defaults.set(SaleCalendar.ymd(Date()), forKey: "autobro.pushedDay")
        } catch {
            autoSynced = false
        }
    }

    func refreshAuto() async {
        guard config.paired, case .on = state else { return }
        lastAutoFetch = Date()
        let client = AgentClient(config)
        autoStatus = try? await client.autoStatus()
        if let r = try? await client.reports() { mergeReports(r) }
    }

    func setNoPassword(_ on: Bool) {
        Task {
            do { try await AgentClient(config).autoSettings(noPasswordOnWake: on); show(on ? L("PC thức dậy sẽ vào thẳng Windows") : L("PC sẽ hỏi mật khẩu khi thức dậy")) }
            catch { show(error.localText) }
            await refreshAuto()
        }
    }

    func launchOnPC(_ app: String) {
        Task {
            do { try await AgentClient(config).autoLaunch(app); show(L("Đã mở \(app == "chrome" ? "Chrome" : "Claude") trên PC")) }
            catch { show(error.localText) }
        }
    }

    private static func cachedReports() -> [AutoReport] {
        guard let d = Shared.defaults.data(forKey: "autobro.reports"), let r = try? JSONDecoder().decode([AutoReport].self, from: d) else { return [] }
        return r
    }

    private func mergeReports(_ new: [AutoReport]) {
        let known = Set(reports.map(\.id))
        let recent = Date().timeIntervalSince1970 - 3 * 3600
        for r in new where !known.contains(r.id) && TimeInterval(r.time) > recent {
            let saved = (r.items ?? []).filter { $0.status == "ok" }.count
            Notifier.post(.hunt, title: "AutoBro: \(r.task)",
                          body: saved > 0 ? L("Đã lưu \(saved) mã. \(r.message)") : r.message)
        }
        var byID: [String: AutoReport] = [:]
        for r in reports + new { byID[r.id] = r }
        reports = Array(byID.values.sorted { $0.time > $1.time }.prefix(300))
        Shared.defaults.set(try? JSONEncoder().encode(reports), forKey: "autobro.reports")
    }

    /// This Mac's part of AutoBro: ~15 and ~9 minutes before each slot, if the PC doesn't answer, send Wake-on-LAN
    /// (works from anywhere when the router forwards the UDP port).
    private func startWakeWatch() {
        wakeWatch?.cancel()
        updateNapGuard()
        wakeWatch = Task { [weak self] in
            while !Task.isCancelled {
                await self?.wakeTick()
                try? await Task.sleep(nanoseconds: 20 * 1_000_000_000)
            }
        }
    }

    private func wakeTick() async {
        guard auto.enabled, auto.macWakes, config.paired else { return }
        let now = Date()
        var fired = Set(Shared.defaults.stringArray(forKey: "autobro.fired") ?? [])
        let events = ShopeeHunt.events(auto, days: 1, now: now.addingTimeInterval(-30 * 60))
        for e in events {
            for lead in e.macLeads {
                let t = e.date.addingTimeInterval(TimeInterval(-lead * 60))
                let key = "\(e.at)-\(lead)"
                guard now >= t, now < t.addingTimeInterval(5 * 60), !fired.contains(key) else { continue }
                fired.insert(key)
                Shared.defaults.set(Array(fired.suffix(60)), forKey: "autobro.fired")
                if await PC.status(timeout: 4) == nil {
                    do {
                        try await PC.wake()
                        autoSynced = false // send the newest plan as soon as the PC answers
                        state = .starting(Date())
                        show(L("AutoBro: đã bật PC cho \(Lang.label(e.label))"))
                        start()
                    } catch {
                        show(L("AutoBro không bật được PC: \(error.localText)"))
                    }
                }
            }
        }
        // a few calendar checks a day (sáng ≤9h, trưa ≥13h, chiều ≥16h); a changed calendar is pushed to the PC
        await refreshCalendar(force: false)
        // the day changed: re-send the plan once a day
        if Shared.defaults.string(forKey: "autobro.pushedDay") != SaleCalendar.ymd(now) {
            await pushPlan()
        }
    }

    /// Keep macOS from napping the app's timers while AutoBro relies on this Mac (the Mac may still sleep).
    private func updateNapGuard() {
        #if os(macOS)
        if auto.enabled && auto.macWakes {
            if napGuard == nil {
                napGuard = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep],
                                                                 reason: L("AutoBro: bật PC trước giờ săn mã"))
            }
        } else if let g = napGuard {
            ProcessInfo.processInfo.endActivity(g)
            napGuard = nil
        }
        #endif
    }

    /// Re-pick the mascot (auto by date, or the user's choice) and update the Dock icon.
    func applyTheme() {
        occasion = ThemeStore.current // the Dock icon is now the app logo (no more seasonal cats)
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
        guard config.paired else { if state != .notPaired { state = .notPaired }; return }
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
            if auto.enabled && !autoSynced { await pushPlan() }
            let ddns = HomeAddr.name(of: config)
            if ddnsSent != ddns, st.ddnsOk != nil || st.publicIp != nil, (try? await AgentClient(config).watchDdns(ddns)) != nil { ddnsSent = ddns }
            if Date().timeIntervalSince(agentChecked) > 6 * 3600 { await updateAgentIfNeeded(installed: st.version, force: false) }
            if Date().timeIntervalSince(lastAutoFetch) > 600 { await refreshAuto() }
        } else if case .starting = state {
            // keep "starting" until the PC answers or 2 minutes pass
        } else {
            state = .off
        }
        if Self.kind(before) != Self.kind(state) {
            reloadWidgets()
            notifyPower(from: before, to: state)
        }
    }

    private func notifyPower(from a: PCState, to b: PCState) {
        let name = config.pcName
        switch (a, b) {
        case (.off, .on), (.starting, .on):
            Notifier.post(.power, title: L("\(name) đã bật"), body: L("PC vừa lên và sẵn sàng điều khiển."))
        case (.on, .off):
            Notifier.post(.power, title: L("\(name) đã tắt"), body: L("PC vừa tắt hoặc đi ngủ."))
        default: break
        }
    }

    /// Pin: float the main window above others.
    func applyPin() {
        #if os(macOS)
        for w in NSApp.windows where w.isVisible && w.canBecomeMain && !(w.className.contains("MenuBarExtra")) {
            w.level = pinned ? .floating : .normal
        }
        #endif
    }

    private static func kind(_ s: PCState) -> Int {
        switch s { case .notPaired: 0; case .checking: 1; case .on: 2; case .off: 3; case .starting: 4 }
    }

    func wake() {
        busy = L("Đang gửi lệnh bật…")
        Task {
            defer { busy = nil }
            do {
                let hint = try await PC.wake()
                state = .starting(Date())
                show(hint ?? L("Đã gửi lệnh bật. Windows thường mất 15–40 giây để lên."))
                start()
            } catch {
                show(error.localText)
            }
        }
    }

    func power(_ action: String) {
        busy = L("Đang gửi lệnh…")
        Task {
            defer { busy = nil }
            do {
                try await PC.power(action)
                state = action == "restart" ? .starting(Date()) : .off
                fastUntil = Date().addingTimeInterval(60)
                show(["sleep": L("Đã cho PC ngủ"), "shutdown": L("PC đang tắt"), "restart": L("PC đang khởi động lại")][action] ?? L("Đã gửi lệnh"))
                start()
            } catch {
                show(error.localText)
            }
        }
    }

    func answerPending(_ op: String) {
        Task {
            do { try await AgentClient(config).pending(op); show(op == "cancel" ? L("Giữ PC bật lần này") : op == "now" ? L("PC sẽ ngủ ngay") : L("Đã hoãn 15 phút")) }
            catch { show(error.localText) }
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
                    completion(L("Chứng chỉ của PC không khớp. Hãy thử lại trong mạng nhà."))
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
                completion(error.localText)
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
        HomeAddr.forget()
        ddnsSent = nil
        save(c)
        state = .notPaired
    }

    /// Keep the PC program as new as this app: compare with the latest release's pcagent.json, then send pcagent.exe
    /// to the PC (it checks the SHA-256, swaps itself and restarts). Runs automatically when the PC is on, every ~6 hours.
    func updateAgentIfNeeded(installed: String? = nil, force: Bool) async {
        guard !agentUpdating, config.paired, force || !Self.nearHunt() else { return }
        agentChecked = Date()
        agentUpdating = true
        defer { agentUpdating = false }
        do {
            guard let current = installed ?? status?.version else { agentUpdateMsg = L("PC đang tắt"); return }
            var req = URLRequest(url: URL(string: "https://api.github.com/repos/Sabole023/stark-smart/releases/latest")!)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.setValue("StarkSmart", forHTTPHeaderField: "User-Agent")
            let (data, _) = try await URLSession.shared.data(for: req)
            struct Asset: Decodable { let name: String; let browser_download_url: String }
            struct Rel: Decodable { let assets: [Asset] }
            let rel = try JSONDecoder().decode(Rel.self, from: data)
            guard let infoURL = rel.assets.first(where: { $0.name == "pcagent.json" }).flatMap({ URL(string: $0.browser_download_url) }),
                  let exeURL = rel.assets.first(where: { $0.name == "pcagent.exe" }).flatMap({ URL(string: $0.browser_download_url) }) else {
                agentUpdateMsg = L("Chương trình trên PC: \(current)"); return
            }
            struct Info: Decodable { let version: String; let sha256: String }
            let info = try JSONDecoder().decode(Info.self, from: try await URLSession.shared.data(from: infoURL).0)
            agentLatest = info.version
            guard Self.newer(info.version, than: current) else {
                agentUpdateMsg = L("Chương trình trên PC: \(current) (mới nhất)"); return
            }
            agentUpdateMsg = L("Đang tải bản PC \(info.version)…")
            let exe = try await URLSession.shared.data(from: exeURL).0
            let sum = SHA256.hash(data: exe).map { String(format: "%02x", $0) }.joined()
            guard sum == info.sha256.lowercased() else { agentUpdateMsg = L("Bản PC tải về bị lỗi (mã kiểm tra không khớp), sẽ thử lại sau"); return }
            agentUpdateMsg = L("Đang gửi bản \(info.version) sang PC…")
            try await AgentClient(config).updateAgent(exe, sha256: sum)
            agentUpdateMsg = L("Đã cập nhật chương trình trên PC lên \(info.version) ✓ (PC tự khởi động lại chương trình)")
            show(L("Đã cập nhật chương trình trên PC lên \(info.version)"))
            Notifier.post(.update, title: L("Đã cập nhật chương trình trên PC"), body: L("\(config.pcName) đang chạy Stark Smart cho PC bản \(info.version)."))
            autoSynced = false // the restarted program gets the plan again
        } catch {
            agentUpdateMsg = L("Chưa cập nhật được PC: \(error.localText)")
            if force { show(agentUpdateMsg ?? "") }
        }
    }

    /// From 30 minutes before to 20 minutes after a hunting hour the PC program must not restart.
    static func nearHunt(_ now: Date = Date()) -> Bool {
        let c = Wallet.cal.dateComponents([.hour, .minute], from: now)
        let m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        return SaleCalendar.fixedHours.contains { (m - $0 * 60 + 30 + 1440) % 1440 <= 50 }
    }

    static func newer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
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
