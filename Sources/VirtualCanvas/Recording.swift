import SwiftUI
import AVFoundation

@MainActor final class Recording: ObservableObject {
    enum State { case idle, permission, starting, recording, saving }
    @Published private(set) var state = State.idle
    @Published private(set) var level: Float = -80
    @Published private(set) var silent = false
    @Published private(set) var activeMicrophone = ""
    @Published private(set) var started = Date()
    @Published private(set) var lastFile: URL?
    @Published var failure: String?
    @Published var denied = false
    @Published var microphoneID = ""
    @Published private(set) var microphones: [AVCaptureDevice] = []
    private var request = 0
    var onFinish: (() -> Void)?
    var busy: Bool { state != .idle }

    func refreshMicrophones() {
        microphones = Camera.microphones()
    }

    func begin(_ camera: Camera) {
        guard !busy else { return }
        failure = nil
        silent = false
        denied = false
        state = .permission
        request += 1
        let current = request
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            DispatchQueue.main.async { [weak self] in
                guard let self, current == self.request, self.state == .permission else { return }
                guard granted else {
                    self.denied = true
                    self.failure = "Allow microphone access in System Settings to record sound. No clip was started."
                    self.state = .idle
                    return
                }
                self.state = .starting
                self.level = -80
                camera.record(microphoneID: self.microphoneID) { [weak self] event in self?.handle(event) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
                    if let self, self.request == current && self.state == .starting { self.end(camera) }
                }
            }
        }
    }

    func end(_ camera: Camera) {
        switch state {
        case .permission:
            request += 1
            state = .idle
            onFinish?()
            onFinish = nil
        case .recording, .starting:
            state = .saving
            camera.finishRecording()
        default: break
        }
    }

    func handle(_ event: ClipEvent) {
        switch event {
        case let .started(microphone):
            guard state == .starting else { return }
            activeMicrophone = microphone
            started = Date()
            state = .recording
        case let .level(db, muted):
            level = db
            silent = muted
        case .saving: state = .saving
        case let .warning(message): failure = message
        case let .finished(result):
            silent = false
            switch result {
            case let .success(url): lastFile = url
            case let .failure(error): failure = error.localizedDescription
            }
            state = .idle
            onFinish?()
            onFinish = nil
        }
    }
}

struct MicrophonePicker: View {
    @ObservedObject var recording: Recording

    var body: some View {
        let automatic = Camera.automaticMicrophone(in: recording.microphones)?.localizedName
        Picker("Mic", selection: $recording.microphoneID) {
            Text(automatic.map { "Auto · " + $0 } ?? "Automatic").tag("")
            ForEach(recording.microphones, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
            if !recording.microphoneID.isEmpty,
               !recording.microphones.contains(where: { $0.uniqueID == recording.microphoneID }) {
                Text("Mic unavailable").tag(recording.microphoneID)
            }
        }
    }
}

struct RecordControl: View {
    @ObservedObject var recording: Recording
    @ObservedObject var session: Session
    var standalone = false

    private func stop() {
        if standalone { session.stop() }
        else { recording.end(session.camera) }
    }

    var body: some View {
        HStack(spacing: 10) {
            switch recording.state {
            case .idle:
                if session.waitingToRecord {
                    Text("Opening camera…")
                    Button("Cancel") { session.stop() }
                } else {
                    if !standalone {
                        Menu {
                            MicrophonePicker(recording: recording).pickerStyle(.inline)
                        } label: {
                            Image(systemName: "mic")
                        }.fixedSize().help("Choose recording microphone")
                    }
                    Button {
                        if standalone && session.preview == nil { session.openRecorder(record: true) }
                        else { recording.begin(session.camera) }
                    } label: {
                        Label(standalone ? "Record clip" : "Record with mic", systemImage: "record.circle")
                    }.buttonStyle(ActionStyle(tint: Color(hex: "C73745")))
                        .disabled(standalone ? session.selection.isEmpty : (!session.running || session.preview == nil))
                        .help("Save camera video and microphone audio to Movies/VirtualCanvas")
                }
            case .permission:
                Text("Waiting for microphone…")
            case .starting:
                Button("Cancel recording") { stop() }
                Text("Starting…")
            case .recording:
                Circle().fill(.red).frame(width: 8, height: 8)
                Text(recording.started, style: .timer).monospacedDigit().frame(width: 58)
                Image(systemName: recording.silent ? "mic.slash.fill" : "mic.fill")
                    .foregroundStyle(recording.silent ? Color.red : Color.graphite)
                    .help(recording.activeMicrophone)
                HStack(spacing: 2) {
                    ForEach(0..<12, id: \.self) { i in
                        Capsule().fill(recording.level > -76 + Float(i)*6 ? Color.green : Color.rule)
                            .frame(width: 3, height: CGFloat(5+i*2))
                    }
                }.accessibilityLabel("Microphone level")
                Button { stop() } label: {
                    Label("Stop & save", systemImage: "stop.fill")
                }.buttonStyle(ActionStyle(tint: Color(hex: "C73745")))
            case .saving:
                ProgressView().controlSize(.small)
                Text("Saving clip…")
            }
        }
        .onAppear { recording.refreshMicrophones() }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)) { _ in
            recording.refreshMicrophones()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)) { _ in
            recording.refreshMicrophones()
        }
    }
}

struct ClipNotice: View {
    @ObservedObject var recording: Recording
    var body: some View {
        if recording.silent || recording.failure != nil || (recording.lastFile != nil && !recording.busy) {
            HStack {
                if recording.silent {
                    Label("\(recording.activeMicrophone) is silent. Check mute or stop and choose another mic.",
                          systemImage: "mic.slash.fill").foregroundStyle(Color.red)
                } else if let message = recording.failure {
                    Text(message).foregroundStyle(Color.red).lineLimit(3)
                    if recording.denied {
                        Button("Microphone settings") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                        }
                    }
                    Button("Dismiss") { recording.failure = nil }
                } else if let file = recording.lastFile {
                    Label(file.lastPathComponent, systemImage: "checkmark.circle.fill")
                    Text("Saved in Movies/VirtualCanvas").foregroundStyle(Color.muted)
                    Spacer()
                    Button("Play clip") { NSWorkspace.shared.open(file) }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24).padding(.vertical, 8).background(.white)
            Divider()
        }
    }
}
