import Foundation

/// Settings shared by the app, its widget and the Mac menu bar.
/// iPhone: an App Group (SideStore renames groups and lists the real one in Info.plist → ALTAppGroups).
/// Mac: the app's own preferences; the sandboxed widget reads them through a read-only exception.
enum Shared {
    static let defaults: UserDefaults = {
        #if os(iOS)
        let alt = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String]
        let id = alt?.first ?? "group.vn.stark.smart"
        return UserDefaults(suiteName: id) ?? .standard
        #else
        if Bundle.main.bundleIdentifier == "vn.stark.smart.mac" { return .standard }
        return UserDefaults(suiteName: "vn.stark.smart.mac") ?? .standard
        #endif
    }()
}

/// How to send the Wake-on-LAN "magic packet".
enum WakeMethod: String, Codable, CaseIterable, Identifiable {
    case lanBroadcast   // same network as the PC (works on Mac; iPhone needs Apple's multicast permission)
    case udpHost        // to an address/port that forwards to the PC (public IP / DDNS / router)
    var id: String { rawValue }
    var title: String {
        switch self {
        case .lanBroadcast: return "Trong mạng nhà (broadcast)"
        case .udpHost: return "Qua địa chỉ + port (từ xa)"
        }
    }
}

struct Config: Codable, Equatable {
    var host = ""            // PC address for the agent (LAN IP or DDNS)
    var port = 8765
    var token = ""
    var certPin = ""         // SHA-256 of the agent's TLS certificate (hex)
    var pcName = "PC"
    var mac = ""             // PC network card MAC, AA:BB:CC:DD:EE:FF
    var wakeMethod: WakeMethod = .lanBroadcast
    var broadcast = "255.255.255.255"
    var wakeHost = ""        // for .udpHost
    var wakePort = 9
    var paired: Bool { !token.isEmpty && !host.isEmpty }
}

/// Last thing we learned about the PC (for widgets and quick launch).
struct LastSeen: Codable {
    var on: Bool
    var at: Date
    var sessionStart: Int64 = 0
}

enum Store {
    private static let cfgKey = "config"
    private static let seenKey = "lastSeen"

    static var config: Config {
        get {
            guard let d = Shared.defaults.data(forKey: cfgKey), let c = try? JSONDecoder().decode(Config.self, from: d) else { return Config() }
            return c
        }
        set { Shared.defaults.set(try? JSONEncoder().encode(newValue), forKey: cfgKey) }
    }

    static var lastSeen: LastSeen? {
        get {
            guard let d = Shared.defaults.data(forKey: seenKey) else { return nil }
            return try? JSONDecoder().decode(LastSeen.self, from: d)
        }
        set { Shared.defaults.set(try? JSONEncoder().encode(newValue), forKey: seenKey) }
    }
}
