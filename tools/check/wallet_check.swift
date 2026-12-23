import Foundation
// Same cases as Stark Link's WalletTest: lines as real reports wrote them.
@main struct Check {
    static func t(_ s: String) -> Date { Wallet.iso(s)! }
    static func run(_ s: String, _ i: VoucherItem...) -> AutoReport { AutoReport(time: Int64(t(s).timeIntervalSince1970), task: "Săn mã Shopee", status: "ok", message: "", items: i) }
    static func v(_ n: String, _ value: String, _ min: String, _ exp: String, ok: Bool = true, start: String? = nil, end: String? = nil, used: Int? = nil, link: String? = nil) -> VoucherItem {
        VoucherItem(name: n, value: value, min: min, expiry: exp, status: ok ? "ok" : "fail", link: link, start: start, end: end, used: used)
    }
    static func same<T: Equatable>(_ a: T, _ b: T, line: Int = #line) { if a != b { print("line \(line): \(a) != \(b)"); exit(1) } }
    static func main() {
        let runs = [
            run("2026-12-23T20:02", v("VIP · Mã 25% toàn sàn", "Giảm 25% tối đa 200K", "Đơn từ 0đ", "31/12", used: 98), v("VIP · Mã 30% Livestream", "Giảm 30% tối đa 200K", "Đơn từ 0đ", "")),
            run("2026-12-23T18:03", v("VIP · Toàn sàn tối đa 200K", "Giảm 25%", "Đơn từ 0đ", "31/12", link: "https://shopee.vn/voucher/details?promotionId=1"), v("Xtra tối đa 2 triệu", "Giảm 20%", "Đơn từ 2 triệu", "31/12")),
            run("2026-12-23T14:46", v("VIP · Mua 3 giảm 35%", "Giảm 35% tối đa 150K", "Mua từ 3 sản phẩm", "23/12 15h")),
            run("2026-12-23T07:23", v("VIP · Mã giảm 30%", "Giảm 30% tối đa 200K", "Đơn từ 0đ", "theo khung")),
            run("2026-12-22T18:01", v("VIP · Xtra ShopeeVIP toàn sàn 25% (lượt 1)", "Giảm 25% tối đa 100K", "Đơn từ 100K", "Hiệu lực từ 25/12"),
                v("VIP · Xtra ShopeeVIP toàn sàn 25% (lượt 2)", "Giảm 25% tối đa 100K", "Đơn từ 100K", "Hiệu lực từ 25/12"), v("VIP · hụt", "Giảm 50%", "Đơn từ 0đ", "31/12", ok: false)),
        ]
        var w = Wallet.build(runs, now: t("2026-12-23T22:00"))
        same(w.today.count, 0)
        same(w.ready.map(\.item.name), ["VIP · Mã 25% toàn sàn", "Xtra tối đa 2 triệu", "VIP · Mã 30% Livestream"])
        same(w.ready[0].item.link, "https://shopee.vn/voucher/details?promotionId=1"); same(w.ready[0].used, 98); same(w.ready[2].kind, .live)
        same(w.later.map(\.item.name), ["VIP · Xtra ShopeeVIP toàn sàn 25%"]); same(w.later[0].start, t("2026-12-25T00:00"))
        w = Wallet.build(runs, now: t("2026-12-23T14:50"))
        same(w.today.map(\.item.name), ["VIP · Mua 3 giảm 35%"]); same(w.today[0].endingSoon(t("2026-12-23T14:50")), true)
        same(Wallet.build(runs, now: t("2026-12-25T00:00")).later.count, 0)
        w = Wallet.build([run("2026-12-30T10:00", v("A", "Giảm 50K", "Đơn từ 250K", "02/01"))], now: t("2026-12-31T10:00"))
        same(w.ready[0].end, t("2027-01-02T23:59")); same(w.ready[0].saving, 50)
        w = Wallet.build([run("2026-12-24T08:00", v("a", "Giảm 20% tối đa 50K", "Đơn từ 0đ", "", end: "2026-12-31T23:59"), v("b", "Giảm 50% tối đa 200K", "Đơn từ 0đ", "", end: "2026-12-31T23:59"),
            v("c", "Giảm 35% tối đa 150K", "Đơn từ 0đ", "", start: "2026-12-24T12:00", end: "2026-12-24T15:00"))], now: t("2026-12-24T09:00"))
        same(w.ready.map(\.item.name), ["b", "a"]); same(w.later.map(\.item.name), ["c"])
        // Reports from an older PC program have none of the new fields.
        let old = try! JSONDecoder().decode(AutoReport.self, from: Data(#"{"time":1,"task":"Shopee","status":"ok","message":"","items":[{"name":"x","status":"ok"}]}"#.utf8))
        same(old.items?.first?.link, nil)
        print("wallet ok")
    }
}
