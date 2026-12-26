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
    /// A paper card with a fine edge.
    func card(_ radius: Double = 24) -> some View { modifier(Card(radius: radius)) }
    /// A form without its gray page. In a half-height sheet the glass still shows through.
    func glassForm() -> some View {
        scrollContentBackground(.hidden).tint(Color.brass).dimSheet()
    }
    /// The paper behind every screen.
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

private struct Card: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    let radius: Double
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.background { RoundedRectangle(cornerRadius: radius).fill(solid || contrast == .increased ? Color.surface : Color.frost).shadow(color: Color(red: 0.35, green: 0.22, blue: 0.08).opacity(scheme == .light ? 0.09 : 0), radius: 5, y: 2) }
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(contrast == .increased ? Color.muted : Color.hairline, lineWidth: 0.75).allowsHitTesting(false) }
    }
}

/// Plain paper behind every page.
struct Backdrop: View {
    var body: some View { Color.paper.ignoresSafeArea().accessibilityHidden(true) }
}

/// The app's mark beside its name.
struct Wordmark: View {
    var size = 22.0
    var tagline = false
    var body: some View {
        VStack(alignment: .leading, spacing: size * 0.3) {
            HStack(spacing: size * 0.38) {
                StackMark().frame(width: size * 1.25, height: size * 1.35)
                Text("Cap\(Text("AI").foregroundStyle(Color.gold))").font(.system(size: size * 1.2, weight: .semibold)).foregroundStyle(Color.ink)
            }
            if tagline { Text("AI FOR VIDEO CREATORS").font(.system(size: 9.5, weight: .medium)).kerning(1.5).foregroundStyle(Color.muted) }
        }
        .lineLimit(1).fixedSize().accessibilityElement(children: .ignore).accessibilityLabel("CapAI")
    }
}

/// Three clips lying on each other, the lowest one gold.
struct StackMark: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height, thick = h * 0.17, step = h * 0.255, rise = h * 0.2
            for (index, color) in [Color.gold, .muted, .ink].enumerated() {
                let y = h - thick - Double(index) * step
                var side = Path()
                side.move(to: CGPoint(x: 0, y: y - rise * 0.35)); side.addLine(to: CGPoint(x: w * 0.42, y: y)); side.addLine(to: CGPoint(x: w, y: y - rise))
                side.addLine(to: CGPoint(x: w, y: y - rise + thick)); side.addLine(to: CGPoint(x: w * 0.42, y: y + thick)); side.addLine(to: CGPoint(x: 0, y: y - rise * 0.35 + thick)); side.closeSubpath()
                context.fill(side, with: .color(color))
                // The holes along the edge of the film.
                for hole in 0..<4 {
                    let x = w * (0.50 + Double(hole) * 0.125), drop = rise * (x - w * 0.42) / (w * 0.58)
                    context.fill(Path(CGRect(x: x, y: y - drop + thick * 0.30, width: w * 0.055, height: thick * 0.38)), with: .color(.paper))
                }
            }
            let top = h - thick - 2 * step
            var lid = Path()
            lid.move(to: CGPoint(x: 0, y: top - rise * 0.35)); lid.addLine(to: CGPoint(x: w * 0.56, y: top - rise * 1.5)); lid.addLine(to: CGPoint(x: w, y: top - rise)); lid.addLine(to: CGPoint(x: w * 0.42, y: top)); lid.closeSubpath()
            context.fill(lid, with: .color(.ink)); context.stroke(lid, with: .color(.paper), lineWidth: max(0.6, h * 0.02))
        }
        .accessibilityHidden(true)
    }
}

/// A rising line in a frame, for TrendFrame.
struct TrendMark: Shape {
    func path(in rect: CGRect) -> Path {
        func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height) }
        var path = Path(roundedRect: rect, cornerRadius: rect.width * 0.1)
        path.addLines([at(0.20, 0.64), at(0.38, 0.44), at(0.52, 0.56), at(0.80, 0.26)])
        path.addLines([at(0.62, 0.26), at(0.80, 0.26), at(0.80, 0.45)])
        path.addLines([at(0.20, 0.80), at(0.80, 0.80)])
        return path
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

/// Done, at the top of a tool. The Mac puts white words on a pale face in dark, so there it is only the word.
struct DoneItem: ToolbarContent {
    let act: () -> Void
    var body: some ToolbarContent {
        if onMac {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: act) {
                    Text("Done").font(.callout.weight(.semibold)).foregroundStyle(Color.brass).padding(.horizontal, 14).frame(height: 32).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .confirmationAction) { Button("Done", action: act).tint(Color.brass) }
        }
    }
}
