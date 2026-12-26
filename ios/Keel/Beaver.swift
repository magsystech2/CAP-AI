import SwiftUI

/// The beaver from the app icon: waiting on an empty page, slicing film while a video is cut, pleased when it's done.
struct Beaver: View {
    enum Mood: String { case calm = "BeaverCalm", cutting = "BeaverCut", happy = "BeaverHappy" }
    let mood: Mood
    var height = 120.0
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var apart = false

    var body: some View {
        ZStack {
            layer(mood.rawValue).offset(y: apart ? height * 0.03 : 0)
            if mood != .calm {
                layer("FilmLeft").offset(x: apart ? -height * 0.07 : 0)
                layer("FilmRight").offset(x: apart ? height * 0.07 : 0)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
        .task {
            guard mood == .cutting, !still else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(0.9))
                if Task.isCancelled { return }
                withAnimation(.spring(duration: 0.5, bounce: 0.25)) { apart.toggle() }
            }
        }
    }

    private func layer(_ name: String) -> some View { Image(name).resizable().scaledToFit() }
}
