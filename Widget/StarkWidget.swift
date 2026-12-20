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
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> PCEntry {
        PCEntry(date: .now, paired: true, on: false, name: "PC", checkedAt: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (PCEntry) -> Void) {
        completion(current())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PCEntry>) -> Void) {
        Task {
            _ = await PC.status(timeout: 3) // refresh "last seen" when the system lets the widget run
            completion(Timeline(entries: [current()], policy: .after(.now.addingTimeInterval(15 * 60))))
        }
    }

    private func current() -> PCEntry {
        let c = Store.config
        let seen = Store.lastSeen
        return PCEntry(date: .now, paired: c.paired, on: seen?.on ?? false, name: c.pcName, checkedAt: seen?.at)
    }
}

#if canImport(AppIntents)
/// One-tap "Bật PC" right on the widget (iOS 17+, macOS 14+).
@available(iOS 17.0, macOS 14.0, *)
struct WakePCIntent: AppIntent {
    static var title: LocalizedStringResource = "Bật PC"
    static var description = IntentDescription("Gửi lệnh Wake-on-LAN tới PC.")

    func perform() async throws -> some IntentResult {
        try await PC.wake()
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
#endif

struct StarkWidgetView: View {
    var entry: PCEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Circle().fill(entry.on ? Color.green : Color.gray).frame(width: 10, height: 10)
                Text(entry.name).font(.headline).lineLimit(1)
            }
            Text(!entry.paired ? "Mở app để ghép nối" : entry.on ? "Đang bật" : "Đang tắt / ngủ")
                .font(.subheadline).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            wakeButton
            if let t = entry.checkedAt {
                Text("Kiểm tra \(t.formatted(date: .omitted, time: .shortened))").font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .modifier(WidgetBackground())
    }

    @ViewBuilder private var wakeButton: some View {
        #if canImport(AppIntents)
        if #available(iOS 17.0, macOS 14.0, *) {
            Button(intent: WakePCIntent()) {
                Label("Bật PC", systemImage: "power").frame(maxWidth: .infinity)
            }
            .tint(.green)
        } else {
            legacyButton
        }
        #else
        legacyButton
        #endif
    }

    private var legacyButton: some View {
        // iOS 16 widgets can't run code: open the app, which sends the wake packet.
        Link(destination: URL(string: "starksmart://wake")!) {
            Label("Bật PC", systemImage: "power").font(.callout.bold()).frame(maxWidth: .infinity).padding(.vertical, 6)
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
            .description("Xem PC bật hay tắt và bật PC bằng một chạm.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
