import SwiftUI

enum Theme {
    static let on = Color(red: 0.13, green: 0.77, blue: 0.37)
    static let starting = Color(red: 0.96, green: 0.62, blue: 0.04)
    static let off = Color(red: 0.39, green: 0.45, blue: 0.55)
    static let accent = Color("AccentColor")
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

extension View {
    /// Liquid Glass on macOS 26 / iOS 26 (built with Xcode 26); frosted material with a hairline edge before that.
    @ViewBuilder func glassSurface<S: Shape>(_ shape: S, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, iOS 26.0, *) {
            self.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            self.background(.regularMaterial, in: shape).overlay(shape.stroke(.primary.opacity(0.07)))
        }
        #else
        self.background(.regularMaterial, in: shape).overlay(shape.stroke(.primary.opacity(0.07)))
        #endif
    }

    /// Glass buttons where the system has them, bordered otherwise.
    @ViewBuilder func glassButton() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, iOS 26.0, *) { self.buttonStyle(.glass) } else { self.buttonStyle(.bordered) }
        #else
        self.buttonStyle(.bordered)
        #endif
    }
}

/// A small "?" next to a title: hover (Mac) or tap (iPhone) shows the explanation, so the screen stays clean.
struct InfoTip: View {
    let text: String
    @State private var show = false
    @State private var hovering = false

    init(_ text: String) { self.text = text }

    var body: some View {
        Image(systemName: "questionmark.circle")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(hovering || show ? Color.accentColor : .secondary)
            .contentShape(Circle())
            .accessibilityLabel("Giải thích")
            .accessibilityHint(text)
            #if os(macOS)
            .onHover { h in
                hovering = h
                if h {
                    show = true
                } else {
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 180_000_000)
                        if !hovering { show = false }
                    }
                }
            }
            #endif
            .onTapGesture { show.toggle() }
            .popover(isPresented: $show, arrowEdge: .bottom) {
                TipBubble(text: text)
            }
    }
}

private struct TipBubble: View {
    let text: String
    var body: some View {
        let t = Text(text)
            .font(.callout)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 300, alignment: .leading)
            .padding(14)
        #if os(iOS)
        if #available(iOS 16.4, *) { t.presentationCompactAdaptation(.popover) } else { t }
        #else
        t
        #endif
    }
}

/// Title + "?" tip, for section headers and card titles.
struct TipTitle: View {
    let title: String
    var systemImage: String? = nil
    let tip: String
    var font: Font? = nil

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if let systemImage { Label(title, systemImage: systemImage) } else { Text(title) }
            }
            .font(font)
            InfoTip(tip)
        }
    }
}

func fmtDuration(_ sec: Int64) -> String {
    let h = sec / 3600, m = sec % 3600 / 60
    return h > 0 ? "\(h) giờ \(m) phút" : "\(m) phút"
}
