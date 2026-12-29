import PhotosUI
import SwiftUI

/// Sound bars with a gap where the pause was, and the pause as a dot. The gap closes when it moves.
struct WaveMark: View {
    var bar = Color.ink
    var dot = Color.brass
    var height = 120.0
    /// Keeps closing and opening the gap while something is being worked on.
    var loops = false
    /// Keeps the dot in place.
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
        rowButtons().closeToTitle().scrollContentBackground(.hidden).tint(Color.brass).dimSheet()
    }
    /// A form under a small title starts right below it. On a Mac it keeps the space it has.
    @ViewBuilder func closeToTitle() -> some View { if onMac { self } else { contentMargins(.top, 10, for: .scrollContent) } }
    /// The page fades out before a button at its foot, so no line of it is cut in half.
    func fadesPage() -> some View {
        background { LinearGradient(colors: [.paper.opacity(0), .paper], startPoint: .top, endPoint: .init(x: 0.5, y: 0.3)).padding(.top, -14).ignoresSafeArea().allowsHitTesting(false) }
    }
    /// A form in the tools beside the video, or on a sheet: its first card starts right under the title.
    func toolPage(_ docked: Bool) -> some View {
        contentMargins(.top, 10, for: .scrollContent).listSectionSpacing(docked ? 14 : 24).toolbar(docked ? .hidden : .automatic, for: .navigationBar)
    }
    /// The paper behind every screen.
    func backdrop() -> some View { modifier(BehindPage()) }
    /// Attaches an alert: `.popup { $0.alert(…) }`. The app's tint would also color the words on an alert's
    /// filled button, so the alert hangs on an untinted view behind this one. `KeelApp` sets the fill.
    func popup<Host: View>(@ViewBuilder _ host: (Color) -> Host) -> some View { background { host(Color.clear).tint(nil) } }
}

extension EnvironmentValues {
    /// Set where one backdrop already runs behind the page and what is beside it, so their colors meet without a line.
    @Entry var sharesBackdrop = false
    /// Set where a tool is always in sight, so it needs no Done.
    @Entry var docked = false
    /// Set on a page that opens over another, which is a shade lighter than the paper.
    @Entry var popped = false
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
    @Environment(\.lit) private var lit
    func body(content: Content) -> some View {
        content.background { RoundedRectangle(cornerRadius: radius).fill(lit ? Color.warm : solid || contrast == .increased ? Color.surface : Color.frost).shadow(color: Color(red: 0.35, green: 0.22, blue: 0.08).opacity(scheme == .light ? 0.09 : 0), radius: 5, y: 2) }
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(contrast == .increased ? Color.muted : lit ? Color.accentSoft : Color.hairline, lineWidth: lit ? 1 : 0.75).allowsHitTesting(false) }
            .hasFace()
    }
}

/// Plain paper behind every page.
struct Backdrop: View {
    @Environment(\.popped) private var popped
    var body: some View { (popped ? Color.surface : Color.paper).ignoresSafeArea().accessibilityHidden(true) }
}

/// The app's name over a line that is cut.
struct Wordmark: View {
    var size = 22.0
    var tagline = false
    static let line = "Keep the line. Cut the rest."
    var body: some View {
        VStack(alignment: .leading, spacing: size * 0.3) {
            HStack(spacing: -size * 0.02) { half("Line"); half("Cut") }
            if tagline { Text(Self.line).font(.system(size: size * 0.6, design: .serif)).foregroundStyle(Color.muted) }
        }
        .lineLimit(1).fixedSize().accessibilityElement(children: .ignore).accessibilityLabel("LineCut")
    }
    private func half(_ word: String) -> some View {
        Text(word).font(.custom("BodoniSvtyTwoITCTT-Book", size: size * 1.6)).foregroundStyle(Color.wordmark)
            .padding(.bottom, size * 0.1)
            .overlay(alignment: .bottom) { Rectangle().fill(Color.gold).frame(height: max(1.5, size * 0.07)).padding(word == "Line" ? .trailing : .leading, size * 0.05) }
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
        (onMac ? Color.surface : Color.paper).opacity(onMac || solid || contrast == .increased ? 1 : 0.62).ignoresSafeArea()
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
        case .auto: "LineCut takes out pauses, ums and retakes."
        case .manual: "Nothing is cut until you cut it."
        case .describe: "LineCut cuts it first, then you say what to change."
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
    /// Set where this is a window over the page on a Mac.
    var close: (() -> Void)?
    @State private var selection: [PhotosPickerItem] = []
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    private var limit: Int { intent.photoLimit(for: tool) }

    var body: some View { if let close { window(close) } else { sheet } }

    private var sheet: some View {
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
                    .padding(18).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(Color.onWalnut)
                    .gloss(true, in: .rect(cornerRadius: 16))
                    .contentShape(.rect).accessibilityElement(children: .combine)
                }
                .buttonStyle(SinkButton())
                VStack(spacing: 12) {
                    row("Film a take", "video", film).card(14)
                    row("Choose from Files", "folder", files).card(14)
                }
            }
            .quietButton(14).foregroundStyle(Color.ink)
            .padding(20).padding(.top, 8)
        }
        .scrollBounceBehavior(.basedOnSize)
        .dimSheet()
        .presentationDetents(textSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .fitsMac(height: 390)
        .presentationDragIndicator(.visible)
        .onChange(of: selection) { _, items in
            if !items.isEmpty { pick(items) }
        }
    }

    private func window(_ close: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                Text(tool?.title ?? intent.title).font(.system(size: 28, weight: .regular, design: .serif)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .medium)).frame(width: 30, height: 30)
                        .overlay { Circle().strokeBorder(Color.accentSoft, lineWidth: 1) }.contentShape(.circle)
                }
                .quietButton(15).keyboardShortcut(.cancelAction).accessibilityLabel("Close").help("Close (Esc)")
            }
            Text(tool?.detail ?? intent.detail).font(.system(size: 15)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 4).padding(.bottom, 20)
            PhotosPicker(selection: $selection, maxSelectionCount: limit, selectionBehavior: .ordered, matching: .videos, preferredItemEncoding: .current) {
                HStack(spacing: 18) {
                    Image(systemName: "photo").font(.system(size: 26)).frame(width: 34).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Choose from Photos").font(.system(size: 18, weight: .medium))
                        Text(limit == 1 ? "Pick one video" : "Pick up to \(limit) videos").font(.system(size: 14))
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Color.onWalnut).padding(.horizontal, 20).frame(height: 80).solid(.rect(cornerRadius: 12)).contentShape(.rect).accessibilityElement(children: .combine)
            }
            VStack(spacing: 12) {
                wide("Film a take", "video", film)
                wide("Choose from Files", "folder", files)
            }
            .padding(.top, 14)
        }
        .quietButton(12).foregroundStyle(Color.ink).padding(28)
        .onChange(of: selection) { _, items in if !items.isEmpty { pick(items) } }
    }

    private func wide(_ title: String, _ symbol: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 18) {
                Image(systemName: symbol).font(.system(size: 20)).foregroundStyle(Color.brass).frame(width: 34).accessibilityHidden(true)
                Text(title).font(.system(size: 16))
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .medium)).foregroundStyle(Color.brass).accessibilityHidden(true)
            }
            .padding(.horizontal, 20).frame(height: 56).overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentSoft.opacity(0.7), lineWidth: 1).allowsHitTesting(false) }.contentShape(.rect)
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
                .quietButton()
            }
            .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .confirmationAction) { Button("Done", action: act).tint(Color.brass) }
        }
    }
}

/// The first words on Home. They follow the time of day.
struct Greeting: View {
    @Environment(\.dynamicTypeSize) private var textSize
    static func words(_ hour: Int) -> String { hour < 5 || hour >= 17 ? "Good evening" : hour < 12 ? "Good morning" : "Good afternoon" }
    var body: some View {
        TimelineView(.everyMinute) { now in
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.words(Calendar.current.component(.hour, from: now.date)) + ",").font(.system(onMac ? .title2 : .title3, design: .serif)).italic()
                Text("Let’s create something great.").font(.system(.largeTitle, design: .serif))
                    .lineLimit(textSize.isAccessibilitySize ? 3 : 1).minimumScaleFactor(0.6)
            }
            .foregroundStyle(Color.ink).accessibilityElement(children: .ignore)
            .accessibilityLabel("\(Self.words(Calendar.current.component(.hour, from: now.date))). Let’s create something great.").accessibilityAddTraits(.isHeader)
        }
    }
}
