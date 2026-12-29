import AVFoundation
import StoreKit
import SwiftUI

@main
struct KeelApp: App {
    @State private var library = Library()
    @AppStorage(Appearance.key) private var look = Appearance.light

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        Away.watch()
        #if targetEnvironment(macCatalyst)
        UINavigationBar.appearance().preferredBehavioralStyle = .pad // or a page's own buttons go to a window bar that isn't there
        #endif
        // The filled button of an alert. iOS writes on it in white, so it's the deep brass in dark mode too.
        UIView.appearance(whenContainedInInstancesOf: [UIAlertController.self]).tintColor = UIColor(red: 0.549, green: 0.439, blue: 0.278, alpha: 1)
        // As a whole style: a bar drops single settings once a page has colored it, like the full-screen template does.
        let bars = UINavigationBarAppearance()
        bars.largeTitleTextAttributes[.font] = UINavigationBar.pageTitle
        UINavigationBar.appearance().standardAppearance = bars
    }

    @UIApplicationDelegateAdaptor(OpenedFiles.Delegate.self) private var delegate

    var body: some Scene {
        WindowGroup { HomeView().asksForReview(library).environment(\.popped, false).sharing(library).preferredColorScheme(look.scheme).macWindow(look) }
            #if targetEnvironment(macCatalyst)
            .defaultSize(width: 1240, height: 860)
            .commands { MenuCommands() }
            #endif
    }
}

extension View {
    /// The beaver holds up its flag, then Apple's own review request comes. Apple decides whether that really appears.
    func asksForReview(_ library: Library) -> some View { modifier(ReviewRequest(library: library)) }
}

private struct ReviewRequest: ViewModifier {
    let library: Library
    @Environment(\.requestReview) private var requestReview
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var waves = false

    func body(content: Content) -> some View {
        content
            // Coming and going both count as being here, so the week starts over.
            .onChange(of: phase, initial: true) { Notices.remind(of: library.projects.first { $0.exported == nil }) }
            .overlay(alignment: .bottom) {
                if waves {
                    FlagBeaver().padding(.bottom, onMac ? 24 : 96).allowsHitTesting(false)
                        .transition(still ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .task(id: library.reviewMoment) {
                guard library.reviewMoment > 0 else { return }
                defer { withAnimation(.easeIn(duration: 0.35)) { waves = false } }
                try? await Task.sleep(for: .seconds(0.8)) // let the page close first
                guard isQuiet else { return }
                library.didAskForReview()
                withAnimation(still ? .easeOut(duration: 0.3) : .spring(duration: 0.6, bounce: 0.35)) { waves = true }
                try? await Task.sleep(for: .seconds(1.6))
                guard !Task.isCancelled, phase == .active, library.saving == nil else { return }
                requestReview()
                try? await Task.sleep(for: .seconds(2.5))
            }
    }

    private var isQuiet: Bool { !Task.isCancelled && phase == .active && library.reviewIsDue && library.saving == nil && !library.isWorking }
}

/// How the app looks. It starts light.
enum Appearance: String, CaseIterable {
    case light = "Light", dark = "Dark", system = "Match iPhone"
    var title: String { self == .system ? "Match \(thisDevice)" : rawValue }
    static let key = "appearance"
    var scheme: ColorScheme? { switch self { case .light: .light; case .dark: .dark; case .system: nil } }
}

extension EnvironmentValues {
    /// How the window behind a page looks now. A page that was dark for its video doesn't find back by itself when the look matches the iPhone.
    @Entry var around: ColorScheme? = nil
}

/// Switches between the light and the dark look.
struct LookButton: View {
    /// In a bar, which draws the button's shape itself.
    var bare = false
    @AppStorage(Appearance.key) private var look = Appearance.light
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        Button { withAnimation(still ? nil : .easeInOut(duration: 0.3)) { look = scheme == .dark ? .light : .dark } } label: {
            let icon = Image(systemName: scheme == .dark ? "sun.max" : "moon").contentTransition(.symbolEffect(.replace))
            if bare { icon } else { icon.font(.body.weight(.medium)).dynamicTypeSize(...DynamicTypeSize.xxLarge).frame(width: 44, height: 44).gloss(false, in: .circle).contentShape(.circle) }
        }
        .accessibilityLabel(scheme == .dark ? "Use the light look" : "Use the dark look").help(scheme == .dark ? "Light" : "Dark")
    }
}

/// Three buttons for how the app looks: like the device, light or dark.
struct LookPicker: View {
    /// With the words beside the icons, across the whole row.
    var named = false
    @AppStorage(Appearance.key) private var look = Appearance.light
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        Group {
            if named {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 2) { choices }
                    VStack(spacing: 2) { choices }
                }
            } else { HStack(spacing: 2) { choices } }
        }
        .padding(3).background(Color.ink.opacity(0.07), in: .rect(cornerRadius: 11))
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .accessibilityElement(children: .contain).accessibilityLabel("Appearance")
    }

    @ViewBuilder private var choices: some View {
        choice(.system, "circle.lefthalf.filled"); choice(.light, "sun.max"); choice(.dark, "moon")
    }

    private func choice(_ one: Appearance, _ icon: String) -> some View {
        Button { withAnimation(still ? nil : .easeInOut(duration: 0.25)) { look = one } } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                if named { Text(one.title).lineLimit(1).fixedSize() }
            }
            .font(named ? .subheadline.weight(.medium) : .system(size: 14, weight: .medium))
            .foregroundStyle(look == one ? Color.onWalnut : Color.ink)
            .padding(.horizontal, named ? 8 : 0)
            .frame(minWidth: named ? nil : 32, maxWidth: named ? .infinity : 32, minHeight: named ? (onMac ? 34 : 44) : 30)
            .background { if look == one { RoundedRectangle(cornerRadius: 8).fill(Color.walnut) } }
            .contentShape(.rect(cornerRadius: 8))
        }
        .quietButton(8).keyTag(named ? (one == .system ? "⌃⌘1" : one == .light ? "⌃⌘2" : "⌃⌘3") : nil).accessibilityLabel(one.title).accessibilityAddTraits(look == one ? .isSelected : []).help(one.title)
    }
}

extension Color {
    /// One color for each look.
    private static func pair(light: UIColor, dark: UIColor) -> Color { Color(uiColor: UIColor { $0.userInterfaceStyle == .light ? light : dark }) }
    private static func rgb(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) -> UIColor { UIColor(red: red, green: green, blue: blue, alpha: alpha) }

    /// The page: warm paper, or charcoal.
    static let paper = pair(light: rgb(0.973, 0.961, 0.929), dark: rgb(0.071, 0.071, 0.071))
    static let surface = pair(light: rgb(0.988, 0.980, 0.961), dark: rgb(0.118, 0.118, 0.118))
    /// Cards and rows, a step lighter than the page.
    static let frost = pair(light: rgb(0.988, 0.980, 0.961), dark: rgb(0.118, 0.118, 0.118))
    /// A quiet fill for something inside a card or a bar.
    static let lift = pair(light: rgb(0.36, 0.24, 0.10, 0.075), dark: rgb(1, 1, 1, 0.08))
    /// A light touch behind the words of a floating bar. Any stronger and it stops looking like glass.
    static let glaze = pair(light: rgb(1, 0.99, 0.96, 0.82), dark: rgb(0.07, 0.07, 0.07, 0.70))
    static let ink = pair(light: rgb(0.110, 0.098, 0.082), dark: rgb(0.961, 0.961, 0.961))
    /// The name of the app, a cooler near black.
    static let wordmark = pair(light: rgb(0.098, 0.129, 0.165), dark: rgb(0.961, 0.961, 0.961))
    static let muted = pair(light: rgb(0.420, 0.396, 0.376), dark: rgb(0.627, 0.627, 0.627))
    static let hairline = pair(light: rgb(0.450, 0.360, 0.200, 0.20), dark: rgb(1, 1, 1, 0.08))
    /// Behind the picture in the Mac editor.
    static let stage = pair(light: rgb(0.945, 0.925, 0.875), dark: rgb(0.050, 0.050, 0.050))
    /// Play, and what is picked in a row of choices.
    static let ivory = pair(light: rgb(0.549, 0.439, 0.278), dark: rgb(0.784, 0.667, 0.478))
    static let onIvory = pair(light: rgb(1, 0.985, 0.955), dark: rgb(0.102, 0.102, 0.102))
    /// The accent, for what is chosen, cut or linked. Deeper on a light page, to stay readable.
    static let brass = pair(light: rgb(0.478, 0.373, 0.220), dark: rgb(0.784, 0.667, 0.478))
    /// Behind the chosen tab.
    static let chosen = pair(light: rgb(0.941, 0.910, 0.839), dark: rgb(0.165, 0.165, 0.165))
    static let brassSoft = pair(light: rgb(0.925, 0.886, 0.800), dark: rgb(0.220, 0.196, 0.122))
    /// The sound wave drawn over pictures.
    static let onFilm = Color(red: 0.93, green: 0.80, blue: 0.60)
    /// For large marks and icons, where it needn't carry small words.
    static let gold = pair(light: rgb(0.549, 0.439, 0.278), dark: rgb(0.784, 0.667, 0.478))
    /// Fine underlines.
    static let accentSoft = pair(light: rgb(0.788, 0.710, 0.557), dark: rgb(0.784, 0.667, 0.478))
    /// The brass of every main button.
    static let walnut = pair(light: rgb(0.549, 0.439, 0.278), dark: rgb(0.784, 0.667, 0.478))
    /// The same under the pointer.
    static let walnutLit = pair(light: rgb(0.478, 0.373, 0.220), dark: rgb(0.867, 0.757, 0.573))
    /// The field behind a plain label under the pointer.
    static let under = pair(light: rgb(0.788, 0.710, 0.557, 0.24), dark: rgb(0.784, 0.667, 0.478, 0.16))
    /// A card under the pointer.
    static let warm = pair(light: rgb(0.965, 0.945, 0.898), dark: rgb(0.150, 0.150, 0.150))
    /// Words on a main button: white on the deep brass of light, near black on the pale brass of dark.
    static let onWalnut = pair(light: .white, dark: rgb(0.102, 0.102, 0.102))
}

extension View {
    /// The one main button of a screen.
    func mainButton() -> some View { buttonStyle(GlossButton(strong: true)) }
    /// Any other large button.
    func plainButton() -> some View { buttonStyle(GlossButton(strong: false)) }
    /// A button that is only its label. On a Mac it lights up under the pointer, in a field with the same corners as the label.
    func quietButton(_ radius: Double = 10) -> some View {
        #if targetEnvironment(macCatalyst)
        buttonStyle(QuietButton(radius: radius))
        #else
        buttonStyle(.plain)
        #endif
    }
    /// The next step of a page, floating at its foot.
    func floatingBar() -> some View {
        padding(8).background { RoundedRectangle(cornerRadius: 20).fill(Color.surface).shadow(color: .black.opacity(0.14), radius: 12, y: 4) }
            .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Color.hairline, lineWidth: 0.75).allowsHitTesting(false) }
            .frame(maxWidth: 520).padding(.horizontal, 16).padding(.bottom, 8)
    }
    /// For a form or list whose buttons are rows of their own.
    @ViewBuilder func rowButtons() -> some View { if onMac { buttonStyle(RowButton()).disclosureGroupStyle(RowDisclosure()) } else { self } }
    /// Lights up under the pointer. Without a radius, only a face the label draws itself does.
    func hoverGlow(_ radius: Double? = nil) -> some View { modifier(HoverGlow(radius: radius)) }
    /// Says that a label draws a face of its own, which answers the pointer. No field is put behind it then.
    func hasFace(_ has: Bool = true) -> some View { preference(key: HasFace.self, value: has) }
    /// A face in one color that turns a little warmer under the pointer.
    @ViewBuilder func ownFace() -> some View { if onMac { modifier(OwnFace()) } else { self } }
    /// The color of a main button, a little deeper under the pointer.
    func solid(_ shape: some Shape) -> some View { modifier(Solid(shape: shape)) }
    /// A picture keeps its colors and gets a gold edge under the pointer.
    func litEdge(_ shape: some InsettableShape) -> some View { modifier(LitEdge(shape: shape)) }
    /// A flat card that is a button.
    func plate(_ color: Color, _ radius: Double, lit: Color = .warm) -> some View { modifier(Plate(color: color, under: lit, radius: radius)) }
}

/// Very large text needs the room the icon takes.
struct RoomyLabel: LabelStyle {
    @Environment(\.dynamicTypeSize) private var textSize
    func makeBody(configuration: Configuration) -> some View {
        if textSize.isAccessibilitySize { configuration.title.multilineTextAlignment(.center) } else { Label(configuration) }
    }
}

extension UINavigationBar {
    static var pageTitle: UIFont {
        UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: UIFont(descriptor: UIFont.systemFont(ofSize: 32, weight: .medium).fontDescriptor.withDesign(.serif) ?? .preferredFontDescriptor(withTextStyle: .largeTitle), size: 32))
    }
}

/// Names and short descriptions stay on a few lines. Very large text gets three times as many, so they can still be read whole.
private struct FewLines: ViewModifier {
    let most: Int, reserve: Bool
    @Environment(\.dynamicTypeSize) private var textSize
    func body(content: Content) -> some View {
        let roomy = textSize.isAccessibilitySize
        content.lineLimit(roomy ? most * 3 : most, reservesSpace: reserve && !roomy)
    }
}

/// One line of words to type. Very large text goes on below, so the words can still be read whole, and Return still ends typing.
struct LineField: View {
    let name: String
    @Binding var text: String
    @Environment(\.dynamicTypeSize) private var textSize
    @FocusState private var typing: Bool
    var body: some View {
        let roomy = textSize.isAccessibilitySize
        TextField(name, text: $text, axis: roomy ? .vertical : .horizontal).lineLimit(roomy ? 5 : 1).focused($typing).submitLabel(.done)
            .onChange(of: text) { _, now in
                guard now.contains(where: \.isNewline) else { return }
                text = now.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
                typing = false
            }
            .background { StaysInSight(typing: typing && roomy, text: text) }
    }
}

/// Several lines of words to type. Return adds one on a Mac too, where it ends typing in a text field.
struct LinesField: View {
    let name: String
    @Binding var text: String
    let lines: ClosedRange<Int>
    /// What stands in the video before anything is written. The field is empty then, says it in gray and is ready for typing.
    var unwritten: String?
    /// The words in the field, and those it passed on a moment ago. Reading them back while typing lost letters and moved the caret.
    @State private var words: String
    @State private var sent: [String] = []
    @Environment(\.dynamicTypeSize) private var textSize
    @FocusState private var typing: Bool

    init(name: String, text: Binding<String>, lines: ClosedRange<Int>, unwritten: String? = nil) {
        (self.name, _text, self.lines, self.unwritten) = (name, text, lines, unwritten)
        _words = State(initialValue: text.wrappedValue == unwritten ? "" : text.wrappedValue)
    }

    private func shown(_ text: String) -> String { text == unwritten ? "" : text }

    var body: some View {
        // Very large, more than five lines wouldn't fit above the keyboard.
        let most = textSize.isAccessibilitySize ? min(5, lines.upperBound) : lines.upperBound
        // The same words, unseen, give it its height. An editor's lines are a little taller on a Mac.
        Text(words.isEmpty || words.hasSuffix("\n") ? words + " " : words).lineSpacing(1).lineLimit(min(lines.lowerBound, most)...most)
            .frame(maxWidth: .infinity, alignment: .topLeading).padding(.bottom, 1).hidden()
            .overlay {
                TextEditor(text: $words).scrollContentBackground(.hidden).scrollBounceBehavior(.basedOnSize).focused($typing)
                    .padding(.horizontal, -5).padding(.vertical, -8).accessibilityLabel(name)
            }
            .overlay(alignment: .topLeading) { if words.isEmpty { Text(unwritten ?? name).foregroundStyle(Color.muted).allowsHitTesting(false).accessibilityHidden(true) } }
            .padding(.vertical, onMac ? 3 : 0)
            .padding(.horizontal, onMac ? 10 : 0).padding(.vertical, onMac ? 5 : 0)
            .background { StaysInSight(typing: typing, text: words) }
            // A form on a Mac draws no box of its own, and bare words don't look like something to type in.
            .overlay { if onMac { RoundedRectangle(cornerRadius: 9).strokeBorder(typing ? Color.brass : Color.hairline, lineWidth: 1).allowsHitTesting(false) } }
            .task {
                guard let unwritten, text == unwritten else { return }
                try? await Task.sleep(for: .milliseconds(250))
                typing = true
            }
            .onChange(of: words) { _, now in
                guard now != shown(sent.last ?? text) else { return }
                sent.append(now)
                text = now
            }
            // Its own words come back a little later, by then perhaps a letter behind. Any others are undo, or another project's.
            .onChange(of: text) { _, now in if !sent.contains(now) { (sent, words) = ([], shown(now)) } }
            // Forgotten before the next letter counts as a new edit, so undo always gets through.
            .task(id: words) { try? await Task.sleep(for: .milliseconds(900)); if !Task.isCancelled { sent = [] } }
    }
}

/// Keeps the field being typed in above the keyboard, also while its words make it grow.
private struct StaysInSight: UIViewRepresentable {
    let typing: Bool
    let text: String
    func makeUIView(context: Context) -> UIView { let view = UIView(); view.isUserInteractionEnabled = false; return view }
    func updateUIView(_ view: UIView, context: Context) {
        guard typing else { return }
        // Once it has its new height, and again once the keyboard is up.
        for wait in [0.05, 0.5] { DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak view] in if let view { Self.show(view) } } }
    }
    private static func show(_ view: UIView) {
        var above = view.superview
        while let next = above, !(next is UIScrollView) { above = next.superview }
        guard let page = above as? UIScrollView else { return }
        var place = view.convert(view.bounds, to: page).insetBy(dx: 0, dy: -12)
        let room = page.bounds.inset(by: page.adjustedContentInset).height
        if place.height > room { place = CGRect(x: place.minX, y: place.maxY - room, width: place.width, height: room) }
        page.scrollRectToVisible(place, animated: true)
    }
}

extension View {
    /// Return asks, where a field with many lines would only add another. A Mac adds none, and says so instead.
    func asksOnReturn(_ words: Binding<String>, _ ask: @escaping () -> Void) -> some View {
        onSubmit(ask).onChange(of: words.wrappedValue) { _, now in
            if now.hasSuffix("\n") { words.wrappedValue = String(now.dropLast()); ask() }
        }
    }

    /// A Mac draws a button in a form the same whether it can be pressed or not, and an iPhone does so with one that has an icon. This shows it. Goes before `disabled`.
    func dims(icon: Bool = false) -> some View { modifier(Dims(here: onMac || icon)) }
}

private struct Dims: ViewModifier {
    let here: Bool
    @Environment(\.isEnabled) private var enabled
    func body(content: Content) -> some View { content.opacity(here && !enabled ? 0.45 : 1) }
}

/// How tall the screen is. A zoomed one counts as the smaller screen it acts like.
@MainActor private var screenHeight: Double {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    return Double(scenes.first?.screen.bounds.height ?? 852)
}
/// An iPhone as short as the SE, where a page keeps to what matters.
@MainActor var shortPhone: Bool { !hasRoom(700) }
/// Whether the screen is at least this tall. A Mac window always counts.
@MainActor func hasRoom(_ height: Double) -> Bool { onMac || screenHeight >= height }
/// What a sheet of half the screen shows for certain, clear of the bottom edge.
@MainActor var halfPage: Double { screenHeight / 2 - 40 }

extension DynamicTypeSize {
    /// What stands in an empty field keeps to one line, so very large text gets the short words.
    func hint(_ words: String, _ short: String) -> Text { Text(isAccessibilitySize ? short : words).foregroundStyle(Color.muted) }
}

extension View {
    func fewLines(_ most: Int, reserve: Bool = false) -> some View { modifier(FewLines(most: most, reserve: reserve)) }
}

/// What a button does under the pointer. A label with a face of its own changes that face, so nothing sticks out from under it.
/// Any other label gets a soft gold field.
private struct HoverGlow: ViewModifier {
    let radius: Double?
    /// How far the field reaches past the label.
    var past = 0.0
    @State private var over = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View {
        let lit = over && enabled
        content.environment(\.lit, lit)
            .backgroundPreferenceValue(HasFace.self) { face in
                if lit, !face, let radius { RoundedRectangle(cornerRadius: radius).fill(Color.under).padding(.horizontal, -past).padding(.vertical, -past / 2) }
            }
            .transformPreference(HasFace.self) { $0 = false }
            .animation(still ? nil : .easeOut(duration: 0.12), value: lit)
            .onHover { over = $0 }
    }
}

private struct HasFace: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = nextValue() || value }
}

private struct OwnFace: ViewModifier {
    @Environment(\.lit) private var lit
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.colorMultiply(lit && scheme == .light ? Color(red: 0.94, green: 0.90, blue: 0.83) : .white).brightness(lit && scheme == .dark ? 0.09 : 0).hasFace()
    }
}

private struct Solid<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.lit) private var lit
    func body(content: Content) -> some View { content.background(lit ? Color.walnutLit : .walnut, in: shape).hasFace() }
}

private struct LitEdge<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.lit) private var lit
    func body(content: Content) -> some View {
        content.overlay { if lit { shape.strokeBorder(Color.gold, lineWidth: 2.5).allowsHitTesting(false) } }.hasFace()
    }
}

private struct Plate: ViewModifier {
    let color: Color, under: Color, radius: Double
    @Environment(\.lit) private var lit
    func body(content: Content) -> some View {
        content.background(lit ? under : color, in: .rect(cornerRadius: radius))
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(lit ? Color.accentSoft : Color.hairline, lineWidth: 1).allowsHitTesting(false) }.hasFace()
    }
}

/// Fills its row of a form. On a Mac only its words could be clicked otherwise.
private struct RowButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Group { if configuration.role == .destructive { configuration.label.foregroundStyle(.red) } else { configuration.label } }
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading).contentShape(.rect).opacity(configuration.isPressed ? 0.6 : 1).modifier(HoverGlow(radius: 8, past: 8))
    }
}

/// Opens from anywhere in its row. On a Mac the arrow touched the words otherwise.
private struct RowDisclosure: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { withAnimation(.snappy) { configuration.isExpanded.toggle() } } label: {
            HStack(spacing: 10) {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).rotationEffect(.degrees(configuration.isExpanded ? 90 : 0)).accessibilityHidden(true)
                configuration.label
            }
        }
        .accessibilityValue(configuration.isExpanded ? "Open" : "Closed")
        if configuration.isExpanded { configuration.content }
    }
}

struct QuietButton: PrimitiveButtonStyle {
    let radius: Double
    func makeBody(configuration: Configuration) -> some View { Button(configuration).buttonStyle(.plain).hoverGlow(radius) }
}

/// A flat button with softly rounded corners.
struct GlossButton: ButtonStyle {
    let strong: Bool
    func makeBody(configuration: Configuration) -> some View { Pill(configuration: configuration, strong: strong) }

    private struct Pill: View {
        let configuration: Configuration
        let strong: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var still
        var body: some View {
            configuration.label.font(.headline).multilineTextAlignment(.center).foregroundStyle(!enabled ? Color.muted : strong ? Color.onWalnut : Color.ink)
                // Only the words fade. A face that did would let the page behind it show through.
                .opacity(enabled ? 1 : 0.7)
                .padding(.horizontal, 20).padding(.vertical, 8).frame(minHeight: 48)
                .gloss(strong && enabled, in: .rect(cornerRadius: 12))
                .environment(\.sunk, configuration.isPressed).animation(still ? nil : .snappy(duration: 0.15), value: configuration.isPressed)
                .hoverGlow()
                .contentShape(.rect(cornerRadius: 12))
        }
    }
}

extension View {
    /// The face of the buttons: solid walnut, or paper with a fine line round it.
    func gloss(_ strong: Bool, in shape: some InsettableShape) -> some View { modifier(Gloss(strong: strong, shape: shape)) }
}

private struct Gloss<S: InsettableShape>: ViewModifier {
    let strong: Bool
    let shape: S
    @Environment(\.colorScheme) private var scheme
    @Environment(\.sunk) private var sunk
    @Environment(\.lit) private var lit
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        Group {
            if contrast == .increased {
                content.background(color, in: shape)
                    .overlay { shape.strokeBorder(Color.ink, lineWidth: sunk ? 3 : 1).allowsHitTesting(false) }
            } else {
                content.background { face }.scaleEffect(sunk ? 0.98 : 1)
            }
        }
        .hasFace()
    }

    private var color: Color { strong ? (lit ? .walnutLit : .walnut) : lit ? .chosen : .surface }

    private var face: some View {
        shape.fill(color)
            .shadow(color: .black.opacity(scheme == .light ? (strong ? 0.16 : 0.05) : 0), radius: sunk ? 1 : 3, y: sunk ? 0 : 1.5)
            .overlay { if !strong { shape.strokeBorder(lit ? Color.accentSoft : Color.hairline, lineWidth: 1) } }
    }
}

extension View {
    /// The same face in one solid color.
    func polished(_ color: Color, in shape: some InsettableShape) -> some View {
        background { shape.fill(color).shadow(color: .black.opacity(0.12), radius: 3, y: 1.5) }
    }
}

extension EnvironmentValues {
    /// Whether the button around this is held down.
    @Entry var sunk = false
    /// Whether the pointer is on the button around this.
    @Entry var lit = false
}

/// For buttons that draw their own face: it gives a little while held.
struct SinkButton: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var still
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.environment(\.sunk, configuration.isPressed && !still).animation(still ? nil : .snappy(duration: 0.15), value: configuration.isPressed).hoverGlow()
    }
}

extension Font {
    /// Headings, in the serif of the name.
    static func display(_ style: Font.TextStyle, _ weight: Font.Weight = .medium) -> Font { .system(style, design: .serif, weight: weight) }
}

func clock(_ seconds: Double) -> String {
    let whole = Int(max(0, seconds).rounded())
    return "\(whole / 60):" + String(format: "%02d", whole % 60)
}

/// Puts the keyboard away, so the video is in sight again and Space plays it.
@MainActor func endTyping() { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }

/// With tenths, where a small step has to show.
func tenths(_ seconds: Double) -> String {
    let all = (max(0, seconds) * 10).rounded() / 10, minutes = Int(all / 60)
    return "\(minutes):" + String(format: "%04.1f", all - Double(minutes) * 60)
}

func cutLine(_ before: Double, _ after: Double) -> String {
    // A small cut can leave the rounded time as it was.
    if clock(before) != clock(after) { return "\(clock(before)) cut to \(clock(after))" }
    let saved = ((before - after) * 10).rounded() / 10
    return saved > 0 ? "\(clock(before)), \(saved.formatted(.number.precision(.fractionLength(1))))s cut" : "\(clock(before)), nothing cut"
}
