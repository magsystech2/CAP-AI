import PhotosUI
import SwiftUI

/// CapAI's own mark: sound bars with a gap where the pause was, and the pause as a dot. The gap closes when it moves.
struct WaveMark: View {
    var bar = Color.ink
    var dot = Color.brass
    var height = 120.0
    /// Keeps closing and opening the gap while something is being worked on.
    var loops = false
    /// Keeps the dot in place, as in the name at the top of Home.
    var rests = false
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
            guard !still, !rests else { return }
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
    /// Hides what a page is made of from the page around it. An iPhone gives the main thread 1 MB, and one screen
    /// described as a single nested type can use all of it and crash as the app opens. The simulator allows more.
    func sealed() -> AnyView { AnyView(self) }
    /// A frosted card for things to read. It isn't glass, which is kept for things to press.
    func card(_ radius: Double = 24) -> some View { modifier(Card(radius: radius)) }
    /// A form without its gray page. In a half-height sheet the glass still shows through.
    func glassForm() -> some View {
        scrollContentBackground(.hidden).tint(Color.brass).dimSheet()
    }
    /// The soft colors behind every screen. Glass needs something to bend.
    func backdrop() -> some View { modifier(BehindPage()) }
}

extension EnvironmentValues {
    /// Set where one backdrop already runs behind the page and what is beside it, so their colors meet without a line.
    @Entry var sharesBackdrop = false
}

private struct BehindPage: ViewModifier {
    @Environment(\.sharesBackdrop) private var shared
    func body(content: Content) -> some View { content.background { if !shared { Backdrop() } } }
}

/// Preserve button boundaries when the user asks for opaque or higher-contrast controls.
private struct ControlSurface<S: InsettableShape>: ViewModifier {
    let glass: Glass
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if solid || contrast == .increased {
            content.background(Color.surface, in: shape)
                .overlay { shape.strokeBorder(Color.muted, lineWidth: 1).allowsHitTesting(false) }
        } else {
            content.glassEffect(glass, in: shape)
        }
    }
}

extension View {
    func controlSurface(_ glass: Glass, in shape: some InsettableShape) -> some View {
        modifier(ControlSurface(glass: glass, shape: shape))
    }
}

private struct Card: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    let radius: Double
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.background { RoundedRectangle(cornerRadius: radius).fill(solid || contrast == .increased ? Color.surface : Color.frost).shadow(color: Color(red: 0.16, green: 0.12, blue: 0.30).opacity(scheme == .light ? 0.13 : 0), radius: 12, y: 7) }
            // Light from above catches the upper edge.
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(LinearGradient(colors: contrast == .increased ? [Color.muted, Color.muted] : [Color.hairline, Color.hairline.opacity(0.4)], startPoint: .top, endPoint: .bottom), lineWidth: 0.75) }
    }
}

/// A quiet room with a little warm light from above.
struct Backdrop: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Group {
            if contrast == .increased {
                Color.paper
            } else if scheme == .light {
                // Peach where the light comes in, lilac across from it.
                MeshGradient(width: 3, height: 3, points: [[0, 0], [0.5, 0], [1, 0], [0, 0.4], [0.5, 0.45], [1, 0.4], [0, 1], [0.5, 1], [1, 1]],
                             colors: [Color(red: 1, green: 0.80, blue: 0.69), Color(red: 0.98, green: 0.90, blue: 0.86), Color(red: 0.91, green: 0.90, blue: 0.96),
                                      Color(red: 0.99, green: 0.94, blue: 0.93), Color(red: 0.96, green: 0.95, blue: 0.99), Color(red: 0.86, green: 0.86, blue: 1),
                                      Color(red: 0.98, green: 0.98, blue: 0.99), Color(red: 0.97, green: 0.97, blue: 0.99), Color(red: 0.95, green: 0.95, blue: 0.99)])
            } else {
                Color.paper
                    .overlay { RadialGradient(colors: [Color(red: 0.95, green: 0.42, blue: 0.25).opacity(0.22), .clear], center: .init(x: 0.08, y: -0.02), startRadius: 0, endRadius: 420) }
                    .overlay { RadialGradient(colors: [Color(red: 0.45, green: 0.36, blue: 0.85).opacity(0.18), .clear], center: .init(x: 1.05, y: 0.35), startRadius: 0, endRadius: 460) }
            }
        }
        .ignoresSafeArea().accessibilityHidden(true)
    }
}

extension View {
    /// Quiets what shows through a glass sheet, so its words stay easy to read.
    func dimSheet() -> some View { background { SheetBacking() } }
}

private struct SheetBacking: View {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        Color.paper.opacity(solid || contrast == .increased ? 1 : 0.62).ignoresSafeArea()
    }
}

/// What the person came to do with the next video.
enum Intent: String, Identifiable {
    case auto, manual, describe

    func photoLimit(for tool: AppTool?) -> Int {
        self == .describe || tool != nil ? 1 : 10
    }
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
    @Environment(\.dynamicTypeSize) private var textSize
    private var limit: Int { intent.photoLimit(for: tool) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tool?.title ?? intent.title).font(.display(.title2)).accessibilityAddTraits(.isHeader)
                        Text(tool?.detail ?? intent.detail).font(.subheadline).foregroundStyle(Color.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Button { dismiss() } label: {
                        // The circle keeps its size, so its cross does too.
                        Image(systemName: "xmark").font(.system(size: 17, weight: .medium)).frame(width: 44, height: 44)
                            .gloss(false, in: .circle).contentShape(.circle)
                    }
                    .buttonStyle(SinkButton())
                    .accessibilityLabel("Close")
                }
                PhotosPicker(selection: $selection, maxSelectionCount: limit, selectionBehavior: .ordered,
                             matching: .videos, preferredItemEncoding: .current) {
                    // Beside its icons the largest text has no room for whole words.
                    let big = textSize.isAccessibilitySize
                    let layout = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
                    layout {
                        Image(systemName: "photo.on.rectangle.angled").font(.title2).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Choose from Photos").font(.headline)
                            Text(limit == 1 ? "Pick one video" : "Pick up to \(limit) videos").font(.subheadline)
                        }
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        if !big {
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.right").accessibilityHidden(true)
                        }
                    }
                    .padding(18).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.white)
                    .gloss(true, in: .rect(cornerRadius: 22))
                    .contentShape(.rect).accessibilityElement(children: .combine)
                }
                .buttonStyle(SinkButton())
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
        .fitsMac(height: 390)
        .presentationDragIndicator(.visible)
        .onChange(of: selection) { _, items in
            if !items.isEmpty { pick(items) }
        }
    }

    private func row(_ title: String, _ symbol: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 14) {
                Image(systemName: symbol).foregroundStyle(Color.brass).frame(minWidth: 24).accessibilityHidden(true)
                Text(title).font(.body.weight(.medium)).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if !textSize.isAccessibilitySize {
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.muted).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 14).frame(minHeight: 54).contentShape(.rect)
        }
    }
}
