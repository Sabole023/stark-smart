import SwiftUI

/// Month calendar of Shopee sales (big days = the PC hunts vouchers).
struct SaleCalendarView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var month = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date())) ?? Date()
    @State private var selected = Calendar.current.startOfDay(for: Date())
    private let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.firstWeekday = 2; return c }()
    private let shopee = Color(red: 0.93, green: 0.30, blue: 0.18)

    var body: some View {
        let _ = model.calendarVersion
        VStack(spacing: 12) {
            HStack {
                Button { month = cal.date(byAdding: .month, value: -1, to: month)! } label: { Image(systemName: "chevron.left") }
                Spacer()
                Text(monthTitle).font(.title3.bold())
                Spacer()
                Button { month = cal.date(byAdding: .month, value: 1, to: month)! } label: { Image(systemName: "chevron.right") }
            }
            .buttonStyle(.borderless)
            let cols = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)
            LazyVGrid(columns: cols, spacing: 6) {
                ForEach(weekdays, id: \.self) { Text($0).font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                ForEach(cells, id: \.self) { d in
                    if let d { tile(d) } else { Color.clear.frame(height: 52) }
                }
            }
            HStack(spacing: 14) {
                legend(shopee, L("Sale lớn · săn kỹ"))
                legend(.yellow.opacity(0.5), L("Sale thường · khung cố định"))
                if model.auto.vip { Text("👑 ShopeeVIP").font(.caption) }
            }
            details
            Spacer(minLength: 0)
            HStack {
                Text(model.calendarError ?? L("Lịch chung với Stark Link · cập nhật \(SaleCalendar.file.updatedAt.prefix(16).replacingOccurrences(of: "T", with: " "))"))
                    .font(.caption).foregroundStyle(model.calendarError == nil ? Color.secondary : Color.orange)
                Spacer()
                Button(L("Tải lại")) { Task { await model.refreshCalendar(force: true) } }
                Button(L("Đóng")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(minWidth: 460, minHeight: 600)
    }

    private var weekdays: [String] {
        if Lang.current == .vi { return ["T2", "T3", "T4", "T5", "T6", "T7", "CN"] }
        let f = DateFormatter()
        f.locale = Lang.locale
        let d = f.shortStandaloneWeekdaySymbols ?? []
        return Array(d.dropFirst()) + d.prefix(1) // Monday first
    }

    private var monthTitle: String {
        if Lang.current == .vi { return "Tháng \(cal.component(.month, from: month)), \(cal.component(.year, from: month))" } // l10n-skip
        let f = DateFormatter()
        f.locale = Lang.locale
        f.setLocalizedDateFormatFromTemplate("yMMMM")
        return f.string(from: month)
    }

    private var cells: [Date?] {
        guard let range = cal.range(of: .day, in: .month, for: month) else { return [] }
        let wd = cal.component(.weekday, from: month) // 1 = Sunday
        let lead = (wd + 5) % 7
        return Array(repeating: nil, count: lead) + range.compactMap { cal.date(byAdding: .day, value: $0 - 1, to: month) }
    }

    private func hunt(_ d: Date) -> Bool { ShopeeHunt.isSaleDay(d, model.auto) }

    private func tile(_ d: Date) -> some View {
        let day = SaleCalendar.day(d)
        let big = hunt(d) && (day != nil || !SaleCalendar.covers(d))
        let isToday = cal.isDateInToday(d)
        let past = d < cal.startOfDay(for: Date())
        return Button { selected = d } label: {
            VStack(spacing: 2) {
                Text("\(cal.component(.day, from: d))").font(.headline).foregroundStyle(big ? .white : .primary)
                Text((day?.label).map(Lang.raw) ?? (big ? "Sale" : "")).font(.system(size: 9, weight: .bold)).lineLimit(1)
                    .foregroundStyle(big ? .white.opacity(0.9) : shopee)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(big ? AnyShapeStyle(shopee.gradient) : AnyShapeStyle(day != nil ? Color.yellow.opacity(0.25) : Color.secondary.opacity(0.08))))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(isToday ? Color.green : (cal.isDate(d, inSameDayAs: selected) ? Color.accentColor : .clear), lineWidth: 2))
            .overlay(alignment: .topLeading) {
                if model.auto.vip, !(day?.vip ?? []).isEmpty { Text("👑").font(.system(size: 10)).offset(x: -3, y: -5) }
            }
            .opacity(past && !isToday ? 0.45 : 1)
        }
        .buttonStyle(.plain)
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) { RoundedRectangle(cornerRadius: 3).fill(c).frame(width: 12, height: 12); Text(t).font(.caption) }
    }

    @ViewBuilder private var details: some View {
        let day = SaleCalendar.day(selected)
        let vip = model.auto.vip ? (day?.vip ?? []) : []
        Card {
            HStack {
                Text(L("Ưu đãi \(selected.formatted(.dateTime.day().month().locale(Lang.locale)))")).font(.headline)
                Spacer()
                let hrs = ShopeeHunt.openHours(selected, model.auto)
                if !hrs.isEmpty {
                    Text(L("PC mở: ") + hrs.map { "\($0)h" }.joined(separator: ", "))
                        .font(.caption).foregroundStyle(hunt(selected) ? AnyShapeStyle(shopee) : AnyShapeStyle(.secondary))
                } else {
                    Text(L("Không bật PC")).font(.caption).foregroundStyle(.secondary)
                }
            }
            if (day?.deals ?? []).isEmpty && vip.isEmpty {
                Text(L("Không có chương trình nào được ghi nhận.")).font(.callout).foregroundStyle(.secondary)
            }
            ForEach(day?.deals ?? [], id: \.self) { dealRow("🛍️", $0) }
            ForEach(vip, id: \.self) { dealRow("👑", $0) }
            if selected >= cal.startOfDay(for: Date()), !SaleCalendar.daily.isEmpty {
                Divider()
                DisclosureGroup(L("Mã thường hằng ngày (\(SaleCalendar.daily.count))")) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(L("Claude lấy mã ShopeeVIP và mã toàn sàn đáng giá; mã theo ngành chỉ để tham khảo.")).font(.caption).foregroundStyle(.secondary)
                            ForEach(SaleCalendar.daily, id: \.self) { dealRow("🏷️", $0) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 180)
                }
                .font(.callout.weight(.semibold))
            }
        }
    }

    private func dealRow(_ icon: String, _ d: SaleDeal) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(icon).font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(d.title).font(.callout.weight(.semibold))
                if !d.desc.isEmpty { Text(d.desc).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
}

/// Vouchers Claude saved (from the PC's reports): today only, usable now, not yet usable; plus the hunting history.
struct VouchersView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var kind: WalletVoucher.Kind?
    @State private var history = false
    private let orange = Color(red: 0.93, green: 0.30, blue: 0.18)

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { t in content(t.date) }
            #if os(macOS)
            .frame(minWidth: 460, minHeight: 600)
            #endif
    }

    private func content(_ now: Date) -> some View {
        let runs = model.reports.filter { $0.task.contains("Shopee") || $0.task.contains("VIP") }
        let w = Wallet.build(runs, now: now)
        let kinds = WalletVoucher.Kind.allCases.filter { k in w.all.contains { $0.kind == k } }
        let shown = kind.flatMap { kinds.contains($0) ? $0 : nil }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Voucher đã nhận")).font(.title3.bold())
                    Text(L("✓ \(w.today.count + w.ready.count) dùng được   ⏰ \(w.all.filter { $0.endingSoon(now) }.count) sắp hết hạn"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { Task { await model.refreshAuto() } } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.borderless)
            }
            HStack(spacing: 12) {
                CartButton(color: orange) { openURL(URL(string: "https://shopee.vn/cart")!) }
                Text(L("Bấm vào mã để xem trên Shopee")).font(.caption).foregroundStyle(.secondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    pill(L("Tất cả \(w.all.count)"), !history && shown == nil) { history = false; kind = nil }
                    ForEach(kinds, id: \.self) { k in
                        pill("\(label(k)) \(w.all.filter { $0.kind == k }.count)", !history && shown == k) { history = false; kind = k }
                    }
                    pill(L("Lịch sử săn"), history) { history = true }
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if history { historyList(runs) } else { walletList(w, shown, now) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack { Spacer(); Button(L("Đóng")) { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(20)
    }

    private func label(_ k: WalletVoucher.Kind) -> String {
        switch k {
        case .vip: "ShopeeVIP"
        case .xtra: "Xtra"
        case .live: "Live/Video"
        case .brand: L("Thương hiệu")
        case .other: L("Khác")
        }
    }

    private func pill(_ t: String, _ on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(t).font(.caption.weight(.semibold)).foregroundStyle(on ? Color.white : .secondary)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Capsule().fill(on ? orange : Color.secondary.opacity(0.14))).contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func walletList(_ w: Wallet, _ k: WalletVoucher.Kind?, _ now: Date) -> some View {
        let f = { (l: [WalletVoucher]) in l.filter { k == nil || $0.kind == k } }
        if w.all.isEmpty {
            Text(L("Chưa có mã nào còn hạn. Mã lấy được sau mỗi khung săn sẽ hiện ở đây.")).font(.callout).foregroundStyle(.secondary)
        }
        section(L("Chỉ hôm nay"), f(w.today), now, grey: false)
        section(L("Dùng được ngay"), f(w.ready), now, grey: false)
        section(L("Chưa tới lúc dùng"), f(w.later), now, grey: true)
    }

    @ViewBuilder private func section(_ title: String, _ l: [WalletVoucher], _ now: Date, grey: Bool) -> some View {
        if !l.isEmpty {
            Text("\(title) · \(l.count)").font(.caption.bold()).foregroundStyle(.secondary).padding(.top, 6)
            ForEach(l) { row($0, now, grey) }
        }
    }

    private func row(_ v: WalletVoucher, _ now: Date, _ grey: Bool) -> some View {
        let soon = v.endingSoon(now)
        return Button { openURL(v.item.target) } label: {
            HStack(spacing: 12) {
                Image(systemName: grey ? "clock" : "ticket.fill").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(grey ? Color.gray : orange))
                VStack(alignment: .leading, spacing: 2) {
                    Text((v.item.value ?? "").isEmpty ? v.item.name : v.item.value!).font(.callout.bold())
                    Text([v.item.name, v.item.min ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                    if grey, let s = v.start {
                        Text(L("Dùng từ \(clock(s)) \(day(s, now)) · còn \(left(now, s))")).font(.caption.weight(.semibold))
                    }
                    if let e = v.end {
                        Text(grey ? L("Hết hạn \(clock(e)) \(day(e, now))") : L("Hết hạn \(clock(e)) \(day(e, now)) · còn \(left(now, e))"))
                            .font(.caption.weight(soon ? .bold : .regular)).foregroundStyle(soon ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
                    } else {
                        Text(L("Chưa rõ hạn, bấm để xem")).font(.caption).foregroundStyle(.secondary)
                    }
                    if !grey, soon || v.runningOut {
                        HStack(spacing: 6) {
                            if soon { badge(L("⏰ Sắp hết hạn")) }
                            if v.runningOut { badge(L("🔥 Đã dùng \(v.used)%")) }
                        }
                        .padding(.top, 2)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 6)
                Text(targetLabel(v.item) + " ›").font(.caption.bold()).foregroundStyle(grey ? Color.secondary : orange)
            }
            .padding(12)
            .opacity(grey ? 0.6 : 1)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(grey ? Color.secondary.opacity(0.08) : orange.opacity(soon ? 0.20 : 0.10)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func badge(_ t: String) -> some View {
        Text(t).font(.caption2.weight(.semibold)).foregroundStyle(.orange)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.orange.opacity(0.16)))
    }

    private func targetLabel(_ i: VoucherItem) -> String {
        i.ownLink != nil ? L("Xem mã") : i.isVip ? L("Trang VIP") : L("Kho Voucher")
    }

    // Shopee's times are Vietnam time, whatever this device is set to.
    private func clock(_ d: Date) -> String {
        let c = Wallet.cal.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
    private func day(_ d: Date, _ now: Date) -> String {
        if Wallet.cal.isDate(d, inSameDayAs: now) { return L("hôm nay") }
        if Wallet.cal.isDate(d, inSameDayAs: now.addingTimeInterval(86400)) { return L("ngày mai") }
        let c = Wallet.cal.dateComponents([.day, .month], from: d)
        return String(format: "%02d/%02d", c.day ?? 0, c.month ?? 0)
    }
    private func left(_ from: Date, _ to: Date) -> String {
        let m = max(0, Int(to.timeIntervalSince(from) / 60))
        if m < 60 { return L("\(m) phút") }
        if m < 6 * 60, m % 60 > 0 { return L("\(m / 60) giờ \(m % 60) phút") }
        return m < 1440 ? L("\(m / 60) giờ") : L("\(m / 1440) ngày")
    }

    @ViewBuilder private func historyList(_ runs: [AutoReport]) -> some View {
        if runs.isEmpty {
            Text(L("Chưa có lần săn nào. Kết quả hiện ở đây sau mỗi khung săn (cần PC đang bật để tải về)."))
                .font(.callout).foregroundStyle(.secondary)
        }
        ForEach(runs) { r in
            Text("\(Lang.date(Date(timeIntervalSince1970: TimeInterval(r.time)), .abbreviated, .shortened)) · \(r.status == "ok" ? "✅" : "⚠️") \(r.task)")
                .font(.caption.bold()).foregroundStyle(.secondary).padding(.top, 8)
            if !r.message.isEmpty { Text(r.message).font(.caption).foregroundStyle(.secondary) }
            ForEach(r.items ?? [], id: \.self) { it in
                Button { openURL(it.target) } label: {
                    HStack {
                        Image(systemName: it.ok ? "checkmark.circle.fill" : "xmark.circle").foregroundStyle(it.ok ? Theme.on : .secondary)
                        VStack(alignment: .leading) {
                            Text(it.name).font(.callout.weight(.medium))
                            Text([it.value, it.min, it.expiry.flatMap { $0.isEmpty ? nil : L("HSD \($0)") }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Orange cart pill with a small wiggle every few seconds; still when "Reduce motion" is on.
private struct CartButton: View {
    let color: Color
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var angle = 0.0

    var body: some View {
        Button(action: action) {
            Label(L("Giỏ hàng"), systemImage: "cart.fill").font(.callout.bold()).foregroundStyle(.white)
                .padding(.horizontal, 18).padding(.vertical, 9)
                .background(Capsule().fill(color)).contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .rotationEffect(.degrees(angle))
        .task(id: still) {
            guard !still else { angle = 0; return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_600_000_000)
                for a in [-4.0, 4, -3, 3, 0] {
                    withAnimation(.easeInOut(duration: 0.12)) { angle = a }
                    try? await Task.sleep(nanoseconds: 120_000_000)
                }
            }
        }
    }
}
