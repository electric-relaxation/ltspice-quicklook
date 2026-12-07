import CoreGraphics
import CoreText
import Foundation

/// A piece of text placed on the schematic, already converted to upright justification.
public struct TextItem: @unchecked Sendable {
    public var lines: [String]
    public var anchor: CGPoint
    public var justification: Justification
    public var sizeIndex: Int
    public var role: SchematicStyle.Role

    public init(lines: [String], anchor: CGPoint, justification: Justification, sizeIndex: Int,
                role: SchematicStyle.Role) {
        self.lines = lines
        self.anchor = anchor
        self.justification = justification
        self.sizeIndex = sizeIndex
        self.role = role
    }
}

/// Positions the lines of a `TextItem` using LTspice's anchoring rules:
/// - the text box of a line spans font ascent above the baseline to descent below
/// - Left/Right/Center center the first line's box on the anchor
/// - Top puts the box top on the anchor; Bottom puts the last line's box bottom on it
/// Vertical text is laid out the same way in a frame rotated 90° counter-clockwise.
struct TextLayout {
    struct Line {
        var line: CTLine
        /// Baseline origin in the text frame (x along reading direction, y down across it).
        var origin: CGPoint
        var width: CGFloat
    }

    let item: TextItem
    let font: CTFont
    let lines: [Line]
    let ascent: CGFloat
    let descent: CGFloat

    init(item: TextItem, fontName: String) {
        self.item = item
        font = FontCache.font(fontName, size: SchematicStyle.fontSize(index: item.sizeIndex))
        ascent = CTFontGetAscent(font)
        descent = CTFontGetDescent(font)
        // LTspice advances one font size per line.
        let lineHeight = CTFontGetSize(font)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        let ctLines = item.lines.map { CTLineCreateWithAttributedString(NSAttributedString(string: $0, attributes: attributes)) }
        let widths = ctLines.map { CGFloat(CTLineGetTypographicBounds($0, nil, nil, nil)) }

        let count = CGFloat(max(ctLines.count, 1))
        var firstBaseline: CGFloat = switch item.justification.across {
        case .up: ascent
        case .down: -descent - (count - 1) * lineHeight
        case .middle: (ascent - descent) / 2
        }
        // Measured: LTspice draws vertical text about half a descent further right.
        if item.justification.isVertical { firstBaseline += descent / 2 }
        var laidOut: [Line] = []
        for (index, (ctLine, width)) in zip(ctLines, widths).enumerated() {
            let x: CGFloat = switch item.justification.along {
            case .start: 0
            case .end: -width
            case .middle: -width / 2
            }
            laidOut.append(Line(line: ctLine, origin: CGPoint(x: x, y: firstBaseline + CGFloat(index) * lineHeight),
                                width: width))
        }
        lines = laidOut
    }

    /// Typographic width of a single line.
    static func width(of text: String, font: CTFont) -> CGFloat {
        let attributes = [NSAttributedString.Key(kCTFontAttributeName as String): font]
        return CGFloat(CTLineGetTypographicBounds(
            CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes)), nil, nil, nil))
    }

    /// Maps a point in the text frame to schematic coordinates.
    func toSchematic(_ p: CGPoint) -> CGPoint {
        if item.justification.isVertical {
            return CGPoint(x: item.anchor.x + p.y, y: item.anchor.y - p.x)
        }
        return CGPoint(x: item.anchor.x + p.x, y: item.anchor.y + p.y)
    }

    /// Union of the line boxes, in the text frame.
    var frameBounds: CGRect {
        lines.reduce(CGRect.null) { rect, line in
            rect.union(CGRect(x: line.origin.x, y: line.origin.y - ascent, width: line.width, height: ascent + descent))
        }
    }

    /// Bounding box in schematic coordinates.
    var bounds: CGRect {
        let frame = frameBounds
        guard !frame.isNull else { return .null }
        let corners = [CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.maxY)].map(toSchematic)
        return CGRect(x: min(corners[0].x, corners[1].x), y: min(corners[0].y, corners[1].y),
                      width: abs(corners[0].x - corners[1].x), height: abs(corners[0].y - corners[1].y))
    }

    /// Draws into a context whose CTM maps schematic units (y down) to the page.
    func draw(in context: CGContext, color: CGColor) {
        context.saveGState()
        context.setFillColor(color)
        context.translateBy(x: item.anchor.x, y: item.anchor.y)
        if item.justification.isVertical {
            context.rotate(by: -.pi / 2)
        }
        for line in lines {
            context.saveGState()
            context.translateBy(x: line.origin.x, y: line.origin.y)
            context.scaleBy(x: 1, y: -1)
            context.textMatrix = .identity
            context.textPosition = .zero
            CTLineDraw(line.line, context)
            context.restoreGState()
        }
        context.restoreGState()
    }
}

/// CTFont lookups by name are slow enough to matter for schematics with hundreds of labels.
enum FontCache {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var fonts: [String: CTFont] = [:]

    static func font(_ name: String, size: CGFloat) -> CTFont {
        let key = "\(name)|\(size)"
        lock.lock()
        defer { lock.unlock() }
        if let font = fonts[key] { return font }
        let font = CTFontCreateWithName(name as CFString, size, nil)
        fonts[key] = font
        return font
    }
}
