import KeelCore
import SwiftUI
import UniformTypeIdentifiers

// CapAI for Mac is the iPhone app, laid out for a window, a mouse and a keyboard.

#if targetEnvironment(macCatalyst)
let onMac = true
let thisDevice = "Mac"
#else
let onMac = false
let thisDevice = "iPhone"
#endif

/// What the menu bar can ask of the open page.
struct HomeActions {
    let open: () -> Void
    let film: () -> Void
    let templates: () -> Void
    let tools: () -> Void
}

extension FocusedValues {
    @Entry var home: HomeActions?
    @Entry var editor: EditorModel?
    @Entry var export: (() -> Void)?
}

extension EnvironmentValues {
    /// Set where a tool sits beside the video instead of in a sheet.
    @Entry var closePanel: (() -> Void)?
}

/// Whether someone is typing. A bare Space, or ⌘Delete, then belongs to the text and not to the video.
@MainActor @Observable final class Typing {
    static let shared = Typing()
    private(set) var isOn = false
    private init() {
        for (name, on) in [(UITextField.textDidBeginEditingNotification, true), (UITextView.textDidBeginEditingNotification, true),
                           (UITextField.textDidEndEditingNotification, false), (UITextView.textDidEndEditingNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { Typing.shared.isOn = on } }
        }
    }
}

struct MenuCommands: Commands {
    private let typing = Typing.shared
    @FocusedValue(\.home) private var home
    @FocusedValue(\.editor) private var editor
    @FocusedValue(\.export) private var export

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open Video…") { home?.open() }.keyboardShortcut("o").disabled(home == nil)
            Button("Film a Take") { home?.film() }.keyboardShortcut("r").disabled(home == nil)
            Divider()
            Button("TrendFrame Templates") { home?.templates() }.keyboardShortcut("t").disabled(home == nil)
            Button("All Tools") { home?.tools() }.keyboardShortcut("k").disabled(home == nil)
        }
        CommandGroup(replacing: .saveItem) {
            Button("Export…") { export?() }.keyboardShortcut("e").disabled(export == nil)
        }
        CommandMenu("Cut") {
            Button("Play or Pause") { editor?.toggle() }.keyboardShortcut(.space, modifiers: []).disabled(editor == nil || typing.isOn)
            Divider()
            Button("Undo Edit") { editor?.undo() }.keyboardShortcut("z", modifiers: [.command, .option]).disabled(editor?.canUndo != true)
            Button("Redo Edit") { editor?.redo() }.keyboardShortcut("z", modifiers: [.command, .option, .shift]).disabled(editor?.canRedo != true)
            Divider()
            Button("Split") { editor?.split() }.keyboardShortcut("b").disabled(editor?.canSplit != true)
            Button("Remove Part") { editor?.removeScene() }.keyboardShortcut(.delete).disabled(editor?.removableScene == nil || typing.isOn)
        }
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
        if onMac && compact { page.buttonStyle(.borderless) } else if onMac { page.buttonStyle(.borderless).presentationSizing(.page) } else { page }
    }

    /// Lets a menu keep its own drawn label instead of a Mac pop-up button.
    @ViewBuilder func flatMenu() -> some View {
        if onMac { menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden) } else { self }
    }

    /// A short sheet that shows everything at once, on a solid page.
    @ViewBuilder func fitsMac(height: CGFloat) -> some View {
        if onMac { frame(width: 470, height: height).presentationSizing(.fitted).presentationBackground(Color.paper) } else { self }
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
            } label: { Label("Save to a folder", systemImage: "folder").foregroundStyle(Color.white).frame(maxWidth: .infinity, minHeight: 34) }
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

/// The four arrow keys, as a step back or on and whether it is up and down.
/// The system can use plain arrows to move its own focus, so this asks for them first.
struct ArrowKeys: UIViewRepresentable {
    let pressed: (Int, Bool) -> Void
    func makeUIView(context: Context) -> Host { Host() }
    func updateUIView(_ host: Host, context: Context) { host.pressed = pressed }

    final class Host: UIView {
        var pressed: ((Int, Bool) -> Void)?
        override var canBecomeFirstResponder: Bool { true }
        override var keyCommands: [UIKeyCommand]? {
            [UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow, UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow].map {
                let command = UIKeyCommand(input: $0, modifierFlags: [], action: #selector(arrow))
                command.wantsPriorityOverSystemBehavior = true
                return command
            }
        }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            // Once the page has settled, so it isn't handed straight back.
            if window != nil { Task { [weak self] in self?.becomeFirstResponder() } }
        }
        @objc private func arrow(_ command: UIKeyCommand) {
            let upright = [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow].contains(command.input)
            pressed?([UIKeyCommand.inputLeftArrow, UIKeyCommand.inputUpArrow].contains(command.input) ? -1 : 1, upright)
        }
    }
}
