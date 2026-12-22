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

struct DailyDeal: Codable, Hashable { var title: String?; var desc: String? }

struct SaleCalendarFile: Codable {
    var updatedAt: String = ""
    var from: String = ""
    var to: String = ""
    var source: String = ""
    var days: [SaleDay] = []
    /// Fixed daily slots, set once in the shared file so both apps always open the PC at the same hours.
    var fixedHours: [Int]? = nil
    /// Everyday vouchers (reference list, shown under the day's offers).
    var daily: [DailyDeal]? = nil
}

enum SaleCalendar {
    /// The one shared calendar: Stark Link (Ken's phone) and this app read the same file, so both plan the same slots.
    static let url = URL(string: "https://api.github.com/repos/Sabole023/stark-smart/contents/sale-calendar.json?ref=sale-data")!
    /// Same file through GitHub's file CDN (may lag a few minutes); used if the API is busy.
    static let rawURL = URL(string: "https://raw.githubusercontent.com/Sabole023/stark-smart/sale-data/sale-calendar.json")!
    private static let key = "sale.calendar", dayKey = "sale.fetchedDay"

    static var file: SaleCalendarFile {
        guard let d = Shared.defaults.data(forKey: key), let f = try? JSONDecoder().decode(SaleCalendarFile.self, from: d) else { return SaleCalendarFile() }
        return f
    }

    static let defaultFixed = [0, 9, 12, 15, 18, 20]
    static var daily: [SaleDeal] {
        (file.daily ?? []).compactMap { d in d.title.map { SaleDeal(title: $0, desc: d.desc ?? "") } }
            .filter { !$0.title.localizedCaseInsensitiveContains("freeship") }
    }
    static var fixedHours: [Int] { file.fixedHours ?? defaultFixed }

    static func day(_ date: Date) -> SaleDay? { file.days.first { $0.date == ymd(date) } }

    static func covers(_ date: Date) -> Bool {
        let f = file
        guard !f.days.isEmpty else { return false }
        let s = ymd(date)
        let a = f.from.isEmpty ? (f.days.map(\.date).min() ?? "") : f.from
        let b = f.to.isEmpty ? (f.days.map(\.date).max() ?? "") : f.to
        return s >= a && s <= b
    }

    /// Background check window: sáng (8h–12h, before the 9h vouchers), trưa (from 13h), chiều (from 16h); nil at night.
    private static func window(_ h: Int) -> Int? {
        switch h { case 8...12: return 0; case 13...15: return 1; case 16...23: return 2; default: return nil }
    }

    /// Download a few times a day (sáng ≤9h, trưa ≥13h, chiều ≥16h) or when forced (app opened / ⌘R).
    /// Returns an error message (or nil) and whether the calendar actually changed.
    static func refresh(force: Bool = false) async -> (error: String?, changed: Bool) {
        let now = Date()
        let w = window(Calendar.current.component(.hour, from: now))
        let slotKey = "\(ymd(now))#\(w ?? -1)"
        if !force, !file.days.isEmpty, w == nil || Shared.defaults.string(forKey: dayKey) == slotKey { return (nil, false) }
        do {
            func get(_ u: URL) async throws -> (Data, Int) {
                var req = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
                req.setValue("StarkSmart", forHTTPHeaderField: "User-Agent")
                req.setValue("application/vnd.github.raw+json", forHTTPHeaderField: "Accept")
                let (d, r) = try await URLSession.shared.data(for: req)
                return (d, (r as? HTTPURLResponse)?.statusCode ?? 0)
            }
            var (data, code) = try await get(url)
            if code != 200 { (data, code) = try await get(rawURL) }
            guard code == 200 else { return ("Không tải được lịch sale", false) }
            _ = try JSONDecoder().decode(SaleCalendarFile.self, from: data)
            let changed = data != Shared.defaults.data(forKey: key)
            Shared.defaults.set(data, forKey: key)
            Shared.defaults.set(slotKey, forKey: dayKey)
            return (nil, changed)
        } catch {
            return ("Không tải được lịch sale: \(error.localizedDescription)", false)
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
    var nightEnd = "shutdown" // after the 0h slot: "shutdown" (default, like Stark Link) or "sleep"; daytime slots always sleep
    var vip = false           // the user has ShopeeVIP
    var sleepAfter = 20       // minutes; PC sleeps if Claude doesn't report
    var fixed: Bool? = nil    // fixed slots every day (nil = on); optional so settings saved by older versions still load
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
        // Stick to the shared Stark Link calendar: beyond what it has checked, no hunt (rules only without any calendar).
        return SaleCalendar.file.days.isEmpty && ruleSaleDay(d)
    }

    static func huntHours(_ d: Date, _ s: AutoBroSettings) -> [Int]? {
        guard let day = SaleCalendar.day(d) else { return nil }
        let vipH = s.vip && day.vipBig == true ? (day.vipHours ?? [0]) : []
        if day.big { return Array(Set(day.hours + vipH)).sorted() }
        return vipH.isEmpty ? day.hours : vipH
    }

    /// Every hour the PC opens on a day: sale hours + fixed slots + 12h for ShopeeVIP (0h only when it is on).
    static func openHours(_ d: Date, _ s: AutoBroSettings) -> [Int] {
        let sale = isSaleDay(d, s) ? (huntHours(d, s) ?? [0, 12]) : []
        let all = sale + (s.fixed != false ? SaleCalendar.fixedHours : []) + (s.vip ? [12] : [])
        return Array(Set(all.filter { (0...23).contains($0) && ($0 != 0 || s.night) })).sorted()
    }

    /// What is sent to the PC: Windows allows at most 48 wake timers per task, and the plan is sent again every day.
    static func plan(_ s: AutoBroSettings = .current) -> [AutoEvent] { Array(events(s, days: 14).sorted { $0.at < $1.at }.prefix(45)) }

    static func events(_ s: AutoBroSettings = .current, days: Int = 14, now: Date = Date()) -> [AutoEvent] {
        guard s.enabled else { return [] }
        var out: [AutoEvent] = []
        let start = cal.startOfDay(for: now)
        for i in 0...(days + 1) {
            guard let day = cal.date(byAdding: .day, value: i, to: start) else { continue }
            // Every voucher hour of a sale day in the calendar (e.g. 0h, 9h, 12h, 15h, 18h, 20h); Claude runs 10 minutes before.
            // Plus the fixed slots every day, and 12h EVERY day (ShopeeVIP codes at noon) when "Tôi có ShopeeVIP" is on.
            let saleHours = isSaleDay(day, s) ? (huntHours(day, s) ?? [0, 12]) : []
            let hours = openHours(day, s)
            let dayVip = s.vip && !(SaleCalendar.day(day)?.vip ?? []).isEmpty
            for h in hours {
                let vipTag = saleHours.contains(h) ? (dayVip ? " · VIP" : "") : (h == 12 && s.vip ? " · VIP hằng ngày" : " · Hằng ngày")
                guard let target = cal.date(bySettingHour: h, minute: 0, second: 0, of: day),
                      let run = cal.date(byAdding: .minute, value: -10, to: target), run > now,
                      run <= cal.date(byAdding: .day, value: days + 1, to: start)! else { continue }
                let label = String(format: "Shopee %dh %02d/%02d", h, cal.component(.day, from: day), cal.component(.month, from: day)) + vipTag
                let at = Int64(run.timeIntervalSince1970)
                if h == 0 {
                    // 0h: the PC wakes ~23:35, naps until 23:45, claims at 0h, then shuts down (or sleeps, per setting).
                    out.append(AutoEvent(at: at, label: label, sleepAfterMin: s.sleepAfter, endAction: s.nightEnd, wakeLeadMin: 5, nap: true))
                } else {
                    // Daytime hours: always Sleep afterwards, never shut down (the next hour needs the PC again).
                    out.append(AutoEvent(at: at, label: label, sleepAfterMin: s.sleepAfter, endAction: "sleep"))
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
