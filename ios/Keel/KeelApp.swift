import AVFoundation
import SwiftUI

@main
struct KeelApp: App {
    @State private var library = Library()

    init() { try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback) }

    var body: some Scene {
        WindowGroup { HomeView().environment(library).preferredColorScheme(.light).tint(Color.brass) }
    }
}

extension Color {
    static let paper = Color(red: 0.955, green: 0.957, blue: 0.965)
    static let surface = Color.white
    /// Cards and rows, which let a little of the backdrop through.
    static let frost = Color.white.opacity(0.74)
    static let ink = Color(red: 0.09, green: 0.09, blue: 0.11)
    static let muted = Color(red: 0.37, green: 0.38, blue: 0.42)
    static let hairline = Color(red: 0.84, green: 0.85, blue: 0.87)
    /// The orange of the dot in the icon. White text on it reads at 4.5 to 1.
    static let brass = Color(red: 0.84, green: 0.26, blue: 0.03)
    /// The sound wave drawn over pictures.
    static let onFilm = Color(red: 1.0, green: 0.72, blue: 0.55)
    static let brassSoft = Color(red: 1.0, green: 0.925, blue: 0.885)
}

func clock(_ seconds: Double) -> String {
    let whole = Int(max(0, seconds).rounded())
    return "\(whole / 60):" + String(format: "%02d", whole % 60)
}

func cutLine(_ before: Double, _ after: Double) -> String {
    clock(before) == clock(after) ? "\(clock(before)), nothing cut" : "\(clock(before)) cut to \(clock(after))"
}
