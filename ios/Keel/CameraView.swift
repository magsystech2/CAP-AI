@preconcurrency import AVFoundation
import SwiftUI

/// The capture session. All of its work happens on one queue, as AVFoundation asks.
final class Camera: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    enum Trouble: Error { case denied, missing }
    let session = AVCaptureSession()
    private let output = AVCaptureMovieFileOutput()
    private let queue = DispatchQueue(label: "keel.camera")
    private var picture: AVCaptureDeviceInput?
    private var finished: (@Sendable (URL?) -> Void)?

    func start(front: Bool) async throws {
        guard await AVCaptureDevice.requestAccess(for: .video), await AVCaptureDevice.requestAccess(for: .audio) else { throw Trouble.denied }
        try await run { [self] in
            session.beginConfiguration()
            defer { session.commitConfiguration() }
            session.sessionPreset = .hd1920x1080
            guard let mic = AVCaptureDevice.default(for: .audio), let voice = try? AVCaptureDeviceInput(device: mic), session.canAddInput(voice) else { throw Trouble.missing }
            session.addInput(voice)
            guard session.canAddOutput(output) else { throw Trouble.missing }
            session.addOutput(output)
            try use(front: front)
        }
        try await run { [self] in session.startRunning() }
    }

    func flip(front: Bool) async throws {
        try await run { [self] in
            session.beginConfiguration()
            defer { session.commitConfiguration() }
            try use(front: front)
        }
    }

    private func use(front: Bool) throws {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: front ? .front : .back),
              let input = try? AVCaptureDeviceInput(device: device) else { throw Trouble.missing }
        if let picture { session.removeInput(picture) }
        guard session.canAddInput(input) else { throw Trouble.missing }
        session.addInput(input)
        picture = input
        if let link = output.connection(with: .video) {
            if link.isVideoRotationAngleSupported(90) { link.videoRotationAngle = 90 }
            if link.isVideoStabilizationSupported { link.preferredVideoStabilizationMode = .auto }
        }
    }

    func record(_ done: @escaping @Sendable (URL?) -> Void) {
        queue.async { [self] in
            finished = done
            output.maxRecordedDuration = CMTime(seconds: 3595, preferredTimescale: 600) // imports stop at an hour
            output.minFreeDiskSpaceLimit = 500 * 1024 * 1024 // stop while the film can still be saved
            output.startRecording(to: .temporaryDirectory.appending(path: "\(UUID().uuidString).mov"), recordingDelegate: self)
        }
    }

    func stopRecording() { queue.async { [self] in if output.isRecording { output.stopRecording() } } }
    func close() { queue.async { [self] in if output.isRecording { output.stopRecording() }; session.stopRunning() } }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL, from connections: [AVCaptureConnection], error: Error?) {
        // Reaching the time limit reports an error, but the file is good.
        let good = error == nil || (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true
        finished?(good ? url : nil)
        finished = nil
    }

    private func run(_ work: @escaping @Sendable () throws -> Void) async throws {
        try await withCheckedThrowingContinuation { (next: CheckedContinuation<Void, Error>) in
            queue.async { next.resume(with: Result { try work() }) }
        }
    }
}

struct CameraView: View {
    /// The film, and the script it was read from.
    let done: (URL, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("script") private var script = ""
    @AppStorage("scriptSpeed") private var speed = 40.0
    @AppStorage("frontCamera") private var front = true
    @AppStorage("cameraGrid") private var grid = false
    @AppStorage("cameraDelay") private var delay = 3
    @State private var camera = Camera()
    @State private var state = Phase.starting
    @State private var countdown = 0
    @State private var began = Date.now
    @State private var writing = false
    @State private var keeps = true
    @State private var counting: Task<Void, Never>?

    enum Phase: Equatable { case starting, ready, counting, recording, saving, problem(String, settings: Bool) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if case .problem(let text, let settings) = state { trouble(text, settings: settings) } else {
                CameraPreview(session: camera.session).ignoresSafeArea().accessibilityHidden(true)
                if grid {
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
                    }.ignoresSafeArea().allowsHitTesting(false)
                }
                VStack(spacing: 0) {
                    top
                    if !script.isEmpty { prompter }
                    Spacer()
                    if state == .counting { Text("\(countdown)").font(.system(size: 96, weight: .bold)).foregroundStyle(.white).shadow(radius: 8) }
                    Spacer()
                    bottom
                }
                .padding(.horizontal, 20)
            }
        }
        .environment(\.colorScheme, .dark).preferredColorScheme(.dark)
        .task { await start() }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear {
            counting?.cancel()
            camera.close()
            UIApplication.shared.isIdleTimerDisabled = false
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        }
        .sheet(isPresented: $writing) { ScriptSheet(script: $script, speed: $speed) }
    }

    private func start() async {
        do { try await camera.start(front: front); state = .ready }
        catch Camera.Trouble.denied { state = .problem("CapAI needs the camera and microphone to film. You can allow both in Settings.", settings: true) }
        catch { state = .problem("CapAI can't find a camera on this device. You can still choose a video you already have.", settings: false) }
    }

    private var top: some View {
        HStack {
            Button("Close", systemImage: "xmark") { keeps = false; dismiss() }.disabled(state == .saving)
            Spacer()
            if state == .recording {
                TimelineView(.periodic(from: began, by: 1)) { now in
                    Label(clock(now.date.timeIntervalSince(began)), systemImage: "record.circle").font(.headline.monospacedDigit())
                        .padding(.horizontal, 12).padding(.vertical, 6).background(.red, in: .capsule)
                }
            }
            Spacer()
            Button("Script", systemImage: "text.alignleft") { writing = true }.disabled(state != .ready)
        }
        .labelStyle(CircleIcon())
        .foregroundStyle(.white)
        .padding(.top, 8)
    }

    /// The script rolls while recording. It sits near the lens so the eyes stay close to the camera.
    private var prompter: some View {
        TimelineView(.animation(paused: state != .recording)) { now in
            Color.clear.frame(height: 190)
                .overlay(alignment: .top) {
                    Text(script).font(.title2.weight(.semibold)).foregroundStyle(.white).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
                        .padding(.top, 16)
                        .offset(y: state == .recording ? -max(0, now.date.timeIntervalSince(began) - 1) * speed : 0)
                }
                .clipped()
        }
        .background(.black.opacity(0.45), in: .rect(cornerRadius: 16))
        .padding(.top, 12)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Script")
    }

    private var bottom: some View {
        HStack {
            Menu {
                Toggle("Grid", isOn: $grid)
                Picker("Timer", selection: $delay) {
                    Text("Off").tag(0)
                    Text("3 seconds").tag(3)
                    Text("10 seconds").tag(10)
                }
            } label: { Label("Grid and timer", systemImage: "timer").labelStyle(CircleIcon()) }
            .disabled(state != .ready)
            Spacer()
            Button { state == .recording ? stop() : record() } label: {
                ZStack {
                    Circle().strokeBorder(.white, lineWidth: 4).frame(width: 78, height: 78)
                    RoundedRectangle(cornerRadius: state == .recording ? 8 : 31).fill(.red)
                        .frame(width: state == .recording ? 32 : 62, height: state == .recording ? 32 : 62)
                    if state == .saving { ProgressView().tint(.white) }
                }
                .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .disabled(state != .ready && state != .recording)
            .accessibilityLabel(state == .recording ? "Stop filming" : "Start filming")
            Spacer()
            Button("Switch camera", systemImage: "arrow.triangle.2.circlepath.camera") {
                front.toggle()
                Task { do { try await camera.flip(front: front) } catch { front.toggle() } }
            }
            .labelStyle(CircleIcon()).foregroundStyle(.white).disabled(state != .ready)
        }
        .padding(.bottom, 16)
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
            camera.record { url in
                Task { @MainActor in
                    guard keeps else { if let url { try? FileManager.default.removeItem(at: url) }; return }
                    if let url { done(url, script.trimmingCharacters(in: .whitespacesAndNewlines)); dismiss() } else { state = .problem("That take didn't save. Check that your iPhone has free space, then try again.", settings: false) }
                }
            }
        }
    }

    private func stop() { state = .saving; camera.stopRecording() }

    private func trouble(_ text: String, settings: Bool) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "video.slash").font(.largeTitle).accessibilityHidden(true)
            Text(text).multilineTextAlignment(.center)
            if settings, let url = URL(string: UIApplication.openSettingsURLString) { Link("Open Settings", destination: url).buttonStyle(.borderedProminent) }
            Button("Go back") { dismiss() }.buttonStyle(.bordered).controlSize(.large)
        }
        .foregroundStyle(.white)
        .padding(32)
    }
}

struct CircleIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.icon.font(.body.weight(.semibold)).frame(width: 48, height: 48).background(.black.opacity(0.4), in: .circle)
            .accessibilityLabel { _ in configuration.title }
    }
}

struct ScriptSheet: View {
    @Binding var script: String
    @Binding var speed: Double
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section { TextField("Paste or write what you want to say", text: $script, axis: .vertical).lineLimit(8...) }
                    footer: { Text("It rolls up the screen while you film.") }
                Section { Dial(title: "Rolling speed", value: speed, range: 15...90, shown: speed < 32 ? "Slow" : speed < 55 ? "Normal" : "Fast") { speed = $0 } }
            }
            .navigationTitle("Script").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    final class Host: UIView { override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self } }
    func makeUIView(context: Context) -> Host {
        let view = Host()
        let layer = view.layer as? AVCaptureVideoPreviewLayer
        layer?.session = session
        layer?.videoGravity = .resizeAspectFill
        return view
    }
    func updateUIView(_ view: Host, context: Context) {}
}
