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

/// Vouchers Claude saved (from the PC's reports).
struct VouchersView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("Voucher đã nhận")).font(.title3.bold())
                Spacer()
                Button { Task { await model.refreshAuto() } } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.borderless)
            }
            let runs = model.reports.filter { $0.task.contains("Shopee") || $0.task.contains("VIP") }
            if runs.isEmpty {
                Text(L("Chưa có lần săn nào. Kết quả hiện ở đây sau mỗi khung săn (cần PC đang bật để tải về)."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            List {
                ForEach(runs) { r in
                    Section {
                        if !r.message.isEmpty { Text(r.message).font(.caption).foregroundStyle(.secondary) }
                        ForEach(r.items ?? [], id: \.self) { it in
                            Button { openURL(URL(string: "https://shopee.vn/cart")!) } label: {
                                HStack {
                                    Image(systemName: it.status == "ok" ? "checkmark.circle.fill" : "xmark.circle")
                                        .foregroundStyle(it.status == "ok" ? Theme.on : .secondary)
                                    VStack(alignment: .leading) {
                                        Text(it.name).font(.callout.weight(.medium))
                                        Text([it.value, it.min, it.expiry.map { L("HSD \($0)") }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Text("\(Lang.date(Date(timeIntervalSince1970: TimeInterval(r.time)), .abbreviated, .shortened)) · \(r.status == "ok" ? "✅" : "⚠️") \(r.task)")
                    }
                }
            }
            HStack { Text(L("Bấm vào mã để mở giỏ hàng Shopee.")).font(.caption).foregroundStyle(.secondary); Spacer(); Button(L("Đóng")) { dismiss() } }
        }
        .padding(20)
        .frame(minWidth: 460, minHeight: 560)
    }
}
