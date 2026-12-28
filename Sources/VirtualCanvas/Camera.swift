import AVFoundation
import CoreAudio
import CoreImage
import QuartzCore
import PenCore

struct CameraChoice: Identifiable {
    let id: String
    let name: String
    let desk: Bool
}

struct Snapshot {
    let image: CGImage
    let data: Data
    let stride: Int

    func withFrame<T>(_ body: (Frame) -> T) -> T {
        data.withUnsafeBytes { bytes in
            let frame = Frame(width: image.width, height: image.height, stride: stride,
                              bytes: bytes.baseAddress!.assumingMemoryBound(to: UInt8.self))
            return body(frame)
        }
    }
    func sample(at p: Point) -> TipSample? {
        withFrame { TipSample($0, at: p) }
    }
}

struct CameraFrame {
    let time: Double
    let received: Double
    let reading: Reading?
    let elapsed: Double
    let hostTime: Double?
    let snapshot: Snapshot?
    var live: LiveReading? = nil
}

/// Native-resolution inset. Keep the measured endpoints and image from the same frame.
struct ShadowDetail {
    let image: CGImage
    let origin: Point
    let size: Point
    let gap: ShadowGap?

    init?(source: CIImage, context: CIContext, reading: Reading) {
        let w = Int(source.extent.width), h = Int(source.extent.height)
        let side = min(w, h, max(44, min(80, w/24)))
        let left = max(0, min(w-side, Int(reading.position.x*Double(w))-side/2))
        let top = max(0, min(h-side, Int(reading.position.y*Double(h))-side/2))
        // Core Image has a bottom-left origin. Pen coordinates use the top left.
        let rect = CGRect(x: left, y: h-top-side, width: side, height: side)
        guard let crop = context.createCGImage(source, from: rect) else { return nil }
        image = crop
        origin = Point(Double(left), Double(top))
        size = Point(Double(w), Double(h))
        gap = reading.gap
    }

    func local(_ point: Point) -> Point {
        (point * size - origin) / Double(image.width)
    }
}

enum CameraEvent {
    case frame(CameraFrame)
    case hands([HandPose], received: Double)
    case preview(CGImage, Point?, ShadowDetail?)
    case error(String)
}

/// Session changes, delegate callbacks and tracker state all live on one serial queue.
final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "studio.frames", qos: .userInteractive)
    private let session = AVCaptureSession()
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let tracker = Tracker()
    private let hands = HandDetector()
    private var gesturesEnabled = true
    private var profile: PenProfile?
    private var livePen: LivePen?
    private var showDetail = true
    private var freeze = false
    private var lastPreview = 0.0
    private var deliver: ((CameraEvent) -> Void)?
    private var observer: NSObjectProtocol?
    private var audioInput: AVCaptureDeviceInput?
    private var audioOutput: AVCaptureAudioDataOutput?
    private var clip: ClipWriter?
    private var notifyClip: ((ClipEvent) -> Void)?
    private var lastMeter = 0.0

    private static func devices() -> [AVCaptureDevice] {
        let types: [AVCaptureDevice.DeviceType] = [.deskViewCamera, .external, .continuityCamera, .builtInWideAngleCamera]
        let devices = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video,
                                                       position: .unspecified).devices
        let builtInDesk = devices.first { $0.deviceType == .builtInWideAngleCamera }?.companionDeskViewCamera
        var ordered = devices.filter { $0.deviceType == .deskViewCamera && $0.uniqueID != builtInDesk?.uniqueID }
        if let builtInDesk { ordered.insert(builtInDesk, at: 0) }
        return ordered + devices.filter { $0.deviceType != .deskViewCamera }
    }

    static func choices() -> [CameraChoice] {
        devices().map { CameraChoice(id: $0.uniqueID, name: $0.localizedName, desk: $0.deviceType == .deskViewCamera) }
    }

    func start(id: String, live: Bool = false, handler: @escaping (CameraEvent) -> Void) {
        queue.async { [self] in
            teardown()
            deliver = handler
            guard let device = Self.devices().first(where: { $0.uniqueID == id }) else {
                emit(.error("The selected camera is unavailable. Refresh the list and try again."))
                return
            }
            do {
                let input = try AVCaptureDeviceInput(device: device)
                let output = AVCaptureVideoDataOutput()
                output.alwaysDiscardsLateVideoFrames = true
                output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                output.setSampleBufferDelegate(self, queue: queue)
                guard session.canAddInput(input) else { throw CaptureError.unsupported }
                session.addInput(input)
                guard session.canAddOutput(output) else { throw CaptureError.unsupported }
                session.addOutput(output)
                try configure(device)
                if let connection = output.connection(with: .video), connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = false
                }
                observer = NotificationCenter.default.addObserver(forName: AVCaptureSession.runtimeErrorNotification,
                    object: session, queue: nil) { [weak self] note in
                    let message = (note.userInfo?[AVCaptureSessionErrorKey] as? NSError)?.localizedDescription
                    self?.queue.async { [weak self] in self?.emit(.error(message ?? "Camera interrupted.")) }
                }
                if live {
                    livePen = LivePen()
                    showDetail = false
                }
                session.startRunning()
                if !session.isRunning { throw CaptureError.unsupported }
            } catch {
                emit(.error(error.localizedDescription))
                teardown()
            }
        }
    }

    private enum CaptureError: LocalizedError {
        case unsupported
        var errorDescription: String? { "Can’t start this camera. Close other camera apps or select another device." }
    }

    private func configure(_ device: AVCaptureDevice) throws {
        // Prefer up to 60 fps, then the most detail within a bounded pixel budget.
        let candidates = device.formats.compactMap { format -> (AVCaptureDevice.Format, Double, Int)? in
            let size = format.formatDescription.dimensions
            let pixels = Int(size.width) * Int(size.height)
            guard size.width >= 960, pixels <= 3_200_000,
                  let range = format.videoSupportedFrameRateRanges.max(by: { $0.maxFrameRate < $1.maxFrameRate })
            else { return nil }
            return (format, max(range.minFrameRate, min(range.maxFrameRate, 60)), pixels)
        }
        guard let best = candidates.max(by: { ($0.1, $0.2) < ($1.1, $1.2) }) else { return }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = best.0
        if let range = best.0.videoSupportedFrameRateRanges.first(where: { $0.maxFrameRate == best.1 }) {
            device.activeVideoMinFrameDuration = range.minFrameDuration
            device.activeVideoMaxFrameDuration = range.minFrameDuration
        } else {
            let duration = CMTime(seconds: 1/best.1, preferredTimescale: 60000)
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
        }
    }

    func setProfile(_ value: PenProfile?) {
        queue.async { [self] in
            profile = value
            showDetail = true
            tracker.reset()
            freeze = false
        }
    }

    func setGestures(_ enabled: Bool) {
        queue.async { self.gesturesEnabled = enabled }
    }

    func setDetailedPreview(_ enabled: Bool) {
        queue.async { self.showDetail = enabled }
    }

    func requestSnapshot() { queue.async { self.freeze = true } }
    func stop() { queue.async { self.teardown() } }

    static func microphones() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external],
            mediaType: .audio, position: .unspecified).devices
            .filter { $0.isConnected && !$0.isSuspended }
    }

    // Keep a desk recording on the Mac even when connecting headphones
    // changes the system input. An explicit choice always wins.
    static func automaticMicrophone(in devices: [AVCaptureDevice]) -> AVCaptureDevice? {
        devices.first { $0.transportType == Int32(kAudioDeviceTransportTypeBuiltIn) }
            ?? AVCaptureDevice.default(for: .audio)
    }

    private func attachMicrophone(_ microphoneID: String) throws {
        let devices = Self.microphones()
        let device = microphoneID.isEmpty ? Self.automaticMicrophone(in: devices)
            : devices.first { $0.uniqueID == microphoneID }
        guard let mic = device else { throw ClipError.noMicrophone }
        let input = try AVCaptureDeviceInput(device: mic)
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = ClipWriter.audioSettings
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input) else { throw ClipError.cannotConnect }
        session.addInput(input)
        guard session.canAddOutput(output) else {
            session.removeInput(input)
            throw ClipError.cannotConnect
        }
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: queue)
        audioInput = input
        audioOutput = output
    }

    func record(microphoneID: String, handler: @escaping (ClipEvent) -> Void) {
        queue.async { [self] in
            let notify: (ClipEvent) -> Void = { event in DispatchQueue.main.async { handler(event) } }
            guard session.isRunning, clip == nil else {
                notify(.finished(.failure(ClipError.cannotConnect)))
                return
            }
            do {
                let writer = try ClipWriter(url: ClipWriter.destination())
                try attachMicrophone(microphoneID)
                lastMeter = 0
                notifyClip = notify
                clip = writer
            } catch {
                notify(.finished(.failure(error)))
            }
        }
    }

    func finishRecording() { queue.async { self.endClip() } }

    private func endClip(error: Error? = nil) {
        guard let writer = clip, let notify = notifyClip else { return }
        clip = nil
        notifyClip = nil
        let silent = !writer.signal.hasSound
        notify(.saving)
        session.beginConfiguration()
        if let audioOutput {
            audioOutput.setSampleBufferDelegate(nil, queue: nil)
            session.removeOutput(audioOutput)
        }
        if let audioInput { session.removeInput(audioInput) }
        session.commitConfiguration()
        audioInput = nil
        audioOutput = nil
        writer.finish { result in
            notify(.finished(result))
            guard case .success = result else { return }
            if let error { notify(.warning(error.localizedDescription)) }
            else if silent { notify(.warning("Video saved with silent audio. Check the mic input before recording again.")) }
        }
    }

    private func teardown() {
        endClip()
        livePen = nil
        audioOutput?.setSampleBufferDelegate(nil, queue: nil)
        audioOutput = nil
        audioInput = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        deliver = nil
        if session.isRunning { session.stopRunning() }
        session.outputs.forEach { session.removeOutput($0) }
        session.inputs.forEach { session.removeInput($0) }
        tracker.reset()
        profile = nil
        showDetail = true
        freeze = false
        lastPreview = 0
    }

    private func emit(_ event: CameraEvent) {
        guard let deliver else { return }
        DispatchQueue.main.async { deliver(event) }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let start = CACurrentMediaTime()
        let isAudio = output is AVCaptureAudioDataOutput
        if isAudio && output !== audioOutput { return }
        if let clip {
            do {
                let wasReady = clip.ready
                try clip.append(sampleBuffer, isAudio: isAudio)
                if clip.ready && !wasReady {
                    notifyClip?(.started(microphone: audioInput?.device.localizedName ?? "Microphone"))
                }
                if isAudio && start - lastMeter > 0.08 {
                    lastMeter = start
                    notifyClip?(.level(clip.takePeakLevel(), silent: clip.signal.silent))
                }
            } catch {
                queue.async { [weak self] in
                    if self?.clip === clip { self?.endClip(error: error) }
                }
            }
        }
        if isAudio { return }
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA else { return }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let time = timestamp.seconds.isFinite ? timestamp.seconds : start
        let hostTime = session.synchronizationClock?.convertTime(timestamp, to: CMClockGetHostTimeClock()).seconds
        var reading: Reading?
        var snapshot: Snapshot?
        var live: LiveReading?
        if profile != nil || freeze || livePen != nil {
            guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return }
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            guard let address = CVPixelBufferGetBaseAddress(buffer) else { return }
            let frame = Frame(width: w, height: h, stride: stride, bytes: address.assumingMemoryBound(to: UInt8.self))
            if let livePen {
                live = livePen.track(frame, time: time)
                reading = live?.reading
            } else if let profile { reading = tracker.track(frame, profile: profile, time: time) }
            if freeze {
                let data = Data(bytes: address, count: h*stride)
                if let provider = CGDataProvider(data: data as CFData),
                   let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: stride,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: [.byteOrder32Little,
                    CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue)], provider: provider,
                    decode: nil, shouldInterpolate: true, intent: .defaultIntent) {
                    snapshot = Snapshot(image: image, data: data, stride: stride)
                    freeze = false
                }
            }
        }
        let elapsed = (CACurrentMediaTime() - start) * 1000
        // Dispatch the pen position before spending time making a preview.
        emit(.frame(CameraFrame(time: time,
                                received: start, reading: reading, elapsed: elapsed,
                                hostTime: hostTime, snapshot: snapshot, live: live)))
        if gesturesEnabled, !showDetail, let deliver {
            // Capture this session's delivery closure. Results arriving after
            // a camera restart are discarded by the session generation check.
            hands.submit(buffer, pen: reading?.position, time: start) { poses in
                deliver(.hands(poses, received: start))
            }
        }
        let interval = showDetail ? 1.0/24 : 1.0/8
        if start - lastPreview >= interval {
            lastPreview = start
            let scale = min(1, (showDetail ? 1120.0 : 400.0) / Double(w))
            let source = CIImage(cvPixelBuffer: buffer)
            let ci = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            if let image = context.createCGImage(ci, from: ci.extent.integral) {
                let detail = showDetail ? reading.flatMap {
                    ShadowDetail(source: source, context: context, reading: $0)
                } : nil
                emit(.preview(image, reading?.position, detail))
            }
        }
    }
}
