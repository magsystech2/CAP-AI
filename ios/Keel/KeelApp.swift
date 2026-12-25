import AVFoundation
import SwiftUI

@main
struct KeelApp: App {
    @State private var library = Library()
    @AppStorage(Appearance.key) private var look = Appearance.light

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        #if targetEnvironment(macCatalyst)
        UINavigationBar.appearance().preferredBehavioralStyle = .pad // or a page's own buttons go to a window bar that isn't there
        #endif
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: .systemFont(ofSize: 32, weight: .bold))]
    }

    var body: some Scene {
        WindowGroup { HomeView().sharing(library).preferredColorScheme(look.scheme).macWindow() }
            #if targetEnvironment(macCatalyst)
            .defaultSize(width: 1240, height: 860)
            .commands { MenuCommands() }
            #endif
    }
}

/// How the app looks. It starts light.
enum Appearance: String, CaseIterable {
    case light = "Light", dark = "Dark", system = "Match iPhone"
    var title: String { self == .system ? "Match \(thisDevice)" : rawValue }
    static let key = "appearance"
    var scheme: ColorScheme? { switch self { case .light: .light; case .dark: .dark; case .system: nil } }
}

extension Color {
    /// One color for each look.
    private static func pair(light: UIColor, dark: UIColor) -> Color { Color(uiColor: UIColor { $0.userInterfaceStyle == .light ? light : dark }) }
    private static func rgb(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) -> UIColor { UIColor(red: red, green: green, blue: blue, alpha: alpha) }

    /// The page. Almost black or a warm white, so the pictures carry the color.
    static let paper = pair(light: rgb(0.972, 0.968, 0.98), dark: rgb(0.039, 0.037, 0.045))
    static let surface = pair(light: rgb(1, 1, 1), dark: rgb(0.10, 0.098, 0.115))
    /// Cards and rows, a step lighter than the page.
    static let frost = pair(light: rgb(1, 1, 1, 0.85), dark: rgb(1, 1, 1, 0.07))
    /// A quiet fill for something inside a card or a bar.
    static let lift = pair(light: rgb(0.07, 0.06, 0.08, 0.065), dark: rgb(1, 1, 1, 0.10))
    /// A light touch behind the words of a floating bar. Any stronger and it stops looking like glass.
    static let glaze = pair(light: rgb(1, 1, 1, 0.30), dark: rgb(0, 0, 0, 0.30))
    static let ink = pair(light: rgb(0.105, 0.105, 0.155), dark: rgb(0.97, 0.957, 0.937))
    static let muted = pair(light: rgb(0.40, 0.385, 0.40), dark: rgb(0.68, 0.665, 0.655))
    static let hairline = pair(light: rgb(0.07, 0.06, 0.08, 0.11), dark: rgb(1, 1, 1, 0.13))
    /// The one main button of a screen: ivory with dark words, or the reverse on a light page.
    static let ivory = pair(light: rgb(0.105, 0.11, 0.16), dark: rgb(0.97, 0.957, 0.937))
    static let onIvory = pair(light: rgb(0.98, 0.97, 0.955), dark: rgb(0.07, 0.066, 0.078))
    /// The ember of the icon. An accent only: what is chosen, cut or recording. Deeper on a light page, to stay readable.
    static let brass = pair(light: rgb(0.68, 0.21, 0.05), dark: rgb(1, 0.50, 0.27))
    /// Behind the chosen tab, solid enough for its orange name to read over warm pictures.
    static let chosen = pair(light: rgb(1, 0.90, 0.84, 0.88), dark: rgb(0.24, 0.12, 0.08, 0.85))
    static let brassSoft = pair(light: rgb(1, 0.50, 0.20, 0.20), dark: rgb(1, 0.50, 0.27, 0.16))
    /// The sound wave drawn over pictures.
    static let onFilm = Color(red: 1.0, green: 0.72, blue: 0.55)
}

extension LinearGradient {
    /// Night into ember, for the first thing to do.
    static let dusk = LinearGradient(stops: [.init(color: Color(red: 0.10, green: 0.11, blue: 0.16), location: 0.2), .init(color: Color(red: 0.27, green: 0.14, blue: 0.23), location: 0.56), .init(color: Color(red: 0.92, green: 0.33, blue: 0.13), location: 1)], startPoint: .init(x: 0.1, y: 0.1), endPoint: .init(x: 1, y: 1))
    /// The film button.
    static let ember = LinearGradient(colors: [Color(red: 1, green: 0.54, blue: 0.25), Color(red: 0.92, green: 0.34, blue: 0.08)], startPoint: .top, endPoint: .bottom)
}

extension View {
    /// The one main button of a screen.
    func mainButton() -> some View { buttonStyle(GlossButton(strong: true)) }
    /// Any other large button.
    func plainButton() -> some View { buttonStyle(GlossButton(strong: false)) }
}

/// A raised, glossy pill: light along the top edge, a side you can see, and a shadow under it.
struct GlossButton: ButtonStyle {
    let strong: Bool
    func makeBody(configuration: Configuration) -> some View { Pill(configuration: configuration, strong: strong) }

    private struct Pill: View {
        let configuration: Configuration
        let strong: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var still
        var body: some View {
            configuration.label.font(.headline).foregroundStyle(!enabled ? Color.muted : strong ? .white : Color.ink)
                .padding(.horizontal, 20).padding(.vertical, 8).frame(minHeight: 48)
                .gloss(strong && enabled, in: .capsule)
                .opacity(enabled ? 1 : 0.7)
                .environment(\.sunk, configuration.isPressed).animation(still ? nil : .snappy(duration: 0.15), value: configuration.isPressed)
                .contentShape(.capsule)
        }
    }
}

extension View {
    /// The raised, shiny face of the buttons, in the app's orange or in pale glass.
    func gloss(_ strong: Bool, in shape: some InsettableShape) -> some View { modifier(Gloss(strong: strong, shape: shape)) }
}

private struct Gloss<S: InsettableShape>: ViewModifier {
    let strong: Bool
    let shape: S
    @Environment(\.colorScheme) private var scheme
    @Environment(\.sunk) private var sunk
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        let light = scheme == .light, drop: CGFloat = sunk ? 1 : 4
        if contrast == .increased {
            content.background(strong ? Color(red: 0.63, green: 0.18, blue: 0.03) : Color.surface, in: shape)
                .overlay { shape.strokeBorder(Color.ink, lineWidth: sunk ? 3 : 1).allowsHitTesting(false) }
        } else {
            glossy(content, light: light, drop: drop)
        }
    }

    private func glossy(_ content: Content, light: Bool, drop: CGFloat) -> some View {
        content.offset(y: sunk ? 3 : 0).background {
            ZStack {
                // The side of the button, seen under its face.
                shape.fill(strong ? Color(red: 0.50, green: 0.13, blue: 0.02) : light ? Color(red: 0.76, green: 0.75, blue: 0.82) : Color(red: 0.03, green: 0.03, blue: 0.045))
                    .offset(y: 4)
                    .shadow(color: strong ? Color(red: 0.86, green: 0.32, blue: 0.10).opacity(0.38) : Color(red: 0.16, green: 0.12, blue: 0.30).opacity(light ? 0.20 : 0.6), radius: sunk ? 4 : 11, y: sunk ? 2 : 8)
                shape.fill(face(light))
                    .overlay { shape.inset(by: 1.5).fill(LinearGradient(colors: [.white.opacity(strong ? 0.34 : light ? 1 : 0.14), .clear], startPoint: .top, endPoint: .center)) }
                    // Shade gathers inside the lower edge, which rounds the face off.
                    .overlay { shape.fill(.clear.shadow(.inner(color: .black.opacity(strong ? 0.28 : light ? 0.10 : 0.35), radius: 5, y: -4))).allowsHitTesting(false) }
                    .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(strong ? 0.75 : light ? 1 : 0.45), .white.opacity(light ? 0.4 : 0.06)], startPoint: .top, endPoint: .bottom), lineWidth: 1.2) }
                    .offset(y: 4 - drop)
            }
        }
    }
    private func face(_ light: Bool) -> LinearGradient {
        let colors = strong ? [Color(red: 0.90, green: 0.39, blue: 0.15), Color(red: 0.74, green: 0.23, blue: 0.05)]
            : light ? [.white, Color(red: 0.91, green: 0.91, blue: 0.95)] : [Color(red: 0.27, green: 0.26, blue: 0.31), Color(red: 0.14, green: 0.135, blue: 0.17)]
        return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
    }
}

extension EnvironmentValues {
    /// Whether the button around this is held down.
    @Entry var sunk = false
}

/// For buttons that draw their own face: it sinks while held.
struct SinkButton: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var still
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.environment(\.sunk, configuration.isPressed && !still).animation(still ? nil : .snappy(duration: 0.15), value: configuration.isPressed)
    }
}

extension Font {
    /// Headings.
    static func display(_ style: Font.TextStyle, _ weight: Font.Weight = .bold) -> Font { .system(style, weight: weight) }
}

func clock(_ seconds: Double) -> String {
    let whole = Int(max(0, seconds).rounded())
    return "\(whole / 60):" + String(format: "%02d", whole % 60)
}

func cutLine(_ before: Double, _ after: Double) -> String {
    clock(before) == clock(after) ? "\(clock(before)), nothing cut" : "\(clock(before)) cut to \(clock(after))"
}
