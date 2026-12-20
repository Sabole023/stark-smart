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

    /// Sends the packet; throws a readable message on failure.
    static func send(_ cfg: Config = Store.config) throws {
        guard let pkt = magicPacket(mac: cfg.mac) else { throw AgentError(code: 0, message: "Chưa có địa chỉ MAC của PC (ghép nối lại hoặc nhập trong Cài đặt)") }
        switch cfg.wakeMethod {
        case .lanBroadcast:
            try sendUDP(pkt, host: cfg.broadcast.isEmpty ? "255.255.255.255" : cfg.broadcast, port: 9, broadcast: true)
            // a second copy to port 7 helps some network cards
            try? sendUDP(pkt, host: cfg.broadcast.isEmpty ? "255.255.255.255" : cfg.broadcast, port: 7, broadcast: true)
        case .udpHost:
            guard !cfg.wakeHost.isEmpty else { throw AgentError(code: 0, message: "Chưa nhập địa chỉ bật máy từ xa") }
            try sendUDP(pkt, host: cfg.wakeHost, port: UInt16(clamping: cfg.wakePort), broadcast: false)
        }
    }

    private static func sendUDP(_ data: [UInt8], host: String, port: UInt16, broadcast: Bool) throws {
        var hints = addrinfo(ai_flags: 0, ai_family: AF_INET, ai_socktype: SOCK_DGRAM, ai_protocol: IPPROTO_UDP,
                             ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &res) == 0, let ai = res else {
            throw AgentError(code: 0, message: "Không tìm thấy địa chỉ \(host)")
        }
        defer { freeaddrinfo(res) }
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { throw AgentError(code: 0, message: "Không mở được kết nối UDP") }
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
            if broadcast { throw AgentError(code: Int(e), message: "iPhone không cho gửi broadcast. Dùng cách \"Qua địa chỉ + port\".") }
            #endif
            throw AgentError(code: Int(e), message: "Gửi lệnh bật thất bại (lỗi \(e))")
        }
    }
}
