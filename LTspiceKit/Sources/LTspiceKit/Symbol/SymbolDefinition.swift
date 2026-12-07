import CoreGraphics
import Foundation

/// A drawn primitive from LINE / RECTANGLE / CIRCLE / ARC lines (in `.asy` and `.asc` files).
public struct Shape: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case line(Point, Point)
        case rectangle(Point, Point)
        /// Ellipse inscribed in the box.
        case circle(Point, Point)
        /// Elliptical arc inscribed in the box, from `start` to `end`, counter-clockwise on screen.
        case arc(Point, Point, start: Point, end: Point)
    }

    public var kind: Kind
    /// "Wide" lines are drawn at double width.
    public var wide: Bool
    /// 0 solid, 1 dash, 2 dot, 3 dash-dot, 4 dash-dot-dot.
    public var lineStyle: Int

    /// Parses LINE / RECTANGLE / CIRCLE / ARC; returns nil for other commands.
    static func parse(_ scanner: LineScanner) -> Shape? {
        let command = scanner.command
        let pointCount: Int
        switch command {
        case "LINE", "RECTANGLE", "CIRCLE": pointCount = 2
        case "ARC": pointCount = 4
        default: return nil
        }
        // Token 1 is "Normal" or "Wide"; very old files omit it.
        var index = 1
        var wide = false
        if let token = scanner.string(1), Int(token) == nil {
            wide = token.lowercased() == "wide"
            index = 2
        }
        var points: [Point] = []
        for i in 0..<pointCount {
            guard let x = scanner.int(index + 2 * i), let y = scanner.int(index + 2 * i + 1) else { return nil }
            points.append(Point(x, y))
        }
        let style = scanner.int(index + 2 * pointCount) ?? 0
        let kind: Kind
        switch command {
        case "LINE": kind = .line(points[0], points[1])
        case "RECTANGLE": kind = .rectangle(points[0], points[1])
        case "CIRCLE": kind = .circle(points[0], points[1])
        default: kind = .arc(points[0], points[1], start: points[2], end: points[3])
        }
        return Shape(kind: kind, wide: wide, lineStyle: style)
    }
}

/// Placement of an attribute's text (InstName, Value, …) relative to the symbol origin.
public struct WindowSpec: Sendable, Equatable {
    public var position: Point
    public var justification: Justification
    public var size: Int
}

/// Well-known WINDOW numbers and the attribute each one shows.
public enum WindowAttribute {
    public static let names: [Int: String] = [
        0: "InstName", 1: "Type", 2: "RefName", 3: "Value", 38: "SpiceModel",
        39: "SpiceLine", 40: "SpiceLine2", 123: "Value2", 47: "ModelFile", 57: "Def_Sub",
    ]
}

public struct SymbolText: Sendable, Equatable {
    public var position: Point
    public var justification: Justification
    public var size: Int
    public var text: String
}

public struct PinDefinition: Sendable, Equatable {
    public var position: Point
    public var justification: PinJustification
    public var offset: Int
    public var name: String = ""
    public var spiceOrder: Int?
}

/// Parsed `.asy` symbol.
public struct SymbolDefinition: Sendable {
    public var symbolType = "CELL"
    public var shapes: [Shape] = []
    public var texts: [SymbolText] = []
    public var windows: [Int: WindowSpec] = [:]
    public var pins: [PinDefinition] = []
    public var attributes: [String: String] = [:]

    public init() {}

    /// Bounding box of the drawn geometry in symbol-local units.
    public var geometryBounds: CGRect {
        var rect = CGRect.null
        for shape in shapes {
            switch shape.kind {
            case let .line(a, b), let .rectangle(a, b), let .circle(a, b), let .arc(a, b, _, _):
                rect = rect.union(CGRect(x: a.x, y: a.y, width: 0, height: 0))
                rect = rect.union(CGRect(x: b.x, y: b.y, width: 0, height: 0))
            }
        }
        for pin in pins {
            rect = rect.union(CGRect(x: pin.position.x, y: pin.position.y, width: 0, height: 0))
        }
        return rect
    }
}

public enum ASYParser {
    public static func parse(data: Data) -> SymbolDefinition {
        var symbol = SymbolDefinition()
        for line in TextDecoding.lines(data) {
            let scanner = LineScanner(line)
            switch scanner.command {
            case "SYMBOLTYPE":
                symbol.symbolType = scanner.string(1)?.uppercased() ?? "CELL"
            case "LINE", "RECTANGLE", "CIRCLE", "ARC":
                if let shape = Shape.parse(scanner) { symbol.shapes.append(shape) }
            case "WINDOW":
                if let (id, spec) = parseWindow(scanner) { symbol.windows[id] = spec }
            case "TEXT":
                guard let x = scanner.int(1), let y = scanner.int(2),
                      let justification = scanner.string(3).flatMap(Justification.init(token:)),
                      let size = scanner.int(4) else { continue }
                symbol.texts.append(SymbolText(position: Point(x, y), justification: justification,
                                               size: size, text: scanner.rest(after: 5)))
            case "PIN":
                guard let x = scanner.int(1), let y = scanner.int(2) else { continue }
                let justification = PinJustification(token: scanner.string(3) ?? "NONE")
                symbol.pins.append(PinDefinition(position: Point(x, y), justification: justification,
                                                 offset: scanner.int(4) ?? 8))
            case "PINATTR":
                guard !symbol.pins.isEmpty, let key = scanner.string(1) else { continue }
                let value = scanner.rest(after: 2)
                switch key.lowercased() {
                case "pinname": symbol.pins[symbol.pins.count - 1].name = value
                case "spiceorder": symbol.pins[symbol.pins.count - 1].spiceOrder = Int(value)
                default: break
                }
            case "SYMATTR":
                guard let key = scanner.string(1) else { continue }
                symbol.attributes[key] = scanner.rest(after: 2)
            default:
                break
            }
        }
        return symbol
    }

    static func parseWindow(_ scanner: LineScanner) -> (Int, WindowSpec)? {
        guard let id = scanner.int(1), let x = scanner.int(2), let y = scanner.int(3) else { return nil }
        let justification = scanner.string(4).flatMap(Justification.init(token:)) ?? .left
        let size = scanner.int(5) ?? 2
        return (id, WindowSpec(position: Point(x, y), justification: justification, size: size))
    }
}
