import AVFoundation
import Combine
import SwiftUI

struct ClipRecorder: View {
    @ObservedObject var session: Session
    @ObservedObject var recording: Recording
    let showCanvas: () -> Void
    @State private var microphones: [AVCaptureDevice] = []
    private let timer = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()

    private var busy: Bool { session.waitingToRecord || recording.busy }

    private func refresh() {
        session.stop()
        session.refreshCameras()
        microphones = Camera.microphones()
        if !microphones.contains(where: { $0.uniqueID == recording.microphoneID }) {
            recording.microphoneID = ""
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "waveform").font(.title3.bold()).foregroundStyle(.white)
                    .frame(width: 34, height: 34).background(Color.iris, in: RoundedRectangle(cornerRadius: 10))
                Text("Pen Recorder").font(.system(size: 18, weight: .bold))
                Spacer()
                Button("Drawing canvas", action: showCanvas).disabled(busy)
                Button {
                    do {
                        let directory = try ClipWriter.directory()
                        NSWorkspace.shared.open(directory)
                    } catch { recording.failure = error.localizedDescription }
                } label: { Label("Clips", systemImage: "folder") }
            }.padding(.horizontal, 24).frame(height: 64)
            Divider()
            ClipNotice(recording: recording)
            ZStack {
                Color.graphite
                if let message = session.error {
                    VStack(spacing: 14) {
                        Text(message)
                        if session.permissionDenied {
                            Button("Camera settings") {
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
                            }
                        }
                    }.padding().foregroundStyle(.white).multilineTextAlignment(.center)
                } else if let image = session.preview {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                        .accessibilityLabel("Live camera preview")
                } else if session.running || session.waitingToRecord {
                    ProgressView("Opening camera…").colorScheme(.dark)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "pencil.and.scribble").font(.system(size: 38))
                        Text(session.selection.isEmpty ? "Choose a camera below" : "Ready to record")
                            .font(.title2.bold())
                        Text("Start with two quiet seconds. Alternate writing and hovering.\nKeep the tip in frame and let the pen make the sound.")
                            .multilineTextAlignment(.center).lineSpacing(4).foregroundStyle(.white.opacity(0.78))
                    }.foregroundStyle(.white)
                }
            }
            HStack(spacing: 14) {
                Picker("Camera", selection: Binding(get: { session.selection }, set: { id in
                    let reopen = session.running
                    session.stop()
                    session.selection = id
                    if reopen { session.openRecorder(record: false) }
                })) {
                    if session.selection.isEmpty { Text("Choose a camera").tag("") }
                    ForEach(session.choices) { Text($0.name).tag($0.id) }
                }
                Picker("Mic", selection: $recording.microphoneID) {
                    Text("System default").tag("")
                    ForEach(microphones, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
                }
                Tool(icon: "arrow.clockwise", title: "Refresh cameras and microphones", action: refresh)
            }.disabled(busy).padding(.horizontal, 24).padding(.vertical, 10)
            Divider()
            HStack(spacing: 14) {
                if !busy {
                    Button(session.running ? "Close preview" : "Preview") {
                        if session.running { session.stop() } else { session.openRecorder(record: false) }
                    }.disabled(session.selection.isEmpty)
                }
                Text("48 kHz mono · MOV").font(.callout).foregroundStyle(Color.muted)
                Spacer()
                RecordControl(recording: recording, session: session, standalone: true)
            }.padding(.horizontal, 24).frame(height: 68)
        }
        .frame(minWidth: 740, minHeight: 500)
        .background(.white).foregroundStyle(Color.graphite).tint(.iris).preferredColorScheme(.light)
        .onAppear { refresh() }
        .onReceive(timer) { _ in session.checkStream() }
        .onDisappear { session.stop() }
    }
}
