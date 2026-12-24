import AVFoundation
import SwiftUI

@main
struct KeelApp: App {
    @State private var library = Library()

    init() { try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback) }

    var body: some Scene {
        WindowGroup { HomeView().environment(library).preferredColorScheme(.dark).tint(Color.brass) }
    }
}

extension Color {
    static let periwinkle = Color(red: 0.66, green: 0.63, blue: 1)
    static let paper = Color(red: 0.047, green: 0.055, blue: 0.078)
    static let surface = Color(red: 0.094, green: 0.108, blue: 0.145)
    static let ink = Color(white: 0.97)
    static let muted = Color(red: 0.69, green: 0.73, blue: 0.81)
    static let hairline = Color(white: 0.26)
    static let brass = Color(red: 0.41, green: 0.82, blue: 0.96)
    static let brassSoft = Color(red: 0.08, green: 0.19, blue: 0.25)
}

func clock(_ seconds: Double) -> String {
    let whole = Int(max(0, seconds).rounded())
    return "\(whole / 60):" + String(format: "%02d", whole % 60)
}

func cutLine(_ before: Double, _ after: Double) -> String {
    clock(before) == clock(after) ? "\(clock(before)), nothing cut" : "\(clock(before)) cut to \(clock(after))"
}
