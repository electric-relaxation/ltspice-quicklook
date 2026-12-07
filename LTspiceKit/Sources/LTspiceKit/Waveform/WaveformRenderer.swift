import CoreGraphics
import CoreText
import Foundation

/// Colors and line settings for the waveform viewer (LTspice prefs `WaveColor0…13`, `GridColor`,
/// `InActiveAxisColor`, `PlotLineThickness`).
public struct WaveformStyle: @unchecked Sendable {
    /// LTspice 17.2.4 defaults: background, axis, then 12 trace colors.
    public static let defaultWaveColorRefs: [Int] = [
        0x000000, 0xAFAFAF, 0x00FF00, 0xFF0000, 0x0000FF, 0xAFAF00, 0xFF00FF, 0x808080,
        0x008000, 0xAF0000, 0x0080AF, 0x800080, 0x000080, 0x00AFAF,
    ]

    public var colors: [CGColor]
    public var grid: CGColor
    public var inactiveAxis: CGColor
    public var lineWidth: CGFloat
    public var fontName = "Menlo"
    public var fontSize: CGFloat = 14

    public static var standard: WaveformStyle {
        WaveformStyle(colors: defaultWaveColorRefs.map(LTspicePreferences.colorFromCOLORREF),
                      grid: LTspicePreferences.colorFromCOLORREF(0x969696),
                      inactiveAxis: LTspicePreferences.colorFromCOLORREF(0x969696), lineWidth: 1)
    }

    public static func fromPreferences() -> WaveformStyle {
        let colors = defaultWaveColorRefs.enumerated().map { index, fallback in
            LTspicePreferences.color("WaveColor\(index)", default: fallback)
        }
        return WaveformStyle(colors: colors,
                             grid: LTspicePreferences.color("GridColor", default: 0x969696),
                             inactiveAxis: LTspicePreferences.color("InActiveAxisColor", default: 0x969696),
                             lineWidth: CGFloat(max(1, LTspicePreferences.integer("PlotLineThickness") ?? 1)))
    }

    public var background: CGColor { colors[0] }
    public var axis: CGColor { colors[1] }

    /// Trace color by `.plt` color index (2…13), cycling for larger indices.
    public func trace(_ index: Int) -> CGColor {
        colors[2 + ((index - 2) % 12 + 12) % 12]
    }
}

/// Draws a `WaveformPlot` like LTspice's waveform window: black background, framed panes stacked
/// vertically, trace names above each pane in the trace color, Menlo tick labels.
public struct WaveformRenderer: WaveformPreview {
    public var plot: WaveformPlot
    public var style: WaveformStyle
    public var pageSize: CGSize

    /// Layout in points, measured from LTspice: room above each pane for trace names, below the last for x labels.
    static let labelRow: CGFloat = 16.5
    static let bottomRow: CGFloat = 24.5
    static let tickLength: CGFloat = 7

    public init(plot: WaveformPlot, style: WaveformStyle, pageSize: CGSize? = nil) {
        self.plot = plot
        self.style = style
        let paneCount = CGFloat(max(plot.panes.count, 1))
        if let rows = plot.operatingPoint {
            self.pageSize = pageSize ?? CGSize(width: 640, height: 70 + 18 * CGFloat(rows.count))
        } else {
            self.pageSize = pageSize ?? CGSize(width: 1000, height: min(1100, max(560, 110 + 150 * paneCount)))
        }
    }

    private var font: CTFont { FontCache.font(style.fontName, size: style.fontSize) }

    // MARK: - Layout

    struct Layout {
        var paneRects: [CGRect]
        var leftLabelWidth: CGFloat
    }

    func layout() -> Layout {
        let labelFont = font
        var leftWidth: CGFloat = 0, rightWidth: CGFloat = 0
        for pane in plot.panes {
            if let axis = pane.axes[0] {
                leftWidth = max(leftWidth, ticks(for: axis, length: 100).map { textWidth(WaveformPlot.format($0, axis: axis), labelFont) }.max() ?? 0)
            }
            if let axis = pane.axes[1] {
                rightWidth = max(rightWidth, ticks(for: axis, length: 100).map { textWidth(WaveformPlot.format($0, axis: axis), labelFont) }.max() ?? 0)
            }
        }
        let left = max(leftWidth + Self.tickLength + 2, 26)
        let right = rightWidth > 0 ? rightWidth + Self.tickLength + 14 : 26
        let count = CGFloat(max(plot.panes.count, 1))
        let paneHeight = (pageSize.height - Self.bottomRow - count * Self.labelRow) / count
        var rects: [CGRect] = []
        for index in 0..<max(plot.panes.count, 1) {
            let top = Self.labelRow + CGFloat(index) * (paneHeight + Self.labelRow)
            rects.append(CGRect(x: left, y: top, width: pageSize.width - left - right, height: paneHeight))
        }
        return Layout(paneRects: rects, leftLabelWidth: leftWidth)
    }

    // MARK: - Ticks

    /// Tick values: the saved grid step, multiplied by 1, 2, 5, 10… until the labels fit.
    func ticks(for axis: WaveformPlot.Axis, length: CGFloat, minimumSpacing: CGFloat = 16.5) -> [Double] {
        if axis.log {
            var values: [Double] = []
            var decade = pow(10, floor(log10(axis.min) + 1e-9))
            while decade <= axis.max * 1.000001 {
                if decade >= axis.min * 0.999999 { values.append(decade) }
                decade *= 10
            }
            return values
        }
        guard axis.step > 0, axis.max > axis.min else { return [axis.min] }
        let span = axis.max - axis.min
        for multiple in [1.0, 2, 5, 10, 20, 50, 100, 200, 500, 1000] {
            let step = axis.step * multiple
            let count = floor(span / step + 1e-9)
            if count == 0 || length / count >= minimumSpacing || multiple == 1000 {
                return (0...Int(count)).map { axis.min + Double($0) * step }
            }
        }
        return [axis.min, axis.max]
    }

    // MARK: - Drawing

    /// Draws into a context whose origin is the page's bottom-left corner.
    public func draw(in context: CGContext) {
        context.saveGState()
        context.setFillColor(style.background)
        context.fill(CGRect(origin: .zero, size: pageSize))
        // Work top-down like the schematic renderer.
        context.translateBy(x: 0, y: pageSize.height)
        context.scaleBy(x: 1, y: -1)

        if let rows = plot.operatingPoint {
            drawOperatingPoint(rows, context: context)
            context.restoreGState()
            return
        }
        let layout = layout()
        for (index, pane) in plot.panes.enumerated() {
            let rect = layout.paneRects[index]
            let axisColor = pane.active ? style.axis : style.inactiveAxis
            if pane.grid { drawGrid(pane, in: rect, context: context) }
            drawTraces(pane, in: rect, context: context)
            context.setStrokeColor(axisColor)
            context.setLineWidth(1)
            context.setLineDash(phase: 0, lengths: [])
            context.stroke(rect.insetBy(dx: 0.5, dy: 0.5))
            drawTraceNames(pane, in: rect, context: context)
            for side in 0..<2 {
                if let axis = pane.axes[side] { drawYAxis(axis, side: side, in: rect, color: axisColor, context: context) }
            }
            if index == plot.panes.count - 1 {
                drawXAxis(in: rect, color: axisColor, context: context)
            }
        }
        if plot.panes.isEmpty, let rect = layout.paneRects.first {
            context.setStrokeColor(style.axis)
            context.stroke(rect)
            drawXAxis(in: rect, color: style.axis, context: context)
        }
        context.restoreGState()
    }

    private func xPosition(_ value: Double, in rect: CGRect) -> CGFloat {
        let axis = plot.x
        if axis.log {
            guard value > 0 else { return rect.minX }
            return rect.minX + CGFloat((log10(value) - log10(axis.min)) / (log10(axis.max) - log10(axis.min))) * rect.width
        }
        return rect.minX + CGFloat((value - axis.min) / (axis.max - axis.min)) * rect.width
    }

    private func yPosition(_ value: Double, axis: WaveformPlot.Axis, in rect: CGRect) -> CGFloat {
        if axis.log {
            guard value > 0 else { return rect.maxY }
            return rect.maxY - CGFloat((log10(value) - log10(axis.min)) / (log10(axis.max) - log10(axis.min))) * rect.height
        }
        return rect.maxY - CGFloat((value - axis.min) / (axis.max - axis.min)) * rect.height
    }

    /// Min/max envelope per half-point column, so huge transients draw quickly and stay faithful.
    private func drawTraces(_ pane: WaveformPlot.Pane, in rect: CGRect, context: CGContext) {
        context.saveGState()
        context.clip(to: rect)
        // Measured: LTspice traces are 1.5 pt per PlotLineThickness step.
        context.setLineWidth(style.lineWidth * 1.5)
        context.setLineJoin(.round)
        context.setLineCap(.round)
        let columns = max(Int(rect.width * 2), 1)
        for trace in pane.traces {
            guard let axis = pane.axes[trace.axis] else { continue }
            context.setStrokeColor(style.trace(trace.colorIndex))
            context.setLineDash(phase: 0, lengths: trace.dashed ? [3, 3] : [])
            for run in trace.runs {
                let path = CGMutablePath()
                var column = Int.min
                var first = 0.0, last = 0.0, low = 0.0, high = 0.0
                var started = false
                func flush() {
                    guard column != Int.min else { return }
                    let x = rect.minX + (CGFloat(column) + 0.5) / 2
                    let points = [first, low, high, last].map { CGPoint(x: x, y: yPosition($0, axis: axis, in: rect)) }
                    if started { path.addLine(to: points[0]) } else { path.move(to: points[0]); started = true }
                    for point in points.dropFirst() { path.addLine(to: point) }
                }
                for i in run where i < trace.x.count && i < trace.y.count {
                    let value = trace.y[i]
                    guard value.isFinite else { continue }
                    let position = xPosition(trace.x[i], in: rect)
                    let c = Int(((position - rect.minX) * 2).rounded(.down))
                    guard c >= -1, c <= columns else { continue }
                    if c != column {
                        flush()
                        column = c
                        first = value; last = value; low = value; high = value
                    } else {
                        last = value
                        low = min(low, value)
                        high = max(high, value)
                    }
                }
                flush()
                context.addPath(path)
                context.strokePath()
            }
        }
        context.restoreGState()
    }

    /// Dotted grid (`GridStyle: 1`) at the y ticks of the first axis and the x ticks, plus 2…9 within log decades.
    private func drawGrid(_ pane: WaveformPlot.Pane, in rect: CGRect, context: CGContext) {
        context.saveGState()
        context.setStrokeColor(style.grid)
        context.setLineWidth(1)
        context.setLineCap(.butt)
        context.setLineDash(phase: 0, lengths: [3, 3])
        if let axis = pane.axes[0] ?? pane.axes[1] {
            for value in ticks(for: axis, length: rect.height) {
                let y = yPosition(value, axis: axis, in: rect)
                guard y > rect.minY + 0.5, y < rect.maxY - 0.5 else { continue }
                context.move(to: CGPoint(x: rect.minX, y: y))
                context.addLine(to: CGPoint(x: rect.maxX, y: y))
            }
        }
        var xs = ticks(for: plot.x, length: rect.width, minimumSpacing: 40)
        if plot.x.log {
            xs = xs.flatMap { decade in (1...9).map { Double($0) * decade } }
                .filter { $0 >= plot.x.min * 0.999999 && $0 <= plot.x.max * 1.000001 }
        }
        for value in xs {
            let x = xPosition(value, in: rect)
            guard x > rect.minX + 0.5, x < rect.maxX - 0.5 else { continue }
            context.move(to: CGPoint(x: x, y: rect.minY))
            context.addLine(to: CGPoint(x: x, y: rect.maxY))
        }
        context.strokePath()
        context.restoreGState()
    }

    private func drawTraceNames(_ pane: WaveformPlot.Pane, in rect: CGRect, context: CGContext) {
        let count = CGFloat(pane.labels.count)
        for (index, (name, color)) in pane.labels.enumerated() {
            let center = rect.minX + rect.width * (CGFloat(index) + 0.5) / count
            drawText(name, at: CGPoint(x: center, y: rect.minY - 3), horizontal: .center, vertical: .baseline,
                     color: style.trace(color), context: context)
        }
    }

    private func drawYAxis(_ axis: WaveformPlot.Axis, side: Int, in rect: CGRect, color: CGColor, context: CGContext) {
        context.setStrokeColor(color)
        context.setLineWidth(1)
        context.setLineDash(phase: 0, lengths: [])
        let edge = side == 0 ? rect.minX : rect.maxX
        let direction: CGFloat = side == 0 ? -1 : 1
        for value in ticks(for: axis, length: rect.height) {
            let y = yPosition(value, axis: axis, in: rect)
            context.move(to: CGPoint(x: edge, y: y))
            context.addLine(to: CGPoint(x: edge + direction * Self.tickLength, y: y))
            context.strokePath()
            drawText(WaveformPlot.format(value, axis: axis), at: CGPoint(x: edge + direction * (Self.tickLength + 1), y: y),
                     horizontal: side == 0 ? .right : .left, vertical: .center, color: color, context: context)
        }
    }

    private func drawXAxis(in rect: CGRect, color: CGColor, context: CGContext) {
        context.setStrokeColor(color)
        context.setLineWidth(1)
        let axis = plot.x
        let font = font
        let widest = ticks(for: axis, length: rect.width).map { textWidth(WaveformPlot.format($0, axis: axis), font) }.max() ?? 60
        for value in ticks(for: axis, length: rect.width, minimumSpacing: widest + 14) {
            let x = xPosition(value, in: rect)
            context.move(to: CGPoint(x: x, y: rect.maxY))
            context.addLine(to: CGPoint(x: x, y: rect.maxY + Self.tickLength))
            context.strokePath()
            drawText(WaveformPlot.format(value, axis: axis), at: CGPoint(x: x, y: rect.maxY + Self.tickLength + 1),
                     horizontal: .center, vertical: .top, color: color, context: context)
        }
    }

    /// `.op` results as LTspice lists them: "--- Operating Point ---", then name, value and type columns.
    private func drawOperatingPoint(_ rows: [(name: String, value: Double, type: String)], context: CGContext) {
        let font = font
        let nameWidth = (rows.map { textWidth($0.name + ":", font) }.max() ?? 0) + 24
        let valueWidth = (rows.map { textWidth(Self.formatOperatingPoint($0.value), font) }.max() ?? 0) + 24
        drawText("--- Operating Point ---", at: CGPoint(x: pageSize.width / 2, y: 20), horizontal: .center, vertical: .top,
                 color: style.axis, context: context)
        for (index, row) in rows.enumerated() {
            let y = 56 + CGFloat(index) * 18
            drawText(row.name + ":", at: CGPoint(x: 24, y: y), horizontal: .left, vertical: .top, color: style.axis, context: context)
            drawText(Self.formatOperatingPoint(row.value), at: CGPoint(x: 24 + nameWidth + valueWidth - 24, y: y),
                     horizontal: .right, vertical: .top, color: style.axis, context: context)
            drawText(row.type, at: CGPoint(x: 24 + nameWidth + valueWidth, y: y), horizontal: .left, vertical: .top,
                     color: style.inactiveAxis, context: context)
        }
    }

    static func formatOperatingPoint(_ value: Double) -> String {
        guard value.isFinite else { return "?" }
        return String(format: "%g", value == 0 ? 0 : value)
    }

    // MARK: - Text

    enum Horizontal { case left, center, right }
    enum Vertical { case top, center, baseline }

    private func textWidth(_ text: String, _ font: CTFont) -> CGFloat {
        TextLayout.width(of: text, font: font)
    }

    private func drawText(_ text: String, at point: CGPoint, horizontal: Horizontal, vertical: Vertical,
                          color: CGColor, context: CGContext) {
        let font = font
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
        let x = switch horizontal {
        case .left: point.x
        case .center: point.x - width / 2
        case .right: point.x - width
        }
        let baseline = switch vertical {
        case .top: point.y + ascent
        case .center: point.y + (ascent - descent) / 2
        case .baseline: point.y
        }
        context.saveGState()
        context.setFillColor(color)
        context.translateBy(x: x, y: baseline)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()
    }
}

/// Entry point used by the Quick Look extension and the CLI.
public enum WaveformRendering {
    public static func preview(for url: URL, style: WaveformStyle, pageSize: CGSize? = nil) throws -> any WaveformPreview {
        guard url.pathExtension.lowercased() == "plt" else {
            return try renderer(for: url, style: style, pageSize: pageSize)
        }
        let rawURL = companion(to: url, withExtension: "raw")
        let raw: RawFile
        do {
            raw = try RawFile(contentsOf: rawURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return try PlotSettingsFilePreview(url: url)
        }
        let settings = try PltFile(contentsOf: url)
        return WaveformRenderer(plot: .build(raw: raw, plt: settings), style: style, pageSize: pageSize)
    }

    public static func renderer(for url: URL, style: WaveformStyle, pageSize: CGSize? = nil) throws -> WaveformRenderer {
        let raw = try RawFile(contentsOf: url)
        let pltURL = companion(to: url, withExtension: "plt")
        let plt = try? PltFile(contentsOf: pltURL)
        return WaveformRenderer(plot: WaveformPlot.build(raw: raw, plt: plt), style: style, pageSize: pageSize)
    }

    private static func companion(to url: URL, withExtension ext: String) -> URL {
        let stem = url.deletingPathExtension()
        let candidate = stem.appendingPathExtension(ext)
        let folder = url.deletingLastPathComponent()
        // On case-sensitive volumes the companion may have an uppercase or mixed-case extension.
        guard !FileManager.default.fileExists(atPath: candidate.path), SymbolResolver.isCaseSensitive(folder),
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path),
              let match = names.sorted().first(where: {
                  let name = $0 as NSString
                  return name.deletingPathExtension == stem.lastPathComponent && name.pathExtension.lowercased() == ext
              }) else { return candidate }
        return folder.appendingPathComponent(match)
    }
}
