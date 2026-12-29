@preconcurrency import AVFoundation
import KeelCore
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

/// What filming with one camera and with two have in common.
class CameraBase: NSObject, @unchecked Sendable {
    enum Trouble: Error { case denied, missing }
    let queue = DispatchQueue(label: "keel.camera")
    /// The camera whose picture fills the screen.
    var device: AVCaptureDevice?

    func start(front: Bool, quality: Quality, mic: String) async throws -> Lens { throw Trouble.missing }
    func change(front: Bool, quality: Quality) async throws -> Lens { throw Trouble.missing }
    func record(upTo seconds: Double, _ done: @escaping @Sendable (URL?) -> Void) { done(nil) }
    func stopRecording() {}
    /// Lets go of the camera. `leaving` gives the sound back to playing videos.
    func close(leaving: Bool) async {}
    var loudness: Double { 0 }
    /// Shows the live picture in a view.
    func show(in view: UIView) {}
    func devicePoint(_ place: CGPoint, in view: UIView) -> CGPoint { place }

    static func loudness(_ link: AVCaptureConnection?) -> Double {
        guard let power = link?.audioChannels.first?.averagePowerLevel else { return 0 }
        return min(1, max(0, (Double(power) + 50) / 45))
    }

    static func ask() async throws {
        guard await AVCaptureDevice.requestAccess(for: .video), await AVCaptureDevice.requestAccess(for: .audio) else { throw Trouble.denied }
    }

    func prepareSound(mic: String) throws {
        let audio = AVAudioSession.sharedInstance()
        #if targetEnvironment(macCatalyst)
        try audio.setCategory(.playAndRecord, mode: .videoRecording, options: [.allowBluetoothHFP])
        #else
        try audio.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker, .allowBluetoothHFP, .bluetoothHighQualityRecording])
        #endif
        try audio.setActive(true)
        use(mic: mic)
    }

    /// Sets size and speed. Call with the device locked.
    func set(_ device: AVCaptureDevice, _ format: AVCaptureDevice.Format, fps: Int) {
        device.activeFormat = format
        let one = CMTime(value: 1, timescale: CMTimeScale(fps))
        device.activeVideoMinFrameDuration = one
        device.activeVideoMaxFrameDuration = one
    }

    /// The zoom steps this camera has.
    func steps(_ device: AVCaptureDevice, front: Bool) -> Lens {
        var lens = Lens()
        lens.hasLight = device.hasTorch
        let unit = device.displayVideoZoomFactorMultiplier
        let low = device.minAvailableVideoZoomFactor * unit, high = min(device.maxAvailableVideoZoomFactor * unit, front ? 4 : 10)
        lens.zoom = low...max(low, high)
        let far = device.virtualDeviceSwitchOverVideoZoomFactors.map { ($0.doubleValue * unit * 10).rounded() / 10 }.filter { $0 > 2 }
        lens.steps = ((low < 0.95 ? [low] : []) + [1, 2] + far).filter { $0 <= high + 0.01 }
        return lens
    }

    func zoomToOne(_ device: AVCaptureDevice) {
        device.videoZoomFactor = min(max(1 / device.displayVideoZoomFactorMultiplier, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
    }

    /// The widest ordinary-color format of this size that reaches this frame rate.
    func format(_ device: AVCaptureDevice, uhd: Bool, fps: Int, both: Bool = false) -> AVCaptureDevice.Format? {
        func top(_ format: AVCaptureDevice.Format) -> Double { format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0 }
        return device.formats.filter { format in
            let size = format.formatDescription.dimensions, kind = format.formatDescription.mediaSubType.rawValue
            return size.width == (uhd ? 3840 : 1920) && size.height == (uhd ? 2160 : 1080) && top(format) >= Double(fps) && (!both || format.isMultiCamSupported)
                && (kind == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || kind == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
        }
        .min { a, b in
            if a.isVideoBinned != b.isVideoBinned { return !a.isVideoBinned }
            if abs(a.videoFieldOfView - b.videoFieldOfView) > 0.5 { return a.videoFieldOfView > b.videoFieldOfView }
            return top(a) < top(b)
        }
    }

    // MARK: While filming

    func adjust(_ change: @escaping @Sendable (AVCaptureDevice) -> Void) {
        queue.async { [self] in
            guard let device = device, (try? device.lockForConfiguration()) != nil else { return }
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

    func use(mic: String) {
        let audio = AVAudioSession.sharedInstance(), all = audio.availableInputs ?? []
        // Left alone, a plugged-in microphone wins over the iPhone's. Earphones are used only when chosen: they sound worse.
        let wireless: [AVAudioSession.Port] = [.bluetoothHFP, .bluetoothLE, .bluetoothA2DP, .carAudio]
        let pick = all.first { $0.uid == mic } ?? all.first { $0.portType != .builtInMic && !wireless.contains($0.portType) } ?? all.first { $0.portType == .builtInMic }
        try? audio.setPreferredInput(pick)
    }

    func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { (next: CheckedContinuation<T, Error>) in
            queue.async { next.resume(with: Result { try work() }) }
        }
    }

    #if DEBUG
    /// The simulator has no camera. Launched with -camera.demo YES, filming hands back part1.mov to part3.mov from Documents.
    static let demo: URL? = UserDefaults.standard.bool(forKey: "camera.demo") ? .documentsDirectory : nil
    #endif
}

/// The capture session. All of its work happens on one queue, as AVFoundation asks.
final class Camera: CameraBase, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let output = AVCaptureMovieFileOutput()
    private var picture: AVCaptureDeviceInput?
    /// How far the camera's pictures are turned to stand upright.
    private var turn: CGFloat = 90
    private var finished: (@Sendable (URL?) -> Void)?
    /// Asked to stop before the film had started rolling.
    private var stopsEarly = false

    override func start(front: Bool, quality: Quality, mic: String) async throws -> Lens {
        #if DEBUG
        if Self.demo != nil { return Lens(steps: [0.5, 1, 2, 5], zoom: 0.5...10, hasLight: !front, has4K: true, has60: true) }
        #endif
        try await Self.ask()
        let lens = try await run { [self] in
            // Setting up the sound here, rather than leaving it to the session, is what makes the choice of microphone stick.
            session.automaticallyConfiguresApplicationAudioSession = false
            try prepareSound(mic: mic)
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

    override func change(front: Bool, quality: Quality) async throws -> Lens {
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
        #if targetEnvironment(macCatalyst)
        // A Mac's cameras face you: its own first, then any plugged in or an iPhone nearby.
        let all = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video, position: .unspecified).devices
        guard let device = found.first ?? (front ? all.first : all.dropFirst().first ?? all.first) else { throw Trouble.missing }
        #else
        guard let device = kinds.lazy.compactMap({ kind in found.first { $0.deviceType == kind } }).first else { throw Trouble.missing }
        #endif
        let isNew = picture?.device != device
        if isNew {
            let input = try AVCaptureDeviceInput(device: device)
            let old = picture
            if let old { session.removeInput(old) }
            guard session.canAddInput(input) else {
                if let old, session.canAddInput(old) { session.addInput(old) }
                throw Trouble.missing
            }
            session.addInput(input)
            picture = input
            self.device = device
        }
        var lens = steps(device, front: front)
        lens.has4K = format(device, uhd: true, fps: 30) != nil
        let uhd = quality.uhd && lens.has4K
        lens.has60 = format(device, uhd: uhd, fps: 60) != nil
        let fps = quality.fps == 60 && lens.has60 ? 60 : 30
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if let format = format(device, uhd: uhd, fps: fps) { set(device, format, fps: fps) }
        lens = { var now = steps(device, front: front); (now.has4K, now.has60) = (lens.has4K, lens.has60); return now }()
        zoomToOne(device)
        if let link = output.connection(with: .video) {
            if !onMac {
                if isNew { turn = link.uprightAngle(for: device) }
                if link.isVideoRotationAngleSupported(turn) { link.videoRotationAngle = turn }
            }
            if link.isVideoStabilizationSupported { link.preferredVideoStabilizationMode = quality.steady ? .auto : .off }
        }
        return lens
    }

    /// How loud the microphone is right now, 0 to 1.
    override var loudness: Double {
        #if DEBUG
        if Self.demo != nil { return 0.6 }
        #endif
        return Self.loudness(output.connection(with: .audio))
    }

    // MARK: Recording

    override func record(upTo seconds: Double, _ done: @escaping @Sendable (URL?) -> Void) {
        #if DEBUG
        if let demo = Self.demo { finished = done; next = demo.appending(path: "part\(count % 3 + 1).mov"); count += 1; return }
        #endif
        queue.async { [self] in
            guard session.isRunning, output.connection(with: .video)?.isActive == true else { done(nil); return }
            finished = done
            stopsEarly = false
            output.maxRecordedDuration = CMTime(seconds: seconds, preferredTimescale: 600)
            output.minFreeDiskSpaceLimit = 500 * 1024 * 1024 // stop while the film can still be saved
            output.startRecording(to: Leftovers.newFilm(), recordingDelegate: self)
        }
    }

    override func stopRecording() {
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

    override func close(leaving: Bool) async {
        await withCheckedContinuation { next in
            queue.async { [self] in
                if output.isRecording { output.stopRecording() }
                session.stopRunning()
                if leaving { try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback) }
                next.resume()
            }
        }
    }

    private lazy var film = AVCaptureVideoPreviewLayer(session: session)
    override func show(in view: UIView) {
        film.videoGravity = .resizeAspectFill
        if film.superlayer !== view.layer { view.layer.addSublayer(film) }
        film.frame = view.bounds
    }
    override func devicePoint(_ place: CGPoint, in view: UIView) -> CGPoint { film.captureDevicePointConverted(fromLayerPoint: place) }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL, from connections: [AVCaptureConnection], error: Error?) {
        // Reaching the time limit reports an error, but the file is good.
        let good = error == nil || (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true
        if !good { try? FileManager.default.removeItem(at: url) }
        finished?(good ? url : nil)
        finished = nil
    }

    #if DEBUG
    private var next: URL?
    private var count = 0
    #endif
}

/// The live picture. Tap to focus, hold to lock, slide up or down for brightness, pinch to zoom.
struct CameraPreview: UIViewRepresentable {
    let camera: CameraBase
    /// Where it was touched on screen, the same place for the camera, and whether to lock.
    let focus: (CGPoint, CGPoint, Bool) -> Void
    let brighten: (Double, _ began: Bool) -> Void
    let pinch: (Double, _ began: Bool) -> Void

    final class Host: UIView {
        var owner: CameraPreview?
        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            owner?.camera.show(in: self)
            CATransaction.commit()
        }
        @objc func tapped(_ touch: UITapGestureRecognizer) { focus(touch, locked: false) }
        @objc func held(_ touch: UILongPressGestureRecognizer) { if touch.state == .began { focus(touch, locked: true) } }
        @objc func pinched(_ touch: UIPinchGestureRecognizer) { owner?.pinch(touch.scale, touch.state == .began) }
        @objc func slid(_ touch: UIPanGestureRecognizer) { owner?.brighten(-touch.translation(in: self).y / 120, touch.state == .began) }
        private func focus(_ touch: UIGestureRecognizer, locked: Bool) {
            let place = touch.location(in: self)
            owner?.focus(place, owner?.camera.devicePoint(place, in: self) ?? place, locked)
        }
    }

    func makeUIView(context: Context) -> Host {
        let view = Host()
        view.backgroundColor = UIColor(white: 0.13, alpha: 1)
        view.addGestureRecognizer(UITapGestureRecognizer(target: view, action: #selector(Host.tapped)))
        view.addGestureRecognizer(UILongPressGestureRecognizer(target: view, action: #selector(Host.held)))
        view.addGestureRecognizer(UIPinchGestureRecognizer(target: view, action: #selector(Host.pinched)))
        let slide = UIPanGestureRecognizer(target: view, action: #selector(Host.slid))
        slide.maximumNumberOfTouches = 1
        view.addGestureRecognizer(slide)
        return view
    }
    func updateUIView(_ view: Host, context: Context) { view.owner = self; view.setNeedsLayout() }
}

extension AVCaptureConnection {
    /// How far this camera's pictures have to be turned to stand upright in an iPhone held upright. Not 90 degrees for
    /// every camera: the selfie camera of the iPhone 17 and later sits differently. Ask before the connection has been turned.
    func uprightAngle(for camera: AVCaptureDevice) -> CGFloat {
        #if !targetEnvironment(macCatalyst)
        if #available(iOS 27.0, *) {
            return AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: nil).videoRotationAngleRelative(toDeviceOrientation: .portrait)
        }
        #endif
        // Untouched, a camera delivers its picture a quarter turn short of upright.
        return (videoRotationAngle + 90).truncatingRemainder(dividingBy: 360)
    }
}
