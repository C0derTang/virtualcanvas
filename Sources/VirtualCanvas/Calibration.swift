import SwiftUI
import PenCore

struct CameraImage: View {
    let image: CGImage
    let corners: [Point]
    let tip: Point?
    var showTools = false
    var select: ((Point) -> Void)?
    var magnify = false
    var move: ((Int, Point) -> Void)?
    @State private var dragged: Int?
    @State private var pointer: CGPoint?

    var body: some View {
        Image(decorative: image, scale: 1).resizable()
            .aspectRatio(CGFloat(image.width) / CGFloat(image.height), contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    let size = Point(geo.size.width, geo.size.height)
                    ZStack(alignment: .topLeading) {
                        Color.clear
                        if showTools, let map = DeskMap(corners),
                           let top = map.cameraPoint(Point(ToolStrip.fraction, 0)),
                           let bottom = map.cameraPoint(Point(ToolStrip.fraction, 1)) {
                            Path { path in
                                path.addLines([corners[0], top, bottom, corners[3]].map { ($0 * size).cg })
                                path.closeSubpath()
                            }.fill(Color.iris.opacity(0.4))
                            Path { path in
                                path.addLines([(top * size).cg, (bottom * size).cg])
                            }.stroke(.white, lineWidth: 1.5)
                        }
                        Path { path in
                            path.addLines(corners.map { ($0 * size).cg })
                            if corners.count == 4 { path.closeSubpath() }
                        }.stroke(.white, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                            .shadow(color: .black, radius: 2)
                        ForEach(corners.indices, id: \.self) { i in
                            let p = corners[i] * size
                            Circle().fill(Color.iris).overlay(Circle().stroke(.white, lineWidth: 2))
                                .frame(width: move == nil ? 7 : 21, height: move == nil ? 7 : 21)
                                .position(p.cg)
                        }
                        if move != nil && corners.count == 4 {
                            let mid = corners.reduce(Point.zero,+) * size / 4
                            Image(systemName: "plus").font(.title).foregroundStyle(.white)
                                .shadow(radius: 2).position(mid.cg)
                        }
                        if let tip {
                            Circle().stroke(.white, lineWidth: 2).frame(width: 22, height: 22)
                                .shadow(color: .black, radius: 2).position((tip * size).cg)
                        }
                        if magnify, let pointer {
                            let zoom = 4.0
                            let x = pointer.x < size.x / 2 ? pointer.x + 90 : pointer.x - 90
                            let y = min(max(pointer.y, 65), size.y - 65)
                            Image(decorative: image, scale: 1).resizable().interpolation(.none)
                                .frame(width: size.x * zoom, height: size.y * zoom)
                                .offset(x: (size.x / 2 - pointer.x) * zoom, y: (size.y / 2 - pointer.y) * zoom)
                                .frame(width: 116, height: 116).clipShape(Circle())
                                .overlay(Circle().stroke(.white, lineWidth: 3))
                                .overlay(Image(systemName: "plus").foregroundStyle(.white)
                                    .shadow(color: .black, radius: 1))
                                .shadow(color: .black.opacity(0.35), radius: 4)
                                .position(x: x, y: y).allowsHitTesting(false)
                        }
                    }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        guard magnify else { return }
                        if case let .active(p) = phase { pointer = p } else { pointer = nil }
                    }
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { event in
                            guard let move else { return }
                            if dragged == nil {
                                let start = Point(event.startLocation.x, event.startLocation.y)
                                dragged = corners.indices.first { (corners[$0] * size - start).length < 35 }
                            }
                            if let dragged { move(dragged, Point(event.location.x,event.location.y) / size) }
                        }.onEnded { event in
                            if magnify { select?(Point(event.location.x,event.location.y) / size) }
                            dragged = nil
                        })
                }
            }
    }
}

private struct ShadowInset: View {
    let detail: ShadowDetail

    private var status: String {
        guard let gap = detail.gap else { return "No clear shadow" }
        return gap.pixels == 0 ? "Shadow meets nib" : String(format: "%.1f px gap", gap.pixels)
    }

    var body: some View {
        VStack(spacing: 8) {
            Image(decorative: detail.image, scale: 1).resizable().interpolation(.none)
                .frame(width: 216, height: 216)
                .overlay {
                    if let gap = detail.gap {
                        let nib = detail.local(gap.nib) * 216
                        let edge = detail.local(gap.shadow) * 216
                        Path { line in
                            line.move(to: nib.cg)
                            line.addLine(to: edge.cg)
                        }.stroke(.white, lineWidth: 1)
                        Circle().fill(.cyan).frame(width: 5, height: 5).position(nib.cg)
                        Circle().fill(.orange).frame(width: 5, height: 5).position(edge.cg)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
            Text(status).font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
        }
        .padding(9)
        .background(.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.3)))
        .allowsHitTesting(false)
    }
}

struct Calibration: View {
    @ObservedObject var session: Session

    private var step: Int {
        switch session.stage {
        case .desk: return 1
        case .verify: return 3
        default: return 2
        }
    }

    private var instruction: (String, String) {
        switch session.stage {
        case .film:
            return ("Record a test clip", "Choose Record with mic above. The clip includes the whole camera view and your microphone, even if calibration fails.")
        case .desk:
            return ("Frame your desk", "The outlined area fills the canvas. Drag the four handles to fit your writing surface, or keep this rectangle.")
        case .touch where session.snapshot == nil:
            return ("Rest, then lift", "Place the pen near the middle. Keep the tip visible and use a light from the side. The countdown gives you time to get into position.")
        case .touch:
            return ("Click the pen tip", "This photo is paused. Click where the nib meets the desk. We’ll find the same tip in the second photo.")
        case .lift where session.snapshot == nil:
            return ("Lift slightly", "Raise the pen about 5 mm over the same spot. Keep the angle steady until the countdown finishes.")
        case .lift where session.suggestNewLift:
            return ("Try a higher lift", "Your first photo is saved. Lift until you see a gap between the tip and its shadow. You can also click the raised tip again in this photo.")
        case .lift:
            return ("Mark the raised tip", "Click the end of the pen in the second photo. The ring shows where you marked the first photo.")
        default:
            return ("Test a few taps", "Touch down, lift and move sideways. The label should change each time. This test leaves no marks.")
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            viewfinder
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    cameraPicker
                    Divider()
                    if session.stage != .film {
                        HStack(spacing: 6) {
                            ForEach(1...3, id: \.self) { n in
                                Capsule().fill(n <= step ? Color.iris : Color.rule).frame(height: 4)
                            }
                        }
                        Text("STEP \(step) OF 3").font(.system(size: 11, weight: .bold))
                            .tracking(1).foregroundStyle(Color.iris)
                    }
                    Text(instruction.0).font(.system(size: 22, weight: .semibold))
                    Text(instruction.1).guide()
                    if let error = session.error {
                        Text(error).foregroundStyle(Color.red).fixedSize(horizontal: false, vertical: true)
                        if session.permissionDenied {
                            Button("Open camera settings") {
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
                            }
                        }
                    }
                    if session.preview != nil { actions }
                }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(width: 306).background(.white)
        }
    }

    private var cameraPicker: some View {
        HStack {
            Picker("Camera", selection: Binding(get: { session.selection }, set: {
                session.selection = $0
                session.connect()
            })) {
                if session.selection.isEmpty { Text("Choose a camera").tag("") }
                ForEach(session.choices) { choice in Text(choice.name).tag(choice.id) }
            }.labelsHidden()
            Tool(icon: "arrow.clockwise", title: "Refresh cameras and retry") {
                session.beginSetup(film: session.stage == .film)
            }
        }.disabled(session.capturing)
    }

    private var cornerHandler: ((Int, Point) -> Void)? {
        guard session.stage == .desk else { return nil }
        return { session.moveCorner($0, to: $1) }
    }

    private var viewfinder: some View {
        ZStack {
            Color.graphite
            if let image = session.snapshot?.image ?? session.preview {
                CameraImage(image: image, corners: session.stage == .film ? [] : session.corners,
                            tip: session.tip ?? session.anchor, select: { session.select($0) },
                            magnify: session.snapshot != nil, move: cornerHandler)
            } else if session.error == nil {
                ProgressView("Waiting for camera…").colorScheme(.dark)
            } else {
                Image(systemName: "video.slash").font(.system(size: 40)).foregroundStyle(.white.opacity(0.6))
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) {
            if let seconds = session.countdown {
                HStack(spacing: 16) {
                    Text("\(seconds)").font(.system(size: 32, weight: .bold, design: .rounded))
                    Text(session.stage == .touch ? "Hold the tip on the desk" : "Lift the tip slightly")
                        .font(.system(size: 19, weight: .semibold))
                }.padding(.horizontal, 24).padding(.vertical, 12).foregroundStyle(.white)
                    .background(session.stage == .touch ? Color.iris : Color(hex: "00775E"), in: Capsule())
                    .padding(20).allowsHitTesting(false)
            } else if session.snapshot != nil {
                Label(session.stage == .touch ? "Paused · Tip down" : "Paused · Tip lifted", systemImage: "pause.fill")
                    .padding(10).foregroundStyle(.white).background(.black.opacity(0.72), in: Capsule())
                    .padding(16).allowsHitTesting(false)
            }
        }
        .overlay(alignment: (session.tip?.x ?? 1) > 0.5 ? .topLeading : .topTrailing) {
            if session.stage == .verify, let detail = session.shadowDetail {
                ShadowInset(detail: detail).padding(16)
            }
        }
    }

    @ViewBuilder private var actions: some View {
        switch session.stage {
        case .film:
            Divider()
            Text("A useful 20-second clip").fontWeight(.semibold)
            Text("1. Rest the tip for two seconds. Say “down.”").guide()
            Text("2. Lift a little and say “up.” Keep the pen over the same spot.").guide()
            Text("3. Tap, hover and write a few words. Mention any problems you notice.").guide()
            Divider()
            Label("Saved locally in Movies/VirtualCanvas", systemImage: "folder")
                .font(.caption).foregroundStyle(Color.muted)
            Button("Continue to calibration") { session.backToDesk() }
        case .desk:
            Button { session.useCorners() } label: { Text("Use this area").frame(maxWidth: .infinity) }
                .buttonStyle(ActionStyle())
            Button("Reset corners") { session.corners = DeskMap.standard; session.error = nil }.buttonStyle(.plain)
        case .touch, .lift:
            if session.capturing {
                Button("Cancel countdown") { session.cancelCountdown() }
            } else if session.snapshot == nil {
                Label("3 seconds touching", systemImage: "arrow.down.to.line").fontWeight(.medium)
                Label("3 seconds lifted", systemImage: "arrow.up.from.line").fontWeight(.medium)
                Button { session.startPair() } label: {
                    Label("Start countdown", systemImage: "timer").frame(maxWidth: .infinity)
                }.buttonStyle(ActionStyle())
                Button("Adjust writing area") { session.backToDesk() }.buttonStyle(.plain)
            } else {
                if session.stage == .lift {
                    Button { session.retakeLift() } label: {
                        Label("Retake lift only", systemImage: "timer").frame(maxWidth: .infinity)
                    }.buttonStyle(ActionStyle())
                    Button("Correct the first point") { session.correctTouch() }
                }
                Button("Retake both photos") { session.restartPen() }
            }
        case .verify:
            Label(session.tracking ? (session.pressed ? "Touching" : "Pen up") : "Looking for pen",
                  systemImage: session.pressed ? "pencil.tip" : "scope")
                .font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.iris)
            ProgressView(value: session.contactLevel).accessibilityLabel("Contact signal")
            VStack(alignment: .leading, spacing: 6) {
                Text("Contact threshold").fontWeight(.medium)
                Slider(value: $session.threshold, in: 0.38...0.9, step: 0.01)
                    .accessibilityLabel("Contact threshold")
                Text("Raise for stray marks. Lower for missed taps. If the shadow is unclear, move a lamp to one side.").guide()
            }
            Button { session.startDrawing() } label: {
                Text("Start drawing").frame(maxWidth: .infinity)
            }.buttonStyle(ActionStyle())
            Button("Retake pen photos") { session.restartPen() }.buttonStyle(.plain)
        default: EmptyView()
        }
    }
}
