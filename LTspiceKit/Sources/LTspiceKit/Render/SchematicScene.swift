import CoreGraphics
import CoreText
import Foundation

/// A stroked and/or filled path in schematic coordinates.
public struct SceneShape: @unchecked Sendable {
    public var path: CGPath
    public var stroke: SchematicStyle.Role?
    public var fill: SchematicStyle.Role?
    /// Fixed fill color (logos), used instead of `fill`.
    public var fillColor: CGColor?
    public var lineStyle = 0

    init(path: CGPath, stroke: SchematicStyle.Role?, fill: SchematicStyle.Role? = nil,
         fillColor: CGColor? = nil, lineStyle: Int = 0) {
        self.path = path
        self.stroke = stroke
        self.fill = fill
        self.fillColor = fillColor
        self.lineStyle = lineStyle
    }
}

/// Everything needed to draw a schematic, resolved and laid out in schematic units.
public struct SchematicScene: @unchecked Sendable {
    /// Drawn in order: sheet graphics, wires, symbols, flags and ports.
    public var shapes: [SceneShape] = []
    public var texts: [TextItem] = []
    public var junctions: [Point] = []
    /// Open squares on pins and flags that connect to nothing.
    public var unconnectedPoints: [Point] = []
    public var missingSymbols: [String] = []
    /// Bounds of all content in schematic units (before margins).
    public var bounds: CGRect = .null
    /// Bounds of the drawn geometry only (no text), used to line renders up with LTspice screenshots.
    public var geometryBounds: CGRect = .null

    /// Filled junction square side, in schematic units.
    public static let junctionSize: CGFloat = 10
    /// Open unconnected-pin square side, in schematic units.
    public static let pinSquareSize: CGFloat = 4

    public static func build(document: ASCDocument, schematicURL: URL?, resolver: SymbolResolver,
                             fontName: String = "Geneva") -> SchematicScene {
        var scene = SchematicScene()
        let directory = schematicURL?.deletingLastPathComponent()

        for shape in document.shapes {
            scene.shapes.append(SceneShape(path: path(for: shape), stroke: .componentBody, lineStyle: shape.lineStyle))
        }

        let wirePath = CGMutablePath()
        for wire in document.wires + document.busTaps {
            wirePath.move(to: wire.a.cgPoint)
            wirePath.addLine(to: wire.b.cgPoint)
        }
        if !wirePath.isEmpty {
            scene.shapes.append(SceneShape(path: wirePath, stroke: .wire))
        }

        var pins: [PlacedPin] = []
        for instance in document.symbols {
            guard let definition = resolver.resolve(instance.name, schematicDirectory: directory) else {
                scene.missingSymbols.append(instance.name)
                scene.addPlaceholder(for: instance)
                continue
            }
            pins += scene.add(instance: instance, definition: definition)
        }

        let flagPoints = document.flags.map(\.position) + document.ioPins.map(\.position)
        let connectivity = Connectivity(wires: document.wires, pins: pins.map(\.position), flags: flagPoints)
        scene.junctions = connectivity.junctions
        scene.unconnectedPoints = connectivity.unconnectedPins

        scene.addFlags(document: document, pins: pins, fontName: fontName)

        for text in document.texts where text.justification != .invisible {
            scene.texts.append(TextItem(lines: text.lines, anchor: text.position.cgPoint,
                                        justification: text.justification, sizeIndex: text.size,
                                        role: text.kind == .directive ? .directiveText : .commentText))
        }
        // DATAFLAG shows its expression (LTspice shows "???" for an empty one) in wire color.
        for flag in document.dataFlags {
            let anchor = CGPoint(x: CGFloat(flag.position.x) + 4, y: CGFloat(flag.position.y))
            scene.texts.append(TextItem(lines: [flag.expression.isEmpty ? "???" : flag.expression], anchor: anchor,
                                        justification: .left, sizeIndex: 2, role: .wire))
        }

        scene.computeBounds(fontName: fontName)
        return scene
    }

    // MARK: - Symbols

    struct PlacedPin {
        var position: Point
        /// Direction from the symbol body toward the pin (where a label on the pin points).
        var outward: Point
    }

    /// Adds a symbol's graphics and labels; returns its pins in schematic coordinates.
    private mutating func add(instance: SymbolInstance, definition: SymbolDefinition) -> [PlacedPin] {
        let orientation = instance.orientation
        var transform = orientation.transform(origin: instance.position)

        // Only subcircuit symbols (Prefix X) get their rectangles filled.
        let prefix = instance.attributes["Prefix"] ?? definition.attributes["Prefix"] ?? ""
        let fillsRectangles = prefix.caseInsensitiveCompare("X") == .orderedSame
        for shape in definition.shapes {
            guard let world = Self.path(for: shape).copy(using: &transform) else { continue }
            var fill: SchematicStyle.Role?
            if case .rectangle = shape.kind, fillsRectangles { fill = .componentFill }
            shapes.append(SceneShape(path: world, stroke: .componentBody, fill: fill, lineStyle: shape.lineStyle))
        }

        for text in definition.texts where text.justification != .invisible {
            let anchor = place(text.position, instance)
            // LTspice draws these two strings as the company logos (always upright).
            if let (logo, color) = FlagShapes.logo(text.text, at: anchor) {
                shapes.append(SceneShape(path: logo, stroke: nil, fillColor: color))
                continue
            }
            texts.append(TextItem(lines: text.text.components(separatedBy: "\\n"), anchor: anchor,
                                  justification: text.justification.placed(in: orientation),
                                  sizeIndex: text.size, role: .componentText))
        }

        var windows = definition.windows
        for (id, spec) in instance.windows { windows[id] = spec }
        for (id, spec) in windows.sorted(by: { $0.key < $1.key }) where spec.justification != .invisible {
            guard let attribute = WindowAttribute.names[id] else { continue }
            let value = instance.attributes[attribute] ?? definition.attributes[attribute] ?? ""
            guard !value.isEmpty else { continue }
            texts.append(TextItem(lines: [Self.displayValue(value)], anchor: place(spec.position, instance),
                                  justification: spec.justification.placed(in: orientation),
                                  sizeIndex: spec.size, role: .componentText))
        }

        let bodyCenter = definition.geometryBounds.isNull
            ? CGPoint.zero : CGPoint(x: definition.geometryBounds.midX, y: definition.geometryBounds.midY)
        var pins: [PlacedPin] = []
        for pin in definition.pins {
            let dx = CGFloat(pin.position.x) - bodyCenter.x, dy = CGFloat(pin.position.y) - bodyCenter.y
            let localOutward = abs(dx) >= abs(dy) ? Point(dx >= 0 ? 1 : -1, 0) : Point(0, dy >= 0 ? 1 : -1)
            pins.append(PlacedPin(position: orientation.apply(pin.position) + instance.position,
                                  outward: orientation.apply(localOutward)))
            guard case let .text(justification) = pin.justification, !pin.name.isEmpty else { continue }
            let direction = justification.extensionDirection
            let anchor = Point(pin.position.x + direction.x * pin.offset, pin.position.y + direction.y * pin.offset)
            texts.append(TextItem(lines: [pin.name], anchor: place(anchor, instance),
                                  justification: justification.placed(in: orientation),
                                  sizeIndex: 2, role: .componentText))
        }
        return pins
    }

    /// LTspice shows a "u"/"U" right after a digit as "µ" in component values ("10uF" → "10µF").
    static func displayValue(_ value: String) -> String {
        var result = ""
        var previous: Character?
        for character in value {
            if (character == "u" || character == "U"), let previous, previous.isASCII, previous.isNumber {
                result.append("µ")
            } else {
                result.append(character)
            }
            previous = character
        }
        return result
    }

    private func place(_ local: Point, _ instance: SymbolInstance) -> CGPoint {
        (instance.orientation.apply(local) + instance.position).cgPoint
    }

    private mutating func addPlaceholder(for instance: SymbolInstance) {
        var transform = instance.orientation.transform(origin: instance.position)
        let box = CGPath(rect: CGRect(x: -16, y: 0, width: 64, height: 96), transform: &transform)
        shapes.append(SceneShape(path: box, stroke: .componentBody, lineStyle: 1))
        texts.append(TextItem(lines: ["?" + instance.name], anchor: place(Point(16, 48), instance),
                              justification: .center, sizeIndex: 1, role: .componentText))
        if let name = instance.attributes["InstName"] {
            texts.append(TextItem(lines: [name], anchor: place(Point(56, 16), instance),
                                  justification: Justification.left.placed(in: instance.orientation),
                                  sizeIndex: 2, role: .componentText))
        }
    }

    // MARK: - Flags and ports

    private mutating func addFlags(document: ASCDocument, pins: [PlacedPin], fontName: String) {
        let ports = Dictionary(document.ioPins.map { ($0.position, $0.direction) }, uniquingKeysWith: { a, _ in a })
        let pinsByPoint = Dictionary(pins.map { ($0.position, $0) }, uniquingKeysWith: { a, _ in a })
        let wires = WireIndex(document.wires)
        let font = FontCache.font(fontName, size: SchematicStyle.fontSize(index: 2))
        let fontSize = SchematicStyle.fontSize(index: 2)
        let lineHeight = CTFontGetAscent(font) + CTFontGetDescent(font)
        let groundPath = CGMutablePath()

        for flag in document.flags {
            let ends = Self.attachedWireDirections(at: flag.position, wires: document.wires)
            let layout: FlagShapes.LabelLayout
            if ends.count == 1 {
                layout = .away(Point(-ends[0].x, -ends[0].y))
            } else if ends.isEmpty, wires.interiorHits(flag.position) > 0 {
                layout = wires.liesOnVerticalWire(flag.position) ? .leftOfVertical : .above
            } else if ends.isEmpty, let pin = pinsByPoint[flag.position] {
                layout = .away(pin.outward)
            } else if !ends.isEmpty, ends.allSatisfy({ $0.x == 0 }) {
                layout = .leftOfVertical
            } else {
                layout = .above
            }

            switch flag.name {
            case "0", "COM":
                var down = Point(0, 1)
                if case let .away(direction) = layout { down = direction }
                groundPath.addPath(flag.name == "0" ? FlagShapes.ground(at: flag.position, pointing: down)
                                                    : FlagShapes.common(at: flag.position, pointing: down))
            default:
                let width = TextLayout.width(of: flag.name, font: font)
                if let direction = ports[flag.position] {
                    var away = Point(1, 0)
                    if case let .away(d) = layout { away = d }
                    let (anchor, justification) = FlagShapes.labelText(
                        at: flag.position, layout: .away(away),
                        inset: FlagShapes.portTextInset(direction, fontSize: fontSize))
                    texts.append(TextItem(lines: [flag.name], anchor: anchor, justification: justification,
                                          sizeIndex: 2, role: .flagText))
                    shapes.append(SceneShape(path: FlagShapes.port(at: flag.position, away: away, direction: direction,
                                                                   textWidth: width, lineHeight: lineHeight,
                                                                   fontSize: fontSize),
                                             stroke: .flagGraphic))
                } else {
                    let (anchor, justification) = FlagShapes.labelText(at: flag.position, layout: layout, inset: 0)
                    texts.append(TextItem(lines: [flag.name], anchor: anchor, justification: justification,
                                          sizeIndex: 2, role: .flagText))
                    if flag.name.hasPrefix("$G_") {
                        shapes.append(SceneShape(path: FlagShapes.globalBox(at: flag.position, layout: layout,
                                                                            textWidth: width, lineHeight: lineHeight,
                                                                            fontSize: fontSize),
                                                 stroke: .flagGraphic, lineStyle: 2))
                    }
                }
            }
        }
        if !groundPath.isEmpty {
            shapes.append(SceneShape(path: groundPath, stroke: .flagGraphic))
        }
    }

    /// Unit directions from `point` toward the far ends of wires that end there.
    static func attachedWireDirections(at point: Point, wires: [Wire]) -> [Point] {
        wires.compactMap { wire in
            guard wire.a != wire.b else { return nil }
            let other: Point
            if wire.a == point { other = wire.b } else if wire.b == point { other = wire.a } else { return nil }
            let dx = other.x - point.x, dy = other.y - point.y
            return abs(dx) >= abs(dy) ? Point(dx > 0 ? 1 : -1, 0) : Point(0, dy > 0 ? 1 : -1)
        }
    }

    // MARK: - Geometry

    static func path(for shape: Shape) -> CGPath {
        let path = CGMutablePath()
        switch shape.kind {
        case let .line(a, b):
            path.move(to: a.cgPoint)
            path.addLine(to: b.cgPoint)
        case let .rectangle(a, b):
            path.addRect(rect(a, b))
        case let .circle(a, b):
            path.addEllipse(in: rect(a, b))
        case let .arc(a, b, start, end):
            let box = rect(a, b)
            let rx = box.width / 2, ry = box.height / 2
            guard rx > 0, ry > 0 else {
                path.move(to: start.cgPoint)
                path.addLine(to: end.cgPoint)
                break
            }
            let center = CGPoint(x: box.midX, y: box.midY)
            let startAngle = atan2((CGFloat(start.y) - center.y) / ry, (CGFloat(start.x) - center.x) / rx)
            var endAngle = atan2((CGFloat(end.y) - center.y) / ry, (CGFloat(end.x) - center.x) / rx)
            // Counter-clockwise on screen (y down) means decreasing angle.
            while endAngle >= startAngle { endAngle -= 2 * .pi }
            let transform = CGAffineTransform(translationX: center.x, y: center.y).scaledBy(x: rx, y: ry)
            path.addArc(center: .zero, radius: 1, startAngle: startAngle, endAngle: endAngle,
                        clockwise: true, transform: transform)
        }
        return path
    }

    private static func rect(_ a: Point, _ b: Point) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    private mutating func computeBounds(fontName: String) {
        var rect = CGRect.null
        for shape in shapes {
            rect = rect.union(shape.path.boundingBoxOfPath)
        }
        for point in junctions {
            rect = rect.union(CGRect(x: CGFloat(point.x) - Self.junctionSize / 2, y: CGFloat(point.y) - Self.junctionSize / 2,
                                     width: Self.junctionSize, height: Self.junctionSize))
        }
        for point in unconnectedPoints {
            rect = rect.union(CGRect(x: CGFloat(point.x) - Self.pinSquareSize / 2, y: CGFloat(point.y) - Self.pinSquareSize / 2,
                                     width: Self.pinSquareSize, height: Self.pinSquareSize))
        }
        geometryBounds = rect
        for text in texts {
            rect = rect.union(TextLayout(item: text, fontName: fontName).bounds)
        }
        bounds = rect
    }
}
