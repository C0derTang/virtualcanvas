import SwiftUI
import AVFoundation
import QuartzCore
import PenCore

@MainActor final class Session: ObservableObject {
    enum Stage { case idle, film, desk, touch, lift, verify, live }
    let paper = Paper()
    let camera = Camera()
    let recording = Recording()
    @Published var stage = Stage.idle
    @Published var choices = [CameraChoice]()
    @Published var selection = ""
    @Published var preview: CGImage?
    @Published var snapshot: Snapshot?
    @Published var corners = [Point]()
    private var touching: TipSample?
    private var downFrame: Snapshot?
    private var upFrame: Snapshot?
    private var deadline: Double?
    private var requested = false
    @Published private(set) var countdown: Int?
    @Published private(set) var anchor: Point?
    @Published private(set) var suggestNewLift = false
    var capturing: Bool { deadline != nil }
    private(set) var profile: PenProfile?
    @Published var threshold = 0.65
    @Published var tip: Point?
    @Published var shadowDetail: ShadowDetail?
    @Published var contactLevel = 0.0
    private var activeWindow = true
    @Published var error: String?
    @Published var permissionDenied = false
    @Published var running = false
    @Published private(set) var automatic = false
    @Published private(set) var shade = 0.0
    @Published private(set) var waitingToRecord = false
    @Published var tracking = false
    @Published var pressed = false
    @Published var gesturesEnabled = true {
        didSet {
            camera.setGestures(gesturesEnabled)
            endNavigation()
        }
    }
    @Published private(set) var gesture: HandNavigation.Mode?
    private var navigation = HandNavigation()
    private var lastGesture = -Double.infinity
    private var lastInk = -Double.infinity
    @Published var fps = 0
    @Published var processing = 0.0
    @Published var frameAge: Double?
    @Published var lead = 16.0
    private var generation = 0
    private var map = DeskMap(DeskMap.standard)!
    private var motion = Motion()
    private var count = 0
    private var totalTime = 0.0
    private var ages = [Double]()
    private var intervalStart = 0.0
    private var lastReceived = 0.0
    var setup: Bool { stage != .idle && stage != .live }

    func setActive(_ active: Bool) {
        activeWindow = active
        if !active {
            endNavigation()
            resetTracking()
            paper.lift(.mouse)
        }
    }

    func stop() {
        generation += 1
        endNavigation()
        lastInk = -.infinity
        automatic = false
        waitingToRecord = false
        recording.end(camera)
        clearPair()
        camera.stop()
        paper.lift(.mouse)
        resetTracking()
        fps = 0
        count = 0
        totalTime = 0
        intervalStart = 0
        processing = 0
        ages.removeAll()
        frameAge = nil
        stage = .idle
        preview = nil
        snapshot = nil
        running = false
        error = nil
        touching = nil
        profile = nil
        permissionDenied = false
    }

    func refreshCameras() {
        let previous = selection
        choices = Camera.choices()
        corners = []
        if choices.contains(where: { $0.id == previous }) {
            selection = previous
        } else {
            selection = choices.first(where: { $0.desk })?.id ?? ""
        }
    }

    func openRecorder(record: Bool) {
        guard !recording.busy, !selection.isEmpty else { return }
        stage = .film
        connect(recordWhenReady: record)
    }

    func beginSetup(film: Bool = false) {
        stop()
        stage = film ? .film : .desk
        refreshCameras()
        if selection.isEmpty {
            error = "Desk View isn’t available. Refresh or select an overhead camera."
        } else { connect() }
    }

    func startLive() {
        guard !recording.busy else { return }
        refreshCameras()
        guard !selection.isEmpty else {
            error = "Select Desk View or an overhead camera."
            return
        }
        connect(live: true)
    }

    func connect(recordWhenReady: Bool = false, live: Bool = false) {
        let film = stage == .film
        stop()
        automatic = live
        stage = live ? .live : (film ? .film : .desk)
        if live { map = DeskMap(DeskMap.standard)! }
        corners = DeskMap.standard
        guard !selection.isEmpty else { return }
        waitingToRecord = recordWhenReady
        let id = generation
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self, self.generation == id else { return }
                guard granted else {
                    self.waitingToRecord = false
                    if live { self.stop() }
                    self.permissionDenied = true
                    self.error = "Allow camera access in System Settings, then retry."
                    return
                }
                self.openCamera(id, live: live)
            }
        }
    }

    private func openCamera(_ id: Int, live: Bool) {
        self.lastReceived = CACurrentMediaTime()
        self.running = true
        self.camera.start(id: self.selection, live: live) { [weak self] event in
            guard let self, self.generation == id else { return }
            switch event {
            case let .frame(frame): self.receive(frame)
            case let .hands(poses, received): self.receiveHands(poses, received: received)
            case let .preview(image, point, detail):
                self.preview = image
                if self.waitingToRecord {
                    self.waitingToRecord = false
                    self.recording.begin(self.camera)
                }
                if self.tracking { self.tip = point }
                if self.stage == .verify && self.tracking { self.shadowDetail = detail }
            case let .error(message): self.failed(message)
            }
        }
    }

    private func failed(_ message: String) {
        let next: Stage = automatic ? .idle : (stage == .film ? .film : .desk)
        stop()
        stage = next
        corners = []
        error = message
    }
    func checkStream() {
        guard running else { return }
        let gap = CACurrentMediaTime() - lastReceived
        if gap > 0.14 && gesture != nil { endNavigation() }
        if gap > 0.14 && tracking { resetTracking() }
        if gap > 6 { failed("No frames received. Check the camera connection and retry.") }
    }

    func moveCorner(_ index: Int, to p: Point) {
        guard stage == .desk, corners.indices.contains(index), p.onPage else { return }
        var proposed = corners
        proposed[index] = p
        if DeskMap(proposed) != nil { corners = proposed }
    }

    func select(_ p: Point) {
        guard p.onPage else { return }
        error = nil
        if stage == .desk {
            if corners.count == 4 { corners = [] }
            corners.append(p)
            if corners.count == 4 && DeskMap(corners) == nil {
                corners = []
                error = "Choose four corners clockwise from the top left."
            }
            return
        }
        guard stage == .touch || stage == .lift, let snapshot else { return }
        guard map.project(p) != nil else {
            error = "Click the tip inside the outlined area."
            return
        }
        guard let sample = snapshot.sample(at: p) else {
            if stage == .lift {
                suggestNewLift = true
                return
            }
            error = "No clear tip here. Click where the pen ends, or try a plain sheet of paper."
            return
        }
        if stage == .touch {
            guard let upFrame else { return }
            touching = sample
            anchor = p
            matchLift(upFrame)
        } else {
            accept(sample, automatic: false)
        }
    }

    private func matchLift(_ photo: Snapshot) {
        guard let touching else { return }
        snapshot = photo
        stage = .lift
        if let match = photo.withFrame({ touching.locate(in: $0) }),
           map.project(match) != nil, let lifted = photo.sample(at: match) {
            accept(lifted, automatic: true)
        }
    }

    private func accept(_ lifted: TipSample, automatic: Bool) {
        guard let touching else { return }
        do {
            let candidate = try PenProfile(touching: touching, lifted: lifted)
            profile = candidate
            camera.setProfile(candidate)
            stage = .verify
            clearPair()
        } catch CalibrationError.resolutionChanged {
            self.error = CalibrationError.resolutionChanged.localizedDescription
        } catch {
            // An uncertain match is a normal part of marking a photo.
            suggestNewLift = !automatic
        }
    }
    func useCorners() {
        guard let next = DeskMap(corners) else { return }
        map = next
        restartPen()
    }
    private func clearPair() {
        deadline = nil
        countdown = nil
        requested = false
        downFrame = nil
        upFrame = nil
        snapshot = nil
        touching = nil
        anchor = nil
        suggestNewLift = false
        error = nil
    }
    func restartPen() {
        camera.setProfile(nil)
        resetTracking()
        clearPair()
        stage = .touch
        profile = nil
        threshold = 0.65
    }
    func startPair(now: Double = CACurrentMediaTime()) {
        clearPair()
        stage = .touch
        deadline = now + 3
        countdown = 3
    }
    func retakeLift(now: Double = CACurrentMediaTime()) {
        guard stage == .lift, touching != nil, !capturing else { return }
        error = nil
        suggestNewLift = false
        snapshot = nil
        deadline = now + 3
        countdown = 3
    }
    func cancelCountdown() {
        guard touching != nil, let upFrame else { restartPen(); return }
        deadline = nil
        countdown = nil
        requested = false
        snapshot = upFrame
    }
    func correctTouch() {
        guard let downFrame else { return }
        snapshot = downFrame
        stage = .touch
        error = nil
        anchor = nil
        touching = nil
        suggestNewLift = false
    }
    func backToDesk() {
        clearPair()
        corners = corners.count == 4 ? corners : DeskMap.standard
        stage = .desk
    }

    private func capturePair(_ frame: CameraFrame) {
        guard let deadline else { return }
        if requested, let photo = frame.snapshot, frame.received >= deadline {
            requested = false
            if stage == .touch {
                downFrame = photo
                stage = .lift
                self.deadline = frame.received + 3
                countdown = 3
            } else {
                upFrame = photo
                self.deadline = nil
                countdown = nil
                if touching == nil { correctTouch() } else { matchLift(photo) }
            }
        } else if frame.received >= deadline && !requested {
            requested = true
            camera.requestSnapshot()
        } else if frame.received > deadline + 2 {
            cancelCountdown()
            error = "Capture timed out. Try again."
        } else {
            let seconds = max(1, Int(ceil(deadline-frame.received)))
            if countdown != seconds { countdown = seconds }
        }
    }
    func startDrawing() {
        guard stage == .verify else { return }
        camera.setDetailedPreview(false)
        resetTracking()
        stage = .live
    }
    func checkContact() {
        guard stage == .live else { return }
        camera.setDetailedPreview(true)
        endNavigation()
        resetTracking()
        stage = .verify
    }

    private func endNavigation() {
        navigation = HandNavigation()
        lastGesture = -.infinity
        if gesture != nil {
            gesture = nil
            paper.showHand(nil)
        }
    }

    func receiveHands(_ poses: [HandPose], received: Double) {
        guard activeWindow, stage == .live, gesturesEnabled,
              CACurrentMediaTime() - received < 0.12 else { return }
        // A hand gripping the pen cannot take over a stroke, even if the
        // asynchronous pose estimate arrives just after the pen lifts.
        guard !pressed, received - lastInk > 0.10, !paper.mouseDown else {
            endNavigation()
            return
        }
        let next = navigation.update(poses, at: received, map: map, view: paper.viewport)
        guard let mode = navigation.mode else {
            if gesture != nil, received - lastGesture > 0.10 { endNavigation() }
            return
        }
        lastGesture = received
        if gesture != mode {
            resetTracking()
            gesture = mode
        }
        paper.navigate(to: next)
        paper.showHand(navigation.pointer)
    }

    private func resetTracking() {
        motion = Motion()
        if tracking { tracking = false }
        if pressed { pressed = false }
        if tip != nil { tip = nil }
        if shadowDetail != nil { shadowDetail = nil }
        if contactLevel != 0 { contactLevel = 0 }
        if shade != 0 { shade = 0 }
        paper.hover(nil)
        paper.lift(.camera)
    }
    func receive(_ frame: CameraFrame) {
        lastReceived = frame.received
        if stage == .touch || stage == .lift { capturePair(frame) }
        guard stage == .live || stage == .verify else { return }
        if intervalStart == 0 {
            intervalStart = frame.received
        } else {
            if let hostTime = frame.hostTime {
                let age = (CMClockGetTime(CMClockGetHostTimeClock()).seconds - hostTime) * 1000
                if (0...5000).contains(age) { ages.append(age) }
            }
            totalTime += frame.elapsed
            count += 1
        }
        let interval = frame.received - intervalStart
        if interval >= 1 {
            fps = Int((Double(count) / interval).rounded())
            processing = totalTime / Double(count)
            frameAge = ages.isEmpty ? nil : ages.sorted()[ages.count/2]
            ages.removeAll(keepingCapacity: true)
            intervalStart = frame.received
            totalTime = 0
            count = 0
        }
        if gesture != nil {
            if frame.received - lastGesture < 0.14 { return }
            endNavigation()
        }
        guard activeWindow, CACurrentMediaTime() - frame.received < 0.09,
              let reading = frame.reading, let mapped = map.project(reading.position) else {
            resetTracking()
            return
        }
        // Separate thresholds keep small shadow fluctuations from toggling ink.
        let wasDown = pressed && reading.continuous
        let down = reading.isTouching(previouslyDown: pressed, threshold: threshold)
        if !down || !wasDown { paper.lift(.camera) }
        if down {
            lastInk = frame.received
            navigation = HandNavigation()
        }
        if down != pressed { pressed = down }
        if !tracking { tracking = true }
        if stage == .verify {
            contactLevel = reading.contact
            return
        }
        if let live = frame.live {
            shade = live.shade
            if down && !wasDown {
                for initial in live.initialPoints {
                    if let point = map.project(initial) {
                        paper.plot(point * Motion.paper, from: .camera)
                    } else {
                        paper.lift(.camera)
                    }
                }
            }
        }
        motion.push(mapped, time: frame.time, continuous: reading.continuous && (!down || wasDown),
                    lead: lead / 1000)
        paper.hover(motion.preview)
        if down, let p = motion.ink { paper.plot(p, from: .camera) }
    }
}
