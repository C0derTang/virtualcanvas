import SwiftUI
import PenCore

enum PickerPart: Hashable {
    case panel, spectrum, hue, sample, done, preset(String)
}

private struct PickerFrames: PreferenceKey {
    static let defaultValue: [PickerPart: CGRect] = [:]
    static func reduce(value: inout [PickerPart: CGRect], nextValue: () -> [PickerPart: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

private extension View {
    func penTarget(_ part: PickerPart) -> some View {
        background(GeometryReader { geo in
            Color.clear.preference(key: PickerFrames.self, value: [part: geo.frame(in: .named("picker"))])
        })
    }
}

extension Paper {
    func pick(_ part: PickerPart, at unit: Point = .zero) {
        let current = selectedColor
        switch part {
        case .spectrum:
            choose(InkColor(hue: current.hue, saturation: unit.x, brightness: 1 - unit.y))
        case .hue:
            choose(InkColor(hue: unit.x, saturation: current.saturation, brightness: current.brightness))
        case .preset(let hex):
            if let color = InkColor(hex: hex, fallbackHue: current.hue) { choose(color) }
        case .done: pickerOpen = false
        case .sample:
            pickerOpen = false
            sampling = true
        case .panel: break
        }
    }
}

// Use the actual displayed bounds, independent of the zoom and pan of the ink.
struct PickerOverlay: View {
    @ObservedObject var paper: Paper

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle()).onTapGesture { paper.pickerOpen = false }
                ColorPalette(paper: paper)
                    .padding(18)
                    .frame(width: 344)
                    .background {
                        RoundedRectangle(cornerRadius: 16).fill(.white)
                            .shadow(color: .black.opacity(0.17), radius: 14, y: 4)
                    }
                    .penTarget(.panel)
                    .padding(16)
                if let point = paper.pickerCursor {
                    Circle().stroke(.white, lineWidth: 4)
                        .overlay(Circle().stroke(Color.iris, lineWidth: 2))
                        .frame(width: 19, height: 19)
                        .position(x: point.x * geo.size.width, y: point.y * geo.size.height)
                        .allowsHitTesting(false)
                }
            }
            .coordinateSpace(name: "picker")
            .onPreferenceChange(PickerFrames.self) { paper.pickerFrames = $0 }
        }
    }
}

struct ColorPalette: View {
    @ObservedObject var paper: Paper
    @State private var entry = ""
    @FocusState private var editing: Bool

    private var selection: InkColor { paper.selectedColor }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Text("Color").font(.system(size: 17, weight: .semibold))
                Spacer()
                Circle().fill(Color(hex: selection.hex))
                    .overlay(Circle().stroke(.black.opacity(0.14))).frame(width: 20, height: 20)
                TextField("Hex", text: $entry)
                    .font(.system(size: 12, design: .monospaced))
                    .textFieldStyle(.roundedBorder).frame(width: 80)
                    .focused($editing).accessibilityLabel("Hex color")
                    .onSubmit { editing = false }
                    .onChange(of: editing) { _, focused in
                        guard !focused else { return }
                        if let next = InkColor(hex: entry, fallbackHue: selection.hue), next.hex != selection.hex {
                            paper.choose(next)
                        }
                        entry = "#" + selection.hex
                    }
                    .onChange(of: selection.hex, initial: true) { _, hex in entry = "#" + hex }
                Tool(icon: "eyedropper", title: "Sample color from canvas", selected: paper.sampling) {
                    paper.pick(.sample)
                }.penTarget(.sample)
                Tool(icon: "xmark", title: "Close color picker") { paper.pick(.done) }
                    .penTarget(.done).keyboardShortcut(.cancelAction)
            }
            .defaultFocus($editing, false)
            gradient(hueStrip: false).frame(height: 190).penTarget(.spectrum)
            gradient(hueStrip: true).frame(height: 30).penTarget(.hue)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 8), spacing: 5) {
                ForEach(PaletteItem.presets, id: \.hex) { swatch in
                    let selected = selection.hex == swatch.hex
                    Button {
                        paper.pick(.preset(swatch.hex))
                    } label: {
                        Circle().fill(Color(hex: swatch.hex))
                            .overlay(Circle().strokeBorder(.black.opacity(0.12)))
                            .padding(3)
                            .overlay(Circle().strokeBorder(selected ? Color.graphite : .clear, lineWidth: 1.5))
                            .frame(width: 34, height: 34).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).penTarget(.preset(swatch.hex)).help(swatch.name + "  #" + swatch.hex)
                    .accessibilityLabel(swatch.name).accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private func gradient(hueStrip: Bool) -> some View {
        let color = selection
        let pure = Color(hue: color.hue, saturation: 1, brightness: 1)
        return GeometryReader { geo in
            let width = geo.size.width, height = geo.size.height
            ZStack(alignment: .topLeading) {
                Group {
                    if hueStrip {
                        LinearGradient(colors: (0...6).map { Color(hue: Double($0)/6, saturation: 1, brightness: 1) },
                                       startPoint: .leading, endPoint: .trailing)
                    } else {
                        LinearGradient(colors: [.white, pure], startPoint: .leading, endPoint: .trailing)
                            .overlay(LinearGradient(colors: [.black.opacity(0), .black],
                                                    startPoint: .top, endPoint: .bottom))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.black.opacity(0.1)))
                Circle().fill(hueStrip ? pure : Color(hex: color.hex))
                    .overlay(Circle().stroke(.white, lineWidth: 2.5))
                    .shadow(color: .black.opacity(0.5), radius: 2)
                    .frame(width: 15, height: 15)
                    .position(x: width * (hueStrip ? color.hue : color.saturation),
                              y: height * (hueStrip ? 0.5 : 1 - color.brightness))
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let x = drag.location.x / max(1, width)
                let y = drag.location.y / max(1, height)
                paper.pick(hueStrip ? .hue : .spectrum, at: Point(x, y))
            })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(hueStrip ? "Hue" : "Saturation and brightness")
            .accessibilityValue("#" + color.hex)
        }
    }
}
