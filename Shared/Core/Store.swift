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
    case routerSSH      // ask the router to send it (ASUS/OpenWrt: ether-wake) – works from iPhone
    var id: String { rawValue }
    var title: String {
        switch self {
        case .lanBroadcast: return L("Trong mạng nhà (broadcast)")
        case .udpHost: return L("Qua địa chỉ + port (từ xa)")
        case .routerSSH: return L("Nhờ router (SSH)")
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
    var sshHost = ""         // for .routerSSH, e.g. 192.168.50.1
    var sshPort = 22
    var sshUser = ""
    var sshPassword = ""
    var sshCommand = "ether-wake -b -i br0 {MAC}"
    var remoteControl = false  // also reach the agent at wakeHost:remotePort (router forwards TCP) when away
    var remotePort = 8765
    var wgConf = ""          // WireGuard client file text: lets the app reach home from anywhere (in-app tunnel)
    var paired: Bool { !token.isEmpty && !host.isEmpty }

    /// Router address to use: the one typed in, else the usual x.x.x.1 of the PC's network.
    var routerHost: String {
        if !sshHost.isEmpty { return sshHost }
        let p = host.split(separator: ".")
        return p.count == 4 ? "\(p[0]).\(p[1]).\(p[2]).1" : ""
    }
    /// Public address of home (IP / DDNS) to reach the agent from outside, or nil.
    var remoteHost: String? { remoteControl && !wakeHost.isEmpty ? wakeHost : nil }

    var routerReady: Bool { !routerHost.isEmpty && !sshUser.isEmpty && !sshPassword.isEmpty }

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        var x = Config()
        x.host = (try? c.decode(String.self, forKey: .host)) ?? x.host
        x.port = (try? c.decode(Int.self, forKey: .port)) ?? x.port
        x.token = (try? c.decode(String.self, forKey: .token)) ?? x.token
        x.certPin = (try? c.decode(String.self, forKey: .certPin)) ?? x.certPin
        x.pcName = (try? c.decode(String.self, forKey: .pcName)) ?? x.pcName
        x.mac = (try? c.decode(String.self, forKey: .mac)) ?? x.mac
        x.wakeMethod = (try? c.decode(WakeMethod.self, forKey: .wakeMethod)) ?? x.wakeMethod
        x.broadcast = (try? c.decode(String.self, forKey: .broadcast)) ?? x.broadcast
        x.wakeHost = (try? c.decode(String.self, forKey: .wakeHost)) ?? x.wakeHost
        x.wakePort = (try? c.decode(Int.self, forKey: .wakePort)) ?? x.wakePort
        x.sshHost = (try? c.decode(String.self, forKey: .sshHost)) ?? x.sshHost
        x.sshPort = (try? c.decode(Int.self, forKey: .sshPort)) ?? x.sshPort
        x.sshUser = (try? c.decode(String.self, forKey: .sshUser)) ?? x.sshUser
        x.sshPassword = (try? c.decode(String.self, forKey: .sshPassword)) ?? x.sshPassword
        x.sshCommand = (try? c.decode(String.self, forKey: .sshCommand)) ?? x.sshCommand
        x.wgConf = (try? c.decode(String.self, forKey: .wgConf)) ?? x.wgConf
        x.remoteControl = (try? c.decode(Bool.self, forKey: .remoteControl)) ?? x.remoteControl
        x.remotePort = (try? c.decode(Int.self, forKey: .remotePort)) ?? x.remotePort
        self = x
    }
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
