import XCTest
import AVFoundation
@testable import VirtualCanvas

final class ClipTests: XCTestCase {
    private func video(_ n: Int, shift: CMTime = .zero) throws -> CMSampleBuffer {
        let fixture = Fixture(90 + (n / 15) * 5, strength: n % 30 < 15 ? 55 : 0)
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil,320,240,kCVPixelFormatType_32BGRA,nil,&buffer), kCVReturnSuccess)
        let image = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(image, [])
        let target = try XCTUnwrap(CVPixelBufferGetBaseAddress(image))
        fixture.bytes.withUnsafeBytes { bytes in
            for row in 0..<240 {
                (target + row*CVPixelBufferGetBytesPerRow(image))
                    .copyMemory(from: bytes.baseAddress! + row*Fixture.stride, byteCount: 320*4)
            }
        }
        CVPixelBufferUnlockBaseAddress(image, [])
        var format: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image,
                                                                   formatDescriptionOut: &format),noErr)
        var time = CMSampleTimingInfo(duration: CMTime(value: 1,timescale: 30),
                                       presentationTimeStamp: CMTime(value: Int64(n+300),timescale: 30) + shift,
                                       decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: image,
            formatDescription: try XCTUnwrap(format), sampleTiming: &time, sampleBufferOut: &sample),noErr)
        return try XCTUnwrap(sample)
    }

    private func audio(_ n: Int, shift: CMTime = .zero, silent: Bool = false) throws -> CMSampleBuffer {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48000,
                                                channels: 1, interleaved: true))
        let tone = (0..<1600).map { i in silent ? Int16(0) : Int16(12000 * sin(Double(i) * Double.pi / 40)) }
        var block: CMBlockBuffer?
        XCTAssertEqual(CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil,
            blockLength: 3200, blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
            dataLength: 3200, flags: 0, blockBufferOut: &block),noErr)
        let data = try XCTUnwrap(block)
        try tone.withUnsafeBytes { samples in
            let source = try XCTUnwrap(samples.baseAddress)
            XCTAssertEqual(CMBlockBufferReplaceDataBytes(with: source, blockBuffer: data,
                offsetIntoDestination: 0, dataLength: 3200),noErr)
        }
        var time = CMSampleTimingInfo(duration: CMTime(value: 1,timescale: 48000),
                                       presentationTimeStamp: CMTime(value: Int64(n+300),timescale: 30) + shift,
                                       decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        var byteCount = 2
        XCTAssertEqual(CMSampleBufferCreateReady(allocator: nil, dataBuffer: data,
            formatDescription: format.formatDescription, sampleCount: 1600, sampleTimingEntryCount: 1,
            sampleTimingArray: &time, sampleSizeEntryCount: 1, sampleSizeArray: &byteCount,
            sampleBufferOut: &sample), noErr)
        return try XCTUnwrap(sample)
    }

    func testSilentMicrophoneWarnsAndRecovers() throws {
        var mic = MicrophoneSignal()
        let zeros = try audio(0, silent: true)
        for _ in 0..<29 { mic.observe(zeros) }
        XCTAssertFalse(mic.silent)
        mic.observe(zeros)
        XCTAssertTrue(mic.silent)
        XCTAssertFalse(mic.hasSound)
        XCTAssertEqual(mic.takePeakLevel(), -80)
        mic.observe(try audio(30))
        mic.observe(zeros)
        XCTAssertFalse(mic.silent)
        XCTAssertTrue(mic.hasSound)
        XCTAssertEqual(mic.takePeakLevel(), -8.73, accuracy: 0.02)
        XCTAssertEqual(mic.takePeakLevel(), -80)
        for _ in 0..<30 { mic.observe(zeros) }
        XCTAssertTrue(mic.silent)
        XCTAssertTrue(mic.hasSound)
    }

    func testMovieHasSynchronizedAudioAndVideo() async throws {
        let keep = ProcessInfo.processInfo.environment["VIRTUALCANVAS_KEEP_TEST_CLIP"] == "1"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pen-\(UUID()).mov")
        defer { if !keep { try? FileManager.default.removeItem(at: url) } }
        let writer = try ClipWriter(url: url)
        try writer.append(audio(-1), isAudio: true)
        XCTAssertFalse(writer.ready)
        XCTAssertFalse(writer.signal.hasSound, "Discarded preroll must not light the meter")
        for n in 0..<60 {
            try writer.append(video(n), isAudio: false)
            try writer.append(audio(n), isAudio: true)
            try await Task.sleep(nanoseconds: 33_000_000)
        }
        XCTAssertTrue(writer.ready)
        XCTAssertTrue(writer.signal.hasSound)
        XCTAssertEqual(writer.takePeakLevel(), -8.73, accuracy: 0.02)
        let result: URL = try await withCheckedThrowingContinuation { c in
            writer.finish { c.resume(with: $0) }
        }
        let asset = AVURLAsset(url: result)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let video = try XCTUnwrap(videoTracks.first)
        let audio = try XCTUnwrap(audioTracks.first)
        let formats = try await audio.load(.formatDescriptions)
        let format = try XCTUnwrap(formats.first)
        let stream = try XCTUnwrap(CMAudioFormatDescriptionGetStreamBasicDescription(format)).pointee
        XCTAssertEqual(stream.mFormatID, kAudioFormatLinearPCM)
        XCTAssertEqual(stream.mSampleRate, 48000)
        XCTAssertEqual(stream.mBitsPerChannel, 16)
        XCTAssertEqual(stream.mChannelsPerFrame, 1)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: audio, outputSettings: nil)
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var saved = MicrophoneSignal()
        while let sample = output.copyNextSampleBuffer() { saved.observe(sample) }
        XCTAssertEqual(reader.status, .completed)
        XCTAssertEqual(saved.takePeakLevel(), -8.73, accuracy: 0.02)
        let vr = try await video.load(.timeRange)
        let ar = try await audio.load(.timeRange)
        XCTAssertEqual(vr.start.seconds, ar.start.seconds, accuracy: 0.06)
        XCTAssertEqual(vr.duration.seconds, 2, accuracy: 0.08)
        XCTAssertEqual(ar.duration.seconds, 2, accuracy: 0.08)
        if keep { print("Synthetic clip saved at \(result.path)") }
    }

    func testMicrophoneSwitchesToHostClockWhileRecordingStarts() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pen-\(UUID()).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try ClipWriter(url: url)
        // The failed clips had 2–3 video frames and then a mic timestamp
        // about 1,891,115 seconds ahead. The camera can switch clocks too.
        let shift = CMTime(seconds: 1_891_115.60275, preferredTimescale: 48000)
        for n in 0..<18 {
            let arrival = shift + CMTime(value: Int64(300+n), timescale: 30)
            try writer.append(video(n, shift: n < 4 ? .zero : shift), isAudio: false, received: arrival)
            if n >= 2 {
                try writer.append(audio(n, shift: shift), isAudio: true, received: arrival)
            }
            try await Task.sleep(nanoseconds: 33_000_000)
        }
        XCTAssertTrue(writer.ready)
        let file: URL = try await withCheckedThrowingContinuation { c in
            writer.finish { c.resume(with: $0) }
        }
        let asset = AVURLAsset(url: file)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let videoRange = try await XCTUnwrap(videoTracks.first).load(.timeRange)
        // AVAssetTrack.timeRange includes the empty edit before the mic starts.
        let segments = try await XCTUnwrap(audioTracks.first).load(.segments)
        let audioRange = try XCTUnwrap(segments.first { !$0.isEmpty }).timeMapping.target
        XCTAssertEqual(videoRange.duration.seconds, 0.6, accuracy: 0.04)
        XCTAssertEqual(audioRange.duration.seconds, 16.0/30, accuracy: 0.002)
        XCTAssertEqual(audioRange.start.seconds, 2.0/30, accuracy: 0.002)
        XCTAssertEqual(videoRange.end.seconds, audioRange.end.seconds, accuracy: 0.04)
    }

    func testIndependentClockPreservesIntervalsAcrossCallbackJitter() {
        func seconds(_ t: Double) -> CMTime { CMTime(seconds: t, preferredTimescale: 48000) }
        var clock = ClipTimeline(start: seconds(900), firstArrival: seconds(10_000))
        XCTAssertEqual(clock.align(seconds(0.02), received: seconds(10_000.1)), seconds(900.1))
        XCTAssertEqual(clock.align(seconds(900.3), received: seconds(10_000.4)), seconds(900.3))
        XCTAssertEqual(clock.align(seconds(0.12), received: seconds(10_000.5)), seconds(900.2))
        XCTAssertEqual(clock.align(seconds(0.62), received: seconds(10_000.7)), seconds(900.7))
    }

    func testMissingMicrophoneStillTriggersRealTimeout() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pen-\(UUID()).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try ClipWriter(url: url)
        try writer.append(video(0), isAudio: false, received: .zero)
        let later = CMTime(value: 4, timescale: 1)
        XCTAssertThrowsError(try writer.append(video(1), isAudio: false, received: later)) {
            XCTAssertEqual($0 as? ClipError, .interrupted)
        }
        writer.finish { _ in }
    }

    func testVideoOnlyIsNeverReportedAsSuccess() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pen-\(UUID()).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try ClipWriter(url: url)
        try writer.append(video(0), isAudio: false)
        XCTAssertFalse(writer.ready)
        let done = expectation(description: "Reject silent recording")
        writer.finish { result in
            if case .success = result { XCTFail("Saved a video-only clip") }
            done.fulfill()
        }
        wait(for: [done], timeout: 4)
    }
}
