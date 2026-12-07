import CoreGraphics
import Foundation

/// What to draw for a `.raw` file: panes of traces with their axes, laid out like LTspice's waveform viewer.
public struct WaveformPlot: Sendable {
    public struct Axis: Sendable, Equatable {
        public var min: Double
        public var max: Double
        /// Spacing of the axis grid as saved by LTspice (labels may use a multiple of it).
        public var step: Double
        /// Engineering prefix for labels (" " for none).
        public var prefix: Character
        public var decimals: Int
        public var unit: String
        public var log = false
    }

    public struct Trace: Sendable {
        public var label: String
        /// Index into `WaveColor<n>`.
        public var colorIndex: Int
        /// 0 = left axis, 1 = right axis.
        public var axis: Int
        public var x: [Double]
        public var y: [Double]
        public var dashed = false
        /// Point ranges of separate `.step` runs.
        public var runs: [Range<Int>]
    }

    public struct Pane: Sendable {
        public var traces: [Trace] = []
        public var axes: [Axis?] = [nil, nil]
        public var active = false
        public var grid = false
        /// Legend entries (AC traces have a magnitude and a phase curve but one label).
        public var labels: [(String, Int)] = []
    }

    /// Top to bottom.
    public var panes: [Pane] = []
    public var x: Axis
    public var title: String
    /// For `.op` results (a single point): name, value and type of every variable, shown as a table.
    public var operatingPoint: [(name: String, value: Double, type: String)]?

    // MARK: - Building

    public static func build(raw: RawFile, plt: PltFile?) -> WaveformPlot {
        if raw.plotName.lowercased().contains("operating point") || raw.pointCount == 1 {
            let rows = raw.variables.enumerated().map { index, variable in
                (name: variable.name, value: raw.values(index).first ?? .nan, type: variable.type)
            }
            return WaveformPlot(panes: [], x: Axis(min: 0, max: 1, step: 1, prefix: " ", decimals: 0, unit: ""),
                                title: raw.plotName, operatingPoint: rows)
        }
        let xValues = raw.values(0)
        let xUnit = Self.xUnit(raw)
        let evaluator = TraceExpression(raw: raw)
        let section = plt?.section(for: raw.plotName)

        var panes: [Pane] = []
        if let section, !section.panes.isEmpty {
            // LTspice lists panes bottom-up in the .plt file.
            for (fileIndex, saved) in section.panes.enumerated().reversed() {
                var pane = Pane(active: section.activePane == fileIndex, grid: saved.grid)
                for trace in saved.traces {
                    // LTspice silently leaves out traces it can't evaluate (e.g. currents that weren't saved).
                    guard let series = try? evaluator.evaluate(trace.expression) else { continue }
                    pane.labels.append((trace.expression, trace.colorIndex))
                    pane.traces += Self.curves(series, raw: raw, x: xValues, label: trace.expression,
                                               colorIndex: trace.colorIndex, axis: trace.axis)
                }
                for side in 0..<2 {
                    let unit = Self.axisUnit(saved, side: side, raw: raw)
                    let onAxis = pane.traces.filter { $0.axis == side }
                    if onAxis.isEmpty { continue }
                    if raw.isComplex, let settings = saved.y[side], settings.isValid, settings.step > 0 {
                        // AC: the magnitude axis is stored as linear gain with a dB step; the phase axis in degrees.
                        if side == 0 {
                            pane.axes[0] = Axis(min: 20 * log10(Swift.max(settings.min, 1e-300)),
                                                max: 20 * log10(Swift.max(settings.max, 1e-300)),
                                                step: settings.step, prefix: " ", decimals: settings.decimals, unit: "dB")
                        } else {
                            pane.axes[1] = Axis(min: settings.min, max: settings.max, step: settings.step,
                                                prefix: " ", decimals: settings.decimals, unit: "°")
                        }
                    } else if let settings = saved.y[side], settings.isValid, settings.step > 0, !raw.isComplex {
                        pane.axes[side] = Axis(min: settings.min, max: settings.max, step: settings.step,
                                               prefix: settings.prefix, decimals: settings.decimals, unit: unit,
                                               log: saved.yScale[side] == 1)
                    } else {
                        pane.axes[side] = Self.autoscale(onAxis, unit: raw.isComplex ? (side == 0 ? "dB" : "°") : unit)
                    }
                }
                panes.append(pane)
            }
        } else {
            panes = [Self.defaultPane(raw: raw, evaluator: evaluator, x: xValues)]
        }
        if panes.count == 1 { panes[0].active = true }

        let saved = section?.panes.first?.x
        let logX = section?.panes.first?.logX ?? raw.isLogX
        let x: Axis
        if let saved, saved.isValid, saved.step > 0 || (logX && saved.min > 0) {
            x = Axis(min: saved.min, max: saved.max, step: saved.step, prefix: saved.prefix,
                     decimals: saved.decimals, unit: xUnit, log: logX)
        } else {
            let finite = xValues.filter(\.isFinite)
            x = Self.niceAxis(min: finite.min() ?? 0, max: finite.max() ?? 1, unit: xUnit, log: logX,
                              targetTicks: 10, exact: true)
        }
        return WaveformPlot(panes: panes, x: x, title: raw.plotName)
    }

    /// No .plt: all top-level node voltages in one pane (up to the 12 trace colors).
    static func defaultPane(raw: RawFile, evaluator: TraceExpression, x: [Double]) -> Pane {
        var pane = Pane(active: true)
        let voltages = raw.variables.dropFirst().filter {
            $0.type.lowercased() == "voltage" && !$0.name.contains(":") && $0.name.lowercased().hasPrefix("v(")
        }.prefix(12)
        for (k, variable) in voltages.enumerated() {
            guard let series = try? evaluator.evaluate(variable.name) else { continue }
            let color = 2 + k
            pane.labels.append((variable.name, color))
            pane.traces += curves(series, raw: raw, x: x, label: variable.name, colorIndex: color, axis: 0)
        }
        if raw.isComplex {
            pane.axes = [autoscale(pane.traces.filter { $0.axis == 0 }, unit: "dB"),
                         autoscale(pane.traces.filter { $0.axis == 1 }, unit: "°")]
        } else {
            pane.axes[0] = autoscale(pane.traces, unit: "V")
        }
        return pane
    }

    /// One curve for real data; magnitude (dB, left, solid) and phase (°, right, dashed) for AC data.
    static func curves(_ series: TraceExpression.Series, raw: RawFile, x: [Double], label: String,
                       colorIndex: Int, axis: Int) -> [Trace] {
        let runs = raw.steps
        guard raw.isComplex else {
            return [Trace(label: label, colorIndex: colorIndex, axis: axis, x: x, y: series.real, runs: runs)]
        }
        let imaginary = series.imaginary ?? [Double](repeating: 0, count: series.real.count)
        let magnitude = zip(series.real, imaginary).map { 20 * log10(hypot($0, $1)) }
        let phase = zip(series.real, imaginary).map { atan2($1, $0) * 180 / .pi }
        return [Trace(label: label, colorIndex: colorIndex, axis: 0, x: x, y: magnitude, runs: runs),
                Trace(label: label, colorIndex: colorIndex, axis: 1, x: x, y: phase, dashed: true, runs: runs)]
    }

    static func xUnit(_ raw: RawFile) -> String {
        switch raw.variables.first?.type.lowercased() {
        case "time": "s"
        case "frequency": "Hz"
        case "voltage": "V"
        case "current", "device_current": "A"
        default: ""
        }
    }

    static func axisUnit(_ pane: PltFile.Pane, side: Int, raw: RawFile) -> String {
        let expressions = pane.traces.filter { $0.axis == side }.map(\.expression)
        let units = Set(expressions.map(TraceExpression.unit(of:)))
        if units.count == 1, let unit = units.first, !unit.isEmpty { return unit }
        if let named = pane.units.first {
            return named.lowercased() == "ohm" ? "Ω" : named
        }
        return units.first ?? ""
    }

    // MARK: - Axis scaling

    static func autoscale(_ traces: [Trace], unit: String) -> Axis? {
        var low = Double.infinity, high = -Double.infinity
        for trace in traces {
            for value in trace.y where value.isFinite {
                low = Swift.min(low, value)
                high = Swift.max(high, value)
            }
        }
        guard low.isFinite, high.isFinite else { return nil }
        return niceAxis(min: low, max: high, unit: unit, log: false, targetTicks: 8, exact: false)
    }

    /// LTspice-style axis: a 1-2-5 step, range expanded to whole steps (or kept exact for the x axis).
    static func niceAxis(min low: Double, max high: Double, unit: String, log: Bool, targetTicks: Double,
                         exact: Bool) -> Axis {
        var low = low, high = high
        if log, low > 0, high > low {
            return Axis(min: low, max: high, step: 10, prefix: prefix(for: high), decimals: 0, unit: unit, log: true)
        }
        if high - low < Swift.max(abs(high), abs(low)) * 1e-9 || high == low {
            let pad = low == 0 ? 1 : abs(low) * 0.1
            low -= pad
            high += pad
        }
        let rough = (high - low) / targetTicks
        let magnitude = pow(10, floor(log10(rough)))
        let step = [1.0, 2, 5, 10].map { $0 * magnitude }.first { $0 >= rough * 0.999 } ?? 10 * magnitude
        if !exact {
            low = floor(low / step + 1e-9) * step
            high = ceil(high / step - 1e-9) * step
        }
        let prefix = prefix(for: Swift.max(abs(low), abs(high), step))
        let scaled = step / prefixScale(prefix)
        let decimals = scaled >= 1 ? 0 : Int(ceil(-log10(scaled) - 1e-9))
        return Axis(min: low, max: high, step: step, prefix: prefix, decimals: decimals, unit: unit)
    }

    static let prefixes: [(Character, Double)] = [
        ("f", 1e-15), ("p", 1e-12), ("n", 1e-9), ("µ", 1e-6), ("m", 1e-3), (" ", 1), ("K", 1e3), ("M", 1e6),
        ("G", 1e9), ("T", 1e12),
    ]

    static func prefix(for magnitude: Double) -> Character {
        guard magnitude > 0, magnitude.isFinite else { return " " }
        return prefixes.last { $0.1 <= magnitude * 1.0000001 }?.0 ?? "f"
    }

    public static func prefixScale(_ prefix: Character) -> Double {
        switch prefix {
        case "u": 1e-6
        case "k": 1e3
        default: prefixes.first { $0.0 == prefix }?.1 ?? 1
        }
    }

    /// Label text such as "3.44ms", "-0.2A", "6MΩ".
    public static func format(_ value: Double, axis: Axis) -> String {
        let prefix = axis.log ? Self.prefix(for: abs(value)) : axis.prefix
        let scaled = value / prefixScale(prefix)
        let decimals = axis.log ? (abs(scaled) < 1 ? 1 : 0) : axis.decimals
        var text = String(format: "%.\(decimals)f", scaled)
        if text.hasPrefix("-"), Double(text) == 0 { text.removeFirst() }
        let shownPrefix = prefix == " " ? "" : (prefix == "u" ? "µ" : String(prefix))
        return text + shownPrefix + axis.unit
    }
}
