import KeelCore
import SwiftUI
import UniformTypeIdentifiers

// LineCut for Mac is the iPhone app, laid out for a window, a mouse and a keyboard.

#if targetEnvironment(macCatalyst)
let onMac = true
let thisDevice = "Mac"
#else
let onMac = false
let thisDevice = "iPhone"
#endif

/// What the menu bar can ask of Home.
struct HomeActions {
    let open: () -> Void
    let film: () -> Void
    let templates: () -> Void
    let tools: () -> Void
    let show: (Workspace) -> Void
    let find: () -> Void
    let keys: () -> Void
}

/// What it can ask of the editor while nothing is open over it.
struct EditorActions {
    let back: () -> Void
    let words: () -> Void
    let tool: (EditorView.Tool) -> Void
    let cover: () -> Void
    /// Nil when there are no cuts to compare.
    let compare: (() -> Void)?
    let fullScreen: () -> Void
    let export: () -> Void
    /// Closer above 1, further away below it.
    let zoom: (Double) -> Void
    let fit: () -> Void
    let keys: () -> Void
}

extension FocusedValues {
    @Entry var home: HomeActions?
    @Entry var editor: EditorModel?
    @Entry var page: EditorActions?
}

extension EnvironmentValues {
    /// Set where a tool sits beside the video instead of in a sheet.
    @Entry var closePanel: (() -> Void)?
}

/// Whether someone is typing. A bare Space, or ⌘Delete, then belongs to the text and not to the video.
@MainActor @Observable final class Typing {
    static let shared = Typing()
    private(set) var isOn = false
    @ObservationIgnored private weak var field: UIResponder?
    /// The undo of the text being typed.
    var undo: UndoManager? { isOn ? field?.undoManager : nil }
    private init() {
        for (name, on) in [(UITextField.textDidBeginEditingNotification, true), (UITextView.textDidBeginEditingNotification, true),
                           (UITextField.textDidEndEditingNotification, false), (UITextView.textDidEndEditingNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
                let field = note.object as? UIResponder
                MainActor.assumeIsolated { (Typing.shared.isOn, Typing.shared.field) = (on, on ? field : nil) }
            }
        }
    }
}

/// No two items may share keys, with each other or with the system's own, such as its ⌘O. The Mac then quietly drops one, or the whole group.
struct MenuCommands: Commands {
    private let typing = Typing.shared
    @FocusedValue(\.home) private var home
    @FocusedValue(\.editor) private var editor
    @FocusedValue(\.page) private var page
    @AppStorage(Appearance.key) private var look = Appearance.light

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Import Video…") { home?.open() }.keyboardShortcut("i").disabled(home == nil)
            Button("Record") { home?.film() }.keyboardShortcut("r").disabled(home == nil)
            Divider()
            Button(editor?.needsReview == true ? "Review the Cuts…" : "Export…") { page?.export() }.keyboardShortcut("e").disabled(page == nil)
        }
        CommandGroup(replacing: .undoRedo) {
            // Text being typed has its own undo.
            Button("Undo") { if typing.isOn { typing.undo?.undo() } else { editor?.undo() } }.keyboardShortcut("z").disabled(!typing.isOn && (page == nil || editor?.canUndo != true))
            Button("Redo") { if typing.isOn { typing.undo?.redo() } else { editor?.redo() } }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!typing.isOn && (page == nil || editor?.canRedo != true))
        }
        CommandGroup(replacing: .help) {
            Button("Keyboard Shortcuts") { if let home { home.keys() } else { page?.keys() } }.keyboardShortcut("/").disabled(home == nil && page == nil)
        }
        CommandMenu("Go") {
            Button("Home") { home?.show(.home) }.keyboardShortcut("1").disabled(home == nil)
            Button("Projects") { home?.show(.projects) }.keyboardShortcut("2").disabled(home == nil)
            Button("Multi") { home?.show(.batch) }.keyboardShortcut("3").disabled(home == nil)
            Button("Surprise") { home?.show(.surprise) }.keyboardShortcut("4").disabled(home == nil)
            Button("TrendFrame") { home?.templates() }.keyboardShortcut("t").disabled(home == nil)
            Button("All Tools") { home?.tools() }.keyboardShortcut("k").disabled(home == nil)
            Button("Settings") { home?.show(.profile) }.keyboardShortcut(",").disabled(home == nil)
            Divider()
            Button("Find a Project") { home?.find() }.keyboardShortcut("f").disabled(home == nil)
            Button("Close Project") { page?.back() }.keyboardShortcut("[").disabled(page == nil)
            Button("Switch Light or Dark") { look = look == .dark || look == .system && UITraitCollection.current.userInterfaceStyle == .dark ? .light : .dark }.keyboardShortcut("l", modifiers: [.command, .shift])
        }
        CommandMenu("Cut") {
            Button("Play or Pause") { editor?.toggle() }.keyboardShortcut(.space, modifiers: []).disabled(editor == nil || typing.isOn)
            Button("Full Screen Preview") { page?.fullScreen() }.keyboardShortcut("f", modifiers: [.command, .shift]).disabled(page == nil)
            Button(editor?.showsCut == false ? "Show Cut" : "Show Original") { editor?.showsCut.toggle() }.keyboardShortcut("o", modifiers: [.command, .shift]).disabled(page == nil)
            Button("Compare Cuts") { page?.compare?() }.keyboardShortcut("c", modifiers: [.command, .shift]).disabled(page?.compare == nil)
            Divider()
            Button("Ask LineCut…") { page?.tool(.ask) }.keyboardShortcut("j").disabled(page == nil)
            Button("Split") { editor?.split() }.keyboardShortcut("b").disabled(page == nil || editor?.canSplit != true)
            Button("Remove Part") { editor?.removeScene() }.keyboardShortcut(.delete).disabled(page == nil || editor?.removableScene == nil || typing.isOn)
            Divider()
            Group {
                Button("Zoom In") { page?.zoom(1.4) }.keyboardShortcut("=")
                Button("Zoom Out") { page?.zoom(1 / 1.4) }.keyboardShortcut("-")
                Button("Show the Whole Video") { page?.fit() }.keyboardShortcut("0")
            }.disabled(page == nil)
        }
        CommandMenu("Tools") {
            Group {
                Button("Words") { page?.words() }.keyboardShortcut("1", modifiers: [.command, .option])
                ForEach(EditorView.Tool.rail.enumerated(), id: \.element) { place, tool in
                    Button(tool.rawValue.capitalized) { page?.tool(tool) }.keyboardShortcut(KeyEquivalent(Character("\(place + 2)")), modifiers: [.command, .option])
                }
                Button("Cover") { page?.cover() }.keyboardShortcut("0", modifiers: [.command, .option])
            }.disabled(page == nil)
        }
    }
}

/// Every shortcut on one page.
struct ShortcutsSheet: View {
    @Environment(\.dismiss) private var dismiss
    private static let groups: [(String, [(String, String)])] = [
        ("Anywhere on Home", [("⌘I", "Import a video"), ("⌘R", "Record"), ("⌘T", "TrendFrame"), ("⌘K", "All tools"), ("⌘F", "Find a project"), ("⌘1 to ⌘4", "Home, Projects, Multi, Surprise"), ("⌘,", "Settings")]),
        ("Playing a video", [("Space", "Play or pause"), ("←  →", "Back or forward 1 second"), ("⇧←  ⇧→", "Back or forward 5 seconds"), (",  .", "One frame back or forward"), ("↑  ↓", "Previous or next cut"), ("⌘←  ⌘→", "Start or end"), ("⇧⌘F", "Full screen preview")]),
        ("Editing", [("⌘J", "Ask LineCut to change something"), ("⌘B", "Split at the playhead"), ("⌘⌫", "Remove this part"), ("⌘Z  ⇧⌘Z", "Undo, redo"), ("⇧⌘O", "Show the original or the cut"), ("⇧⌘C", "Compare cuts"), ("⌘=  ⌘−  ⌘0", "Zoom in, out, whole video"), ("⌘E", "Review the cuts, or export"), ("⌥←  ⌥→", "Previous or next cut in the review"), ("⌥Return", "Put a cut back in the review"), ("⌘[", "Close the project")]),
        ("Tools beside the video", [("⌥⌘1", "Words")] + EditorView.Tool.rail.enumerated().map { ("⌥⌘\($0.offset + 2)", $0.element.rawValue.capitalized) } + [("⌥⌘0", "Cover"), ("Esc", "Close the tool")]),
        ("TrendFrame", [("→  ↓", "Next template"), ("←  ↑", "Previous template"), ("Return", "Add your photos"), ("S", "Save the template"), ("Esc", "Back")]),
        ("Camera", [("Space", "Start or pause filming")]),
        ("Any time", [("⇧⌘L", "Light or dark"), ("⌘N", "New window"), ("⌘/", "This list")]),
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Keyboard shortcuts").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done") { dismiss() }.fontWeight(.semibold).keyboardShortcut(.cancelAction)
            }
            .padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(Self.groups, id: \.0) { title, keys in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                            ForEach(keys, id: \.0) { key, does in
                                HStack(alignment: .firstTextBaseline) {
                                    Text(does).foregroundStyle(Color.ink)
                                    Spacer(minLength: 16)
                                    Text(key).fontWeight(.medium).foregroundStyle(Color.muted)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                }
                .padding(20)
            }
        }
        .foregroundStyle(Color.ink).fitsMac(height: 640)
    }
}

extension View {
    /// The window opens roomy and never gets too narrow for the editor.
    @ViewBuilder func macWindow() -> some View {
        #if targetEnvironment(macCatalyst)
        background(WindowRoom())
        #else
        self
        #endif
    }

    /// What every page needs. A Mac doesn't pass these on to a sheet, so each one is given them.
    @ViewBuilder func sharing(_ library: Library, compact: Bool = false) -> some View {
        let page = environment(library).tint(Color.ivory).toggleStyle(SwitchToggleStyle(tint: .brass))
        if onMac && compact { page.buttonStyle(.borderless).environment(\.popped, true).presentationCornerRadius(16) } else if onMac { page.buttonStyle(.borderless).environment(\.popped, true).presentationSizing(.page).presentationCornerRadius(16) } else { page }
    }

    /// Lets a menu keep its own drawn label instead of a Mac pop-up button.
    @ViewBuilder func flatMenu() -> some View {
        if onMac { menuStyle(.button).buttonStyle(.plain).hoverGlow(10).menuIndicator(.hidden) } else { self }
    }

    /// A short sheet that shows everything at once, on a solid page.
    @ViewBuilder func fitsMac(height: CGFloat) -> some View {
        if onMac { frame(width: 470, height: height).presentationSizing(.fitted).presentationBackground(Color.surface).presentationCornerRadius(16) } else { self }
    }

    /// Keeps a page from stretching across a wide window.
    @ViewBuilder func readable(_ width: CGFloat) -> some View {
        if onMac { frame(maxWidth: width).frame(maxWidth: .infinity) } else { self }
    }

    /// Takes videos dragged in from Finder.
    @ViewBuilder func takesVideos(_ over: Binding<Bool>, _ act: @escaping ([PickedVideo]) -> Bool) -> some View {
        if onMac {
            dropDestination(for: PickedVideo.self) { items, _ in
                guard !items.isEmpty else { return false }
                return act(items)
            } isTargeted: { over.wrappedValue = $0 }
        } else { self }
    }
}

#if targetEnvironment(macCatalyst)
private struct WindowRoom: UIViewRepresentable {
    final class Probe: UIView {
        override func didMoveToWindow() {
            guard let scene = window?.windowScene else { return }
            scene.sizeRestrictions?.minimumSize = CGSize(width: 980, height: 680)
            scene.titlebar?.titleVisibility = .hidden
        }
    }
    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ view: Probe, context: Context) {}
}
#endif

/// Saves a finished file where the person chooses. The Mac's way, next to Photos.
struct SaveToFolder: View {
    let url: URL
    var saved: () -> Void = {}
    @State private var copy: URL?
    @State private var choosing = false
    @State private var note = ""
    var body: some View {
        VStack(spacing: 8) {
            Button {
                do {
                    let place = try ProjectStore.exportURL(url.lastPathComponent)
                    try FileManager.default.copyItem(at: url, to: place)
                    (copy, choosing, note) = (place, true, "")
                } catch { note = "Couldn't get the file ready. Free up space, then try again." }
            } label: { Label("Save to a folder", systemImage: "folder").foregroundStyle(Color.onWalnut).frame(maxWidth: .infinity, minHeight: 34) }
                .mainButton().controlSize(.large)
            if !note.isEmpty { Text(note).font(.subheadline).foregroundStyle(Color.muted).multilineTextAlignment(.center) }
        }
        .fileMover(isPresented: $choosing, file: copy) { result in
            switch result {
            case .success(let place): note = "Saved as \(place.lastPathComponent)."; saved()
            case .failure: note = "That didn't save. Choose another folder."
            }
            tidy()
        } onCancellation: { tidy() }
    }
    private func tidy() { if let copy { ProjectStore.removeExport(copy) }; copy = nil }
}

/// Two fingers on a trackpad, or a mouse wheel.
struct ScrollPan: UIGestureRecognizerRepresentable {
    let moved: (CGFloat, Bool) -> Void
    let ended: () -> Void
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.allowedScrollTypesMask = .all
        pan.allowedTouchTypes = []
        return pan
    }
    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let move = pan.translation(in: pan.view)
        switch pan.state {
        case .began, .changed: moved(abs(move.x) > abs(move.y) ? move.x : move.y, pan.state == .began)
        case .ended, .cancelled, .failed: ended()
        default: break
        }
    }
}

/// A two-finger swipe either way, with how far it was heading when the fingers left.
struct ScrollSwipe: UIGestureRecognizerRepresentable {
    let moved: (CGSize) -> Void
    let ended: (CGSize, CGSize) -> Void
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.allowedScrollTypesMask = .all
        pan.allowedTouchTypes = []
        return pan
    }
    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let at = pan.translation(in: pan.view), speed = pan.velocity(in: pan.view)
        let move = CGSize(width: at.x, height: at.y)
        switch pan.state {
        case .began, .changed: moved(move)
        case .ended: ended(move, CGSize(width: at.x + speed.x * 0.2, height: at.y + speed.y * 0.2))
        case .cancelled, .failed: ended(.zero, .zero)
        default: break
        }
    }
}

/// One key, or a few held together, and what it does.
struct KeyPress {
    let key: String
    var held: UIKeyModifierFlags = []
    let act: () -> Void
    static let left = UIKeyCommand.inputLeftArrow, right = UIKeyCommand.inputRightArrow, up = UIKeyCommand.inputUpArrow, down = UIKeyCommand.inputDownArrow, escape = UIKeyCommand.inputEscape
}

/// Keys for the page behind which it lies. The system can use plain arrows to move its own focus, so this asks for them first.
struct PageKeys: UIViewRepresentable {
    /// Off while someone types or another page lies on top.
    var isOn = true
    let keys: [KeyPress]
    func makeUIView(context: Context) -> Host { Host() }
    func updateUIView(_ host: Host, context: Context) {
        host.keys = keys
        if host.isOn != isOn { host.isOn = isOn; host.listen() }
    }

    final class Host: UIView {
        var keys: [KeyPress] = []
        var isOn = true
        override var canBecomeFirstResponder: Bool { isOn }
        override var keyCommands: [UIKeyCommand]? {
            guard isOn else { return nil }
            return keys.map {
                let command = UIKeyCommand(input: $0.key, modifierFlags: $0.held, action: #selector(press))
                command.wantsPriorityOverSystemBehavior = true
                return command
            }
        }
        /// Once the page has settled, so it isn't handed straight back.
        func listen() {
            guard window != nil else { return }
            Task { [weak self] in
                guard let self else { return }
                if isOn { becomeFirstResponder() } else if isFirstResponder { resignFirstResponder() }
            }
        }
        override func didMoveToWindow() { super.didMoveToWindow(); listen() }
        @objc private func press(_ command: UIKeyCommand) { keys.first { $0.key == command.input && $0.held == command.modifierFlags }?.act() }
    }
}
