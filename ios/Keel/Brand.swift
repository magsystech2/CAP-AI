import PhotosUI
import SwiftUI

/// CapAI's own mark: sound bars with a gap where the pause was, and the pause as a dot. The gap closes when it moves.
struct WaveMark: View {
    var bar = Color.ink
    var dot = Color.sunset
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

/// Stable background behind scrolling content. No blur of video or project posters.
struct StudioBackdrop: View {
    @Environment(\.accessibilityReduceTransparency) private var solid
    var body: some View {
        ZStack {
            Color.paper
            if !solid {
                RadialGradient(colors: [Color.sunset.opacity(0.14), .clear],
                               center: .topLeading, startRadius: 0, endRadius: 430)
                RadialGradient(colors: [Color.iris.opacity(0.15), .clear],
                               center: UnitPoint(x: 1.1, y: 0.38), startRadius: 0, endRadius: 380)
            }
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct StudioGlass: ViewModifier {
    let radius: CGFloat
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if solid || contrast == .increased {
            content.background(Color.surface, in: shape)
                .overlay { shape.strokeBorder(Color.muted, lineWidth: 1).allowsHitTesting(false) }
        } else if interactive {
            content.glassEffect(.regular.interactive(), in: shape)
        } else {
            content.glassEffect(.regular, in: shape)
        }
    }
}

extension View {
    func studioGlass(_ radius: CGFloat = 24, interactive: Bool = false) -> some View {
        modifier(StudioGlass(radius: radius, interactive: interactive))
    }

    /// Static content stays opaque. Reserve live glass for controls.
    func card(_ radius: Double = 22) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(Color.surface, in: shape)
            .overlay { shape.strokeBorder(Color.hairline.opacity(0.65), lineWidth: 0.5).allowsHitTesting(false) }
            .shadow(color: Color.ink.opacity(0.055), radius: 9, y: 4)
    }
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
    @State private var selection: [PhotosPickerItem] = []
    @Environment(\.dismiss) private var dismiss
    private var multiple: Bool { intent != .describe && tool == nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(tool?.title ?? intent.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(.circle)
                    }.accessibilityLabel("Close").studioGlass(22, interactive: true)
                }
                Text(tool?.detail ?? intent.detail).foregroundStyle(Color.muted)
                PhotosPicker(selection: $selection, maxSelectionCount: multiple ? 10 : 1,
                             selectionBehavior: .ordered, matching: .videos, preferredItemEncoding: .current) {
                    HStack(spacing: 14) {
                        Image(systemName: "photo.on.rectangle.angled").font(.title2).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Choose from Photos").font(.headline)
                            Text(multiple ? "Pick up to 10 videos" : "Pick one video").font(.subheadline)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.right").accessibilityHidden(true)
                    }
                    .multilineTextAlignment(.leading).padding(18).foregroundStyle(.white)
                    .background(intent == .describe ? Color.studioViolet : Color.brass, in: .rect(cornerRadius: 22)).contentShape(.rect)
                }
                VStack(spacing: 0) {
                    row("Record a video", "video", film)
                    Divider().padding(.leading, 52)
                    row("Choose from Files", "folder", files)
                }.studioGlass(22)
            }
            .buttonStyle(.plain).foregroundStyle(Color.ink)
            .padding(20).padding(.top, 6)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background { StudioBackdrop() }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onChange(of: selection) { _, items in if !items.isEmpty { pick(items) } }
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
