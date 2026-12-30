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

    @State private var showDesk = false

    var body: some View {
        VStack(spacing: 0) {
            if session.setup {
                HStack {
                    Text("VirtualCanvas").font(.headline)
                    Spacer()
                    RecordControl(recording: session.recording, session: session)
                    Button(session.stage == .film ? "Close camera" : "Cancel setup") { session.stop() }
                        .keyboardShortcut(.cancelAction)
                }.padding(.horizontal, 20).frame(height: 52).background(.white)
            } else {
                CanvasBar(session: session, paper: session.paper, showDesk: $showDesk)
            }
            ClipNotice(recording: session.recording)
            if session.setup {
                Calibration(session: session)
            } else {
                HStack(spacing: 0) {
                    Workspace(paper: session.paper, live: session.stage == .live,
                              pressed: session.pressed, gesture: session.gesture, palette: session.palette)
                    if showDesk {
                        Sidebar(session: session, showRecorder: showRecorder)
                    }
                }
            }
        }
        .onChange(of: session.error) { _, error in
            if error != nil { showDesk = true }
        }
        .onChange(of: session.stage) { _, stage in
            if stage == .live { showDesk = false }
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

private struct CanvasBar: View {
    @ObservedObject var session: Session
    @ObservedObject var paper: Paper
    @Binding var showDesk: Bool

    var body: some View {
        HStack(spacing: 8) {
            if session.stage == .idle {
                Image(systemName: "signature").font(.title2.bold()).foregroundStyle(Color.iris)
                Text("VirtualCanvas").font(.headline)
                Spacer(minLength: 4)
            }
            StrokeControls(paper: paper)
            Spacer(minLength: 4)
            HStack(spacing: 1) {
                Tool(icon: "minus", title: "Zoom out") { paper.zoom(by: 0.8) }.keyboardShortcut("-")
                Button { paper.navigate(to: Viewport()) } label: {
                    Text(paper.viewport.scale, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit().frame(minWidth: 46)
                }.buttonStyle(.plain).help("Return to the origin at 100% (⌘0)").keyboardShortcut("0")
                Tool(icon: "plus", title: "Zoom in") { paper.zoom(by: 1.25) }.keyboardShortcut("=")
                Tool(icon: "arrow.up.left.and.arrow.down.right", title: "Fit all ink (⌘1)") { paper.fit() }
                    .keyboardShortcut("1")
                Tool(icon: "circle.grid.3x3", title: paper.grid ? "Hide grid" : "Show grid",
                     selected: paper.grid) { paper.grid.toggle() }
            }
            Spacer(minLength: 4)
            if session.stage == .live {
                RecordControl(recording: session.recording, session: session)
                Button("Stop camera") { session.stop() }
            } else {
                Button {
                    if session.selection.isEmpty { showDesk = true }
                    else { session.startLive() }
                } label: {
                    Label("Start drawing", systemImage: "video")
                }.buttonStyle(ActionStyle()).disabled(session.recording.busy)
            }
            Tool(icon: "slider.horizontal.3", title: "Desk View settings", selected: showDesk) {
                showDesk.toggle()
            }
            Tool(icon: "square.and.arrow.up", title: "Export PNG (⌘S)") { paper.export() }
                .keyboardShortcut("s")
        }
        .padding(.horizontal, 16).frame(height: 50)
        .background(Color(hex: "FAFAFC"))
    }
}

private struct ToolRail: View {
    @ObservedObject var paper: Paper
    let focus: PaletteItem?

    var body: some View {
        GeometryReader { geo in
            let height = geo.size.height / Double(PaletteItem.rows.count)
            VStack(spacing: 0) {
                ForEach(PaletteItem.rows.indices, id: \.self) { index in
                    let row = PaletteItem.rows[index]
                    HStack(spacing: 0) {
                        ForEach(row.indices, id: \.self) { column in
                            cell(row[column], width: geo.size.width / Double(row.count), height: height)
                        }
                    }
                    .overlay(alignment: .top) {
                        if row.first == .undo || row.first == .color(4) || row.first == .picker {
                            Divider().padding(.horizontal, 10)
                        }
                    }
                }
            }
            .background(Color(hex: "FAFAFC"))
        }
    }

    private func cell(_ item: PaletteItem, width: CGFloat, height: CGFloat) -> some View {
        let focused = focus == item
        let edge = min(width, height)
        return Button { paper.select(item) } label: {
            Group {
                switch item {
                case let .tool(tool):
                    let selected = tool == paper.tool
                    Image(systemName: tool.icon)
                        .font(.system(size: min(21, edge * 0.44), weight: .medium))
                        .foregroundStyle(selected ? Color.white : Color.graphite)
                        .frame(width: min(50, edge * 0.8), height: min(50, edge * 0.8))
                        .background(selected ? Color.iris : .clear, in: RoundedRectangle(cornerRadius: 9))
                case let .color(i):
                    let diameter = min(34, width - 9, height * 0.55)
                    Circle().fill(Color(hex: paper.quickColors[i].hex))
                        .overlay(Circle().strokeBorder(.black.opacity(0.2)))
                        .frame(width: diameter, height: diameter)
                        .padding(3)
                        .overlay(Circle().stroke(paper.color == i ? Color.graphite : .clear, lineWidth: 1.8))
                        .accessibilityAddTraits(paper.color == i ? .isSelected : [])
                case .picker:
                    let hues = (0...6).map { Color(hue: Double($0)/6, saturation: 0.9, brightness: 1) }
                    Circle().fill(AngularGradient(colors: hues, center: .center))
                        .overlay(Circle().fill(.white).padding(6))
                        .frame(width: min(30, edge * 0.65), height: min(30, edge * 0.65))
                        .padding(3)
                        .overlay(Circle().stroke(paper.pickerOpen ? Color.iris : .clear, lineWidth: 2))
                case .undo, .redo, .clear:
                    Image(systemName: item == .clear ? "trash" : item == .undo ? "arrow.uturn.backward" : "arrow.uturn.forward")
                        .font(.system(size: min(19, edge * 0.48), weight: .medium))
                        .foregroundStyle(item == .clear ? Color(hex: "C13645") : Color.graphite)
                }
            }
            .frame(width: width, height: height)
            .background(focused ? Color.iris.opacity(0.12) : .clear)
            .overlay(alignment: .leading) {
                if focused { Rectangle().fill(Color.iris).frame(width: 3) }
            }
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .disabled((item == .undo && !paper.canUndo) || (item == .redo && !paper.canRedo) ||
                      (item == .clear && !paper.hasInk))
            .keyboardShortcut(item == .undo ? KeyboardShortcut("z") :
                              item == .redo ? KeyboardShortcut("z", modifiers: [.command, .shift]) : nil)
            .help(paper.title(for: item)).accessibilityLabel(paper.title(for: item))
    }
}

private struct StrokeControls: View {
    @ObservedObject var paper: Paper

    var body: some View {
        HStack(spacing: 10) {
            Label(paper.tool.rawValue, systemImage: paper.tool.icon).fontWeight(.semibold)
                .frame(minWidth: 66, alignment: .leading)
            Divider().frame(height: 18)
            if paper.tool == .fill {
                Text("Fill connected area").foregroundStyle(Color.muted)
            } else {
                let diameter = min(16, paper.strokeWidth)
                Circle().fill(paper.tool == .eraser ? Color.muted : Color(hex: paper.selectedColor.hex))
                    .frame(width: diameter, height: diameter).frame(width: 16)
                Slider(value: $paper.strokeWidth, in: paper.tool == .pen ? 1...16 : 3...48, step: 1)
                    .frame(width: 112).controlSize(.small).accessibilityLabel("Stroke width")
                Text("\(Int(paper.strokeWidth)) pt").monospacedDigit().frame(width: 36)
            }
        }
        .font(.system(size: 13)).frame(height: 40)
    }
}

private struct Workspace: View {
    @ObservedObject var paper: Paper
    let live: Bool
    let pressed: Bool
    let gesture: HandNavigation.Mode?
    let palette: PaletteItem?

    private var status: String {
        if gesture == .pan { return "Panning with index finger" }
        if gesture == .zoom {
            if paper.viewport.scale >= Viewport.maximumScale { return "Maximum zoom · Pinch to zoom out" }
            if paper.viewport.scale <= Viewport.minimumScale { return "Minimum zoom · Spread to zoom in" }
            return "Pinch or spread to zoom"
        }
        if let palette {
            return pressed ? "\(paper.title(for: palette)) selected" : "Tap to select \(paper.title(for: palette))"
        }
        if paper.pickerOpen { return "Pick a color · Tap outside to close" }
        if paper.sampling { return "Tap the canvas to pick a color" }
        if paper.tool == .fill { return live ? "Tap an area to fill it" : "Click an area to fill it" }
        if paper.matchesFill { return "Ink matches fill · Pick another color" }
        if !live { return "Drag to draw · Scroll to pan · Pinch to zoom" }
        return pressed ? "Lift the pen to finish the stroke" : "Touch the desk to draw"
    }

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ToolRail(paper: paper, focus: palette)
                    .frame(width: geo.size.width * ToolStrip.fraction)
                DrawingArea(paper: paper)
                    .accessibilityLabel("Drawing canvas")
                    .overlay(alignment: .bottom) {
                        if live || paper.sampling || paper.matchesFill {
                            Text(status)
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.muted)
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(.regularMaterial, in: Capsule())
                                .padding(.bottom, 10).allowsHitTesting(false)
                        }
                    }
                    .overlay {
                        if paper.pickerOpen { PickerOverlay(paper: paper) }
                    }
            }
        }
    }
}

private struct Sidebar: View {
    @ObservedObject var session: Session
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
                    CameraImage(image: preview, corners: session.corners, tip: session.tip, showTools: true)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                if let gesture = session.gesture {
                    Label(gesture == .pan ? "Panning" : "Zooming",
                          systemImage: gesture == .pan ? "hand.point.up.left" : "plus.magnifyingglass")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.iris)
                } else {
                    Label(session.tracking ? (session.pressed ? (session.palette == nil ? "Drawing" : "Selected") : "Hovering") : "Looking for pen",
                          systemImage: session.tracking ? "checkmark.circle.fill" : "scope")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(session.tracking ? Color(hex: "00775E") : .muted)
                }
                Label("Tap the purple strip for tools, colors and history. Tap the color wheel to mix a color on the canvas.",
                      systemImage: "sidebar.left")
                    .font(.system(size: 13)).foregroundStyle(Color.iris).fixedSize(horizontal: false, vertical: true)
                if session.automatic {
                    metric("Tip shadow", "\(Int(100*session.shade))%")
                    Text("Write inside the outline. Lift the tip clear of its shadow between strokes.").guide()
                } else {
                    Text("Ink starts when the nib touches down. Lift it between strokes.").guide()
                }
                Divider()
                Toggle("Hand gestures", isOn: $session.gesturesEnabled)
                    .toggleStyle(.switch).controlSize(.small).fontWeight(.medium)
                if session.gesturesEnabled {
                    Text("Slide your index fingertip on the desk to pan. Keep it down and pinch or spread with your thumb to zoom. Lift your finger to stop. Side lighting helps the camera see contact.").guide()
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
                percentSlider("Smoothing", value: $session.smoothing, range: 0...1)
                Text("Raise for steadier lines and curves. Lower for fine details.").guide()
                HStack {
                    Text("Preview lead").fontWeight(.medium)
                    Spacer()
                    Text("\(Int(session.lead)) ms").monospacedDigit().foregroundStyle(Color.muted)
                }
                Slider(value: $session.lead, in: 0...30, step: 1).accessibilityLabel("Preview lead")
                Text("Predicts the cursor’s next position without changing saved ink.").guide()
                sensitivityControls
                Spacer(minLength: 4)
                if !session.automatic {
                    HStack {
                        Button("Check contact") { session.checkContact() }
                        Button("Desk setup") { session.beginSetup() }
                    }.frame(maxWidth: .infinity)
                }
            } else {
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
                Text("Drawing uses only the camera. The microphone turns on only when you record a clip.").guide()
                HStack {
                    Button("Refresh inputs") {
                        session.refreshCameras()

                    }
                    Spacer()
                    Button("Manual setup") { session.beginSetup() }
                }.font(.caption).buttonStyle(.plain).foregroundStyle(Color.iris)
                sensitivityControls
                Divider()
                Button(action: showRecorder) {
                    Label("Pen Recorder", systemImage: "record.circle")
                        .fontWeight(.semibold).frame(maxWidth: .infinity)
                }.buttonStyle(.plain).foregroundStyle(Color(hex: "BD3042")).disabled(session.recording.busy)
            }
        }.padding(23).frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var sensitivityControls: some View {
        Group {
            Divider()
            percentSlider("Pan sensitivity", value: $session.panSensitivity, range: 0.25...2)
            percentSlider("Zoom sensitivity", value: $session.zoomSensitivity, range: 0.25...2)
            Text("Adjust how far a finger drag pans and how much a pinch zooms. Both default to 100%.").guide()
        }
    }

    private func percentSlider(_ label: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        let percent = Text(value.wrappedValue, format: .percent.precision(.fractionLength(0)))
        return VStack(spacing: 5) {
            HStack {
                Text(label).fontWeight(.medium)
                Spacer()
                percent.monospacedDigit().foregroundStyle(Color.muted)
            }
            Slider(value: value, in: range, step: 0.05)
                .accessibilityLabel(label).accessibilityValue(percent)
        }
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
