import Foundation

/// LTspice plot settings (`.plt`, saved next to the `.raw`): which traces go in which pane and the axis ranges.
///
/// One `[Analysis Name] { … }` section per analysis type. Each pane is a `{ … }` block with
/// `traces: n {id,axis,"expr"} …`, `X: (prefix,decimals,min,step,max)`, `Y[0]`/`Y[1]` likewise, unit lines
/// (`Volts:`, `Amps:`, `Units: "W" (…)`) and `Log: x y0 y1`. Anything after the last closing brace is ignored
/// (macOS LTspice sometimes leaves garbage there).
public struct PltFile: Sendable {
    public struct AxisSettings: Sendable, Equatable {
        public var prefix: Character
        public var decimals: Int
        public var min: Double
        public var step: Double
        public var max: Double

        /// Y[1] of a pane without a right axis is stored as (_, 0, 1e308, 0, -1e308).
        /// Logarithmic axes store a zero step.
        public var isValid: Bool { min < max && step >= 0 && min.isFinite && max.isFinite }
    }

    public struct Trace: Sendable, Equatable {
        /// Low byte selects the color (`WaveColor<n>`).
        public var id: Int
        /// 0 = left axis, 1 = right axis.
        public var axis: Int
        public var expression: String

        public var colorIndex: Int { id & 0xFF }
    }

    public struct Pane: Sendable {
        public var traces: [Trace] = []
        public var x: AxisSettings?
        public var y: [AxisSettings?] = [nil, nil]
        /// Explicit unit names for expression traces, e.g. "W", "ohm".
        public var units: [String] = []
        public var logX = false
        /// Per Y axis: 0 linear, 1 logarithmic, 2 decibels.
        public var yScale = [0, 0]
        /// `GridStyle: 1` draws a dotted grid.
        public var grid = false
    }

    public struct Section: Sendable {
        public var analysis: String
        public var panes: [Pane] = []
        /// Index (in file order) of the pane that had focus; its axes are drawn brighter.
        public var activePane: Int?
    }

    public var sections: [Section] = []

    public init(contentsOf url: URL) throws {
        self.init(text: TextDecoding.decode(try Data(contentsOf: url)))
    }

    public init(text: String) {
        var scanner = Substring(text)
        while let open = scanner.firstIndex(of: "[") {
            guard let close = scanner[open...].firstIndex(of: "]"),
                  let brace = scanner[close...].firstIndex(of: "{"),
                  let end = Self.matchingBrace(in: scanner, from: brace) else { break }
            var section = Section(analysis: String(scanner[scanner.index(after: open)..<close]))
            var body = scanner[scanner.index(after: brace)..<end]
            if let active = body.range(of: "Active Pane:") {
                section.activePane = Int(body[active.upperBound...].prefix(while: { $0 != "\n" && $0 != "{" })
                    .trimmingCharacters(in: .whitespaces))
            }
            while let paneOpen = body.firstIndex(of: "{"), let paneClose = Self.matchingBrace(in: body, from: paneOpen) {
                section.panes.append(Self.parsePane(body[body.index(after: paneOpen)..<paneClose]))
                body = body[body.index(after: paneClose)...]
            }
            sections.append(section)
            scanner = scanner[scanner.index(after: end)...]
        }
    }

    /// The section for a raw file's `Plotname` (e.g. "Transient Analysis").
    public func section(for plotName: String) -> Section? {
        sections.first { $0.analysis.caseInsensitiveCompare(plotName) == .orderedSame }
            ?? sections.first { plotName.lowercased().hasPrefix($0.analysis.lowercased().prefix(4)) }
    }

    private static func matchingBrace(in text: Substring, from open: Substring.Index) -> Substring.Index? {
        var depth = 0
        var inString = false
        var index = open
        while index < text.endIndex {
            let character = text[index]
            if character == "\"" { inString.toggle() }
            if !inString {
                if character == "{" { depth += 1 }
                if character == "}" {
                    depth -= 1
                    if depth == 0 { return index }
                }
            }
            index = text.index(after: index)
        }
        return nil
    }

    private static func parsePane(_ body: Substring) -> Pane {
        var pane = Pane()
        if let tracesStart = body.range(of: "traces:") {
            var rest = body[tracesStart.upperBound...]
            while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}"),
                  rest[..<open].allSatisfy({ $0.isWhitespace || $0.isNumber }) {
                let inner = rest[rest.index(after: open)..<close]
                let parts = inner.split(separator: ",", maxSplits: 2)
                if parts.count == 3, let id = Int(parts[0].trimmingCharacters(in: .whitespaces)),
                   let axis = Int(parts[1].trimmingCharacters(in: .whitespaces)) {
                    let expression = parts[2].trimmingCharacters(in: .whitespaces)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                    pane.traces.append(Trace(id: id, axis: axis, expression: expression))
                }
                rest = rest[rest.index(after: close)...]
                // Stop at the next keyword (e.g. "X:").
                if let next = rest.firstIndex(where: { !$0.isWhitespace }), rest[next] != "{" { break }
            }
        }
        for line in body.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("X:") {
                pane.x = axis(from: trimmed)
            } else if trimmed.hasPrefix("Y[0]:") {
                pane.y[0] = axis(from: trimmed)
            } else if trimmed.hasPrefix("Y[1]:") {
                pane.y[1] = axis(from: trimmed)
            } else if trimmed.hasPrefix("Units:"), let quote = trimmed.firstIndex(of: "\""),
                      let endQuote = trimmed[trimmed.index(after: quote)...].firstIndex(of: "\"") {
                pane.units.append(String(trimmed[trimmed.index(after: quote)..<endQuote]))
            } else if trimmed.hasPrefix("Log:") {
                let flags = trimmed.dropFirst(4).split(separator: " ").compactMap { Int($0) }
                if flags.count >= 1 { pane.logX = flags[0] != 0 }
                if flags.count >= 3 { pane.yScale = [flags[1], flags[2]] }
            } else if trimmed.hasPrefix("GridStyle:") {
                pane.grid = (Int(trimmed.dropFirst(10).trimmingCharacters(in: .whitespaces)) ?? 0) != 0
            }
        }
        return pane
    }

    /// Parses "(prefix,decimals,min,step,max)" such as "('m',2,0.00344,2e-05,0.0036)".
    static func axis(from line: String) -> AxisSettings? {
        guard let open = line.firstIndex(of: "("), let close = line.lastIndex(of: ")") else { return nil }
        let fields = line[line.index(after: open)..<close].split(separator: ",", omittingEmptySubsequences: false)
        guard fields.count >= 5 else { return nil }
        let prefixField = fields[0].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "'"))
        let numbers = fields.suffix(4).map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard let decimals = numbers[0], let min = numbers[1], let step = numbers[2], let max = numbers[3] else { return nil }
        return AxisSettings(prefix: prefixField.first ?? " ", decimals: Int(decimals), min: min, step: step, max: max)
    }
}
