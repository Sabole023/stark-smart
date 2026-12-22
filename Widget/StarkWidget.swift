import WidgetKit
import SwiftUI
#if canImport(AppIntents)
import AppIntents
#endif

struct PCEntry: TimelineEntry {
    let date: Date
    let paired: Bool
    let on: Bool
    let name: String
    let checkedAt: Date?
    var note: String? = nil      // "Đã gửi lệnh ngủ" … shown for a short while after a button
    var armed: String? = nil     // "restart" / "shutdown": waiting for the second tap
}

/// The widget's own little memory (its own container: on the Mac the app's settings are read-only here).
enum WidgetLocal {
    private static let d = UserDefaults.standard
    static let confirmWindow: TimeInterval = 10

    static var armed: (action: String, at: Date)? {
        get {
            guard let a = d.string(forKey: "w.armed"), let t = d.object(forKey: "w.armedAt") as? Date,
                  Date().timeIntervalSince(t) < confirmWindow else { return nil }
            return (a, t)
        }
        set { d.set(newValue?.action, forKey: "w.armed"); d.set(newValue?.at, forKey: "w.armedAt") }
    }

    /// Result of the last button press; makes the widget show "đang ngủ / khởi động lại" right away.
    static var action: (name: String, at: Date)? {
        get {
            guard let a = d.string(forKey: "w.action"), let t = d.object(forKey: "w.actionAt") as? Date,
                  Date().timeIntervalSince(t) < 120 else { return nil }
            return (a, t)
        }
        set { d.set(newValue?.name, forKey: "w.action"); d.set(newValue?.at, forKey: "w.actionAt") }
    }

    static var error: String? {
        get {
            guard let t = d.object(forKey: "w.errorAt") as? Date, Date().timeIntervalSince(t) < 60 else { return nil }
            return d.string(forKey: "w.error")
        }
        set { d.set(newValue, forKey: "w.error"); d.set(newValue == nil ? nil : Date(), forKey: "w.errorAt") }
    }

    static var seen: LastSeen? {
        get { d.data(forKey: "w.seen").flatMap { try? JSONDecoder().decode(LastSeen.self, from: $0) } }
        set { d.set(try? JSONEncoder().encode(newValue), forKey: "w.seen") }
    }
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> PCEntry {
        PCEntry(date: .now, paired: true, on: true, name: "PC", checkedAt: .now)
    }

    func getSnapshot(in context: Context, completion: @escaping (PCEntry) -> Void) {
        completion(current())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PCEntry>) -> Void) {
        Task {
            if Store.config.paired {
                // Ask the PC ourselves; on the Mac our copy of the app's settings can be stale.
                let st = try? await AgentClient(Store.config).status(timeout: 3)
                if st != nil || WidgetLocal.seen == nil || appSeenIsOlder() {
                    WidgetLocal.seen = LastSeen(on: st != nil, at: Date(), sessionStart: st?.sessionStart ?? 0)
                }
            }
            var entries = [current()]
            if let a = WidgetLocal.armed { // drop the "bấm lần nữa" state when the window closes
                var e = current(); e = PCEntry(date: a.at.addingTimeInterval(WidgetLocal.confirmWindow), paired: e.paired,
                                               on: e.on, name: e.name, checkedAt: e.checkedAt, note: e.note, armed: nil)
                entries.append(e)
            }
            // Refresh sooner right after a button, so the widget follows the PC going down / coming back.
            let soon = WidgetLocal.action != nil
            completion(Timeline(entries: entries, policy: .after(.now.addingTimeInterval(soon ? 30 : 10 * 60))))
        }
    }

    private func appSeenIsOlder() -> Bool {
        guard let mine = WidgetLocal.seen else { return true }
        return (appSeen()?.at ?? .distantPast) <= mine.at
    }

    private func appSeen() -> LastSeen? {
        #if os(macOS)
        CFPreferencesAppSynchronize("vn.stark.smart.mac" as CFString) // pick up what the app wrote since we started
        #endif
        return Store.lastSeen
    }

    /// Newest of: what the app saw, what this widget saw itself.
    private func current() -> PCEntry {
        let c = Store.config
        Lang.current = Lang.load()
        let app = appSeen(), mine = WidgetLocal.seen
        let seen = [app, mine].compactMap { $0 }.max(by: { $0.at < $1.at })
        var on = seen?.on ?? false
        var note: String? = WidgetLocal.error
        if let a = WidgetLocal.action {
            switch a.name {
            case "sleep": note = note ?? L("Đã cho PC ngủ"); if (seen?.at ?? .distantPast) < a.at.addingTimeInterval(20) { on = false }
            case "shutdown": note = note ?? L("Đang tắt PC…"); if (seen?.at ?? .distantPast) < a.at.addingTimeInterval(20) { on = false }
            case "restart": note = note ?? L("Đang khởi động lại…")
            case "wake": note = note ?? L("Đã gửi lệnh bật")
            default: break
            }
        }
        return PCEntry(date: .now, paired: c.paired, on: on, name: c.pcName, checkedAt: seen?.at,
                       note: note, armed: WidgetLocal.armed?.action)
    }
}

#if canImport(AppIntents)
/// One-tap "Bật PC" right on the widget (iOS 17+, macOS 14+).
@available(iOS 17.0, macOS 14.0, *)
struct WakePCIntent: AppIntent {
    static var title: LocalizedStringResource = "Bật PC"
    static var description = IntentDescription("Gửi lệnh Wake-on-LAN tới PC.")

    func perform() async throws -> some IntentResult {
        WidgetLocal.armed = nil
        do {
            try await PC.wake()
            WidgetLocal.error = nil
            WidgetLocal.action = ("wake", Date())
        } catch {
            WidgetLocal.error = error.localText
        }
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

/// Ngủ / Khởi động lại / Tắt from the widget. Khởi động lại and Tắt need a second tap within 10 seconds,
/// so a stray click can't take the PC down.
@available(iOS 17.0, macOS 14.0, *)
struct PowerPCIntent: AppIntent {
    static var title: LocalizedStringResource = "Điều khiển nguồn PC"
    static var description = IntentDescription("Cho PC ngủ, khởi động lại hoặc tắt.")

    @Parameter(title: "Lệnh") var action: String

    init() { action = "sleep" }
    init(_ action: String) { self.action = action }

    func perform() async throws -> some IntentResult {
        if action != "sleep" && WidgetLocal.armed?.action != action {
            WidgetLocal.armed = (action, Date())
            WidgetCenter.shared.reloadAllTimelines()
            return .result()
        }
        WidgetLocal.armed = nil
        do {
            try await AgentClient(Store.config).power(action)
            WidgetLocal.error = nil
            WidgetLocal.action = (action, Date())
            if action != "restart" { WidgetLocal.seen = LastSeen(on: false, at: Date()) }
        } catch {
            WidgetLocal.error = error.localText
        }
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
#endif

struct StarkWidgetView: View {
    var entry: PCEntry
    @Environment(\.widgetFamily) private var family

    private var stateText: String {
        if !entry.paired { return L("Mở app để ghép nối") }
        if let a = entry.armed { return a == "restart" ? L("Bấm lần nữa để khởi động lại") : L("Bấm lần nữa để tắt PC") }
        if let n = entry.note { return n }
        return entry.on ? L("Đang bật") : L("Đang tắt / ngủ")
    }

    var body: some View {
        Group {
            if family == .systemMedium { medium } else { small }
        }
        .modifier(WidgetBackground())
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle().fill(entry.on ? Color.green : Color.gray).frame(width: 9, height: 9)
                Text(entry.name).font(.headline).lineLimit(1)
            }
            Text(stateText).font(.caption).foregroundStyle(entry.armed != nil ? Color.orange : .secondary)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var checked: some View {
        Group {
            if let t = entry.checkedAt {
                Text(L("Kiểm tra \(Lang.date(t, .omitted, .shortened))")).font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }

    // Small: status + the buttons that make sense right now.
    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            Spacer(minLength: 0)
            if !entry.paired {
                EmptyView()
            } else if entry.on {
                HStack(spacing: 6) {
                    powerButton("sleep", L("Ngủ"), "moon.fill", .indigo, compact: true)
                    powerButton("restart", L("Khởi động lại"), "arrow.clockwise", .orange, compact: true)
                    powerButton("shutdown", L("Tắt"), "power", .red, compact: true)
                }
            } else {
                wakeButton(compact: false)
            }
            checked
        }
    }

    // Medium: status on the left, all four buttons on the right.
    private var medium: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                header
                Spacer(minLength: 0)
                checked
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if entry.paired {
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        wakeButton(compact: true)
                        powerButton("sleep", L("Ngủ"), "moon.fill", .indigo, compact: true)
                    }
                    HStack(spacing: 6) {
                        powerButton("restart", L("Khởi động lại"), "arrow.clockwise", .orange, compact: true)
                        powerButton("shutdown", L("Tắt"), "power", .red, compact: true)
                    }
                }
                .frame(maxWidth: 170)
            }
        }
    }

    @ViewBuilder private func powerButton(_ action: String, _ title: String, _ icon: String, _ tint: Color, compact: Bool) -> some View {
        #if canImport(AppIntents)
        if #available(iOS 17.0, macOS 14.0, *) {
            let armed = entry.armed == action
            Button(intent: PowerPCIntent(action)) {
                tile(armed ? L("Chắc chưa?") : title, armed ? "checkmark" : icon, compact: compact)
            }
            .buttonStyle(.plain)
            .background((armed ? Color.orange : tint).opacity(entry.on ? (armed ? 0.9 : 0.75) : 0.3), in: RoundedRectangle(cornerRadius: 10))
            .foregroundStyle(.white)
            .help(title)
        }
        #endif
    }

    @ViewBuilder private func wakeButton(compact: Bool) -> some View {
        #if canImport(AppIntents)
        if #available(iOS 17.0, macOS 14.0, *) {
            Button(intent: WakePCIntent()) { tile(L("Bật"), "power", compact: compact) }
                .buttonStyle(.plain)
                .background(Color.green.opacity(entry.on ? 0.3 : 0.85), in: RoundedRectangle(cornerRadius: 10))
                .foregroundStyle(.white)
                .help(L("Bật PC"))
        } else {
            legacyButton
        }
        #else
        legacyButton
        #endif
    }

    private func tile(_ title: String, _ icon: String, compact: Bool) -> some View {
        VStack(spacing: 2) {
            Image(systemName: icon).font(.system(size: compact ? 13 : 15, weight: .semibold))
            if family == .systemMedium || !compact {
                Text(title).font(.system(size: 10, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, minHeight: compact ? 34 : 38)
        .contentShape(Rectangle())
    }

    private var legacyButton: some View {
        // iOS 16 widgets can't run code: open the app, which sends the wake packet.
        Link(destination: URL(string: "starksmart://wake")!) {
            Label(L("Bật PC"), systemImage: "power").font(.callout.bold()).frame(maxWidth: .infinity).padding(.vertical, 6)
                .background(Color.green.opacity(0.85), in: Capsule()).foregroundStyle(.white)
        }
    }
}

struct WidgetBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, macOS 14.0, *) {
            content.containerBackground(.fill.tertiary, for: .widget)
        } else {
            content.padding()
        }
    }
}

@main
struct StarkWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "StarkSmartPC", provider: Provider()) { StarkWidgetView(entry: $0) }
            .configurationDisplayName("Stark Smart")
            .description(L("Xem PC bật hay tắt; bật, cho ngủ, khởi động lại hoặc tắt PC ngay trên màn hình."))
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
