import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Wake-on-LAN: 6×0xFF followed by the MAC address 16 times, sent over UDP.
enum Wake {
    static func magicPacket(mac: String) -> [UInt8]? {
        let hex = mac.replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "")
        guard hex.count == 12 else { return nil }
        var bytes: [UInt8] = []
        var i = hex.startIndex
        while i < hex.endIndex {
            let j = hex.index(i, offsetBy: 2)
            guard let b = UInt8(hex[i..<j], radix: 16) else { return nil }
            bytes.append(b); i = j
        }
        return [UInt8](repeating: 0xFF, count: 6) + Array([[UInt8]](repeating: bytes, count: 16).joined())
    }

    /// Tries every way that is set up: broadcast + straight to the PC (only work inside the home network),
    /// the router over SSH (also from outside through WireGuard), and an address + port if given.
    /// Returns a hint when nothing could be confirmed; throws when every way failed.
    @discardableResult
    static func send(_ cfg: Config = Store.config) async throws -> String? {
        guard let pkt = magicPacket(mac: cfg.mac) else { throw AgentError(code: 0, message: L("Chưa có địa chỉ MAC của PC (ghép nối lại hoặc nhập trong Cài đặt)")) }
        var sent = false
        var errors: [String] = []
        let bcast = cfg.broadcast.isEmpty ? "255.255.255.255" : cfg.broadcast
        do { try sendUDP(pkt, host: bcast, port: 9, broadcast: true); sent = true } catch { errors.append(error.localText) }
        try? sendUDP(pkt, host: bcast, port: 7, broadcast: true) // some network cards listen on 7
        if !cfg.host.isEmpty { // works while the router still remembers the PC (iPhone can't broadcast)
            if (try? sendUDP(pkt, host: cfg.host, port: 9, broadcast: false)) != nil { sent = true }
        }
        var sentRemote = false
        if !cfg.wakeHost.isEmpty {
            do { try sendUDP(pkt, host: cfg.wakeHost, port: UInt16(clamping: cfg.wakePort), broadcast: false); sent = true; sentRemote = true }
            catch { errors.append(error.localText) }
            // The name may still point to the old address: also send to the one the PC reported last.
            if HomeAddr.active == nil { await HomeAddr.refresh(token: cfg.token) }
            if let ip = HomeAddr.active ?? HomeAddr.known.first, (try? sendUDP(pkt, host: ip, port: UInt16(clamping: cfg.wakePort), broadcast: false)) != nil {
                sent = true; sentRemote = true
            }
        }
        // Sent to the public address + port: that is the way for routers without SSH / WireGuard. Don't nag about the router.
        if sentRemote && !cfg.routerReady { return nil }
        if cfg.routerReady {
            let cmd = cfg.sshCommand.replacingOccurrences(of: "{MAC}", with: cfg.mac.uppercased())
            let hasWG = !cfg.wgConf.isEmpty
            let order: [Bool] = hasWG ? (Net.Route.preferTunnel ? [true, false] : [false, true]) : [false]
            var lastError = ""
            for tunnel in order {
                do {
                    _ = try await Net.ssh(cfg, command: cmd, tunnel: tunnel, timeout: tunnel ? 15 : 3)
                    Net.Route.worked(tunnel: tunnel)
                    return nil // the router confirmed it: the most reliable way
                } catch {
                    lastError = error.localText
                }
            }
            let hint = hasWG
                ? L("Không vào được router (\(lastError)).")
                : L("Không vào được router. Ở ngoài nhà: nhập cấu hình WireGuard trong Cài đặt để bật từ mọi nơi.")
            if !sent { throw AgentError(code: 0, message: hint) }
            if sentRemote { return nil } // the public address + port got the packet anyway
            return L("Đã gửi lệnh trong mạng hiện tại. ") + hint
        }
        if !cfg.wgConf.isEmpty || cfg.wakeMethod == .routerSSH {
            let hint = L("Ở ngoài nhà: điền Địa chỉ (IP công cộng / DDNS) + port UDP 9 trong Cài đặt (router mở port UDP 9 về PC), hoặc thông tin đăng nhập router nếu router có SSH.")
            if !sent { throw AgentError(code: 0, message: hint) }
            return hint
        }
        if !sent { throw AgentError(code: 0, message: errors.first ?? L("Không gửi được lệnh bật")) }
        return nil
    }

    private static func sendUDP(_ data: [UInt8], host: String, port: UInt16, broadcast: Bool) throws {
        var hints = addrinfo(ai_flags: 0, ai_family: AF_INET, ai_socktype: SOCK_DGRAM, ai_protocol: IPPROTO_UDP,
                             ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &res) == 0, let ai = res else {
            throw AgentError(code: 0, message: L("Không tìm thấy địa chỉ \(host)"))
        }
        defer { freeaddrinfo(res) }
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { throw AgentError(code: 0, message: L("Không mở được kết nối UDP")) }
        defer { close(fd) }
        if broadcast {
            var on: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size))
        }
        let sent = data.withUnsafeBytes { buf in
            sendto(fd, buf.baseAddress, buf.count, 0, ai.pointee.ai_addr, ai.pointee.ai_addrlen)
        }
        if sent < 0 {
            let e = errno
            #if os(iOS)
            if broadcast { throw AgentError(code: Int(e), message: L("iPhone không cho gửi broadcast. Dùng cách \"Qua địa chỉ + port\".")) }
            #endif
            throw AgentError(code: Int(e), message: L("Gửi lệnh bật thất bại (lỗi \(e))"))
        }
    }
}
