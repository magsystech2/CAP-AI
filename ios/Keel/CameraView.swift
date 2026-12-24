import AVFoundation
import KeelCore
import PhotosUI
import SwiftUI

/// Films a take, in one go or in parts.
struct CameraView: View {
    /// The films, and the script they were read from.
    let done: ([URL], String) -> Void
    let files: () -> Void
    let photos: ([PhotosPickerItem]) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("script") private var script = ""
    @AppStorage("scriptSpeed") private var speed = 40.0
    @AppStorage("scriptSize") private var scriptSize = 22.0
    @AppStorage("frontCamera") private var front = true
    @AppStorage("cameraGrid") private var grid = false
    @AppStorage("cameraDelay") private var delay = 3
    @AppStorage("cameraLimit") private var limit = 900.0
    @AppStorage("camera4K") private var uhd = false
    @AppStorage("cameraFPS") private var fps = 30
    @AppStorage("cameraSteady") private var steady = true
    @AppStorage("cameraMic") private var mic = ""
    @State private var camera = Camera()
    @State private var lens = Lens()
    @State private var state = Phase.starting
    @State private var parts: [Part] = []
    @State private var countdown = 0
    @State private var scriptHeight = 0.0
    @State private var began = Date.now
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

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            if case .problem(let text, let settings) = state { trouble(text, settings: settings) } else {
                picture
                controls
            }
        }
        .environment(\.colorScheme, .dark).preferredColorScheme(.dark)
        .statusBarHidden(light && front)
        .task { await start() }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear {
            counting?.cancel()
            screenLight(false)
            camera.close()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: quality) { _, _ in apply() }
        .onChange(of: mic) { _, now in camera.choose(mic: now) }
        .onChange(of: picked) { _, items in if !items.isEmpty { closed = true; photos(items); dismiss() } }
        .sheet(item: $sheet) { kind in
            switch kind {
            case .script: ScriptSheet(script: $script, speed: $speed, size: $scriptSize)
            case .settings: CameraSettings(lens: lens, uhd: $uhd, fps: $fps, steady: $steady, mic: $mic, bright: Binding(get: { bright }, set: { bright = $0; camera.brightness($0) }))
            }
        }
        .confirmationDialog("Throw away this take?", isPresented: $leaving, titleVisibility: .visible) {
            Button("Throw away", role: .destructive) { discard(); dismiss() }
        } message: { Text("What you filmed isn't saved yet.") }
        .confirmationDialog("Delete the last part?", isPresented: $redoing, titleVisibility: .visible) {
            Button("Delete last part", role: .destructive) { if let last = parts.popLast() { try? FileManager.default.removeItem(at: last.url) } }
        } message: { Text("You can film it again right after.") }
        .alert("That part didn't save", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) { Button("OK") {} } message: { Text(notice ?? "") }
    }

    // MARK: Picture

    /// Shown in the shape it is filmed in, so nothing in the film was out of sight.
    private var picture: some View {
        GeometryReader { box in
            let size = CGSize(width: box.size.width, height: min(box.size.height, box.size.width * 16 / 9))
            CameraPreview(session: camera.session) { place, point, locked in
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
            .overlay { if grid { gridLines } }
            .overlay(alignment: .topLeading) { focusMark }
            .overlay { if light && front { RoundedRectangle(cornerRadius: 28).strokeBorder(.white, lineWidth: 34).allowsHitTesting(false) } }
            .frame(width: size.width, height: size.height)
            .clipShape(.rect(cornerRadius: 28))
            .accessibilityHidden(true)
        }
        .ignoresSafeArea()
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
                RoundedRectangle(cornerRadius: 8).strokeBorder(.yellow, lineWidth: 1.5).frame(width: 76, height: 76)
                    .overlay(alignment: .trailing) { Image(systemName: "sun.max.fill").font(.footnote).foregroundStyle(.yellow).offset(x: 24, y: -bright * 18) }
                if mark.locked { Text("Focus and light locked").font(.caption.weight(.semibold)).foregroundStyle(.black).padding(.horizontal, 8).padding(.vertical, 3).background(.yellow, in: .capsule).fixedSize() }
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
                if script.isEmpty { Spacer(minLength: 0) } else { prompter }
                if state != .recording && state != .counting { rail } else { Color.clear.frame(width: 52, height: 1) }
            }
            .padding(.top, 8)
            Spacer(minLength: 0)
            if state == .counting { Text("\(countdown)").font(.system(size: 96, weight: .bold)).foregroundStyle(.white).shadow(radius: 8) }
            Spacer(minLength: 0)
            if lens.steps.count > 1 { zoomSteps.padding(.bottom, 10) }
            if state != .recording && state != .counting && parts.isEmpty { lengths.padding(.bottom, 38) } else { meter.padding(.bottom, 38) }
            bottom
        }
        .padding(.horizontal, 16)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private var top: some View {
        HStack {
            if state == .recording || state == .counting { Color.clear.frame(width: 48, height: 48) } else {
                Button("Close", systemImage: "xmark") { if parts.isEmpty { discard(); dismiss() } else { leaving = true } }.disabled(state == .saving).accessibilityLabel("Close")
            }
            Spacer()
            if state == .recording {
                TimelineView(.periodic(from: began, by: 1)) { now in
                    Label("\(clock(filmed + now.date.timeIntervalSince(began))) / \(clock(limit))", systemImage: "record.circle").font(.headline.monospacedDigit())
                        .labelStyle(.titleAndIcon).padding(.horizontal, 12).padding(.vertical, 6).background(.red, in: .capsule)
                }
            } else if !parts.isEmpty {
                Text("\(parts.count == 1 ? "1 part" : "\(parts.count) parts"), \(clock(filmed))").font(.headline.monospacedDigit())
                    .padding(.horizontal, 12).padding(.vertical, 6).background(.black.opacity(0.5), in: .capsule)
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
            tool("Switch camera", "arrow.triangle.2.circlepath") { front.toggle(); apply(flipping: true) }
            tool(light ? "Light on" : "Light off", light ? "bolt.fill" : "bolt.slash", on: light) { setLight(!light) }.disabled(!front && !lens.hasLight)
            Menu {
                Picker("Timer", selection: $delay) { Text("No timer").tag(0); Text("3 seconds").tag(3); Text("10 seconds").tag(10) }
            } label: {
                Image(systemName: "timer").railIcon(delay > 0)
                    .overlay(alignment: .bottomTrailing) { if delay > 0 { Text("\(delay)").font(.caption2.bold()).foregroundStyle(.white).shadow(radius: 2).padding(6) } }
            }
            .accessibilityLabel("Timer, \(delay == 0 ? "off" : "\(delay) seconds")")
            tool("Script", "text.alignleft", on: !script.isEmpty) { sheet = .script }
            tool("Grid", "grid", on: grid) { grid.toggle() }.accessibilityAddTraits(grid ? .isSelected : [])
            Button { uhd.toggle() } label: {
                VStack(spacing: -1) { Text(uhd && lens.has4K ? "4K" : "HD").font(.subheadline.bold()); Text("\(fps == 60 && lens.has60 ? 60 : 30)").font(.caption2.bold()) }
                    .foregroundStyle(.white).shadow(color: .black.opacity(0.6), radius: 3).frame(width: 48, height: 46).contentShape(.rect)
            }
            .disabled(!lens.has4K).accessibilityLabel("Quality, \(uhd && lens.has4K ? "4K" : "HD")")
            tool("Camera settings", "gearshape.fill") { sheet = .settings }
        }
        .buttonStyle(.plain)
        .disabled(!isReady)
        .background(.black.opacity(0.4), in: .capsule)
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
                        // The last line stays in sight.
                        .offset(y: -min(read * speed, max(0, scriptHeight - 60)))
                }
                .clipped()
        }
        .background(.black.opacity(0.45), in: .rect(cornerRadius: 16))
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Script")
    }

    private var zoomSteps: some View {
        HStack(spacing: 6) {
            // The step in use shows the exact zoom, also after a pinch.
            let current = lens.steps.last { $0 <= zoom + 0.05 } ?? lens.steps[0]
            ForEach(lens.steps, id: \.self) { step in
                let on = step == current
                Button { zoom = step; camera.zoom(step, smooth: true) } label: {
                    Text((on ? zoom : step).formatted(.number.precision(.fractionLength(0...1))) + "x")
                        .font(.footnote.bold().monospacedDigit()).foregroundStyle(on ? .yellow : .white)
                        .frame(width: 40, height: 34).background(.black.opacity(on ? 0.6 : 0.35), in: .capsule)
                        .padding(.vertical, 5).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityLabel("Zoom \(step.formatted())").accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .disabled(state == .starting)
    }

    private var lengths: some View {
        HStack(spacing: 4) {
            ForEach([(60.0, "60s"), (180, "3m"), (900, "15m"), (3595, "60m")], id: \.0) { seconds, name in
                Button { limit = seconds } label: {
                    Text(name).font(.subheadline.bold()).foregroundStyle(limit == seconds ? .black : .white).shadow(color: .black.opacity(limit == seconds ? 0 : 0.6), radius: 3)
                        .frame(minWidth: 56, minHeight: 36).background(limit == seconds ? .white : .clear, in: .capsule)
                        .padding(.vertical, 4).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityLabel("Film up to \(name)").accessibilityAddTraits(limit == seconds ? .isSelected : [])
            }
        }
        .padding(.horizontal, 4).background(.black.opacity(0.4), in: .capsule)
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
            .foregroundStyle(.white).padding(.horizontal, 12).frame(height: 36).background(.black.opacity(0.4), in: .capsule).padding(.vertical, 4)
        }
        .accessibilityHidden(true)
    }

    private var bottom: some View {
        HStack {
            Group {
                if state == .recording || state == .counting { Color.clear } else if parts.isEmpty {
                    Button { closed = true; files(); dismiss() } label: { side("folder", "Files") }.accessibilityLabel("Choose from Files")
                } else {
                    Button { redoing = true } label: { side("delete.backward", "Redo") }.accessibilityLabel("Delete the last part")
                }
            }
            .frame(width: 64, height: 64).disabled(!isReady)
            Spacer()
            shutter
            Spacer()
            Group {
                if state == .recording || state == .counting { Color.clear } else if parts.isEmpty {
                    PhotosPicker(selection: $picked, maxSelectionCount: 10, selectionBehavior: .ordered, matching: .videos, preferredItemEncoding: .current) { side("photo.on.rectangle", "Photos") }
                } else {
                    Button { finish() } label: {
                        VStack(spacing: 3) {
                            Image(systemName: "checkmark").font(.title3.bold()).foregroundStyle(.white).frame(width: 46, height: 46).background(Color.brass, in: .circle)
                            Text("Done").font(.caption2.weight(.semibold)).foregroundStyle(.white)
                        }
                    }
                }
            }
            .frame(width: 64, height: 64).disabled(!isReady)
        }
        .buttonStyle(.plain)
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
        Button { if state == .recording { stop() } else if state == .counting { counting?.cancel(); state = .ready } else { record() } } label: {
            ZStack {
                Circle().strokeBorder(.white.opacity(0.35), lineWidth: 5)
                Circle().trim(from: 0, to: min(1, filmed / limit)).stroke(Color.brass, style: .init(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90)).padding(2.5)
                RoundedRectangle(cornerRadius: state == .recording ? 8 : 33).fill(.red)
                    .frame(width: state == .recording ? 32 : 66, height: state == .recording ? 32 : 66)
                if state == .saving { ProgressView().tint(.white) }
            }
            .frame(width: 84, height: 84).contentShape(.circle)
        }
        .disabled(state == .starting || state == .saving || (isReady && limit - filmed < 1))
        .accessibilityLabel(state == .recording ? "Pause filming" : state == .counting ? "Cancel the timer" : parts.isEmpty ? "Start filming" : "Film the next part")
    }

    // MARK: Actions

    private func start() async {
        do { lens = try await camera.start(front: front, quality: quality, mic: mic); state = .ready }
        catch Camera.Trouble.denied { state = .problem("CapAI needs the camera and microphone to film. You can allow both in Settings.", settings: true) }
        catch { state = .problem("CapAI can't find a camera on this device. You can still choose a video you already have.", settings: false) }
    }

    private func apply(flipping: Bool = false) {
        guard isReady else { return }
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
        if front { screenLight(on) } else { screenLight(false); camera.light(on) }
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

    private func stop() { state = .saving; camera.stopRecording() }

    private func keep(_ url: URL?) async {
        guard !closed else { if let url { try? FileManager.default.removeItem(at: url) }; return }
        state = .saving
        let length = if let url { (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0 } else { 0.0 }
        if let url, length > 0.2 { parts.append(Part(url: url, length: length)) }
        else {
            if let url { try? FileManager.default.removeItem(at: url) }
            notice = parts.isEmpty ? "Check that your iPhone has free space, then try again." : "The parts before it are safe. Check that your iPhone has free space, then film it again."
        }
        state = .ready
    }

    private func finish() {
        state = .saving
        let urls = parts.map(\.url)
        Task {
            // If the parts can't be made into one film, they still go in as separate clips.
            let films = (try? await Media.join(urls, in: .temporaryDirectory)) ?? urls
            closed = true
            done(films, script.trimmingCharacters(in: .whitespacesAndNewlines))
            dismiss()
        }
    }

    private func discard() {
        closed = true
        for part in parts { try? FileManager.default.removeItem(at: part.url) }
        parts = []
    }

    private func trouble(_ text: String, settings: Bool) -> some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "video.slash").font(.largeTitle).accessibilityHidden(true)
            Text(text).multilineTextAlignment(.center)
            if settings, let url = URL(string: UIApplication.openSettingsURLString) { Link("Open Settings", destination: url).buttonStyle(.borderedProminent) }
            Button("Go back") { dismiss() }.buttonStyle(.bordered).controlSize(.large)
            Spacer()
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .padding(32)
    }
}

private extension Image {
    func railIcon(_ on: Bool) -> some View {
        font(.title3.weight(.semibold)).foregroundStyle(on ? .yellow : .white).shadow(color: .black.opacity(0.6), radius: 3)
            .frame(width: 48, height: 46).contentShape(.rect)
    }
}

struct CircleIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.icon.font(.body.weight(.semibold)).frame(width: 48, height: 48).background(.black.opacity(0.4), in: .circle)
            .accessibilityLabel { _ in configuration.title }
    }
}

struct CameraSettings: View {
    let lens: Lens
    @Binding var uhd: Bool
    @Binding var fps: Int
    @Binding var steady: Bool
    @Binding var mic: String
    @Binding var bright: Double
    @State private var mics: [Mic] = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent { Picker("Quality", selection: $uhd) { Text("HD").tag(false); Text("4K").tag(true) }.pickerStyle(.segmented).frame(width: 130).disabled(!lens.has4K) }
                        label: { Label("Quality", systemImage: "4k.tv") }
                    LabeledContent { Picker("Frame rate", selection: $fps) { Text("30").tag(30); Text("60").tag(60) }.pickerStyle(.segmented).frame(width: 130).disabled(!lens.has60) }
                        label: { Label("Frame rate", systemImage: "speedometer") }
                    Toggle(isOn: $steady) { Label("Stabilization", systemImage: "gyroscope") }
                } header: { Text("Video") } footer: { Text("4K and 60 frames look sharper and smoother, but take much more space and longer to export.") }
                Section("Sound") {
                    Picker(selection: $mic) {
                        Text("Automatic").tag("")
                        ForEach(mics) { Text($0.name).tag($0.id) }
                        if !mic.isEmpty, !mics.contains(where: { $0.id == mic }) { Text("Not connected").tag(mic) }
                    } label: { Label("Microphone", systemImage: "mic") }
                }
                Section { Dial(title: "Brightness", value: bright, range: -2...2, shown: abs(bright) < 0.05 ? "Normal" : bright.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always()))) { bright = $0 } }
                    footer: { Text("While filming, tap to focus, hold to lock, slide up or down for brightness, and pinch to zoom.") }
            }
            .navigationTitle("Camera settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(Color.onFilm).presentationBackground(Color(white: 0.11))
        .presentationDetents([.medium, .large])
        .onAppear { mics = Camera.mics }
    }
}

struct ScriptSheet: View {
    @Binding var script: String
    @Binding var speed: Double
    @Binding var size: Double
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section { TextField("Paste or write what you want to say", text: $script, axis: .vertical).lineLimit(6...) }
                    footer: { Text("It rolls up the screen while you film, and waits when you pause.") }
                Section {
                    Dial(title: "Rolling speed", value: speed, range: 15...90, shown: speed < 32 ? "Slow" : speed < 55 ? "Normal" : "Fast") { speed = $0 }
                    Dial(title: "Text size", value: size, range: 16...40, shown: size < 20 ? "Small" : size < 28 ? "Normal" : "Large") { size = $0 }
                }
            }
            .navigationTitle("Script").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(Color.onFilm).presentationBackground(Color(white: 0.11))
        .presentationDetents([.medium, .large])
    }
}
