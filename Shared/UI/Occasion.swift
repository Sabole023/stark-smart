import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Mascot + accent colour for a holiday or season (same list and dates as Stark Link on Android).
enum Occasion: String, CaseIterable, Identifiable {
    case classic, birthday, tet, tetlixi, trungthu, newyear, christmas, valentine, halloween, thanksgiving,
         blackfriday, teachers, womens2010, womens83, easter, stpatrick, independence, backtoschool,
         graduation, pride, spring, summer, autumn, winter

    var id: String { rawValue }
    var imageName: String { "cat_\(rawValue)" }

    var title: String {
        switch self {
        case .classic: L("Mặc định")
        case .birthday: L("Sinh nhật")
        case .tet: L("Đón Tết")
        case .tetlixi: L("Mùng Tết")
        case .trungthu: L("Trung thu")
        case .newyear: L("Năm mới")
        case .christmas: L("Giáng sinh")
        case .valentine: "Valentine"
        case .halloween: "Halloween"
        case .thanksgiving: L("Lễ Tạ ơn")
        case .blackfriday: "Black Friday"
        case .teachers: L("Nhà giáo 20/11")
        case .womens2010: L("Phụ nữ VN 20/10")
        case .womens83: L("Quốc tế Phụ nữ 8/3")
        case .easter: L("Phục sinh")
        case .stpatrick: "St. Patrick"
        case .independence: "4th of July"
        case .backtoschool: L("Tựu trường")
        case .graduation: L("Mùa tốt nghiệp")
        case .pride: "Pride"
        case .spring: L("Mùa xuân")
        case .summer: L("Mùa hè")
        case .autumn: L("Mùa thu")
        case .winter: L("Mùa đông")
        }
    }

    var greeting: String {
        switch self {
        case .birthday: L("Chúc mừng sinh nhật! 🎂")
        case .tet: L("Tết đến rồi!")
        case .tetlixi: L("Chúc mừng năm mới! 🧧")
        case .trungthu: L("Trung thu vui vẻ! 🥮")
        case .newyear: "Happy New Year! 🎆"
        case .christmas: L("Giáng sinh an lành! 🎄")
        case .valentine: L("Valentine ngọt ngào 💗")
        case .halloween: "Happy Halloween! 🎃"
        case .thanksgiving: "Happy Thanksgiving!"
        case .blackfriday: "Black Friday!"
        case .teachers: L("Tri ân thầy cô 20/11")
        case .womens2010: L("Chúc mừng ngày 20/10 🌸")
        case .womens83: L("Chúc mừng ngày 8/3 🌷")
        case .easter: "Happy Easter! 🐣"
        case .stpatrick: L("Chúc may mắn! 🍀")
        case .independence: "Happy 4th of July!"
        case .backtoschool: L("Năm học mới vui vẻ! 🎒")
        case .graduation: L("Chúc mừng tốt nghiệp! 🎓")
        case .pride: "Love is love 🌈"
        default: ""
        }
    }

    private var hex: UInt32 {
        switch self {
        case .classic: 0xA5B4FC
        case .birthday: 0xFF8AC4
        case .tet: 0xFFC107
        case .tetlixi: 0xFF5252
        case .trungthu: 0xFFB300
        case .newyear: 0xFFD54F
        case .christmas: 0xEF5350
        case .valentine: 0xFF6F91
        case .halloween: 0xFF8F00
        case .thanksgiving: 0xFFA726
        case .blackfriday: 0xFFD600
        case .teachers: 0x42A5F5
        case .womens2010: 0xF06292
        case .womens83: 0xCE93D8
        case .easter: 0xB39DDB
        case .stpatrick: 0x66BB6A
        case .independence: 0x64B5F6
        case .backtoschool: 0xFFB74D
        case .graduation: 0x5C9DFF
        case .pride: 0xCE93D8
        case .spring: 0xF48FB1
        case .summer: 0x29B6F6
        case .autumn: 0xFF7043
        case .winter: 0x81D4FA
        }
    }

    var accent: Color {
        Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

enum OccasionCalendar {
    /// Mùng 1 Tết.
    private static let tet: [Int: (Int, Int)] = [2026: (2, 17), 2027: (2, 6), 2028: (1, 26), 2029: (2, 13), 2030: (2, 3),
                                                 2031: (1, 23), 2032: (2, 11), 2033: (1, 31), 2034: (2, 19), 2035: (2, 8)]
    /// Rằm tháng Tám.
    private static let trungThu: [Int: (Int, Int)] = [2026: (9, 25), 2027: (9, 15), 2028: (10, 3), 2029: (9, 22),
                                                      2030: (9, 12), 2031: (10, 1), 2032: (9, 19)]
    private static var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = .current; return c }

    private static func day(_ y: Int, _ m: Int, _ d: Int) -> Date? { cal.date(from: DateComponents(year: y, month: m, day: d)) }

    private static func inRange(_ date: Date, _ center: Date, before: Int, after: Int) -> Bool {
        guard let a = cal.date(byAdding: .day, value: -before, to: center),
              let b = cal.date(byAdding: .day, value: after, to: center) else { return false }
        let d = cal.startOfDay(for: date)
        return d >= a && d <= b
    }

    static func easter(_ year: Int) -> Date? {
        let a = year % 19, b = year / 100, c = year % 100, d = b / 4, e = b % 4
        let f = (b + 8) / 25, g = (b - f + 1) / 3, h = (19 * a + b - d - g + 15) % 30
        let i = c / 4, k = c % 4, l = (32 + 2 * e + 2 * i - h - k) % 7, m = (a + 11 * h + 22 * l) / 451
        return day(year, (h + l - 7 * m + 114) / 31, (h + l - 7 * m + 114) % 31 + 1)
    }

    static func auto(_ date: Date = Date(), birthday: (month: Int, day: Int)?) -> Occasion {
        let y = cal.component(.year, from: date), mo = cal.component(.month, from: date), dd = cal.component(.day, from: date)
        func md(_ m: Int, _ from: Int, _ to: Int) -> Bool { mo == m && (from...to).contains(dd) }
        if let b = birthday, let bd = day(y, b.month, b.day), inRange(date, bd, before: 1, after: 1) { return .birthday }
        for yy in [y, y + 1] {
            if let t = tet[yy], let td = day(yy, t.0, t.1) {
                if inRange(date, td, before: 0, after: 5) { return .tetlixi }
                if inRange(date, td, before: 7, after: -1) { return .tet }
            }
        }
        if let t = trungThu[y], let td = day(y, t.0, t.1), inRange(date, td, before: 5, after: 1) { return .trungthu }
        if md(12, 30, 31) || md(1, 1, 2) { return .newyear }
        if md(12, 18, 26) { return .christmas }
        if md(2, 12, 14) { return .valentine }
        if md(10, 25, 31) { return .halloween }
        // 4th Thursday of November
        if let nov1 = day(y, 11, 1) {
            let wd = cal.component(.weekday, from: nov1) // 1 = Sunday … 5 = Thursday
            let first = 1 + (5 - wd + 7) % 7
            if let tg = day(y, 11, first + 21) {
                if inRange(date, tg, before: 1, after: 0) { return .thanksgiving }
                if let bf = cal.date(byAdding: .day, value: 1, to: tg), inRange(date, bf, before: 0, after: 3) { return .blackfriday }
            }
        }
        if md(11, 18, 20) { return .teachers }
        if md(10, 18, 20) { return .womens2010 }
        if md(3, 6, 8) { return .womens83 }
        if let e = easter(y), inRange(date, e, before: 2, after: 1) { return .easter }
        if md(3, 15, 17) { return .stpatrick }
        if md(7, 2, 4) { return .independence }
        if md(9, 3, 6) { return .backtoschool }
        if md(6, 1, 10) { return .graduation }
        if md(6, 24, 30) { return .pride }
        switch mo {
        case 2, 3, 4: return .spring
        case 5, 6, 7: return .summer
        case 8, 9, 10: return .autumn
        default: return .winter
        }
    }
}

/// Theme choice ("auto" or an occasion) and birthday, kept in the app's own settings.
enum ThemeStore {
    private static var d: UserDefaults { Shared.defaults }

    static var mode: String {
        get { d.string(forKey: "theme.mode") ?? "auto" }
        set { d.set(newValue, forKey: "theme.mode") }
    }

    /// "MM-dd" or "".
    static var birthday: String {
        get { d.string(forKey: "theme.birthday") ?? "" }
        set { d.set(newValue, forKey: "theme.birthday") }
    }

    static var birthdayParts: (month: Int, day: Int)? {
        let p = birthday.split(separator: "-").compactMap { Int($0) }
        return p.count == 2 ? (p[0], p[1]) : nil
    }

    static var current: Occasion {
        mode == "auto" ? OccasionCalendar.auto(birthday: birthdayParts) : (Occasion(rawValue: mode) ?? .classic)
    }

    #if os(macOS)
    /// Dock icon follows the occasion while the app runs (drawn with the usual margin of a Mac icon).
    @MainActor static func applyDockIcon(_ o: Occasion) {
        guard let src = NSImage(named: o.imageName) else { return }
        let size = NSSize(width: 512, height: 512)
        let img = NSImage(size: size)
        img.lockFocus()
        let inset: CGFloat = 50
        let rect = NSRect(x: inset, y: inset + 6, width: size.width - inset * 2, height: size.height - inset * 2)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
        shadow.shadowOffset = NSSize(width: 0, height: -6)
        shadow.shadowBlurRadius = 14
        shadow.set()
        src.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        img.unlockFocus()
        NSApplication.shared.applicationIconImage = img
    }
    #endif
}
