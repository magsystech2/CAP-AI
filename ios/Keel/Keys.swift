import GameController
import SwiftUI

// Every shortcut, and the list that shows while ⌘, ⌥ or ⌃ is held.

struct Shortcut: Hashable {
    let keys: String, does: String
    init(_ keys: String, _ does: String) { (self.keys, self.does) = (keys, does) }
    var held: Set<Character> { Set(keys.filter { "⌘⌥⌃⇧".contains($0) }) }
}

/// Where a shortcut works.
enum KeyPlace: String, CaseIterable, Identifiable {
    case home = "Home and Projects", picking = "While choosing projects", surprise = "Surprise", playing = "Playing a video", editing = "Editing",
         words = "Words", review = "Reviewing the cuts", tools = "Tools beside the video", trend = "TrendFrame, one template open", camera = "Camera", always = "Any time"
    var id: Self { self }

    /// Each of these is also in the menu bar, or in the page's own keys.
    var shortcuts: [Shortcut] {
        let list: [(String, String)] = switch self {
        case .home: [("⌘I", "Import a video"), ("⌘R", "Record"), ("⇧⌘A", "Auto cut"), ("⇧⌘E", "Manual edit"), ("⇧⌘D", "Describe"), ("⌘↩", "Open your last project"),
                     ("⌘1", "Home"), ("⌘2", "Projects"), ("⌘3", "Multi"), ("⌘4", "Surprise"), ("⌘T", "TrendFrame"), ("⌘K", "All tools"), ("⌘,", "Settings"),
                     ("⌘F", "Find a project"), ("⌥⌘S", "Choose projects"), ("⌥⌘G", "Grid or list"), ("⌃⌘S", "Show or hide the sidebar")]
        case .picking: [("⌥⌘A", "Choose all, or none"), ("⌘E", "Change size or split"), ("⌘S", "Save to Photos"), ("⌘⌫", "Delete"), ("⌥⌘S", "Stop choosing")]
        case .surprise: [("⌘S", "Save the video"), ("⌘↩", "Open it in the editor"), ("⇧⌘R", "Surprise me again"), ("⇧⌘T", "Another style"), ("⇧⌘P", "Choose other photos"), ("⌥⌘R", "Tall or wide"), ("Space", "Play or pause")]
        case .playing: [("Space", "Play or pause"), ("←  →", "Back or forward 1 second"), ("⇧←  ⇧→", "Back or forward 5 seconds"), (",  .", "One frame back or forward"),
                        ("↑  ↓", "Previous or next cut"), ("⌘←  ⌘→", "Start or end"), ("⇧⌘F", "Full screen preview"), ("⇧⌘M", "Sound on or off")]
        case .editing: [("⌘J", "Ask LineCut"), ("⌘B", "Split at the playhead"), ("⌘⌫", "Remove this part"), ("⌘Z", "Undo"), ("⇧⌘Z", "Redo"), ("⇧⌘O", "Original or cut"), ("⇧⌘C", "Compare cuts"),
                        ("⌥⌘F", "First pass"), ("⌥⌘P", "Next pause length"), ("⌥⌘R", "Next shape"), ("⌥⌘=", "Faster"), ("⌥⌘−", "Slower"),
                        ("⌘=", "Zoom in"), ("⌘−", "Zoom out"), ("⌘0", "Whole video"), ("⌘E", "Review, or export"), ("⌘[", "Close the project")]
        case .words: [("⌘F", "Find a word"), ("⌘D", "Cut or put back this line"), ("⌥↩", "Cut or put back this word"), ("⌥←  ⌥→", "Previous or next word"), ("⌥↑  ⌥↓", "Previous or next line"), ("⌥⌘V", "Show or hide the picture")]
        case .review: [("⌥←  ⌥→", "Previous or next cut"), ("⌥↩", "Put back, or cut again"), ("⌥H", "Hear it"), ("⌥⌘↩", "Looks right")]
        case .tools: [("⌥⌘1", "Words")] + EditorView.Tool.rail.enumerated().map { ("⌥⌘\($0.offset + 2)", $0.element.rawValue.capitalized) }
                     + [("⌥⌘0", "Cover"), ("⌥⌘L", "Layouts"), ("⌥⌘B", "Brand"), ("⌥⌘I", "Shrink or show the tools"), ("Esc", "Close the tool")]
        case .trend: [("→  ↓", "Next template"), ("←  ↑", "Previous template"), ("Return", "Add your photos"), ("S", "Save the template"), ("Esc", "Back")]
        case .camera: [("Space", "Start or pause filming"), ("Return", "Done"), ("⌫", "Delete the last part"), ("F", "Switch camera"), ("L", "Light"), ("T", "Timer"), ("S", "Script"), ("G", "Grid"), (",", "Camera settings"), ("Esc", "Close")]
        case .always: [("⌃⌘1", "Match this Mac"), ("⌃⌘2", "Light"), ("⌃⌘3", "Dark"), ("⇧⌘L", "Light or dark"), ("⌘N", "New window"), ("⌘/", "All shortcuts")]
        }
        return list.map { Shortcut($0.0, $0.1) }
    }
}

/// Which of ⌘, ⌥, ⌃ and ⇧ are down.
@MainActor @Observable final class HeldKeys {
    static let shared = HeldKeys()
    /// Empty until a key has been down for a moment, so a quick ⌘Z shows nothing.
    private(set) var shown: Set<Character> = []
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
        down[code] = pressed ? key : nil
        if down.isEmpty { used = false }
        let held = Set(down.values)
        // VoiceOver has ⌃⌥ for itself, and ⌥ types accents.
        guard !used, !held.subtracting(["⇧"]).isEmpty, !UIAccessibility.isVoiceOverRunning, !Typing.shared.isOn || held.contains("⌘") else { return show([]) }
        if !shown.isEmpty { return show(held) }
        wait?.cancel()
        wait = Task { try? await Task.sleep(for: .seconds(0.2)); if !Task.isCancelled { shown = held } }
    }

    private func clear() { (down, used) = ([:], false); show([]) }
    private func show(_ held: Set<Character>) { wait?.cancel(); wait = nil; if shown != held { shown = held } }
}

/// The shortcuts that go with the keys being held, for the page in front.
struct KeyHints: View {
    /// A page that lies over everything else names itself.
    var only: KeyPlace?
    private let keys = HeldKeys.shared
    @FocusedValue(\.home) private var home
    @FocusedValue(\.picks) private var picks
    @FocusedValue(\.surprise) private var surprise
    @FocusedValue(\.page) private var page
    @FocusedValue(\.editor) private var editor
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.appearsActive) private var isFront

    private var places: [KeyPlace] {
        if let only { return [only] }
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

    /// Everything that needs the keys held. The rest waits for its own key, so the list stays short.
    private func matches(_ place: KeyPlace) -> [Shortcut] {
        guard only == nil else { return place.shortcuts }
        let held = keys.shown
        // The review has the word keys while it is open.
        return place.shortcuts.filter { (key: Shortcut) -> Bool in
            if place == .words, editor?.reviewAt != nil, key.keys.hasPrefix("⌥←") || key.keys == "⌥↩" { return false }
            let more = key.held.subtracting(held), free: Set<Character> = held.contains("⌘") ? ["⇧"] : ["⇧", "⌘"]
            return held.isSubset(of: key.held) && more.isSubset(of: free)
        }
    }

    var body: some View {
        // Where two pages use the same keys, the one in front has them.
        let list = isFront && !keys.shown.isEmpty ? places.flatMap(matches).reduce(into: [Shortcut]()) { list, key in if !list.contains(where: { $0.keys == key.keys }) { list.append(key) } } : []
        ZStack {
            if !list.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 216), spacing: 22, alignment: .leading)], alignment: .leading, spacing: 9) {
                        ForEach(list, id: \.self) { key in
                            HStack(spacing: 10) {
                                KeyCap(key.keys)
                                Text(key.does).font(.system(size: 13)).foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.8)
                            }
                        }
                    }
                    if only == nil {
                        Text(keys.shown == ["⌘"] ? "Hold ⌥ or ⌃ as well for more" : "⌘/ shows every shortcut").font(.system(size: 12)).foregroundStyle(Color.muted)
                    }
                }
                .padding(18).frame(maxWidth: 860)
                .background(Color.surface, in: .rect(cornerRadius: 16))
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.hairline, lineWidth: 1) }
                .shadow(color: .black.opacity(0.18), radius: 24, y: 8)
                .padding(20).transition(.opacity)
            }
        }
        .animation(still ? nil : .easeOut(duration: 0.12), value: keys.shown)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// One shortcut, drawn as keys.
struct KeyCap: View {
    let keys: String
    init(_ keys: String) { self.keys = keys }
    var body: some View {
        Text(keys).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.brass).fixedSize()
            .padding(.horizontal, 7).frame(minWidth: 30, minHeight: 22)
            .background(Color.brassSoft.opacity(0.6), in: .rect(cornerRadius: 6))
    }
}

/// A button's own keys, shown on it while ⌘ is held.
private struct KeyTag: ViewModifier {
    let keys: String
    private let held = HeldKeys.shared
    init(keys: String) { self.keys = keys }
    func body(content: Content) -> some View {
        let shows = !held.shown.isEmpty && held.shown.isSubset(of: Shortcut(keys, "").held)
        content.overlay(alignment: .trailing) { if shows { KeyCap(keys).padding(.trailing, 8).allowsHitTesting(false).accessibilityHidden(true) } }.help(keys)
    }
}

extension View {
    @ViewBuilder func keyTag(_ keys: String) -> some View { if onMac { modifier(KeyTag(keys: keys)) } else { self } }
    @ViewBuilder func keyHints(_ only: KeyPlace? = nil) -> some View { if onMac { overlay(alignment: .bottom) { KeyHints(only: only) } } else { self } }
}
