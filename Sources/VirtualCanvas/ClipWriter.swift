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

/// Called only from the capture queue. Both outputs use the same session clock.
/// Use the original timestamps so a dropped video frame never shifts the sound.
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
    private var start: CMTime?
    private var lastVideo: CMTime?
    private var lastAudio: CMTime?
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

    func append(_ sample: CMSampleBuffer, isAudio: Bool) throws {
        let pts = CMSampleBufferGetPresentationTimeStamp(sample)
        guard pts.isNumeric, CMSampleBufferDataIsReady(sample) else { return }
        if start == nil {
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
            writer.startSession(atSourceTime: pts)
            video = input
            start = pts
        }
        guard let start, let video, pts >= start else { return }
        guard writer.status == .writing else { throw writer.error ?? ClipError.cannotEncode }
        if let previous = isAudio ? lastAudio : lastVideo, pts <= previous { return }
        let input = isAudio ? audio : video
        guard input.isReadyForMoreMediaData else { return }
        guard input.append(sample) else { throw writer.error ?? ClipError.cannotEncode }
        if isAudio { lastAudio = pts } else { lastVideo = pts }
        let other = (isAudio ? lastVideo : lastAudio) ?? start
        if (pts - other).seconds > 3 { throw ClipError.interrupted }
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
    case started
    case level(Float)
    case saving
    case warning(String)
    case finished(Result<URL, Error>)
}
