import Foundation
import CryptoKit
import Darwin

/// Backup for a DDNS name (or a typed-in public IP) that no longer leads home because the ISP changed the address.
/// The PC program (≥ 1.4.4) leaves its real public IP, encrypted with a key made from the pairing token, on an ntfy
/// topic only a paired app can find. A wrong address does no harm: the certificate pin / WireGuard key still has to match.
enum HomeAddr {
    private static let ipsKey = "home.ips", useKey = "home.use", untilKey = "home.useUntil", askedKey = "home.asked", wrongKey = "home.ddnsWrong"

    static func hmac(_ token: String, _ label: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data(label.utf8), using: SymmetricKey(data: Data(token.utf8))))
    }

    static func topic(_ token: String) -> String {
        "sl-" + String(hmac(token, "addr-topic").map { String(format: "%02x", $0) }.joined().prefix(40))
    }

    static func open(_ token: String, _ message: String) -> String? {
        struct M: Decodable { var ip: String }
        guard let raw = Data(base64Encoded: message), let box = try? AES.GCM.SealedBox(combined: raw),
              let plain = try? AES.GCM.open(box, using: SymmetricKey(data: hmac(token, "addr-key"))),
              let m = try? JSONDecoder().decode(M.self, from: plain), valid(m.ip) else { return nil }
        return m.ip
    }

    static func valid(_ ip: String) -> Bool {
        let p = ip.split(separator: ".", omittingEmptySubsequences: false)
        return p.count == 4 && p.allSatisfy { UInt8($0) != nil }
    }

    /// Newest first.
    static var known: [String] { (Shared.defaults.stringArray(forKey: ipsKey) ?? []).filter(valid) }

    static func note(_ ip: String?) {
        guard let ip, valid(ip), known.first != ip else { return }
        Shared.defaults.set(Array(([ip] + known.filter { $0 != ip }).prefix(3)), forKey: ipsKey)
    }

    /// Another PC was paired, or this one was unpaired.
    static func forget() {
        for k in [ipsKey, useKey, untilKey, askedKey, wrongKey] { Shared.defaults.removeObject(forKey: k) }
    }

    /// Address that worked in place of the configured one; used first for a while.
    static var active: String? {
        guard let until = Shared.defaults.object(forKey: untilKey) as? Date, until > Date() else { return nil }
        return Shared.defaults.string(forKey: useKey).flatMap { valid($0) ? $0 : nil }
    }

    static func use(_ ip: String?) {
        Shared.defaults.set(ip ?? "", forKey: useKey)
        Shared.defaults.set(ip == nil ? Date.distantPast : Date().addingTimeInterval(30 * 60), forKey: untilKey)
    }

    /// The configured name / address does not lead home any more (shown under the PC status).
    static var ddnsWrong: Bool {
        get { Shared.defaults.bool(forKey: wrongKey) }
        set { if newValue != ddnsWrong { Shared.defaults.set(newValue, forKey: wrongKey) } }
    }

    /// Ask ntfy for the address the PC posted last (at most once a minute).
    static func refresh(token: String) async {
        if let t = Shared.defaults.object(forKey: askedKey) as? Date, abs(t.timeIntervalSinceNow) < 60 { return }
        Shared.defaults.set(Date(), forKey: askedKey)
        guard !token.isEmpty, let url = URL(string: "https://ntfy.sh/\(topic(token))/json?poll=1&since=12h") else { return }
        guard let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)) else { return }
        struct Line: Decodable { var event: String; var message: String? }
        for l in data.split(separator: UInt8(ascii: "\n")) { // oldest → newest
            if let m = try? JSONDecoder().decode(Line.self, from: Data(l)), m.event == "message", let ip = open(token, m.message ?? "") { note(ip) }
        }
    }

    /// IPv4 addresses of a name (port allowed), looked up now.
    static func resolve(_ name: String) async -> [String] {
        let host = name.split(separator: ":").first.map(String.init) ?? ""
        guard !host.isEmpty else { return [] }
        return await Task.detached(priority: .utility) {
            var hints = addrinfo()
            hints.ai_family = AF_INET
            hints.ai_socktype = SOCK_STREAM
            var res: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(host, nil, &hints, &res) == 0 else { return [] }
            defer { freeaddrinfo(res) }
            var out: [String] = []
            var p = res
            while let cur = p {
                var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(cur.pointee.ai_addr, cur.pointee.ai_addrlen, &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 {
                    out.append(String(cString: buf))
                }
                p = cur.pointee.ai_next
            }
            return out
        }.value
    }

    /// WireGuard file text with the Endpoint's host replaced by `ip` (the port stays).
    static func replaceEndpoint(_ conf: String, with ip: String?) -> String {
        guard let ip else { return conf }
        return conf.components(separatedBy: "\n").map { line -> String in
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, parts[0].lowercased() == "endpoint", let colon = parts[1].lastIndex(of: ":") else { return line }
            return "Endpoint = \(ip)\(parts[1][colon...])"
        }.joined(separator: "\n")
    }

    /// The name the PC should watch: the address typed in, else the WireGuard endpoint.
    static func name(of cfg: Config) -> String {
        if !cfg.wakeHost.isEmpty { return cfg.wakeHost.trimmingCharacters(in: .whitespaces) }
        for line in cfg.wgConf.components(separatedBy: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0].lowercased() == "endpoint" { return parts[1] }
        }
        return ""
    }
}
