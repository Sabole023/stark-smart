import Foundation
import Citadel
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
    static func send(_ cfg: Config = Store.config) async throws {
        guard let pkt = magicPacket(mac: cfg.mac) else { throw AgentError(code: 0, message: "Chưa có địa chỉ MAC của PC (ghép nối lại hoặc nhập trong Cài đặt)") }
        switch cfg.wakeMethod {
        case .lanBroadcast:
            let bcast = cfg.broadcast.isEmpty ? "255.255.255.255" : cfg.broadcast
            var lastError: Error?
            var sentOne = false
            do { try sendUDP(pkt, host: bcast, port: 9, broadcast: true); sentOne = true } catch { lastError = error }
            try? sendUDP(pkt, host: bcast, port: 7, broadcast: true) // some network cards listen on 7
            // Also straight to the PC's address: works when the router still remembers it (iPhone can't broadcast).
            if !cfg.host.isEmpty {
                do { try sendUDP(pkt, host: cfg.host, port: 9, broadcast: false); sentOne = true } catch { if lastError == nil { lastError = error } }
            }
            if !sentOne, let lastError { throw lastError }
        case .routerSSH:
            try await viaRouter(cfg)
        case .udpHost:
            guard !cfg.wakeHost.isEmpty else { throw AgentError(code: 0, message: "Chưa nhập địa chỉ bật máy từ xa") }
            try sendUDP(pkt, host: cfg.wakeHost, port: UInt16(clamping: cfg.wakePort), broadcast: false)
        }
    }

    /// Logs in to the router over SSH and runs its wake command (ASUS: ether-wake -b -i br0 MAC).
    static func viaRouter(_ cfg: Config) async throws {
        guard !cfg.sshHost.isEmpty, !cfg.sshUser.isEmpty else {
            throw AgentError(code: 0, message: "Chưa nhập router SSH (địa chỉ, tên đăng nhập) trong Cài đặt")
        }
        let cmd = cfg.sshCommand.replacingOccurrences(of: "{MAC}", with: cfg.mac.uppercased())
        do {
            let client = try await SSHClient.connect(
                host: cfg.sshHost,
                port: cfg.sshPort,
                authenticationMethod: .passwordBased(username: cfg.sshUser, password: cfg.sshPassword),
                hostKeyValidator: .acceptAnything(),
                reconnect: .never,
                algorithms: .all
            )
            _ = try? await client.executeCommand(cmd)
            try? await client.close()
        } catch {
            throw AgentError(code: 0, message: "Không vào được router qua SSH: \(error.localizedDescription). Kiểm tra router đã bật SSH (trong mạng nhà), tên và mật khẩu.")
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
