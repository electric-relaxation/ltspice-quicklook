import CoreGraphics

/// Geometry for FLAG and IOPIN graphics, measured from LTspice 17.2.4 screenshots.
enum FlagShapes {
    /// Ground: triangle with its flat side on the connection point, pointing away from the wire.
    static func ground(at point: Point, pointing down: Point) -> CGPath {
        let p = point.cgPoint, d = CGPoint(x: down.x, y: down.y), across = CGPoint(x: -d.y, y: d.x)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: p.x - 14 * across.x, y: p.y - 14 * across.y))
        path.addLine(to: CGPoint(x: p.x + 14 * across.x, y: p.y + 14 * across.y))
        path.addLine(to: CGPoint(x: p.x + 14 * d.x, y: p.y + 14 * d.y))
        path.closeSubpath()
        return path
    }

    /// COM: an open chevron whose tip is the connection point, pointing away from the wire.
    static func common(at point: Point, pointing down: Point) -> CGPath {
        let p = point.cgPoint, d = CGPoint(x: down.x, y: down.y), across = CGPoint(x: -d.y, y: d.x)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: p.x - 14 * d.x - 14 * across.x, y: p.y - 14 * d.y - 14 * across.y))
        path.addLine(to: p)
        path.addLine(to: CGPoint(x: p.x - 14 * d.x + 14 * across.x, y: p.y - 14 * d.y + 14 * across.y))
        return path
    }

    /// Where a flag's text goes.
    enum LabelLayout: Equatable {
        /// Text runs away from the connection in this direction, touching the point.
        case away(Point)
        /// Centered above the point (no single attached wire, or on a horizontal wire).
        case above
        /// Vertical text left of the point (on a vertical wire).
        case leftOfVertical
    }

    /// Text anchor and justification for a label `inset` units from the connection point.
    static func labelText(at point: Point, layout: LabelLayout, inset: CGFloat) -> (CGPoint, Justification) {
        let p = point.cgPoint
        switch layout {
        case .above: return (p, .bottom)
        case .leftOfVertical: return (p, .vBottom)
        case let .away(direction):
            let anchor = CGPoint(x: p.x + CGFloat(direction.x) * inset, y: p.y + CGFloat(direction.y) * inset)
            switch (direction.x, direction.y) {
            case (1, _): return (anchor, .left)
            case (-1, _): return (anchor, .right)
            case (_, 1): return (anchor, .vRight)
            default: return (anchor, .vLeft)
            }
        }
    }

    /// Port tip length and how far the outline extends past the text, in units of font size.
    static let tipLength: CGFloat = 10.5 / 22
    static let portPadding: CGFloat = 6 / 22
    static let globalPadding: CGFloat = 12 / 22
    /// Out ports start their text slightly inside the flat end.
    static let outputTextInset: CGFloat = 2.3 / 22

    /// Distance from the connection point to the start of a port's text.
    static func portTextInset(_ direction: IOPin.Direction, fontSize: CGFloat) -> CGFloat {
        direction == .output ? outputTextInset * fontSize : tipLength * fontSize
    }

    /// Port outline: the text's line box with pointed ends. `away` points from the connection into the label.
    static func port(at point: Point, away: Point, direction: IOPin.Direction, textWidth: CGFloat,
                     lineHeight: CGFloat, fontSize: CGFloat) -> CGPath {
        let tip = tipLength * fontSize
        let length = textWidth + portPadding * fontSize
        let half = lineHeight / 2
        // (u along `away`, v across)
        let outline: [(CGFloat, CGFloat)] = switch direction {
        case .input:
            [(0, 0), (tip, -half), (tip + length, -half), (tip + length, half), (tip, half)]
        case .output:
            [(0, -half), (length, -half), (length + tip, 0), (length, half), (0, half)]
        case .bidirectional:
            [(0, 0), (tip, -half), (tip + length, -half), (2 * tip + length, 0), (tip + length, half), (tip, half)]
        }
        return polygon(outline, at: point, away: away)
    }

    /// Dashed box drawn around global ("$G_") net labels.
    static func globalBox(at point: Point, layout: LabelLayout, textWidth: CGFloat, lineHeight: CGFloat,
                          fontSize: CGFloat) -> CGPath {
        let pad = globalPadding * fontSize
        let half = lineHeight / 2
        switch layout {
        case let .away(direction):
            return polygon([(0, -half), (textWidth + pad, -half), (textWidth + pad, half), (0, half)],
                           at: point, away: direction)
        case .above:
            let p = point.cgPoint
            return CGPath(rect: CGRect(x: p.x - textWidth / 2 - pad / 2, y: p.y - lineHeight,
                                       width: textWidth + pad, height: lineHeight), transform: nil)
        case .leftOfVertical:
            let p = point.cgPoint
            return CGPath(rect: CGRect(x: p.x - lineHeight, y: p.y - textWidth / 2 - pad / 2,
                                       width: lineHeight, height: textWidth + pad), transform: nil)
        }
    }

    private static func polygon(_ points: [(CGFloat, CGFloat)], at point: Point, away: Point) -> CGPath {
        let p = point.cgPoint
        let ax = CGFloat(away.x), ay = CGFloat(away.y)
        let path = CGMutablePath()
        path.addLines(between: points.map { u, v in CGPoint(x: p.x + u * ax - v * ay, y: p.y + u * ay + v * ax) })
        path.closeSubpath()
        return path
    }

    /// Filled logo outline for a symbol TEXT of "LT" or "ADI", placed at `anchor`.
    static func logo(_ text: String, at anchor: CGPoint) -> (CGPath, CGColor)? {
        let polygons: [[CGPoint]]
        let color: CGColor
        switch text {
        case "LT":
            polygons = LogoOutlines.lt
            color = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        case "ADI":
            polygons = LogoOutlines.adi
            color = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
        default:
            return nil
        }
        let path = CGMutablePath()
        let transform = CGAffineTransform(translationX: anchor.x, y: anchor.y)
        for polygon in polygons {
            path.addLines(between: polygon, transform: transform)
            path.closeSubpath()
        }
        return (path, color)
    }
}
