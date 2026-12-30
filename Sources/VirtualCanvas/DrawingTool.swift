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
    case picker, undo, redo, clear

    static let colors = [
        (name: "Black", hex: "22252B"), (name: "Blue", hex: "296CF0"),
        (name: "Green", hex: "20AA4B"), (name: "Orange", hex: "FF832B"),
        (name: "White", hex: "FFFFFF"), (name: "Red", hex: "ED3441"),
        (name: "Yellow", hex: "FFDC43"), (name: "Indigo", hex: "4525A8"),
        (name: "Violet", hex: "AA49E6"), (name: "Teal", hex: "008472")
    ]
    static let customSlot = colors.count - 1
    static let presets = [0, 5, 3, 6, 2, 1, 7, 8, 4, customSlot].map { colors[$0] } + [
        (name: "Rose", hex: "ED557B"), (name: "Gray", hex: "83899B"),
        (name: "Sky", hex: "86CFFF"), (name: "Mint", hex: "65D9B7"),
        (name: "Peach", hex: "FFB883"), (name: "Lavender", hex: "C4AEFA")
    ]

    // The view and camera share these rows. Read the rainbow down
    // the left column, then down the right, below white and black.
    static let rows: [[Self]] = DrawingTool.allCases.map { [.tool($0)] } + [
        [.undo, .redo],
        [.color(4), .color(0)], [.color(5), .color(1)],
        [.color(3), .color(7)], [.color(6), .color(8)],
        [.color(2), .color(customSlot)],
        [.picker, .clear]
    ]

    var title: String {
        switch self {
        case let .tool(tool): tool.rawValue
        case let .color(index): Self.colors[index].name
        case .picker: "Color picker"
        case .undo: "Undo"
        case .redo: "Redo"
        case .clear: "Clear canvas (undoable)"
        }
    }
}

/// The desk outline spans a 100-unit tool strip and a 1000-unit canvas.
/// Use measured positions for taps, before applying motion prediction.
struct ToolStrip {
    static let width = 100.0
    static let fraction = width / (Motion.paper.x + width)

    static func item(at point: Point) -> PaletteItem? {
        guard point.onPage, point.x < fraction else { return nil }
        let rows = PaletteItem.rows
        let row = rows[min(Int(point.y * Double(rows.count)), rows.count - 1)]
        return row[min(Int(point.x / fraction * Double(row.count)), row.count - 1)]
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
