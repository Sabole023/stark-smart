import Foundation
import CryptoKit

/// The few things both the app and the widget do.
enum PC {
    /// nil when the PC doesn't answer (off, asleep, or unreachable).
    static func status(timeout: TimeInterval = 4) async -> AgentStatus? {
        let cfg = Store.config
        guard cfg.paired else { return nil }
        let st = try? await AgentClient(cfg).status(timeout: timeout)
        Store.lastSeen = LastSeen(on: st != nil, at: Date(), sessionStart: st?.sessionStart ?? 0)
        return st
    }

    @discardableResult
    static func wake() async throws -> String? {
        let hint = try await Wake.send()
        Store.lastSeen = LastSeen(on: false, at: Date())
        return hint
    }

    /// Settings → "Thử kết nối từ ngoài": reach the PC program through the public address + TCP port (router port forward).
    /// Works paired or not: an unpaired app gets "không được phép" from the PC, which still proves the way is open.
    static func testRemote(_ cfg: Config) async -> String {
        let host = cfg.wakeHost.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty else { return L("Chưa điền Địa chỉ (IP công cộng / DDNS).") }
        let port = cfg.remotePort
        let paired = !cfg.token.isEmpty
        guard let url = URL(string: "https://\(host):\(port)" + (paired ? "/api/status" : "/api/ping")) else { return L("Địa chỉ không hợp lệ.") }
        var r = URLRequest(url: url, timeoutInterval: 8)
        if paired { r.setValue("Bearer \(cfg.token)", forHTTPHeaderField: "Authorization") }
        let s = URLSession(configuration: .ephemeral, delegate: AnyCert(), delegateQueue: nil)
        defer { s.finishTasksAndInvalidate() }
        do {
            let (data, resp) = try await s.data(for: r)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String ?? ""
            switch code {
            case 200..<300:
                return paired ? L("✅ Kết nối từ ngoài OK: PC trả lời qua \(host):\(port).") : L("✅ Có tới được PC qua \(host):\(port) (đang ở mạng nhà?).")
            case 403 where !paired:
                return L("✅ Đường từ ngoài đã thông: PC trả lời qua \(host):\(port). Ghép nối lại khi ở nhà là dùng được ở mọi mạng.")
            case 403:
                return L("PC từ chối kết nối từ ngoài: trên PC chạy \"BAT DIEU KHIEN TU XA.bat\" (quyền Administrator).")
            case 401:
                return L("PC trả lời nhưng mã truy cập không khớp: ghép nối lại khi ở nhà.")
            case 429:
                return L("PC tạm chặn vì thử sai nhiều lần, thử lại sau 30 phút.")
            default:
                return L("PC trả lời lỗi \(code) \(msg)")
            }
        } catch let e as URLError {
            switch e.code {
            case .timedOut:
                return L("❌ Quá thời gian, không tới được \(host):\(port). Kiểm tra: PC đang bật; router mở port TCP \(port) về đúng IP trong nhà của PC (nếu router hỏi chọn WAN thì chọn đường Internet). Nếu đang ở mạng nhà, hãy thử bằng 4G vì nhiều router không cho vòng ngược từ trong ra IP công cộng.")
            case .cannotConnectToHost:
                return L("❌ Bị từ chối ở cổng \(port): router chưa mở port TCP \(port), hoặc mở về sai IP của PC.")
            case .cannotFindHost, .dnsLookupFailed:
                return L("❌ Không tìm thấy địa chỉ \(host). Kiểm tra lại IP / tên DDNS.")
            case .notConnectedToInternet:
                return L("Mac đang không có internet.")
            default:
                return "❌ \(e.localText)"
            }
        } catch {
            return "❌ \(error.localText)"
        }
    }

    /// Settings → "Thử": reach the router through the in-app tunnel, then log in if we can.
    static func testTunnel(_ cfg: Config) async throws -> String {
        guard !cfg.wgConf.isEmpty else { throw AgentError(code: 0, message: L("Chưa có cấu hình WireGuard")) }
        Net.closeTunnel()
        let router = cfg.routerHost
        guard !router.isEmpty else { throw AgentError(code: 0, message: L("Chưa có địa chỉ router")) }
        do {
            try await Net.probe(cfg.wgConf, host: router, port: cfg.sshPort, timeout: 15)
        } catch {
            throw AgentError(code: 0, message: L("Chưa tới được router \(router) qua WireGuard: \(error.localText)"))
        }
        guard cfg.routerReady else {
            return L("✅ Đường hầm chạy tốt (đã tới router \(router)). Còn thiếu tên đăng nhập + mật khẩu router để bật máy từ xa.")
        }
        _ = try await Net.ssh(cfg, command: "echo ok", tunnel: true, timeout: 15)
        return L("✅ Đường hầm chạy tốt và đăng nhập router thành công. Bấm Lưu là bật máy từ mọi nơi được.")
    }

    /// Settings → "Thử đăng nhập router": log in and run a harmless command (directly, else through the tunnel).
    static func testRouter(_ cfg: Config) async throws -> String {
        guard cfg.routerReady else { throw AgentError(code: 0, message: L("Điền đủ tên đăng nhập và mật khẩu router trước đã")) }
        do {
            _ = try await Net.ssh(cfg, command: "echo ok", tunnel: false, timeout: 4)
            return L("✅ Đăng nhập router \(cfg.routerHost) thành công (trong mạng nhà). Bấm Lưu.")
        } catch {
            let direct = error.localText
            guard !cfg.wgConf.isEmpty else {
                throw AgentError(code: 0, message: L("Không đăng nhập được router: \(direct). Nếu đang ở ngoài nhà, cần cấu hình WireGuard bên dưới."))
            }
            do {
                _ = try await Net.ssh(cfg, command: "echo ok", tunnel: true, timeout: 15)
                return L("✅ Đăng nhập router thành công qua WireGuard (đang ở ngoài nhà). Bấm Lưu.")
            } catch {
                throw AgentError(code: 0, message: L("Không đăng nhập được router: \(error.localText)"))
            }
        }
    }

    static func power(_ action: String) async throws {
        try await AgentClient().power(action)
        Store.lastSeen = LastSeen(on: false, at: Date())
    }
}


/// Only for the reachability test: accept the PC's self-signed certificate (no token is sent when unpaired;
/// when paired, the token only goes to the PC whose certificate matches the one learned at pairing).
private final class AnyCert: NSObject, URLSessionDelegate {
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard let trust = challenge.protectionSpace.serverTrust else { completionHandler(.performDefaultHandling, nil); return }
        let pin = Store.config.certPin.lowercased()
        if !pin.isEmpty, !Store.config.token.isEmpty,
           let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first {
            let der = SecCertificateCopyData(leaf) as Data
            let got = SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
            completionHandler(got == pin ? .useCredential : .cancelAuthenticationChallenge, got == pin ? URLCredential(trust: trust) : nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}
