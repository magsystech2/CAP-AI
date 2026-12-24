import AVFoundation
import SwiftUI

@main
struct KeelApp: App {
    @State private var library = Library()

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: .systemFont(ofSize: 29, weight: .bold, width: .expanded))]
    }

    var body: some Scene {
        WindowGroup { HomeView().environment(library).preferredColorScheme(.dark).tint(Color.ivory).toggleStyle(SwitchToggleStyle(tint: .brass)) }
    }
}

extension Color {
    /// Almost black, so the pictures are the brightest thing on the screen.
    static let paper = Color(red: 0.039, green: 0.037, blue: 0.045)
    static let surface = Color(red: 0.10, green: 0.098, blue: 0.115)
    /// Cards and rows, a step lighter than the page.
    static let frost = Color.white.opacity(0.07)
    static let ink = Color(red: 0.97, green: 0.957, blue: 0.937)
    static let muted = Color(red: 0.68, green: 0.665, blue: 0.655)
    static let hairline = Color.white.opacity(0.13)
    /// The one main button of a screen is ivory, with dark words.
    static let ivory = Color(red: 0.97, green: 0.957, blue: 0.937)
    static let onIvory = Color(red: 0.07, green: 0.066, blue: 0.078)
    /// The ember of the icon. An accent only: what is chosen, cut or recording.
    static let brass = Color(red: 1, green: 0.50, blue: 0.27)
    /// The sound wave drawn over pictures.
    static let onFilm = Color(red: 1.0, green: 0.72, blue: 0.55)
    static let brassSoft = Color(red: 1, green: 0.50, blue: 0.27).opacity(0.16)
}

extension View {
    /// The one main button of a screen.
    func mainButton() -> some View { buttonStyle(.glassProminent).tint(Color.ivory).foregroundStyle(Color.onIvory) }
}

extension Font {
    /// Wide letters for headings, the app's own voice.
    static func display(_ style: Font.TextStyle, _ weight: Font.Weight = .bold) -> Font { .system(style, weight: weight).width(.expanded) }
}

func clock(_ seconds: Double) -> String {
    let whole = Int(max(0, seconds).rounded())
    return "\(whole / 60):" + String(format: "%02d", whole % 60)
}

func cutLine(_ before: Double, _ after: Double) -> String {
    clock(before) == clock(after) ? "\(clock(before)), nothing cut" : "\(clock(before)) cut to \(clock(after))"
}
