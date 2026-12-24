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
    static let paper = Color(red: 248.0 / 255, green: 248.0 / 255, blue: 252.0 / 255)
    static let surface = Color.white
    static let ink = Color(red: 23.0 / 255, green: 23.0 / 255, blue: 43.0 / 255)
    static let muted = Color(red: 0.37, green: 0.38, blue: 0.42)
    static let hairline = Color(red: 0.84, green: 0.85, blue: 0.87)
    // Bright colors for decorative marks. Deeper variants for accessible controls.
    static let sunset = Color(red: 1, green: 107.0 / 255, blue: 53.0 / 255)
    static let iris = Color(red: 121.0 / 255, green: 87.0 / 255, blue: 1)
    static let brass = Color(red: 194.0 / 255, green: 61.0 / 255, blue: 8)
    static let studioViolet = Color(red: 90.0 / 255, green: 52.0 / 255, blue: 196.0 / 255)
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
