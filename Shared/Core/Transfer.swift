import Foundation

/// Copy all settings (pairing, router login, WireGuard) from one device to another with a QR code.
enum Transfer {
    static let prefix = "STARKSMART1:"

    static func encode(_ c: Config) -> String? {
        guard let data = try? JSONEncoder().encode(c) else { return nil }
        return prefix + data.base64EncodedString()
    }

    static func decode(_ text: String) -> Config? {
        guard text.hasPrefix(prefix), let data = Data(base64Encoded: String(text.dropFirst(prefix.count))) else { return nil }
        return try? JSONDecoder().decode(Config.self, from: data)
    }
}
