import AVFoundation
import KeelCore
import PhotosUI
import SwiftUI

/// Films a take, in one go or in parts.
struct CameraView: View {
    /// Opens the script first.
    var prompting = false
    var photoLimit = 10
    /// Where each part goes the moment it is filmed, so nothing that happens later can lose it.
    @State var recording: Recording
    /// Gets the take, with the script it was read from.
    let done: (Recording) -> Void
    let files: () -> Void
    let photos: ([PhotosPickerItem]) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @AppStorage("script") private var script = ""
    @AppStorage("scriptPace") private var pace = Pace.normal
    @AppStorage("scriptSize") private var scriptSize = 22.0
    @AppStorage("frontCamera") private var front = true
    @AppStorage("cameraGrid") private var grid = false
    @AppStorage("cameraDelay") private var delay = 3
    @AppStorage("cameraLimit") private var limit = 900.0
    @AppStorage("camera4K") private var uhd = false
    @AppStorage("cameraFPS") private var fps = 30
    @AppStorage("cameraSteady") private var steady = true
    @AppStorage("cameraMic") private var mic = ""
    /// The camera always opens with the face in the small picture. Turning it off or swapping counts for one visit.
    @State private var wantsDuo = true
    @State private var duoFront = false
    @State private var framing = Framing.medium
    @AppStorage("cameraFollow") private var follows = true
    @AppStorage("cameraSmallX") private var smallX = Inset.usual.x
    @AppStorage("cameraSmallY") private var smallY = Inset.usual.y
    @AppStorage("cameraSmallWidth") private var smallWidth = Inset.usual.width
    @State private var insetStart: Inset?
    @State private var screen = CGRect.zero
    @State private var camera: CameraBase = Camera()
    @State private var lens = Lens()
    @State private var state = Phase.starting
    @State private var parts: [Part] = []
    @State private var countdown = 0
    @State private var scriptHeight = 0.0
    /// How long it takes to say the whole script.
    @State private var reading = 1.0
    @State private var began = Date.now
    /// Stopped right after it began, so nothing could be filmed.
    @State private var tooShort = false
    @State private var zoom = 1.0
    @State private var zoomStart = 1.0
    @State private var bright = 0.0
    @State private var brightStart = 0.0
    @State private var light = false
    @State private var screenBefore: CGFloat?
    @State private var mark: Mark?
    @State private var sheet: Sheet?
    @State private var leaving = false
    @State private var redoing = false
    @State private var notice: String?
    @State private var counting: Task<Void, Never>?
    @State private var picked: [PhotosPickerItem] = []
    /// Once the films are handed over, or thrown away, a late recording has nowhere to go.
    @State private var closed = false

    enum Phase: Equatable { case starting, ready, counting, recording, saving, problem(String, settings: Bool) }
    enum Sheet: String, Identifiable { case script, settings; var id: Self { self } }
    struct Part: Equatable { let url: URL, length: Double }
    struct Mark: Equatable { let place: CGPoint, locked: Bool, id = UUID() }

    private var filmed: Double { parts.reduce(0) { $0 + $1.length } }
    private var quality: Quality { Quality(uhd: uhd, fps: fps, steady: steady) }
    private var isReady: Bool { state == .ready }
    private var duo: DuoCamera? { camera as? DuoCamera }
    /// Whether the large picture comes from the front camera.
    private var isFront: Bool { duo != nil ? duoFront : front }
    private var inset: Inset {
        get { Inset(x: smallX, y: smallY, width: smallWidth) }
        nonmutating set { (smallX, smallY, smallWidth) = (newValue.x, newValue.y, newValue.width); duo?.place(newValue) }
    }

    /// The script box on screen.
    @State private var scriptBox = CGRect.zero

    /// The script never covers the small picture and its buttons: the picture moves below it.
    private func clearScript() {
        guard duo != nil, isReady, !script.isEmpty, insetStart == nil, screen.width > 0 else { return }
        let size = CGSize(width: screen.width + 32, height: (screen.width + 32) * 16 / 9), place = inset.rect(in: size)
        guard place.insetBy(dx: -14, dy: -14).intersects(scriptBox) else { return }
        inset = Inset(x: inset.x, y: (scriptBox.maxY + 20 + place.height / 2) / size.height, width: inset.width).settled(in: size)
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            if case .problem(let text, let settings) = state { trouble(text, settings: settings) } else {
                picture
                controls
            }
        }
        .environment(\.colorScheme, .dark).preferredColorScheme(.dark)
        .background { if onMac { PageKeys(isOn: sheet == nil && !leaving, keys: keys).accessibilityHidden(true) } }
        .statusBarHidden() // the clock was hard to read over a bright picture
        .task { await start(); if prompting && isReady { sheet = .script } }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear {
            counting?.cancel()
            screenLight(false)
            let camera = camera
            Task { await camera.close(leaving: true) }
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: quality) { _, _ in apply() }
        .onChange(of: state == .ready) { _, _ in clearScript() }
        .onChange(of: insetStart == nil) { _, _ in clearScript() }
        .onChange(of: wantsDuo) { _, _ in changeCameras() }
        .onChange(of: follows) { _, now in duo?.follow(now) }
        .onChange(of: framing) { _, now in duo?.frame(now) }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureSession.wasInterruptedNotification)) { _ in if duo != nil, state == .recording { stop() } }
        .onChange(of: mic) { _, now in camera.choose(mic: now) }
        .onChange(of: picked) { _, items in if !items.isEmpty { closed = true; photos(items); dismiss() } }
        .sheet(item: $sheet) { kind in
            switch kind {
            case .script: ScriptSheet(script: $script, pace: $pace, size: $scriptSize)
            case .settings: CameraSettings(lens: lens, duo: $wantsDuo, follows: $follows, framing: $framing, inset: Binding(get: { inset }, set: { inset = $0 }), uhd: $uhd, fps: $fps, steady: $steady, mic: $mic, bright: Binding(get: { bright }, set: { bright = $0; camera.brightness($0) }))
            }
        }
        .popup { $0.alert("Throw away this take?", isPresented: $leaving) {
            Button("Throw away", role: .destructive) { discard(); dismiss() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("What you filmed isn't saved yet.") } }
        .popup { $0.alert("Delete the last part?", isPresented: $redoing) {
            Button("Delete", role: .destructive) { if parts.popLast() != nil { recording.removeLast() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("You can film it again right after.") } }
        .popup { $0.alert("That part didn't save", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) { Button("OK") {}.keyboardShortcut(.defaultAction) } message: { Text(notice ?? "") } }
    }

    // MARK: Picture

    /// Shown in the shape it is filmed in, so nothing in the film was out of sight.
    private var picture: some View {
        GeometryReader { box in
            // A Mac's camera films wide, an iPhone's tall.
            let size = onMac ? CGSize(width: min(box.size.width, box.size.height * 16 / 9), height: min(box.size.height, box.size.width * 9 / 16))
                : CGSize(width: box.size.width, height: min(box.size.height, box.size.width * 16 / 9))
            CameraPreview(camera: camera) { place, point, locked in
                guard state != .starting else { return }
                camera.focus(point, locked: locked)
                bright = 0
                mark = Mark(place: place, locked: locked)
            } brighten: { change, began in
                if began { brightStart = bright }
                bright = min(2, max(-2, brightStart + change))
                camera.brightness(bright)
            } pinch: { scale, began in
                if began { zoomStart = zoom }
                zoom = min(lens.zoom.upperBound, max(lens.zoom.lowerBound, zoomStart * scale))
                camera.zoom(zoom, smooth: false)
            }
            .id(ObjectIdentifier(camera))
            .overlay { if grid { gridLines } }
            .overlay(alignment: .topLeading) { focusMark }
            .overlay { if light && isFront { ScreenLight(gap: duo == nil ? nil : inset.rect(in: size)).fill(.white).allowsHitTesting(false) } }
            .frame(width: size.width, height: size.height)
            .clipShape(.rect(cornerRadius: 28))
            .accessibilityHidden(true)
            .overlay(alignment: .topLeading) { if duo != nil { smallPicture(size) } }
            .frame(maxWidth: .infinity, maxHeight: onMac ? .infinity : nil)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge) // the marks on the picture keep their place
        .ignoresSafeArea()
    }

    /// The handles of the small picture. The camera draws the picture itself, so what shows is what gets filmed.
    private func smallPicture(_ size: CGSize) -> some View {
        let place = inset.rect(in: size), still = isReady && parts.isEmpty
        // Wider or narrower, while the upper right corner stays where it is.
        func stretch(_ old: CGRect, to width: Double) {
            let across = min(max(width, Inset.widths.lowerBound * size.width), Inset.widths.upperBound * size.width)
            inset = Inset(x: (old.maxX - across / 2) / size.width, y: (old.minY + across / Inset.shape / 2) / size.height, width: across / size.width)
        }
        return Color.clear.contentShape(.rect)
            .overlay(alignment: .topTrailing) {
                if isReady { Button("Turn off the second camera", systemImage: "xmark") { wantsDuo = false }.buttonStyle(CornerButton()).offset(x: 14, y: -14) }
            }
            .overlay(alignment: .topLeading) {
                if isReady { Button("Swap cameras", systemImage: "arrow.left.arrow.right") { swap() }.buttonStyle(CornerButton()).offset(x: -14, y: -14) }
            }
            .overlay(alignment: .bottomLeading) {
                if isReady {
                    Image(systemName: "arrow.down.left.and.arrow.up.right").modifier(CornerMark()).offset(x: -14, y: 14)
                        .gesture(DragGesture(coordinateSpace: .global).onChanged { move in
                            let from = insetStart ?? inset.settled(in: size)
                            insetStart = from
                            let old = from.rect(in: size)
                            stretch(old, to: old.width - move.translation.width)
                        }.onEnded { _ in insetStart = nil; inset = inset.settled(in: size) })
                        .accessibilityElement()
                        .accessibilityLabel("Size of the small picture").accessibilityValue("\(Int((inset.width * 100).rounded())) percent")
                        .accessibilityAdjustableAction { way in
                            stretch(place, to: place.width + (way == .increment ? 0.05 : -0.05) * size.width)
                            inset = inset.settled(in: size)
                        }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if follows && (isReady || state == .recording) {
                    Button { framing = framing.next } label: {
                        Text(framing == .wide ? "Wide" : framing == .medium ? "Medium" : "Close").font(.caption.bold()).foregroundStyle(.white)
                            .padding(.horizontal, 9).frame(height: 28).background(.black.opacity(0.65), in: .capsule).ownFace().frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                    }
                    .quietButton().padding(.trailing, 4).offset(y: 14)
                    .accessibilityLabel("Face zoom, \(framing.rawValue)")
                }
            }
            .overlay { if still { RoundedRectangle(cornerRadius: place.width * 0.12).strokeBorder(.white.opacity(0.5), lineWidth: 1) } }
            .frame(width: place.width, height: place.height)
            .onTapGesture { swap() }
            .gesture(DragGesture(coordinateSpace: .global).onChanged { move in
                let from = insetStart ?? inset.settled(in: size)
                insetStart = from
                inset = Inset(x: from.x + move.translation.width / size.width, y: from.y + move.translation.height / size.height, width: from.width)
            }.onEnded { _ in insetStart = nil; inset = inset.settled(in: size) })
            .simultaneousGesture(MagnifyGesture().onChanged { pinch in
                let from = insetStart ?? inset.settled(in: size)
                insetStart = from
                inset = Inset(x: from.x, y: from.y, width: from.width * pinch.magnification)
            }.onEnded { _ in insetStart = nil; inset = inset.settled(in: size) })
            .offset(x: place.minX, y: place.minY)
            .disabled(state != .ready && state != .recording && state != .counting)
    }

    private var gridLines: some View {
        Canvas { context, size in
            var path = Path()
            for n in [1.0, 2.0] {
                let x = n * size.width / 3, y = n * size.height / 3
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(path, with: .color(.white.opacity(0.5)), lineWidth: 0.8)
        }.allowsHitTesting(false)
    }

    @ViewBuilder private var focusMark: some View {
        if let mark {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 8).strokeBorder(Color.brass, lineWidth: 1.5).frame(width: 76, height: 76)
                    .overlay(alignment: .trailing) { Image(systemName: "sun.max.fill").font(.footnote).foregroundStyle(Color.brass).offset(x: 24, y: -bright * 18) }
                if mark.locked { Text("Focus and light locked").font(.caption.weight(.semibold)).foregroundStyle(.black).padding(.horizontal, 8).padding(.vertical, 3).background(Color.brass, in: .capsule).fixedSize() }
            }
            .frame(width: 76)
            .offset(x: mark.place.x - 38, y: mark.place.y - 38)
            .allowsHitTesting(false)
            .task(id: mark) {
                guard !mark.locked else { return }
                try? await Task.sleep(for: .seconds(2.5))
                if !Task.isCancelled { self.mark = nil }
            }
        }
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 0) {
            top
            HStack(alignment: .top, spacing: 8) {
                let shown = state != .recording && state != .counting
                if shown && railOnLeft { rail }
                if script.isEmpty { Spacer(minLength: 0) } else { prompter.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { scriptBox = $0; clearScript() } }
                if shown && !railOnLeft { rail.padding(.top, duo == nil ? 0 : -56) } else if !shown { Color.clear.frame(width: 52, height: 1) }
            }
            .animation(reduceMotion ? nil : .snappy, value: railOnLeft)
            .padding(.top, 8)
            Spacer(minLength: 0)
            if state == .counting { Text("\(countdown)").font(.system(size: 96, weight: .bold)).foregroundStyle(.white).shadow(radius: 8) }
            Spacer(minLength: 0)
            Group {
                if lens.steps.count > 1 { zoomSteps.padding(.bottom, 10) }
                if state != .recording && state != .counting && parts.isEmpty { lengths.padding(.bottom, 38) } else { meter.padding(.bottom, 38) }
            }
            .frame(maxWidth: .infinity, alignment: rows)
            bottom
        }
        .animation(reduceMotion ? nil : .snappy, value: rows)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { screen = $0 }
        .padding(.horizontal, 16).padding(.vertical, onMac ? 12 : 0)
        .padding(.top, !onMac && screen.width > 0 && screen.minY < 20 ? 10 : 0) // an iPhone with a Home button has no edge of its own up there
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// The zoom and what's below it step aside too, when the small picture comes under them.
    private var rows: Alignment {
        guard duo != nil, screen.width > 0 else { return .center }
        let width = screen.width + 32, place = inset.rect(in: CGSize(width: width, height: width * 16 / 9)), end = screen.maxY - 110
        guard place.minY - 22 < end, place.maxY + 22 > end - 98, abs(place.midX - width / 2) < place.width / 2 + 14 + 122 else { return .center }
        return place.midX > width / 2 ? .leading : .trailing
    }

    /// The tools step aside when the small picture comes under them.
    private var railOnLeft: Bool {
        guard duo != nil, screen.width > 0 else { return false }
        let width = screen.width + 32, place = inset.rect(in: CGSize(width: width, height: width * 16 / 9))
        return place.maxX + 14 > width - 68 && place.minY - 22 < screen.minY + 4 + 310
    }

    private var top: some View {
        HStack {
            if state == .recording || state == .counting { Color.clear.frame(width: 48, height: 48) } else {
                Button("Close", systemImage: "xmark") { leave() }.keyTag("Esc", .foot).disabled(state == .saving).accessibilityLabel("Close")
            }
            Spacer()
            if state == .recording {
                TimelineView(.periodic(from: began, by: 1)) { now in
                    Label("\(clock(filmed + now.date.timeIntervalSince(began))) / \(clock(limit))", systemImage: "record.circle").font(.headline.monospacedDigit())
                        .labelStyle(.titleAndIcon).padding(.horizontal, 12).padding(.vertical, 6).background(.red, in: .capsule)
                }
            } else if !parts.isEmpty {
                Text("\(parts.count == 1 ? "1 part" : "\(parts.count) parts"), \(clock(filmed))").font(.headline.monospacedDigit())
                    .padding(.horizontal, 12).padding(.vertical, 6).glassEffect(.filming, in: .capsule)
            }
            Spacer()
            Color.clear.frame(width: 48, height: 48)
        }
        .labelStyle(CircleIcon())
        .foregroundStyle(.white)
        .padding(.top, 4)
    }

    /// The tools down the side, as in other video cameras.
    private var rail: some View {
        VStack(spacing: 2) {
            tool("Switch camera", "arrow.triangle.2.circlepath") { turn() }.keyTag("F", .foot)
            if DuoCamera.isSupported { tool(wantsDuo ? "Second camera on" : "Second camera off", wantsDuo ? "pip.fill" : "pip", on: wantsDuo) { wantsDuo.toggle() } }
            tool(light ? "Light on" : "Light off", light ? "bolt.fill" : "bolt.slash", on: light) { setLight(!light) }.keyTag("L", .foot).disabled(!isFront && !lens.hasLight)
            Menu {
                Picker("Timer", selection: $delay) { Text("No timer").tag(0); Text("3 seconds").tag(3); Text("10 seconds").tag(10) }
            } label: {
                Image(systemName: "timer").railIcon(delay > 0)
                    .overlay(alignment: .bottomTrailing) { if delay > 0 { Text("\(delay)").font(.caption2.bold()).foregroundStyle(.white).shadow(radius: 2).padding(6) } }
            }
            .flatMenu().keyTag("T", .foot)
            .accessibilityLabel("Timer, \(delay == 0 ? "off" : "\(delay) seconds")")
            tool("Script", "text.alignleft", on: !script.isEmpty) { sheet = .script }.keyTag("S", .foot)
            tool("Grid", "grid", on: grid) { grid.toggle() }.keyTag("G", .foot).accessibilityAddTraits(grid ? .isSelected : [])
            if duo == nil { // two cameras film in HD at 30
            Button { uhd.toggle() } label: {
                VStack(spacing: -1) { Text(uhd && lens.has4K ? "4K" : "HD").font(.subheadline.bold()); Text("\(fps == 60 && lens.has60 ? 60 : 30)").font(.caption2.bold()) }
                    .foregroundStyle(.white).shadow(color: .black.opacity(0.6), radius: 3).frame(width: 48, height: 46).contentShape(.rect)
            }
            .disabled(!lens.has4K).accessibilityLabel("Quality, \(uhd && lens.has4K ? "4K" : "HD")")
            }
            tool("Camera settings", "gearshape.fill") { sheet = .settings }.keyTag(",", .foot)
        }
        .quietButton()
        .disabled(!isReady)
        .glassEffect(.filming, in: .capsule)
    }

    private func tool(_ title: String, _ symbol: String, on: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: symbol).railIcon(on) }.accessibilityLabel(title)
    }

    /// The script rolls while recording and waits between parts. It sits near the lens so the eyes stay close to the camera.
    private var prompter: some View {
        TimelineView(.animation(paused: state != .recording)) { now in
            let read = max(0, filmed + (state == .recording ? now.date.timeIntervalSince(began) : 0) - 1)
            Color.clear.frame(height: 200)
                .overlay(alignment: .top) {
                    Text(script).font(.system(size: scriptSize, weight: .semibold)).foregroundStyle(.white).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
                        .padding(.top, 16).padding(.horizontal, 10)
                        .onGeometryChange(for: Double.self) { $0.size.height } action: { scriptHeight = $0 }
                        // The line to say by now stays near the lens, and the last one in sight.
                        .offset(y: -min(max(0, scriptHeight * min(1, read / reading) - 45), max(0, scriptHeight - 60)))
                }
                .clipped()
        }
        .background(.black.opacity(0.6), in: .rect(cornerRadius: 16))
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Script")
        .onChange(of: script, initial: true) { _, now in reading = Pace.seconds(for: now, at: pace) }
        .onChange(of: pace) { _, now in reading = Pace.seconds(for: script, at: now) }
    }

    private var zoomSteps: some View {
        HStack(spacing: 0) {
            // The step in use shows the exact zoom, also after a pinch.
            let current = lens.steps.last { $0 <= zoom + 0.05 } ?? lens.steps[0]
            ForEach(lens.steps, id: \.self) { step in
                let on = step == current
                Button { zoom = step; camera.zoom(step, smooth: true) } label: {
                    Text((on ? zoom : step).formatted(.number.precision(.fractionLength(0...1))) + "x")
                        .font(.footnote.bold().monospacedDigit()).foregroundStyle(on ? Color.brass : .white)
                        .frame(width: 44, height: 34).background(.white.opacity(on ? 0.2 : 0), in: .capsule).ownFace()
                        .padding(.vertical, 5).contentShape(.rect)
                }
                .quietButton().accessibilityLabel("Zoom \(step.formatted())").accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.horizontal, 5).glassEffect(.filming, in: .capsule)
        .disabled(state == .starting)
    }

    private var lengths: some View {
        HStack(spacing: 4) {
            ForEach([(60.0, "60s"), (180, "3m"), (900, "15m"), (3595, "60m")], id: \.0) { seconds, name in
                Button { limit = seconds } label: {
                    Text(name).font(.subheadline.bold()).foregroundStyle(limit == seconds ? .black : .white).shadow(color: .black.opacity(limit == seconds ? 0 : 0.6), radius: 3)
                        .frame(minWidth: rows == .center ? 56 : 48, minHeight: 36).background(limit == seconds ? .white : .clear, in: .capsule).ownFace()
                        .padding(.vertical, 4).contentShape(.rect)
                }
                .quietButton().accessibilityLabel("Film up to \(name)").accessibilityAddTraits(limit == seconds ? .isSelected : [])
            }
        }
        .padding(.horizontal, 4).glassEffect(.filming, in: .capsule)
        .disabled(!isReady)
    }

    /// Shows the microphone is hearing something, before the take is lost.
    private var meter: some View {
        TimelineView(.periodic(from: .now, by: 0.12)) { _ in
            let loud = camera.loudness
            HStack(spacing: 3) {
                Image(systemName: "mic.fill").font(.caption).padding(.trailing, 3)
                ForEach(0..<12, id: \.self) { n in
                    Capsule().fill(Double(n) / 12 < loud ? (n > 10 ? Color.red : .white) : .white.opacity(0.3)).frame(width: 4, height: 14)
                }
            }
            .foregroundStyle(.white).padding(.horizontal, 12).frame(height: 36).glassEffect(.filming, in: .capsule).padding(.vertical, 4)
        }
        .accessibilityHidden(true)
    }

    private var bottom: some View {
        HStack {
            Group {
                if state == .recording || state == .counting { Color.clear } else if parts.isEmpty {
                    Button { closed = true; files(); dismiss() } label: { side("folder", "Files") }.accessibilityLabel("Choose from Files")
                } else {
                    Button { redoing = true } label: { side("delete.backward", "Redo") }.keyTag("⌫", .corner).accessibilityLabel("Delete the last part")
                }
            }
            .frame(width: 64, height: 64).disabled(!isReady)
            Spacer()
            shutter
            Spacer()
            Group {
                if state == .recording || state == .counting { Color.clear } else if parts.isEmpty {
                    PhotosPicker(selection: $picked, maxSelectionCount: photoLimit, selectionBehavior: .ordered, matching: .videos, preferredItemEncoding: .current) { side("photo.on.rectangle", "Photos") }
                } else {
                    Button { finish() } label: {
                        VStack(spacing: 3) {
                            Image(systemName: "checkmark").font(.title3.bold()).dynamicTypeSize(...DynamicTypeSize.xxLarge).foregroundStyle(Color.onIvory).frame(width: 46, height: 46).background(Color.ivory, in: .circle).ownFace()
                            Text("Done").font(.caption2.weight(.semibold)).foregroundStyle(.white)
                        }
                    }.keyTag("Return", .above)
                }
            }
            .frame(width: 64, height: 64).disabled(!isReady)
        }
        .quietButton()
        .padding(.horizontal, 8).padding(.bottom, 8)
    }

    private func side(_ symbol: String, _ title: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: symbol).font(.title3).frame(height: 26)
            Text(title).font(.caption2.weight(.semibold))
        }
        .foregroundStyle(.white).frame(width: 60, height: 60).background(.black.opacity(0.4), in: .rect(cornerRadius: 14)).contentShape(.rect)
    }

    private var shutter: some View {
        Button(action: press) {
            ZStack {
                Circle().strokeBorder(.white.opacity(0.35), lineWidth: 5)
                Circle().trim(from: 0, to: min(1, filmed / limit)).stroke(Color.brass, style: .init(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90)).padding(2.5)
                RoundedRectangle(cornerRadius: state == .recording ? 8 : 33).fill(.red)
                    .frame(width: state == .recording ? 32 : 66, height: state == .recording ? 32 : 66)
                if state == .saving { ProgressView().tint(.white) }
            }
            .frame(width: 84, height: 84).contentShape(.circle)
        }
        .keyTag("Space", .foot).disabled(!canPress)
        .accessibilityLabel(state == .recording ? "Pause filming" : state == .counting ? "Cancel the timer" : parts.isEmpty ? "Start filming" : "Film the next part")
    }

    // MARK: Actions

    /// The same as the buttons, and off when they are.
    private var keys: [KeyPress] {
        let still = state != .recording && state != .counting && state != .saving
        var list = [KeyPress(key: " ", act: press)]
        if still { list.append(KeyPress(key: KeyPress.escape, act: leave)) }
        guard isReady else { return list }
        list += [KeyPress(key: "f", act: turn), KeyPress(key: "t") { delay = delay == 0 ? 3 : delay == 3 ? 10 : 0 }, KeyPress(key: "s") { sheet = .script },
                 KeyPress(key: "g") { grid.toggle() }, KeyPress(key: ",") { sheet = .settings }]
        if isFront || lens.hasLight { list.append(KeyPress(key: "l") { setLight(!light) }) }
        if !parts.isEmpty { list += [KeyPress(key: "\r") { finish() }, KeyPress(key: "\u{8}") { redoing = true }] }
        return list
    }
    private func leave() { if parts.isEmpty { discard(); dismiss() } else { leaving = true } }
    private func turn() { if duo != nil { swap() } else { front.toggle(); apply(flipping: true) } }

    private var canPress: Bool { state == .recording || state == .counting || (isReady && limit - filmed >= 1) }
    private func press() {
        guard canPress else { return }
        if state == .recording { stop() } else if state == .counting { counting?.cancel(); state = .ready } else { record() }
    }

    private func start() async {
        if wantsDuo, DuoCamera.isSupported {
            let both = DuoCamera()
            both.place(inset)
            both.follow(follows)
            both.frame(framing)
            do {
                lens = try await both.start(front: duoFront, quality: quality, mic: mic)
                camera = both
                state = .ready
                return
            } catch Camera.Trouble.denied { state = denied; return } catch { await both.close(leaving: false) } // one camera still works
        }
        let one = Camera()
        do { lens = try await one.start(front: front, quality: quality, mic: mic); camera = one; state = .ready }
        catch Camera.Trouble.denied { state = denied }
        catch { state = .problem("LineCut can't find a camera on this device. You can still choose a video you already have.", settings: false) }
    }

    private var denied: Phase { .problem("LineCut needs the camera and microphone to film. You can allow both in Settings.", settings: true) }

    /// Between one camera and two, everything starts again. Parts already filmed stay.
    private func changeCameras() {
        guard isReady else { return }
        setLight(false)
        state = .starting
        if !wantsDuo, let duo {
            duo.hideSmall()
            front = duoFront // the picture that fills the screen stays
        }
        let old = camera
        Task {
            var used: Bool
            repeat {
                used = wantsDuo
                await (camera === old ? old : camera).close(leaving: false)
                (zoom, bright, mark) = (1, 0, nil)
                await start()
            } while used != wantsDuo && isReady
        }
    }

    private func swap() {
        guard let duo, isReady || state == .recording || state == .counting else { return }
        setLight(false)
        duoFront.toggle()
        lens = duo.swap(front: duoFront)
        (zoom, bright, mark) = (1, 0, nil)
    }

    private func apply(flipping: Bool = false) {
        guard isReady, duo == nil else { return }
        state = .starting
        setLight(false)
        Task {
            do {
                var used: Quality
                // A setting changed while the camera was still switching is picked up here.
                repeat { used = quality; lens = try await camera.change(front: front, quality: used) } while used != quality
                (zoom, bright, mark) = (1, 0, nil)
            } catch { if flipping { front.toggle() } }
            state = .ready
        }
    }

    private func setLight(_ on: Bool) {
        light = on
        if isFront { screenLight(on) } else { screenLight(false); camera.light(on) }
    }

    /// The front camera has no lamp, so the screen is turned up and given a white frame.
    private func screenLight(_ on: Bool) {
        let screen = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
        if on { if screenBefore == nil { screenBefore = screen?.brightness }; screen?.brightness = 1 }
        else if let before = screenBefore { screen?.brightness = before; screenBefore = nil }
    }

    private func record() {
        state = .counting
        counting = Task {
            for number in stride(from: delay, through: 1, by: -1) {
                countdown = number
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            guard !Task.isCancelled else { return }
            began = .now
            state = .recording
            camera.record(upTo: limit - filmed) { url in Task { @MainActor in await keep(url) } }
        }
    }

    private func stop() {
        (tooShort, state) = (Date.now.timeIntervalSince(began) < 1, .saving)
        camera.stopRecording()
    }

    private func keep(_ url: URL?) async {
        guard !closed else { if let url { try? FileManager.default.removeItem(at: url) }; return }
        state = .saving
        let length = if let url { (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0 } else { 0.0 }
        if let url, length > 0.2, let safe = try? recording.add(url, brief: script.trimmingCharacters(in: .whitespacesAndNewlines)) {
            parts.append(Part(url: safe, length: length))
            Spoken.say("Filming stopped. \(Spoken.time(length)) saved")
        }
        else {
            // A good film that couldn't be put away stays, and is found again when LineCut opens the next time.
            if let url, length <= 0.2 { try? FileManager.default.removeItem(at: url) }
            notice = tooShort ? "It was too short. Film for at least a second." : parts.isEmpty ? "Check that your \(thisDevice) has free space, then try again." : "The parts before it are safe. Check that your \(thisDevice) has free space, then film it again."
        }
        state = .ready
    }

    private func finish() {
        state = .saving
        Task {
            var take = recording
            await take.join(brief: script.trimmingCharacters(in: .whitespacesAndNewlines))
            closed = true
            done(take)
            dismiss()
        }
    }

    private func discard() {
        closed = true
        try? FileManager.default.removeItem(at: recording.folder)
        parts = []
    }

    private func trouble(_ text: String, settings: Bool) -> some View {
        ScrollView { VStack(spacing: 18) {
            Image(systemName: "video.slash").font(.largeTitle).accessibilityHidden(true)
            Text(text).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if settings, let url = URL(string: UIApplication.openSettingsURLString) { Link("Open Settings", destination: url).mainButton() }
            Button("Go back") { dismiss() }.plainButton()
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .padding(32) }
        .defaultScrollAnchor(.center, for: .alignment).scrollBounceBehavior(.basedOnSize)
    }
}

/// The round buttons on the corners of the small picture.
private struct CornerMark: ViewModifier {
    func body(content: Content) -> some View {
        content.labelStyle(.iconOnly).font(.caption.bold()).foregroundStyle(.white).frame(width: 28, height: 28).background(.black.opacity(0.65), in: .circle).ownFace()
            .frame(width: 44, height: 44).contentShape(.rect)
    }
}
private struct CornerButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.modifier(CornerMark()).opacity(configuration.isPressed ? 0.6 : 1).hoverGlow() }
}

private extension Image {
    func railIcon(_ on: Bool) -> some View {
        font(.title3.weight(.semibold)).foregroundStyle(on ? Color.brass : .white).shadow(color: .black.opacity(0.6), radius: 3)
            .frame(width: 48, height: 46).contentShape(.rect)
    }
}

private extension Glass {
    /// Dark enough that white icons read over a bright picture.
    static var filming: Glass { .regular.tint(.black.opacity(0.58)) }
}

struct CircleIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.icon.font(.body.weight(.semibold)).frame(width: 48, height: 48).glassEffect(.filming.interactive(), in: .circle)
            .accessibilityLabel { _ in configuration.title }
    }
}

struct CameraSettings: View {
    let lens: Lens
    @Binding var duo: Bool
    @Binding var follows: Bool
    @Binding var framing: Framing
    @Binding var inset: Inset
    @Binding var uhd: Bool
    @Binding var fps: Int
    @Binding var steady: Bool
    @Binding var mic: String
    @Binding var bright: Double
    @State private var mics: [Mic] = []
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        NavigationStack {
            Form { Group {
                if DuoCamera.isSupported {
                    Section {
                        Toggle(isOn: $duo) { name("Two cameras", "pip") }
                        if duo {
                            Toggle(isOn: $follows) { name("Keep my face centered", "face.dashed") }
                            if follows {
                                Picker("Face zoom", selection: $framing) { Text("Wide").tag(Framing.wide); Text("Medium").tag(Framing.medium); Text("Close").tag(Framing.close) }.pickerStyle(.segmented)
                            }
                            Dial(title: "Small picture", value: inset.width, range: Inset.widths, shown: inset.width.formatted(.percent.precision(.fractionLength(0)))) { inset = Inset(x: inset.x, y: inset.y, width: $0) }
                            Menu {
                                Button("Upper left") { corner(0.19, 0.2) }
                                Button("Upper right") { corner(0.81, 0.2) }
                                Button("Lower left") { corner(0.19, 0.72) }
                                Button("Lower right") { corner(0.81, 0.72) }
                            } label: { name("Move to a corner", "arrow.up.left.and.arrow.down.right") }
                        }
                    } footer: { Group { if duo { Text("Two cameras film in HD at 30 frames. The small picture becomes part of the video, so place it before you film.") } }.foregroundStyle(Color.muted) }
                }
                Section {
                    LabeledContent { Picker("Quality", selection: $uhd) { Text("HD").tag(false); Text("4K").tag(true) }.pickerStyle(.segmented).frame(width: 130).disabled(!lens.has4K || duo) }
                        label: { name("Quality", "4k.tv") }
                    LabeledContent { Picker("Frame rate", selection: $fps) { Text("30").tag(30); Text("60").tag(60) }.pickerStyle(.segmented).frame(width: 130).disabled(!lens.has60 || duo) }
                        label: { name("Frame rate", "speedometer") }
                    Toggle(isOn: $steady) { name("Steady video", "gyroscope") }
                } header: { Text("Video").foregroundStyle(Color.muted) } footer: { Text("4K and 60 frames look sharper and smoother, but take much more space and longer to export.").foregroundStyle(Color.muted) }
                Section {
                    Picker(selection: $mic) {
                        Text("Automatic").tag("")
                        ForEach(mics) { Text($0.name).tag($0.id) }
                        if !mic.isEmpty, !mics.contains(where: { $0.id == mic }) { Text("Not connected").tag(mic) }
                    } label: { name("Microphone", "mic") }
                } header: { Text("Sound").foregroundStyle(Color.muted) }
                Section { Dial(title: "Brightness", value: bright, range: -2...2, shown: abs(bright) < 0.05 ? "Normal" : bright.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always()))) { bright = $0 } }
                    footer: { Text(onMac ? "While filming, click to focus, hold to lock, drag up or down for brightness, and pinch to zoom." : "While filming, tap to focus, hold to lock, slide up or down for brightness, and pinch to zoom.").foregroundStyle(Color.muted) }
            }.listRowBackground(Color.surface) }
            .navigationTitle("Camera settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(Color.onFilm).presentationBackground(Color(white: 0.11))
        .presentationDetents([.medium, .large])
        .onAppear { mics = Camera.mics }
    }

    /// A row's name. It leaves its picture out at the largest text sizes, so that no word has to break.
    @ViewBuilder private func name(_ title: String, _ symbol: String) -> some View {
        if textSize.isAccessibilitySize { Text(title) } else { Label(title, systemImage: symbol) }
    }

    private func corner(_ x: Double, _ y: Double) { inset = Inset(x: x, y: y, width: inset.width) }
}

/// How fast someone speaks, in words a minute. The size of the text doesn't change it.
enum Pace {
    static let normal = 140.0
    static let range = 80.0...220.0

    static func name(_ pace: Double) -> String { pace < 115 ? "Slow" : pace < 165 ? "Normal" : "Fast" }

    static func seconds(for script: String, at pace: Double) -> Double {
        var words = 0
        // Also counts in languages that write without spaces.
        script.enumerateSubstrings(in: script.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in words += 1 }
        return Double(max(1, words)) / pace * 60
    }
}

struct ScriptSheet: View {
    @FocusState private var typing: Bool
    @Binding var saved: String
    @Binding var pace: Double
    @Binding var size: Double
    /// The saved script comes back late, which dropped letters while typing, so it is only read once.
    @State private var script: String
    @State private var choosing = false
    @State private var problem: String?
    @State private var old: String?
    @Environment(\.dismiss) private var dismiss

    init(script: Binding<String>, pace: Binding<Double>, size: Binding<Double>) {
        (_saved, _pace, _size) = (script, pace, size)
        _script = State(initialValue: script.wrappedValue)
    }

    var body: some View {
        NavigationStack {
            Form { Group {
                Section { LinesField(name: "Paste or write what you want to say", text: $script, lines: 6...12).focused($typing).onAppear { typing = script.isEmpty } }
                    footer: { Text(problem ?? "It rolls up the screen while you film, and waits when you pause.").foregroundStyle(Color.muted) }
                Section {
                    Button("Bring in a script file", systemImage: "doc.text") { (typing, choosing) = (false, true) }
                    if !script.isEmpty { Button("Clear script", systemImage: "xmark.circle", role: .destructive) { old = script; script = "" }.listItemTint(.red) }
                    if let old { Button("Undo", systemImage: "arrow.uturn.backward") { script = old; self.old = nil } }
                } footer: { Text("Text, RTF or PDF. It replaces the script above.").foregroundStyle(Color.muted) }
                Section {
                    Dial(title: "Rolling speed", value: pace, range: Pace.range, shown: Pace.name(pace) + (script.isEmpty ? "" : ", takes " + Duration.seconds(Pace.seconds(for: script, at: pace)).formatted(.time(pattern: .minuteSecond)))) { pace = $0 }
                    Dial(title: "Text size", value: size, range: 16...40, shown: size < 20 ? "Small" : size < 28 ? "Normal" : "Large") { size = $0 }
                }
            }.listRowBackground(Color.surface) }
            .fileImporter(isPresented: $choosing, allowedContentTypes: ScriptFile.types) { result in
                guard case .success(let url) = result else { return }
                do {
                    let text = try ScriptFile.read(url)
                    (old, script, problem) = (script.isEmpty ? nil : script, text, nil)
                } catch { problem = error.localizedDescription }
            }
            .onChange(of: script) { _, now in saved = now }
            .navigationTitle("Script").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(Color.onFilm).presentationBackground(Color(white: 0.11))
        .presentationDetents([.medium, .large])
    }
}

/// The white frame that lights a selfie. It leaves the small picture free.
struct ScreenLight: Shape {
    var corner: CGFloat = 28
    var width: CGFloat = 34
    let gap: CGRect?

    func path(in rect: CGRect) -> Path {
        let frame = Path(roundedRect: rect, cornerRadius: corner, style: .continuous).subtracting(Path(rect.insetBy(dx: width, dy: width)))
        guard let gap else { return frame }
        return frame.subtracting(Path(roundedRect: gap, cornerRadius: gap.width * 0.12))
    }
}
