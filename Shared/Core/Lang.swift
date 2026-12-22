import Foundation

/// App language, switched inside the app (Cài đặt → Ngôn ngữ) without a restart.
/// The Vietnamese text in the code is the key; lang.json holds [en, zh, ja, fr, ru] for each key.
enum Lang: String, CaseIterable, Identifiable {
    case vi, en, zh = "zh-Hans", ja, fr, ru
    var id: String { rawValue }

    var name: String {
        switch self {
        case .vi: "🇻🇳 Tiếng Việt"
        case .en: "🇬🇧 English"
        case .zh: "🇨🇳 简体中文"
        case .ja: "🇯🇵 日本語"
        case .fr: "🇫🇷 Français"
        case .ru: "🇷🇺 Русский"
        }
    }

    /// Name used when telling Claude which language to answer in.
    var forClaude: String {
        switch self {
        case .vi: "tiếng Việt"
        case .en: "tiếng Anh (English)"
        case .zh: "tiếng Trung giản thể (简体中文)"
        case .ja: "tiếng Nhật (日本語)"
        case .fr: "tiếng Pháp (Français)"
        case .ru: "tiếng Nga (Русский)"
        }
    }

    private static let key = "app.lang"
    static var current: Lang = load()
    static var locale: Locale { Locale(identifier: current == .vi ? "vi_VN" : current.rawValue) }

    /// Saved choice; else Vietnamese for people already using the app, and the system's language on a new install.
    static func load() -> Lang {
        if let s = Shared.defaults.string(forKey: key), let l = Lang(rawValue: s) { return l }
        if Store.config.paired { return .vi }
        for p in Locale.preferredLanguages {
            if let l = allCases.first(where: { p.hasPrefix($0.rawValue.prefix(2)) }) { return l }
        }
        return .en
    }

    /// Remember the first choice, so pairing later does not change the language.
    static func settle() {
        if Shared.defaults.string(forKey: key) == nil { set(current) }
    }

    static func set(_ l: Lang) {
        current = l
        Shared.defaults.set(l.rawValue, forKey: key)
        UserDefaults.standard.set([l.rawValue], forKey: "AppleLanguages") // the system's own menus, from the next launch
    }

    private static let table: [String: [String]] = {
        guard let u = Bundle.main.url(forResource: "lang", withExtension: "json"), let d = try? Data(contentsOf: u) else { return [:] }
        return (try? JSONDecoder().decode([String: [String]].self, from: d)) ?? [:]
    }()

    static func template(_ k: String) -> String? {
        guard current != .vi, let row = table[k], let i = allCases.firstIndex(of: current), row.indices.contains(i - 1) else { return nil }
        return row[i - 1]
    }

    /// Text that arrives in Vietnamese (from the PC, the router core or the shared calendar): translated when known.
    static func raw(_ s: String) -> String {
        if current == .vi { return s }
        if let t = template(s) { return t }
        for p in ["lệnh trên router báo lỗi: ", "vì AutoBro đã xong", "không tìm được địa chỉ của "] where s.hasPrefix(p) {
            if let t = template(p) { return t + label(String(s.dropFirst(p.count))) }
        }
        return label(s)
    }

    /// Slot labels ("Shopee 12h 22/12 · Hằng ngày") are shared with the PC, so they are translated only when shown.
    static func label(_ s: String) -> String {
        if current == .vi { return s }
        var out = s
        for p in [" · VIP hằng ngày", " · Hằng ngày"] {
            if let t = template(p) { out = out.replacingOccurrences(of: p, with: t) }
        }
        return out
    }

    static func date(_ d: Date, _ day: Date.FormatStyle.DateStyle, _ time: Date.FormatStyle.TimeStyle) -> String {
        d.formatted(Date.FormatStyle(date: day, time: time, locale: locale))
    }
}

/// "Có bản mới \(v)" → key "Có bản mới %@" + arguments.
struct LKey: ExpressibleByStringInterpolation {
    var key: String
    var args: [String] = []

    init(stringLiteral value: String) { key = value }
    init(stringInterpolation s: StringInterpolation) { key = s.key; args = s.args }

    struct StringInterpolation: StringInterpolationProtocol {
        var key = ""
        var args: [String] = []
        init(literalCapacity: Int, interpolationCount: Int) {}
        mutating func appendLiteral(_ s: String) { key += s }
        mutating func appendInterpolation<T>(_ v: T) { key += "%@"; args.append("\(v)") }
    }
}

/// Translate. Placeholders: "%@" in order, or "%1$@", "%2$@" when a language needs another order.
func L(_ k: LKey) -> String {
    let t = Lang.template(k.key) ?? k.key
    guard !k.args.isEmpty else { return t }
    var out = "", next = 0
    var rest = Substring(t)
    while let p = rest.firstIndex(of: "%") {
        out += rest[..<p]
        rest = rest[p...]
        if rest.hasPrefix("%@") {
            if next < k.args.count { out += k.args[next] }
            next += 1
            rest = rest.dropFirst(2)
        } else if rest.count >= 4, let n = rest.dropFirst().first?.wholeNumberValue, rest.dropFirst(2).hasPrefix("$@") {
            if k.args.indices.contains(n - 1) { out += k.args[n - 1] }
            rest = rest.dropFirst(4)
        } else {
            out += "%"
            rest = rest.dropFirst()
        }
    }
    return out + rest
}

extension Error {
    var localText: String { Lang.raw(localizedDescription) }
}
