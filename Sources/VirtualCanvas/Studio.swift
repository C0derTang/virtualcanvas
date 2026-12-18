import SwiftUI
import Combine
import PenCore

extension Color {
    init(hex: String) {
        let v = Int(hex, radix: 16) ?? 0
        self.init(red: Double(v >> 16)/255, green: Double((v >> 8) & 255)/255, blue: Double(v & 255)/255)
    }
    static let graphite = Color(hex: "24252B")
    static let muted = Color(hex: "676A76")
    static let iris = Color(hex: "5347DE")
    static let surface = Color(hex: "F1F1F4")
    static let rule = Color(hex: "E4E4EA")
}

struct ActionStyle: ButtonStyle {
    var tint: Color = .iris
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 16).frame(height: 36)
            .foregroundStyle(.white)
            .background(tint, in: RoundedRectangle(cornerRadius: 10))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

struct Tool: View {
    let icon: String
    let title: String
    var selected = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .medium))
                .frame(width: 32, height: 32)
                .foregroundStyle(selected ? Color.iris : Color.graphite)
                .background(selected ? Color.iris.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(title).accessibilityLabel(title)
    }
}

struct Studio: View {
    @ObservedObject var session: Session
    let showRecorder: () -> Void
    private let timer = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "signature").font(.system(size: 18, weight: .bold))
                    .frame(width: 34, height: 34).foregroundStyle(.white)
                    .background(Color.iris, in: RoundedRectangle(cornerRadius: 10))
                Text("VirtualCanvas").font(.system(size: 18, weight: .bold)).tracking(-0.6)
                if session.stage == .idle || (session.stage == .live && session.automatic) {
                    Label("Camera-only tracking", systemImage: "video")
                        .font(.caption.weight(.medium)).foregroundStyle(Color.iris)
                        .help("Drawing uses the camera. The microphone is only used when recording a clip.")
                }
                Spacer()
                if session.stage != .idle {
                    RecordControl(recording: session.recording, session: session)
                    Divider().frame(height: 24).padding(.horizontal, 6)
                }
                if session.setup {
                    Button(session.stage == .film ? "Close camera" : "Cancel setup") { session.stop() }.keyboardShortcut(.cancelAction)
                } else {
                    HistoryBar(paper: session.paper)
                }
            }.padding(.horizontal, 24).frame(height: 66).background(.white)
            Divider()
            ClipNotice(recording: session.recording)
            if session.setup {
                Calibration(session: session)
            } else {
                HStack(spacing: 0) {
                    Workspace(paper: session.paper, live: session.stage == .live,
                              pressed: session.pressed, gesture: session.gesture)
                    Divider()
                    Sidebar(session: session, recording: session.recording, showRecorder: showRecorder)
                }
            }
        }
        .frame(minWidth: 980, minHeight: 660)
        .background(Color.surface).foregroundStyle(Color.graphite).tint(.iris)
        .preferredColorScheme(.light)
        .onAppear {
            session.setActive(NSApp.isActive)
            if session.stage == .idle { session.refreshCameras() }
        }
        .onDisappear { session.stop() }
        .onReceive(timer) { _ in session.checkStream() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            session.setActive(false)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            session.setActive((note.object as? NSWindow) === NSApp.mainWindow)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            session.setActive(NSApp.mainWindow == NSApp.keyWindow)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            session.setActive(false)
        }
    }
}

private struct HistoryBar: View {
    @ObservedObject var paper: Paper
    var body: some View {
        HStack(spacing: 6) {
            Tool(icon: "arrow.uturn.backward", title: "Undo (⌘Z)") { paper.undo() }
                .keyboardShortcut("z").disabled(!paper.canUndo)
            Tool(icon: "arrow.uturn.forward", title: "Redo (⇧⌘Z)") { paper.redo() }
                .keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!paper.canRedo)
            Divider().frame(height: 22).padding(.horizontal, 6)
            Tool(icon: "trash", title: "Clear canvas (undoable)") { paper.clear() }.disabled(!paper.hasInk)
            Button { paper.export() } label: {
                Label("Export PNG", systemImage: "square.and.arrow.up")
            }.buttonStyle(ActionStyle(tint: .graphite)).keyboardShortcut("s").padding(.leading, 10)
        }
    }
}

private struct Workspace: View {
    @ObservedObject var paper: Paper
    let live: Bool
    let pressed: Bool
    let gesture: HandNavigation.Mode?

    private var status: String {
        if gesture == .pan { return "Panning with index finger" }
        if gesture == .zoom { return "Pinch or spread to zoom" }
        if !live { return "Drag to draw · Scroll to pan · Pinch to zoom" }
        return pressed ? "Lift the pen to finish the stroke" : "Touch the desk to draw"
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 16)
            HStack(spacing: 6) {
                Tool(icon: "pencil.tip", title: "Pen", selected: !paper.erasing) { paper.erasing = false }
                Tool(icon: "eraser", title: "Eraser", selected: paper.erasing) { paper.erasing = true }
                Divider().frame(height: 22).padding(.horizontal, 7)
                ForEach(Paper.colors.indices, id: \.self) { i in
                    let ink = Color(hex: Paper.colors[i])
                    Button {
                        paper.color = i
                        paper.erasing = false
                    } label: {
                        Circle().fill(ink).frame(width: 19, height: 19)
                            .padding(3).overlay(Circle().stroke(paper.color == i && !paper.erasing ? ink : .clear, lineWidth: 1.5))
                    }.buttonStyle(.plain).accessibilityLabel(["Black", "Blue", "Teal", "Orange", "Purple"][i])
                }
                Divider().frame(height: 22).padding(.horizontal, 7)
                Circle().frame(width: paper.width, height: paper.width).frame(width: 16)
                Slider(value: $paper.width, in: 1...16, step: 1).frame(width: 82)
                    .controlSize(.small).accessibilityLabel("Stroke width")
                Text("\(Int(paper.width)) pt").font(.system(size: 12).monospacedDigit()).frame(width: 36)
            }
            .padding(9).background(.white, in: RoundedRectangle(cornerRadius: 15))
            .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
            .padding(.bottom, 24)
            DrawingArea(paper: paper)
                .aspectRatio(1.6, contentMode: .fit)
                .background(.white)
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .shadow(color: .black.opacity(0.09), radius: 8, y: 3)
                .accessibilityLabel("Drawing canvas")
            HStack {
                Label(status, systemImage: gesture != nil ? "hand.point.up.left" : (live ? "pencil.tip" : "cursorarrow"))
                    .foregroundStyle(gesture != nil ? Color.iris : .muted)
                Spacer()
                HStack(spacing: 2) {
                    Tool(icon: "minus", title: "Zoom out") { paper.zoom(by: 0.8) }
                        .keyboardShortcut("-")
                    Button { paper.navigate(to: Viewport()) } label: {
                        Text(paper.viewport.scale, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit().frame(minWidth: 48)
                    }.buttonStyle(.plain).help("Return to the origin at 100% (⌘0)").keyboardShortcut("0")
                    Tool(icon: "plus", title: "Zoom in") { paper.zoom(by: 1.25) }
                        .keyboardShortcut("=")
                    Divider().frame(height: 16).padding(.horizontal, 5)
                    Button { paper.fit() } label: {
                        Label("Fit", systemImage: "arrow.up.left.and.arrow.down.right")
                    }.buttonStyle(.plain).help("Fit all ink in view (⌘1)").keyboardShortcut("1")
                        .padding(.trailing, 9)
                }.background(.white, in: RoundedRectangle(cornerRadius: 9))
                Spacer()
                Button {
                    paper.grid.toggle()
                } label: {
                    Label(paper.grid ? "Hide grid" : "Show grid", systemImage: "circle.grid.3x3")
                }.buttonStyle(.plain)
            }.font(.system(size: 12, weight: .medium)).foregroundStyle(Color.muted).padding(.top, 10)
            Spacer(minLength: 16)
        }.padding(.horizontal, 32).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct Sidebar: View {
    @ObservedObject var session: Session
    @ObservedObject var recording: Recording
    let showRecorder: () -> Void

    var body: some View {
        ScrollView {
            controls
        }.frame(width: 282).background(.white)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: session.stage == .live ? 12 : 14) {
            HStack {
                Text("Desk View").font(.system(size: 18, weight: .semibold))
                Spacer()
                Circle().fill(session.running ? Color.green : Color.gray.opacity(0.55)).frame(width: 7, height: 7)
                Text(session.running ? "Live" : "Off").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.muted)
            }
            if session.stage == .live {
                if let preview = session.preview {
                    CameraImage(image: preview, corners: session.corners, tip: session.tip)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                if let gesture = session.gesture {
                    Label(gesture == .pan ? "Panning" : "Zooming",
                          systemImage: gesture == .pan ? "hand.point.up.left" : "plus.magnifyingglass")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.iris)
                } else {
                    Label(session.tracking ? (session.pressed ? "Drawing" : "Hovering") : "Looking for pen",
                          systemImage: session.tracking ? "checkmark.circle.fill" : "scope")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(session.tracking ? Color(hex: "00775E") : .muted)
                }
                if session.automatic {
                    metric("Tip shadow", "\(Int(100*session.shade))%")
                    Text("Write inside the outline. Lift the tip clear of its shadow between strokes.").guide()
                    Button("Stop camera") { session.stop() }
                        .frame(maxWidth: .infinity)
                } else {
                    Text("Ink starts when the nib touches down. Lift it between strokes.").guide()
                }
                Divider()
                Toggle("Hand gestures", isOn: $session.gesturesEnabled)
                    .toggleStyle(.switch).controlSize(.small).fontWeight(.medium)
                if session.gesturesEnabled {
                    Text("Lift the pen. Point with just your index finger to pan. Pinch or spread your thumb and index finger to zoom. Relax your hand to stop.").guide()
                }
                Divider()
                HStack {
                    metric("Rate", session.fps == 0 ? "—" : "\(session.fps) fps")
                    Spacer()
                    metric("Frame age", session.frameAge.map { String(format: "%.0f ms", $0) } ?? "—")
                        .help("Median time from the frame timestamp to UI receipt, including detection. Excludes display time.")
                    Spacer()
                    metric("Detection", session.fps == 0 ? "—" : String(format: "%.2f ms", session.processing))
                }
                Divider()
                HStack {
                    Text("Preview lead").fontWeight(.medium)
                    Spacer()
                    Text("\(Int(session.lead)) ms").monospacedDigit().foregroundStyle(Color.muted)
                }
                Slider(value: $session.lead, in: 0...30, step: 1).accessibilityLabel("Preview lead")
                Text("Predicts the cursor’s next position. Saved ink uses measured points.").guide()
                Spacer(minLength: 4)
                if !session.automatic {
                    HStack {
                        Button("Check contact") { session.checkContact() }
                        Button("Desk setup") { session.beginSetup() }
                    }.frame(maxWidth: .infinity)
                    Button("Stop camera") { session.stop() }.buttonStyle(.plain).frame(maxWidth: .infinity)
                }
            } else {
                PenIllustration().frame(height: 112)
                Text("Draw on your desk").font(.system(size: 19, weight: .semibold))
                Text("Point the pen away from you on a light surface. Use a side light so the tip casts a shadow.").guide()
                Picker("Camera", selection: $session.selection) {
                    if session.selection.isEmpty { Text("Choose camera").tag("") }
                    ForEach(session.choices) { Text($0.name).tag($0.id) }
                }
                if let message = session.error {
                    Text(message).guide()
                    if session.permissionDenied {
                        Button("Privacy settings") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
                        }
                    }
                }
                Button { session.startLive() } label: {
                    Label("Start drawing", systemImage: "pencil.tip").frame(maxWidth: .infinity)
                }.buttonStyle(ActionStyle()).disabled(recording.busy || session.selection.isEmpty)
                Text("Drawing uses only the camera. The microphone turns on only when you record a clip.").guide()
                HStack {
                    Button("Refresh inputs") {
                        session.refreshCameras()

                    }
                    Spacer()
                    Button("Manual setup") { session.beginSetup() }
                }.font(.caption).buttonStyle(.plain).foregroundStyle(Color.iris)
                Divider()
                Button(action: showRecorder) {
                    Label("Pen Recorder", systemImage: "record.circle")
                        .fontWeight(.semibold).frame(maxWidth: .infinity)
                }.buttonStyle(.plain).foregroundStyle(Color(hex: "BD3042")).disabled(recording.busy)
            }
        }.padding(23).frame(maxWidth: .infinity, alignment: .topLeading)
    }
    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.caption).foregroundStyle(Color.muted)
            Text(value).font(.system(size: 14, weight: .semibold).monospacedDigit())
        }
    }
}

extension Text {
    func guide() -> some View {
        self.font(.system(size: 13)).foregroundStyle(Color.muted).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
    }
}

private struct PenIllustration: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.scaleBy(x: size.width/236, y: size.height/158)
            for x in stride(from: 13, to: 236, by: 15) {
                for y in stride(from: 11, to: 158, by: 15) {
                    ctx.fill(Path(ellipseIn: CGRect(x: CGFloat(x), y: CGFloat(y), width: 1.6, height: 1.6)),
                             with: .color(.iris.opacity(0.20)))
                }
            }
            var flourish = Path()
            flourish.move(to: CGPoint(x: 30, y: 103))
            flourish.addCurve(to: CGPoint(x: 88, y: 74), control1: CGPoint(x: 46, y: 123), control2: CGPoint(x: 99, y: 47))
            flourish.addCurve(to: CGPoint(x: 107, y: 104), control1: CGPoint(x: 74, y: 116), control2: CGPoint(x: 35, y: 151))
            ctx.stroke(flourish, with: .color(.iris), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
            ctx.translateBy(x: 107, y: 104)
            ctx.fill(Path(ellipseIn: CGRect(x: -11, y: -11, width: 22, height: 22)), with: .color(.iris.opacity(0.12)))
            ctx.rotate(by: .degrees(-41))
            var nib = Path()
            nib.move(to: .zero)
            nib.addLine(to: CGPoint(x: 19, y: -7))
            nib.addLine(to: CGPoint(x: 19, y: 7))
            nib.closeSubpath()
            ctx.fill(nib, with: .color(.graphite))
            ctx.fill(Path(roundedRect: CGRect(x: 15, y: -8, width: 105, height: 16), cornerRadius: 6),
                     with: .linearGradient(Gradient(colors: [Color(hex: "545569"), .graphite]), startPoint: CGPoint(x: 0, y: -8), endPoint: CGPoint(x: 0, y: 8)))
            ctx.fill(Path(roundedRect: CGRect(x: 15, y: -8, width: 8, height: 16), cornerRadius: 3), with: .color(Color(hex: "797B8A")))
            ctx.fill(Path(roundedRect: CGRect(x: 80, y: -6, width: 34, height: 3), cornerRadius: 1.5), with: .color(.white.opacity(0.55)))
        }.background(Color(hex: "F0EFFF"), in: RoundedRectangle(cornerRadius: 12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
