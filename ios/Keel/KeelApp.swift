import AVFoundation
import SwiftUI

@main
struct KeelApp: App {
    @State private var library = Library()

    init() { try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback) }

    var body: some Scene {
        WindowGroup { HomeView().environment(library) }
    }
}

extension Color {
    static let paper = Color(red: 0.937, green: 0.918, blue: 0.882)
    static let surface = Color(red: 0.984, green: 0.973, blue: 0.953)
    static let ink = Color(red: 0.110, green: 0.098, blue: 0.082)
    static let muted = Color(red: 0.431, green: 0.404, blue: 0.373)
    static let hairline = Color(red: 0.890, green: 0.855, blue: 0.804)
    static let brass = Color.accentColor
    static let brassSoft = Color(red: 0.953, green: 0.902, blue: 0.847)
}

func clock(_ seconds: Double) -> String {
    let whole = Int(max(0, seconds).rounded())
    return "\(whole / 60):" + String(format: "%02d", whole % 60)
}

func cutLine(_ before: Double, _ after: Double) -> String {
    clock(before) == clock(after) ? "\(clock(before)), nothing cut" : "\(clock(before)) cut to \(clock(after))"
}
