import Foundation
import UserNotifications

/// macOS / iOS notifications (Cài đặt → Thông báo). Each kind can be turned off.
enum Notifier {
    enum Kind: String, CaseIterable {
        case power = "notify.power"     // PC turned on / off
        case hunt = "notify.hunt"       // AutoBro saved vouchers
        case update = "notify.update"   // a new app version

        var title: String {
            switch self {
            case .power: L("PC bật / tắt")
            case .hunt: L("Kết quả săn mã")
            case .update: L("Có bản cập nhật")
            }
        }
        var detail: String {
            switch self {
            case .power: L("Báo khi PC vừa bật lên hoặc vừa tắt / ngủ")
            case .hunt: L("Báo số mã AutoBro vừa lưu được")
            case .update: L("Báo khi có bản Stark Smart mới và khi đã cập nhật xong (app + PC)")
            }
        }
        var icon: String {
            switch self {
            case .power: "power"
            case .hunt: "tag.fill"
            case .update: "arrow.down.circle.fill"
            }
        }
    }

    /// Show notifications even while Stark Smart is the frontmost app (macOS/iOS hide them by default).
    static func setup() {
        UNUserNotificationCenter.current().delegate = Foreground.shared
        Task { // ask once, so update / PC notices can show up without visiting Cài đặt first
            let st = await UNUserNotificationCenter.current().notificationSettings()
            if st.authorizationStatus == .notDetermined { _ = await requestPermission() }
        }
    }

    private final class Foreground: NSObject, UNUserNotificationCenterDelegate {
        static let shared = Foreground()
        func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
            completionHandler([.banner, .list, .sound])
        }
    }

    static func isOn(_ k: Kind) -> Bool { UserDefaults.standard.object(forKey: k.rawValue) as? Bool ?? true }
    static func set(_ k: Kind, _ v: Bool) { UserDefaults.standard.set(v, forKey: k.rawValue) }

    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func allowed() async -> Bool {
        let s = await UNUserNotificationCenter.current().notificationSettings()
        return s.authorizationStatus == .authorized || s.authorizationStatus == .provisional
    }

    static func post(_ k: Kind, title: String, body: String) {
        guard isOn(k) else { return }
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }
}
