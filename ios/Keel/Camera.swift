@preconcurrency import AVFoundation
import SwiftUI

/// What the chosen camera can do, for the buttons on screen.
struct Lens: Equatable, Sendable {
    /// Zoom steps as people know them from the Camera app: 0.5x, 1x, 2x.
    var steps: [Double] = [1]
    var zoom: ClosedRange<Double> = 1...1
    var hasLight = false
    var has4K = false
    var has60 = false
}

struct Quality: Equatable, Sendable { var uhd = false, fps = 30, steady = true }

struct Mic: Identifiable, Equatable, Sendable { let id: String, name: String }

/// The capture session. All of its work happens on one queue, as AVFoundation asks.
final class Camera: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    enum Trouble: Error { case denied, missing }
    let session = AVCaptureSession()
    private let output = AVCaptureMovieFileOutput()
    private let queue = DispatchQueue(label: "keel.camera")
    private var picture: AVCaptureDeviceInput?
    private var finished: (@Sendable (URL?) -> Void)?
    /// Asked to stop before the film had started rolling.
    private var stopsEarly = false

    func start(front: Bool, quality: Quality, mic: String) async throws -> Lens {
        #if DEBUG
        if Self.demo != nil { return Lens(steps: [0.5, 1, 2, 5], zoom: 0.5...10, hasLight: !front, has4K: true, has60: true) }
        #endif
        guard await AVCaptureDevice.requestAccess(for: .video), await AVCaptureDevice.requestAccess(for: .audio) else { throw Trouble.denied }
        let lens = try await run { [self] in
            // Setting up the sound here, rather than leaving it to the session, is what makes the choice of microphone stick.
            session.automaticallyConfiguresApplicationAudioSession = false
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker, .allowBluetoothHFP, .bluetoothHighQualityRecording])
            try audio.setActive(true)
            use(mic: mic)
            session.beginConfiguration()
            defer { session.commitConfiguration() }
            session.sessionPreset = .inputPriority
            guard let device = AVCaptureDevice.default(for: .audio), let voice = try? AVCaptureDeviceInput(device: device), session.canAddInput(voice) else { throw Trouble.missing }
            session.addInput(voice)
            guard session.canAddOutput(output) else { throw Trouble.missing }
            session.addOutput(output)
            return try use(front: front, quality)
        }
        try await run { [self] in session.startRunning() }
        return lens
    }

    func change(front: Bool, quality: Quality) async throws -> Lens {
        #if DEBUG
        if Self.demo != nil { return try await start(front: front, quality: quality, mic: "") }
        #endif
        return try await run { [self] in
            session.beginConfiguration()
            defer { session.commitConfiguration() }
            return try use(front: front, quality)
        }
    }

    private func use(front: Bool, _ quality: Quality) throws -> Lens {
        // The camera that joins several lenses comes first, so zooming moves between them by itself.
        let kinds: [AVCaptureDevice.DeviceType] = front ? [.builtInTrueDepthCamera, .builtInWideAngleCamera]
            : [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: kinds, mediaType: .video, position: front ? .front : .back).devices
        guard let device = kinds.lazy.compactMap({ kind in found.first { $0.deviceType == kind } }).first else { throw Trouble.missing }
        if picture?.device != device {
            let input = try AVCaptureDeviceInput(device: device)
            let old = picture
            if let old { session.removeInput(old) }
            guard session.canAddInput(input) else {
                if let old, session.canAddInput(old) { session.addInput(old) }
                throw Trouble.missing
            }
            session.addInput(input)
            picture = input
        }
        var lens = Lens()
        lens.has4K = format(device, uhd: true, fps: 30) != nil
        let uhd = quality.uhd && lens.has4K
        lens.has60 = format(device, uhd: uhd, fps: 60) != nil
        let fps = quality.fps == 60 && lens.has60 ? 60 : 30
        lens.hasLight = device.hasTorch
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if let format = format(device, uhd: uhd, fps: fps) {
            device.activeFormat = format
            let one = CMTime(value: 1, timescale: CMTimeScale(fps))
            device.activeVideoMinFrameDuration = one
            device.activeVideoMaxFrameDuration = one
        }
        let unit = device.displayVideoZoomFactorMultiplier
        let low = device.minAvailableVideoZoomFactor * unit, high = min(device.maxAvailableVideoZoomFactor * unit, front ? 4 : 10)
        lens.zoom = low...max(low, high)
        let far = device.virtualDeviceSwitchOverVideoZoomFactors.map { ($0.doubleValue * unit * 10).rounded() / 10 }.filter { $0 > 2 }
        lens.steps = ((low < 0.95 ? [low] : []) + [1, 2] + far).filter { $0 <= high + 0.01 }
        device.videoZoomFactor = min(max(1 / unit, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
        if let link = output.connection(with: .video) {
            if link.isVideoRotationAngleSupported(90) { link.videoRotationAngle = 90 }
            if link.isVideoStabilizationSupported { link.preferredVideoStabilizationMode = quality.steady ? .auto : .off }
        }
        return lens
    }

    /// The widest ordinary-color format of this size that reaches this frame rate.
    private func format(_ device: AVCaptureDevice, uhd: Bool, fps: Int) -> AVCaptureDevice.Format? {
        func top(_ format: AVCaptureDevice.Format) -> Double { format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0 }
        return device.formats.filter { format in
            let size = format.formatDescription.dimensions, kind = format.formatDescription.mediaSubType.rawValue
            return size.width == (uhd ? 3840 : 1920) && size.height == (uhd ? 2160 : 1080) && top(format) >= Double(fps)
                && (kind == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || kind == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
        }
        .min { a, b in
            if a.isVideoBinned != b.isVideoBinned { return !a.isVideoBinned }
            if abs(a.videoFieldOfView - b.videoFieldOfView) > 0.5 { return a.videoFieldOfView > b.videoFieldOfView }
            return top(a) < top(b)
        }
    }

    // MARK: While filming

    private func adjust(_ change: @escaping @Sendable (AVCaptureDevice) -> Void) {
        queue.async { [self] in
            guard let device = picture?.device, (try? device.lockForConfiguration()) != nil else { return }
            change(device)
            device.unlockForConfiguration()
        }
    }

    func zoom(_ shown: Double, smooth: Bool) {
        adjust { device in
            let factor = min(max(shown / device.displayVideoZoomFactorMultiplier, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
            if smooth { device.ramp(toVideoZoomFactor: factor, withRate: 8) } else { device.cancelVideoZoomRamp(); device.videoZoomFactor = factor }
        }
    }

    func light(_ on: Bool) { adjust { if $0.hasTorch, $0.isTorchAvailable { $0.torchMode = on ? .on : .off } } }

    /// Focuses and measures light at a point. Locked, both stay put when things move.
    func focus(_ point: CGPoint, locked: Bool) {
        adjust { device in
            if device.isFocusPointOfInterestSupported { device.focusPointOfInterest = point }
            if device.isExposurePointOfInterestSupported { device.exposurePointOfInterest = point }
            let focus: AVCaptureDevice.FocusMode = locked ? .autoFocus : .continuousAutoFocus
            let light: AVCaptureDevice.ExposureMode = locked ? .autoExpose : .continuousAutoExposure
            if device.isFocusModeSupported(focus) { device.focusMode = focus }
            if device.isExposureModeSupported(light) { device.exposureMode = light }
            device.setExposureTargetBias(0)
        }
    }

    func brightness(_ stops: Double) {
        adjust { $0.setExposureTargetBias(min(max(Float(stops), $0.minExposureTargetBias), $0.maxExposureTargetBias)) }
    }

    // MARK: Microphone

    static var mics: [Mic] { (AVAudioSession.sharedInstance().availableInputs ?? []).map { Mic(id: $0.uid, name: $0.portName) } }

    func choose(mic: String) { queue.async { [self] in use(mic: mic) } }

    private func use(mic: String) {
        let audio = AVAudioSession.sharedInstance(), all = audio.availableInputs ?? []
        // Left alone, a plugged-in microphone wins over the iPhone's. Earphones are used only when chosen: they sound worse.
        let wireless: [AVAudioSession.Port] = [.bluetoothHFP, .bluetoothLE, .bluetoothA2DP, .carAudio]
        let pick = all.first { $0.uid == mic } ?? all.first { $0.portType != .builtInMic && !wireless.contains($0.portType) } ?? all.first { $0.portType == .builtInMic }
        try? audio.setPreferredInput(pick)
    }

    /// How loud the microphone is right now, 0 to 1.
    var loudness: Double {
        #if DEBUG
        if Self.demo != nil { return 0.6 }
        #endif
        guard let power = output.connection(with: .audio)?.audioChannels.first?.averagePowerLevel else { return 0 }
        return min(1, max(0, (Double(power) + 50) / 45))
    }

    // MARK: Recording

    func record(upTo seconds: Double, _ done: @escaping @Sendable (URL?) -> Void) {
        #if DEBUG
        if let demo = Self.demo { finished = done; next = demo.appending(path: "part\(count % 3 + 1).mov"); count += 1; return }
        #endif
        queue.async { [self] in
            guard session.isRunning, output.connection(with: .video)?.isActive == true else { done(nil); return }
            finished = done
            stopsEarly = false
            output.maxRecordedDuration = CMTime(seconds: seconds, preferredTimescale: 600)
            output.minFreeDiskSpaceLimit = 500 * 1024 * 1024 // stop while the film can still be saved
            output.startRecording(to: .temporaryDirectory.appending(path: "\(UUID().uuidString).mov"), recordingDelegate: self)
        }
    }

    func stopRecording() {
        #if DEBUG
        if Self.demo != nil, let next {
            let copy = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
            finished?((try? FileManager.default.copyItem(at: next, to: copy)) == nil ? nil : copy)
            finished = nil
            return
        }
        #endif
        queue.async { [self] in if output.isRecording { output.stopRecording() } else { stopsEarly = true } }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo url: URL, from connections: [AVCaptureConnection]) {
        queue.async { [self] in if stopsEarly { stopsEarly = false; self.output.stopRecording() } }
    }

    func close() {
        queue.async { [self] in
            if output.isRecording { output.stopRecording() }
            session.stopRunning()
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL, from connections: [AVCaptureConnection], error: Error?) {
        // Reaching the time limit reports an error, but the file is good.
        let good = error == nil || (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true
        if !good { try? FileManager.default.removeItem(at: url) }
        finished?(good ? url : nil)
        finished = nil
    }

    private func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { (next: CheckedContinuation<T, Error>) in
            queue.async { next.resume(with: Result { try work() }) }
        }
    }

    #if DEBUG
    /// The simulator has no camera. Launched with -camera.demo YES, filming hands back part1.mov to part3.mov from Documents.
    static let demo: URL? = UserDefaults.standard.bool(forKey: "camera.demo") ? .documentsDirectory : nil
    private var next: URL?
    private var count = 0
    #endif
}

/// The live picture. Tap to focus, hold to lock, slide up or down for brightness, pinch to zoom.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    /// Where it was touched on screen, the same place for the camera, and whether to lock.
    let focus: (CGPoint, CGPoint, Bool) -> Void
    let brighten: (Double, _ began: Bool) -> Void
    let pinch: (Double, _ began: Bool) -> Void

    final class Host: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var film: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }
        var owner: CameraPreview?
        @objc func tapped(_ touch: UITapGestureRecognizer) { focus(touch, locked: false) }
        @objc func held(_ touch: UILongPressGestureRecognizer) { if touch.state == .began { focus(touch, locked: true) } }
        @objc func pinched(_ touch: UIPinchGestureRecognizer) { owner?.pinch(touch.scale, touch.state == .began) }
        @objc func slid(_ touch: UIPanGestureRecognizer) { owner?.brighten(-touch.translation(in: self).y / 120, touch.state == .began) }
        private func focus(_ touch: UIGestureRecognizer, locked: Bool) {
            let place = touch.location(in: self)
            owner?.focus(place, film?.captureDevicePointConverted(fromLayerPoint: place) ?? place, locked)
        }
    }

    func makeUIView(context: Context) -> Host {
        let view = Host()
        view.backgroundColor = UIColor(white: 0.13, alpha: 1)
        view.film?.session = session
        view.film?.videoGravity = .resizeAspectFill
        view.addGestureRecognizer(UITapGestureRecognizer(target: view, action: #selector(Host.tapped)))
        view.addGestureRecognizer(UILongPressGestureRecognizer(target: view, action: #selector(Host.held)))
        view.addGestureRecognizer(UIPinchGestureRecognizer(target: view, action: #selector(Host.pinched)))
        let slide = UIPanGestureRecognizer(target: view, action: #selector(Host.slid))
        slide.maximumNumberOfTouches = 1
        view.addGestureRecognizer(slide)
        return view
    }
    func updateUIView(_ view: Host, context: Context) { view.owner = self }
}
