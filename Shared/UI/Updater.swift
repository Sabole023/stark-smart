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
    private var loop: Task<Void, Never>?

    let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    var auto: Bool {
        get { UserDefaults.standard.object(forKey: "update.auto") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "update.auto"); objectWillChange.send() }
    }

    /// Check shortly after launch, then every 6 hours.
    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20 * 1_000_000_000)
            while !Task.isCancelled {
                guard let self else { return }
                await self.check(install: self.auto)
                try? await Task.sleep(nanoseconds: 6 * 3600 * 1_000_000_000)
            }
        }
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
            struct Rel: Decodable { let tag_name: String; let assets: [Asset] }
            let rel = try JSONDecoder().decode(Rel.self, from: data)
            let v = rel.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "v"))
            guard Self.newer(v, than: current),
                  let a = rel.assets.first(where: { $0.name == "StarkSmart-Mac.zip" }), let url = URL(string: a.browser_download_url) else {
                latest = nil
                status = "Đang dùng bản mới nhất (\(current))"
                return
            }
            if latest != v && !install {
                Notifier.post(.update, title: "Có Stark Smart \(v)", body: "Mở Cài đặt → Phiên bản ứng dụng để cập nhật.")
            }
            latest = v
            status = "Có bản mới \(v)"
            if install { try await self.install(url, version: v) }
        } catch {
            status = "Không kiểm tra được cập nhật: \(error.localizedDescription)"
        }
    }

    private func install(_ url: URL, version: String) async throws {
        let app = Bundle.main.bundleURL
        let parent = app.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parent.path) else {
            status = "Có bản mới \(version) nhưng không ghi được vào \(parent.path). Tải tay ở trang GitHub."
            return
        }
        status = "Đang tải bản \(version)…"
        let (tmp, _) = try await URLSession.shared.download(from: url)
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("starksmart-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let zip = work.appendingPathComponent("update.zip")
        try FileManager.default.moveItem(at: tmp, to: zip)
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])
        guard let newApp = try FileManager.default.contentsOfDirectory(at: work, includingPropertiesForKeys: nil)
            .first(where: { $0.pathExtension == "app" }) else { throw AgentError(code: 0, message: "Gói cập nhật không có app") }
        status = "Đang cài bản \(version)…"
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
        if p.terminationStatus != 0 { throw AgentError(code: 0, message: "Giải nén bản cập nhật bị lỗi") }
    }
}

struct UpdateSection: View {
    @ObservedObject var up = Updater.shared
    @EnvironmentObject var model: AppModel
    var body: some View {
        Section {
            LabeledContent("Phiên bản", value: up.current)
            Toggle("Tự động cập nhật", isOn: Binding(get: { up.auto }, set: { up.auto = $0 }))
            HStack {
                Button(up.busy ? "Đang kiểm tra…" : (up.latest != nil ? "Cập nhật lên \(up.latest!)" : "Kiểm tra cập nhật")) {
                    Task { await up.check(install: up.latest != nil) }
                }
                .disabled(up.busy)
                if let s = up.status { Text(s).font(.caption).foregroundStyle(.secondary) }
            }
            LabeledContent("Chương trình trên PC", value: model.status?.version ?? "PC đang tắt")
            HStack {
                Button(model.agentUpdating ? "Đang cập nhật PC…" : "Cập nhật PC") {
                    Task { await model.updateAgentIfNeeded(force: true) }
                }
                .disabled(model.agentUpdating || model.status == nil)
                if let s = model.agentUpdateMsg { Text(s).font(.caption).foregroundStyle(.secondary) }
            }
        } header: {
            TipTitle(title: "Cập nhật", tip: "App tự kiểm tra bản mới trên GitHub mỗi 6 giờ; bật tự động thì tự tải, cài và mở lại (vài giây). Chương trình trên PC cũng được app tự cập nhật mỗi khi PC bật (kể cả khi ở ngoài, nếu đã bật Điều khiển qua internet).")
        }
    }
}
#endif
