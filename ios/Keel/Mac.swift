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
    let add: (Intent) -> Void
    /// Nil without any projects.
    let last: (() -> Void)?
    let pick: (() -> Void)?
    let layout: () -> Void
    let sidebar: () -> Void
}

/// Goes to a page from wherever the person is, closing what lies over it.
struct GoActions {
    let show: (Workspace) -> Void
    /// Nil while Multi is working, like their buttons.
    let templates, tools: (() -> Void)?
    let add: ((Intent) -> Void)?
}

/// While projects are being chosen. Those that need one are nil until then.
struct PickActions {
    let all: () -> Void
    let export, save, delete: (() -> Void)?
    let done: () -> Void
}

/// For a surprise that has been made.
struct SurpriseActions {
    let save, edit, style, photos, turn, play: () -> Void
    let again: (() -> Void)?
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
    let find, cutLine, picture: (() -> Void)?
    let addText: () -> Void
    let trim: (Project.End) -> Void
    /// Cuts the sentence under the playhead, or brings it back.
    let sentence: (() -> Void)?
    let mute, fold, shape: () -> Void
    let pauses, pass: (() -> Void)?
    /// Looks right, or cuts what the first pass marked.
    let confirm: (() -> Void)?
    let speed: (Double) -> Void
}

extension FocusedValues {
    @Entry var home: HomeActions?
    @Entry var editor: EditorModel?
    @Entry var page: EditorActions?
    @Entry var picks: PickActions?
    @Entry var go: GoActions?
    @Entry var surprise: SurpriseActions?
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
    @FocusedValue(\.picks) private var picks
    @FocusedValue(\.go) private var go
    @FocusedValue(\.surprise) private var surprise
    @AppStorage(Appearance.key) private var look = Appearance.light

    /// A window over the open project has to close first.
    private var stays: Bool { go == nil || editor != nil && page == nil }

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Import Video…") { home?.open() }.keyboardShortcut("i").disabled(home == nil)
            Button("Record") { home?.film() }.keyboardShortcut("r").disabled(home == nil)
            Group {
                Button("Auto Cut…") { go?.add?(.auto) }.keyboardShortcut("5")
                Button("Manual Edit…") { go?.add?(.manual) }.keyboardShortcut("6")
            }.disabled(stays || go?.add == nil)
            Group {
                Button("Describe…") { home?.add(.describe) }.keyboardShortcut("j", modifiers: [.command, .option])
            }.disabled(home == nil)
            Divider()
            Button(surprise == nil ? "Open Last Project" : "Open in the Editor") { if let surprise { surprise.edit() } else { home?.last?() } }.keyboardShortcut(.return).disabled(surprise == nil && home?.last == nil)
            Button(editor?.needsReview == true ? "Review the Cuts…" : "Export…") { if let page { page.export() } else { picks?.export?() } }.keyboardShortcut("e").disabled(page == nil && picks?.export == nil)
            Button("Save to Photos") { if let surprise { surprise.save() } else { picks?.save?() } }.keyboardShortcut("s").disabled(surprise == nil && picks?.save == nil)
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
            Button("Home") { go?.show(.home) }.keyboardShortcut("1").disabled(stays)
            Button("Projects") { go?.show(.projects) }.keyboardShortcut("2").disabled(stays)
            Button("Multi") { go?.show(.batch) }.keyboardShortcut("3").disabled(stays)
            Button("Surprise") { go?.show(.surprise) }.keyboardShortcut("4").disabled(stays)
            Button("Templates") { go?.templates?() }.keyboardShortcut("t").disabled(stays || go?.templates == nil)
            Button("All Tools") { go?.tools?() }.keyboardShortcut("k").disabled(stays || go?.tools == nil)
            Button("Settings") { go?.show(.profile) }.keyboardShortcut(",").disabled(stays)
            Divider()
            Button(page == nil ? "Find a Project" : "Find a Word") { if let page { page.find?() } else { home?.find() } }.keyboardShortcut("f").disabled(home == nil && page?.find == nil)
            Button(picks == nil ? "Choose Projects" : "Stop Choosing") { if let picks { picks.done() } else { home?.pick?() } }.keyboardShortcut("s", modifiers: [.command, .option]).disabled(picks == nil && home?.pick == nil)
            Button("Choose All or None") { picks?.all() }.keyboardShortcut("a", modifiers: [.command, .option]).disabled(picks == nil)
            Button("Grid or List") { home?.layout() }.keyboardShortcut("g", modifiers: [.command, .option]).disabled(home == nil)
            Button("Close Project") { page?.back() }.keyboardShortcut("[").disabled(page == nil)
            Button("Switch Light or Dark") { look = look == .dark || look == .system && UITraitCollection.current.userInterfaceStyle == .dark ? .light : .dark }.keyboardShortcut("l", modifiers: [.command, .option])
            Button("Show or Hide the Sidebar") { home?.sidebar() }.keyboardShortcut("s", modifiers: [.command, .control]).disabled(home == nil)
            Menu("Appearance") {
                ForEach(Array([Appearance.system, .light, .dark].enumerated()), id: \.element) { place, one in
                    Button(one.title) { look = one }.keyboardShortcut(KeyEquivalent(Character("\(place + 1)")), modifiers: [.command, .control])
                }
            }
        }
        CommandMenu("Cut") {
            Button("Play or Pause") { if let editor { editor.toggle() } else { surprise?.play() } }.keyboardShortcut(.space, modifiers: []).disabled(editor == nil && surprise == nil || typing.isOn)
            Button("Sound On or Off") { page?.mute() }.keyboardShortcut("u", modifiers: [.command, .option]).disabled(page == nil)
            Button("Full Screen Preview") { page?.fullScreen() }.keyboardShortcut("f", modifiers: [.command, .option]).disabled(page == nil)
            Button(editor?.showsCut == false ? "Show Cut" : "Show Original") { editor?.showsCut.toggle() }.keyboardShortcut("o", modifiers: [.command, .option]).disabled(page == nil)
            Button("Compare Cuts") { page?.compare?() }.keyboardShortcut("c", modifiers: [.command, .option]).disabled(page?.compare == nil)
            Divider()
            Button("Ask LineCut…") { page?.tool(.ask) }.keyboardShortcut("j").disabled(page == nil)
            Button("Start the Video Here") { page?.trim(.start) }.keyboardShortcut("[", modifiers: [.command, .option]).disabled(page == nil || editor?.able.start != true || typing.isOn)
            Button("Split") { editor?.split() }.keyboardShortcut("b").disabled(page == nil || editor?.able.split != true || typing.isOn)
            Button("End the Video Here") { page?.trim(.end) }.keyboardShortcut("]", modifiers: [.command, .option]).disabled(page == nil || editor?.able.end != true || typing.isOn)
            Button("Add Text") { page?.addText() }.keyboardShortcut("t", modifiers: [.command, .option]).disabled(page == nil)
            Button(picks == nil ? "Remove \(editor?.placed?.capitalized ?? "Part")" : "Delete the Chosen…") { if let picks { picks.delete?() } else { editor?.remove() } }.keyboardShortcut(.delete).disabled(picks?.delete == nil && (page == nil || editor?.canRemove != true) || typing.isOn)
            Button("Cut or Put Back This Line") { page?.cutLine?() }.keyboardShortcut("d").disabled(page?.cutLine == nil || typing.isOn)
            Button("Cut or Put Back This Sentence") { page?.sentence?() }.keyboardShortcut("d", modifiers: [.command, .shift]).disabled(page?.sentence == nil || typing.isOn)
            Divider()
            Group {
                Button("Cut Pauses and Ums") { page?.pass?() }.keyboardShortcut("x", modifiers: [.command, .option]).disabled(page?.pass == nil)
                Button(editor?.isPreviewing == true ? "Cut These" : "Looks Right, Save…") { page?.confirm?() }.keyboardShortcut(.return, modifiers: [.command, .option]).disabled(page?.confirm == nil)
                Button(surprise == nil ? "Next Pause Length" : "Choose Other Photos…") { if let surprise { surprise.photos() } else { page?.pauses?() } }.keyboardShortcut("p", modifiers: [.command, .option]).disabled(page?.pauses == nil && surprise == nil)
                Button(surprise == nil ? "Next Shape" : "Tall or Wide") { if let surprise { surprise.turn() } else { page?.shape() } }.keyboardShortcut("r", modifiers: [.command, .option]).disabled(page == nil && surprise == nil)
                Button("Faster") { page?.speed(0.25) }.keyboardShortcut("=", modifiers: [.command, .option]).disabled(page == nil)
                Button("Slower") { page?.speed(-0.25) }.keyboardShortcut("-", modifiers: [.command, .option]).disabled(page == nil)
            }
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
                    Button(tool.title.capitalized) { page?.tool(tool) }.keyboardShortcut(KeyEquivalent(Character("\(place + 2)")), modifiers: [.command, .option])
                }
                Button("Cover") { page?.cover() }.keyboardShortcut("0", modifiers: [.command, .option])
                Button("Layouts") { page?.tool(.layouts) }.keyboardShortcut("y", modifiers: [.command, .option])
                Button("Brand") { page?.tool(.brand) }.keyboardShortcut("b", modifiers: [.command, .option])
                Divider()
                Button("Shrink or Show the Tools") { page?.fold() }.keyboardShortcut("i", modifiers: [.command, .option])
                Button("Show or Hide the Picture") { page?.picture?() }.keyboardShortcut("v", modifiers: [.command, .option]).disabled(page?.picture == nil)
            }.disabled(page == nil)
        }
        CommandMenu("Surprise") {
            Group {
                Button("Surprise Me Again") { surprise?.again?() }.keyboardShortcut("n", modifiers: [.command, .option]).disabled(surprise?.again == nil)
                Button("Another Style…") { surprise?.style() }.keyboardShortcut("k", modifiers: [.command, .option])
            }.disabled(surprise == nil)
        }
    }
}

/// Every shortcut on one page.
struct ShortcutsSheet: View {
    @Environment(\.dismiss) private var dismiss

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
                    ForEach(KeyPlace.allCases) { place in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(place.rawValue).font(.headline).accessibilityAddTraits(.isHeader)
                            ForEach(place.shortcuts, id: \.self) { key in
                                HStack(alignment: .firstTextBaseline) {
                                    Text(key.does).foregroundStyle(Color.ink)
                                    Spacer(minLength: 16)
                                    KeyCap(key.keys)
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

/// A short sheet's size. The system's fitted size is measured only as the sheet opens, so a page that got longer lost its top.
private struct ShortSheet: PresentationSizing {
    let height: CGFloat
    func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize { ProposedViewSize(width: 470, height: height) }
}

extension View {
    /// The window opens roomy and never gets too narrow for the editor.
    @ViewBuilder func macWindow(_ look: Appearance) -> some View {
        #if targetEnvironment(macCatalyst)
        background(WindowRoom(look: look))
        #else
        self
        #endif
    }

    /// What every page needs. A Mac doesn't pass these on to a sheet, so each one is given them.
    @ViewBuilder func sharing(_ library: Library, compact: Bool = false) -> some View {
        let page = environment(library).tint(Color.ivory).toggleStyle(SwitchToggleStyle(tint: .brass))
        if onMac && compact { page.buttonStyle(.borderless).environment(\.popped, true).presentationCornerRadius(16) } else if onMac { page.buttonStyle(.borderless).environment(\.popped, true).presentationSizing(.page).presentationCornerRadius(16) } else { page }
    }

    /// For switches in a menu, and for menus in a menu. The app's gold switches can't be drawn there: the choices came out gray and did nothing. The system draws check marks.
    func menuChoices() -> some View { toggleStyle(.automatic) }

    /// Lets a menu keep its own drawn label instead of a Mac pop-up button. Without a radius for a label that draws a face.
    @ViewBuilder func flatMenu(_ radius: Double? = 10) -> some View {
        if onMac { menuStyle(.button).buttonStyle(.plain).hoverGlow(radius).menuIndicator(.hidden) } else { self }
    }

    /// A short sheet that shows everything at once, on a solid page. If it can't get that height, it scrolls instead of losing its top.
    @ViewBuilder func fitsMac(height: CGFloat) -> some View {
        if onMac { frame(width: 470).frame(maxHeight: height).presentationSizing(ShortSheet(height: height)).presentationBackground(Color.surface).presentationCornerRadius(16) } else { self }
    }

    /// Keeps a page from stretching across a wide window.
    @ViewBuilder func readable(_ width: CGFloat, along page: CGFloat? = nil) -> some View {
        // Starts where a wider page's name does.
        if onMac, let page { frame(maxWidth: width).frame(maxWidth: page, alignment: .leading).frame(maxWidth: .infinity) }
        else if onMac { frame(maxWidth: width).frame(maxWidth: .infinity) } else { self }
    }

    /// The same for a form, which still scrolls with the pointer beside it.
    @ViewBuilder func readableForm(_ width: CGFloat) -> some View {
        if onMac { GeometryReader { page in contentMargins(.horizontal, max(0, (page.size.width - width) / 2), for: .scrollContent) } } else { self }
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
    let look: Appearance
    final class Probe: UIView {
        var look = Appearance.light { didSet { if look != oldValue { dress() } } }
        override func didMoveToWindow() {
            guard let scene = window?.windowScene else { return }
            scene.sizeRestrictions?.minimumSize = CGSize(width: 980, height: 680)
            scene.titlebar?.titleVisibility = .hidden
            dress()
        }

        /// macOS keeps the look a window opened with. "Match Mac" then changed nothing, and questions came in the old look. So the app as a whole is given the look, and its windows none of their own.
        private func dress() {
            guard window != nil else { return }
            DispatchQueue.main.async { [look] in
                guard let app = NSClassFromString("NSApplication")?.value(forKey: "sharedApplication") as? NSObject else { return }
                let names = [ColorScheme.light: "NSAppearanceNameAqua", .dark: "NSAppearanceNameDarkAqua"]
                for window in app.value(forKey: "windows") as? [NSObject] ?? [] {
                    if let own = window.value(forKeyPath: "appearance.name") as? String, names.values.contains(own) { window.setValue(nil, forKey: "appearance") }
                }
                let chosen = look.scheme.flatMap { names[$0] }.flatMap { (NSClassFromString("NSAppearance") as? NSObject.Type)?.perform(NSSelectorFromString("appearanceNamed:"), with: $0)?.takeUnretainedValue() }
                app.setValue(chosen, forKey: "appearance")
            }
        }
    }
    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ view: Probe, context: Context) { view.look = look }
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
