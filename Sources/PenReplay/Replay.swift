import Foundation
import AVFoundation
import PenCore

private struct ReplayError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Decode in presentation order. The borrowed Frame never leaves the pixel buffer lock.
private func read(_ asset: AVAsset, _ track: AVAssetTrack,
                  _ process: (Frame, Double) throws -> Bool) throws {
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
    ])
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else { throw ReplayError("Unsupported video format.") }
    reader.add(output)
    guard reader.startReading() else { throw reader.error ?? ReplayError("Unable to read video.") }
    defer { if reader.status == .reading { reader.cancelReading() } }
    while let sample = output.copyNextSampleBuffer() {
        guard let image = CMSampleBufferGetImageBuffer(sample),
              CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess else { continue }
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(image) else { continue }
        let frame = Frame(width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image),
                          stride: CVPixelBufferGetBytesPerRow(image), bytes: base.assumingMemoryBound(to: UInt8.self))
        if try !process(frame, CMSampleBufferGetPresentationTimeStamp(sample).seconds) { return }
    }
    if let error = reader.error { throw error }
}

@main struct PenReplay {
    static func main() async {
        do { try await run() } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }

    static func run() async throws {
        let args = CommandLine.arguments
        if args.count == 2 {
            try await replayLive(URL(fileURLWithPath: args[1]))
            return
        }
        let numbers = args.dropFirst(2).compactMap { Double($0) }
        guard (args.count == 6 || args.count == 8), numbers.count == args.count-2,
              numbers.allSatisfy({ $0.isFinite }), numbers[0] >= 0, numbers[1] > numbers[0] else {
            throw ReplayError("Usage: PenReplay file.mov [downSeconds upSeconds downX downY [upX upY]]")
        }
        let point = Point(numbers[2], numbers[3])
        let asset = AVURLAsset(url: URL(fileURLWithPath: args[1]))
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw ReplayError("No video track.")
        }
        var down: TipSample?, profile: PenProfile?
        try read(asset, track) { frame, time in
            if down == nil && time >= numbers[0] {
                down = TipSample(frame, at: point)
                guard down != nil else { throw ReplayError("No clear nib at the down point.") }
            }
            if let down, time >= numbers[1] {
                let position = numbers.count == 6 ? Point(numbers[4], numbers[5]) : down.locate(in: frame)
                guard let position, let lifted = TipSample(frame, at: position) else {
                    throw ReplayError("Lifted tip not found. Supply upX and upY.")
                }
                profile = try PenProfile(touching: down, lifted: lifted)
                return false
            }
            return true
        }
        guard let profile else { throw ReplayError("Calibration times exceed clip duration.") }
        let tracker = Tracker()
        var pressed = false
        print("seconds,x,y,contact,gap_px,state")
        try read(asset, track) { frame, time in
            if let result = tracker.track(frame, profile: profile, time: time) {
                pressed = result.isTouching(previouslyDown: pressed, threshold: 0.65)
                let gap = result.gap.map { String($0.pixels) } ?? ""
                print("\(time),\(result.position.x),\(result.position.y),\(result.contact),\(gap),\(pressed ? "down" : "up")")
            } else {
                pressed = false
                print("\(time),,,,,lost")
            }
            return true
        }
    }
}

private func replayLive(_ url: URL) async throws {
    let asset = AVURLAsset(url: url)
    guard let video = try await asset.loadTracks(withMediaType: .video).first else {
        throw ReplayError("Automatic replay needs a video track.")
    }
    let pen = LivePen()
    var times = [Double]()
    var writing = false
    print("seconds,x,y,state,shade,initial")
    try read(asset, video) { frame, time in
        let start = DispatchTime.now().uptimeNanoseconds
        let result = pen.track(frame, time: time)
        times.append(Double(DispatchTime.now().uptimeNanoseconds-start)/1e6)
        guard let result else {
            writing = false
            print("\(time),,,lost,,")
            return true
        }
        let p = result.reading.position * Point(Double(frame.width),Double(frame.height))
        let continued = writing && result.reading.continuous
        writing = result.reading.contact > 0
        let state = writing ? (continued ? "down" : "start") : "up"
        let points = result.initialPoints.map { "\(Int($0.x*Double(frame.width))) \(Int($0.y*Double(frame.height)))" }
        print("\(time),\(Int(p.x)),\(Int(p.y)),\(state),\(result.shade),\(points.joined(separator: "|"))")
        return true
    }
    if !times.isEmpty {
        times.sort()
        let summary = String(format: "%d frames. Detector only, median %.2f ms, p95 %.2f ms\n",
                             times.count, times[times.count/2], times[times.count*95/100])
        FileHandle.standardError.write(Data(summary.utf8))
    }
}
