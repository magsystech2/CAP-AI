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
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: UIFont(descriptor: UIFont.systemFont(ofSize: 32, weight: .medium).fontDescriptor.withDesign(.serif) ?? .preferredFontDescriptor(withTextStyle: .largeTitle), size: 32))]
    }

    @UIApplicationDelegateAdaptor(OpenedFiles.Delegate.self) private var delegate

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

    /// The page: cream, or near black.
    static let paper = pair(light: rgb(0.992, 0.980, 0.955), dark: rgb(0.043, 0.055, 0.067))
    static let surface = pair(light: rgb(1, 0.996, 0.984), dark: rgb(0.094, 0.102, 0.118))
    /// Cards and rows, a step lighter than the page.
    static let frost = pair(light: rgb(1, 0.996, 0.984), dark: rgb(0.094, 0.102, 0.118))
    /// A quiet fill for something inside a card or a bar.
    static let lift = pair(light: rgb(0.36, 0.24, 0.10, 0.075), dark: rgb(1, 0.95, 0.90, 0.08))
    /// A light touch behind the words of a floating bar. Any stronger and it stops looking like glass.
    static let glaze = pair(light: rgb(1, 0.99, 0.96, 0.82), dark: rgb(0.05, 0.06, 0.07, 0.70))
    static let ink = pair(light: rgb(0.125, 0.105, 0.090), dark: rgb(0.955, 0.945, 0.930))
    static let muted = pair(light: rgb(0.410, 0.365, 0.320), dark: rgb(0.690, 0.685, 0.680))
    static let hairline = pair(light: rgb(0.40, 0.27, 0.12, 0.18), dark: rgb(1, 0.95, 0.90, 0.13))
    /// Behind the picture in the Mac editor.
    static let stage = pair(light: rgb(0.957, 0.937, 0.905), dark: rgb(0.027, 0.035, 0.043))
    /// Play, and what is picked in a row of choices.
    static let ivory = pair(light: rgb(0.495, 0.310, 0.120), dark: rgb(0.900, 0.665, 0.450))
    static let onIvory = pair(light: rgb(1, 0.985, 0.955), dark: rgb(0.100, 0.065, 0.040))
    /// The accent, for what is chosen, cut or linked. Deeper on a light page, to stay readable.
    static let brass = pair(light: rgb(0.500, 0.300, 0.100), dark: rgb(0.910, 0.675, 0.460))
    /// Behind the chosen tab.
    static let chosen = pair(light: rgb(0.955, 0.920, 0.865), dark: rgb(0.165, 0.135, 0.115))
    static let brassSoft = pair(light: rgb(0.965, 0.925, 0.835), dark: rgb(0.215, 0.160, 0.120))
    /// The sound wave drawn over pictures.
    static let onFilm = Color(red: 0.93, green: 0.80, blue: 0.60)
    /// For large marks and icons, where it needn't carry small words.
    static let gold = pair(light: rgb(0.690, 0.530, 0.250), dark: rgb(0.880, 0.640, 0.430))
    /// The gold or copper of every main button, with white words.
    static let walnut = pair(light: rgb(0.665, 0.505, 0.225), dark: rgb(0.655, 0.425, 0.250))
}

extension View {
    /// The one main button of a screen.
    func mainButton() -> some View { buttonStyle(GlossButton(strong: true)) }
    /// Any other large button.
    func plainButton() -> some View { buttonStyle(GlossButton(strong: false)) }
}

/// A flat button with softly rounded corners.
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
                .gloss(strong && enabled, in: .rect(cornerRadius: 12))
                .opacity(enabled ? 1 : 0.7)
                .environment(\.sunk, configuration.isPressed).animation(still ? nil : .snappy(duration: 0.15), value: configuration.isPressed)
                .contentShape(.rect(cornerRadius: 12))
        }
    }
}

extension View {
    /// The face of the buttons: solid walnut, or paper with a fine line round it.
    func gloss(_ strong: Bool, in shape: some InsettableShape) -> some View { modifier(Gloss(strong: strong, shape: shape)) }
}

private struct Gloss<S: InsettableShape>: ViewModifier {
    let strong: Bool
    let shape: S
    @Environment(\.colorScheme) private var scheme
    @Environment(\.sunk) private var sunk
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        if contrast == .increased {
            content.background(strong ? Color.walnut : Color.surface, in: shape)
                .overlay { shape.strokeBorder(Color.ink, lineWidth: sunk ? 3 : 1).allowsHitTesting(false) }
        } else {
            content.background { face }.scaleEffect(sunk ? 0.98 : 1)
        }
    }

    private var face: some View {
        shape.fill(strong ? Color.walnut : Color.surface)
            .shadow(color: .black.opacity(scheme == .light ? (strong ? 0.16 : 0.05) : 0), radius: sunk ? 1 : 3, y: sunk ? 0 : 1.5)
            .overlay { if !strong { shape.strokeBorder(Color.hairline, lineWidth: 1) } }
    }
}

extension View {
    /// The same face in one solid color.
    func polished(_ color: Color, in shape: some InsettableShape) -> some View {
        background { shape.fill(color).shadow(color: .black.opacity(0.12), radius: 3, y: 1.5) }
    }
}

extension EnvironmentValues {
    /// Whether the button around this is held down.
    @Entry var sunk = false
}

/// For buttons that draw their own face: it gives a little while held.
struct SinkButton: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var still
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.environment(\.sunk, configuration.isPressed && !still).animation(still ? nil : .snappy(duration: 0.15), value: configuration.isPressed)
    }
}

extension Font {
    /// Headings, in the serif of the name.
    static func display(_ style: Font.TextStyle, _ weight: Font.Weight = .medium) -> Font { .system(style, design: .serif, weight: weight) }
}

func clock(_ seconds: Double) -> String {
    let whole = Int(max(0, seconds).rounded())
    return "\(whole / 60):" + String(format: "%02d", whole % 60)
}

func cutLine(_ before: Double, _ after: Double) -> String {
    clock(before) == clock(after) ? "\(clock(before)), nothing cut" : "\(clock(before)) cut to \(clock(after))"
}
