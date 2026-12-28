import AVFoundation

enum ClipError: LocalizedError {
    case noMicrophone, cannotConnect, cannotEncode, missingStreams, interrupted

    var errorDescription: String? {
        switch self {
        case .noMicrophone: return "No microphone found. Connect an audio input and try again."
        case .cannotConnect: return "The camera and microphone could not run together. Try a different input."
        case .cannotEncode: return "Couldn’t encode the clip. Check available disk space."
        case .missingStreams: return "No usable video and microphone pair arrived. Check the mic and record for at least a second."
        case .interrupted: return "The camera or microphone stopped sending samples."
        }
    }
}

/// Attaching a microphone can switch capture to the host clock while
/// video frames from the old clock are still queued. Keep the original
/// intervals on each clock, including gaps caused by dropped frames.
struct ClipTimeline {
    let start: CMTime
    let firstArrival: CMTime
    private var alternateOffset: CMTime?

    init(start: CMTime, firstArrival: CMTime) {
        self.start = start
        self.firstArrival = firstArrival
    }

    mutating func align(_ pts: CMTime, received: CMTime) -> CMTime {
        let expected = start + (received - firstArrival)
        if abs((pts - expected).seconds) < 1 { return pts }
        if let offset = alternateOffset, abs((pts + offset - expected).seconds) < 1 {
            return pts + offset
        }
        // Prefer the host clock itself over callback timing. If the new
        // clock has another origin, anchor it once at the transition.
        let offset = abs((pts - received).seconds) < 1 ? start - firstArrival : expected - pts
        alternateOffset = offset
        return pts + offset
    }
}

/// Measure the 48 kHz mono Int16 PCM accepted by the writer. A muted
/// device can deliver perfectly timed buffers filled entirely with zeros.
struct MicrophoneSignal {
    private var samples: [Int16] = []
    private var peak: UInt16 = 0
    private var trailingZeros = 0
    private(set) var hasSound = false
    var silent: Bool { trailingZeros >= 48_000 }

    mutating func observe(_ buffer: CMSampleBuffer) {
        guard let block = CMSampleBufferGetDataBuffer(buffer) else { return }
        let count = CMSampleBufferGetNumSamples(buffer)
        guard count > 0 else { return }
        if samples.count < count { samples = Array(repeating: 0, count: count) }
        let status = samples.withUnsafeMutableBytes {
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * MemoryLayout<Int16>.size,
                                       destination: $0.baseAddress!)
        }
        guard status == noErr else { return }
        var maximum: UInt16 = 0
        for sample in samples.prefix(count) { maximum = max(maximum, sample.magnitude) }
        peak = max(peak, maximum)
        if maximum == 0 {
            trailingZeros += count
        } else {
            hasSound = true
            trailingZeros = 0
        }
    }

    mutating func takePeakLevel() -> Float {
        defer { peak = 0 }
        return peak == 0 ? -80 : max(-80, 20 * log10(Float(peak) / 32768))
    }
}

/// Called only from the capture queue.
final class ClipWriter {
    static var audioSettings: [String: Any] {
        [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000,
         AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
         AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
         AVLinearPCMIsNonInterleaved: false]
    }

    let url: URL
    private let writer: AVAssetWriter
    private let audio: AVAssetWriterInput
    private var video: AVAssetWriterInput?
    private var timeline: ClipTimeline?
    private var videoArrival: CMTime?
    private var audioArrival: CMTime?
    private var lastVideo: CMTime?
    private var lastAudio: CMTime?
    private(set) var signal = MicrophoneSignal()
    func takePeakLevel() -> Float { signal.takePeakLevel() }
    var ready: Bool { lastVideo != nil && lastAudio != nil }

    static func directory() throws -> URL {
        let directory = try FileManager.default.url(for: .moviesDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: true)
            .appendingPathComponent("VirtualCanvas", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static func destination() throws -> URL {
        let directory = try directory()
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return directory.appendingPathComponent("Desk \(stamp.string(from: Date())) \(UUID().uuidString.prefix(5)).mov")
    }

    init(url: URL) throws {
        self.url = url
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        audio = AVAssetWriterInput(mediaType: .audio, outputSettings: Self.audioSettings)
        audio.expectsMediaDataInRealTime = true
        guard writer.canAdd(audio) else { throw ClipError.cannotEncode }
        writer.add(audio)
    }

    func append(_ sample: CMSampleBuffer, isAudio: Bool,
                received: CMTime = CMClockGetTime(CMClockGetHostTimeClock())) throws {
        let sourcePTS = CMSampleBufferGetPresentationTimeStamp(sample)
        guard sourcePTS.isNumeric, CMSampleBufferDataIsReady(sample) else { return }
        if timeline == nil {
            guard !isAudio, let image = CMSampleBufferGetImageBuffer(sample) else { return }
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: CVPixelBufferGetWidth(image),
                AVVideoHeightKey: CVPixelBufferGetHeight(image),
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 16_000_000,
                    AVVideoAllowFrameReorderingKey: false,
                    AVVideoMaxKeyFrameIntervalKey: 30
                ]
            ])
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { throw ClipError.cannotEncode }
            writer.add(input)
            guard writer.startWriting() else { throw writer.error ?? ClipError.cannotEncode }
            writer.startSession(atSourceTime: sourcePTS)
            video = input
            timeline = ClipTimeline(start: sourcePTS, firstArrival: received)
        }
        guard let video, let pts = timeline?.align(sourcePTS, received: received),
              let timeline, pts >= timeline.start else { return }
        // Check real elapsed time between deliveries, never the difference
        // between a microphone timestamp and a camera timestamp.
        let other = isAudio ? videoArrival : audioArrival
        if (received - (other ?? timeline.firstArrival)).seconds > 3 { throw ClipError.interrupted }
        guard writer.status == .writing else { throw writer.error ?? ClipError.cannotEncode }
        if let previous = isAudio ? lastAudio : lastVideo, pts <= previous { return }
        let input = isAudio ? audio : video
        guard input.isReadyForMoreMediaData else { return }
        let buffer = pts == sourcePTS ? sample : try retime(sample, to: pts)
        guard input.append(buffer) else { throw writer.error ?? ClipError.cannotEncode }
        if isAudio {
            signal.observe(buffer)
            lastAudio = pts
            audioArrival = received
        } else {
            lastVideo = pts
            videoArrival = received
        }
    }

    // Raw BGRA frames and constant-rate PCM each have a single timing entry.
    // Copy just the timing metadata so the pen tracker sees the original frame.
    private func retime(_ sample: CMSampleBuffer, to pts: CMTime) throws -> CMSampleBuffer {
        var info = CMSampleTimingInfo()
        guard CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &info) == noErr else {
            throw ClipError.cannotEncode
        }
        if info.decodeTimeStamp.isNumeric { info.decodeTimeStamp = info.decodeTimeStamp + (pts - info.presentationTimeStamp) }
        info.presentationTimeStamp = pts
        var copy: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sample,
                sampleTimingEntryCount: 1, sampleTimingArray: &info, sampleBufferOut: &copy) == noErr,
              let copy else { throw ClipError.cannotEncode }
        return copy
    }

    func finish(_ completion: @escaping (Result<URL, Error>) -> Void) {
        guard ready, let video, writer.status == .writing else {
            let error = writer.error ?? ClipError.missingStreams
            if writer.status == .writing { writer.cancelWriting() }
            completion(.failure(error))
            return
        }
        video.markAsFinished()
        audio.markAsFinished()
        writer.finishWriting { [writer, url] in
            if writer.status == .completed { completion(.success(url)) }
            else { completion(.failure(writer.error ?? ClipError.cannotEncode)) }
        }
    }
}

enum ClipEvent {
    case started(microphone: String)
    case level(Float, silent: Bool)
    case saving
    case warning(String)
    case finished(Result<URL, Error>)
}
