import GameController
import SwiftUI

// Every shortcut, and how each shows on its button while ⌘, ⌥ or ⌃ is held.

struct Shortcut: Hashable {
    let keys: String, does: String
    init(_ keys: String, _ does: String) { (self.keys, self.does) = (keys, does) }
    var held: Set<Character> { Set(keys.filter { "⌘⌥⌃⇧".contains($0) }) }
}

/// Where a shortcut works.
enum KeyPlace: String, CaseIterable, Identifiable {
    case home = "Home and Projects", picking = "While choosing projects", surprise = "Surprise", playing = "Playing a video", editing = "Editing",
         words = "Words", review = "Reviewing the cuts", tools = "Tools beside the video", trend = "One template open", camera = "Camera", always = "Any time"
    var id: Self { self }

    /// Each of these is also in the menu bar, or in the page's own keys.
    var shortcuts: [Shortcut] {
        let list: [(String, String)] = switch self {
        case .home: [("⌘I", "Import a video"), ("⌘R", "Record"), ("⌘5", "Auto cut"), ("⌘6", "Manual edit"), ("⌥⌘J", "Describe"), ("⌘↩", "Open your last project"),
                     ("⌘1", "Home"), ("⌘2", "Projects"), ("⌘3", "Multi"), ("⌘4", "Surprise"), ("⌘T", "Templates"), ("⌘K", "All tools"), ("⌘,", "Settings"),
                     ("⌘F", "Find a project"), ("⌥⌘S", "Choose projects"), ("⌥⌘G", "Grid or list"), ("⌃⌘S", "Show or hide the sidebar")]
        case .picking: [("⌥⌘A", "Choose all, or none"), ("⌘E", "Change size or split"), ("⌘S", "Save to Photos"), ("⌘⌫", "Delete"), ("⌥⌘S", "Stop choosing")]
        case .surprise: [("⌘S", "Save the video"), ("⌘↩", "Open it in the editor"), ("⌥⌘N", "Surprise me again"), ("⌥⌘K", "Another style"), ("⌥⌘P", "Choose other photos"), ("⌥⌘R", "Tall or wide"), ("Space", "Play or pause")]
        case .playing: [("Space", "Play or pause"), ("←  →", "Back or forward 1 second"), ("⇧←  ⇧→", "Back or forward 5 seconds"), (",  .", "One frame back or forward"),
                        ("↑  ↓", "Previous or next cut"), ("⌘←  ⌘→", "Start or end"), ("⌥⌘F", "Full screen preview"), ("⌥⌘U", "Sound on or off")]
        case .editing: [("⌘J", "Ask LineCut"), ("⌘B", "Split at the playhead"), ("⌥⌘[", "Start the video here"), ("⌥⌘]", "End the video here"), ("⌥⌘T", "Add text"), ("⌘⌫", "Remove this part or text"), ("⌘Z", "Undo"), ("⇧⌘Z", "Redo"), ("⌥⌘O", "Original or cut"), ("⌥⌘C", "Compare cuts"),
                        ("⌥⌘X", "Cut pauses and ums"), ("⌥⌘P", "Next pause length"), ("⌥⌘R", "Next shape"), ("⌥⌘=", "Faster"), ("⌥⌘−", "Slower"),
                        ("⌘=", "Zoom in"), ("⌘−", "Zoom out"), ("⌘0", "Whole video"), ("⌘E", "Review, or export"), ("⌘[", "Close the project")]
        case .words: [("⌘F", "Find a word"), ("⌘D", "Cut or put back this line"), ("⇧⌘D", "Cut or put back this sentence"), ("⌥↩", "Cut or put back this word"), ("⌥←  ⌥→", "Previous or next word"), ("⌥↑  ⌥↓", "Previous or next line"), ("⌥⌘V", "Show or hide the picture")]
        case .review: [("⌥←  ⌥→", "Previous or next cut"), ("⌥↩", "Put back, or cut again"), ("⌥H", "Hear it"), ("⌥⌘↩", "Looks right, save")]
        case .tools: [("⌥⌘1", "Words")] + EditorView.Tool.rail.enumerated().map { ("⌥⌘\($0.offset + 2)", $0.element.title) }
                     + [("⌥⌘0", "Cover"), ("⌥⌘Y", "Layouts"), ("⌥⌘B", "Brand"), ("⌥⌘I", "Shrink or show the tools"), ("Esc", "Close the tool")]
        case .trend: [("→  ↓", "Next template"), ("←  ↑", "Previous template"), ("Return", "Add your photos"), ("S", "Save the template"), ("Esc", "Back")]
        case .camera: [("Space", "Start or pause filming"), ("Return", "Done"), ("⌫", "Delete the last part"), ("F", "Switch camera"), ("L", "Light"), ("T", "Timer"), ("S", "Script"), ("G", "Grid"), (",", "Camera settings"), ("Esc", "Close")]
        case .always: [("⌃⌘1", "Match this Mac"), ("⌃⌘2", "Light"), ("⌃⌘3", "Dark"), ("⌥⌘L", "Light or dark"), ("⌘N", "New window"), ("⌘/", "All shortcuts")]
        }
        return list.map { Shortcut($0.0, $0.1) }
    }
}

/// Which of ⌘, ⌥, ⌃ and ⇧ are down.
@MainActor @Observable final class HeldKeys {
    static let shared = HeldKeys()
    /// Empty until a key has been down for a moment, so a quick ⌘Z shows nothing.
    private(set) var shown: Set<Character> = []
    /// Whether Settings leaves the list on.
    static let listKey = "showsKeyList"
    /// Keys that a button in sight already shows, so the list leaves them out.
    var onButtons: Set<String> { Set(buttons.values) }
    private var buttons: [UUID: String] = [:]
    func put(_ keys: String?, _ id: UUID) { if buttons[id] != keys { buttons[id] = keys } }
    @ObservationIgnored private var down: [GCKeyCode: Character] = [:]
    @ObservationIgnored private var wait: Task<Void, Never>?
    /// The shortcut was used, so the list stays away until every key is up.
    @ObservationIgnored private var used = false
    private static let keys: [GCKeyCode: Character] = [.leftGUI: "⌘", .rightGUI: "⌘", .leftAlt: "⌥", .rightAlt: "⌥", .leftControl: "⌃", .rightControl: "⌃", .leftShift: "⇧", .rightShift: "⇧"]

    private init() {
        guard onMac else { return }
        let center = NotificationCenter.default
        center.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { _ in MainActor.assumeIsolated { HeldKeys.shared.listen() } }
        // ⌘Tab leaves with the key still down, and its release is never seen.
        for name in [UIApplication.willResignActiveNotification, UIApplication.didBecomeActiveNotification, UIScene.willDeactivateNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { HeldKeys.shared.clear() } }
        }
        listen()
    }

    private func listen() {
        GCKeyboard.coalesced?.keyboardInput?.keyChangedHandler = { _, _, code, pressed in
            MainActor.assumeIsolated { HeldKeys.shared.change(code, pressed) }
        }
    }

    func change(_ code: GCKeyCode, _ pressed: Bool) {
        guard let key = Self.keys[code] else {
            if pressed, !down.isEmpty { used = true; show([]) }
            return
        }
        let real = Self.real
        down = down.filter { $0.key != code && real.contains($0.value) }
        if down.isEmpty { used = false }
        if pressed { down[code] = key }
        let held = Set(down.values)
        // That is how the Mac takes a screenshot, and the list would be in the picture. ⌘ alone lists those keys too.
        if held.isSuperset(of: ["⇧", "⌘"]) { used = true }
        // VoiceOver has ⌃⌥ for itself, and ⌥ types accents.
        guard !used, !held.subtracting(["⇧"]).isEmpty, !UIAccessibility.isVoiceOverRunning, !Typing.shared.isOn || held.contains("⌘") else { return show([]) }
        if !shown.isEmpty { return show(held) }
        wait?.cancel()
        wait = Task { try? await Task.sleep(for: .seconds(0.2)); if !Task.isCancelled { show(held) } }
    }

    /// What is down right now. A screenshot, for one, takes a key's release for itself, so it never gets here.
    private static var real: Set<Character> {
        #if targetEnvironment(macCatalyst)
        let now = CGEventSource.flagsState(.combinedSessionState), all: [(Character, CGEventFlags)] = [("⌘", .maskCommand), ("⌥", .maskAlternate), ("⌃", .maskControl), ("⇧", .maskShift)]
        return Set(all.filter { now.contains($0.1) }.map(\.0))
        #else
        return []
        #endif
    }

    private func clear() { (down, used) = ([:], false); show([]) }
    private func show(_ held: Set<Character>) {
        wait?.cancel(); wait = nil
        if shown != held { shown = held }
        if !held.isEmpty { wait = Task { repeat { try? await Task.sleep(for: .seconds(0.3)); if !Task.isCancelled, !held.isSubset(of: Self.real) { return clear() } } while !Task.isCancelled } }
    }
}

/// The shortcuts for the page in front that have no button in sight. A button shows its own.
private struct KeyHints: View {
    /// The sidebar, which has keys of its own to show.
    let leading: CGFloat
    private let keys = HeldKeys.shared
    @AppStorage(HeldKeys.listKey) private var wanted = true
    @FocusedValue(\.home) private var home
    @FocusedValue(\.picks) private var picks
    @FocusedValue(\.surprise) private var surprise
    @FocusedValue(\.page) private var page
    @FocusedValue(\.editor) private var editor
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.appearsActive) private var isFront

    private var places: [KeyPlace] {
        var here: [KeyPlace] = []
        if picks != nil { here.append(.picking) }
        if surprise != nil { here.append(.surprise) }
        if home != nil { here.append(.home) }
        if page != nil {
            if editor?.reviewAt != nil { here.append(.review) }
            if page?.cutLine != nil { here.append(.words) }
            here += [.editing, .playing, .tools]
        }
        return here.isEmpty ? [] : here + [.always]
    }

    private var list: [Shortcut] {
        guard wanted, isFront, !keys.shown.isEmpty else { return [] }
        return places.flatMap { place in place.shortcuts.filter { matches($0, place) } }
            // Where two pages use the same keys, the one in front has them.
            .reduce(into: [Shortcut]()) { list, key in if !list.contains(where: { $0.keys == key.keys }) { list.append(key) } }
            .filter { key in !key.keys.components(separatedBy: "  ").allSatisfy(keys.onButtons.contains) }
    }

    private func matches(_ key: Shortcut, _ place: KeyPlace) -> Bool {
        // The review has the word keys while it is open.
        if place == .words, editor?.reviewAt != nil, key.keys.hasPrefix("⌥←") || key.keys == "⌥↩" { return false }
        let held = keys.shown, more = key.held.subtracting(held), free: Set<Character> = held.contains("⌘") ? ["⇧"] : ["⇧", "⌘"]
        return held.isSubset(of: key.held) && more.isSubset(of: free)
    }

    var body: some View {
        let list = list
        ZStack {
            if !list.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 216), spacing: 22, alignment: .leading)], alignment: .leading, spacing: 9) {
                        ForEach(list, id: \.self) { key in
                            HStack(spacing: 10) {
                                KeyCap(key.keys)
                                Text(key.does).font(.system(size: 13, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8).modifier(Halo())
                            }
                        }
                    }
                    .allowsHitTesting(false)
                    HStack {
                        Spacer()
                        Button { wanted = false } label: {
                            Text("Don't show this again").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.brass)
                                .padding(.horizontal, 10).frame(height: 26).background(Color.surface, in: .capsule).ownFace().contentShape(.capsule)
                        }
                        .buttonStyle(.plain).hoverGlow().help("Turn it back on in Settings")
                    }
                }
                .foregroundStyle(Color.ink).padding(18).frame(maxWidth: 860)
                .background {
                    // Mostly see-through, and blurred so the words behind don't mix with these.
                    RoundedRectangle(cornerRadius: 16).fill(.ultraThinMaterial).overlay { RoundedRectangle(cornerRadius: 16).fill(Color.surface.opacity(0.25)) }.allowsHitTesting(false)
                }
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.hairline, lineWidth: 1).allowsHitTesting(false) }
                .padding(20).padding(.leading, leading).transition(.opacity)
            }
        }
        .animation(still ? nil : .easeOut(duration: 0.12), value: keys.shown)
        .accessibilityHidden(true)
    }
}

/// Keeps words readable over whatever shows through behind them.
private struct Halo: ViewModifier {
    func body(content: Content) -> some View {
        content.shadow(color: .surface, radius: 1).shadow(color: .surface, radius: 2).shadow(color: .surface, radius: 4)
    }
}

/// One shortcut, drawn as keys.
struct KeyCap: View {
    let keys: String, small: Bool
    init(_ keys: String, small: Bool = false) { (self.keys, self.small) = (keys, small) }
    var body: some View {
        Text(keys).font(.system(size: small ? 10.5 : 12, weight: .semibold)).foregroundStyle(Color.brass).fixedSize()
            .padding(.horizontal, small ? 4 : 7).frame(minWidth: small ? 18 : 30, minHeight: small ? 17 : 22)
            // Solid, so what is under it can't show through.
            .background(Color.brassSoft, in: .rect(cornerRadius: small ? 5 : 6)).background(Color.surface, in: .rect(cornerRadius: small ? 5 : 6))
            .overlay { RoundedRectangle(cornerRadius: small ? 5 : 6).strokeBorder(Color.brass.opacity(0.45), lineWidth: 0.75) }
    }
}

/// Where on a button its keys go, so they hide as little of it as they can.
enum KeySpot {
    /// Inside a wide button's end, a small one's upper corner, an icon's foot, a card's corners, over something thin, or before something small.
    case end, corner, foot, top, low, above, before

    var alignment: Alignment {
        switch self { case .end: .trailing; case .corner, .top: .topTrailing; case .foot: .bottom; case .low: .bottomTrailing; case .above: .top; case .before: .leading }
    }
    var inset: EdgeInsets {
        switch self { case .end: EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 8); case .top, .low: EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14); default: EdgeInsets() }
    }
    var offset: CGSize {
        switch self { case .corner: CGSize(width: 6, height: -9); case .above: CGSize(width: 0, height: -18); case .foot: CGSize(width: 0, height: 6); case .before: CGSize(width: -32, height: 0); default: .zero }
    }
}

/// A button's own keys, shown on it while ⌘, ⌥ or ⌃ is held. No keys, no tag, but it stays around the view either way:
/// a search field that lost its tag with the first letter was a new field, without the cursor.
private struct KeyTag: ViewModifier {
    let keys: String?, spot: KeySpot
    private let held = HeldKeys.shared
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.appearsActive) private var isFront
    @Environment(\.keysAway) private var away
    @State private var id = UUID()
    init(keys: String?, spot: KeySpot) { (self.keys, self.spot) = (keys, spot) }

    /// Keys that need none of the three show with any of them.
    private var shows: Bool {
        guard let keys, !held.shown.isEmpty, isEnabled, isFront, !away else { return false }
        let own = Shortcut(keys, "").held
        return own.isSubset(of: ["⇧"]) || held.shown.isSubset(of: own)
    }

    func body(content: Content) -> some View {
        content.overlay(alignment: spot.alignment) {
            if shows, let keys { KeyCap(keys, small: spot != .end && spot != .top && spot != .low).padding(spot.inset).offset(spot.offset).allowsHitTesting(false).accessibilityHidden(true) }
        }
        .onAppear { held.put(keys, id) }.onDisappear { held.put(nil, id) }
        .onChange(of: keys) { _, keys in held.put(keys, id) }
    }
}

extension EnvironmentValues {
    /// Something lies over the page, so its keys don't work.
    @Entry var keysAway = false
}

extension View {
    @ViewBuilder func keyTag(_ keys: String?, _ spot: KeySpot = .end) -> some View { if onMac { modifier(KeyTag(keys: keys, spot: spot)) } else { self } }
    @ViewBuilder func keyHints(leading: CGFloat) -> some View { if onMac { overlay(alignment: .bottom) { KeyHints(leading: leading) } } else { self } }
}
