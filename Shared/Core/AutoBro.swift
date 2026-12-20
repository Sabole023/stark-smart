import Foundation

// MARK: - Sale calendar (public copy published every Monday, no token needed)

struct SaleDeal: Codable, Hashable { var title: String; var desc: String = "" }

struct SaleDay: Codable, Hashable {
    var date: String            // YYYY-MM-DD
    var kind: String = "normal" // big | normal
    var label: String = ""
    var hours: [Int] = [0, 12, 21]
    var deals: [SaleDeal] = []
    var vip: [SaleDeal]? = nil
    var vipBig: Bool? = nil
    var vipHours: [Int]? = nil
    var big: Bool { kind == "big" }
}

struct SaleCalendarFile: Codable {
    var updatedAt: String = ""
    var from: String = ""
    var to: String = ""
    var source: String = ""
    var days: [SaleDay] = []
}

enum SaleCalendar {
    static let url = URL(string: "https://raw.githubusercontent.com/Sabole023/stark-smart/sale-data/sale-calendar.json")!
    private static let key = "sale.calendar", dayKey = "sale.fetchedDay"

    static var file: SaleCalendarFile {
        guard let d = Shared.defaults.data(forKey: key), let f = try? JSONDecoder().decode(SaleCalendarFile.self, from: d) else { return SaleCalendarFile() }
        return f
    }

    static func day(_ date: Date) -> SaleDay? { file.days.first { $0.date == ymd(date) } }

    static func covers(_ date: Date) -> Bool {
        let f = file
        guard !f.days.isEmpty else { return false }
        let s = ymd(date)
        let a = f.from.isEmpty ? (f.days.map(\.date).min() ?? "") : f.from
        let b = f.to.isEmpty ? (f.days.map(\.date).max() ?? "") : f.to
        return s >= a && s <= b
    }

    /// Download at most once a day (or when forced). Returns an error message or nil.
    static func refresh(force: Bool = false) async -> String? {
        let today = ymd(Date())
        if !force, Shared.defaults.string(forKey: dayKey) == today, !file.days.isEmpty { return nil }
        do {
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            req.setValue("StarkSmart", forHTTPHeaderField: "User-Agent")
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return "Không tải được lịch sale" }
            _ = try JSONDecoder().decode(SaleCalendarFile.self, from: data)
            Shared.defaults.set(data, forKey: key)
            Shared.defaults.set(today, forKey: dayKey)
            return nil
        } catch {
            return "Không tải được lịch sale: \(error.localizedDescription)"
        }
    }

    static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    static func ymd(_ d: Date) -> String { fmt.string(from: d) }
}

// MARK: - Settings

struct AutoBroSettings: Codable, Equatable {
    var enabled = false
    var night = true          // include the 0h slot (PC wakes ~23:35)
    var nightEnd = "sleep"    // after the 0h slot: "sleep" (PC can wake itself next time) or "shutdown"
    var vip = false           // the user has ShopeeVIP
    var sleepAfter = 20       // minutes; PC sleeps if Claude doesn't report
    var macWakes = true       // this Mac sends Wake-on-LAN before each slot when the PC is off

    static var current: AutoBroSettings {
        get {
            guard let d = Shared.defaults.data(forKey: "autobro.settings"),
                  let s = try? JSONDecoder().decode(AutoBroSettings.self, from: d) else { return AutoBroSettings() }
            return s
        }
        set { Shared.defaults.set(try? JSONEncoder().encode(newValue), forKey: "autobro.settings") }
    }
}

// MARK: - Planned slots (same rules as Stark Link on Android)

struct AutoEvent: Codable, Hashable, Identifiable {
    var at: Int64             // unix seconds: when the Claude task runs (10 min before the voucher hour)
    var label: String
    var sleepAfterMin: Int
    var endAction: String = "sleep"
    var wakeLeadMin: Int = 15
    var nap: Bool = false
    var id: Int64 { at }
    var date: Date { Date(timeIntervalSince1970: TimeInterval(at)) }
    /// Minutes before `at` when this Mac checks the PC and sends Wake-on-LAN if it is off.
    var macLeads: [Int] { nap ? [14, 8] : [15, 9] }
}

enum ShopeeHunt {
    static let runTimes = [(11, 50), (20, 50), (23, 50)]
    private static var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = .current; return c }

    static func ruleSaleDay(_ d: Date) -> Bool {
        let day = cal.component(.day, from: d), m = cal.component(.month, from: d)
        if day == m || day == 15 || day == 25 { return true }
        return ["1-1", "14-2", "8-3", "30-4", "1-5", "1-6", "2-9", "20-10", "20-11", "24-12", "25-12"].contains("\(day)-\(m)")
    }

    static func isSaleDay(_ d: Date, _ s: AutoBroSettings) -> Bool {
        if SaleCalendar.covers(d) {
            guard let day = SaleCalendar.day(d) else { return false }
            return day.big || (s.vip && day.vipBig == true)
        }
        return ruleSaleDay(d)
    }

    static func huntHours(_ d: Date, _ s: AutoBroSettings) -> [Int]? {
        guard let day = SaleCalendar.day(d) else { return nil }
        let vipH = s.vip && day.vipBig == true ? (day.vipHours ?? [0]) : []
        if day.big { return Array(Set(day.hours + vipH)).sorted() }
        return vipH.isEmpty ? day.hours : vipH
    }

    static func events(_ s: AutoBroSettings = .current, days: Int = 14, now: Date = Date()) -> [AutoEvent] {
        guard s.enabled else { return [] }
        var out: [AutoEvent] = []
        let start = cal.startOfDay(for: now)
        for i in 0...days {
            guard let day = cal.date(byAdding: .day, value: i, to: start) else { continue }
            for (h, m) in runTimes {
                if h == 23 && !s.night { continue }
                guard let run = cal.date(bySettingHour: h, minute: m, second: 0, of: day), run > now,
                      let target = cal.date(byAdding: .minute, value: 10, to: run) else { continue }
                guard isSaleDay(target, s) else { continue }
                let th = cal.component(.hour, from: target)
                if let hrs = huntHours(target, s), !hrs.contains(th) { continue }
                let vipTag = s.vip && !(SaleCalendar.day(target)?.vip ?? []).isEmpty ? " · VIP" : ""
                let label = String(format: "Shopee %dh %02d/%02d", th, cal.component(.day, from: target), cal.component(.month, from: target)) + vipTag
                let at = Int64(run.timeIntervalSince1970)
                if th == 0 {
                    out.append(AutoEvent(at: at, label: label, sleepAfterMin: s.sleepAfter, endAction: s.nightEnd, wakeLeadMin: 5, nap: true))
                } else {
                    out.append(AutoEvent(at: at, label: label, sleepAfterMin: s.sleepAfter))
                }
            }
        }
        return out
    }
}

// MARK: - Reports from the PC (what Claude saved)

struct VoucherItem: Codable, Hashable {
    var name: String
    var value: String?
    var min: String?
    var expiry: String?
    var status: String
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

struct AutoStatus: Codable {
    var user: String?
    var chrome: Bool?
    var claude: Bool?
    var noPasswordOnWake: Bool?
    var events: [AutoEvent]?
    var reports: [AutoReport]?
}
