import PenCore

enum DrawingTool: String, CaseIterable {
    case pen = "Pen", brush = "Brush", fill = "Fill", eraser = "Eraser"

    var icon: String {
        switch self {
        case .pen: "pencil.tip"
        case .brush: "paintbrush.pointed"
        case .fill: "drop.fill"
        case .eraser: "eraser"
        }
    }
}

enum PaletteItem: Equatable {
    case tool(DrawingTool)
    case color(Int)

    static let colors = [
        (name: "Black", hex: "22252B"), (name: "Blue", hex: "415CE7"),
        (name: "Teal", hex: "008472"), (name: "Orange", hex: "EC5737"),
        (name: "Purple", hex: "A245B3")
    ]
    static let items = DrawingTool.allCases.map(Self.tool) + colors.indices.map(Self.color)

    var title: String {
        switch self {
        case let .tool(tool): tool.rawValue
        case let .color(index): Self.colors[index].name
        }
    }
}

/// The desk outline spans a 100-unit tool strip and a 1000-unit canvas.
/// Use measured positions for taps, before applying motion prediction.
struct ToolStrip {
    static let width = 100.0
    static let fraction = width / (Motion.paper.x + width)
    static let aspectRatio = (Motion.paper.x + width) / Motion.paper.y

    static func item(at point: Point) -> PaletteItem? {
        guard point.onPage, point.x < fraction else { return nil }
        let count = PaletteItem.items.count
        return PaletteItem.items[min(Int(point.y * Double(count)), count - 1)]
    }

    static func canvas(_ point: Point) -> Point? {
        guard point.x >= fraction else { return nil }
        return Point((point.x - fraction) / (1 - fraction), point.y)
    }

    private var lastHover = -Double.infinity
    private var approach: Point?
    private var grazing = false

    // When sweeping down the icons the tracked tip can skim the divider.
    // Ignore only a fast, parallel entry from the strip. A stationary tap
    // at the same location or a stroke moving into the page still draws.
    mutating func grazesEdge(_ point: Point, time: Double, down: Bool, first: Point?) -> Bool {
        defer { approach = down ? nil : point }
        if !down, point.x < Self.fraction { lastHover = time }
        guard down, let canvas = Self.canvas(point), canvas.x * Motion.paper.x < 10 else {
            grazing = false
            return false
        }
        if let first = first ?? approach, time - lastHover < 0.16 {
            let delta = (point - first) * Motion.paper
            grazing = abs(delta.y) > max(10, 3 * abs(delta.x))
        }
        return grazing
    }
}
