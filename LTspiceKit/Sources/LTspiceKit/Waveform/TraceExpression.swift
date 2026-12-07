import Foundation

/// Evaluates LTspice waveform expressions such as `V(out)`, `V(a,b)`, `-V(in)*I(V1)` or `db(V(out)/V(in))`
/// over every point of a raw file. Values are complex so the same code serves AC analyses.
public struct TraceExpression {
    public struct Series: Sendable {
        public var real: [Double]
        public var imaginary: [Double]?

        static func constant(_ value: Double, count: Int) -> Series {
            Series(real: [Double](repeating: value, count: count), imaginary: nil)
        }
    }

    public enum EvaluationError: Error { case syntax, unknownSignal(String), unknownFunction(String) }

    let raw: RawFile
    private var tokens: [Token] = []
    private var position = 0

    public init(raw: RawFile) {
        self.raw = raw
    }

    public func evaluate(_ expression: String) throws -> Series {
        var parser = self
        parser.tokens = try Self.tokenize(expression)
        parser.position = 0
        let result = try parser.parseSum()
        guard parser.position == parser.tokens.count else { throw EvaluationError.syntax }
        return result
    }

    /// Physical unit of an expression ("V", "A", "W", "Ω", or "" when unknown).
    public static func unit(of expression: String) -> String {
        let compact = expression.replacingOccurrences(of: " ", with: "").uppercased()
        let voltages = compact.components(separatedBy: "V(").count - 1
        let currents = compact.components(separatedBy: "I(").count - 1 + compact.components(separatedBy: "IX(").count - 1
        if compact.contains("*"), voltages > 0, currents > 0 { return "W" }
        if compact.contains("/"), voltages > 0, currents > 0 { return "Ω" }
        if currents > 0, voltages == 0 { return "A" }
        if voltages > 0 { return "V" }
        return ""
    }

    // MARK: - Tokens

    enum Token: Equatable {
        case number(Double)
        case name(String)
        case signal(String)          // complete "V(a,b)" / "I(R1)" text
        case symbol(String)
    }

    static func tokenize(_ text: String) throws -> [Token] {
        var tokens: [Token] = []
        let characters = Array(text)
        var i = 0
        while i < characters.count {
            let c = characters[i]
            if c.isWhitespace { i += 1; continue }
            if c.isNumber || (c == "." && i + 1 < characters.count && characters[i + 1].isNumber) {
                var j = i
                while j < characters.count, characters[j].isNumber || characters[j] == "." { j += 1 }
                if j < characters.count, characters[j] == "e" || characters[j] == "E",
                   j + 1 < characters.count, characters[j + 1].isNumber || characters[j + 1] == "-" || characters[j + 1] == "+" {
                    j += 2
                    while j < characters.count, characters[j].isNumber { j += 1 }
                }
                var value = Double(String(characters[i..<j])) ?? 0
                var k = j
                while k < characters.count, characters[k].isLetter || characters[k] == "µ" { k += 1 }
                value *= suffixScale(String(characters[j..<k]).lowercased())
                tokens.append(.number(value))
                i = k
            } else if c.isLetter || c == "_" {
                var j = i
                while j < characters.count, characters[j].isLetter || characters[j].isNumber || characters[j] == "_" { j += 1 }
                let name = String(characters[i..<j])
                let lowered = name.lowercased()
                if j < characters.count, characters[j] == "(", signalKinds.contains(lowered) {
                    guard let close = characters[j...].firstIndex(of: ")") else { throw EvaluationError.syntax }
                    tokens.append(.signal(name + String(characters[j...close])))
                    i = close + 1
                } else {
                    tokens.append(.name(name))
                    i = j
                }
            } else if c == "*" && i + 1 < characters.count && characters[i + 1] == "*" {
                tokens.append(.symbol("^"))
                i += 2
            } else if "+-*/^(),".contains(c) {
                tokens.append(.symbol(String(c)))
                i += 1
            } else {
                throw EvaluationError.syntax
            }
        }
        return tokens
    }

    /// Names that take node/device arguments rather than expressions.
    static let signalKinds: Set<String> = ["v", "i", "ix", "ib", "ic", "ie", "ig", "id", "is", "ip"]

    static func suffixScale(_ suffix: String) -> Double {
        if suffix.hasPrefix("meg") { return 1e6 }
        switch suffix.first {
        case "f": return 1e-15
        case "p": return 1e-12
        case "n": return 1e-9
        case "u", "µ": return 1e-6
        case "m": return 1e-3
        case "k": return 1e3
        case "g": return 1e9
        case "t": return 1e12
        default: return 1
        }
    }

    // MARK: - Parser

    private mutating func peek() -> Token? { position < tokens.count ? tokens[position] : nil }

    private mutating func consume(_ symbol: String) -> Bool {
        if peek() == .symbol(symbol) { position += 1; return true }
        return false
    }

    private mutating func parseSum() throws -> Series {
        var value = try parseProduct()
        while true {
            if consume("+") { value = combine(value, try parseProduct(), +, complexAdd) }
            else if consume("-") { value = combine(value, try parseProduct(), -, complexSubtract) }
            else { return value }
        }
    }

    private mutating func parseProduct() throws -> Series {
        var value = try parseUnary()
        while true {
            if consume("*") { value = combine(value, try parseUnary(), *, complexMultiply) }
            else if consume("/") { value = combine(value, try parseUnary(), /, complexDivide) }
            else { return value }
        }
    }

    private mutating func parseUnary() throws -> Series {
        if consume("-") { return negate(try parseUnary()) }
        if consume("+") { return try parseUnary() }
        return try parsePower()
    }

    private mutating func parsePower() throws -> Series {
        let base = try parsePrimary()
        if consume("^") {
            let exponent = try parseUnary()
            return Series(real: zip(base.real, exponent.real).map { pow($0, $1) }, imaginary: nil)
        }
        return base
    }

    private mutating func parsePrimary() throws -> Series {
        guard let token = peek() else { throw EvaluationError.syntax }
        position += 1
        switch token {
        case let .number(value):
            return .constant(value, count: raw.pointCount)
        case let .signal(text):
            return try signal(text)
        case let .name(name):
            if consume("(") {
                var arguments = [try parseSum()]
                while consume(",") { arguments.append(try parseSum()) }
                guard consume(")") else { throw EvaluationError.syntax }
                return try apply(name.lowercased(), arguments)
            }
            if let index = raw.variableIndex(named: name) { return column(index) }
            throw EvaluationError.unknownSignal(name)
        case .symbol("("):
            let value = try parseSum()
            guard consume(")") else { throw EvaluationError.syntax }
            return value
        default:
            throw EvaluationError.syntax
        }
    }

    // MARK: - Signals and functions

    private func column(_ index: Int) -> Series {
        Series(real: raw.values(index), imaginary: raw.isComplex ? raw.imaginary(index) : nil)
    }

    /// `V(a)`, `V(a,b)`, `I(R1)`, `Ix(U1:pin)`; ground ("0") is zero.
    private func signal(_ text: String) throws -> Series {
        if let index = raw.variableIndex(named: text) { return column(index) }
        guard let open = text.firstIndex(of: "("), text.hasSuffix(")") else { throw EvaluationError.syntax }
        let kind = text[..<open]
        let arguments = text[text.index(after: open)..<text.index(before: text.endIndex)].split(separator: ",")
        if kind.lowercased() == "v", arguments.count == 2 {
            let a = try node(String(kind), String(arguments[0]))
            let b = try node(String(kind), String(arguments[1]))
            return combine(a, b, -, complexSubtract)
        }
        throw EvaluationError.unknownSignal(text)
    }

    private func node(_ kind: String, _ name: String) throws -> Series {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed == "0" { return .constant(0, count: raw.pointCount) }
        if let index = raw.variableIndex(named: "\(kind)(\(trimmed))") { return column(index) }
        throw EvaluationError.unknownSignal("\(kind)(\(trimmed))")
    }

    private func apply(_ function: String, _ arguments: [Series]) throws -> Series {
        let x = arguments[0]
        func real(_ transform: (Double) -> Double) -> Series { Series(real: x.real.map(transform), imaginary: nil) }
        func magnitudes() -> [Double] {
            guard let imaginary = x.imaginary else { return x.real.map(abs) }
            return zip(x.real, imaginary).map { hypot($0, $1) }
        }
        switch function {
        case "abs", "mag": return Series(real: magnitudes(), imaginary: nil)
        case "db": return Series(real: magnitudes().map { 20 * log10($0) }, imaginary: nil)
        case "ph", "phase": return Series(real: zip(x.real, x.imaginary ?? x.real.map { _ in 0 }).map { atan2($1, $0) * 180 / .pi }, imaginary: nil)
        case "re", "real": return Series(real: x.real, imaginary: nil)
        case "im", "imag": return Series(real: x.imaginary ?? x.real.map { _ in 0 }, imaginary: nil)
        case "sqrt": return real { sqrt($0) }
        case "exp": return real { exp($0) }
        case "ln", "log": return real { log($0) }
        case "log10": return real { log10($0) }
        case "sin": return real { sin($0) }
        case "cos": return real { cos($0) }
        case "tan": return real { tan($0) }
        case "atan": return real { atan($0) }
        case "sgn", "sign": return real { $0 > 0 ? 1 : ($0 < 0 ? -1 : 0) }
        case "min" where arguments.count == 2: return Series(real: zip(x.real, arguments[1].real).map { min($0, $1) }, imaginary: nil)
        case "max" where arguments.count == 2: return Series(real: zip(x.real, arguments[1].real).map { max($0, $1) }, imaginary: nil)
        case "pow" where arguments.count == 2: return Series(real: zip(x.real, arguments[1].real).map { pow($0, $1) }, imaginary: nil)
        default: throw EvaluationError.unknownFunction(function)
        }
    }

    // MARK: - Arithmetic

    private func negate(_ x: Series) -> Series {
        Series(real: x.real.map { -$0 }, imaginary: x.imaginary?.map { -$0 })
    }

    private typealias ComplexOperation = ((Double, Double), (Double, Double)) -> (Double, Double)

    private func combine(_ a: Series, _ b: Series, _ realOperation: (Double, Double) -> Double,
                         _ complexOperation: ComplexOperation) -> Series {
        guard a.imaginary != nil || b.imaginary != nil else {
            return Series(real: zip(a.real, b.real).map(realOperation), imaginary: nil)
        }
        let ai = a.imaginary ?? [Double](repeating: 0, count: a.real.count)
        let bi = b.imaginary ?? [Double](repeating: 0, count: b.real.count)
        var real = [Double](repeating: 0, count: min(a.real.count, b.real.count))
        var imaginary = real
        for k in real.indices {
            (real[k], imaginary[k]) = complexOperation((a.real[k], ai[k]), (b.real[k], bi[k]))
        }
        return Series(real: real, imaginary: imaginary)
    }
}

private func complexAdd(_ a: (Double, Double), _ b: (Double, Double)) -> (Double, Double) { (a.0 + b.0, a.1 + b.1) }
private func complexSubtract(_ a: (Double, Double), _ b: (Double, Double)) -> (Double, Double) { (a.0 - b.0, a.1 - b.1) }
private func complexMultiply(_ a: (Double, Double), _ b: (Double, Double)) -> (Double, Double) {
    (a.0 * b.0 - a.1 * b.1, a.0 * b.1 + a.1 * b.0)
}
private func complexDivide(_ a: (Double, Double), _ b: (Double, Double)) -> (Double, Double) {
    let d = b.0 * b.0 + b.1 * b.1
    return ((a.0 * b.0 + a.1 * b.1) / d, (a.1 * b.0 - a.0 * b.1) / d)
}
