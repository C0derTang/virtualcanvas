import XCTest
import AVFoundation
@testable import VirtualCanvas

final class ClipTests: XCTestCase {
    private func video(_ n: Int) throws -> CMSampleBuffer {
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
                                       presentationTimeStamp: CMTime(value: Int64(n+300),timescale: 30),
                                       decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: image,
            formatDescription: try XCTUnwrap(format), sampleTiming: &time, sampleBufferOut: &sample),noErr)
        return try XCTUnwrap(sample)
    }

    private func audio(_ n: Int) throws -> CMSampleBuffer {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48000,
                                                channels: 1, interleaved: true))
        let tone = (0..<1600).map { i in Int16(12000 * sin(Double(i) * Double.pi / 40)) }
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
                                       presentationTimeStamp: CMTime(value: Int64(n+300),timescale: 30),
                                       decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        var byteCount = 2
        XCTAssertEqual(CMSampleBufferCreateReady(allocator: nil, dataBuffer: data,
            formatDescription: format.formatDescription, sampleCount: 1600, sampleTimingEntryCount: 1,
            sampleTimingArray: &time, sampleSizeEntryCount: 1, sampleSizeArray: &byteCount,
            sampleBufferOut: &sample), noErr)
        return try XCTUnwrap(sample)
    }

    func testMovieHasSynchronizedAudioAndVideo() async throws {
        let keep = ProcessInfo.processInfo.environment["VIRTUALCANVAS_KEEP_TEST_CLIP"] == "1"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pen-\(UUID()).mov")
        defer { if !keep { try? FileManager.default.removeItem(at: url) } }
        let writer = try ClipWriter(url: url)
        try writer.append(audio(-1), isAudio: true)
        XCTAssertFalse(writer.ready)
        for n in 0..<60 {
            try writer.append(video(n), isAudio: false)
            try writer.append(audio(n), isAudio: true)
            try await Task.sleep(nanoseconds: 33_000_000)
        }
        XCTAssertTrue(writer.ready)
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
        let vr = try await video.load(.timeRange)
        let ar = try await audio.load(.timeRange)
        XCTAssertEqual(vr.start.seconds, ar.start.seconds, accuracy: 0.06)
        XCTAssertEqual(vr.duration.seconds, 2, accuracy: 0.08)
        XCTAssertEqual(ar.duration.seconds, 2, accuracy: 0.08)
        if keep { print("Synthetic clip saved at \(result.path)") }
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
