import CoreGraphics
import Foundation

/// Draws a `SchematicScene` the way LTspice displays it.
///
/// Geometry, text, junctions and pin squares scale with zoom; line widths and dash lengths are
/// fixed in screen points, as in LTspice.
public struct SchematicRenderer: Sendable {
    public var scene: SchematicScene
    public var style: SchematicStyle
    /// Blank space around the content, in schematic units.
    public var margin: CGFloat = 24

    public init(scene: SchematicScene, style: SchematicStyle) {
        self.scene = scene
        self.style = style
    }

    public var contentRect: CGRect {
        let bounds = scene.bounds.isNull ? CGRect(x: 0, y: 0, width: 100, height: 100) : scene.bounds
        return bounds.insetBy(dx: -margin, dy: -margin)
    }

    public func pageSize(zoom: CGFloat) -> CGSize {
        CGSize(width: (contentRect.width * zoom).rounded(.up), height: (contentRect.height * zoom).rounded(.up))
    }

    /// Zoom (points per schematic unit) that fits the content in `size`, capped at `maxZoom`.
    public func fitZoom(in size: CGSize, maxZoom: CGFloat = 1.35, minZoom: CGFloat = 0.2) -> CGFloat {
        let rect = contentRect
        let zoom = min(size.width / rect.width, size.height / rect.height, maxZoom)
        return max(zoom, minZoom)
    }

    /// Draws the page into a context whose origin is the page's bottom-left corner (PDF/bitmap convention).
    public func draw(in context: CGContext, zoom: CGFloat) {
        let page = pageSize(zoom: zoom)
        context.saveGState()
        context.setFillColor(style.color(.background))
        context.fill(CGRect(origin: .zero, size: page))

        let rect = contentRect
        context.translateBy(x: 0, y: page.height)
        context.scaleBy(x: zoom, y: -zoom)
        context.translateBy(x: -rect.minX, y: -rect.minY)
        let unit = 1 / zoom
        let lineWidth = style.penWidth * unit

        context.setLineJoin(.round)
        for shape in scene.shapes {
            if let fill = shape.fillColor ?? shape.fill.map(style.color) {
                context.addPath(shape.path)
                context.setFillColor(fill)
                context.fillPath(using: .evenOdd)
            }
            guard let stroke = shape.stroke else { continue }
            context.addPath(shape.path)
            context.setStrokeColor(style.color(stroke))
            context.setLineWidth(lineWidth)
            if let dashes = SchematicStyle.dashPattern(style: shape.lineStyle) {
                context.setLineCap(.butt)
                context.setLineDash(phase: 0, lengths: dashes.map { $0 * unit })
            } else {
                context.setLineCap(.round)
                context.setLineDash(phase: 0, lengths: [])
            }
            context.strokePath()
        }
        context.setLineDash(phase: 0, lengths: [])

        let junction = SchematicScene.junctionSize
        context.setFillColor(style.color(.junction))
        for point in scene.junctions {
            context.fill(CGRect(x: CGFloat(point.x) - junction / 2, y: CGFloat(point.y) - junction / 2,
                                width: junction, height: junction))
        }

        let square = SchematicScene.pinSquareSize
        context.setLineWidth(lineWidth)
        context.setStrokeColor(style.color(.unconnectedPin))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        for point in scene.unconnectedPoints {
            let box = CGRect(x: CGFloat(point.x) - square / 2, y: CGFloat(point.y) - square / 2,
                             width: square, height: square)
            context.fill(box)
            context.stroke(box)
        }

        for item in scene.texts {
            TextLayout(item: item, fontName: style.fontName).draw(in: context, color: style.color(item.role))
        }
        context.restoreGState()
    }
}

/// Convenience entry points used by the Quick Look extension and the CLI.
public enum SchematicRendering {
    public static func renderer(for url: URL, resolver: SymbolResolver, style: SchematicStyle) throws -> SchematicRenderer {
        let document = try ASCParser.parse(contentsOf: url)
        let scene = SchematicScene.build(document: document, schematicURL: url, resolver: resolver,
                                         fontName: style.fontName)
        return SchematicRenderer(scene: scene, style: style)
    }
}
