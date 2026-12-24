import PhotosUI
import SwiftUI

/// CapAI's own mark: sound bars with a gap where the pause was, and the pause as a dot. The gap closes when it moves.
struct WaveMark: View {
    var bar = Color.ink
    var dot = Color.brass
    var height = 120.0
    /// Keeps closing and opening the gap while something is being worked on.
    var loops = false
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var closed = false

    private static let bars = [0.42, 0.78, 0.55, 1.0, 0.64]

    var body: some View {
        let unit = height / 9
        HStack(spacing: unit * 0.75) {
            side(Self.bars, unit)
            Circle().fill(dot).frame(width: unit * 1.15, height: unit * 1.15).padding(.horizontal, unit * 0.9)
                .scaleEffect(closed ? 0.01 : 1).frame(width: closed ? 0 : nil)
            side([0.5, 0.92, 0.7, 0.84, 0.36], unit)
        }
        .frame(height: height)
        .accessibilityHidden(true)
        .task {
            guard !still else { return }
            repeat {
                try? await Task.sleep(for: .seconds(0.9))
                if Task.isCancelled { return }
                withAnimation(.spring(duration: 0.6, bounce: 0.25)) { closed.toggle() }
            } while loops && !Task.isCancelled
        }
    }

    private func side(_ heights: [Double], _ unit: Double) -> some View {
        ForEach(heights.indices, id: \.self) { i in Capsule().fill(bar).frame(width: unit, height: height * heights[i]) }
    }
}

extension View {
    /// A frosted card for things to read. It isn't glass, which is kept for things to press.
    func card(_ radius: Double = 24) -> some View { modifier(Card(radius: radius)) }
    /// Glass that gives a little under the finger, for the large buttons.
    func glassTile(_ radius: Double = 26, tint: Color? = nil) -> some View {
        glassEffect(.regular.tint(tint).interactive(), in: .rect(cornerRadius: radius))
    }
    /// A form without its gray page. In a half-height sheet the glass still shows through.
    func glassForm() -> some View {
        scrollContentBackground(.hidden).tint(Color.brass).dimSheet()
    }
    /// The soft colors behind every screen. Glass needs something to bend.
    func backdrop() -> some View { background { Backdrop() } }
}

private struct Card: ViewModifier {
    let radius: Double
    @Environment(\.accessibilityReduceTransparency) private var solid
    func body(content: Content) -> some View {
        content.background(solid ? Color.surface : Color.frost, in: .rect(cornerRadius: radius))
            // Light from above catches the upper edge.
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(LinearGradient(colors: [.white.opacity(0.20), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom), lineWidth: 0.75) }
    }
}

/// A dark room with a little warm light from above.
struct Backdrop: View {
    var body: some View {
        Color.paper
            .overlay { RadialGradient(colors: [Color(red: 0.95, green: 0.42, blue: 0.25).opacity(0.20), .clear], center: .init(x: 0.12, y: -0.05), startRadius: 0, endRadius: 420) }
            .overlay { RadialGradient(colors: [Color(red: 0.45, green: 0.36, blue: 0.85).opacity(0.15), .clear], center: .init(x: 1.05, y: 0.1), startRadius: 0, endRadius: 460) }
            .ignoresSafeArea().accessibilityHidden(true)
    }
}

extension View {
    /// Quiets what shows through a glass sheet, so its words stay easy to read.
    func dimSheet() -> some View { background { Color.paper.opacity(0.62).ignoresSafeArea() } }
}

/// What the person came to do with the next video.
enum Intent: String, Identifiable {
    case auto, manual, describe
    var id: Self { self }
    var title: String {
        switch self { case .auto: "Auto cut"; case .manual: "Manual edit"; case .describe: "Describe an edit" }
    }
    var detail: String {
        switch self {
        case .auto: "CapAI takes out pauses, ums and retakes."
        case .manual: "Nothing is cut until you cut it."
        case .describe: "CapAI cuts it first, then you say what to change."
        }
    }
}

/// Where the next video comes from.
struct AddVideoSheet: View {
    let intent: Intent
    /// The tool the video is for.
    var tool: AppTool?
    let film: () -> Void
    let files: () -> Void
    let pick: ([PhotosPickerItem]) -> Void
    @State private var one: [PhotosPickerItem] = []
    @State private var many: [PhotosPickerItem] = []
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tool?.title ?? intent.title).font(.display(.title2)).accessibilityAddTraits(.isHeader)
                    Text(tool?.detail ?? intent.detail).font(.subheadline).foregroundStyle(Color.muted)
                }
                let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    PhotosPicker(selection: $one, maxSelectionCount: 1, matching: .videos, preferredItemEncoding: .current) { tile("One video", "From Photos", "play.rectangle.fill") }
                    if intent != .describe && tool == nil {
                        PhotosPicker(selection: $many, maxSelectionCount: 10, selectionBehavior: .ordered, matching: .videos, preferredItemEncoding: .current) {
                            tile("Several videos", "Join up to 10, or keep apart", "square.stack.fill")
                        }
                    }
                }
                VStack(spacing: 0) {
                    row("Film a take", "video", film)
                    Divider().padding(.leading, 52)
                    row("Choose from Files", "folder", files)
                }
                .card(18)
            }
            .buttonStyle(.plain).foregroundStyle(Color.ink)
            .padding(20).padding(.top, 8)
        }
        .scrollBounceBehavior(.basedOnSize)
        .dimSheet()
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onChange(of: one) { _, items in if !items.isEmpty { pick(items) } }
        .onChange(of: many) { _, items in if !items.isEmpty { pick(items) } }
    }

    private func tile(_ title: String, _ detail: String, _ symbol: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(.largeTitle)).foregroundStyle(Color.ink)
                .frame(maxWidth: .infinity, minHeight: 84).background(.white.opacity(0.07), in: .rect(cornerRadius: 16)).accessibilityHidden(true)
            VStack(spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.footnote).foregroundStyle(Color.muted).multilineTextAlignment(.center)
            }
            Spacer(minLength: 0)
        }
        .padding(10).frame(maxWidth: .infinity, maxHeight: .infinity).card()
        .contentShape(.rect).accessibilityElement(children: .combine)
    }

    private func row(_ title: String, _ symbol: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 14) {
                Image(systemName: symbol).foregroundStyle(Color.brass).frame(width: 24).accessibilityHidden(true)
                Text(title).font(.body.weight(.medium))
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.muted).accessibilityHidden(true)
            }
            .padding(.horizontal, 14).frame(minHeight: 54).contentShape(.rect)
        }
    }
}
