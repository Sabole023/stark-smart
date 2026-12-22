#if os(macOS)
import AppKit
import SwiftUI

/// Self-update for the Mac app: checks the latest GitHub release, downloads StarkSmart-Mac.zip,
/// swaps the app bundle and relaunches.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()
    @Published var latest: String?
    @Published var status: String?
    @Published var busy = false
    @Published var notes: String?          // first line of the release notes ("có gì mới")
    private var loop: Task<Void, Never>?
    private var wakeObs: NSObjectProtocol?

    let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    var auto: Bool {
        get { UserDefaults.standard.object(forKey: "update.auto") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "update.auto"); objectWillChange.send() }
    }

    /// Check shortly after launch, then every 3 hours and each time the Mac wakes up.
    func start() {
        guard loop == nil else { return }
        announceInstalled()
        loop = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20 * 1_000_000_000)
            while !Task.isCancelled {
                guard let self else { return }
                await self.check(install: self.auto)
                try? await Task.sleep(nanoseconds: 3 * 3600 * 1_000_000_000)
            }
        }
        wakeObs = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 15 * 1_000_000_000) // let the network come back
                guard let self else { return }
                await self.check(install: self.auto)
            }
        }
    }

    /// After an update (automatic or by hand) the new version says hello once, with what's new.
    private func announceInstalled() {
        let d = UserDefaults.standard
        let last = d.string(forKey: "update.lastRun")
        d.set(current, forKey: "update.lastRun")
        // No record yet: first launch ever, or the first launch after updating from a version that didn't keep one.
        guard last.map({ Self.newer(current, than: $0) }) ?? Store.config.paired else { return }
        let what = d.string(forKey: "update.notes.\(current)")
        Notifier.post(.update, title: L("Đã cập nhật Stark Smart lên \(current) ✨"),
                      body: Self.readable(what).map { L("Có gì mới: \($0)") } ?? L("Bạn đang dùng bản mới nhất."))
    }

    static func newer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    func check(install: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            var req = URLRequest(url: URL(string: "https://api.github.com/repos/Sabole023/stark-smart/releases/latest")!)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.setValue("StarkSmart", forHTTPHeaderField: "User-Agent")
            let (data, _) = try await URLSession.shared.data(for: req)
            struct Asset: Decodable { let name: String; let browser_download_url: String }
            struct Rel: Decodable { let tag_name: String; let assets: [Asset]; let body: String? }
            let rel = try JSONDecoder().decode(Rel.self, from: data)
            let v = rel.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "v"))
            guard Self.newer(v, than: current),
                  let a = rel.assets.first(where: { $0.name == "StarkSmart-Mac.zip" }), let url = URL(string: a.browser_download_url) else {
                latest = nil
                notes = nil
                status = L("Đang dùng bản mới nhất (\(current))")
                return
            }
            let what = Self.headline(rel.body)
            notes = what
            if let what { UserDefaults.standard.set(what, forKey: "update.notes.\(v)") }
            // Tell once per version (auto-install tells after the restart instead).
            if !install && UserDefaults.standard.string(forKey: "update.notified") != v {
                UserDefaults.standard.set(v, forKey: "update.notified")
                Notifier.post(.update, title: L("Có Stark Smart \(v) 🎉"),
                              body: (Self.readable(what).map { L("Có gì mới: \($0)\n") } ?? "") + L("Mở app → bấm \"Cập nhật\" ở đầu màn hình."))
            }
            latest = v
            status = L("Có bản mới \(v)")
            if install { try await self.install(url, version: v) }
        } catch {
            status = L("Không kiểm tra được cập nhật: \(error.localText)")
        }
    }

    /// First line of the release notes (the commit message), without the "Mac:" prefix.
    static func headline(_ body: String?) -> String? {
        guard var line = body?.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty }) else { return nil }
        for p in ["Mac + PC:", "Mac:", "PC:"] where line.hasPrefix(p) { line = String(line.dropFirst(p.count)).trimmingCharacters(in: .whitespaces) }
        if let cut = line.range(of: " (") { line = String(line[..<cut.lowerBound]) } // drop technical notes in brackets
        guard !line.isEmpty else { return nil }
        return line.prefix(1).uppercased() + line.dropFirst()
    }

    /// Release notes are written in Vietnamese only: leave them out in the other languages.
    static func readable(_ notes: String?) -> String? { Lang.current == .vi ? notes : nil }

    func installNow() { Task { await check(install: true) } }

    private func install(_ url: URL, version: String) async throws {
        let app = Bundle.main.bundleURL
        let parent = app.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parent.path) else {
            status = L("Có bản mới \(version) nhưng không ghi được vào \(parent.path). Tải tay ở trang GitHub.")
            return
        }
        status = L("Đang tải bản \(version)…")
        let (tmp, _) = try await URLSession.shared.download(from: url)
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("starksmart-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let zip = work.appendingPathComponent("update.zip")
        try FileManager.default.moveItem(at: tmp, to: zip)
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])
        guard let newApp = try FileManager.default.contentsOfDirectory(at: work, includingPropertiesForKeys: nil)
            .first(where: { $0.pathExtension == "app" }) else { throw AgentError(code: 0, message: L("Gói cập nhật không có app")) }
        status = L("Đang cài bản \(version)…")
        // Wait for this app to quit, swap the bundle, relaunch.
        let pid = ProcessInfo.processInfo.processIdentifier
        let q = { (p: String) in "'" + p.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let script = """
        while kill -0 \(pid) 2>/dev/null; do sleep 0.3; done
        rm -rf \(q(app.path)) && mv \(q(newApp.path)) \(q(app.path))
        xattr -dr com.apple.quarantine \(q(app.path)) 2>/dev/null
        open \(q(app.path))
        rm -rf \(q(work.path))
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script]
        try p.run()
        NSApplication.shared.terminate(nil)
    }

    private func run(_ exe: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 { throw AgentError(code: 0, message: L("Giải nén bản cập nhật bị lỗi")) }
    }
}

/// "Có bản mới" banner at the top of the main window.
struct UpdateBanner: View {
    @ObservedObject var up = Updater.shared
    var body: some View {
        if let v = up.latest {
            HStack(spacing: 10) {
                Image(systemName: "sparkles").font(.title3).foregroundStyle(Brand.action)
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("Có Stark Smart \(v)")).font(.callout.weight(.semibold))
                    Text(up.busy ? (up.status ?? L("Đang cập nhật…")) : (Updater.readable(up.notes) ?? L("Bản mới đã sẵn sàng")))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 4)
                Button(up.busy ? L("Đang cài…") : L("Cập nhật")) { up.installNow() }
                    .glassButton(prominent: true)
                    .disabled(up.busy)
            }
            .padding(12)
            .glassSurface(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

struct UpdateSection: View {
    @ObservedObject var up = Updater.shared
    @EnvironmentObject var model: AppModel
    var body: some View {
        Section {
            LabeledContent(L("Phiên bản"), value: up.current)
            Toggle(L("Tự động cập nhật"), isOn: Binding(get: { up.auto }, set: { up.auto = $0 }))
            HStack {
                Button(up.busy ? L("Đang kiểm tra…") : (up.latest != nil ? L("Cập nhật lên \(up.latest!)") : L("Kiểm tra cập nhật"))) {
                    Task { await up.check(install: up.latest != nil) }
                }
                .disabled(up.busy)
                if let s = up.status { Text(s).font(.caption).foregroundStyle(.secondary) }
            }
            LabeledContent(L("Chương trình trên PC"), value: model.status?.version ?? L("PC đang tắt"))
            HStack {
                Button(model.agentUpdating ? L("Đang cập nhật PC…") : L("Cập nhật PC")) {
                    Task { await model.updateAgentIfNeeded(force: true) }
                }
                .disabled(model.agentUpdating || model.status == nil)
                if let s = model.agentUpdateMsg { Text(s).font(.caption).foregroundStyle(.secondary) }
            }
        } header: {
            TipTitle(title: L("Cập nhật"), tip: L("App tự kiểm tra bản mới trên GitHub mỗi 3 giờ; bật tự động thì tự tải, cài và mở lại (vài giây). Chương trình trên PC cũng được app tự cập nhật mỗi khi PC bật (kể cả khi ở ngoài, nếu đã bật Điều khiển qua internet)."))
        }
    }
}
#endif
