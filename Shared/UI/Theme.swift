import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Colours taken from the app logo (glassy lavender paw on deep navy).
enum Brand {
    static let night = Color(red: 0.051, green: 0.055, blue: 0.165)    // #0D0E2A
    static let navy = Color(red: 0.110, green: 0.102, blue: 0.263)     // #1C1A43
    static let indigo = Color(red: 0.337, green: 0.271, blue: 0.808)   // #5645CE
    static let periwinkle = Color(red: 0.494, green: 0.514, blue: 0.882) // #7E83E1
    static let blue = Color(red: 0.463, green: 0.655, blue: 0.984)     // #76A7FB
    static let violet = Color(red: 0.608, green: 0.420, blue: 0.949)   // #9B6BF2
    static let lilac = Color(red: 0.855, green: 0.604, blue: 0.992)    // #DA9AFD
    static let mist = Color(red: 0.953, green: 0.945, blue: 1.0)       // #F3F1FF
    static let gradient = LinearGradient(colors: [blue, indigo, violet], startPoint: .topLeading, endPoint: .bottomTrailing)
    /// The bright blue of selected tabs and switches in the mockup.
    static let action = Color(red: 0.30, green: 0.49, blue: 1.0)      // #4D7DFF
    static let pill = LinearGradient(colors: [Color(red: 0.30, green: 0.53, blue: 1.0), Color(red: 0.36, green: 0.36, blue: 0.96)],
                                     startPoint: .leading, endPoint: .trailing)
}

/// Sáng / Tối / Theo hệ thống (footer switch + Cài đặt chung).
enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { switch self { case .system: L("Theo hệ thống"); case .light: L("Sáng"); case .dark: L("Tối") } }
    var scheme: ColorScheme? { switch self { case .system: nil; case .light: .light; case .dark: .dark } }
}

enum Theme {
    static let on = Color(red: 0.24, green: 0.84, blue: 0.66)        // mint, sits well next to the blues
    static let starting = Color(red: 0.96, green: 0.69, blue: 0.30)
    static let off = Color(red: 0.54, green: 0.56, blue: 0.72)       // lavender grey
    static let accent = Color("AccentColor")
}

/// Window backdrop: deep navy (dark) or misty lavender (light) with two soft light pools, like the logo's waves.
struct BrandBackground: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        ZStack {
            LinearGradient(colors: dark ? [Color(red: 0.17, green: 0.18, blue: 0.37), Color(red: 0.11, green: 0.12, blue: 0.26)]
                                        : [Color(red: 0.95, green: 0.95, blue: 1.0), Color(red: 0.87, green: 0.89, blue: 0.98)],
                           startPoint: .top, endPoint: .bottom)
            Circle().fill(Brand.blue.opacity(dark ? 0.20 : 0.30)).frame(width: 360, height: 360)
                .blur(radius: 110).offset(x: -150, y: -260)
            Circle().fill(Brand.violet.opacity(dark ? 0.22 : 0.22)).frame(width: 340, height: 340)
                .blur(radius: 110).offset(x: 160, y: 300)
        }
        .ignoresSafeArea()
    }
}

/// Frosted panel of the mockup: translucent navy on dark, milky white on light, hairline edge.
private struct PanelBackground<S: Shape>: ViewModifier {
    let shape: S
    let inner: Bool
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let dark = scheme == .dark
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(dark ? Color(red: 0.24, green: 0.25, blue: 0.47).opacity(inner ? 0.55 : 0.62)
                                    : Color.white.opacity(inner ? 0.62 : 0.72))
                }
                .shadow(color: (dark ? Color.black : Brand.indigo).opacity(inner ? 0 : (dark ? 0.18 : 0.08)), radius: 12, y: 6)
            }
            .overlay(shape.stroke(dark ? Color.white.opacity(0.08) : Color.white.opacity(0.9), lineWidth: 1))
    }
}

/// Sun ⇄ moon switch from the mockup's footer.
struct ThemeSwitch: View {
    @Binding var appearance: Appearance
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        Button {
            appearance = dark ? .light : .dark
        } label: {
            ZStack(alignment: dark ? .trailing : .leading) {
                Capsule().fill(dark ? Color(red: 0.13, green: 0.14, blue: 0.30) : Color.white.opacity(0.9))
                    .overlay(Capsule().stroke(dark ? Color.white.opacity(0.1) : Brand.indigo.opacity(0.12)))
                HStack {
                    Image(systemName: "sun.max.fill").foregroundStyle(.orange)
                    Spacer()
                    Image(systemName: "moon.fill").foregroundStyle(dark ? .white : Brand.indigo.opacity(0.6))
                }
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 10)
                Circle()
                    .fill(dark ? AnyShapeStyle(Brand.pill) : AnyShapeStyle(Color.white))
                    .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
                    .padding(3)
                    .frame(width: 34)
                    .overlay(Image(systemName: dark ? "moon.fill" : "sun.max.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(dark ? .white : .orange))
            }
            .frame(width: 84, height: 34)
            .animation(.spring(response: 0.35, dampingFraction: 0.7), value: dark)
        }
        .buttonStyle(BubbleButtonStyle())
        .help(dark ? L("Chuyển sang giao diện sáng") : L("Chuyển sang giao diện tối"))
    }
}

/// UpBro | AutoBro tabs: a frosted track with a sliding blue pill.
struct PillTabs: View {
    @Binding var selection: Int
    let items: [(title: String, icon: String)]
    @Namespace private var ns
    var body: some View {
        HStack(spacing: 4) {
            ForEach(items.indices, id: \.self) { i in
                let on = selection == i
                Button {
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.75)) { selection = i }
                } label: {
                    Label(items[i].title, systemImage: items[i].icon)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(on ? Color.white : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background {
                            if on {
                                Capsule().fill(Brand.pill)
                                    .shadow(color: Brand.action.opacity(0.45), radius: 10, y: 4)
                                    .matchedGeometryEffect(id: "pill", in: ns)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(BubbleButtonStyle())
            }
        }
        .padding(4)
        .glassSurface(Capsule())
    }
}

/// Card title row: icon + title + optional trailing control.
struct PanelHeader<Trailing: View>: View {
    let icon: String
    let title: String
    var tip: String? = nil
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Brand.action)
                .frame(width: 24)
            Text(title).font(.headline)
            if let tip { InfoTip(tip) }
            Spacer(minLength: 0)
            trailing
        }
    }
}

extension PanelHeader where Trailing == EmptyView {
    init(icon: String, title: String, tip: String? = nil) {
        self.init(icon: icon, title: title, tip: tip) { EmptyView() }
    }
}

/// A light tap you can feel: trackpad (Force Touch) on Mac, Taptic Engine on iPhone.
enum Haptics {
    static func tap() {
        #if os(macOS)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        #else
        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.8)
        #endif
    }
    static func release() {
        #if os(macOS)
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        #else
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.5)
        #endif
    }
}

/// "Water bubble" press: squishes on press, springs back with a little wobble, a ripple spreads from the
/// middle, and a soft tap is felt. On Mac, hovering lifts it slightly.
struct BubbleButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat? = nil   // nil = capsule; keeps the ripple inside the button
    var ring = false                   // true: an open water ring that spreads past the edge (round buttons)
    func makeBody(configuration: Configuration) -> some View {
        BubbleBody(label: configuration.label, isPressed: configuration.isPressed, cornerRadius: cornerRadius, ring: ring)
    }
}

/// Secondary buttons: a glass pill (or a gradient pill when prominent) with the bubble press.
struct BubblePill: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        BubbleBody(label: PillLabel(label: configuration.label, prominent: prominent),
                   isPressed: configuration.isPressed, cornerRadius: nil, ring: false)
    }
}

private struct PillLabel<L: View>: View {
    let label: L
    let prominent: Bool
    var body: some View {
        label
            .font(.callout.weight(.medium))
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background { if prominent { Capsule().fill(Brand.pill) } }
            .glassSurface(Capsule(), interactive: true)
            .contentShape(Capsule())
    }
}

private struct BubbleBody<L: View>: View {
    let label: L
    let isPressed: Bool
    let cornerRadius: CGFloat?
    let ring: Bool
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false
    @State private var wave = 0

    var body: some View {
        label
            .overlay { ripple.allowsHitTesting(false) }
            .scaleEffect(isPressed ? 0.92 : (hovering && enabled ? 1.025 : 1))
            .brightness(isPressed ? 0.05 : 0)
            .opacity(enabled ? 1 : 0.5)
            .animation(isPressed ? .spring(response: 0.22, dampingFraction: 0.62)
                                 : .spring(response: 0.42, dampingFraction: 0.45), value: isPressed)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: hovering)
            #if os(macOS)
            .onHover { hovering = $0 }
            #endif
            .onChange(of: isPressed) { pressed in
                if pressed { wave += 1; Haptics.tap() } else { Haptics.release() }
            }
    }

    @ViewBuilder private var ripple: some View {
        if ring {
            RippleRing(trigger: wave)
        } else if let cornerRadius {
            RippleFill(trigger: wave).clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            RippleFill(trigger: wave).clipShape(Capsule())
        }
    }
}

private struct RippleFill: View {
    let trigger: Int
    @State private var spread = true
    var body: some View {
        GeometryReader { g in
            let d = max(g.size.width, g.size.height) * 1.5
            Circle()
                .fill(RadialGradient(colors: [.white.opacity(0.45), .white.opacity(0)], center: .center, startRadius: 0, endRadius: d / 2))
                .frame(width: d, height: d)
                .scaleEffect(spread ? 1 : 0.05)
                .opacity(spread ? 0 : 1)
                .position(x: g.size.width / 2, y: g.size.height / 2)
        }
        .onChange(of: trigger) { _ in restart() }
    }
    private func restart() {
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { spread = false }
        DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.65)) { spread = true } }
    }
}

private struct RippleRing: View {
    let trigger: Int
    @State private var spread = true
    var body: some View {
        Circle()
            .stroke(Brand.lilac.opacity(0.9), lineWidth: 3)
            .scaleEffect(spread ? 1.55 : 0.85)
            .opacity(spread ? 0 : 0.9)
            .onChange(of: trigger) { _ in
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { spread = false }
                DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.8)) { spread = true } }
            }
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

extension View {
    /// The mockup's frosted panel (kept under the old name so every screen uses it).
    func glassSurface<S: Shape>(_ shape: S, interactive: Bool = false) -> some View {
        modifier(PanelBackground(shape: shape, inner: false))
    }

    /// A panel inside a panel (slightly lighter, no shadow).
    func innerPanel(_ radius: CGFloat = 18) -> some View {
        modifier(PanelBackground(shape: RoundedRectangle(cornerRadius: radius, style: .continuous), inner: true))
    }

    /// Glass pill buttons with the water-bubble press.
    func glassButton(prominent: Bool = false) -> some View {
        self.buttonStyle(BubblePill(prominent: prominent))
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
            .accessibilityLabel(L("Giải thích"))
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
    return h > 0 ? L("\(h) giờ \(m) phút") : L("\(m) phút")
}
