import SwiftUI

/// Settings → Giao diện: mascot/Dock icon by occasion (auto by date like Stark Link), or a fixed one.
struct ThemeSection: View {
    @EnvironmentObject var model: AppModel
    @State private var mode = ThemeStore.mode
    @State private var hasBirthday = !ThemeStore.birthday.isEmpty
    @State private var birthday: Date = {
        let p = ThemeStore.birthdayParts ?? (1, 1)
        return Calendar.current.date(from: DateComponents(year: 2000, month: p.month, day: p.day)) ?? Date()
    }()

    private let columns = [GridItem(.adaptive(minimum: 58, maximum: 70), spacing: 10)]

    var body: some View {
        Section {
            LazyVGrid(columns: columns, spacing: 10) {
                cell(key: "auto", image: OccasionCalendar.auto(birthday: ThemeStore.birthdayParts).imageName, label: "Tự động")
                ForEach(Occasion.allCases) { o in cell(key: o.rawValue, image: o.imageName, label: o.title) }
            }
            .padding(.vertical, 4)
            Toggle("Ngày sinh nhật (hiện mèo sinh nhật)", isOn: $hasBirthday)
                .onChange(of: hasBirthday) { _ in save() }
            if hasBirthday {
                DatePicker("Ngày", selection: $birthday, displayedComponents: .date)
                    .onChange(of: birthday) { _ in save() }
            }
        } header: {
            Text("Giao diện")
        } footer: {
            Text("Tự động: đổi mèo và icon trên Dock theo dịp lễ, mùa trong năm (Tết, Trung thu, Giáng sinh, 20/10…).")
        }
    }

    private func cell(key: String, image: String, label: String) -> some View {
        let selected = mode == key
        return Button {
            mode = key
            save()
        } label: {
            VStack(spacing: 4) {
                ZStack(alignment: .topTrailing) {
                    Image(image).resizable().scaledToFit().frame(width: 52, height: 52)
                    if key == "auto" {
                        Text("A").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 16, height: 16).background(Color.accentColor, in: Circle()).offset(x: 3, y: -3)
                    }
                }
                .padding(3)
                .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .stroke(selected ? Color.accentColor : .clear, lineWidth: 2.5))
                Text(label).font(.system(size: 9)).lineLimit(1).foregroundStyle(selected ? .primary : .secondary)
            }
        }
        .buttonStyle(.plain)
        .help(label)
    }

    private func save() {
        ThemeStore.mode = mode
        if hasBirthday {
            let c = Calendar.current.dateComponents([.month, .day], from: birthday)
            ThemeStore.birthday = String(format: "%02d-%02d", c.month ?? 1, c.day ?? 1)
        } else {
            ThemeStore.birthday = ""
        }
        model.applyTheme()
    }
}
