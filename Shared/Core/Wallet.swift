import Foundation

struct VoucherItem: Codable, Hashable {
    var name: String
    var value: String?
    var min: String?
    var expiry: String?
    var status: String
    var link: String?   // the voucher's own page on shopee.vn
    var start: String?  // "2026-12-25T00:00", Vietnam time
    var end: String?
    var used: Int?      // "Đã dùng x%" when the task looked
    var type: String?   // vip | xtra | live | brand | other

    var ok: Bool { status == "ok" }
    var isVip: Bool { name.lowercased().hasPrefix("vip") || name.localizedCaseInsensitiveContains("ShopeeVIP") }
    var ownLink: String? { (link ?? "").hasPrefix("https://shopee.vn/") ? link : nil }

    /// Where a click goes: the voucher itself, else the closest page that contains it.
    var target: URL {
        if let l = ownLink, let u = URL(string: l) { return u }
        return URL(string: isVip ? "https://shopee.vn/m/goi-ShopeeVIP" : "https://shopee.vn/user/voucher-wallet")!
    }
}

struct AutoReport: Codable, Hashable, Identifiable {
    var time: Int64
    var task: String
    var status: String
    var message: String
    var slot: Int64?
    var items: [VoucherItem]?
    var id: String { "\(time)-\(task)" }
}

/// One voucher in the wallet: the same voucher seen in several slots is merged into one line. Same rules as Stark Link.
struct WalletVoucher: Identifiable {
    enum Kind: Int, CaseIterable { case vip, xtra, live, brand, other }
    var id: String
    var item: VoucherItem
    var kind: Kind
    var start: Date?     // nil = usable now as far as we know
    var end: Date?       // nil = the reports never said
    var used: Int        // 0 = unknown or older than a day
    var saving: Double   // saved on a 500K order, in thousands

    func usable(_ now: Date) -> Bool { start.map { $0 <= now } ?? true }
    func lastDay(_ now: Date) -> Bool { usable(now) && end.map { Wallet.cal.isDate($0, inSameDayAs: now) } ?? false }
    func endingSoon(_ now: Date) -> Bool { usable(now) && end.map { $0 < now.addingTimeInterval(86400) } ?? false }
    var runningOut: Bool { used >= 90 }
}

struct Wallet {
    var today: [WalletVoucher] = [], ready: [WalletVoucher] = [], later: [WalletVoucher] = []
    var all: [WalletVoucher] { today + ready + later }

    static let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")!; return c }()

    private static func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive]) }
    private static let pctRe = re(#"(\d+(?:[.,]\d+)?)\s*%"#)
    private static let capRe = re(#"tối đa\s*([\d.,]+)\s*(k|tr(?:iệu)?)"#) // l10n-skip
    private static let offRe = re(#"giảm\s*([\d.,]+)\s*(k|tr(?:iệu)?)"#) // l10n-skip
    private static let minRe = re(#"từ\s*([\d.,]+)\s*(k|tr(?:iệu)?|đ|sản phẩm)?"#) // l10n-skip
    private static let dayRe = re(#"(\d{1,2})/(\d{1,2})(?:/(\d{4}))?(?:\s+(\d{1,2})(?:h|:)(\d{2})?)?"#)
    private static let noteRe = re(#"\s*\((?:đã )?có sẵn[^)]*\)|\s*\(đã có[^)]*\)|\s*\(lượt \d+\)"#) // l10n-skip

    /// Groups of the first match, "" for a group that is missing.
    private static func groups(_ r: NSRegularExpression, _ s: String) -> [String]? {
        guard let m = r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } ?? "" }
    }
    private static func num(_ s: String) -> Double { Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0 }
    private static func money(_ g: [String]?) -> Double? {
        guard let g else { return nil }
        let u = g[2].lowercased()
        return num(g[1]) * (u.hasPrefix("tr") ? 1000 : u == "k" ? 1 : 0.001)
    }

    private struct Parsed {
        var pct: Double, cap: Double?, min: Double, pieces: Bool
        var key: String { "\(pct)|\(cap ?? -1)|\(min)|\(pieces)" }
        var saving: Double {
            let v = pct > 0 ? Swift.min(cap ?? .greatestFiniteMagnitude, pct * 5) : (cap ?? 0)
            return !pieces && min > 500 ? v / 4 : v
        }
    }

    private static func parse(_ i: VoucherItem) -> Parsed {
        let value = i.value ?? "", minText = i.min ?? ""
        let text = [value, i.name, minText].joined(separator: " · ")
        let pct = groups(pctRe, value) ?? groups(pctRe, i.name)
        let cap = money(groups(capRe, text)) ?? (pct == nil ? money(groups(offRe, text)) : nil)
        let m = groups(minRe, minText)
        let pieces = m?[2].lowercased().hasPrefix("s") ?? false
        return Parsed(pct: pct.map { num($0[1]) } ?? 0, cap: cap, min: pieces ? num(m![1]) : money(m) ?? 0, pieces: pieces)
    }

    static func kind(_ i: VoucherItem) -> WalletVoucher.Kind {
        let n = i.name.lowercased()
        if i.type == "live" || n.contains("live") || n.contains("video") { return .live }
        if i.type == "brand" { return .brand }
        if i.type == "xtra" || n.contains("xtra") { return .xtra }
        return i.type == "vip" || i.isVip ? .vip : .other
    }

    /// "2026-12-25T00:00" in Vietnam time.
    static func iso(_ s: String?) -> Date? {
        guard let s, s.count == 16 else { return nil }
        let p = s.split(whereSeparator: { "-T:".contains($0) }).compactMap { Int($0) }
        guard p.count == 5, (1...12).contains(p[1]), (1...31).contains(p[2]), (0...23).contains(p[3]), (0...59).contains(p[4]) else { return nil }
        return cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: p[3], minute: p[4]))
    }

    /// "31/12", "23/12 15h", "Hiệu lực từ 25/12" → a time near `seen`; end of the day when no hour is given.
    private static func day(_ s: String, seen: Date, endOfDay: Bool) -> Date? {
        guard let g = groups(dayRe, s), let d = Int(g[1]), let m = Int(g[2]), (1...12).contains(m), (1...31).contains(d) else { return nil }
        var c = DateComponents(year: Int(g[3]) ?? cal.component(.year, from: seen), month: m, day: d)
        if g[3].isEmpty, let t = cal.date(from: c), t < seen.addingTimeInterval(-180 * 86400) { c.year! += 1 }
        if let h = Int(g[4]), (0...23).contains(h) { c.hour = h; c.minute = Swift.min(Int(g[5]) ?? 0, 59) }
        else { c.hour = endOfDay ? 23 : 0; c.minute = endOfDay ? 59 : 0 }
        return cal.date(from: c)
    }
    private static func saysFrom(_ i: VoucherItem) -> Bool { (i.expiry ?? "").lowercased().contains("từ") } // l10n-skip
    static func start(_ i: VoucherItem, seen: Date) -> Date? { iso(i.start) ?? (saysFrom(i) ? day(i.expiry ?? "", seen: seen, endOfDay: false) : nil) }
    static func end(_ i: VoucherItem, seen: Date) -> Date? { iso(i.end) ?? (saysFrom(i) ? nil : day(i.expiry ?? "", seen: seen, endOfDay: true)) }

    static func build(_ runs: [AutoReport], now: Date = Date()) -> Wallet {
        struct Acc { var item: VoucherItem; var p: Parsed; var seen: Date; var kind: WalletVoucher.Kind; var link: String?; var start: Date?; var end: Date?; var used = 0 }
        var map: [String: Acc] = [:]
        for run in runs.sorted(by: { $0.time > $1.time }) {
            let seen = Date(timeIntervalSince1970: TimeInterval(run.time))
            for i in run.items ?? [] where i.ok {
                let p = parse(i), k = kind(i), e = end(i, seen: seen)
                let key = p.key + (k == .brand ? i.name : "")
                var a: Acc
                if let old = map[key] {
                    // A copy that had already ended is an older voucher of the same size, not this one.
                    if let e, e < old.seen { continue }
                    a = old
                } else {
                    if let e, e < now { continue }
                    a = Acc(item: i, p: p, seen: seen, kind: k)
                }
                a.link = a.link ?? i.ownLink
                a.start = a.start ?? start(i, seen: seen)
                a.end = a.end ?? e
                if a.used == 0, seen > now.addingTimeInterval(-86400) { a.used = i.used ?? 0 }
                if a.kind == .vip || a.kind == .other, k == .xtra || k == .live { a.kind = k }
                map[key] = a
            }
        }
        // Without a known end: dropped when no slot has seen it for 7 days.
        let list = map.filter { $0.value.end.map { $0 > now } ?? ($0.value.seen > now.addingTimeInterval(-7 * 86400)) }.map { key, a in
            var item = a.item
            item.name = noteRe.stringByReplacingMatches(in: item.name, range: NSRange(item.name.startIndex..., in: item.name), withTemplate: "").trimmingCharacters(in: .whitespaces)
            item.link = a.link
            return WalletVoucher(id: key, item: item, kind: a.kind, start: a.start, end: a.end, used: a.used, saving: a.p.saving)
        }
        func sorted(_ l: [WalletVoucher], _ t: (WalletVoucher) -> Date?) -> [WalletVoucher] {
            l.sorted { x, y in
                let a = t(x) ?? .distantFuture, b = t(y) ?? .distantFuture
                return a != b ? a < b : x.saving != y.saving ? x.saving > y.saving : x.id < y.id
            }
        }
        let usable = list.filter { $0.usable(now) }
        return Wallet(today: sorted(usable.filter { $0.lastDay(now) }) { $0.end },
                      ready: sorted(usable.filter { !$0.lastDay(now) }) { $0.end },
                      later: sorted(list.filter { !$0.usable(now) }) { $0.start })
    }
}
