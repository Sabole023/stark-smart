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
            case .power: "PC bật / tắt"
            case .hunt: "Kết quả săn mã"
            case .update: "Có bản cập nhật"
            }
        }
        var detail: String {
            switch self {
            case .power: "Báo khi PC vừa bật lên hoặc vừa tắt / ngủ"
            case .hunt: "Báo số mã AutoBro vừa lưu được"
            case .update: "Báo khi có phiên bản Stark Smart mới"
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
